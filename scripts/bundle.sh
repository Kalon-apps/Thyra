#!/bin/sh
# Builds Thyra.app from the release binary.
#   scripts/bundle.sh [OUT_DIR]     (default: .build)
# Signs with $SIGN_IDENTITY ("-" is ad hoc, "self" is the self-signed certificate), else the first
# code-signing identity in the keychain, else the self-signed certificate.
# macOS ties permissions (Accessibility, Screen Recording) to the signature. An ad hoc signature changes with
# each build, so each install loses them. A certificate keeps them across updates.
# The self-signed certificate is made on first use, in its own keychain ($SIGN_KEYCHAIN). It holds no
# personal data. If that keychain is lost, the next build makes a new one and macOS asks one more time.
set -eu
cd "$(dirname "$0")/.."

OUT=${1:-.build}
APP="$OUT/Thyra.app"
BUNDLE_ID=${BUNDLE_ID:-dev.thyra.Thyra}

[ -f Vendor/Lua/onelua.c ] || git submodule update --init -- Vendor/Lua
swift build -c release --product thyra
BIN="$(swift build -c release --show-bin-path)/thyra"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/thyra"
cp assets/Unicode-LICENSE.txt assets/Lua-LICENSE.txt "$APP/Contents/Resources/"
cp -R plugins "$APP/Contents/Resources/"
# Standalone Lua for user commands on Macs without a package manager.
mkdir -p "$APP/Contents/Helpers"
xcrun clang -O2 -mmacosx-version-min=13.0 -DLUA_USE_POSIX Vendor/Lua/onelua.c -o "$APP/Contents/Helpers/lua"

cp -R assets/AppIcon.icns assets/marks "$APP/Contents/Resources/"

BUILD=$(git rev-list --count HEAD 2>/dev/null || echo 1)
COMMIT=$(git rev-parse --short HEAD 2>/dev/null || echo unknown)
cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Thyra</string>
  <key>CFBundleDisplayName</key><string>Thyra</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleExecutable</key><string>thyra</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.0.2</string>
  <key>CFBundleVersion</key><string>$BUILD</string>
  <key>ThyraCommit</key><string>$COMMIT</string>
  <key>ThyraCommandKeys</key><string>name description run symbol app words argument output cwd timeout confirm choices search_choices</string>
  <key>ThyraActionKeys</key><string>title url copy run</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict>
  <key>NSAppleEventsUsageDescription</key><string>Thyra controls Spotify playback for the Spotify commands and reads the Finder selection for Taildrop, and has Finder empty the Trash for macos:empty_trash.</string>
  <key>NSBluetoothAlwaysUsageDescription</key><string>Thyra uses Bluetooth to list paired devices and connect or disconnect them.</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSHumanReadableCopyright</key><string>© 2026 Sylvan Franklin, Swarnim114. MIT licence. Based on raymarch by Sylvan Franklin, who did not make this version and does not support it.</string>
  <key>NSLocationUsageDescription</key><string>Thyra needs your location only because macOS gives Wi-Fi network names to apps with it, for the wifi commands.</string>
  <key>NSLocationWhenInUseUsageDescription</key><string>Thyra needs your location only because macOS gives Wi-Fi network names to apps with it, for the wifi commands.</string>
</dict>
</plist>
EOF

SELF_NAME="Thyra Self-Signed"
KEYCHAIN=${SIGN_KEYCHAIN:-$HOME/Library/Keychains/thyra-signing.keychain-db}
KEYCHAIN_PASS=thyra   # not a secret: the keychain holds only this certificate

# Makes the self-signed certificate if it is not there, and unlocks its keychain.
self_signed() {
  if ! security find-identity -p codesigning "$KEYCHAIN" 2>/dev/null | grep -q "$SELF_NAME"; then
    T=$(mktemp -d)
    cat > "$T/cnf" <<EOF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $SELF_NAME
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
EOF
    # The system openssl (LibreSSL): its PKCS12 is one that security can read.
    /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 7300 -config "$T/cnf" -keyout "$T/key" -out "$T/crt" 2>/dev/null
    /usr/bin/openssl pkcs12 -export -inkey "$T/key" -in "$T/crt" -name "$SELF_NAME" -out "$T/id.p12" -passout "pass:$KEYCHAIN_PASS"
    rm -f "$KEYCHAIN"
    security create-keychain -p "$KEYCHAIN_PASS" "$KEYCHAIN"
    security set-keychain-settings "$KEYCHAIN"   # no lock after a time
    security import "$T/id.p12" -f pkcs12 -k "$KEYCHAIN" -P "$KEYCHAIN_PASS" -T /usr/bin/codesign >/dev/null
    # Lets codesign use the key with no dialog.
    security set-key-partition-list -S apple-tool:,apple: -s -k "$KEYCHAIN_PASS" "$KEYCHAIN" >/dev/null
    rm -rf "$T"
    echo "bundle: made the certificate \"$SELF_NAME\" in $KEYCHAIN; macOS asks for each permission one more time" >&2
  fi
  security unlock-keychain -p "$KEYCHAIN_PASS" "$KEYCHAIN"
}

IDENTITY=${SIGN_IDENTITY:-$(security find-identity -v -p codesigning 2>/dev/null | awk 'NR==1 && $2 ~ /^[0-9A-F]+$/ {print $2}')}
case "${IDENTITY:-self}" in
  self) self_signed; IDENTITY="$SELF_NAME"
        set -- --keychain "$KEYCHAIN" ;;
  -)    echo "bundle: signing ad hoc (permissions reset on every install)" >&2
        set -- ;;
  *)    set -- ;;
esac
for target in "$APP/Contents/Helpers/lua" "$APP"; do
  codesign --force --options runtime --sign "$IDENTITY" "$@" "$target"
done
echo "$APP"
