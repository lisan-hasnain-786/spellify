#!/bin/bash
# Builds Spellify, copies it to your Applications folder and opens it.
set -euo pipefail
cd "$(dirname "$0")"

./build.sh
destination="${DESTINATION:-/Applications}"
pkill -x Spellify 2>/dev/null || true
rm -rf "$destination/Spellify.app"
ditto dist/Spellify.app "$destination/Spellify.app"
xattr -cr "$destination/Spellify.app"
open "$destination/Spellify.app"
echo "Spellify is installed and running. Look for it in the menu bar."
