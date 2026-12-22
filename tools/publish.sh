#!/bin/sh
# Run from a clean checkout after review. Requires gh, Node, OpenSSL and apk-tools 3.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$ROOT"
: "${SIGNING_KEY:?Set SIGNING_KEY to the private release key outside this repository}"
REPO=aleksPoliu/openwrt-xray-subscription
VERSION=$(cat source/payload/software-version.txt)
TAG="v$VERSION"
PODKOP_TAG=${PODKOP_TAG:-0.7.24}
NOTES="RELEASE-${VERSION##*-}.txt"
test -s "$NOTES"
TEMP=$(mktemp -d)
trap 'rm -rf "$TEMP"' EXIT HUP INT TERM
openssl pkey -in "$SIGNING_KEY" -pubout -out "$TEMP/public.pub"
cmp "$TEMP/public.pub" source/payload/update-key.pub
for test in tests/*.sh; do sh "$test"; done
sh build.sh
cp source/payload/xray-software-update "$TEMP/xray-software-update.sh"
gh api "repos/itdoginfo/podkop/releases/tags/$PODKOP_TAG" > "$TEMP/podkop.json"
draft=$(gh release view "$TAG" --repo "$REPO" --json isDraft --jq .isDraft 2>/dev/null || true)
case "$draft" in
    false) echo 'This version is already public; increase the version.' >&2; exit 1 ;;
    true) gh release edit "$TAG" --repo "$REPO" --target "$(git rev-parse HEAD)" ;;
    *) gh release create "$TAG" --repo "$REPO" --target "$(git rev-parse HEAD)" --draft \
        --title "Xray Subscription $VERSION" --notes-file "$NOTES" ;;
esac
gh release upload "$TAG" --repo "$REPO" --clobber \
    "xray-podkop-subscription-universal-$VERSION.ipk" \
    "xray-podkop-subscription-universal-$VERSION.apk" \
    "$TEMP/xray-software-update.sh" install.sh source/payload/update-key.pub
release_id=$(gh api "repos/$REPO/releases" --jq ".[] | select(.tag_name == \"$TAG\") | .id")
gh api "repos/$REPO/releases/$release_id" > "$TEMP/release.json"
node tools/make-manifest.mjs "$TEMP/release.json" "$TEMP/podkop.json"
openssl dgst -sha256 -sign "$SIGNING_KEY" -out updates/stable.sig updates/stable.json
openssl dgst -sha256 -verify source/payload/update-key.pub -signature updates/stable.sig updates/stable.json
sha256sum "xray-podkop-subscription-universal-$VERSION.apk" \
    "xray-podkop-subscription-universal-$VERSION.ipk" > SHA256SUMS
gh release upload "$TAG" --repo "$REPO" --clobber updates/stable.json updates/stable.sig SHA256SUMS
# Release assets must become available before advancing the stable pointer.
gh release edit "$TAG" --repo "$REPO" --draft=false --latest
git add updates/stable.json updates/stable.sig SHA256SUMS
git commit -m "Publish signed stable manifest for $VERSION"
git push origin HEAD:main
echo "Published: https://github.com/$REPO/releases/tag/$TAG"
