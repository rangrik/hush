#!/usr/bin/env bash
set -euo pipefail

APP=dist/Hush.app
PLIST="$APP/Contents/Info.plist"
ZIP=dist/Hush-macOS.zip
APPCAST=dist/appcast.xml

validate_build() {
  local archs
  /usr/bin/codesign --verify --deep --strict "$APP"
  archs=$(xcrun lipo -archs "$APP/Contents/MacOS/Hush")
  [[ " $archs " == *' arm64 '* && " $archs " == *' x86_64 '* ]]
  [[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$PLIST")" == "$HUSH_MARKETING_VERSION" ]]
  [[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$PLIST")" == "$HUSH_BUILD_VERSION" ]]
}

required_settings=(
  APPLE_CERTIFICATE_P12_BASE64 APPLE_CERTIFICATE_PASSWORD
  APPLE_NOTARY_KEY_P8_BASE64 APPLE_NOTARY_KEY_ID APPLE_NOTARY_ISSUER_ID
  HUSH_UPDATE_PUBLIC_KEY HUSH_UPDATE_PRIVATE_KEY
)
missing=()
configured=0
for setting in "${required_settings[@]}"; do
  if [[ -n "${!setting:-}" ]]; then
    configured=$((configured + 1))
  else
    missing+=("$setting")
  fi
done

if [[ "$configured" == 0 ]]; then
  unset HUSH_ENABLE_UPDATER HUSH_UPDATE_FEED_URL HUSH_UPDATE_PUBLIC_KEY HUSH_SIGN_IDENTITY HUSH_SIGN_KEYCHAIN
  ./script/build_and_run.sh --package
  validate_build
  printf 'signed_download=false\n' >> "$GITHUB_OUTPUT"
  exit 0
fi
if [[ "$configured" != "${#required_settings[@]}" ]]; then
  printf 'Complete the release signing configuration. Missing %s\n' "${missing[*]}" >&2
  exit 1
fi

umask 077
signing_dir=$(mktemp -d "${RUNNER_TEMP:?}/hush-signing.XXXXXX")
keychain="$signing_dir/hush.keychain-db"
cleanup() {
  /usr/bin/security delete-keychain "$keychain" >/dev/null 2>&1 || true
  rm -rf "$signing_dir"
}
trap cleanup EXIT

certificate="$signing_dir/developer-id.p12"
notary_key="$signing_dir/AuthKey.p8"
export HUSH_UPDATE_FEED_URL="${HUSH_UPDATE_FEED_URL:-$GITHUB_SERVER_URL/$GITHUB_REPOSITORY/releases/latest/download/appcast.xml}"

printf '%s' "$APPLE_CERTIFICATE_P12_BASE64" | /usr/bin/base64 -D > "$certificate"
printf '%s' "$APPLE_NOTARY_KEY_P8_BASE64" | /usr/bin/base64 -D > "$notary_key"
unset APPLE_CERTIFICATE_P12_BASE64 APPLE_NOTARY_KEY_P8_BASE64

keychain_password=$(/usr/bin/openssl rand -hex 32)
/usr/bin/security create-keychain -p "$keychain_password" "$keychain"
/usr/bin/security set-keychain-settings -lut 3600 "$keychain"
/usr/bin/security unlock-keychain -p "$keychain_password" "$keychain"
/usr/bin/security import "$certificate" -P "$APPLE_CERTIFICATE_PASSWORD" -T /usr/bin/codesign -t cert -f pkcs12 -k "$keychain"
/usr/bin/security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$keychain_password" "$keychain" >/dev/null
/usr/bin/security list-keychains -d user -s "$keychain"
rm -f "$certificate"
unset APPLE_CERTIFICATE_PASSWORD keychain_password

identities=$(/usr/bin/security find-identity -v -p codesigning "$keychain")
HUSH_SIGN_IDENTITY=$(awk -F '"' '/"Developer ID Application:/ { print $2; count++ } END { if (count != 1) exit 1 }' <<< "$identities") || {
  echo 'The signing certificate must contain exactly one valid Developer ID Application identity.' >&2
  exit 1
}
export HUSH_SIGN_IDENTITY HUSH_SIGN_KEYCHAIN="$keychain"

