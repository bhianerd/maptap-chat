#!/usr/bin/env python3
"""App Store Connect steps for scripts/release.sh. Standard library only; the API
key is signed with the system openssl. Settings come from scripts/release.conf
through environment variables (ASC_BUNDLE_ID and friends).

  testflight.py latest-build              highest build number uploaded so far
  testflight.py has-build VERSION BUILD   exit 0 if that build is in App Store Connect,
                                          3 if it isn't, 1 if the lookup failed
  testflight.py distribute VERSION BUILD NOTES_FILE
        wait for Apple's processing, set What to Test, give the build to the
        internal groups, set up the Friends group with a public link, add the
        build, fill in beta review details once, and submit for TestFlight beta
        review. Never App Store review.
  testflight.py link                      print the Friends group's public link

Safe to re-run: every step checks what is already there first.
"""
import base64, json, os, subprocess, sys, time, urllib.error, urllib.request

KEY_ID = os.environ.get("ASC_KEY_ID", "HV4UQFXG9B")
ISSUER = os.environ.get("ASC_ISSUER", "38d878b7-29d1-4866-9940-4441223e9f96")
KEY_PATH = os.environ.get("ASC_KEY_PATH") or os.path.expanduser(
    "~/.appstoreconnect/private_keys/AuthKey_%s.p8" % KEY_ID)
BUNDLE_ID = os.environ.get("ASC_BUNDLE_ID", "")
EXTERNAL_GROUP = os.environ.get("ASC_EXTERNAL_GROUP") or "Friends"
DESCRIPTION = os.environ.get("ASC_BETA_DESCRIPTION", "")
REVIEW_NOTES = os.environ.get("ASC_REVIEW_NOTES", "")
DEMO_NEEDED = os.environ.get("ASC_DEMO_ACCOUNT_NEEDED", "0") == "1"
LINK_LIMIT = int(os.environ.get("ASC_PUBLIC_LINK_LIMIT") or 100)
# One contact file for every app; the tennis app's older file still counts.
CONTACT_FILES = [os.path.expanduser("~/.appstoreconnect/beta-review-contact.json"),
                 os.path.expanduser("~/.appstoreconnect/tennisform-beta-review.json")]
API = "https://api.appstoreconnect.apple.com/v1"


def b64(b):
    return base64.urlsafe_b64encode(b).rstrip(b"=").decode()


def der_to_raw(sig):
    # ECDSA signature: SEQUENCE { INTEGER r, INTEGER s } -> 32-byte r || s
    i = 2 if sig[1] < 0x80 else 2 + (sig[1] & 0x7F)
    out = b""
    for _ in range(2):
        assert sig[i] == 2
        n = sig[i + 1]
        out += sig[i + 2:i + 2 + n].lstrip(b"\0").rjust(32, b"\0")
        i += 2 + n
    return out


_token = {"value": None, "at": 0}


def token():
    now = int(time.time())
    if _token["value"] and now - _token["at"] < 900:
        return _token["value"]
    head = b64(json.dumps({"alg": "ES256", "kid": KEY_ID, "typ": "JWT"}).encode())
    body = b64(json.dumps({"iss": ISSUER, "iat": now, "exp": now + 1100,
                           "aud": "appstoreconnect-v1"}).encode())
    msg = ("%s.%s" % (head, body)).encode()
    sig = subprocess.run(["openssl", "dgst", "-sha256", "-sign", KEY_PATH],
                         input=msg, capture_output=True, check=True).stdout
    _token["value"] = "%s.%s" % (msg.decode(), b64(der_to_raw(sig)))
    _token["at"] = now
    return _token["value"]


class ApiError(Exception):
    def __init__(self, code, body):
        super().__init__("%s %s" % (code, body[:600]))
        self.code = code
        self.body = body


