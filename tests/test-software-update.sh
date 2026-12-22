#!/bin/sh
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
TEMP=$(mktemp -d)
trap 'rm -rf "$TEMP"' EXIT HUP INT TERM
XRAY_UPDATE_ROOT="$TEMP/router"
XRAY_UPDATE_LIBRARY=1
. "$ROOT/source/payload/xray-software-update"
mkdir -p "$DIR" "$BASE/tmp" "$BASE/etc/config" "$BASE/etc/init.d" "$BASE/usr/libexec" "$BASE/usr/bin" "$TEMP/work"
WORK="$TEMP/work"
KEY="$TEMP/test.pub"
jsonfilter() { node "$ROOT/tests/jsonfilter-fixture.mjs" "$@"; }
openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -out "$TEMP/test.key" >/dev/null 2>&1
openssl pkey -in "$TEMP/test.key" -pubout -out "$KEY" >/dev/null 2>&1
printf '{"schema":1,"revision":14,"app":{"version":"1.0.0-r14","opkg":{"name":"app.ipk","url":"https://primary/app.ipk","api":"https://secondary/app.ipk"}},"podkop":{"version":"0.7.24"}}\n' > "$WORK/manifest.json"
openssl dgst -sha256 -sign "$TEMP/test.key" -out "$WORK/manifest.sig" "$WORK/manifest.json"
verify_manifest
cp "$WORK/manifest.json" "$TEMP/good.json"
printf ' ' >> "$WORK/manifest.json"
if verify_manifest >/dev/null 2>&1; then echo 'Tampered manifest accepted'; exit 1; fi
cp "$TEMP/good.json" "$WORK/manifest.json"
printf '15\n' > "$DIR/software-manifest-revision.txt"
if verify_manifest >/dev/null 2>&1; then echo 'Older manifest accepted'; exit 1; fi
printf '14\n' > "$DIR/software-manifest-revision.txt"
verify_manifest
echo 'Release signatures, modified metadata and manifest rollback: PASS'

printf 'DISTRIB_RELEASE=24.10.5\nDISTRIB_TARGET=mediatek/filogic\n' > "$BASE/etc/openwrt_release"
opkg() { :; }
pm_detect
[ "$PM:$EXT" = opkg:ipk ]
apk() { :; }
pm_detect
[ "$PM:$EXT" = apk:apk ]
unset -f apk
printf 'DISTRIB_RELEASE=23.05.6\nDISTRIB_TARGET=mediatek/filogic\n' > "$BASE/etc/openwrt_release"
if pm_detect >/dev/null 2>&1; then echo 'Unsupported branch accepted'; exit 1; fi
printf 'DISTRIB_RELEASE=24.10.5\nDISTRIB_TARGET=mediatek/filogic\n' > "$BASE/etc/openwrt_release"
pm_detect
echo 'opkg/APK detection and unsupported firmware rejection: PASS'

printf 'verified package bytes\n' > "$TEMP/package.ipk"
hash=$(sha256sum "$TEMP/package.ipk" | awk '{print $1}')
node -e 'const fs=require("fs");const p=process.argv[1];const d=JSON.parse(fs.readFileSync(p));d.app.opkg.sha256=process.argv[2];fs.writeFileSync(p,JSON.stringify(d))' "$WORK/manifest.json" "$hash"
curl() {
    out=''; url=''
    while [ "$#" -gt 0 ]; do
        case "$1" in -o) out=$2; shift 2 ;; https://*) url=$1; shift ;; *) shift ;; esac
    done
    case "$url" in https://primary/*) echo corrupt > "$out" ;; *) cp "$TEMP/package.ipk" "$out" ;; esac
}
download_package app.opkg "$WORK/download.ipk"
cmp "$TEMP/package.ipk" "$WORK/download.ipk"
if validate_hash "$TEMP/package.ipk" 0000000000000000000000000000000000000000000000000000000000000000; then exit 1; fi
echo 'Corrupt primary download rejected, authenticated fallback accepted: PASS'

