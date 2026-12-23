#!/bin/sh
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
APK=${APK_TOOL:-apk}
NAME=xray-podkop-subscription-universal
VERSION=1.0.0-r16
[ "$(cat "$ROOT/source/payload/software-version.txt")" = "$VERSION" ] || {
    echo 'Build version does not match the application marker.' >&2; exit 1;
}
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT HUP INT TERM
mkdir -p "$STAGE/root/usr/share/$NAME" "$STAGE/root/usr/libexec" "$STAGE/control"
cp "$ROOT/source/payload/"* "$STAGE/root/usr/share/$NAME/"
chmod 644 "$STAGE/root/usr/share/$NAME/"*
cp "$ROOT/source/setup" "$STAGE/root/usr/libexec/xray-subscription-setup"
chmod 755 "$STAGE/root/usr/libexec/xray-subscription-setup"
cp "$ROOT/source/postinst" "$ROOT/source/prerm" "$STAGE/control/"
chmod 755 "$STAGE/control/"*
installed_size=$(find "$STAGE/root" -type f -exec wc -c {} \; | awk '{s+=$1} END {print s+4096}')
cat > "$STAGE/control/control" <<EOF
Package: $NAME
Version: $VERSION
Architecture: all
Depends: libc, curl, ca-bundle, jsonfilter, luci-base, unzip, openssl-util
Installed-Size: $installed_size
License: MPL-2.0
Section: net
Description: Universal installer and updater for Xray Subscription and Podkop. Downloads the pinned CPU-specific Xray only on a fresh install.
EOF
printf '2.0\n' > "$STAGE/debian-binary"
COPYFILE_DISABLE=1 bsdtar --uid 0 --gid 0 --uname root --gname root --format ustar -czf "$STAGE/control.tar.gz" -C "$STAGE/control" .
COPYFILE_DISABLE=1 bsdtar --uid 0 --gid 0 --uname root --gname root --format ustar -czf "$STAGE/data.tar.gz" -C "$STAGE/root" .
COPYFILE_DISABLE=1 bsdtar --uid 0 --gid 0 --uname root --gname root --format ustar -czf "$ROOT/$NAME-$VERSION.ipk" -C "$STAGE" ./debian-binary ./control.tar.gz ./data.tar.gz
set --
[ -z "${SIGNING_KEY:-}" ] || set -- --sign "$SIGNING_KEY"
"$APK" mkpkg "$@" --files "$STAGE/root" --xattrs=no \
    --info "name:$NAME" --info "version:$VERSION" --info 'arch:noarch' \
    --info 'license:MPL-2.0' --info 'origin:xray-podkop-subscription' \
    --info 'depends:libc curl ca-bundle jsonfilter luci-base unzip openssl-util' \
    --info 'description:Universal Xray Subscription installer and updater for Podkop' \
    --script "post-install:$ROOT/source/postinst" \
    --script "post-upgrade:$ROOT/source/postinst" \
    --script "pre-deinstall:$ROOT/source/prerm" \
    --output "$ROOT/$NAME-$VERSION.apk"
echo 'Built universal APK (noarch) and IPK (all).'
