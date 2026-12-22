#!/bin/zsh
# Runs the tests against the models inside the built app (run ./build.sh first).
set -euo pipefail
cd "${0:A:h}"
# With Command Line Tools alone SwiftPM does not always find the Swift Testing macros.
PLUGINS="$(xcode-select -p)/usr/lib/swift/host/plugins/testing"
FLAGS=()
[[ -d $PLUGINS ]] && FLAGS=(-Xswiftc -plugin-path -Xswiftc "$PLUGINS")
swift test $FLAGS "$@"
