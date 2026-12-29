#!/bin/bash
# One command for a TestFlight release, run in Terminal on the Mac. No Claude session needed.
#
#   scripts/release.sh                       release what's on the main branch
#   scripts/release.sh 12 13                 merge those PRs first, in that order
#   scripts/release.sh --version 1.3.0 12    also change the marketing version
#   scripts/release.sh --cloud               upload from GitHub's Mac (only apps with a cloud build)
#   scripts/release.sh --local               upload from this Mac (the default for most apps)
#
# Steps: merge the PRs -> tests -> build check -> version, build number and
# CHANGELOG -> upload -> wait for Apple -> What to Test, internal testers, the
# "Friends" group with a public link, TestFlight beta review (never App Store
# review) -> tag v<version>-build<N> -> print the public link.
#
# Stops at the first failure and says why. Safe to re-run: it picks up where it
# stopped. It never submits for App Store review, and it stops if Apple wants a
# sign-in or new terms accepted. This app's settings are in scripts/release.conf.
# Needs: git, gh (signed in), python3, openssl, and the App Store Connect key in
# ~/.appstoreconnect/private_keys (plus Xcode or eas-cli, per release.conf).
set -euo pipefail

# Run from a copy, so merging and pulling can't change this file while bash reads it.
if [ -z "${_RELEASE_COPY:-}" ]; then
  root=$( (cd "$(dirname "$0")/.." && git rev-parse --show-toplevel) 2>/dev/null || git rev-parse --show-toplevel)
  tmp=$(mktemp "${TMPDIR:-/tmp}/release.XXXXXX")
  cp "$0" "$tmp"
  _RELEASE_COPY=$tmp _RELEASE_ROOT=$root exec bash "$tmp" "$@"
fi
trap 'rm -f "$_RELEASE_COPY"' EXIT
cd "$_RELEASE_ROOT"

PRS=(); NEW_VERSION=""; MODE=""
while [ $# -gt 0 ]; do
  case "$1" in
    --version) NEW_VERSION="${2:?--version needs a number like 1.3.0}"; shift 2 ;;
    --cloud) MODE=cloud; shift ;;
    --local) MODE=local; shift ;;
    -h|--help) sed -n '2,20p' "$_RELEASE_COPY"; exit 0 ;;
    *) n="${1#\#}"; [[ "$n" =~ ^[0-9]+$ ]] || { echo "Not a PR number: $1" >&2; exit 1; }; PRS+=("$n"); shift ;;
  esac
done

step() { printf '\n==> %s\n' "$*"; }
die() { printf '\nStopped: %s\n' "$*" >&2; exit 1; }

# ---------------------------------------------------------------------------
# Defaults. scripts/release.conf sets the app's own values and can replace any
# of the functions below (tests, build check, version files, upload).
APP_NAME=$(basename "$_RELEASE_ROOT")
BRANCH=main
BUNDLE_ID=""
KEY_ID=HV4UQFXG9B
ISSUER_ID=38d878b7-29d1-4866-9940-4441223e9f96
KEY_PATH="$HOME/.appstoreconnect/private_keys/AuthKey_$KEY_ID.p8"
TEAM_ID=KDH8H294B2
PROJECT=""            # path to the .xcodeproj
SCHEME=""
VERSION_FILES=""      # files that hold MARKETING_VERSION and CURRENT_PROJECT_VERSION
CHANGELOG=CHANGELOG.md
TESTFLIGHT=scripts/testflight.py
DEFAULT_MODE=local
BUILD_NUMBER_FROM_UPLOAD=0   # 1 when the build service picks the number (EAS)
EXTERNAL_GROUP=Friends
BETA_DESCRIPTION=""
REVIEW_NOTES=""
DEMO_ACCOUNT_NEEDED=0
PUBLIC_LINK_LIMIT=100
UPLOADED_BUILD=""

run_tests() { echo "No tests are set up in scripts/release.conf."; }

build_check() {
  xcodebuild -project "$PROJECT" -scheme "$SCHEME" -configuration Debug \
    -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO -quiet build
}

# Prints "VERSION BUILD" from the first version file.
read_version() {
  local f=${VERSION_FILES%% *} v b
  v=$(grep -oE 'MARKETING_VERSION *[:=] *"?[0-9.]+' "$f" | head -1 | grep -oE '[0-9.]+$')
  b=$(grep -oE 'CURRENT_PROJECT_VERSION *[:=] *"?[0-9]+' "$f" | grep -oE '[0-9]+$' | sort -n | tail -1)
  echo "${v:-1.0} ${b:-0}"
}

