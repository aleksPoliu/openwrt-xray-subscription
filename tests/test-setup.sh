#!/bin/sh
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
WORKDIR=$(mktemp -d)
trap 'rm -rf "$WORKDIR"' EXIT HUP INT TERM
export XRAY_SETUP_LIBRARY=1
. "$ROOT/source/setup"

assert_asset() {
    actual=$(select_asset "$1" "$2")
    [ "$actual" = "$3" ] || { echo "Bad CPU mapping: $1 / $2 -> $actual" >&2; exit 1; }
    awk -F '\t' -v name="$actual" '$1==name {found=1} END {exit !found}' "$ROOT/source/payload/xray-assets.tsv"
}
assert_asset aarch64_cortex-a53 aarch64 Xray-linux-arm64-v8a.zip
assert_asset aarch64_generic aarch64 Xray-linux-arm64-v8a.zip
assert_asset arm_cortex-a7_neon-vfpv4 armv7l Xray-linux-arm32-v7a.zip
assert_asset arm_arm1176jzf-s_vfp armv6l Xray-linux-arm32-v6.zip
assert_asset arm_xscale armv5tel Xray-linux-arm32-v5.zip
assert_asset x86_64 x86_64 Xray-linux-64.zip
assert_asset i386_pentium4 i686 Xray-linux-32.zip
assert_asset mipsel_24kc mips Xray-linux-mips32le.zip
assert_asset mips_24kc mips Xray-linux-mips32.zip
assert_asset mips64el_mips64_octeon mips64 Xray-linux-mips64le.zip
assert_asset mips64_octeonplus mips64 Xray-linux-mips64.zip
assert_asset riscv64_riscv64 riscv64 Xray-linux-riscv64.zip
assert_asset loongarch64_generic loongarch64 Xray-linux-loong64.zip
assert_asset powerpc64le ppc64le Xray-linux-ppc64le.zip
assert_asset powerpc64 ppc64 Xray-linux-ppc64.zip
assert_asset s390x s390x Xray-linux-s390x.zip
if select_asset unsupported sparc >/dev/null; then
    echo 'Unsupported CPU was accepted' >&2
    exit 1
fi

ROOTFS="$WORKDIR/root"
XRAY_DIR="$ROOTFS/etc/xray"
mkdir -p "$ROOTFS/usr/bin" "$ROOTFS/usr/libexec" "$ROOTFS/etc/init.d" "$XRAY_DIR"
check_existing
[ "$INSTALL_CORE" -eq 1 ]
printf '#!/bin/sh\nexit 0\n' > "$ROOTFS/usr/bin/xray"
chmod 755 "$ROOTFS/usr/bin/xray"
if (check_existing) >/dev/null 2>&1; then
    echo 'Incomplete existing installation was overwritten' >&2
    exit 1
fi
printf '#!/bin/sh\nexit 0\n' > "$ROOTFS/etc/init.d/xray"
chmod 755 "$ROOTFS/etc/init.d/xray"
if (check_existing) >/dev/null 2>&1; then
    echo 'Unrelated Xray was accepted for overwrite' >&2
    exit 1
fi
printf '#!/bin/sh\nexit 0\n' > "$ROOTFS/usr/libexec/xray-subscription"
chmod 755 "$ROOTFS/usr/libexec/xray-subscription"
printf '{}\n' > "$XRAY_DIR/config.json"
check_existing
[ "$INSTALL_CORE" -eq 0 ]
echo 'CPU mappings, fresh install, existing update and overwrite guards: PASS'