def call(method, path, body=None):
    url = path if path.startswith("http") else API + path
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(url, data=data, method=method, headers={
        "Authorization": "Bearer " + token(), "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            raw = r.read()
            return json.loads(raw) if raw else {}
    except urllib.error.HTTPError as e:
        text = e.read().decode(errors="replace")
        if e.code == 403 and "AGREEMENT" in text.upper():
            sys.exit("Apple wants new terms accepted before this can go on. Accept them in "
                     "App Store Connect (Business, or the banner on the home page), then re-run.")
        if e.code == 401:
            sys.exit("App Store Connect didn't accept the API key (%s). Check %s." % (KEY_ID, KEY_PATH))
        raise ApiError(e.code, text)


def rel(kind, id_):
    return {"data": {"type": kind, "id": id_}}


def app_id():
    if not BUNDLE_ID:
        sys.exit("ASC_BUNDLE_ID isn't set (BUNDLE_ID in scripts/release.conf).")
    apps = call("GET", "/apps?filter[bundleId]=%s" % BUNDLE_ID)["data"]
    if not apps:
        sys.exit("There's no App Store Connect app for %s yet. Apple's API can't create one: make it once "
                 "with New App on the App Store Connect website (or ask Claude to do it in your Chrome), "
                 "then re-run." % BUNDLE_ID)
    return apps[0]["id"]


def find_build(app, version, build):
    q = "/builds?filter[app]=%s&filter[version]=%s&filter[preReleaseVersion.version]=%s" % (app, build, version)
    data = call("GET", q)["data"]
    return data[0] if data else None


def latest_build():
    data = call("GET", "/builds?filter[app]=%s&sort=-uploadedDate&limit=200" % app_id())["data"]
    nums = [int(b["attributes"]["version"]) for b in data if b["attributes"]["version"].isdigit()]
    print(max(nums) if nums else 0)


def wait_for_processing(app, version, build):
    deadline = time.time() + 90 * 60
    while time.time() < deadline:
        b = find_build(app, version, build)
        state = b["attributes"]["processingState"] if b else "not visible yet"
        if state == "VALID":
            return b
        if state in ("FAILED", "INVALID"):
            sys.exit("Apple rejected build %s while processing (%s). Check your email from Apple." % (build, state))
        print("  build %s: %s, checking again in 60 s" % (build, state.lower()), flush=True)
        time.sleep(60)
    sys.exit("Build %s still isn't processed after 90 minutes. Re-run later; it picks up where it stopped." % build)


def contact_details():
    for path in CONTACT_FILES:
        if os.path.exists(path):
            with open(path) as f:
                return json.load(f)
    if not sys.stdin.isatty():
        sys.exit("Apple's beta review needs a contact person. Run this in Terminal once so it can ask.")
    print("\nApple's beta review needs a contact person (asked once for all apps, saved to %s)." % CONTACT_FILES[0])
    c = {
        "contactFirstName": input("  First name: ").strip(),
        "contactLastName": input("  Last name: ").strip(),
        "contactEmail": input("  Email: ").strip(),
        "contactPhone": input("  Phone, with country code (e.g. +1 469 555 0100): ").strip(),
    }
    os.makedirs(os.path.dirname(CONTACT_FILES[0]), exist_ok=True)
    with open(CONTACT_FILES[0], "w") as f:
        json.dump(c, f, indent=2)
    os.chmod(CONTACT_FILES[0], 0o600)
    return c


def groups(app):
    return call("GET", "/apps/%s/betaGroups?limit=200" % app)["data"]


def friends_group(app, create):
    gs = groups(app)
    for g in gs:
        a = g["attributes"]
        if a["name"] == EXTERNAL_GROUP and not a.get("isInternalGroup"):
            return g
    # An app set up before this script may call its public-link group something else.
    for g in gs:
        a = g["attributes"]
        if not a.get("isInternalGroup") and a.get("publicLinkEnabled"):
            print("Using the existing public-link group '%s'." % a["name"])
            return g
    if not create:
        return None
    if any(g["attributes"]["name"] == EXTERNAL_GROUP for g in gs):
        sys.exit("The TestFlight group '%s' is an internal group, so it can't have a public link. Rename it in "
                 "App Store Connect, or set EXTERNAL_GROUP in scripts/release.conf to another name, then re-run."
                 % EXTERNAL_GROUP)
    g = call("POST", "/betaGroups", {"data": {"type": "betaGroups",
             "attributes": {"name": EXTERNAL_GROUP, "publicLinkEnabled": True,
                            "publicLinkLimitEnabled": True, "publicLinkLimit": LINK_LIMIT,
                            "feedbackEnabled": True},
             "relationships": {"app": rel("apps", app)}}})["data"]
    print("Created the %s group with a public link." % EXTERNAL_GROUP)
    return g


def group_has_build(g, build_id):
    url = "/betaGroups/%s/relationships/builds?limit=200" % g["id"]
    while url:
        page = call("GET", url)
        if any(d["id"] == build_id for d in page.get("data", [])):
            return True
        url = (page.get("links") or {}).get("next")
    return False


def add_to_group(g, build_id):
    try:
        call("POST", "/betaGroups/%s/relationships/builds" % g["id"],
             {"data": [{"type": "builds", "id": build_id}]})
    except ApiError as e:
        # 409/422 can mean the build is already in the group; accept it only if it really is.
        if e.code not in (409, 422) or not group_has_build(g, build_id):
            raise


def distribute(version, build, notes_file):
    app = app_id()
    with open(notes_file) as f:
        notes = f.read().strip()[:3900]
    print("Waiting for Apple to process build %s (usually 5 to 30 minutes)..." % build, flush=True)
    b = wait_for_processing(app, version, build)
    bid = b["id"]

    if b["attributes"].get("usesNonExemptEncryption") is None:
        call("PATCH", "/builds/%s" % bid, {"data": {"type": "builds", "id": bid,
             "attributes": {"usesNonExemptEncryption": False}}})

    # What to Test
    locs = call("GET", "/builds/%s/betaBuildLocalizations" % bid)["data"]
    en = [l for l in locs if l["attributes"]["locale"] == "en-US"]
    if en:
        call("PATCH", "/betaBuildLocalizations/%s" % en[0]["id"], {"data": {
            "type": "betaBuildLocalizations", "id": en[0]["id"], "attributes": {"whatsNew": notes}}})
    else:
        call("POST", "/betaBuildLocalizations", {"data": {"type": "betaBuildLocalizations",
             "attributes": {"locale": "en-US", "whatsNew": notes},
             "relationships": {"build": rel("builds", bid)}}})
    print("What to Test set.")

    # Internal groups that don't already get every build
    for g in groups(app):
        a = g["attributes"]
        if a.get("isInternalGroup") and not a.get("hasAccessToAllBuilds"):
            add_to_group(g, bid)
            print("Added to %s." % a["name"])

    # Test information that external testing needs (filled once per app)
    contact = None
    appl = call("GET", "/apps/%s/betaAppLocalizations" % app)["data"]
    en_app = [l for l in appl if l["attributes"]["locale"] == "en-US"]
    if en_app:
        # Fill in fields left empty on an existing localization; keep the ones already set.
        have, missing = en_app[0]["attributes"], {}
        if not have.get("description"):
            missing["description"] = DESCRIPTION or "A test build for friends."
        if not have.get("feedbackEmail"):
            contact = contact or contact_details()
            missing["feedbackEmail"] = contact["contactEmail"]
        if missing:
            call("PATCH", "/betaAppLocalizations/%s" % en_app[0]["id"], {"data": {
                "type": "betaAppLocalizations", "id": en_app[0]["id"], "attributes": missing}})
    else:
        contact = contact or contact_details()
        call("POST", "/betaAppLocalizations", {"data": {"type": "betaAppLocalizations",
             "attributes": {"locale": "en-US", "feedbackEmail": contact["contactEmail"],
                            "description": DESCRIPTION or "A test build for friends."},
             "relationships": {"app": rel("apps", app)}}})
    detail = call("GET", "/apps/%s/betaAppReviewDetail" % app)["data"]
    if not detail["attributes"].get("contactEmail"):
        if DEMO_NEEDED:
            sys.exit("Beta review needs a sign-in for Apple's reviewer. Fill in Test Information > Beta App "
                     "Review once in App Store Connect (TestFlight tab), then re-run.")
        contact = contact or contact_details()
        attrs = dict(contact)
        attrs.update({"demoAccountRequired": False,
                      "notes": REVIEW_NOTES or "No account needed."})
        call("PATCH", "/betaAppReviewDetails/%s" % detail["id"], {"data": {
            "type": "betaAppReviewDetails", "id": detail["id"], "attributes": attrs}})
    print("Beta review details are filled in.")

    # Friends group with a public link
    friends = friends_group(app, create=True)
    if not friends["attributes"].get("publicLinkEnabled"):
        friends = call("PATCH", "/betaGroups/%s" % friends["id"], {"data": {"type": "betaGroups",
                       "id": friends["id"], "attributes": {"publicLinkEnabled": True}}})["data"]
    add_to_group(friends, bid)
    print("Added to %s." % friends["attributes"]["name"])

    # TestFlight beta review only. Never App Store review.
    subs = call("GET", "/betaAppReviewSubmissions?filter[build]=%s" % bid)["data"]
    if subs:
        state = subs[0]["attributes"].get("betaReviewState") or "submitted"
        if state == "REJECTED":
            sys.exit("Apple's beta review rejected build %s. See why in App Store Connect (TestFlight tab), "
                     "fix it, commit, then re-run to release a new build." % build)
        print("Beta review: %s." % state.lower())
    else:
        try:
            call("POST", "/betaAppReviewSubmissions", {"data": {"type": "betaAppReviewSubmissions",
                 "relationships": {"build": rel("builds", bid)}}})
            print("Submitted build %s for TestFlight beta review." % build)
        except ApiError as e:
            if e.code in (409, 422) and "already" in e.body.lower():
                print("Beta review was already submitted.")
            else:
                sys.exit("Couldn't submit for beta review: %s" % e)

    print_link(friends)


def print_link(group=None):
    if group is None:
        group = friends_group(app_id(), create=False)
        if group is None:
            sys.exit("No public-link group yet; the first release makes one.")
    link = call("GET", "/betaGroups/%s" % group["id"])["data"]["attributes"].get("publicLink")
    print("\nPublic TestFlight link: %s" % (link or "(not ready yet; re-run later)"))
    print("Friends can join once Apple approves the beta review, usually within a day.")


if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else ""
    try:
        if cmd == "latest-build":
            latest_build()
        elif cmd == "has-build":
            sys.exit(0 if find_build(app_id(), sys.argv[2], sys.argv[3]) else 3)
        elif cmd == "distribute":
            distribute(sys.argv[2], sys.argv[3], sys.argv[4])
        elif cmd == "link":
            print_link()
        else:
            sys.exit(__doc__)
    except ApiError as e:
        sys.exit("App Store Connect said: %s" % e)