write_version() {  # VERSION BUILD
  local f
  for f in $VERSION_FILES; do
    sed -i '' -E -e "s/(MARKETING_VERSION *[:=] *\"?)[0-9.]+/\1$1/g" \
                 -e "s/(CURRENT_PROJECT_VERSION *[:=] *\"?)[0-9]+/\1$2/g" "$f"
    git add "$f"
  done
}

key_args() {
  echo -allowProvisioningUpdates -authenticationKeyPath "$KEY_PATH" \
       -authenticationKeyID "$KEY_ID" -authenticationKeyIssuerID "$ISSUER_ID"
}

upload_local() {  # VERSION BUILD
  local work="${TMPDIR:-/tmp}/release-$APP_NAME"
  rm -rf "$work"; mkdir -p "$work"
  # shellcheck disable=SC2046
  xcodebuild -project "$PROJECT" -scheme "$SCHEME" -configuration Release \
    -destination 'generic/platform=iOS' -archivePath "$work/app.xcarchive" $(key_args) -quiet archive
  cat > "$work/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>method</key><string>app-store-connect</string>
<key>destination</key><string>upload</string>
<key>teamID</key><string>$TEAM_ID</string>
<key>signingStyle</key><string>automatic</string>
<key>manageAppVersionAndBuildNumber</key><false/>
<key>uploadSymbols</key><true/>
</dict></plist>
PLIST
  # shellcheck disable=SC2046
  xcodebuild -exportArchive -archivePath "$work/app.xcarchive" -exportOptionsPlist "$work/ExportOptions.plist" \
    -exportPath "$work/export" $(key_args)
}

upload_cloud() { die "$APP_NAME has no cloud build. Run without --cloud."; }

# Only for BUILD_NUMBER_FROM_UPLOAD apps: send a finished build to Apple again
# when a re-run finds it never arrived.
resubmit_build() { die "Build $2 never reached App Store Connect. Check the build service, then re-run."; }

distribute() {  # VERSION BUILD NOTES_FILE
  python3 "$TESTFLIGHT" distribute "$1" "$2" "$3"
}

# Waits for the newest run of a workflow on a ref and fails if the run fails.
watch_workflow() {  # WORKFLOW_FILE REF STARTED_AFTER_EPOCH
  local id="" i
  for i in $(seq 1 30); do
    id=$(gh run list --workflow "$1" --branch "$2" --limit 1 --json databaseId,createdAt \
           -q ".[] | select((.createdAt | fromdateiso8601) >= $3) | .databaseId" 2>/dev/null || true)
    [ -n "$id" ] && break
    sleep 4
  done
  [ -n "$id" ] || die "Couldn't find the $1 run on GitHub. Check the repo's Actions tab."
  echo "Following GitHub run $id (closing this window doesn't stop it)."
  gh run watch "$id" --interval 30 --exit-status >/dev/null || die "The $1 run failed: gh run view $id --log-failed"
}

[ -f scripts/release.conf ] || die "scripts/release.conf is missing in $(pwd)."
# shellcheck source=/dev/null
. scripts/release.conf
MODE=${MODE:-$DEFAULT_MODE}
export ASC_KEY_ID="$KEY_ID" ASC_ISSUER="$ISSUER_ID" ASC_KEY_PATH="$KEY_PATH" ASC_BUNDLE_ID="$BUNDLE_ID" \
       ASC_EXTERNAL_GROUP="$EXTERNAL_GROUP" ASC_BETA_DESCRIPTION="$BETA_DESCRIPTION" \
       ASC_REVIEW_NOTES="$REVIEW_NOTES" ASC_DEMO_ACCOUNT_NEEDED="$DEMO_ACCOUNT_NEEDED" \
       ASC_PUBLIC_LINK_LIMIT="$PUBLIC_LINK_LIMIT"
tf() { python3 "$TESTFLIGHT" "$@"; }

# ---------------------------------------------------------------------------
command -v git >/dev/null || die "git is missing (install Xcode's command line tools)."
command -v python3 >/dev/null || die "python3 is missing (install Xcode's command line tools)."
command -v gh >/dev/null || die "gh isn't installed (brew install gh, then gh auth login)."
gh auth status >/dev/null 2>&1 || die "gh isn't signed in (gh auth login)."
[ -f "$KEY_PATH" ] || die "App Store Connect key not found at $KEY_PATH."
[ -n "$BUNDLE_ID" ] || die "BUNDLE_ID isn't set in scripts/release.conf."
[ -z "$(git status --porcelain)" ] || die "There are uncommitted or untracked files in $(pwd). Commit, stash or remove them first."

step "Updating $BRANCH"
git fetch -q --tags origin
git checkout -q "$BRANCH" 2>/dev/null || git checkout -q -b "$BRANCH" "origin/$BRANCH"
git pull -q --ff-only origin "$BRANCH"

