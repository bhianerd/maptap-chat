#!/usr/bin/env bash
# Local quality gate for native iOS repos. Run before every push. Set SCHEME/PROJECT.
set -euo pipefail
cd "$(dirname "$0")/.."
if [ -f project.yml ] && ! compgen -G "*.xcodeproj" >/dev/null; then echo "== xcodegen"; xcodegen generate --quiet; fi
PROJECT=${PROJECT:-$(ls -d *.xcodeproj | head -1)}
SCHEME=${SCHEME:-$(basename "$PROJECT" .xcodeproj)}
DEST="platform=iOS Simulator,name=${SIM:-iPhone 17}"
# Simulators already running stay running; only ones this run boots are shut down at the end.
booted() { xcrun simctl list devices booted 2>/dev/null | grep -oE '[0-9A-F]{8}(-[0-9A-F]{4}){3}-[0-9A-F]{12}' || true; }
BOOTED_BEFORE=$(booted)
echo "== build"; xcodebuild -project "$PROJECT" -scheme "$SCHEME" -destination "$DEST" -quiet build
if [ "${SKIP_UI_TESTS:-0}" != 1 ] && xcodebuild -project "$PROJECT" -list | grep -qE "Tests$"; then
  echo "== tests"; xcodebuild -project "$PROJECT" -scheme "$SCHEME" -destination "$DEST" -quiet test
fi
command -v swiftlint >/dev/null && { echo "== swiftlint"; swiftlint --quiet --strict; }
echo "== secret scan"
if command -v gitleaks >/dev/null; then gitleaks detect --no-banner --redact; else echo "gitleaks not installed locally; CI runs the secret scan"; fi
for id in $(booted); do
  grep -qx "$id" <<<"$BOOTED_BEFORE" || xcrun simctl shutdown "$id" 2>/dev/null || true
done
echo "check.sh: all passed"
