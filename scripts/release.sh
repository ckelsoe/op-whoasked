#!/usr/bin/env bash
# Publishes a GitHub release of the version in scripts/Info.plist (tag v<version>):
# tests, builds and signs, notarizes and staples the app, then uploads a zip with release-notes/v<version>.md
# and the Sparkle feed (appcast.xml), signed with the key in the 1Password Environment "code-signing".
#   scripts/release.sh
# NOTARY_PROFILE names the notarytool keychain profile (default cfm-notary). Needs op, and the service account
# token in the login Keychain item kelsoe-code-signing.
# Run it from a clean main that is pushed: the tag goes on the commit GitHub has.
set -euo pipefail

cd "$(dirname "$0")/.."
profile="${NOTARY_PROFILE:-cfm-notary}"
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' scripts/Info.plist)
tag="v$version"
notes="release-notes/$tag.md"

[[ -f $notes ]] || { echo "Write $notes first." >&2; exit 1; }
[[ -z "$(git status --porcelain)" ]] || { echo "Commit your changes first." >&2; exit 1; }
[[ "$(git rev-parse HEAD)" == "$(git rev-parse '@{upstream}')" ]] || { echo "Push main first." >&2; exit 1; }
if gh release view "$tag" >/dev/null 2>&1; then
  echo "$tag is already released. Raise CFBundleShortVersionString in scripts/Info.plist." >&2
  exit 1
fi

scripts/bundle.sh
app="build.noindex/op-whoasked.app"
zip="build.noindex/op-whoasked-$version.zip"
sparkle=.build/artifacts/sparkle/Sparkle/bin
# The Sparkle key is in the 1Password Environment "code-signing". Check for it and the tools before notarizing.
# The code-signing service account opens it with no 1Password prompt; only op gets the account's token.
ed_key() {
  local token
  token=$(security find-generic-password -s kelsoe-code-signing -w) || return 1
  OP_SERVICE_ACCOUNT_TOKEN=$token op environment secret get SPARKLE_ED_PRIVATE_KEY --environment btgcww4afvvpxhocqozd36vthe --reveal --format json |
    plutil -extract value raw -o - -
}
[[ -x $sparkle/generate_appcast && -x $sparkle/sign_update ]] || { echo "Sparkle tools missing in $sparkle." >&2; exit 1; }
ed_key >/dev/null || { echo "Cannot read SPARKLE_ED_PRIVATE_KEY with op." >&2; exit 1; }

ditto -c -k --keepParent "$app" "$zip"
result=$(xcrun notarytool submit "$zip" --keychain-profile "$profile" --wait --timeout 30m --output-format json)
# notarytool exits 0 for a rejected submission too, so check the status.
if [[ "$(plutil -extract status raw -o - - <<<"$result")" != Accepted ]]; then
  echo "$result" >&2
  xcrun notarytool log "$(plutil -extract id raw -o - - <<<"$result")" --keychain-profile "$profile" >&2 || true
  exit 1
fi
xcrun stapler staple "$app"
spctl --assess --type execute --verbose "$app"
rm "$zip"
ditto -c -k --keepParent "$app" "$zip"

# Sparkle feed. A folder with only this zip gives one item: "latest" always serves the newest release's feed.
feed=build.noindex/appcast
rm -rf "$feed"
mkdir -p "$feed"
cp "$zip" "$feed/"
cp "$notes" "$feed/op-whoasked-$version.md"  # same name as the zip: the update window shows it
ed_key | "$sparkle/generate_appcast" --ed-key-file - --embed-release-notes --maximum-deltas 0 \
  --download-url-prefix "https://github.com/ckelsoe/op-whoasked/releases/download/$tag/" "$feed"
rm -rf ~/Library/Caches/Sparkle_generate_appcast  # unpacked copies of the app (one app icon)
url=$(sed -n 's/.*url="\([^"]*\)".*/\1/p' "$feed/appcast.xml")
[[ $url == "https://github.com/ckelsoe/op-whoasked/releases/download/$tag/op-whoasked-$version.zip" ]] ||
  { echo "$feed/appcast.xml must have one item, for this release's zip. It links to: $url" >&2; exit 1; }
signature=$(sed -n 's/.*sparkle:edSignature="\([^"]*\)".*/\1/p' "$feed/appcast.xml")
ed_key | "$sparkle/sign_update" --ed-key-file - --verify "$feed/op-whoasked-$version.zip" "$signature"

gh release create "$tag" "$feed/op-whoasked-$version.zip" "$feed/appcast.xml" --target "$(git rev-parse HEAD)" \
  --title "op-whoasked $version" --notes-file "$notes"
rm -rf "$app"  # one app icon: the build copy does not stay
echo "Released $tag"