# 1. Merge the PRs, in the order given
TITLES=()
for n in ${PRS[@]+"${PRS[@]}"}; do
  info=$(gh pr view "$n" --json state,title,baseRefName,isDraft -q '[.state,.baseRefName,.isDraft,.title]|@tsv') \
    || die "Couldn't read PR #$n."
  IFS=$'\t' read -r state base draft title <<<"$info"
  TITLES+=("$title")
  if [ "$state" = MERGED ]; then echo "PR #$n is already merged."; continue; fi
  [ "$state" = OPEN ] || die "PR #$n is $state."
  step "Merging PR #$n: $title"
  # A stacked PR moves onto $BRANCH once the one below it is in.
  [ "$base" = "$BRANCH" ] || gh pr edit "$n" --base "$BRANCH" >/dev/null
  [ "$draft" = false ] || gh pr ready "$n" >/dev/null
  merged=no
  for _ in $(seq 1 10); do
    if gh pr merge "$n" --merge </dev/null >/dev/null 2>&1; then merged=yes; break; fi
    [ "$(gh pr view "$n" --json state -q .state)" = MERGED ] && { merged=yes; break; }
    [ "$(gh pr view "$n" --json mergeable -q .mergeable)" = CONFLICTING ] \
      && die "PR #$n conflicts with $BRANCH. Merge $BRANCH into its branch, fix the conflicts, then re-run."
    sleep 6   # GitHub is still working out whether it can merge
  done
  [ $merged = yes ] || die "GitHub wouldn't merge PR #$n. Check its page for failing checks."
  git pull -q --ff-only origin "$BRANCH"
done

