#!/bin/sh
# The same entry point installs new routers and migrates older manual installs.
set -eu
umask 077
[ "$(id -u)" = 0 ] || { echo 'Run this command as root on the router.' >&2; exit 1; }
[ -f /etc/openwrt_release ] || { echo 'This installer requires OpenWrt.' >&2; exit 1; }
. /etc/openwrt_release
case "$DISTRIB_RELEASE" in 24.10.*|25.12.*) ;; *) echo 'Supported OpenWrt branches: 24.10 and 25.12.' >&2; exit 1 ;; esac
if command -v apk >/dev/null 2>&1; then PM=apk
elif command -v opkg >/dev/null 2>&1; then PM=opkg
else echo 'No supported package manager found.' >&2; exit 1; fi

deps=''
command -v curl >/dev/null 2>&1 || deps="$deps curl"
command -v openssl >/dev/null 2>&1 || deps="$deps openssl-util"
command -v jsonfilter >/dev/null 2>&1 || deps="$deps jsonfilter"
command -v unzip >/dev/null 2>&1 || deps="$deps unzip"
[ -s /etc/ssl/certs/ca-certificates.crt ] || deps="$deps ca-bundle"
if [ -n "$deps" ]; then
    echo "Installing required tools from configured OpenWrt repositories:$deps"
    "$PM" update
    # Intentional splitting: only the fixed package names above are used.
    if [ "$PM" = apk ]; then apk add $deps; else opkg install $deps; fi
fi
WORK=$(mktemp -d /tmp/xray-bootstrap.XXXXXX)
trap 'rm -rf "$WORK"' EXIT
trap 'exit 1' HUP INT TERM
cat > "$WORK/key.pub" <<'PUBLIC_KEY'
-----BEGIN PUBLIC KEY-----
MIIBojANBgkqhkiG9w0BAQEFAAOCAY8AMIIBigKCAYEA1XaQvnANrgYZqaCDilwO
vvDqhcR9tZbZX1wPh3kuw6AgwpCxOj3D80AabNb6NY24B899v8LT+J+UOHol5rQK
r27wI3DMy2K1D9eiUOyoLy0U+4l02cyWWvwBP6zz/A4+fu3h3DcEO4DKzQTOCUH2
DuH11/mYRRroui46VRrkUmnsNqgRQMZFFb7jxoAP8DaZMEf+egVuvppqyeaZh/Tp
M4FaKhSxGl4M/uOvqmQoAzkBvcEFxnJCU3AObWmGw9PBD75NU6Ch0e7eUcpwyycD
+psmgfCkEZWJJ83dDhTzAK2m/0O29FXi1g1d9W/1AM5IfpLhZfYb4T6mSfJwFDKS
zeWzVu0YeNz0eCq3AXkGqfSKesCpoCfcbTRWcR+lHGztjOwXOgNCuD1sNqAMCvQz
JVvFqdZXs1aQYQzWwzhkK8bOB9h6C1KdF47fYKbl+0tiRoVJ4XixZ9C/ExBzCzC4
barEVlvTREhNgCn6j2MNweXXi/bOzgJHukUsZWFFbKmzAgMBAAE=
-----END PUBLIC KEY-----
PUBLIC_KEY
fetch() {
    curl -fsSL --connect-timeout 8 --max-time 60 --max-filesize 2097152 \
        -H 'Accept: application/vnd.github.raw+json' "$1" -o "$2"
}
valid=0
for endpoint in \
    https://raw.githubusercontent.com/aleksPoliu/openwrt-xray-subscription/main/updates \
    https://api.github.com/repos/aleksPoliu/openwrt-xray-subscription/contents/updates; do
    if fetch "$endpoint/stable.json" "$WORK/manifest.json" &&
       fetch "$endpoint/stable.sig" "$WORK/manifest.sig" &&
       openssl dgst -sha256 -verify "$WORK/key.pub" -signature "$WORK/manifest.sig" "$WORK/manifest.json"; then
        valid=1; break
    fi
done
[ "$valid" = 1 ] || { echo 'Cannot obtain an authenticated release. Check DNS, clock and Internet access.' >&2; exit 1; }
[ "$(jsonfilter -i "$WORK/manifest.json" -e '@.schema')" = 1 ] || exit 1
hash=$(jsonfilter -i "$WORK/manifest.json" -e '@.bootstrap.sha256')
case "$hash" in ''|*[!a-f0-9]*) exit 1 ;; esac
[ "${#hash}" -eq 64 ] || exit 1
for entry in url api; do
    url=$(jsonfilter -i "$WORK/manifest.json" -e "@.bootstrap.$entry")
    case "$url" in https://*) ;; *) continue ;; esac
    if curl -fsSL --connect-timeout 8 --max-time 60 --max-filesize 2097152 \
        -H 'Accept: application/octet-stream' "$url" -o "$WORK/updater.sh" &&
       [ "$(sha256sum "$WORK/updater.sh" | awk '{ print $1 }')" = "$hash" ]; then
        /bin/sh -n "$WORK/updater.sh"
        echo 'Release verified. Installing/updating Xray Subscription...'
        XRAY_UPDATE_KEY="$WORK/key.pub" /bin/sh "$WORK/updater.sh" bootstrap
        exit $?
    fi
done
echo 'Could not download the verified installer.' >&2
exit 1
