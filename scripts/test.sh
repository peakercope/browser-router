#!/bin/zsh
# Runs unit tests. With only Command Line Tools installed, the Swift Testing macro
# plugin lives in a subdirectory SwiftPM does not search, so point the compiler at it.
# Usage: ./scripts/test.sh [--filter <SuiteOrTarget>] [other swift test args]
set -euo pipefail
cd "${0:A:h}/.."
PLUGINS=/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing
if [[ -d $PLUGINS ]]; then
  swift test -Xswiftc -plugin-path -Xswiftc "$PLUGINS" "$@"
else
  swift test "$@"
fi