./script/build_and_run.sh --package
validate_build
[[ "$(/usr/libexec/PlistBuddy -c 'Print :SUFeedURL' "$PLIST")" == "$HUSH_UPDATE_FEED_URL" ]]
[[ "$(/usr/libexec/PlistBuddy -c 'Print :SUPublicEDKey' "$PLIST")" == "$HUSH_UPDATE_PUBLIC_KEY" ]]
[[ "$(/usr/libexec/PlistBuddy -c 'Print :SURequireSignedFeed' "$PLIST")" == true ]]
[[ "$(/usr/libexec/PlistBuddy -c 'Print :SUVerifyUpdateBeforeExtraction' "$PLIST")" == true ]]

notary_args=(--key "$notary_key" --key-id "$APPLE_NOTARY_KEY_ID" --issuer "$APPLE_NOTARY_ISSUER_ID")
notary_output="$signing_dir/notarization.json"
xcrun notarytool submit "$ZIP" "${notary_args[@]}" --wait --timeout 45m --output-format json > "$notary_output" || {
  if submission_id=$(jq -er '.id' "$notary_output"); then
    xcrun notarytool log "$submission_id" "${notary_args[@]}" || true
  fi
  exit 1
}
if ! jq -e '.status == "Accepted"' "$notary_output" >/dev/null; then
  submission_id=$(jq -er '.id' "$notary_output")
  xcrun notarytool log "$submission_id" "${notary_args[@]}"
  exit 1
fi
rm -f "$notary_key"
xcrun stapler staple "$APP"
xcrun stapler validate "$APP"
validate_build

rm -f "$ZIP"
/usr/bin/ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"

sparkle_bins=(.build/update-enabled/artifacts/*/Sparkle/bin)
sparkle_bin="${sparkle_bins[0]}"
if [[ ! -x "$sparkle_bin/generate_appcast" || ! -x "$sparkle_bin/sign_update" ]]; then
  # The full Sparkle release includes its release tools even if the SwiftPM binary does not.
  sparkle_version=2.10.1
  archive="$signing_dir/Sparkle.tar.xz"
  /usr/bin/curl --fail --location --silent --show-error \
    "https://github.com/sparkle-project/Sparkle/releases/download/$sparkle_version/Sparkle-$sparkle_version.tar.xz" \
    --output "$archive"
  printf '1a856d2a9edb8e628de88121d7be04cf0e2167f8641650b78fca00b14244cf27  %s\n' "$archive" | /usr/bin/shasum -a 256 --check
  tar -xf "$archive" -C "$signing_dir" bin/generate_appcast bin/sign_update
  sparkle_bin="$signing_dir/bin"
fi

archive_dir="$signing_dir/updates"
mkdir "$archive_dir"
cp "$ZIP" "$archive_dir/"
download_prefix="$GITHUB_SERVER_URL/$GITHUB_REPOSITORY/releases/download/v$HUSH_MARKETING_VERSION/"
printf '%s\n' "$HUSH_UPDATE_PRIVATE_KEY" | "$sparkle_bin/generate_appcast" \
  --ed-key-file - --maximum-deltas 0 --download-url-prefix "$download_prefix" \
  -o "$APPCAST" "$archive_dir"
printf '%s\n' "$HUSH_UPDATE_PRIVATE_KEY" | "$sparkle_bin/sign_update" --ed-key-file - --verify "$APPCAST"
unset HUSH_UPDATE_PRIVATE_KEY

# Check that the generated archive signature verifies with the app's embedded public key.
signature=$(/usr/bin/xmllint --xpath 'string(/rss/channel/item/enclosure/@*[local-name()="edSignature"])' "$APPCAST")
download_url=$(/usr/bin/xmllint --xpath 'string(/rss/channel/item/enclosure/@url)' "$APPCAST")
[[ "$download_url" == "${download_prefix}Hush-macOS.zip" ]]
swift - "$ZIP" "$signature" "$HUSH_UPDATE_PUBLIC_KEY" <<'SWIFT'
import CryptoKit
import Foundation

let arguments = CommandLine.arguments
let archive = try Data(contentsOf: URL(fileURLWithPath: arguments[1]), options: .mappedIfSafe)
guard let signature = Data(base64Encoded: arguments[2]),
      let publicKeyData = Data(base64Encoded: arguments[3]),
      let key = try? Curve25519.Signing.PublicKey(rawRepresentation: publicKeyData),
      key.isValidSignature(signature, for: archive) else {
    FileHandle.standardError.write(Data("The Sparkle archive signature does not match HUSH_UPDATE_PUBLIC_KEY.\n".utf8))
    exit(1)
}
SWIFT

(cd dist && /usr/bin/shasum -a 256 Hush-macOS.zip appcast.xml > SHA256SUMS.txt)
printf 'signed_download=true\n' >> "$GITHUB_OUTPUT"
