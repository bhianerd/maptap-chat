# Decisions

Why MapTap Chat is built the way it is. Newest decisions go at the bottom of each section.

## Shape of the app

**Copy Krillion Chat's design.** MapTap Chat is a native Swift iMessage app (an app target plus a
Messages extension, SwiftUI inside an `MSMessagesAppViewController`), built the same way as
Krillion Chat. That app already solved hosting a daily web game inside Messages and turning its
share text into a chat game, so I kept its approach and changed the game-specific parts.

**No server: the game lives in the bubble.** The day, players, scores and round scores are
JSON, base64url-encoded into the bubble's URL (`?mtc=…`). Every bubble carries the whole game,
so there is nothing to host, no accounts, and nothing to keep running. A full five-player game
is well under the size Messages accepts.

**One bubble per day, updated in place.** Sending reuses the tapped bubble's `MSSession` when the
score is for the same day, so Messages replaces the old bubble (it collapses into a one-line
summary) instead of stacking new ones. A score for a different day starts a new session and a
new bubble.

**Scores stay hidden until everyone has played.** The card shows names with "• • •" and
"waiting for N more" until every chat member has a score. This is the point of playing in turns:
nobody knows the number to beat. "Everyone" means the chat's members
(`remoteParticipantIdentifiers.count + 1`), or more if more people have played.

**Ties share the win.** Players with the top score are all winners ("A and B tie MapTap · Dec 7").
Equal scores keep the order people played in.

## Reading the score

**Hook MapTap's own share instead of scraping the page.** A user script injected at document
start wraps `navigator.share`, `navigator.clipboard.writeText` and copy events and passes the text
to the app. Share text is the most stable thing MapTap produces (players paste it everywhere),
far more stable than its page structure.

**Parse the daily format, reject everything else.** MapTap's daily share starts with a host line
and the date ("www.maptap.gg December 7", or "MapTap December 7" / "<https://maptap.gg> December 7"
depending on the player's settings), then the round emoji line, then "Final score: 760", with
optional "Antipode!" and streak lines. The parser needs both the date and the final score. The five
round scores are kept if exactly five are found. Player-made maps and Best Of shares have no date,
so they are ignored rather than being mistaken for today's map.

**Key the day by month and day ("December 7").** That is what MapTap puts in the share, so two
players' shares match without guessing time zones. A score typed in by hand uses the tapped
bubble's day, or today's local date.

**Skip the system share sheet for daily results.** When the shared text is a daily result, the
hook passes it to the app and resolves the share without opening iOS's share sheet, which would
otherwise cover the app's "Send to chat" button. Any other share still opens the normal sheet.

**Manual fallback.** "Done? Send score" lets a player type a score (0–1000) in case MapTap
changes its share text or the hook misses it.

## Look

**An original look, not MapTap's branding.** A night-chart palette (navy, parchment, teal, red
pin) with a faint latitude/longitude grid, an SF Symbol pin wordmark, and new icons drawn from
scratch. No MapTap logo, colours or artwork.

**The bubble card grows with the player count.** It started at a fixed 600×400, which left most
of it blank with one or two players; it now sizes to the rows it shows (up to five).

## Building and testing

**Hand-maintained Xcode project.** Krillion Chat's `project.yml` is an XcodeGen spec, but
XcodeGen isn't installed on this Mac and `brew install xcodegen` fails until the Command Line
Tools are updated. So `MapTapChat.xcodeproj` is checked in and edited directly; `project.yml` is
kept matching it for when XcodeGen is available.

**A debug-only second player.** Testing a two-player game needs two Apple IDs and two devices.
Debug builds add **Play as Sam** (act as a fixed second chat member) and **Fake share** (copies a
sample daily result through the page's real clipboard API, so it goes through the same hook as a
real share). Both are compiled out of release builds with `#if DEBUG`.

**Known limitation: a fast downward flick on the globe can collapse the sheet.** Messages
collapses an expanded app when you drag down from the top of its content. MapTap's globe is
dragged in every direction, so a quick downward flick sometimes shrinks the app to its compact
drawer. Slow drags and horizontal drags turn the globe normally. I tried turning off the web
view's scrolling and holding its scroll offset 1 pt below the top; neither stopped Messages from
taking the gesture, so I kept the scroll-offset change (harmless) and made recovery easy: the
compact view shows "Mid-game" with **Back to the map**, the web view is shared so the game is
exactly where you left it, and MapTap saves round progress itself.

**Sending may need one tap on Send.** Like Krillion Chat, the app tries `conversation.send`;
when Messages refuses (it does in the simulator and when the app wasn't just tapped), the bubble
is put in the text field and the player taps the blue Send arrow.

## 2026-12-09: Quality gate (scripts/check.sh + GitHub Actions)
scripts/check.sh is the local gate run before every push: XcodeGen (if no project is checked in), simulator build, the scheme's tests when it has a test target, SwiftLint if installed, gitleaks if installed. GitHub Actions only runs a gitleaks secret scan and checks this log exists, on Linux, because the repo is private and macOS runner minutes count 10x against the 2,000 free minutes; the real build stays local.

## 2026-12-16: One-command release (scripts/release.sh)
Abs wants every app released by a script he runs himself in Terminal, so no Claude session spends tokens walking through a build, for all his apps and going forward. `scripts/release.sh [PR numbers]` merges the PRs in order, builds for the simulator, bumps the build number in project.yml and the checked-in project, writes the CHANGELOG entry, archives and uploads with the App Store Connect API key, then `scripts/testflight.py` sets What to Test, gives the build to internal groups, adds it to the "Friends" public-link group, submits for TestFlight beta review only (never App Store review), tags `v<version>-build<N>` and prints the link. It stops at the first failure and picks up where it stopped when re-run. The app needs its App Store Connect record made once (New App; Apple's API can't create apps); until then the script stops and says so. The same script is used in every app (Daily Doodle, MapTap Chat, Stroll Patrol, Village Paws); only `scripts/release.conf` differs.