configure 1 0 3 4
configure 1 0 3 4
[ "$(grep -c '# xray-software-update$' "$BASE/etc/crontabs/root")" = 1 ]
if configure 1 0 2 4 >/dev/null 2>&1; then exit 1; fi
if configure 1 0 3 '4;touch bad' >/dev/null 2>&1; then exit 1; fi
configure 0 0 1 4
if grep -q '# xray-software-update$' "$BASE/etc/crontabs/root"; then exit 1; fi
echo 'Schedule validation, deduplication and disabling: PASS'

mkdir "$VPN_LOCK"
printf '%s\n' "$$" > "$VPN_LOCK/pid"
if acquire_vpn_lock; then echo 'Live VPN check lock was bypassed'; exit 1; fi
rm -f "$VPN_LOCK/pid"; rmdir "$VPN_LOCK"

for service in xray dnsmasq podkop; do
    printf '#!/bin/sh\nexit 0\n' > "$BASE/etc/init.d/$service"
    chmod 755 "$BASE/etc/init.d/$service"
done
printf 'secret-subscription\n' > "$DIR/subscription-url.txt"
printf 'original-pinned-server\n' > "$DIR/config.json"
printf 'unchanged-compressed-core\n' > "$DIR/xray-core.tar.gz"
printf 'local-socks-config\n' > "$BASE/etc/config/podkop"
printf '#!/bin/sh\nexit 0\n' > "$BASE/usr/libexec/xray-subscription"
printf '1.0.0-r13\n' > "$DIR/software-version.txt"
printf '13\n' > "$DIR/software-revision.txt"
postcheck() { return 0; }
app_package_installed() { return 0; }
install_app_file() {
    printf '1.0.0-r14\n' > "$DIR/software-version.txt"
    printf '14\n' > "$DIR/software-revision.txt"
}
app_install
release_vpn_lock
[ "$(cat "$DIR/software-version.txt")" = 1.0.0-r14 ]
[ "$(cat "$DIR/config.json")" = original-pinned-server ]
[ "$(cat "$DIR/subscription-url.txt")" = secret-subscription ]
[ "$(cat "$DIR/xray-core.tar.gz")" = unchanged-compressed-core ]
echo 'Legacy migration retains subscription, pinned server, Podkop and Xray core: PASS'

printf '1.0.0-r13\n' > "$DIR/software-version.txt"
printf '13\n' > "$DIR/software-revision.txt"
install_app_file() {
    printf 'broken\n' > "$DIR/config.json"
    printf '1.0.0-r14\n' > "$DIR/software-version.txt"
    return 1
}
if app_install >/dev/null 2>&1; then echo 'Failed installation reported success'; exit 1; fi
release_vpn_lock
[ "$(cat "$DIR/config.json")" = original-pinned-server ]
[ "$(cat "$DIR/software-version.txt")" = 1.0.0-r13 ]
test -s "$DIR/software-update-paused.txt"
echo 'Failed package installation restores settings/files and pauses auto installs: PASS'

rm "$DIR/software-update-paused.txt"
check() { echo check >> "$TEMP/calls"; }
app_install() { echo app >> "$TEMP/calls"; }
podkop_install() { echo podkop >> "$TEMP/calls"; }
configure 1 0 3 4
now=$(date +%s)
printf '%s\n' $((now-2*86400)) > "$DIR/software-update-last-success.txt"
scheduled
test ! -e "$TEMP/calls"
printf '%s\n' $((now-4*86400)) > "$DIR/software-update-last-success.txt"
scheduled
[ "$(cat "$TEMP/calls")" = "$(printf 'check\napp')" ]
rm "$TEMP/calls"
configure 0 1 1 4
printf '0\n' > "$DIR/software-update-last-success.txt"
scheduled
[ "$(cat "$TEMP/calls")" = "$(printf 'check\npodkop')" ]
rm "$TEMP/calls"
printf 'paused\n' > "$DIR/software-update-paused.txt"
scheduled
test ! -e "$TEMP/calls"
echo 'Elapsed-day scheduling and separate opt-in for application/Podkop: PASS'
