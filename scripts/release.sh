#!/bin/sh
# Publishes a GitHub release of Raymarch.app and points the Homebrew tap's cask at it.
#   scripts/release.sh
# Needs a clean, pushed main and the gh CLI. The release is built with the default icon (not your
# config's) and signed with the self-signed certificate of scripts/bundle.sh: no personal certificate
# ends up in a public download, and macOS keeps the permissions across updates.
set -eu
cd "$(dirname "$0")/.."

TAP=${TAP:-SylvanFranklin/homebrew-raymarch}
# Named here because origin fetches from Tangled, so gh can't tell the repository from the remotes.
REPO=${REPO:-SylvanFranklin/raymarch}
[ -z "$(git status --porcelain)" ] || { echo "release: commit your changes first" >&2; exit 1; }
[ "$(git ls-remote origin refs/heads/main | cut -f1)" = "$(git rev-parse HEAD)" ] || {
  echo "release: push the release commit to origin/main first" >&2
  exit 1
}

OUT=.build/release-app
EMPTY=$(mktemp -d)
BUILD=$(XDG_CONFIG_HOME="$EMPTY" SIGN_IDENTITY=self scripts/bundle.sh "$OUT")
APP=$(echo "$BUILD" | tail -n 1)
# Check the actual signed modules and the standalone Lua helper before publishing.
codesign --verify --deep --strict "$APP"
XDG_CONFIG_HOME="$EMPTY" "$APP/Contents/MacOS/raymarch" --check >/dev/null
"$APP/Contents/Helpers/lua" -e 'assert(_VERSION == "Lua 5.4")'
rm -rf "$EMPTY"
VERSION=$(defaults read "$PWD/$APP/Contents/Info" CFBundleShortVersionString)
ZIP="$OUT/Raymarch-$VERSION.zip"
rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"
SHA=$(shasum -a 256 "$ZIP" | cut -d' ' -f1)

gh release create "v$VERSION" "$ZIP" -R "$REPO" --target "$(git rev-parse HEAD)" --title "Raymarch $VERSION" \
  --notes "brew tap sylvanfranklin/raymarch && brew trust sylvanfranklin/raymarch && brew install --cask raymarch"

# Point the cask at the new release.
WORK=$(mktemp -d)
gh repo clone "$TAP" "$WORK" -- -q
sed -i '' -e "s/^  version \".*\"/  version \"$VERSION\"/" -e "s/^  sha256 \".*\"/  sha256 \"$SHA\"/" "$WORK/Casks/raymarch.rb"
git -C "$WORK" commit -qam "raymarch $VERSION"
git -C "$WORK" push -q
rm -rf "$WORK"
echo "released $VERSION ($SHA)"
