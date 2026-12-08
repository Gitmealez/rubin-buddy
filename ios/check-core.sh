#!/bin/sh
# Check the iPhone app's shared logic against the repo's real lines.txt,
# frames, ios/quotes.txt and ios/actions.txt, with a plain macOS swiftc — no Xcode, no Simulator.
#
#   sh ios/check-core.sh
set -eu
here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

cat "$here/Shared/RickCore.swift" "$here/Shared/RickLife.swift" "$here/Tests/CoreChecks.swift" > "$work/main.swift"
swiftc -O "$work/main.swift" -o "$work/check"
"$work/check" "$repo/lines.txt" "$repo/frames" "$here/quotes.txt" "$here/actions.txt"