(
    ROOTFS="$WORKDIR/fresh"
    XRAY_DIR="$ROOTFS/etc/xray"
    PAYLOAD="$ROOTFS/usr/share/xray-podkop-subscription-universal"
    LOCK="$ROOTFS/tmp/setup.lock"
    FIXTURE="$WORKDIR/archive"
    mkdir -p "$ROOTFS/tmp" "$ROOTFS/proc" "$ROOTFS/etc/init.d" "$PAYLOAD" "$FIXTURE"
    cp "$ROOT/source/payload/"* "$PAYLOAD/"
    printf '#!/bin/sh\nexit 0\n' > "$ROOTFS/etc/init.d/podkop"
    chmod 755 "$ROOTFS/etc/init.d/podkop"
    printf '#!/bin/sh\nprintf "Xray test fixture\\n"\n' > "$FIXTURE/xray"
    printf 'Test license\n' > "$FIXTURE/LICENSE"
    printf 'MemAvailable: 524288 kB\n' > "$ROOTFS/proc/meminfo"
    bsdtar --format zip -cf "$FIXTURE/core.zip" -C "$FIXTURE" xray LICENSE
    hash=$(sha256sum "$FIXTURE/core.zip" | awk '{print $1}')
    bytes=$(wc -c < "$FIXTURE/core.zip" | tr -d ' ')
    printf 'Xray-linux-arm64-v8a.zip\t123\t%s\t%s\n' "$hash" "$bytes" > "$PAYLOAD/xray-assets.tsv"
    package_arch() { echo aarch64_cortex-a53; }
    uname() { echo aarch64; }
    curl() {
        output=''
        while [ "$#" -gt 0 ]; do
            case "$1" in -o) output=$2; shift 2 ;; *) shift ;; esac
        done
        cp "$FIXTURE/core.zip" "$output"
    }
    jsonfilter() { return 0; }
    uci() { return 0; }
    configure_services() { touch "$ROOTFS/services-configured"; }
    main
    test -s "$XRAY_DIR/xray-core.tar.gz"
    test -x "$ROOTFS/usr/bin/xray"
    test -x "$ROOTFS/usr/libexec/xray-subscription"
    test -f "$ROOTFS/services-configured"
    cmp "$PAYLOAD/xray-subscription" "$ROOTFS/usr/libexec/xray-subscription"
    version=$(tr '.' '_' < "$PAYLOAD/software-version.txt")
    cmp "$PAYLOAD/subscription.js" "$ROOTFS/www/luci-static/resources/view/xray-xhttp/subscription-$version.js"
    grep -q "xray-xhttp/subscription-$version" "$ROOTFS/usr/share/luci/menu.d/luci-app-xray-subscription.json"
    cmp "$FIXTURE/LICENSE" "$ROOTFS/usr/share/licenses/xray-podkop-subscription/LICENSE.Xray"
    [ "$(tar -tzf "$XRAY_DIR/xray-core.tar.gz")" = xray ]

    printf 'Fresh setup extraction, license and atomic file installation: PASS\n'

    printf 'Xray-linux-arm64-v8a.zip\t123\t0000000000000000000000000000000000000000000000000000000000000000\t%s\n' "$bytes" > "$PAYLOAD/xray-assets.tsv"
    if (download_core) >/dev/null 2>&1; then
        echo 'A corrupt archive was accepted' >&2
        exit 1
    fi
    echo 'Corrupt Xray archives are rejected: PASS'
)

(
    ROOTFS="$WORKDIR/legacy-ui"
    WORK="$WORKDIR/legacy-work"
    PAYLOAD="$ROOT/source/payload"
    mkdir -p "$ROOTFS/usr/share/luci/menu.d" "$WORK"
    cat > "$ROOTFS/usr/share/luci/menu.d/luci-app-xray-xhttp.json" <<'MENU'
{"admin/services/xray-xhttp":{"title":"Xray XHTTP","action":{"type":"view","path":"xray-xhttp/main"}},"admin/services/xray-subscription":{"action":{"type":"view","path":"xray-xhttp/subscription-v2"}}}
MENU
    # Test-only host adapter; the real ucode helper is checked on OpenWrt.
    ucode() {
        node -e 'const fs=require("fs");let m=JSON.parse(fs.readFileSync(process.argv[1]));delete m["admin/services/xray-subscription"];console.log(JSON.stringify(m))' "$2"
    }
    install_luci_page
    node -e 'const fs=require("fs");let m=JSON.parse(fs.readFileSync(process.argv[1]));if(m["admin/services/xray-subscription"]||m["admin/services/xray-xhttp"].action.path!=="xray-xhttp/main")process.exit(1)' "$ROOTFS/usr/share/luci/menu.d/luci-app-xray-xhttp.json"
    version=$(tr '.' '_' < "$PAYLOAD/software-version.txt")
    grep -q "subscription-$version" "$ROOTFS/usr/share/luci/menu.d/luci-app-xray-subscription.json"
    node -e 'const fs=require("fs");const root=process.argv[1];const menu=JSON.parse(fs.readFileSync(root+"/usr/share/luci/menu.d/luci-app-xray-subscription.json"));const path=menu["admin/services/xray-subscription"].action.path.replace(/\./g,"/");if(!fs.existsSync(root+"/www/luci-static/resources/view/"+path+".js"))throw Error("LuCI class path does not resolve to an installed resource")' "$ROOTFS"
    install_luci_page
    echo 'Legacy duplicate route removed; XHTTP editor retained; versioned UI is idempotent: PASS'
)
