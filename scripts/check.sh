#!/usr/bin/env bash
# Local quality gate for native iOS repos. Run before every push. Set SCHEME/PROJECT.
set -euo pipefail
cd "$(dirname "$0")/.."
if [ -f project.yml ] && ! compgen -G "*.xcodeproj" >/dev/null; then echo "== xcodegen"; xcodegen generate --quiet; fi
PROJECT=${PROJECT:-$(ls -d *.xcodeproj | head -1)}
SCHEME=${SCHEME:-$(basename "$PROJECT" .xcodeproj)}
DEST="platform=iOS Simulator,name=${SIM:-iPhone 17}"
echo "== build"; xcodebuild -project "$PROJECT" -scheme "$SCHEME" -destination "$DEST" -quiet build
if [ "${SKIP_UI_TESTS:-0}" != 1 ] && xcodebuild -project "$PROJECT" -list | grep -qE "Tests$"; then
  echo "== tests"; xcodebuild -project "$PROJECT" -scheme "$SCHEME" -destination "$DEST" -quiet test
fi
command -v swiftlint >/dev/null && { echo "== swiftlint"; swiftlint --quiet --strict; }
echo "== secret scan"
if command -v gitleaks >/dev/null; then gitleaks detect --no-banner --redact; else echo "gitleaks not installed locally; CI runs the secret scan"; fi
xcrun simctl shutdown all 2>/dev/null || true
echo "check.sh: all passed"
