#!/bin/sh
# Run test/suite.js in a separate VS Code instance with a throwaway profile (macOS paths by default).
set -e
here=$(cd "$(dirname "$0")/.." && pwd)
code=${VSCODE_BIN:-"/Applications/Visual Studio Code.app/Contents/MacOS/Code"}
tmp=${TMPDIR:-/tmp}/pyite-vscode-test
rm -rf "$tmp" && mkdir -p "$tmp/user" "$tmp/ext"
(cd "$here" && npx tsc -p .)
PYITE_TEST_OUT="$tmp/result.txt" "$code" --user-data-dir "$tmp/user" --extensions-dir "$tmp/ext" \
  --disable-workspace-trust --skip-welcome --skip-release-notes --new-window \
  --extensionDevelopmentPath="$here" --extensionTestsPath="$here/test/suite.js"
cat "$tmp/result.txt"