# Release notes for a new CHANGELOG entry: the merged PRs' titles, or the
# commits since the last release tag.
release_notes() {
  local out=""
  if [ ${#TITLES[@]} -gt 0 ]; then
    out=$(printf -- '- %s\n' "${TITLES[@]}")
  else
    local last; last=$(git describe --tags --abbrev=0 --match 'v*-build*' 2>/dev/null || true)
    out=$(git log --no-merges --format='- %s' ${last:+"$last"..}HEAD | grep -vE '^- (Release|Version) ' | head -15 || true)
  fi
  printf '%s\n' "${out:-- Fixes and small improvements.}"
}

# Adds "## VERSION (build N)" to the changelog unless it's there. A section called
# "## Unreleased" becomes that entry; otherwise the notes above are used.
changelog_entry() {  # VERSION BUILD
  release_notes > "${TMPDIR:-/tmp}/release-notes-$APP_NAME.txt"
  python3 - "$CHANGELOG" "$1" "$2" "${TMPDIR:-/tmp}/release-notes-$APP_NAME.txt" <<'PY'
import os, re, sys
path, v, b, notes = sys.argv[1:5]
s = open(path).read() if os.path.exists(path) else "# Changelog\n\n"
head = "## %s (build %s" % (v, b)
if any(l.startswith(head) for l in s.splitlines()):
    sys.exit(0)
if re.search(r"^## Unreleased[ \t]*$", s, re.M):
    s = re.sub(r"^## Unreleased[ \t]*$", head + ")", s, count=1, flags=re.M)
else:
    entry = "%s)\n\n%s\n\n" % (head, open(notes).read().strip())
    m = re.search(r"^## ", s, re.M)
    s = s[:m.start()] + entry + s[m.start():] if m else s.rstrip("\n") + "\n\n" + entry
open(path, "w").write(s)
PY
  git add "$CHANGELOG"
}

notes_file() {  # VERSION BUILD -> path of What to Test text, from that CHANGELOG entry
  local f="${TMPDIR:-/tmp}/whats-new-$APP_NAME.txt"
  python3 - "$CHANGELOG" "$1" "$2" > "$f" <<'PY'
import sys
path, v, b = sys.argv[1:4]
head, lines, on = "## %s (build %s" % (v, b), [], False
for line in open(path):
    if line.startswith("## "):
        if on: break
        on = line.startswith(head)
        continue
    if on: lines.append(line)
text = "".join(lines).strip()
if text.startswith("What to Test:"): text = text[len("What to Test:"):].strip()
print(text or "Fixes and small improvements.")
PY
  echo "$f"
}

commit_and_push() {  # MESSAGE
  git diff --cached --quiet || git commit -q -m "$1"
  # Also pushes a release commit that an earlier run made but couldn't push.
  if [ -n "$(git rev-list "origin/$BRANCH..HEAD")" ]; then
    git push -q origin "$BRANCH" || die "Couldn't push to $BRANCH."
  fi
}

STATE=.git/release-state
VERSION=""; BUILD=""; JUST_UPLOADED=0
if [ -f "$STATE" ]; then
  read -r sv sb sc < "$STATE" || true
  if [ "$sc" = "$(git rev-parse HEAD)" ] && ! git rev-parse -q --verify "refs/tags/v$sv-build$sb" >/dev/null; then
    [ -z "$NEW_VERSION" ] || [ "$NEW_VERSION" = "$sv" ] || die "Release $sv (build $sb) didn't finish. Re-run without --version to finish it, or delete $STATE to start $NEW_VERSION instead."
    VERSION=$sv; BUILD=$sb
    echo "Picking up release $VERSION (build $BUILD) where it stopped."
    changelog_entry "$VERSION" "$BUILD"
    commit_and_push "Release $VERSION (build $BUILD)"
    echo "$VERSION $BUILD $(git rev-parse HEAD)" > "$STATE"
  fi
fi

if [ -z "$BUILD" ]; then
  # 2. Tests and build check
  step "Running the tests"
  run_tests || die "Tests failed."
  step "Checking that the app builds"
  build_check || die "The app didn't build."

  # 3. Version, build number and changelog
  read -r CUR_V CUR_B <<<"$(read_version)"
  VERSION=${NEW_VERSION:-$CUR_V}
  if [ "$BUILD_NUMBER_FROM_UPLOAD" = 1 ]; then
    if [ "$VERSION" != "$CUR_V" ]; then
      write_version "$VERSION" ""
      git diff --cached --quiet || { git commit -q -m "Version $VERSION"; git push -q origin "$BRANCH"; }
    fi
    step "Building and uploading (the build service picks the build number)"
    upload_local "$VERSION" "" || die "Build or upload failed."
    BUILD=$UPLOADED_BUILD; JUST_UPLOADED=1
    [ -n "$BUILD" ] || die "The build finished but didn't report its build number."
    echo "$VERSION $BUILD $(git rev-parse HEAD)" > "$STATE"
    changelog_entry "$VERSION" "$BUILD"
    commit_and_push "Release $VERSION (build $BUILD)"
  else
    step "Choosing the build number"
    REMOTE=$(tf latest-build) || die "Couldn't read builds from App Store Connect."
    if [ "$CUR_B" -gt "$REMOTE" ]; then
      BUILD=$CUR_B   # a PR already set this number and it hasn't been uploaded
    else
      BUILD=$(( (CUR_B > REMOTE ? CUR_B : REMOTE) + 1 ))
    fi
    if [ "$VERSION $BUILD" != "$CUR_V $CUR_B" ]; then write_version "$VERSION" "$BUILD"; fi
    changelog_entry "$VERSION" "$BUILD"
    commit_and_push "Release $VERSION (build $BUILD)"
  fi
  echo "$VERSION $BUILD $(git rev-parse HEAD)" > "$STATE"
  echo "Version $VERSION, build $BUILD"
fi
TAG="v$VERSION-build$BUILD"

# 4. Upload
HAS_BUILD=0; tf has-build "$VERSION" "$BUILD" || HAS_BUILD=$?   # 0 there, 3 not there, else lookup failed
if [ "$HAS_BUILD" = 0 ]; then
  echo "Build $BUILD is already in App Store Connect; skipping the upload."
elif [ "$JUST_UPLOADED" = 1 ]; then
  echo "Build $BUILD is on its way to App Store Connect."
elif [ "$HAS_BUILD" != 3 ]; then
  die "Couldn't check App Store Connect for build $BUILD. Re-run to try again."
elif [ "$BUILD_NUMBER_FROM_UPLOAD" = 1 ]; then
  step "Sending build $BUILD to App Store Connect again"
  resubmit_build "$VERSION" "$BUILD" || die "Couldn't send build $BUILD to App Store Connect."
elif [ "$MODE" = cloud ]; then
  step "Uploading from GitHub's Mac"
  upload_cloud "$VERSION" "$BUILD"
else
  step "Archiving and uploading (a few minutes)"
  upload_local "$VERSION" "$BUILD" || die "Archive or upload failed. If Apple says an agreement needs accepting, accept it in App Store Connect (Business), then re-run."
fi

# 5. What to Test, testers, Friends group and link, beta review
step "Sending build $BUILD to testers"
distribute "$VERSION" "$BUILD" "$(notes_file "$VERSION" "$BUILD")" || die "TestFlight steps didn't finish. Re-run to try again."

# 6. Tag
if ! git rev-parse -q --verify "refs/tags/$TAG" >/dev/null; then
  git tag -a "$TAG" -m "$APP_NAME $VERSION (build $BUILD)"
fi
git push -q origin "$TAG" 2>/dev/null || echo "Couldn't push the tag $TAG; push it later with: git push origin $TAG"
rm -f "$STATE"
step "Done: $APP_NAME $TAG"
echo "Next release: cd $(pwd) && scripts/release.sh"
