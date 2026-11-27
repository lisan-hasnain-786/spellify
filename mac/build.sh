#!/bin/bash
# Builds dist/Spellify.app.
# Signs with your first code signing identity if you have one, so that macOS keeps the
# Accessibility permission when you rebuild. Set SIGN_IDENTITY to choose, or "-" for ad hoc.
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release
binary="$(swift build -c release --show-bin-path)/Spellify"

# Assemble and sign in a temporary folder: synced folders such as Desktop add
# file attributes that codesign rejects.
staging="$(mktemp -d)"
trap 'rm -rf "$staging"' EXIT
app="$staging/Spellify.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$binary" "$app/Contents/MacOS/Spellify"
cp Info.plist "$app/Contents/Info.plist"
cp ../shared/rules.json "$app/Contents/Resources/rules.json"

identity="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk '/^ *[0-9]+\)/ { print $2; exit }')}"
xattr -cr "$app"
codesign --force --options runtime --sign "${identity:--}" "$app"
codesign --verify --strict "$app"

rm -rf dist/Spellify.app
mkdir -p dist
ditto "$app" dist/Spellify.app
echo "Built $PWD/dist/Spellify.app"
