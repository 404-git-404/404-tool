#!/usr/bin/env bash
# shellcheck disable=SC2030,SC2031,SC2317,SC2329,SC2034,SC2016,SC1003,SC1091 # Subshell isolation, mocks and literal fixtures are intentional.
set -Eeuo pipefail

# Offline tests for menu option 9 (reinstall to official Debian 13). Nothing here touches the
# host's /boot, GRUB or network: every path is redirected into a temporary tree and every
# external command the flow needs is replaced by a function.

repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT

fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
# box_text <file>: every line with the box borders and the padding removed.
box_text() { sed -E 's/^[^ ]+ //; s/ +[^ ]+$//' "$1"; }

# Terminal output (prompts and re-ask hints) goes to a plain file instead of the real /dev/tty;
# every reply comes from a read_tty double. Removing the file simulates a missing terminal.
sed "s|/dev/tty|$work/tty|g" "$repo/debian-init.sh" >"$work/installer"
: >"$work/tty"

# Real keys: the dry-run preview and the paste flow run ssh-keygen on them.
command -v ssh-keygen >/dev/null 2>&1 || fail 'ssh-keygen is required'
ssh-keygen -q -t ed25519 -N '' -C fixture -f "$work/fixture-key" >/dev/null
pub=$(cat "$work/fixture-key.pub")
pub_fp=$(ssh-keygen -l -f "$work/fixture-key.pub")
ssh-keygen -q -t ed25519 -N '' -C pasted -f "$work/paste-key" >/dev/null
paste_pub=$(cat "$work/paste-key.pub")
paste_fp=$(ssh-keygen -l -f "$work/paste-key.pub")
ssh-keygen -q -t ed25519 -N '' -C second -f "$work/second-key" >/dev/null
second_pub=$(cat "$work/second-key.pub")

declare -A FAKE_ADDR4=() FAKE_ADDR6=()
FAKE_V4_ROUTE='' FAKE_V6_ROUTE='' FAKE_V6_GET=''
FAKE_GRUBENV="$work/grubenv"

install_fakes() {
  reinstall_ip() {
    local IFS=' '
    case "$*" in
      '-4 route show default') printf '%s' "$FAKE_V4_ROUTE" ;;
      '-6 route show default') printf '%s' "$FAKE_V6_ROUTE" ;;
      '-4 -o addr show scope global dev '*) printf '%s' "${FAKE_ADDR4[${*: -1}]:-}" ;;
      '-6 -o addr show scope global dev '*) printf '%s' "${FAKE_ADDR6[${*: -1}]:-}" ;;
      '-6 route get '*) printf '%s' "$FAKE_V6_GET" ;;
      *) return 1 ;;
    esac
  }
  grub-editenv() {
    case "${1:-}:${2:-}" in
      list:) cat -- "$FAKE_GRUBENV" 2>/dev/null || true ;;
      -:unset) sed -i "/^${3}=/d" "$FAKE_GRUBENV" ;;
      *) return 1 ;;
    esac
  }
  # The key this SSH session logged in with: FAKE_SESSION_FP, or unknown when it is empty.
  audit_session_key() {
    [[ -n "${FAKE_SESSION_FP:-}" ]] || return 1
    printf '%s\n' "$FAKE_SESSION_FP"
  }
}

# Point every reinstall path into $1.
use_paths() {
  local base=$1
  mkdir -p "$base/boot/grub" "$base/sys"
  REINSTALL_SYS_ROOT="$base/sys"
  REINSTALL_BOOT_DIR="$base/boot/404-reinstall"
  REINSTALL_BOOT_TMP_DIR="$base/boot/404-reinstall.tmp"
  REINSTALL_GRUB_CFG="$base/boot/grub/grub.cfg"
  REINSTALL_CUSTOM_CFG="$base/boot/grub/custom.cfg"
  REINSTALL_CUSTOM_BAK="$base/boot/grub/custom.cfg.404bak"
  FAKE_GRUBENV="$base/boot/grub/grubenv"
}

# Fixed host state using documentation addresses only (RFC 5737 / RFC 3849).
use_host() {
  REINSTALL_HOST='vps-test' REINSTALL_NEW_HOST='vps-test' REINSTALL_HOST_VALID=true REINSTALL_DISK='vda' REINSTALL_DISK_SECTORS=83886080 REINSTALL_DISK_SIZE='40G'
  REINSTALL_GRUB_FS='ext2'
  REINSTALL_V4_MODE='static' REINSTALL_V4_IFACE='eth0' REINSTALL_V4_ADDR='203.0.113.10' REINSTALL_V4_PREFIX='32'
  REINSTALL_V4_NETMASK='255.255.255.255' REINSTALL_V4_GW='198.51.100.1' REINSTALL_V4_MAC='02:00:00:00:00:01'
  REINSTALL_V6_MODE='static' REINSTALL_V6_IFACE='eth1' REINSTALL_V6_ADDR='2001:db8:1::a/64'
  REINSTALL_V6_GW='2001:db8:ff::1' REINSTALL_V6_EXTRA='' REINSTALL_V6_MAC='02:00:00:00:00:02'
  REINSTALL_KEYS=("$pub") REINSTALL_KEY_FPS=("$pub_fp") REINSTALL_KEY_HAS_OPTS=(false)
  REINSTALL_ROOT_HASH='$6$fixture$hash'
  REINSTALL_ROOT_PASS='FixturePassword12345'
}

# expect_ok <name> <fn>: run fn in a fresh subshell with the script loaded; it must succeed.
expect_ok() {
  local name=$1 out rc
  shift
  set +e
  out=$( (source "$work/installer"; trap - EXIT ERR HUP INT TERM; install_fakes; "$@") 2>&1 )
  rc=$?
  set -e
  (( rc == 0 )) || { printf '%s\n' "$out" >&2; fail "$name (rc=$rc)"; }
  printf '%s\n' "$out" >"$work/last.out"
}

# expect_die <name> <message> <fn>: fn must fail and print message.
expect_die() {
  local name=$1 msg=$2 out rc
  shift 2
  set +e
  out=$( (source "$work/installer"; trap - EXIT ERR HUP INT TERM; install_fakes; "$@") 2>&1 )
  rc=$?
  set -e
  (( rc != 0 )) || { printf '%s\n' "$out" >&2; fail "$name: expected failure"; }
  grep -Fq -- "$msg" <<<"$out" || { printf '%s\n' "$out" >&2; fail "$name: missing [$msg]"; }
  printf '%s\n' "$out" >"$work/last.out"
}

# A scripted terminal: REPLIES answer read_tty in order and every prompt is logged to
# paste.prompts; reply numbers (1-based) listed in PASTE_MULTI behave as if more pasted lines
# followed and were discarded. Running out of replies fails, so a re-ask loop cannot hang.
paste_fakes() {
  REPLY_I=0
  : >"$work/paste.prompts"
  read_tty() {
    (( REPLY_I < ${#REPLIES[@]} )) || fail "unexpected prompt: $1"
    printf '%s\n' "$1" >>"$work/paste.prompts"
    printf -v "$2" '%s' "${REPLIES[REPLY_I]}"
    REPLY_I=$((REPLY_I + 1))
  }
  reinstall_drain_tty() { [[ " ${PASTE_MULTI:-} " == *" $REPLY_I "* ]]; }
}

disk_prompt='确认重装 vps-test？整块磁盘将被清空 [y/n] '
pass_prompt='已保存 root 密码，开始重装？ [y/n] '
keys_prompt='回车 = 全部保留；输入编号 = 去掉这几把（空格分隔）；输入 r = 替换为新公钥: '
unknown_keys_prompt='回车 = 全部保留；输入 r = 替换为新公钥: '
confirm_tty() {
  REPLIES=('' y y)
  paste_fakes
}

# ---- 1. IPv4 parsing ----------------------------------------------------------

t_v4_slash32_onlink() {
  FAKE_V4_ROUTE='default via 198.51.100.1 dev eth0 onlink'
  FAKE_ADDR4[eth0]='2: eth0    inet 203.0.113.10/32 scope global eth0\       valid_lft forever preferred_lft forever'
  reinstall_check_ipv4
  [[ "$REINSTALL_V4_MODE" == static && "$REINSTALL_V4_ADDR" == 203.0.113.10 && "$REINSTALL_V4_PREFIX" == 32 ]] || fail "v4 /32: $REINSTALL_V4_MODE $REINSTALL_V4_ADDR/$REINSTALL_V4_PREFIX"
  [[ "$REINSTALL_V4_NETMASK" == 255.255.255.255 && "$REINSTALL_V4_GW" == 198.51.100.1 && "$REINSTALL_V4_IFACE" == eth0 ]] || fail 'v4 /32 mask/gw/iface'
}
expect_ok 'IPv4 /32 with off-link gateway' t_v4_slash32_onlink

t_v4_slash24_same() {
  FAKE_V4_ROUTE='default via 192.0.2.1 dev ens3 proto static'
  FAKE_ADDR4[ens3]='2: ens3    inet 192.0.2.10/24 brd 192.0.2.255 scope global ens3\       valid_lft forever preferred_lft forever'
  reinstall_check_ipv4
  [[ "$REINSTALL_V4_MODE" == static && "$REINSTALL_V4_NETMASK" == 255.255.255.0 && "$REINSTALL_V4_IFACE" == ens3 ]] || fail 'v4 /24'
}
expect_ok 'IPv4 /24 with on-link gateway' t_v4_slash24_same

t_v4_slash24_offlink() {
  FAKE_V4_ROUTE='default via 198.51.100.1 dev eth0 onlink'
  FAKE_ADDR4[eth0]='2: eth0    inet 192.0.2.10/24 brd 192.0.2.255 scope global eth0'
  reinstall_check_ipv4
}
expect_die 'IPv4 non-/32 with off-link gateway' '无法重装：IPv4 网关不在本网段' t_v4_slash24_offlink

t_v4_dynamic() {
  FAKE_V4_ROUTE='default via 192.0.2.1 dev eth0 proto dhcp src 192.0.2.50 metric 100'
  FAKE_ADDR4[eth0]='2: eth0    inet 192.0.2.50/24 metric 100 brd 192.0.2.255 scope global dynamic eth0\       valid_lft 86000sec preferred_lft 86000sec'
  reinstall_check_ipv4
  [[ "$REINSTALL_V4_MODE" == dhcp ]] || fail "v4 dynamic -> $REINSTALL_V4_MODE"
}
expect_ok 'IPv4 dynamic becomes dhcp' t_v4_dynamic

t_v4_two_routes() {
  FAKE_V4_ROUTE=$'default via 192.0.2.1 dev eth0\ndefault via 192.0.2.2 dev eth1'
  reinstall_check_ipv4
}
expect_die 'IPv4 two default routes' '无法重装：IPv4 默认路由必须恰好 1 条（当前 2 条）' t_v4_two_routes

t_v4_none() { FAKE_V4_ROUTE=''; reinstall_check_ipv4; }
expect_die 'IPv4 no default route' '无法重装：IPv4 默认路由必须恰好 1 条（当前 0 条）' t_v4_none

# ---- 2. IPv6 parsing ----------------------------------------------------------

t_v6_static_extra() {
  FAKE_V6_ROUTE='default via 2001:db8:ff::1 dev eth0 metric 1024 onlink pref medium'
  FAKE_ADDR6[eth0]=$'2: eth0    inet6 2001:db8:1::a/64 scope global \\       valid_lft forever preferred_lft forever\n2: eth0    inet6 2001:db8:1::b/64 scope global \\       valid_lft forever preferred_lft forever'
  FAKE_V6_GET='2001:4860:4860::8888 from :: via 2001:db8:ff::1 dev eth0 proto static src 2001:db8:1::b metric 1024 pref medium'
  reinstall_check_ipv6
  [[ "$REINSTALL_V6_MODE" == static && "$REINSTALL_V6_ADDR" == 2001:db8:1::b/64 ]] || fail "v6 primary: $REINSTALL_V6_MODE $REINSTALL_V6_ADDR"
  [[ "$REINSTALL_V6_EXTRA" == 2001:db8:1::a/64 && "$REINSTALL_V6_GW" == 2001:db8:ff::1 ]] || fail "v6 extra: [$REINSTALL_V6_EXTRA]"
}
expect_ok 'IPv6 static with extra address' t_v6_static_extra

t_v6_three_addrs() {
  FAKE_V6_ROUTE='default via 2001:db8:ff::1 dev eth0 onlink'
  FAKE_ADDR6[eth0]=$'2: eth0    inet6 2001:db8:1::a/64 scope global\n2: eth0    inet6 2001:db8:1::b/64 scope global\n2: eth0    inet6 2001:db8:1::c/64 scope global'
  FAKE_V6_GET=''
  reinstall_check_ipv6
  [[ "$REINSTALL_V6_ADDR" == 2001:db8:1::a/64 && "$REINSTALL_V6_EXTRA" == '2001:db8:1::b/64 2001:db8:1::c/64' ]] || fail "v6 extras joined: [$REINSTALL_V6_EXTRA]"
}
expect_ok 'IPv6 extra addresses are space separated' t_v6_three_addrs

t_v6_temporary() {
  FAKE_V6_ROUTE='default via fe80::1 dev eth0 proto ra metric 1024 expires 1700sec pref medium'
  FAKE_ADDR6[eth0]=$'2: eth0    inet6 2001:db8:1:0:1234:5678:9abc:def0/64 scope global temporary dynamic \\       valid_lft 600sec\n2: eth0    inet6 2001:db8:1::a/64 scope global \\       valid_lft forever preferred_lft forever'
  FAKE_V6_GET=''
  reinstall_check_ipv6
  [[ "$REINSTALL_V6_MODE" == static && "$REINSTALL_V6_ADDR" == 2001:db8:1::a/64 && -z "$REINSTALL_V6_EXTRA" ]] || fail "v6 temporary: $REINSTALL_V6_MODE $REINSTALL_V6_ADDR [$REINSTALL_V6_EXTRA]"
}
expect_ok 'IPv6 temporary address excluded' t_v6_temporary

t_v6_dynamic() {
  FAKE_V6_ROUTE='default via fe80::1 dev eth0 proto ra metric 1024 pref medium'
  FAKE_ADDR6[eth0]='2: eth0    inet6 2001:db8:1:0:5054:ff:fe12:3456/64 scope global dynamic mngtmpaddr noprefixroute \       valid_lft 86000sec preferred_lft 14000sec'
  reinstall_check_ipv6
  [[ "$REINSTALL_V6_MODE" == auto ]] || fail "v6 dynamic -> $REINSTALL_V6_MODE"
}
expect_ok 'IPv6 dynamic becomes auto' t_v6_dynamic

t_v6_none() {
  FAKE_V6_ROUTE=''
  reinstall_check_ipv6
  [[ "$REINSTALL_V6_MODE" == none ]] || fail "v6 none -> $REINSTALL_V6_MODE"
}
expect_ok 'IPv6 without default route' t_v6_none

if grep -Fq '按 1 条处理' "$work/last.out"; then fail 'single IPv6 default route logged as merged'; fi

t_v6_two_routes() {
  FAKE_V6_ROUTE=$'default via 2001:db8:ff::1 dev eth0 metric 1024\ndefault via 2001:db8:ff::2 dev eth1 metric 1024'
  FAKE_ADDR6[eth0]='2: eth0    inet6 2001:db8:1::a/64 scope global'
  reinstall_check_ipv6
}
expect_die 'IPv6 two default routes' '无法重装：存在多条不同的 IPv6 默认路由（当前 2 条，网关或网卡不同）' t_v6_two_routes

# dhcpcd and the kernel both handle the RA: same gateway and NIC, only the metric differs -> one.
t_v6_same_routes() {
  FAKE_V6_ROUTE=$'default via fe80::1 dev eth0 proto ra metric 1002 pref medium\ndefault via fe80::1 dev eth0 proto ra metric 1024 expires 1790sec hoplimit 64 pref medium'
  FAKE_ADDR6[eth0]='2: eth0    inet6 2001:db8:1:0:5054:ff:fe12:3456/64 scope global dynamic mngtmpaddr noprefixroute \       valid_lft 86000sec preferred_lft 14000sec'
  reinstall_check_ipv6
  [[ "$REINSTALL_V6_MODE" == auto && "$REINSTALL_V6_GW" == fe80::1 && "$REINSTALL_V6_IFACE" == eth0 ]] ||
    fail "v6 same routes: $REINSTALL_V6_MODE $REINSTALL_V6_GW $REINSTALL_V6_IFACE"
}
expect_ok 'IPv6 two default routes with the same gateway and NIC' t_v6_same_routes
grep -Fxq '[INFO] IPv6 默认路由有 2 条，网关和网卡相同，按 1 条处理' "$work/last.out" || fail 'merged IPv6 default routes not logged'
t_v6_routes_gw() {
  FAKE_V6_ROUTE=$'default via fe80::1 dev eth0 proto ra metric 1002\ndefault via fe80::2 dev eth0 proto ra metric 1024'
  FAKE_ADDR6[eth0]='2: eth0    inet6 2001:db8:1::a/64 scope global'
  reinstall_check_ipv6
}
expect_die 'IPv6 two default routes, different gateways' '无法重装：存在多条不同的 IPv6 默认路由（当前 2 条，网关或网卡不同）' t_v6_routes_gw
t_v6_routes_dev() {
  FAKE_V6_ROUTE=$'default via fe80::1 dev eth0 proto ra metric 1002\ndefault via fe80::1 dev eth1 proto ra metric 1024'
  FAKE_ADDR6[eth0]='2: eth0    inet6 2001:db8:1::a/64 scope global'
  reinstall_check_ipv6
}
expect_die 'IPv6 two default routes, different NICs' '无法重装：存在多条不同的 IPv6 默认路由（当前 2 条，网关或网卡不同）' t_v6_routes_dev
# A route without dev is a kind of its own; two of them still fail on the missing field.
t_v6_routes_nodev() {
  FAKE_V6_ROUTE=$'default via fe80::1 dev eth0 metric 1002\ndefault via fe80::1 metric 1024'
  reinstall_check_ipv6
}
expect_die 'IPv6 default routes, one without dev' '无法重装：存在多条不同的 IPv6 默认路由（当前 2 条，网关或网卡不同）' t_v6_routes_nodev
t_v6_routes_nodev_twice() {
  FAKE_V6_ROUTE=$'default via fe80::1 metric 1002\ndefault via fe80::1 metric 1024'
  reinstall_check_ipv6
}
expect_die 'IPv6 default routes, both without dev' '无法重装：无法解析 IPv6 默认路由的网关或网卡' t_v6_routes_nodev_twice

# IPv4 and IPv6 on two different NICs, including MAC lookup through the fake /sys.
t_dual_nic() {
  use_paths "$work/dual"
  mkdir -p "$REINSTALL_SYS_ROOT/class/net/eth0" "$REINSTALL_SYS_ROOT/class/net/eth1"
  echo '02:00:00:AA:BB:01' >"$REINSTALL_SYS_ROOT/class/net/eth0/address"
  echo '02:00:00:aa:bb:02' >"$REINSTALL_SYS_ROOT/class/net/eth1/address"
  FAKE_V4_ROUTE='default via 198.51.100.1 dev eth0 onlink'
  FAKE_ADDR4[eth0]='2: eth0    inet 203.0.113.10/32 scope global eth0'
  FAKE_V6_ROUTE='default via 2001:db8:ff::1 dev eth1 metric 1024 onlink pref medium'
  FAKE_ADDR6[eth1]='3: eth1    inet6 2001:db8:1::a/64 scope global'
  FAKE_V6_GET='2001:4860:4860::8888 from :: via 2001:db8:ff::1 dev eth1 src 2001:db8:1::a'
  hostname() { echo vps-test; }
  reinstall_check_ipv4
  reinstall_check_ipv6
  reinstall_check_identity
  [[ "$REINSTALL_V4_IFACE" == eth0 && "$REINSTALL_V6_IFACE" == eth1 ]] || fail 'dual nic ifaces'
  [[ "$REINSTALL_V4_MAC" == 02:00:00:aa:bb:01 && "$REINSTALL_V6_MAC" == 02:00:00:aa:bb:02 ]] || fail 'dual nic macs'
  [[ "$REINSTALL_HOST" == vps-test ]] || fail 'hostname'
}
expect_ok 'IPv4 and IPv6 on different NICs' t_dual_nic

# IPv6 default routes whose NICs have no usable global IPv6 address: IPv6 stays unconfigured
# with a warning instead of failing. FAKE_ADDR6 values are set in each case (subshells).
uefi_v6_noaddr() {
  reinstall_check_ipv6
  [[ "$REINSTALL_V6_MODE" == none && -z "$REINSTALL_V6_IFACE$REINSTALL_V6_ADDR$REINSTALL_V6_GW" ]] ||
    fail "v6 no address: $REINSTALL_V6_MODE [$REINSTALL_V6_IFACE] [$REINSTALL_V6_ADDR] [$REINSTALL_V6_GW]"
  printf 'noaddr=%s\n' "$REINSTALL_V6_ROUTES_NOADDR"
}
uefi_v6_three_gw() {
  FAKE_V6_ROUTE=$'default via fe80::1 dev eth0 proto ra metric 1024\ndefault via fe80::2 dev eth0 proto ra metric 1024\ndefault via fe80::3 dev eth0 proto ra metric 1024'
  uefi_v6_noaddr
}
expect_ok 'IPv6: three gateways on one NIC without a global address' uefi_v6_three_gw
grep -Fxq '[WARN] 检测到 3 条 IPv6 默认路由，但对应网卡上没有全局 IPv6 地址：当前 IPv6 不可用，重装后不配置 IPv6' "$work/last.out" ||
  fail 'IPv6 routes without an address: warning missing'
grep -Fxq 'noaddr=3' "$work/last.out" || fail 'IPv6 routes without an address: count not kept'
# Only a deprecated address left: the same filter as the address check, so still none.
uefi_v6_single_noaddr() {
  FAKE_V6_ROUTE='default via fe80::1 dev eth0 proto ra metric 1024 pref medium'
  FAKE_ADDR6[eth0]='2: eth0    inet6 2001:db8:1::a/64 scope global deprecated dynamic'
  uefi_v6_noaddr
}
expect_ok 'IPv6: one route, NIC without a usable global address' uefi_v6_single_noaddr
grep -Fxq '[WARN] 检测到 1 条 IPv6 默认路由，但对应网卡上没有全局 IPv6 地址：当前 IPv6 不可用，重装后不配置 IPv6' "$work/last.out" ||
  fail 'single IPv6 route without an address: warning missing'
grep -Fxq 'noaddr=1' "$work/last.out" || fail 'single IPv6 route without an address: count'
uefi_v6_two_nics_noaddr() {
  FAKE_V6_ROUTE=$'default via fe80::1 dev eth0 proto ra metric 1024\ndefault via fe80::1 dev eth1 proto ra metric 1024'
  uefi_v6_noaddr
}
expect_ok 'IPv6: routes on two NICs, neither with a global address' uefi_v6_two_nics_noaddr
grep -Fxq 'noaddr=2' "$work/last.out" || fail 'IPv6 routes on two NICs without addresses: count'
uefi_v6_two_gw_addr() {
  FAKE_V6_ROUTE=$'default via fe80::1 dev eth0 proto ra metric 1024\ndefault via fe80::2 dev eth0 proto ra metric 1024'
  FAKE_ADDR6[eth0]='2: eth0    inet6 2001:db8:1::a/64 scope global'
  reinstall_check_ipv6
}
expect_die 'IPv6: two gateways, NIC with a global address' '无法重装：存在多条不同的 IPv6 默认路由（当前 2 条，网关或网卡不同）' uefi_v6_two_gw_addr
uefi_v6_one_nic_addr() {
  FAKE_V6_ROUTE=$'default via fe80::1 dev eth0 proto ra metric 1024\ndefault via fe80::1 dev eth1 proto ra metric 1024'
  FAKE_ADDR6[eth1]='3: eth1    inet6 2001:db8:1::a/64 scope global'
  reinstall_check_ipv6
}
expect_die 'IPv6: two NICs, only one with a global address' '无法重装：存在多条不同的 IPv6 默认路由（当前 2 条，网关或网卡不同）' uefi_v6_one_nic_addr
if grep -Fq '没有全局 IPv6 地址' "$work/last.out"; then fail 'IPv6 warned about missing addresses although one NIC has one'; fi

# ---- 3. Disk checks with a fake /sys -----------------------------------------

make_block() { mkdir -p "$REINSTALL_SYS_ROOT/block/$1"; echo "$2" >"$REINSTALL_SYS_ROOT/block/$1/size"; }

t_disk_ok() {
  use_paths "$work/disk-ok"
  make_block vda 83886080
  make_block sda 736
  make_block sr0 2097151
  make_block loop0 83886080
  local lvm_boot=${1:-}
  findmnt() {
    case "$4" in
      /) echo /dev/vda2 ;;
      /boot) [[ -n "$lvm_boot" ]] && echo "$lvm_boot" ;;
    esac
  }
  lsblk() {
    local IFS=' '
    case "$*" in
      '-no PKNAME /dev/vda2') printf 'vda\nvda2\nvda2\n' ;;
      '-ndo PKNAME /dev/vda1') echo vda ;;
      '-ndo PKNAME /dev/vdb1') echo vdb ;;
      '-ndo SIZE /dev/vda') echo ' 40G' ;;
      *) return 1 ;;
    esac
  }
  reinstall_check_disk
  [[ -z "$REINSTALL_ROOT_VG" ]] || fail 'plain partition marked as LVM'
  [[ "$REINSTALL_DISK" == vda && "$REINSTALL_DISK_SECTORS" == 83886080 && "$REINSTALL_DISK_SIZE" == 40G ]] || fail "disk ok: $REINSTALL_DISK $REINSTALL_DISK_SECTORS $REINSTALL_DISK_SIZE"
}
expect_ok 'disk detection ignores loop devices' t_disk_ok
expect_ok 'plain root with separate /boot on same disk' t_disk_ok /dev/vda1
expect_die 'plain root with /boot on another disk' '/boot 在 /dev/vdb1（/dev/vdb）上，与根分区不在同一块盘，不支持' t_disk_ok /dev/vdb1

t_disk_twins() {
  use_paths "$work/disk-twins"
  make_block vda 83886080
  make_block vdb 83886080
  reinstall_check_disk_sizes vda
}
expect_die 'two disks with the same sector count' '无法重装：与目标盘 /dev/vda 扇区数（83886080）相同的块设备有 2 块，要求恰好 1 块' t_disk_twins

t_disk_small() {
  use_paths "$work/disk-small"
  make_block vda 8388607
  reinstall_check_disk_sizes vda
}
expect_die 'disk smaller than 4 GiB' '无法重装：目标盘 /dev/vda 小于 4 GiB（扇区数 8388607）' t_disk_small

lvm_disk() {
  local lvm_case=$1 lvm_root=/dev/mapper/debian-root lvm_type=lvm lvm_disk_name=sda lvm_boot=/dev/sda1
  local lvm_chain=$'debian-root lvm\nsda5 part\nsda disk' lvm_vg='  debian' lvm_pvs='  /dev/sda5  debian'
  local lvm_mapper=debian-root lvm_expected_vg=debian
  use_paths "$work/lvm-$lvm_case"
  case "$lvm_case" in
    single) ;;
    twin) make_block sdb 83886080 ;;
    nvme|no-dm-name)
      lvm_root=/dev/dm-0 lvm_disk_name=nvme0n1 lvm_boot=/dev/nvme0n1p1
      lvm_chain=$'debian-root lvm\nnvme0n1p3 part\nnvme0n1 disk'
      lvm_pvs='/dev/nvme0n1p3 debian' ;;
    hyphen)
      lvm_mapper=my--vg-root--lv lvm_root=/dev/mapper/my--vg-root--lv
      lvm_chain=$'my--vg-root--lv lvm\nsda5 part\nsda disk'
      lvm_vg='  my-vg' lvm_expected_vg=my-vg lvm_pvs='  /dev/sda5  my-vg' ;;
    whole)
      lvm_disk_name=vdb lvm_boot=''
      lvm_chain=$'debian-root lvm\nvdb disk'
      lvm_pvs='/dev/vdb debian' ;;
    repeated)
      lvm_chain+=$'\nsda6 part\nsda disk'
      lvm_pvs+=$'\n/dev/sda6 debian\n/dev/sdb1 other\n/dev/sdc1' ;;
    crypt) lvm_chain=$'debian-root lvm\nlocked crypt\nsda5 part\nsda disk' ;;
    raid) lvm_chain=$'debian-root lvm\nmd0 raid1\nsda5 part\nsda disk' ;;
    multi) lvm_chain+=$'\nsdb5 part\nsdb disk' ;;
    unsupported) lvm_chain=$'debian-root lvm\nxvda disk' ;;
    md) lvm_root=/dev/md0 ;;
    non-lvm) lvm_type=crypt ;;
    no-chain) lvm_chain='' ;;
    type-error|chain-error|no-lvs|no-pvs|pvs-error|pv-error|pv-no-disk) ;;
    no-vg) lvm_vg='   ' ;;
    empty-pvs) lvm_pvs='' ;;
    missing-root-vg) lvm_pvs='  /dev/sda6  data' ;;
    root-vg-elsewhere) lvm_pvs=$'  /dev/sda6  data\n  /dev/sdb1  debian' ;;
    unknown-pv) lvm_pvs='  [unknown]  debian' ;;
    root-split) lvm_pvs+=$'\n/dev/sdb1 debian' ;;
    data-split) lvm_pvs+=$'\n/dev/sdb1 data\n/dev/sda6 data' ;;
    crypt-split) lvm_pvs+=$'\n/dev/mapper/crypt-a data\n/dev/sdb1 data' ;;
    raid-split) lvm_pvs+=$'\n/dev/md0 data' ;;
    boot-other) lvm_boot=/dev/sdb1 ;;
    boot-lvm) lvm_boot=/dev/mapper/debian-boot ;;
    *) fail "unknown LVM case: $lvm_case" ;;
  esac
  make_block "$lvm_disk_name" 83886080
  make_block dm-0 83886080
  findmnt() {
    case "$4" in
      /) echo "$lvm_root" ;;
      /boot) [[ -n "$lvm_boot" ]] && echo "$lvm_boot" ;;
    esac
  }
  lsblk() {
    local IFS=' '
    case "$*" in
      *' [unknown]') return 1 ;;
      "-ndo TYPE $lvm_root") [[ "$lvm_case" != type-error ]] || return 1; echo "$lvm_type" ;;
      '-ndo NAME /dev/dm-0') [[ "$lvm_case" != no-dm-name ]] || return 1; echo "$lvm_mapper" ;;
      "-rn --inverse -o NAME,TYPE $lvm_root") echo "$lvm_chain"; [[ "$lvm_case" != chain-error ]] ;;
      '-rn --inverse -o NAME,TYPE /dev/sda5')
        echo 'sda5 part'
        if [[ "$lvm_case" != pv-no-disk ]]; then echo 'sda disk'; fi
        [[ "$lvm_case" != pv-error ]] ;;
      '-rn --inverse -o NAME,TYPE /dev/sda6') printf 'sda6 part\nsda disk\n' ;;
      '-rn --inverse -o NAME,TYPE /dev/sdb1') printf 'sdb1 part\nsdb disk\n' ;;
      '-rn --inverse -o NAME,TYPE /dev/nvme0n1p3') printf 'nvme0n1p3 part\nnvme0n1 disk\n' ;;
      '-rn --inverse -o NAME,TYPE /dev/vdb') echo 'vdb disk' ;;
      '-rn --inverse -o NAME,TYPE /dev/mapper/crypt-a') printf 'crypt-a crypt\nsda6 part\nsda disk\n' ;;
      '-rn --inverse -o NAME,TYPE /dev/md0') printf 'md0 raid1\nsda6 part\nsda disk\nsdb1 part\nsdb disk\n' ;;
      '-ndo PKNAME /dev/sda1') echo sda ;;
      '-ndo PKNAME /dev/sdb1') echo sdb ;;
      '-ndo PKNAME /dev/nvme0n1p1') echo nvme0n1 ;;
      "-ndo SIZE /dev/$lvm_disk_name") echo ' 40G' ;;
      *) return 1 ;;
    esac
  }
  lvs() {
    local IFS=' '
    [[ "${4:-}" != /dev/dm-* ]] || return 5
    [[ "${LVM_SUPPRESS_FD_WARNINGS:-}" == 1 && "$*" == "--noheadings -o vg_name /dev/mapper/$lvm_mapper" ]] || return 1
    echo "$lvm_vg"
  }
  pvs() {
    local IFS=' '
    [[ "${LVM_SUPPRESS_FD_WARNINGS:-}" == 1 && "$*" == '--noheadings -o pv_name,vg_name' ]] || return 1
    echo "$lvm_pvs"
    [[ "$lvm_case" != pvs-error ]]
  }
  if [[ "$lvm_case" == no-lvs || "$lvm_case" == no-pvs ]]; then
    unset -f "${lvm_case#no-}"
    # shellcheck disable=SC2123 # Hide any real LVM tools.
    PATH="$REINSTALL_SYS_ROOT"
  fi
  reinstall_check_disk
  [[ "$REINSTALL_DISK" == "$lvm_disk_name" && "$REINSTALL_ROOT_VG" == "$lvm_expected_vg" && "$REINSTALL_DISK_SIZE" == 40G ]] ||
    fail "LVM: $REINSTALL_DISK $REINSTALL_ROOT_VG $REINSTALL_DISK_SIZE"
}
expect_ok 'single-disk LVM ignores equal-size dm-0' lvm_disk single
grep -Fq '根分区在 LVM 上：卷组 debian，所在盘 /dev/sda' "$work/last.out" || fail 'missing LVM disk log'
expect_die 'LVM with a second equal-size disk' '与目标盘 /dev/sda 扇区数（83886080）相同的块设备有 2 块，要求恰好 1 块' lvm_disk twin
expect_ok 'dm-N root on NVMe resolved to mapper path for lvs' lvm_disk nvme
expect_die 'missing mapper name' '无法确认根分区 /dev/dm-0 所在的卷组' lvm_disk no-dm-name
expect_ok 'hyphens in VG and LV names' lvm_disk hyphen
expect_ok 'whole-disk PV without a partition in the chain' lvm_disk whole
expect_ok 'deduplicate disks and ignore unrelated VGs and unassigned PVs' lvm_disk repeated
expect_die 'encrypted PV' '根分区所在的设备链里有 crypt（locked），只支持单盘 LVM，不支持加密、软 RAID 等' lvm_disk crypt
expect_die 'RAID PV' '根分区所在的设备链里有 raid1（md0），只支持单盘 LVM，不支持加密、软 RAID 等' lvm_disk raid
expect_die 'multi-disk LV' '根分区所在的 LVM 逻辑卷用到了 2 块盘（sda sdb），只支持单盘 LVM' lvm_disk multi
expect_die 'unsupported disk' '根分区所在的盘 /dev/xvda 不是支持的磁盘类型' lvm_disk unsupported
expect_die 'md root' '根分区设备不支持（当前 /dev/md0，只支持普通分区和单盘 LVM）' lvm_disk md
expect_die 'non-LVM mapper' '根分区 /dev/mapper/debian-root 不是 LVM 逻辑卷（类型 crypt），不支持' lvm_disk non-lvm
expect_die 'unknown root type' '根分区 /dev/mapper/debian-root 不是 LVM 逻辑卷（类型 未知），不支持' lvm_disk type-error
expect_die 'empty device chain' '无法读取根分区 /dev/mapper/debian-root 的设备链' lvm_disk no-chain
expect_die 'failed lsblk with partial output' '无法读取根分区 /dev/mapper/debian-root 的设备链' lvm_disk chain-error
expect_die 'missing lvs' '缺少 LVM 工具（lvs/pvs），无法确认卷组' lvm_disk no-lvs
expect_die 'missing pvs' '缺少 LVM 工具（lvs/pvs），无法确认卷组' lvm_disk no-pvs
expect_die 'blank VG' '无法确认根分区 /dev/mapper/debian-root 所在的卷组' lvm_disk no-vg
expect_die 'failed pvs with partial output' '无法读取 LVM 物理卷列表' lvm_disk pvs-error
expect_die 'empty pvs output' '无法读取 LVM 物理卷列表' lvm_disk empty-pvs
expect_die 'pvs missing root VG' '无法读取 LVM 物理卷列表' lvm_disk missing-root-vg
expect_die 'root VG only on another disk' '无法读取 LVM 物理卷列表' lvm_disk root-vg-elsewhere
expect_die 'missing PV' '无法确认物理卷 [unknown] 所在的盘' lvm_disk unknown-pv
expect_die 'PV chain without a disk' '无法确认物理卷 /dev/sda5 所在的盘' lvm_disk pv-no-disk
expect_die 'failed PV lookup with partial output' '无法确认物理卷 /dev/sda5 所在的盘' lvm_disk pv-error
expect_die 'root VG spans disks' '卷组 debian 有物理卷在 /dev/sda 以外（/dev/sdb1 在 /dev/sdb 上），重装会破坏它，不支持' lvm_disk root-split
expect_die 'other VG spans disks, foreign PV listed first' '卷组 data 有物理卷在 /dev/sda 以外（/dev/sdb1 在 /dev/sdb 上），重装会破坏它，不支持' lvm_disk data-split
expect_die 'other VG spans encrypted local PV and foreign PV' '卷组 data 有物理卷在 /dev/sda 以外（/dev/sdb1 在 /dev/sdb 上），重装会破坏它，不支持' lvm_disk crypt-split
expect_die 'single RAID PV spans two disks' '卷组 data 有物理卷在 /dev/sda 以外（/dev/md0 在 /dev/sdb 上），重装会破坏它，不支持' lvm_disk raid-split
expect_die 'LVM with /boot on another disk' '/boot 在 /dev/sdb1（/dev/sdb）上，与根分区不在同一块盘，不支持' lvm_disk boot-other
expect_die 'separate LVM /boot' '/boot 不是普通分区（当前 /dev/mapper/debian-boot），不支持' lvm_disk boot-lvm

lvm_summary() {
  use_host
  UI_WIDTH=200
  REINSTALL_ROOT_VG=$1 REINSTALL_TEST_MODE=dry-run REINSTALL_KEYS_FILE_OVERRIDE="$work/keys"
  reinstall_print_summary
}
expect_ok 'LVM summary' lvm_summary debian
awk '/测试：公钥文件改读/ {k=NR} /原根分区在 LVM（卷组 debian）上，重装后不再使用 LVM/ {v=NR} /主机名：/ {h=NR}
  END {exit !(k && v == k + 1 && h == v + 1)}' "$work/last.out" || fail 'missing or misplaced LVM summary'
expect_ok 'plain partition summary' lvm_summary ''
if grep -Fq 'LVM' "$work/last.out"; then fail 'unexpected LVM summary'; fi

# ---- 3a. firmware (fake /sys/firmware/efi) --------------------------------------
uefi_sb_name='SecureBoot-8be4df61-93ca-11d2-aa0d-00e098032b8c'
# uefi_fw <case> <fw_platform_size | - (missing) | none (no firmware/efi)> <SecureBoot bytes for
# printf %b | - (missing)>: build the fake tree, run the check and print the result.
uefi_fw() {
  local efi
  use_paths "$work/uefi-fw-$1"
  efi="$REINSTALL_SYS_ROOT/firmware/efi"
  if [[ "$2" != none ]]; then
    mkdir -p "$efi/efivars"
    if [[ "$2" != - ]]; then printf '%s\n' "$2" >"$efi/fw_platform_size"; fi
    if [[ "$3" != - ]]; then printf '%b' "$3" >"$efi/efivars/$uefi_sb_name"; fi
  fi
  reinstall_check_firmware
  printf 'firmware=%s\n' "$REINSTALL_FIRMWARE"
}
expect_ok 'firmware: no firmware/efi is BIOS' uefi_fw bios none -
grep -Fxq 'firmware=bios' "$work/last.out" || fail 'BIOS firmware not detected'
grep -Fxq '[INFO] 固件：BIOS' "$work/last.out" || fail 'BIOS firmware not logged'
expect_ok 'firmware: UEFI without a SecureBoot variable' uefi_fw nosb 64 -
grep -Fxq 'firmware=uefi' "$work/last.out" || fail 'UEFI without SecureBoot variable not accepted'
grep -Fxq '[INFO] 固件没有 Secure Boot 变量，按未开启处理' "$work/last.out" || fail 'missing SecureBoot variable not logged'
grep -Fxq '[INFO] 固件：UEFI（64 位，Secure Boot 未开启）' "$work/last.out" || fail 'UEFI firmware not logged'
expect_ok 'firmware: UEFI with Secure Boot off' uefi_fw sboff 64 '\0006\0000\0000\0000\0000'
grep -Fxq 'firmware=uefi' "$work/last.out" || fail 'UEFI with Secure Boot off not accepted'
if grep -Fq '没有 Secure Boot 变量' "$work/last.out"; then fail 'SecureBoot variable reported missing'; fi
expect_die 'firmware: Secure Boot on' '无法重装：Secure Boot 已开启：请先在商家面板或固件设置里关闭 Secure Boot，再运行 [9]' uefi_fw sbon 64 '\0006\0000\0000\0000\0001'
expect_die 'firmware: Secure Boot byte 2' "无法重装：无法确认 Secure Boot 状态（读取 $work/uefi-fw-sb2/sys/firmware/efi/efivars/$uefi_sb_name 失败）" uefi_fw sb2 64 '\0006\0000\0000\0000\0002'
expect_die 'firmware: SecureBoot variable of 4 bytes' "无法重装：无法确认 Secure Boot 状态（读取 $work/uefi-fw-sbshort/sys/firmware/efi/efivars/$uefi_sb_name 失败）" uefi_fw sbshort 64 '\0006\0000\0000\0000'
expect_die 'firmware: 32-bit UEFI' '无法重装：仅支持 64 位 UEFI（当前 32 位）' uefi_fw ia32 32 -
expect_die 'firmware: fw_platform_size missing' "无法重装：无法读取 UEFI 固件位数（$work/uefi-fw-nosize/sys/firmware/efi/fw_platform_size）" uefi_fw nosize - -

# ---- 3a2. EFI partition (UEFI only) ----------------------------------------------
# uefi_esp <case>: an accepted layout (/dev/vda15 vfat on the root disk vda, Debian's stub
# grub.cfg, grub-efi-amd64 installed); each case then breaks one thing through the uefi_* values.
uefi_esp_fixture() {
  use_paths "$work/uefi-esp-$1"
  REINSTALL_ESP_DIR="$work/uefi-esp-$1/boot/efi"
  REINSTALL_DISK=vda
  mkdir -p "$REINSTALL_ESP_DIR/EFI/debian"
  printf '%s\n' 'search.fs_uuid 1111-2222 root hd0,gpt1 ' "set prefix=(\$root)'/boot/grub'" 'configfile $prefix/grub.cfg' \
    >"$REINSTALL_ESP_DIR/EFI/debian/grub.cfg"
  uefi_esp_mount='/dev/vda15 vfat'
  uefi_esp_parent=vda
  uefi_esp_pkgs='grub-efi-amd64'
  findmnt() {
    local IFS=' '
    [[ "$*" == "-n -o SOURCE,FSTYPE $REINSTALL_ESP_DIR" && -n "$uefi_esp_mount" ]] || return 1
    printf '%s\n' "$uefi_esp_mount"
  }
  lsblk() {
    local IFS=' '
    [[ "$*" == "-no PKNAME ${uefi_esp_mount%%[[:space:]]*}" ]] || return 1
    printf '%s\n' "$uefi_esp_parent"
  }
  dpkg-query() {
    local IFS=' '
    [[ "${*:1:2}" == '-W -f=${Status}' ]] || return 1
    if [[ " $uefi_esp_pkgs " == *" ${*: -1} "* ]]; then printf 'install ok installed'; else return 1; fi
  }
}
uefi_esp() {
  uefi_esp_fixture "$1"
  case "$1" in
    ok) ;;
    unmounted) uefi_esp_mount='' ;;
    ext4) uefi_esp_mount='/dev/vda15 ext4' ;;
    mapper) uefi_esp_mount='/dev/mapper/x vfat' ;;
    otherdisk) uefi_esp_mount='/dev/vdb1 vfat' uefi_esp_parent=vdb ;;
    nocfg) rm -f -- "$REINSTALL_ESP_DIR/EFI/debian/grub.cfg" ;;
    # The layout [9] itself installs (unsigned grub-efi-amd64): no grub.cfg stub, grubx64.efi has
    # the GRUB prefix compiled in, plus the removable-path copy.
    nostub)
      rm -f -- "$REINSTALL_ESP_DIR/EFI/debian/grub.cfg"
      mkdir -p "$REINSTALL_ESP_DIR/EFI/BOOT"
      : >"$REINSTALL_ESP_DIR/EFI/debian/grubx64.efi"
      : >"$REINSTALL_ESP_DIR/EFI/BOOT/BOOTX64.EFI"
      ;;
    nostub-signed)
      rm -f -- "$REINSTALL_ESP_DIR/EFI/debian/grub.cfg"
      : >"$REINSTALL_ESP_DIR/EFI/debian/grubx64.efi"
      uefi_esp_pkgs='grub-efi-amd64-signed'
      ;;
    nostub-dir)
      rm -f -- "$REINSTALL_ESP_DIR/EFI/debian/grub.cfg"
      mkdir -p "$REINSTALL_ESP_DIR/EFI/debian/grubx64.efi"
      ;;
    noconfigfile) printf '%s\n' 'search.fs_uuid 1111-2222 root hd0,gpt1' >"$REINSTALL_ESP_DIR/EFI/debian/grub.cfg" ;;
    nopkg) uefi_esp_pkgs='' ;;
    signed) uefi_esp_pkgs='grub-efi-amd64-signed' ;;
  esac
  reinstall_check_esp
}
expect_ok 'ESP: accepted layout' uefi_esp ok
grep -Fxq '[INFO] EFI 分区：/dev/vda15（vfat），Debian GRUB-EFI' "$work/last.out" || fail 'ESP success not logged'
expect_die 'ESP: not mounted' "无法重装：UEFI 机器上没有挂载 $work/uefi-esp-unmounted/boot/efi（EFI 分区），不支持" uefi_esp unmounted
expect_die 'ESP: not FAT' "无法重装：$work/uefi-esp-ext4/boot/efi 不是 FAT 文件系统（当前 ext4），不支持" uefi_esp ext4
expect_die 'ESP: device mapper' '无法重装：EFI 分区不是普通分区（当前 /dev/mapper/x），不支持' uefi_esp mapper
expect_die 'ESP: on another disk' '无法重装：EFI 分区 /dev/vdb1 在 /dev/vdb 上，与根分区不在同一块盘，不支持' uefi_esp otherdisk
uefi_esp_nostub_msg() {
  printf '无法重装：EFI 分区上既没有 Debian 的 GRUB-EFI 引导配置（%s/uefi-esp-%s/boot/efi/EFI/debian/grub.cfg），也没有 grub-efi-amd64 安装的 %s/uefi-esp-%s/boot/efi/EFI/debian/grubx64.efi，不支持' "$work" "$1" "$work" "$1"
}
expect_ok 'ESP: layout installed by [9] (no grub.cfg, unsigned grub-efi-amd64)' uefi_esp nostub
grep -Fxq '[INFO] EFI 分区：/dev/vda15（vfat），Debian GRUB-EFI' "$work/last.out" || fail 'ESP without grub.cfg: success not logged'
expect_die 'ESP: no grub.cfg and no grubx64.efi' "$(uefi_esp_nostub_msg nocfg)" uefi_esp nocfg
expect_die 'ESP: no grub.cfg, grubx64.efi but only grub-efi-amd64-signed' "$(uefi_esp_nostub_msg nostub-signed)" uefi_esp nostub-signed
expect_die 'ESP: no grub.cfg, grubx64.efi is a directory' "$(uefi_esp_nostub_msg nostub-dir)" uefi_esp nostub-dir
expect_die 'ESP: grub.cfg without configfile' "无法重装：没有找到 Debian 的 GRUB-EFI 引导配置（$work/uefi-esp-noconfigfile/boot/efi/EFI/debian/grub.cfg），不支持" uefi_esp noconfigfile
expect_die 'ESP: no GRUB-EFI package' '无法重装：未安装 Debian 的 GRUB-EFI 软件包（grub-efi-amd64 或 grub-efi-amd64-signed），不支持' uefi_esp nopkg
expect_ok 'ESP: only grub-efi-amd64-signed installed' uefi_esp signed
uefi_esp_tab() { uefi_esp_fixture tab; uefi_esp_mount=$'/dev/vda15\tvfat'; reinstall_check_esp; }
expect_ok 'ESP: findmnt output separated by a Tab' uefi_esp_tab
grep -Fxq '[INFO] EFI 分区：/dev/vda15（vfat），Debian GRUB-EFI' "$work/last.out" || fail 'ESP with a Tab separator not parsed'

# ---- 3b. tools, keyring and hostname ------------------------------------------

make_stub_path() {
  local dir=$1 cmd
  mkdir -p "$dir"
  for cmd in curl cpio gzip sha256sum openssl ssh-keygen wc stty; do
    printf '#!/bin/sh\nexit 0\n' >"$dir/$cmd"
    chmod +x "$dir/$cmd"
  done
}

t_tools_without_gpgv() {
  make_stub_path "$work/stub-nogpgv"
  mkdir -p "$work/keys-gpg"
  : >"$work/keys-gpg/debian-archive-keyring.gpg"
  : >"$work/keys-gpg/debian-archive-keyring.pgp"
  REINSTALL_KEYRING_DIR="$work/keys-gpg"
  make_stub_path "$work/stub-gpgv"
  printf '#!/bin/sh\nexit 0\n' >"$work/stub-gpgv/gpgv"
  chmod +x "$work/stub-gpgv/gpgv"
  # shellcheck disable=SC2123 # The search path is replaced on purpose to hide gpgv.
  PATH="$work/stub-nogpgv"
  reinstall_check_tools
  [[ "$REINSTALL_NEED_GPGV" == true ]] || fail 'missing gpgv not flagged'
  [[ "$REINSTALL_KEYRING" == "$work/keys-gpg/debian-archive-keyring.gpg" ]] || fail "keyring preference: $REINSTALL_KEYRING"
  # shellcheck disable=SC2123
  PATH="$work/stub-gpgv"
  reinstall_check_tools
  [[ "$REINSTALL_NEED_GPGV" == false ]] || fail 'present gpgv flagged as missing'
}
expect_ok 'gpgv is optional and flagged when missing' t_tools_without_gpgv

t_tools_missing_curl() {
  make_stub_path "$work/stub-nocurl"
  rm -f "$work/stub-nocurl/curl"
  # shellcheck disable=SC2123 # The search path is replaced on purpose to hide curl.
  PATH="$work/stub-nocurl"
  reinstall_check_tools
}
expect_die 'other tools are still required' '无法重装：缺少必要工具：curl' t_tools_missing_curl

t_keyring_pgp() {
  mkdir -p "$work/keys-pgp"
  : >"$work/keys-pgp/debian-archive-keyring.pgp"
  REINSTALL_KEYRING_DIR="$work/keys-pgp"
  reinstall_pick_keyring
  [[ "$REINSTALL_KEYRING" == "$work/keys-pgp/debian-archive-keyring.pgp" ]] || fail "pgp fallback: $REINSTALL_KEYRING"
}
expect_ok 'keyring falls back to .pgp' t_keyring_pgp

t_keyring_none() { mkdir -p "$work/keys-none"; REINSTALL_KEYRING_DIR="$work/keys-none"; reinstall_pick_keyring; }
expect_die 'no keyring at all' '无法重装：缺少 Debian 密钥环' t_keyring_none

t_hostname_rules() {
  local input expected valid
  while IFS='|' read -r input expected valid; do
    REINSTALL_HOST=$input
    reinstall_pick_new_hostname
    [[ "$REINSTALL_NEW_HOST" == "$expected" && "$REINSTALL_HOST_VALID" == "$valid" ]] ||
      fail "hostname [$input] -> [$REINSTALL_NEW_HOST] valid=$REINSTALL_HOST_VALID"
  done <<EOF
vps-6993|vps-6993|true
VPS-Test|vps-test|true
a|a|true
9lives|9lives|true
vps_test|debian|false
-vps|debian|false
vps-|debian|false
vps.example|debian|false
$(printf 'a%.0s' {1..63})|$(printf 'a%.0s' {1..63})|true
$(printf 'a%.0s' {1..64})|debian|false
EOF
}
expect_ok 'hostname is lowercased or replaced by debian' t_hostname_rules

t_invalid_hostname_flow() {
  use_host
  REINSTALL_HOST='VPS_Test'
  reinstall_pick_new_hostname
  reinstall_write_preseed "$work/preseed-badhost.cfg"
  grep -Fxq 'd-i netcfg/get_hostname string debian' "$work/preseed-badhost.cfg" || fail 'preseed get_hostname not debian'
  grep -Fxq 'd-i netcfg/hostname string debian' "$work/preseed-badhost.cfg" || fail 'preseed hostname not debian'
  reinstall_generate_password() { :; }
  REPLIES=('' y y)
  paste_fakes
  reinstall_confirm
  [[ "$(cat "$work/paste.prompts")" == "$unknown_keys_prompt"$'\n确认重装 VPS_Test？整块磁盘将被清空 [y/n] \n'"$pass_prompt" ]] || fail "confirm prompts: $(cat "$work/paste.prompts")"
}
expect_ok 'invalid hostname: summary, preseed and confirmation' t_invalid_hostname_flow
grep -Fq '当前主机名不合法，新系统将使用 debian' "$work/last.out" || fail 'invalid hostname summary line'

t_valid_hostname_summary() {
  use_host
  UI_WIDTH=200
  REINSTALL_V6_MODE=none
  REINSTALL_HOST='VPS-Test'
  reinstall_pick_new_hostname
  reinstall_print_summary
}
expect_ok 'valid hostname summary' t_valid_hostname_summary
box_text "$work/last.out" | grep -Fxq '主机名：vps-test（新系统用小写）' || fail 'lowercased hostname not explained'
grep -Fq 'IPv6：不配置（当前系统没有 IPv6 默认路由；若面板分配了 IPv6，重装后需手动添加）' "$work/last.out" || fail 'missing IPv6 no-default-route guidance'
if grep -Fq '不合法' "$work/last.out"; then fail 'valid hostname reported as invalid'; fi
if grep -Fq '将先安装 gpgv' "$work/last.out"; then fail 'gpgv line shown although gpgv is present'; fi
# The note fits on the hostname line within 72 columns, or gets a line of its own; none when the
# hostname is already lowercase.
t_hostname_case_summary() {
  use_host
  UI_WIDTH=72
  REINSTALL_V6_MODE=none
  REINSTALL_HOST=$1
  reinstall_pick_new_hostname
  reinstall_print_summary
}
expect_ok 'hostname case note on one line' t_hostname_case_summary 'x9wnrZWh'
box_text "$work/last.out" | grep -Fxq '主机名：x9wnrzwh（新系统用小写）' || fail 'short hostname note not on one line'
long_hostname="V$(printf 'x%.0s' {1..58})"
expect_ok 'hostname case note on its own line' t_hostname_case_summary "$long_hostname"
box_text "$work/last.out" >"$work/summary.text"
grep -Fx -A 1 "主机名：${long_hostname,,}" "$work/summary.text" | tail -n 1 | grep -Fxq '（新系统用小写）' ||
  fail "long hostname note not on the next line: $(grep -F -A 1 '主机名：' "$work/summary.text")"
expect_ok 'hostname without a case difference' t_hostname_case_summary 'vps-test'
box_text "$work/last.out" | grep -Fxq '主机名：vps-test' || fail 'lowercase hostname line changed'
if grep -Fq '新系统用小写' "$work/last.out"; then fail 'case note shown for a lowercase hostname'; fi

# uefi_summary <firmware> <IPv6 routes without an address>
uefi_summary() {
  use_host
  UI_WIDTH=200
  REINSTALL_FIRMWARE=$1
  REINSTALL_V6_MODE=none
  REINSTALL_V6_ROUTES_NOADDR=$2
  reinstall_print_summary
}
expect_ok 'summary: UEFI' uefi_summary uefi 0
box_text "$work/last.out" | grep -Fxq '目标系统：Debian 13 (trixie) amd64，UEFI / GPT，无 swap' || fail 'UEFI summary target line'
expect_ok 'summary: BIOS' uefi_summary bios 0
box_text "$work/last.out" | grep -Fxq '目标系统：Debian 13 (trixie) amd64，BIOS / GPT，无 swap' || fail 'BIOS summary target line'
box_text "$work/last.out" | grep -Fxq 'IPv6：不配置（当前系统没有 IPv6 默认路由；若面板分配了 IPv6，重装后需手动添加）' || fail 'IPv6 none text changed'
expect_ok 'summary: IPv6 routes without an address' uefi_summary bios 2
box_text "$work/last.out" | grep -Fxq 'IPv6：不配置（当前有 IPv6 默认路由但没有全局 IPv6 地址；若面板分配了 IPv6，重装后需手动添加）' ||
  fail 'IPv6 routes-without-address summary text'
if grep -Fq '当前系统没有 IPv6 默认路由' "$work/last.out"; then fail 'IPv6 summary claims there is no default route'; fi

# ---- 4. preseed and net.env ---------------------------------------------------

t_preseed() {
  use_host
  reinstall_write_preseed "$work/preseed.cfg"
  local line
  for line in \
    'd-i pkgsel/upgrade select safe-upgrade' \
    'd-i netcfg/do_not_use_netplan boolean true' \
    'd-i pkgsel/include string ifupdown curl ca-certificates systemd-timesyncd' \
    'd-i grub-installer/bootdev string /dev/vda' \
    'd-i debian-installer/add-kernel-opts string net.ifnames=0 biosdevname=0' \
    'd-i partman-auto/disk string /dev/vda' \
    'd-i preseed/early_command string sh /404/early.sh net' \
    'd-i partman/early_command string sh /404/early.sh check' \
    'd-i preseed/late_command string sh /404/late.sh' \
    'd-i netcfg/disable_autoconfig boolean true' \
    'd-i netcfg/get_ipaddress string 203.0.113.10' \
    'd-i netcfg/get_netmask string 255.255.255.255' \
    'd-i netcfg/get_gateway string 198.51.100.1' \
    'd-i netcfg/get_hostname string vps-test' \
    'd-i passwd/root-password-crypted password $6$fixture$hash' \
    'd-i partman-auto/expert_recipe string \' \
    '            $iflabel{ gpt } \' \
    'd-i partman-basicfilesystems/no_swap boolean false' \
    'd-i mirror/suite string trixie' \
    'tasksel tasksel/first multiselect ssh-server'; do
    grep -Fxq -- "$line" "$work/preseed.cfg" || fail "preseed lacks [$line]"
  done
  if grep -Fq 'pkgsel/upgrade select none' "$work/preseed.cfg"; then fail 'preseed still uses upgrade none'; fi
  REINSTALL_V4_MODE='dhcp'
  reinstall_write_preseed "$work/preseed-dhcp.cfg"
  grep -Fxq 'd-i netcfg/disable_autoconfig boolean false' "$work/preseed-dhcp.cfg" || fail 'dhcp preseed autoconfig'
  if grep -Fq 'get_ipaddress' "$work/preseed-dhcp.cfg"; then fail 'dhcp preseed has static address'; fi
}
expect_ok 'preseed contains the required entries' t_preseed
grep -Fxq 'd-i mirror/http/hostname string deb.debian.org' "$work/preseed.cfg" || fail 'preseed mirror hostname'
# Byte-for-byte snapshot of both fixture preseeds (taken from main before the mirror host became
# REINSTALL_INSTALLER_MIRROR_HOST). Update these hashes only for an intended preseed change.
[[ "$(sha256sum <"$work/preseed.cfg" | cut -d' ' -f1)" == 75f19e834f985c4880982a4d9323bc740e2a4f75fe25f5ce56955fb145a5e70c ]] ||
  fail 'static preseed differs from the snapshot'
[[ "$(sha256sum <"$work/preseed-dhcp.cfg" | cut -d' ' -f1)" == e6b67d1e25653a51fbcd988acdcc6bf23d341523138d5143faaaa1f354c2d90d ]] ||
  fail 'dhcp preseed differs from the snapshot'

uefi_preseed() {
  use_host
  REINSTALL_FIRMWARE=uefi
  reinstall_write_preseed "$work/uefi-preseed.cfg"
}
expect_ok 'UEFI preseed' uefi_preseed
for uefi_line in \
  '# Partitioning (UEFI + GPT, 300M ESP + ext4 /, no swap)' \
  '        300 300 300 free \' \
  '            $iflabel{ gpt } \' \
  '            method{ efi } \' \
  'd-i pkgsel/include string ifupdown curl ca-certificates systemd-timesyncd efibootmgr' \
  'd-i grub-installer/bootdev string /dev/vda' \
  'd-i grub-installer/force-efi-extra-removable boolean true'; do
  grep -Fxq -- "$uefi_line" "$work/uefi-preseed.cfg" || fail "UEFI preseed lacks [$uefi_line]"
done
if grep -Fq 'biosgrub' "$work/uefi-preseed.cfg"; then fail 'UEFI preseed still has biosgrub'; fi
if grep -Fq '$reusemethod' "$work/uefi-preseed.cfg"; then fail 'UEFI preseed reuses a partition'; fi
grep -Fx -A 1 'd-i grub-installer/bootdev string /dev/vda' "$work/uefi-preseed.cfg" | tail -n 1 |
  grep -Fxq 'd-i grub-installer/force-efi-extra-removable boolean true' || fail 'force-efi-extra-removable not right after bootdev'
[[ "$(sha256sum <"$work/uefi-preseed.cfg" | cut -d' ' -f1)" == 677f20005618b5c47a027c5548013ec0783498e6a3f9087f9dd7d18be9da3e46 ]] ||
  fail 'UEFI static preseed differs from the snapshot'

t_net_env() {
  use_host
  REINSTALL_V6_EXTRA="2001:db8:1::b/64 it's-quoted"
  reinstall_write_net_env "$work/net.env"
  grep -Fxq "IPV4_ADDR='203.0.113.10'" "$work/net.env" || fail 'net.env IPV4_ADDR quoting'
  grep -Fxq "EXPECTED_SECTORS='83886080'" "$work/net.env" || fail 'net.env sectors'
  grep -Fxq "SELFCHECK_DELAY='0'" "$work/net.env" || fail 'net.env delay'
  grep -Fxq "IPV4_IFACE_OLD='eth0'" "$work/net.env" || fail 'net.env old iface'
  [[ "$(grep -c '' "$work/net.env")" == 16 ]] || fail 'net.env line count'
  [[ "$(tail -n 1 "$work/net.env")" == "FIRMWARE='bios'" ]] || fail 'net.env last line is not FIRMWARE=bios'
  [[ "$(sh -c '. "$1"; printf "%s|%s|%s" "$IPV6_EXTRA_ADDRS" "$IPV4_MAC" "$IPV6_MODE"' sh "$work/net.env")" == "2001:db8:1::b/64 it's-quoted|02:00:00:00:00:01|static" ]] ||
    fail 'net.env does not round-trip through sh'
  REINSTALL_TEST_MODE='selfcheck-fail'
  reinstall_write_net_env "$work/net-selfcheck.env"
  grep -Fxq "EXPECTED_SECTORS='83886081'" "$work/net-selfcheck.env" || fail 'selfcheck-fail sectors not +1'
  grep -Fxq "SELFCHECK_DELAY='120'" "$work/net-selfcheck.env" || fail 'selfcheck-fail delay'
}
expect_ok 'net.env quoting and selfcheck-fail values' t_net_env

uefi_net_env() {
  use_host
  REINSTALL_FIRMWARE=uefi
  reinstall_write_net_env "$work/uefi-net.env"
  [[ "$(grep -c '' "$work/uefi-net.env")" == 16 ]] || fail 'UEFI net.env line count'
  [[ "$(tail -n 1 "$work/uefi-net.env")" == "FIRMWARE='uefi'" ]] || fail 'UEFI net.env last line is not FIRMWARE=uefi'
}
expect_ok 'net.env FIRMWARE=uefi' uefi_net_env

# ---- 5. interfaces rendering (the POSIX sh renderer embedded in late.sh) -------

write_env() {
  local out=$1
  shift
  : >"$out"
  local kv
  for kv in "$@"; do printf '%s=%s\n' "${kv%%=*}" "$(reinstall_sh_quote "${kv#*=}")" >>"$out"; done
}

t_render_single() {
  write_env "$work/single.env" IPV4_MODE=static IPV4_ADDR=203.0.113.10 IPV4_PREFIX=32 IPV4_GW=198.51.100.1 \
    IPV6_MODE=static IPV6_ADDR=2001:db8:1::a/64 IPV6_GW=2001:db8:ff::1 'IPV6_EXTRA_ADDRS=2001:db8:1::b/64 2001:db8:1::c/64'
  reinstall_render_interfaces_preview "$work/single.env" eth0 eth0 >"$work/single.out"
  cat >"$work/single.exp" <<'EOF'
source /etc/network/interfaces.d/*

auto lo
iface lo inet loopback

auto eth0
iface eth0 inet static
    address 203.0.113.10/32
    gateway 198.51.100.1
iface eth0 inet6 static
    address 2001:db8:1::a/64
    gateway 2001:db8:ff::1
    accept_ra 0
    autoconf 0
    up ip -6 addr add 2001:db8:1::b/64 dev eth0 || true
    down ip -6 addr del 2001:db8:1::b/64 dev eth0 || true
    up ip -6 addr add 2001:db8:1::c/64 dev eth0 || true
    down ip -6 addr del 2001:db8:1::c/64 dev eth0 || true
EOF
  diff -u "$work/single.exp" "$work/single.out" || fail 'single-NIC dual-stack interfaces'
}
expect_ok 'interfaces: single NIC dual stack' t_render_single

t_render_dual() {
  write_env "$work/dual.env" IPV4_MODE=static IPV4_ADDR=203.0.113.10 IPV4_PREFIX=32 IPV4_GW=198.51.100.1 \
    IPV6_MODE=static IPV6_ADDR=2001:db8:1::a/64 IPV6_GW=2001:db8:ff::1 IPV6_EXTRA_ADDRS=
  reinstall_render_interfaces_preview "$work/dual.env" eth0 eth1 >"$work/dual.out"
  cat >"$work/dual.exp" <<'EOF'
source /etc/network/interfaces.d/*

auto lo
iface lo inet loopback

auto eth0
iface eth0 inet static
    address 203.0.113.10/32
    gateway 198.51.100.1

auto eth1
iface eth1 inet6 static
    address 2001:db8:1::a/64
    gateway 2001:db8:ff::1
    accept_ra 0
    autoconf 0
EOF
  diff -u "$work/dual.exp" "$work/dual.out" || fail 'dual-NIC dual-stack interfaces'
}
expect_ok 'interfaces: two NICs dual stack' t_render_dual

t_render_dhcp() {
  write_env "$work/dhcp.env" IPV4_MODE=dhcp IPV4_ADDR=192.0.2.50 IPV4_PREFIX=24 IPV4_GW=192.0.2.1 \
    IPV6_MODE=auto IPV6_ADDR= IPV6_GW= IPV6_EXTRA_ADDRS=
  reinstall_render_interfaces_preview "$work/dhcp.env" eth0 eth0 >"$work/dhcp.out"
  cat >"$work/dhcp.exp" <<'EOF'
source /etc/network/interfaces.d/*

auto lo
iface lo inet loopback

auto eth0
iface eth0 inet dhcp
iface eth0 inet6 auto
EOF
  diff -u "$work/dhcp.exp" "$work/dhcp.out" || fail 'dhcp interfaces'
}
expect_ok 'interfaces: dhcp' t_render_dhcp

# ---- 6. custom.cfg, cleanup and leftover detection ----------------------------

t_custom_cfg_roundtrip() {
  use_paths "$work/cfg-user"
  printf '%s\n' '# user entry' "menuentry 'rescue' {" '  linux /vmlinuz single' '}' >"$REINSTALL_CUSTOM_CFG"
  cp -- "$REINSTALL_CUSTOM_CFG" "$work/cfg-user.orig"
  reinstall_write_custom_cfg 1111-2222 /404-reinstall ext2
  grep -Fxq "$REINSTALL_MARK_BEGIN" "$REINSTALL_CUSTOM_CFG" || fail 'marker block not written'
  grep -Fq -- "--id reinstall-debian13" "$REINSTALL_CUSTOM_CFG" || fail 'menuentry id'
  grep -Fq "menuentry 'rescue'" "$REINSTALL_CUSTOM_CFG" || fail 'user entry lost after write'
  cmp -s "$work/cfg-user.orig" "$REINSTALL_CUSTOM_BAK" || fail 'backup differs from original'
  reinstall_write_custom_cfg 1111-2222 /404-reinstall ext2
  [[ "$(grep -cFx "$REINSTALL_MARK_BEGIN" "$REINSTALL_CUSTOM_CFG")" == 1 ]] || fail 'rewrite duplicated the marker block'
  reinstall_cleanup
  cmp -s "$work/cfg-user.orig" "$REINSTALL_CUSTOM_CFG" || fail 'user custom.cfg changed after cleanup'
  [[ ! -e "$REINSTALL_CUSTOM_BAK" ]] || fail 'backup left behind'
  reinstall_cleanup
  cmp -s "$work/cfg-user.orig" "$REINSTALL_CUSTOM_CFG" || fail 'second cleanup changed custom.cfg'
}
expect_ok 'custom.cfg user content survives write and cleanup' t_custom_cfg_roundtrip

t_custom_cfg_strip() {
  use_paths "$work/cfg-strip"
  printf '%s\n' '# keep me' "$REINSTALL_MARK_BEGIN" 'menuentry x {' '}' "$REINSTALL_MARK_END" '# keep me too' >"$REINSTALL_CUSTOM_CFG"
  reinstall_cleanup
  [[ "$(cat "$REINSTALL_CUSTOM_CFG")" == $'# keep me\n# keep me too' ]] || fail 'marker block not stripped'
}
expect_ok 'cleanup strips only the marker block' t_custom_cfg_strip

t_custom_cfg_new() {
  use_paths "$work/cfg-new"
  reinstall_write_custom_cfg 1111-2222 /404-reinstall xfs
  grep -Fq 'insmod xfs' "$REINSTALL_CUSTOM_CFG" || fail 'xfs module'
  [[ ! -e "$REINSTALL_CUSTOM_BAK" ]] || fail 'backup created for a missing custom.cfg'
  reinstall_cleanup
  [[ ! -e "$REINSTALL_CUSTOM_CFG" ]] || fail 'created custom.cfg not removed'
  reinstall_cleanup
}
expect_ok 'custom.cfg created by the script is removed' t_custom_cfg_new

# The whole menuentry for both firmwares: UEFI only adds insmod all_video as its first line.
uefi_custom_cfg() {
  use_paths "$work/uefi-cfg-$1"
  REINSTALL_FIRMWARE=$1
  reinstall_write_custom_cfg 1111-2222 /404-reinstall ext2
  cat -- "$REINSTALL_CUSTOM_CFG" >"$work/uefi-cfg-$1.out"
}
uefi_cfg_body=$(cat <<'EOF'
  insmod part_gpt; insmod part_msdos; insmod ext2
  search --no-floppy --fs-uuid --set=root 1111-2222
  linux /404-reinstall/linux auto=true priority=critical lowmem/low=1 net.ifnames=0 biosdevname=0 language=en country=US locale=en_US.UTF-8 keymap=us
  initrd /404-reinstall/initrd.gz
}
### END 404-reinstall ###
EOF
)
uefi_cfg_head=$'### BEGIN 404-reinstall ###\nmenuentry \'404-reinstall Debian 13 installer\' --id reinstall-debian13 {'
expect_ok 'custom.cfg on BIOS' uefi_custom_cfg bios
[[ "$(cat "$work/uefi-cfg-bios.out")" == "$uefi_cfg_head"$'\n'"$uefi_cfg_body" ]] || fail "BIOS custom.cfg changed: $(cat "$work/uefi-cfg-bios.out")"
expect_ok 'custom.cfg on UEFI' uefi_custom_cfg uefi
[[ "$(cat "$work/uefi-cfg-uefi.out")" == "$uefi_cfg_head"$'\n  insmod all_video\n'"$uefi_cfg_body" ]] || fail "UEFI custom.cfg: $(cat "$work/uefi-cfg-uefi.out")"

t_leftover_signals() {
  use_paths "$work/leftover"
  printf 'saved_entry=0\n' >"$FAKE_GRUBENV"
  if reinstall_detect_leftover; then fail "false leftover: ${REINSTALL_LEFTOVERS[*]}"; fi
  mkdir -p "$REINSTALL_BOOT_DIR"
  reinstall_detect_leftover || fail 'boot dir not detected'
  rm -rf -- "$REINSTALL_BOOT_DIR"
  mkdir -p "$REINSTALL_BOOT_TMP_DIR"
  reinstall_detect_leftover || fail 'tmp dir not detected'
  rm -rf -- "$REINSTALL_BOOT_TMP_DIR"
  printf '%s\n' "$REINSTALL_MARK_BEGIN" "$REINSTALL_MARK_END" >"$REINSTALL_CUSTOM_CFG"
  reinstall_detect_leftover || fail 'custom.cfg marker not detected'
  rm -f -- "$REINSTALL_CUSTOM_CFG"
  printf 'saved_entry=0\nnext_entry=reinstall-debian13\n' >"$FAKE_GRUBENV"
  reinstall_detect_leftover || fail 'next_entry not detected'
  reinstall_cleanup
  [[ "$(cat "$FAKE_GRUBENV")" == 'saved_entry=0' ]] || fail 'next_entry not unset'
  if reinstall_detect_leftover; then fail 'leftover after cleanup'; fi
  # Fifth signal: a custom.cfg backup without any marker block; cleanup restores it.
  printf '# original\n' >"$REINSTALL_CUSTOM_BAK"
  printf '# edited later\n' >"$REINSTALL_CUSTOM_CFG"
  reinstall_detect_leftover || fail 'custom.cfg.404bak not detected'
  [[ "${REINSTALL_LEFTOVERS[*]}" == *custom.cfg.404bak* ]] || fail "backup signal text: ${REINSTALL_LEFTOVERS[*]}"
  reinstall_cleanup
  [[ "$(cat "$REINSTALL_CUSTOM_CFG")" == '# original' && ! -e "$REINSTALL_CUSTOM_BAK" ]] || fail 'backup not restored'
  if reinstall_detect_leftover; then fail 'leftover after restoring backup'; fi
  rm -f -- "$REINSTALL_CUSTOM_CFG"
  # Someone else's next_entry is not ours: neither a leftover nor touched by cleanup.
  printf 'next_entry=1\n' >"$FAKE_GRUBENV"
  if reinstall_detect_leftover; then fail 'foreign next_entry counted as leftover'; fi
  reinstall_cleanup
  [[ "$(cat "$FAKE_GRUBENV")" == 'next_entry=1' ]] || fail 'cleanup touched a foreign next_entry'
}
expect_ok 'leftover detection recognises all five signals' t_leftover_signals

t_leftover_prompt_no() {
  use_paths "$work/leftover-no"
  mkdir -p "$REINSTALL_BOOT_DIR"
  ask_yes_no() { [[ "$1" == '是否清除这些遗留？' && "$2" == true ]] || fail "prompt: $1 $2"; return 1; }
  reinstall_check_leftover
  fail 'declining leftover cleanup did not exit'
}
expect_ok 'declining leftover cleanup exits 0' t_leftover_prompt_no
grep -Fq '检测到上次未完成的重装准备（下次重启可能会清空整机）' "$work/last.out" || fail 'leftover warning text'
[[ -d "$work/leftover-no/boot/404-reinstall" ]] || fail 'declined leftover was removed'

t_leftover_prompt_yes() {
  use_paths "$work/leftover-yes"
  mkdir -p "$REINSTALL_BOOT_DIR" "$REINSTALL_BOOT_TMP_DIR"
  ask_yes_no() { return 0; }
  acquire_lock() { :; }
  reinstall_check_leftover
  [[ ! -e "$REINSTALL_BOOT_DIR" && ! -e "$REINSTALL_BOOT_TMP_DIR" ]] || fail 'accepted leftover not removed'
}
expect_ok 'accepting leftover cleanup removes it' t_leftover_prompt_yes

# ---- 7. gpgv status parsing ---------------------------------------------------

good_sig() {
  printf '[GNUPG:] NEWSIG\n[GNUPG:] KEY_CONSIDERED %s 0\n[GNUPG:] GOODSIG %s Debian Archive Signing Key\n' "$1" "${1: -16}"
  printf '[GNUPG:] VALIDSIG %s 2026-11-01 1793500000 0 4 0 22 8 01 %s\n' "$1" "$1"
}
good_sig AAAA1111BBBB2222CCCC3333DDDD4444EEEE5555 >"$work/gpg-all-good"
good_sig 1111222233334444555566667777888899990000 >>"$work/gpg-all-good"
{
  good_sig AAAA1111BBBB2222CCCC3333DDDD4444EEEE5555
  printf '[GNUPG:] NEWSIG\n[GNUPG:] ERRSIG 0123456789ABCDEF 22 8 01 1793500000 9 -\n[GNUPG:] NO_PUBKEY 0123456789ABCDEF\n'
} >"$work/gpg-nopub"
{
  good_sig AAAA1111BBBB2222CCCC3333DDDD4444EEEE5555
  printf '[GNUPG:] NEWSIG\n[GNUPG:] BADSIG 7777888899990000 Debian Archive Signing Key\n'
} >"$work/gpg-bad"
printf '[GNUPG:] NEWSIG\n[GNUPG:] ERRSIG 0123456789ABCDEF 22 8 01 1793500000 9 -\n[GNUPG:] NO_PUBKEY 0123456789ABCDEF\n' >"$work/gpg-novalid"
{
  good_sig AAAA1111BBBB2222CCCC3333DDDD4444EEEE5555
  printf '[GNUPG:] NEWSIG\n[GNUPG:] ERRSIG 0123456789ABCDEF 22 8 01 1793500000 4 -\n'
} >"$work/gpg-errsig"
{
  good_sig AAAA1111BBBB2222CCCC3333DDDD4444EEEE5555
  printf '[GNUPG:] EXPKEYSIG 6ED0E7B82643E131 Debian Archive Signing Key\n'
} >"$work/gpg-expkey"

t_gpg_ok() { reinstall_check_gpg_status "$1"; }
t_gpg_reject() { if reinstall_check_gpg_status "$1"; then fail "accepted $1"; fi; }
expect_ok 'gpg: all signatures valid' t_gpg_ok "$work/gpg-all-good"
expect_ok 'gpg: valid plus NO_PUBKEY' t_gpg_ok "$work/gpg-nopub"
grep -Fq '0123456789ABCDEF' "$work/last.out" || fail 'tolerated NO_PUBKEY not logged'
expect_ok 'gpg: BADSIG rejected' t_gpg_reject "$work/gpg-bad"
expect_ok 'gpg: no VALIDSIG rejected' t_gpg_reject "$work/gpg-novalid"
expect_ok 'gpg: ERRSIG without NO_PUBKEY rejected' t_gpg_reject "$work/gpg-errsig"
expect_ok 'gpg: EXPKEYSIG rejected' t_gpg_reject "$work/gpg-expkey"
expect_ok 'gpg: empty status rejected' t_gpg_reject /dev/null

# ---- 8. test switch -----------------------------------------------------------

t_test_mode() {
  local mode
  for mode in dry-run selfcheck-fail no-reboot; do
    VPS_INIT_REINSTALL_TEST=$mode
    reinstall_parse_test_mode
    [[ "$REINSTALL_TEST_MODE" == "$mode" ]] || fail "test mode $mode"
  done
  unset VPS_INIT_REINSTALL_TEST
  reinstall_parse_test_mode
  [[ -z "$REINSTALL_TEST_MODE" ]] || fail 'unset test mode'
}
expect_ok 'valid VPS_INIT_REINSTALL_TEST values' t_test_mode
t_test_mode_bad() { VPS_INIT_REINSTALL_TEST=dryrun; reinstall_parse_test_mode; }
expect_die 'invalid VPS_INIT_REINSTALL_TEST' 'VPS_INIT_REINSTALL_TEST 取值无效：dryrun' t_test_mode_bad

# ---- 9. trap integration while armed -------------------------------------------

t_armed_die() {
  use_paths "$work/armed-die"
  mkdir -p "$REINSTALL_BOOT_TMP_DIR" "$REINSTALL_BOOT_DIR"
  REINSTALL_ARMED=true
  die 'simulated failure'
}
expect_die 'die while armed' 'simulated failure' t_armed_die
[[ ! -e "$work/armed-die/boot/404-reinstall" && ! -e "$work/armed-die/boot/404-reinstall.tmp" ]] || fail 'die did not clean up'

t_armed_signal() {
  use_paths "$work/armed-signal"
  mkdir -p "$REINSTALL_BOOT_DIR"
  reinstall_write_custom_cfg 1111-2222 /404-reinstall ext2
  printf 'next_entry=reinstall-debian13\n' >"$FAKE_GRUBENV"
  REINSTALL_ARMED=true
  on_signal INT
}
expect_die 'signal while armed' '收到 INT' t_armed_signal
[[ ! -e "$work/armed-signal/boot/404-reinstall" && ! -e "$work/armed-signal/boot/grub/custom.cfg" ]] || fail 'signal did not clean up'
[[ ! -s "$work/armed-signal/boot/grub/grubenv" ]] || fail 'signal did not unset next_entry'

t_armed_exit() {
  use_paths "$work/armed-exit"
  mkdir -p "$REINSTALL_BOOT_DIR"
  trap cleanup EXIT
  REINSTALL_ARMED=true
  exit 3
}
expect_die 'plain exit while armed' '重装准备未完成' t_armed_exit
[[ ! -e "$work/armed-exit/boot/404-reinstall" ]] || fail 'EXIT trap did not clean up'

t_disarmed_die() {
  use_paths "$work/disarmed"
  mkdir -p "$REINSTALL_BOOT_DIR"
  die 'not armed'
}
expect_die 'die while not armed' 'not armed' t_disarmed_die
[[ -d "$work/disarmed/boot/404-reinstall" ]] || fail 'cleanup ran while not armed'

# ---- 10. download, verification and overlay with mocked curl/gpgv ---------------

fix="$work/fixture"
mirror="$fix/mirror/dists/trixie"
images="$mirror/main/installer-amd64/current/images"
mkdir -p "$images/netboot/debian-installer/amd64"
printf 'fixture kernel\n' >"$images/netboot/debian-installer/amd64/linux"
: >"$images/netboot/debian-installer/amd64/initrd.gz"
printf 'signed fixture\n' >"$mirror/InRelease"
{
  printf '%s  ./netboot/debian-installer/amd64/linux\n' "$(sha256sum "$images/netboot/debian-installer/amd64/linux" | cut -d' ' -f1)"
  printf '%s  ./netboot/debian-installer/amd64/initrd.gz\n' "$(sha256sum "$images/netboot/debian-installer/amd64/initrd.gz" | cut -d' ' -f1)"
} >"$images/SHA256SUMS"
sums_hash=$(sha256sum "$images/SHA256SUMS" | cut -d' ' -f1)
for codename in trixie bookworm; do
  printf 'Origin: Debian\nSuite: stable\nCodename: %s\nSHA256:\n %s 1234 main/installer-amd64/current/images/SHA256SUMS\n %s 99 main/Contents-amd64\n' \
    "$codename" "$sums_hash" "$(printf '%064d' 0)" >"$fix/Release-$codename"
done
FAKE_RELEASE="$fix/Release-trixie"
FAKE_GPG_STATUS="$work/gpg-all-good"

install_download_fakes() {
  curl() {
    local IFS=' ' url='' out=''
    printf '%s\n' "$*" >>"$fix/curl.log"
    printf 'curl\n' >>"$fix/order.log"
    while (( $# )); do
      case "$1" in
        -o) out=$2; shift 2 ;;
        https://*) url=$1; shift ;;
        *) shift ;;
      esac
    done
    [[ -f "$fix/mirror/${url#https://deb.debian.org/debian/}" ]] || return 22
    cp -- "$fix/mirror/${url#https://deb.debian.org/debian/}" "$out"
  }
  gpgv() {
    local out=''
    while (( $# )); do
      case "$1" in
        --output) out=$2; shift 2 ;;
        --status-fd|--keyring) shift 2 ;;
        *) shift ;;
      esac
    done
    cat -- "$FAKE_GPG_STATUS" >&3
    cp -- "$FAKE_RELEASE" "$out"
    echo 'gpgv: fixture log' >&2
    return 2
  }
}

t_dry_run() {
  use_paths "$work/dry"
  use_host
  install_download_fakes
  printf '# user custom\n' >"$REINSTALL_CUSTOM_CFG"
  printf 'saved_entry=0\n' >"$FAKE_GRUBENV"
  REINSTALL_TEST_MODE='dry-run'
  REINSTALL_KEYS=("command=\"/bin/false\" $pub" "$paste_pub")
  reinstall_confirm() { :; }
  run_reinstall
  [[ ! -e "$REINSTALL_BOOT_DIR" && ! -e "$REINSTALL_BOOT_TMP_DIR" ]] || fail 'dry-run left files in /boot'
  [[ "$(cat "$REINSTALL_CUSTOM_CFG")" == '# user custom' && ! -e "$REINSTALL_CUSTOM_BAK" ]] || fail 'dry-run touched custom.cfg'
  [[ "$(cat "$FAKE_GRUBENV")" == 'saved_entry=0' ]] || fail 'dry-run touched grubenv'
  [[ "$REINSTALL_ARMED" == false ]] || fail 'dry-run stayed armed'
}
rm -f "$fix/curl.log"
expect_ok 'dry-run downloads, prints and cleans up' t_dry_run
# The authorized_keys preview follows the interfaces preview and lists one ssh-keygen -l line per key.
awk '/网卡配置预览/ {n=NR} /404\/authorized_keys（将写入新系统）/ {k=NR} /dry-run 完成/ {d=NR} END {exit !(n && k && d && n < k && k < d)}' "$work/last.out" ||
  fail 'dry-run authorized_keys preview missing or out of order'
grep -Fxq "$(ssh-keygen -l -f "$work/fixture-key.pub")" "$work/last.out" || fail 'dry-run preview lacks the file key fingerprint'
grep -Fxq "$paste_fp" "$work/last.out" || fail 'dry-run preview lacks the second key fingerprint'
[[ "$(sed -n '/404\/authorized_keys（将写入新系统）/,/^\[INFO\] =====/p' "$work/last.out" | grep -c 'SHA256:')" == 2 ]] ||
  fail 'dry-run preview does not list exactly one line per key'
for line in 'd-i pkgsel/upgrade select safe-upgrade' "IPV4_ADDR='203.0.113.10'" 'auto eth1' 'dry-run 完成'; do
  grep -Fq -- "$line" "$work/last.out" || fail "dry-run output lacks [$line]"
done
[[ "$(grep -c '' "$fix/curl.log")" == 4 ]] || fail 'dry-run did not make exactly four downloads'
while IFS= read -r line; do
  [[ "$line" == "--proto =https --tlsv1.2 -fsSL --retry 3 --connect-timeout 15 https://deb.debian.org/debian/dists/trixie/"*' -o '* ]] ||
    fail "curl options: $line"
done <"$fix/curl.log"

t_missing_gpgv_flow() {
  use_paths "$work/gpgv-install"
  use_host
  install_download_fakes
  REINSTALL_TEST_MODE='dry-run'
  REINSTALL_NEED_GPGV=true
  reinstall_generate_password() { :; }
  # dry-run asks both confirmation questions, including a re-ask after Enter.
  REPLIES=('' y '' y)
  paste_fakes
  apt_get() {
    local IFS=' '
    printf 'apt_get %s\n' "$*" >>"$fix/order.log"
    [[ "$REINSTALL_ARMED" == false && ! -e "$REINSTALL_BOOT_TMP_DIR" ]] || fail 'gpgv installed after arming'
  }
  run_reinstall
  (( REPLY_I == 4 )) || fail "dry-run confirmation asked $REPLY_I times"
  [[ "$(cat "$work/paste.prompts")" == "$unknown_keys_prompt"$'\n'"$disk_prompt"$'\n'"$pass_prompt"$'\n'"$pass_prompt" ]] || fail "dry-run prompts: $(cat "$work/paste.prompts")"
  [[ "$REINSTALL_NEED_GPGV" == false ]] || fail 'gpgv still flagged after install'
  [[ ! -e "$REINSTALL_BOOT_DIR" && ! -e "$REINSTALL_BOOT_TMP_DIR" ]] || fail 'dry-run with gpgv install left files'
}
rm -f "$fix/order.log" "$fix/curl.log"
expect_ok 'missing gpgv: summary line, install before download' t_missing_gpgv_flow
grep -Fq '将先安装 gpgv（Debian 官方包，用于校验安装文件签名）' "$work/last.out" || fail 'summary lacks the gpgv line'
[[ "$(head -n 2 "$fix/order.log")" == $'apt_get update\napt_get install -y --no-install-recommends gpgv' ]] ||
  fail "gpgv update/install calls or order (both before the first download): $(cat "$fix/order.log")"
[[ "$(grep -c '^apt_get' "$fix/order.log")" == 2 && "$(grep -c '^curl$' "$fix/order.log")" == 4 ]] || fail 'unexpected apt_get/curl calls'

t_gpgv_update_fails() {
  use_paths "$work/gpgv-update-fail"
  use_host
  install_download_fakes
  REINSTALL_NEED_GPGV=true
  reinstall_generate_password() { :; }
  confirm_tty
  apt_get() { local IFS=' '; printf 'apt_get %s\n' "$*" >>"$fix/order.log"; [[ "$1" != update ]]; }
  run_reinstall
}
rm -f "$fix/order.log"
expect_die 'apt update failure stops before install and download' '更新软件包索引失败，无法安装 gpgv；尚未改动任何启动项' t_gpgv_update_fails
[[ "$(cat "$fix/order.log")" == 'apt_get update' ]] || fail "update failure still installed or downloaded: $(cat "$fix/order.log")"

# APT_WAIT_MAX is readonly and read from VPS_INIT_APT_WAIT when the script is sourced.
t_apt_wait() { reinstall_preflight; }
VPS_INIT_APT_WAIT=abc expect_die 'reinstall path rejects a non-numeric VPS_INIT_APT_WAIT' 'VPS_INIT_APT_WAIT 必须是 >=60 的整数秒' t_apt_wait
VPS_INIT_APT_WAIT=59 expect_die 'reinstall path rejects VPS_INIT_APT_WAIT below 60' 'VPS_INIT_APT_WAIT 必须是 >=60 的整数秒' t_apt_wait

t_gpgv_install_fails() {
  use_paths "$work/gpgv-fail"
  use_host
  install_download_fakes
  REINSTALL_NEED_GPGV=true
  reinstall_generate_password() { :; }
  confirm_tty
  apt_get() { [[ "$1" != install ]] || return 100; }
  run_reinstall
}
rm -f "$fix/order.log"
expect_die 'gpgv install failure stops before download' '安装 gpgv 失败；尚未改动任何启动项' t_gpgv_install_fails
[[ ! -e "$fix/order.log" ]] || fail 'download started after a failed gpgv install'
[[ ! -e "$work/gpgv-fail/boot/404-reinstall" && ! -e "$work/gpgv-fail/boot/404-reinstall.tmp" && ! -e "$work/gpgv-fail/boot/grub/custom.cfg" ]] ||
  fail 'gpgv install failure left boot changes'

t_bad_codename() {
  use_paths "$work/codename"
  use_host
  install_download_fakes
  FAKE_RELEASE="$fix/Release-bookworm"
  reinstall_confirm() { :; }
  run_reinstall
}
expect_die 'Codename must be trixie' 'Release 的 Codename 不是 trixie（实际 bookworm）' t_bad_codename
[[ ! -e "$work/codename/boot/404-reinstall.tmp" ]] || fail 'Codename failure did not clean up'

t_bad_signature() {
  use_paths "$work/badsig"
  use_host
  install_download_fakes
  FAKE_GPG_STATUS="$work/gpg-bad"
  reinstall_confirm() { :; }
  run_reinstall
}
expect_die 'BADSIG stops the download' 'InRelease GPG 签名校验失败' t_bad_signature
[[ ! -e "$work/badsig/boot/404-reinstall.tmp" ]] || fail 'signature failure did not clean up'

t_bad_kernel_hash() {
  use_paths "$work/badhash"
  use_host
  install_download_fakes
  curl() {
    local IFS=' ' url='' out=''
    while (( $# )); do case "$1" in -o) out=$2; shift 2 ;; https://*) url=$1; shift ;; *) shift ;; esac; done
    if [[ "$url" == */linux ]]; then printf 'tampered\n' >"$out"; return 0; fi
    cp -- "$fix/mirror/${url#https://deb.debian.org/debian/}" "$out"
  }
  reinstall_confirm() { :; }
  run_reinstall
}
expect_die 'tampered kernel is rejected' 'netboot linux SHA256 校验失败' t_bad_kernel_hash
[[ ! -e "$work/badhash/boot/404-reinstall.tmp" && ! -e "$work/badhash/boot/404-reinstall" ]] || fail 'hash failure did not clean up'

t_overlay() {
  use_paths "$work/overlay"
  use_host
  install_download_fakes
  reinstall_download_and_verify
  reinstall_build_overlay
  [[ -z "$REINSTALL_STAGE_DIR" ]] || fail 'stage dir not reset'
  # The fixture initrd is empty, so initrd.gz is exactly the appended overlay.
  mkdir -p "$work/overlay/x"
  (cd "$work/overlay/x" && gzip -dc "$REINSTALL_BOOT_DIR/initrd.gz" | cpio -idm --quiet --no-absolute-filenames)
  gzip -dc "$REINSTALL_BOOT_DIR/initrd.gz" | cpio -itv --quiet >"$work/overlay/list"
}
expect_ok 'overlay archive is built' t_overlay
x="$work/overlay/x"
for path in preseed.cfg 404/net.env 404/early.sh 404/late.sh 404/authorized_keys usr/lib/finish-install.d/50404-reinstall-cleanup; do
  [[ -f "$x/$path" ]] || fail "overlay lacks $path"
done
for path in 404/early.sh 404/late.sh usr/lib/finish-install.d/50404-reinstall-cleanup; do
  [[ -x "$x/$path" ]] || fail "overlay $path not executable"
done
grep -Eq '^-rwxr-xr-x +1 root +root .* usr/lib/finish-install\.d/50404-reinstall-cleanup$' "$work/overlay/list" || fail 'finish hook mode/owner in archive'
for dir in usr usr/lib usr/lib/finish-install.d; do
  grep -Eq "^drwxr-xr-x +[0-9]+ root +root .* ${dir//./\\.}\$" "$work/overlay/list" || fail "archive dir $dir must be 0755 root"
done
grep -Fxq "$pub" "$x/404/authorized_keys" || fail 'authorized_keys content'

# ---- 11. embedded POSIX scripts ----------------------------------------------

gen="$work/gen"
mkdir -p "$gen"
t_generate() {
  reinstall_write_early_sh "$gen/early.sh"
  reinstall_write_late_sh "$gen/late.sh"
  reinstall_write_finish_cleanup "$gen/50404-reinstall-cleanup"
}
expect_ok 'generate embedded scripts' t_generate
command -v shellcheck >/dev/null 2>&1 || fail 'shellcheck is required'
for script in early.sh late.sh 50404-reinstall-cleanup; do
  sh -n "$gen/$script" || fail "sh -n $script"
  shellcheck -s sh "$gen/$script" || fail "shellcheck -s sh $script"
done
head -n 2 "$gen/50404-reinstall-cleanup" | grep -Fxq 'set -u' || fail 'finish hook must use set -u'
if grep -Eq '^[[:space:]]*set -e' "$gen/50404-reinstall-cleanup"; then fail 'finish hook must not use set -e'; fi
grep -Fq 'abort_and_reboot' "$gen/early.sh" || fail 'early.sh lacks abort_and_reboot'
grep -Fq 'sleep "$SELFCHECK_DELAY"' "$gen/early.sh" || fail 'early.sh selfcheck delay'
grep -Fq 'render_interfaces "$v4_if" "$v6_if" > /target/etc/network/interfaces' "$gen/late.sh" || fail 'late.sh uses the shared renderer'

# Run the finish hook against a fake in-target: purge only installed packages, never fail.
fake="$work/fake-bin"
mkdir -p "$fake"
cat >"$fake/in-target" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >>"$FAKE_LOG"
if [ "$1" = --pass-stdout ]; then
    shift
    case "$*" in
        *" qemu-guest-agent") printf 'install ok installed' ;;
        *" task-english") printf 'install ok installed' ;;
        *" os-prober") printf 'deinstall ok config-files' ;;
        *) exit 1 ;;
    esac
    exit 0
fi
case "$*" in
    "apt-get -y purge"*) exit 100 ;;
    *) exit 0 ;;
esac
EOF
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >>"$FAKE_SYSLOG"\n' >"$fake/logger"
chmod +x "$fake/in-target" "$fake/logger"
FAKE_LOG="$work/in-target.log" FAKE_SYSLOG="$work/syslog" PATH="$fake:$PATH" sh "$gen/50404-reinstall-cleanup" ||
  fail 'finish hook returned non-zero'
grep -Fxq 'apt-get -y purge qemu-guest-agent task-english' "$work/in-target.log" || fail "finish hook purge list: $(cat "$work/in-target.log")"
grep -Fxq 'apt-get -y autoremove --purge' "$work/in-target.log" || fail 'finish hook autoremove'
[[ "$(grep -c -- '--pass-stdout dpkg-query' "$work/in-target.log")" == 12 ]] || fail 'finish hook did not query all 12 packages'
grep -Fq 'purge failed (rc=100), continuing' "$work/syslog" || fail 'finish hook did not log the purge failure'

# early.sh net: IPv6 is disabled for the installer before and after the MAC wait, never failing.
[[ "$(grep -Fxc '        disable_installer_ipv6 /proc/sys/net/ipv6/conf' "$gen/early.sh")" == 2 ]] || fail 'early.sh must disable IPv6 exactly twice'
awk '
  /^    net\)$/ {n=NR}
  n && !k && /^        disable_installer_ipv6 \/proc\/sys\/net\/ipv6\/conf$/ { if (!c1) c1=NR; else c2=NR }
  n && !w && /while \[ "\$i" -lt 15 \]/ {w=NR}
  n && !d && /^        done$/ {d=NR}
  n && !l && /global IPv6 addresses left/ {l=NR}
  n && !f && /^        if \[ -n "\$v4_if" \]; then$/ {f=NR}
  /^    check\)$/ {k=NR}
  END {exit !(n && c1 && w && d && c2 && l && f && k && n < c1 && c1 < w && w < d && d < c2 && c2 < l && l < f && f < k)}
' "$gen/early.sh" || fail 'early.sh net: IPv6 disable calls not before and after the MAC loop'
# The function itself, cut from the generated early.sh, under set -eu with sh and dash.
sh_fn() { awk -v f="$1() {" '$0 == f {p=1} p {print} p && $0 == "}" {exit}' "$gen/early.sh"; }
{
  printf 'set -eu\n'
  sh_fn log_msg
  sh_fn disable_installer_ipv6
  printf 'disable_installer_ipv6 "$1"\necho "rc=$?"\n'
} >"$work/disable-ipv6.sh"
grep -Fxq 'disable_installer_ipv6() {' "$work/disable-ipv6.sh" || fail 'disable_installer_ipv6 not found in early.sh'
conf_tree() {
  local d
  rm -rf -- "$1"
  for d in default all eth0 eth1; do mkdir -p "$1/$d"; printf '0\n' >"$1/$d/disable_ipv6"; done
}
v6_shells=(sh)
if command -v dash >/dev/null 2>&1; then v6_shells+=(dash); fi
for v6_sh in "${v6_shells[@]}"; do
  conf="$work/v6conf-$v6_sh"
  conf_tree "$conf"
  out=$(PATH="$fake:$PATH" FAKE_SYSLOG="$work/syslog" "$v6_sh" "$work/disable-ipv6.sh" "$conf" 2>&1) || fail "$v6_sh: disable_installer_ipv6 exited: $out"
  [[ "$out" == rc=0 ]] || fail "$v6_sh: disable_installer_ipv6 output: $out"
  for d in default all eth0 eth1; do [[ "$(cat "$conf/$d/disable_ipv6")" == 1 ]] || fail "$v6_sh: $d/disable_ipv6 not 1"; done
  out=$(PATH="$fake:$PATH" FAKE_SYSLOG="$work/syslog" "$v6_sh" "$work/disable-ipv6.sh" "$work/no-such-conf" 2>&1) || fail "$v6_sh: missing conf root exited"
  [[ "$out" == $'404-reinstall: early net: IPv6 not available in installer kernel, nothing to disable\nrc=0' ]] || fail "$v6_sh: missing conf root output: $out"
  conf_tree "$conf"
  rm -f -- "$conf/eth0/disable_ipv6"
  mkdir -- "$conf/eth0/disable_ipv6"
  out=$(PATH="$fake:$PATH" FAKE_SYSLOG="$work/syslog" "$v6_sh" "$work/disable-ipv6.sh" "$conf" 2>&1) || fail "$v6_sh: unwritable entry exited: $out"
  [[ "$out" == "404-reinstall: early net: failed to write $conf/eth0/disable_ipv6"$'\nrc=0' ]] || fail "$v6_sh: unwritable entry output: $out"
  for d in default all eth1; do [[ "$(cat "$conf/$d/disable_ipv6")" == 1 ]] || fail "$v6_sh: $d/disable_ipv6 not written after a failure"; done
done

# early.sh check: the installer must boot in the firmware mode recorded in net.env. The generated
# early.sh runs against a fake root (every /sys path and net.env redirected), with reboot and
# sleep replaced; abort_and_reboot then ends with exit 1.
awk '
  /^    check\)$/ {c=NR}
  c && !s && /sectors mismatch/ {s=NR}
  c && !f && /firmware mismatch: expected uefi/ {f=NR}
  c && !n && /IPv4 MAC \$IPV4_MAC not found/ {n=NR}
  END {exit !(c && s && f && n && c < s && s < f && f < n)}
' "$gen/early.sh" || fail 'early.sh check: firmware check not between the disk and NIC checks'
uefi_early_bin="$work/uefi-early-bin"
mkdir -p "$uefi_early_bin"
printf '#!/bin/sh\nexit 0\n' >"$uefi_early_bin/reboot"
printf '#!/bin/sh\nexit 0\n' >"$uefi_early_bin/sleep"
chmod +x "$uefi_early_bin/reboot" "$uefi_early_bin/sleep"
uefi_early_env() {
  use_host
  REINSTALL_V6_MODE=none REINSTALL_V6_ADDR='' REINSTALL_V6_GW='' REINSTALL_V6_MAC='' REINSTALL_V6_IFACE=''
  REINSTALL_FIRMWARE=$1
  reinstall_write_net_env "$2"
}
# uefi_early_run <FIRMWARE in net.env> <installer has /sys/firmware/efi: yes|no>
uefi_early_run() {
  local root="$work/uefi-early-$1-$2"
  rm -rf -- "$root"
  mkdir -p "$root/sys/block/vda" "$root/sys/class/net/eth0"
  printf '83886080\n' >"$root/sys/block/vda/size"
  printf '02:00:00:00:00:01\n' >"$root/sys/class/net/eth0/address"
  if [[ "$2" == yes ]]; then mkdir -p "$root/sys/firmware/efi"; fi
  expect_ok "early.sh check net.env ($1)" uefi_early_env "$1" "$root/net.env"
  sed -E "s#([ \"])/sys/#\\1$root/sys/#g; s#/404/net\\.env#$root/net.env#" "$gen/early.sh" >"$root/early.sh"
  grep -Fq "[ ! -d $root/sys/firmware/efi ]" "$root/early.sh" || fail 'early.sh firmware path not redirected'
  grep -Fq "[ -e $root/sys/firmware/efi ]" "$root/early.sh" || fail 'early.sh BIOS firmware path not redirected'
  set +e
  uefi_early_out=$(PATH="$uefi_early_bin:$fake:$PATH" FAKE_SYSLOG="$work/syslog" sh "$root/early.sh" check 2>&1)
  uefi_early_rc=$?
  set -e
}
uefi_early_run uefi no
(( uefi_early_rc != 0 )) || fail 'early.sh check: UEFI expected, BIOS booted, but no abort'
grep -Fxq '404-reinstall: SELFCHECK FAILED: firmware mismatch: expected uefi, installer booted in BIOS mode - rebooting without touching disk' <<<"$uefi_early_out" ||
  fail "early.sh check uefi/no: $uefi_early_out"
uefi_early_run bios yes
(( uefi_early_rc != 0 )) || fail 'early.sh check: BIOS expected, UEFI booted, but no abort'
grep -Fxq '404-reinstall: SELFCHECK FAILED: firmware mismatch: expected bios, installer booted in UEFI mode - rebooting without touching disk' <<<"$uefi_early_out" ||
  fail "early.sh check bios/yes: $uefi_early_out"
# A net.env without a FIRMWARE line, or with a value that is neither uefi nor bios, must abort
# and reboot like any other mismatch, never fail on an unset variable or skip the check.
uefi_early_bad() {
  local root="$work/uefi-early-$1"
  rm -rf -- "$root"
  mkdir -p "$root/sys/block/vda" "$root/sys/class/net/eth0"
  printf '83886080\n' >"$root/sys/block/vda/size"
  printf '02:00:00:00:00:01\n' >"$root/sys/class/net/eth0/address"
  expect_ok "early.sh check net.env ($1)" uefi_early_env bios "$root/net.env"
  if [[ "$1" == nofirmware ]]; then
    sed -i '/^FIRMWARE=/d' "$root/net.env"
  else
    sed -i "s/^FIRMWARE=.*/FIRMWARE='weird'/" "$root/net.env"
  fi
  sed -E "s#([ \"])/sys/#\\1$root/sys/#g; s#/404/net\\.env#$root/net.env#" "$gen/early.sh" >"$root/early.sh"
  set +e
  uefi_early_out=$(PATH="$uefi_early_bin:$fake:$PATH" FAKE_SYSLOG="$work/syslog" sh "$root/early.sh" check 2>&1)
  uefi_early_rc=$?
  set -e
}
uefi_early_bad nofirmware
(( uefi_early_rc != 0 )) || fail 'early.sh check: no FIRMWARE line, but no abort'
grep -Fxq '404-reinstall: SELFCHECK FAILED: unknown firmware mode: empty - rebooting without touching disk' <<<"$uefi_early_out" ||
  fail "early.sh check without FIRMWARE: $uefi_early_out"
if grep -Fq 'parameter not set' <<<"$uefi_early_out"; then fail "early.sh check without FIRMWARE hit set -u: $uefi_early_out"; fi
uefi_early_bad weird
(( uefi_early_rc != 0 )) || fail 'early.sh check: FIRMWARE=weird, but no abort'
grep -Fxq '404-reinstall: SELFCHECK FAILED: unknown firmware mode: weird - rebooting without touching disk' <<<"$uefi_early_out" ||
  fail "early.sh check with FIRMWARE=weird: $uefi_early_out"
if grep -Fq 'selfcheck OK' <<<"$uefi_early_out"; then fail 'early.sh check accepted an unknown firmware mode'; fi
uefi_early_run uefi yes
(( uefi_early_rc == 0 )) || fail "early.sh check uefi/yes failed: $uefi_early_out"
[[ "$uefi_early_out" == '404-reinstall: selfcheck OK: disk=vda sectors=83886080 v4_if=eth0 v6_if=none firmware=uefi' ]] ||
  fail "early.sh check uefi/yes: $uefi_early_out"
uefi_early_run bios no
(( uefi_early_rc == 0 )) || fail "early.sh check bios/no failed: $uefi_early_out"
[[ "$uefi_early_out" == '404-reinstall: selfcheck OK: disk=vda sectors=83886080 v4_if=eth0 v6_if=none firmware=bios' ]] ||
  fail "early.sh check bios/no: $uefi_early_out"

# ---- late.sh: dhcpcd noarp for a DHCP IPv4 ----------------------------------------
# ensure_dhcpcd_noarp, cut from the generated late.sh, under set -eu with sh and dash and a
# temporary directory as the root.
late_fn() { awk -v f="$1() {" '$0 == f {p=1} p {print} p && $0 == "}" {exit}' "$gen/late.sh"; }
{
  printf 'set -eu\n'
  late_fn log_msg
  late_fn ensure_dhcpcd_noarp
  printf 'ensure_dhcpcd_noarp "$1"\necho "rc=$?"\n'
} >"$work/noarp.sh"
grep -Fxq 'ensure_dhcpcd_noarp() {' "$work/noarp.sh" || fail 'ensure_dhcpcd_noarp not found in late.sh'
noarp_block=$'\n# Added by 404-tool [9]: the provider may answer ARP for the leased address (proxy ARP);\n# dhcpcd\'s address conflict check would then drop the lease in a loop.\nnoarp\n'
for v6_sh in "${v6_shells[@]}"; do
  nroot="$work/noarp-$v6_sh"
  rm -rf -- "$nroot"
  mkdir -p "$nroot/etc"
  # No dhcpcd.conf: only logged, nothing created.
  out=$(PATH="$fake:$PATH" FAKE_SYSLOG="$work/syslog" "$v6_sh" "$work/noarp.sh" "$nroot" 2>&1) || fail "$v6_sh: noarp without dhcpcd.conf exited: $out"
  [[ "$out" == "404-reinstall: late: $nroot/etc/dhcpcd.conf not found, noarp not added"$'\nrc=0' ]] || fail "$v6_sh: noarp without dhcpcd.conf output: $out"
  [[ ! -e "$nroot/etc/dhcpcd.conf" ]] || fail "$v6_sh: noarp created dhcpcd.conf"
  # noarp already there (with blanks around it): unchanged.
  printf 'hostname\n  noarp \t\nduid\n' >"$nroot/etc/dhcpcd.conf"
  cp -- "$nroot/etc/dhcpcd.conf" "$nroot/before"
  out=$(PATH="$fake:$PATH" FAKE_SYSLOG="$work/syslog" "$v6_sh" "$work/noarp.sh" "$nroot" 2>&1) || fail "$v6_sh: noarp present exited: $out"
  [[ "$out" == $'404-reinstall: late: dhcpcd noarp already present\nrc=0' ]] || fail "$v6_sh: noarp present output: $out"
  cmp -s -- "$nroot/before" "$nroot/etc/dhcpcd.conf" || fail "$v6_sh: noarp present changed dhcpcd.conf"
  printf 'hostname%s' "${noarp_block/404-tool/404-vps-tools}" >"$nroot/before"
  cp -- "$nroot/before" "$nroot/etc/dhcpcd.conf"
  PATH="$fake:$PATH" FAKE_SYSLOG="$work/syslog" "$v6_sh" "$work/noarp.sh" "$nroot" >/dev/null 2>&1
  cmp -s -- "$nroot/before" "$nroot/etc/dhcpcd.conf" || fail "$v6_sh: legacy noarp block changed"
  # Missing (a commented or longer word does not count, no newline at the end): appended once,
  # the original content untouched; a second run finds it.
  printf '# noarp\nnoarpx\nhostname\noption rapid_commit' >"$nroot/etc/dhcpcd.conf"
  cp -- "$nroot/etc/dhcpcd.conf" "$nroot/before"
  out=$(PATH="$fake:$PATH" FAKE_SYSLOG="$work/syslog" "$v6_sh" "$work/noarp.sh" "$nroot" 2>&1) || fail "$v6_sh: noarp add exited: $out"
  [[ "$out" == $'404-reinstall: late: dhcpcd noarp added\nrc=0' ]] || fail "$v6_sh: noarp add output: $out"
  [[ "$(cat "$nroot/etc/dhcpcd.conf"; printf x)" == "$(cat "$nroot/before")${noarp_block}x" ]] || fail "$v6_sh: noarp add content: $(cat "$nroot/etc/dhcpcd.conf")"
  [[ "$(grep -c '^noarp$' "$nroot/etc/dhcpcd.conf")" == 1 && "$(tail -n 1 "$nroot/etc/dhcpcd.conf")" == noarp ]] || fail "$v6_sh: noarp line"
  [[ "$(sed -n 4p "$nroot/etc/dhcpcd.conf")" == 'option rapid_commit' ]] || fail "$v6_sh: last original line not ended before the block"
  out=$(PATH="$fake:$PATH" FAKE_SYSLOG="$work/syslog" "$v6_sh" "$work/noarp.sh" "$nroot" 2>&1) || fail "$v6_sh: noarp second run exited: $out"
  [[ "$out" == $'404-reinstall: late: dhcpcd noarp already present\nrc=0' ]] || fail "$v6_sh: noarp second run output: $out"
  [[ "$(grep -c '^noarp$' "$nroot/etc/dhcpcd.conf")" == 1 ]] || fail "$v6_sh: noarp added twice"
  # Write failure: logged, rc 0, file unchanged. root ignores the file mode, so only as a user.
  if (( EUID != 0 )); then
    printf 'hostname\n' >"$nroot/etc/dhcpcd.conf"
    chmod 0444 -- "$nroot/etc/dhcpcd.conf"
    out=$(PATH="$fake:$PATH" FAKE_SYSLOG="$work/syslog" "$v6_sh" "$work/noarp.sh" "$nroot" 2>&1) || fail "$v6_sh: noarp write failure exited: $out"
    [[ "$out" == "404-reinstall: late: failed to add noarp to $nroot/etc/dhcpcd.conf"$'\nrc=0' ]] || fail "$v6_sh: noarp write failure output: $out"
    [[ "$(cat "$nroot/etc/dhcpcd.conf")" == hostname ]] || fail "$v6_sh: noarp write failure changed dhcpcd.conf"
    chmod 0644 -- "$nroot/etc/dhcpcd.conf"
    # Read failure (writable, not readable): logged, rc 0, nothing appended.
    printf 'hostname\nnoarp\n' >"$nroot/etc/dhcpcd.conf"
    cp -- "$nroot/etc/dhcpcd.conf" "$nroot/before"
    chmod 0200 -- "$nroot/etc/dhcpcd.conf"
    out=$(PATH="$fake:$PATH" FAKE_SYSLOG="$work/syslog" "$v6_sh" "$work/noarp.sh" "$nroot" 2>&1) || { chmod 0644 -- "$nroot/etc/dhcpcd.conf"; fail "$v6_sh: noarp read failure exited: $out"; }
    chmod 0644 -- "$nroot/etc/dhcpcd.conf"
    [[ "$out" == "404-reinstall: late: cannot read $nroot/etc/dhcpcd.conf, noarp not added"$'\nrc=0' ]] || fail "$v6_sh: noarp read failure output: $out"
    cmp -s -- "$nroot/before" "$nroot/etc/dhcpcd.conf" || fail "$v6_sh: noarp read failure changed dhcpcd.conf: $(cat "$nroot/etc/dhcpcd.conf")"
  else
    printf 'note: running as root, read-only and unreadable dhcpcd.conf cases skipped\n'
  fi
done
# late.sh's log_msg never fails: with stdout on a full device the next statement still runs.
{
  printf 'set -eu\n'
  late_fn log_msg
  printf 'log_msg "to a full device" >/dev/full\necho "after rc=$?"\n'
} >"$work/late-log.sh"
grep -Fxq 'log_msg() {' "$work/late-log.sh" || fail 'log_msg not found in late.sh'
for v6_sh in "${v6_shells[@]}"; do
  out=$(PATH="$fake:$PATH" FAKE_SYSLOG="$work/syslog" "$v6_sh" "$work/late-log.sh" 2>/dev/null) || fail "$v6_sh: late.sh log_msg on /dev/full stopped the script"
  [[ "$out" == 'after rc=0' ]] || fail "$v6_sh: late.sh log_msg on /dev/full: $out"
done
# Generated late.sh: called only for a DHCP IPv4, right after the interfaces file is written, and
# the dump shows the noarp lines for DHCP only.
[[ "$(grep -c 'ensure_dhcpcd_noarp /target' "$gen/late.sh")" == 1 ]] || fail 'late.sh noarp call count'
grep -A 2 -Fx 'if [ "$IPV4_MODE" = "dhcp" ]; then' "$gen/late.sh" | grep -Fxq '    ensure_dhcpcd_noarp /target' || fail 'late.sh noarp call not guarded by IPV4_MODE=dhcp'
awk '/^render_interfaces "\$v4_if"/ {r=NR} /^    ensure_dhcpcd_noarp \/target$/ {c=NR} /^# 2\. / {n=NR} END {exit !(r && c && n && r < c && c < n)}' "$gen/late.sh" ||
  fail 'late.sh noarp call not between the interfaces file and resolv.conf'
# The whole late.sh, paths moved into $work, once per IPv4 mode.
late_root="$work/late-run"
mkdir -p "$late_root/bin"
printf '#!/bin/sh\nexit 0\n' >"$late_root/bin/chown"
chmod +x "$late_root/bin/chown"
late_run() {
  local mode=$1 r="$late_root/$1"
  rm -rf -- "$r"
  mkdir -p "$r/target/etc" "$r/404" "$r/sys/eth0"
  printf '02:00:00:00:00:01\n' >"$r/sys/eth0/address"
  printf 'hostname\n' >"$r/target/etc/dhcpcd.conf"
  printf '%s\n' "$pub" >"$r/404/authorized_keys"
  printf "IPV4_MODE='%s'\nIPV4_MAC='02:00:00:00:00:01'\nIPV4_ADDR='203.0.113.10'\nIPV4_PREFIX='32'\nIPV4_GW='198.51.100.1'\nIPV6_MODE='none'\n" "$mode" >"$r/404/net.env"
  sed -e "s|/target|$r/target|g" -e "s|/404/|$r/404/|g" -e "s|/sys/class/net|$r/sys|g" "$gen/late.sh" >"$r/late.sh"
  PATH="$late_root/bin:$fake:$PATH" FAKE_SYSLOG="$work/syslog" sh "$r/late.sh" >"$r/out" 2>&1 || { cat -- "$r/out" >&2; fail "late.sh ($mode) failed"; }
}
late_run dhcp
grep -Fxq '404-reinstall: late: dhcpcd noarp added' "$late_root/dhcp/out" || fail 'late.sh dhcp: noarp not added'
[[ "$(cat "$late_root/dhcp/target/etc/dhcpcd.conf")" == "hostname"$'\n'"${noarp_block%$'\n'}" ]] || fail "late.sh dhcp: dhcpcd.conf $(cat "$late_root/dhcp/target/etc/dhcpcd.conf")"
grep -Fq '/target/etc/dhcpcd.conf (noarp lines) ===' "$late_root/dhcp/out" || fail 'late.sh dhcp: noarp dump header'
grep -Fxq '5:noarp' "$late_root/dhcp/out" || fail 'late.sh dhcp: noarp dump line'
grep -Fxq 'iface eth0 inet dhcp' "$late_root/dhcp/target/etc/network/interfaces" || fail 'late.sh dhcp: interfaces'
late_run static
[[ "$(cat "$late_root/static/target/etc/dhcpcd.conf")" == hostname ]] || fail 'late.sh static: dhcpcd.conf changed'
if grep -Fq 'noarp' "$late_root/static/out"; then fail 'late.sh static: noarp handled for a static IPv4'; fi
grep -Fxq 'iface eth0 inet static' "$late_root/static/target/etc/network/interfaces" || fail 'late.sh static: interfaces'
for mode in dhcp static; do grep -Fxq '404-reinstall: late.sh finished successfully.' "$late_root/$mode/out" || fail "late.sh $mode did not finish"; done

# The whole net branch with its paths moved into $work: the NIC (MAC and IPv6 conf) only appears
# during the first one-second wait, so only the second disable call can cover it.
early_root="$work/early-net"
rm -rf -- "$early_root"
mkdir -p "$early_root/bin" "$early_root/sys"
sed -e "s|/404/net.env|$early_root/net.env|" -e "s|/proc/sys/net/ipv6/conf|$early_root/conf|g" -e "s|/sys/class/net|$early_root/sys|g" \
  "$gen/early.sh" >"$early_root/early.sh"
printf "IPV4_MAC='02:00:00:00:00:01'\nIPV4_IFACE_OLD='ens3'\n" >"$early_root/net.env"
cat >"$early_root/bin/sleep" <<EOF
#!/bin/sh
printf '%s\n' "\$*" >>"$early_root/sleep.log"
mkdir -p "$early_root/sys/eth0" "$early_root/conf/eth0"
printf '02:00:00:00:00:01\n' >"$early_root/sys/eth0/address"
[ -e "$early_root/conf/eth0/disable_ipv6" ] || printf '0\n' >"$early_root/conf/eth0/disable_ipv6"
EOF
# FAKE_IP: two (two global addresses), fail (ip exits 1), empty (succeeds, prints nothing), none
# (no ip on PATH). PATH holds only the fakes and the few real tools the net branch needs, so the
# host's own ip can never be found.
mkdir -p "$early_root/tools"
for tool in tr grep mkdir; do
  tool_path=$(command -v "$tool") || fail "$tool is required"
  ln -s "$tool_path" "$early_root/tools/$tool"
done
cat >"$early_root/bin/ip.fake" <<'EOF'
#!/bin/sh
[ "$FAKE_IP" = fail ] && exit 1
[ "$FAKE_IP" = empty ] && exit 0
printf '2: eth0: <BROADCAST,UP>\n    inet6 2001:db8:1::a/64 scope global dynamic\n       valid_lft 86000sec\n    inet6 2001:db8:1::b/64 scope global\n'
EOF
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >>"%s/debconf.log"\n' "$early_root" >"$early_root/bin/debconf-set"
printf '#!/bin/sh\nexit 0\n' >"$early_root/bin/logger"
chmod +x "$early_root/bin/"*
for v6_sh in "${v6_shells[@]}"; do
  for fake_ip in two fail empty none; do
    rm -rf -- "$early_root/conf" "$early_root/sys/eth0" "$early_root/sleep.log" "$early_root/debconf.log" "$early_root/bin/ip"
    if [[ "$fake_ip" != none ]]; then cp -- "$early_root/bin/ip.fake" "$early_root/bin/ip"; fi
    for d in default all lo; do mkdir -p "$early_root/conf/$d"; printf '0\n' >"$early_root/conf/$d/disable_ipv6"; done
    # Absolute shell path: bash looks the command up through the prefix PATH assignment.
    v6_sh_path=$(command -v "$v6_sh")
    if [[ "$fake_ip" == none ]] && PATH="$early_root/bin:$early_root/tools" "$v6_sh_path" -c 'command -v ip' >/dev/null 2>&1; then
      fail "$v6_sh: ip still found on the restricted PATH"
    fi
    out=$(FAKE_IP=$fake_ip PATH="$early_root/bin:$early_root/tools" "$v6_sh_path" "$early_root/early.sh" net 2>&1) ||
      fail "$v6_sh early.sh net ($fake_ip) exited: $out"
    for d in default all lo eth0; do [[ "$(cat "$early_root/conf/$d/disable_ipv6")" == 1 ]] || fail "$v6_sh early.sh net: $d not disabled"; done
    [[ "$(cat "$early_root/sleep.log")" == 1 ]] || fail "$v6_sh early.sh net: MAC loop did not wait once"
    [[ "$(cat "$early_root/debconf.log")" == 'netcfg/choose_interface eth0' ]] || fail "$v6_sh early.sh net: interface choice"
    case "$fake_ip" in
      two) expected=2 ;;
      empty) expected=0 ;;
      *) expected=unknown ;;
    esac
    grep -Fxq "404-reinstall: early net: IPv6 disabled for installer; global IPv6 addresses left: $expected" <<<"$out" ||
      fail "$v6_sh early.sh net ($fake_ip): $out"
    awk '/IPv6 disabled for installer/ {a=NR} /matched IPv4 MAC/ {m=NR} END {exit !(a && m && a < m)}' <<<"$out" || fail "$v6_sh early.sh net: log order"
  done
done

# ---- 12. review follow-ups ----------------------------------------------------

# Space-joined logs even though the script runs with IFS=$'\n\t'.
t_join() { [[ "$(reinstall_join a 'b c' d)" == 'a b c d' ]] || fail "join: $(reinstall_join a 'b c' d)"; }
expect_ok 'reinstall_join uses single spaces' t_join

# gpgv: ERRSIG is tolerated only with rc 9 and a matching NO_PUBKEY.
{
  good_sig AAAA1111BBBB2222CCCC3333DDDD4444EEEE5555
  printf '[GNUPG:] NEWSIG\n[GNUPG:] ERRSIG 0123456789ABCDEF 22 8 01 1793500000 4 -\n[GNUPG:] NO_PUBKEY 0123456789ABCDEF\n'
} >"$work/gpg-errsig-rc4-nopub"
{ good_sig AAAA1111BBBB2222CCCC3333DDDD4444EEEE5555; printf '[GNUPG:] EXPSIG 6ED0E7B82643E131 Debian Archive Signing Key\n'; } >"$work/gpg-expsig"
{ good_sig AAAA1111BBBB2222CCCC3333DDDD4444EEEE5555; printf '[GNUPG:] REVKEYSIG 6ED0E7B82643E131 Debian Archive Signing Key\n'; } >"$work/gpg-revkey"
{
  good_sig AAAA1111BBBB2222CCCC3333DDDD4444EEEE5555
  printf '[GNUPG:] NEWSIG\n[GNUPG:] ERRSIG 78DBA3BC47EF2265 22 8 01 1793500000 9 -\n[GNUPG:] NO_PUBKEY 78DBA3BC47EF2265\n'
  printf '[GNUPG:] NEWSIG\n[GNUPG:] ERRSIG 762F67A0B2C39DE4 22 8 01 1793500000 9 -\n[GNUPG:] NO_PUBKEY 762F67A0B2C39DE4\n'
} >"$work/gpg-two-nopub"
expect_ok 'gpg: ERRSIG rc 4 rejected even with NO_PUBKEY' t_gpg_reject "$work/gpg-errsig-rc4-nopub"
grep -Fq 'ERRSIG 0123456789ABCDEF rc=4' "$work/last.out" || fail 'rc=4 ERRSIG not reported'
expect_ok 'gpg: EXPSIG rejected' t_gpg_reject "$work/gpg-expsig"
expect_ok 'gpg: REVKEYSIG rejected' t_gpg_reject "$work/gpg-revkey"
expect_ok 'gpg: two missing keys tolerated' t_gpg_ok "$work/gpg-two-nopub"
grep -Fq '（78DBA3BC47EF2265 762F67A0B2C39DE4），已忽略；其余 1 个签名有效' "$work/last.out" || fail 'missing-key log is not one line'

# IPv4 gateway and address must be dotted quads.
t_v4_gw_inet6() {
  FAKE_V4_ROUTE='default via inet6 fe80::1 dev eth0 proto static'
  FAKE_ADDR4[eth0]='2: eth0    inet 203.0.113.10/32 scope global eth0'
  reinstall_check_ipv4
}
expect_die 'IPv4 default route via inet6 nexthop' '无法重装：IPv4 默认路由的网关不是 IPv4 地址，暂不支持' t_v4_gw_inet6
t_v4_gw_range() {
  FAKE_V4_ROUTE='default via 198.51.100.256 dev eth0 onlink'
  FAKE_ADDR4[eth0]='2: eth0    inet 203.0.113.10/32 scope global eth0'
  reinstall_check_ipv4
}
expect_die 'IPv4 gateway octet above 255' '无法重装：IPv4 默认路由的网关不是 IPv4 地址，暂不支持' t_v4_gw_range
t_v4_addr_range() {
  FAKE_V4_ROUTE='default via 198.51.100.1 dev eth0 onlink'
  FAKE_ADDR4[eth0]='2: eth0    inet 203.0.113.300/32 scope global eth0'
  reinstall_check_ipv4
}
expect_die 'IPv4 address octet above 255' '无法重装：IPv4 地址不是合法的 IPv4 地址（203.0.113.300/32）' t_v4_addr_range
t_v4_ok_edges() {
  if ! reinstall_is_ipv4 0.0.0.0 || ! reinstall_is_ipv4 255.255.255.255; then fail 'valid edge addresses rejected'; fi
  if reinstall_is_ipv4 1.2.3 || reinstall_is_ipv4 1.2.3.4.5 || reinstall_is_ipv4 fe80::1 || reinstall_is_ipv4 1.2.3.1000; then fail 'invalid address accepted'; fi
}
expect_ok 'IPv4 address validator edges' t_v4_ok_edges

# Leftovers: custom.cfg.404tmp.* is the sixth signal; the backup is tested with -f everywhere.
t_leftover_tmp_and_bak() {
  use_paths "$work/leftover6"
  printf 'saved_entry=0\n' >"$FAKE_GRUBENV"
  printf 'partial\n' >"$REINSTALL_CUSTOM_CFG.404tmp.AbC123"
  reinstall_detect_leftover || fail 'custom.cfg.404tmp.* not detected'
  [[ "$(reinstall_join "${REINSTALL_LEFTOVERS[@]}")" == "$REINSTALL_CUSTOM_CFG.404tmp.AbC123" ]] || fail "tmp signal text: ${REINSTALL_LEFTOVERS[*]}"
  reinstall_cleanup
  [[ ! -e "$REINSTALL_CUSTOM_CFG.404tmp.AbC123" ]] || fail 'cleanup kept the custom.cfg temp file'
  if reinstall_detect_leftover; then fail 'leftover after removing temp file'; fi
  # A non-regular .404bak is neither detected nor touched (same -f test in both places).
  mkdir -p "$REINSTALL_CUSTOM_BAK"
  if reinstall_detect_leftover; then fail "directory .404bak counted as leftover: ${REINSTALL_LEFTOVERS[*]}"; fi
  reinstall_cleanup
  [[ -d "$REINSTALL_CUSTOM_BAK" && ! -e "$REINSTALL_CUSTOM_CFG" ]] || fail 'cleanup acted on a directory .404bak'
}
expect_ok 'leftover: custom.cfg temp files and consistent backup test' t_leftover_tmp_and_bak

# kexec: unquoted, double-quoted and single-quoted true are all rejected.
t_kexec() {
  REINSTALL_KEXEC_DEFAULT=$1
  reinstall_check_kexec
}
for variant in 'LOAD_KEXEC=true' 'LOAD_KEXEC="true"' "LOAD_KEXEC='true'" '  LOAD_KEXEC = true'; do
  printf '# Defaults for kexec\n%s\n' "$variant" >"$work/kexec-on"
  expect_die "kexec enabled: $variant" '启用了 LOAD_KEXEC=true，重启会绕过 GRUB' t_kexec "$work/kexec-on"
done
for variant in 'LOAD_KEXEC=false' '# LOAD_KEXEC=true' "LOAD_KEXEC='false'"; do
  printf '%s\n' "$variant" >"$work/kexec-off"
  expect_ok "kexec disabled: $variant" t_kexec "$work/kexec-off"
done
expect_ok 'kexec config missing' t_kexec "$work/no-such-kexec"

# authorized_keys: options kept verbatim. Without a usable key the check only records why, so the
# key can be pasted after all read-only checks.
t_keys() {
  REINSTALL_AUTHORIZED_KEYS=$1
  reinstall_check_keys
  printf 'keys=%s opts=%s\n' "${#REINSTALL_KEYS[@]}" "$(reinstall_join "${REINSTALL_KEY_HAS_OPTS[@]}")"
  printf 'line=%s\n' "${REINSTALL_KEYS[@]}"
  printf 'paste=%s reason=%s\n' "$REINSTALL_KEYS_NEED_PASTE" "$REINSTALL_KEYS_PASTE_REASON"
}
unusable_reason='已有公钥都不能用于新系统登录（带 command=/restrict 限制，或是 Debian 13 不再支持的 ssh-dss）'
# OpenSSH 10 (Debian 13) can neither generate nor read DSA keys, so ssh-dss lines get a stand-in
# fingerprint; every other key still goes to the real ssh-keygen.
dss_line='ssh-dss AAAAB3NzaC1kc3M= old-dsa'
dss_fakes() {
  ssh-keygen() {
    local input
    input=$(cat)
    if [[ "$input" == *'ssh-dss '* ]]; then printf '1024 SHA256:dssFixture old-dsa (DSA)\n'; return 0; fi
    printf '%s\n' "$input" | command ssh-keygen "$@"
  }
}
printf 'from="198.51.100.0/24,restrict.example",no-agent-forwarding %s\r\n' "$pub" >"$work/ak-from"
expect_ok 'key with from= is usable' t_keys "$work/ak-from"
grep -Fxq "line=from=\"198.51.100.0/24,restrict.example\",no-agent-forwarding $pub" "$work/last.out" || fail 'options line not kept verbatim (or CR kept)'
grep -Fq 'keys=1 opts=true' "$work/last.out" || fail 'from= key bookkeeping'
grep -Fxq 'paste=false reason=' "$work/last.out" || fail 'usable key still asks for a paste'
printf 'no-port-forwarding,command="echo '\''Please login as the user \\"debian\\"'\'';sleep 10;exit 142" %s\n' "$pub" >"$work/ak-command"
expect_ok 'only command= keys: paste needed, lines kept' t_keys "$work/ak-command"
grep -Fxq "paste=true reason=$unusable_reason" "$work/last.out" || fail 'command= reason'
grep -Fq 'keys=1 opts=true' "$work/last.out" || fail 'command= line dropped'
printf 'RESTRICT,pty %s\n' "$pub" >"$work/ak-restrict"
expect_ok 'only restrict keys: paste needed' t_keys "$work/ak-restrict"
grep -Fxq "paste=true reason=$unusable_reason" "$work/last.out" || fail 'restrict reason'
printf '# only a comment\n\nnot-a-key\n' >"$work/ak-none"
expect_ok 'no valid key: paste needed' t_keys "$work/ak-none"
grep -Fxq "paste=true reason=$work/ak-none 中没有有效的 SSH 公钥" "$work/last.out" || fail 'no valid key reason'
expect_ok 'missing authorized_keys: paste needed' t_keys "$work/no-such-ak"
grep -Fxq "paste=true reason=不存在可读的 $work/no-such-ak" "$work/last.out" || fail 'missing file reason'
# A directory is no key file (it would make read fail); a readable non-directory such as /dev/null is read.
mkdir -p "$work/ak-dir"
expect_ok 'authorized_keys path is a directory: paste needed' t_keys "$work/ak-dir"
grep -Fxq "paste=true reason=不存在可读的 $work/ak-dir" "$work/last.out" || fail 'directory reason'
expect_ok 'authorized_keys is /dev/null: read as empty' t_keys /dev/null
grep -Fxq 'paste=true reason=/dev/null 中没有有效的 SSH 公钥' "$work/last.out" || fail '/dev/null reason'
{
  printf 'command="/bin/false" %s\n' "$pub"
  printf '# comment\r\n\r\nnot-a-key\r\n%s\r\n' "$pub"
} >"$work/ak-mixed"
expect_ok 'command= key plus a plain CRLF key' t_keys "$work/ak-mixed"
grep -Fq 'keys=2 opts=false true' "$work/last.out" || fail 'mixed key bookkeeping (loginable line first)'
grep -Fq '丢弃空行/注释/无效行 3 行' "$work/last.out" || fail 'discarded line count'
grep -Fxq "line=$pub" "$work/last.out" || fail 'CRLF plain key not stripped of CR'
grep -Fxq 'paste=false reason=' "$work/last.out" || fail 'mixed file with a usable key asks for a paste'
# Loginable lines first, the rest after, each group in file order; the written file follows that.
[[ "$(grep '^line=' "$work/last.out" | head -n 1)" == "line=$pub" ]] || fail 'clean line not moved before the command= line'
t_keys_written() {
  REINSTALL_AUTHORIZED_KEYS=$1
  reinstall_check_keys
  reinstall_write_authorized_keys "$2"
}
expect_ok 'written authorized_keys: loginable line first' t_keys_written "$work/ak-mixed" "$work/ak-mixed.written"
[[ "$(cat "$work/ak-mixed.written")" == "$pub"$'\n'"command=\"/bin/false\" $pub" ]] || fail "written order: $(cat "$work/ak-mixed.written")"
{
  printf 'restrict %s\n' "$second_pub"
  printf '%s\n' "$dss_line"
  printf 'from="198.51.100.0/24" %s\n' "$pub"
  printf 'command="/bin/true" %s\n' "$pub"
  printf '%s\n' "$second_pub"
} >"$work/ak-order"
t_keys_order() { dss_fakes; t_keys "$work/ak-order"; }
expect_ok 'stable order: loginable lines, then the rest' t_keys_order
[[ "$(grep '^line=' "$work/last.out")" == "line=from=\"198.51.100.0/24\" $pub"$'\n'"line=$second_pub"$'\n'"line=restrict $second_pub"$'\n'"line=$dss_line"$'\n'"line=command=\"/bin/true\" $pub" ]] ||
  fail "stable order: $(grep '^line=' "$work/last.out")"
grep -Fxq 'keys=5 opts=true false true false true' "$work/last.out" || fail 'option flags not moved with their lines'
grep -Fq '可交互登录 2 把' "$work/last.out" || fail 'usable count'
# Only ssh-dss: kept, but not loginable on Debian 13, so a paste is needed.
printf '%s\n' "$dss_line" >"$work/ak-dss"
t_keys_dss() { dss_fakes; t_keys "$work/ak-dss"; }
expect_ok 'only ssh-dss: paste needed' t_keys_dss
grep -Fxq "paste=true reason=$unusable_reason" "$work/last.out" || fail 'ssh-dss reason'
grep -Fxq "line=$dss_line" "$work/last.out" || fail 'ssh-dss line not kept'
t_keys_dss_summary() { dss_fakes; use_host; UI_WIDTH=200; REINSTALL_AUTHORIZED_KEYS="$work/ak-order"; reinstall_check_keys; reinstall_print_summary; }
expect_ok 'summary marks ssh-dss' t_keys_dss_summary
grep -Fq '1024 SHA256:dssFixture old-dsa (DSA)（ssh-dss，新系统不支持）' "$work/last.out" || fail 'ssh-dss summary marker'
[[ "$(grep -c '（ssh-dss，新系统不支持）' "$work/last.out")" == 1 ]] || fail 'ssh-dss marker on other keys'
t_keys_summary() {
  use_host
  REINSTALL_AUTHORIZED_KEYS=$1
  reinstall_check_keys
  reinstall_print_summary
}
expect_ok 'summary marks keys with options' t_keys_summary "$work/ak-mixed"
[[ "$(grep -c '（带限制选项）' "$work/last.out")" == 1 ]] || fail 'option marker count in summary'
if grep -Fq '（当场粘贴）' "$work/last.out"; then fail 'file keys marked as pasted'; fi
grep -Fq '重装后 SSH 只允许公钥登录（密码登录已关闭）' "$work/last.out" || fail 'summary lacks the key-only line'
grep -Fq 'SSH 端口 22；公钥 2 把（丢弃 3 行）' "$work/last.out" || fail 'summary lacks the port/key count line'
if grep -Fq '重装后 SSH：端口 22' "$work/last.out"; then fail 'old summary SSH line still shown'; fi
awk '/只允许公钥登录/ {a=NR} /SSH 端口 22；/ {b=NR} /SHA256:/ && !c {c=NR} END {exit !(a && b && c && a < b && b < c)}' "$work/last.out" ||
  fail 'summary SSH lines out of order'

# The paste runs after every read-only check and only when needed.
(source "$work/installer"; trap - EXIT ERR HUP INT TERM; declare -f reinstall_preflight) | awk '/reinstall_check_identity/ {i=NR} /reinstall_collect_pasted_key/ {p=NR} /重装环境检查全部通过/ {d=NR} END {exit !(i && p && d && i < p && p < d)}' ||
  fail 'paste is not between the identity check and the final preflight log'

# ---- paste flow -----------------------------------------------------------------
# (paste_fakes, the scripted terminal, is defined with the other helpers at the top.)
t_paste() {
  use_host
  UI_WIDTH=200 # Keep each summary line whole for grep.
  REINSTALL_AUTHORIZED_KEYS=$1
  shift
  REPLIES=("$@")
  paste_fakes
  reinstall_check_keys
  [[ "$REINSTALL_KEYS_NEED_PASTE" == true ]] || fail 'fixture does not need a paste'
  reinstall_collect_pasted_key
  (( REPLY_I == ${#REPLIES[@]} )) || fail "only $REPLY_I of ${#REPLIES[@]} replies used"
  printf 'keys=%s pasted=%s opts=%s\n' "${#REINSTALL_KEYS[@]}" "$REINSTALL_KEY_PASTED_INDEX" "$(reinstall_join "${REINSTALL_KEY_HAS_OPTS[@]}")"
  printf 'line=%s\n' "${REINSTALL_KEYS[@]}"
  printf 'fp=%s\n' "${REINSTALL_KEY_FPS[@]}"
  reinstall_print_summary
  reinstall_write_authorized_keys "$work/paste.written"
}
# The real drain on a plain file standing in for the terminal (the real-terminal cases are in the
# PTY section): text is reported, blank lines only are not.
t_drain() {
  printf 'line 2\nline 3\n' >"$work/tty"
  reinstall_drain_tty || fail 'buffered lines not reported'
  printf 'partial' >"$work/tty"
  reinstall_drain_tty || fail 'buffered partial line not reported'
  printf '\n\r\n \t\n' >"$work/tty"
  if reinstall_drain_tty; then fail 'blank lines reported as more pasted lines'; fi
  : >"$work/tty"
  if reinstall_drain_tty; then fail 'nothing buffered but reported'; fi
  printf '%262144s' '' >"$work/tty"
  reinstall_drain_tty || fail 'exactly 256 KiB did not hit the paste limit'
}
expect_ok 'drain buffered terminal input' t_drain
: >"$work/tty"

paste_prompt='粘贴 SSH 公钥（直接回车放弃）: '
use_prompt='是否使用这把公钥？ [y/n] '
prompt_count() { grep -Fxc -- "$1" "$work/paste.prompts" || true; }
# The whole preflight with every other check replaced: a usable key never shows the paste flow;
# without one the paste comes after the identity check. The root check is the only reinstall_fail
# waived, since the offline tests do not run as root.
t_preflight() {
  local check
  unset VPS_INIT_REINSTALL_TEST VPS_INIT_REINSTALL_KEYS_FILE
  REINSTALL_AUTHORIZED_KEYS=$1
  shift
  for check in leftover system virt firmware memory disk grub kexec tools boot_space ipv4 ipv6 installer_mirror identity; do
    eval "reinstall_check_$check() { log 'check $check'; }"
  done
  reinstall_fail() { [[ "$*" == '必须以 root 身份运行' ]] || die "无法重装：$*"; }
  REPLIES=("$@")
  paste_fakes
  reinstall_preflight
  (( REPLY_I == ${#REPLIES[@]} )) || fail "only $REPLY_I of ${#REPLIES[@]} replies used"
}
expect_ok 'preflight with a usable key: no paste' t_preflight "$work/ak-mixed"
grep -Fq '重装环境检查全部通过。' "$work/last.out" || fail 'preflight did not finish'
grep -Fq 'check identity' "$work/last.out" || fail 'preflight checks not run'
if grep -Fq '粘贴' "$work/last.out" || [[ -s "$work/paste.prompts" ]]; then fail 'paste flow shown although a usable key exists'; fi
expect_ok 'preflight without a usable key: paste after the checks' t_preflight "$work/ak-command" "$paste_pub" y
awk '/check identity/ {i=NR} /本机 root 没有可用的 SSH 公钥/ {p=NR} /重装环境检查全部通过/ {d=NR} END {exit !(i && p && d && i < p && p < d)}' "$work/last.out" ||
  fail 'paste not between the identity check and the end of the preflight'

# uefi_preflight <firmware>: every check is a stub; firmware sets REINSTALL_FIRMWARE.
uefi_preflight() {
  local check
  unset VPS_INIT_REINSTALL_TEST VPS_INIT_REINSTALL_KEYS_FILE
  REINSTALL_AUTHORIZED_KEYS="$work/ak-mixed"
  for check in leftover system virt memory disk grub esp kexec tools boot_space ipv4 ipv6 installer_mirror identity; do
    eval "reinstall_check_$check() { log 'check $check'; }"
  done
  eval "reinstall_check_firmware() { REINSTALL_FIRMWARE=$1; log 'check firmware'; }"
  reinstall_fail() { [[ "$*" == '必须以 root 身份运行' ]] || die "无法重装：$*"; }
  REPLIES=()
  paste_fakes
  reinstall_preflight
}
expect_ok 'preflight on BIOS skips the ESP check' uefi_preflight bios
grep -Fq 'check kexec' "$work/last.out" || fail 'BIOS preflight did not run'
if grep -Fq 'check esp' "$work/last.out"; then fail 'BIOS preflight ran the ESP check'; fi
expect_ok 'preflight on UEFI runs the ESP check after GRUB' uefi_preflight uefi
awk '/check grub/ {g=NR} /check esp/ {e=NR} /check kexec/ {k=NR} END {exit !(g && e && k && g < e && e < k)}' "$work/last.out" ||
  fail 'UEFI preflight: ESP check not between the GRUB and kexec checks'

# ---- installer mirror over IPv4 (read-only preflight check) ----------------------
# MIRROR_REPLIES holds one "rc|stderr|-w line" per curl call, in order. curl runs inside a command
# substitution, so the call count lives in the log file rather than in a variable.
mirror_fakes() {
  : >"$work/mirror-curl.log"
  : >"$work/mirror-sleep.log"
  : >"$work/mirror-direct.log"
  curl() {
    local n rc err wline
    printf '[%s]' "$@" >>"$work/mirror-curl.log"
    printf '\n' >>"$work/mirror-curl.log"
    n=$(grep -c '' "$work/mirror-curl.log")
    (( n <= ${#MIRROR_REPLIES[@]} )) || fail "unexpected curl call $n"
    IFS='|' read -r rc err wline <<<"${MIRROR_REPLIES[n - 1]}"
    if [[ -n "$err" ]]; then printf '%s\n' "$err" >&2; fi
    printf '%s' "$wline"
    return "$rc"
  }
  sleep() { printf '%s\n' "$*" >>"$work/mirror-sleep.log"; }
  ipv4_direct_reachable() {
    echo direct >>"$work/mirror-direct.log"
    [[ "${MIRROR_DIRECT:-ok}" == ok ]]
  }
}
t_mirror() {
  MIRROR_REPLIES=("$@")
  REINSTALL_TEST_MODE=${MIRROR_TEST_MODE:-}
  mirror_fakes
  reinstall_check_installer_mirror
}
mirror_calls() { grep -c '' "$work/mirror-curl.log" || true; }
mirror_sleeps() { grep -c '' "$work/mirror-sleep.log" || true; }
mirror_url=$(source "$work/installer"; trap - EXIT ERR HUP INT TERM; printf 'http://deb.debian.org/debian/dists/%s/Release' "$REINSTALL_SUITE")
[[ "$mirror_url" == http://deb.debian.org/debian/dists/trixie/Release ]] || fail "mirror URL fixture: $mirror_url"
mirror_fail_prefix='无法重装：安装器只能用 IPv4 从 http://deb.debian.org 下载，当前用 IPv4 访问失败（'
mirror_fail_suffix='）。为避免安装中途卡住，已中止，磁盘未改动'

expect_ok 'installer mirror: first try passes' t_mirror '0||200 1234 0.052'
[[ $(<"$work/last.out") == '[INFO] 安装器下载源连通正常（IPv4，http://deb.debian.org，用时 0.1 秒）' ]] || fail 'mirror pass log'
[[ ! -s "$work/mirror-direct.log" ]] || fail 'mirror success ran the direct probe'
[[ "$(mirror_calls)" == 1 && "$(mirror_sleeps)" == 0 ]] || fail 'mirror pass: retried or slept'
[[ "$(cat "$work/mirror-curl.log")" == "[--disable][-4][--noproxy][*][--proto][=http][-sS][-o][/dev/null][--connect-timeout][10][--max-time][30][-w][%{http_code} %{size_download} %{time_total}][$mirror_url]" ]] ||
  fail "mirror curl arguments: $(cat "$work/mirror-curl.log")"
if grep -Eq '\[(-L|--location)\]' "$work/mirror-curl.log"; then fail 'mirror probe follows redirects'; fi

expect_ok 'installer mirror: second try passes' t_mirror '7|curl: (7) Failed to connect to deb.debian.org port 80 after 3 ms: Could not connect to server|000 0 0.003' '0||200 5678 0.4'
[[ "$(mirror_calls)" == 2 && "$(cat "$work/mirror-sleep.log")" == 3 ]] || fail 'mirror retry: not exactly one sleep 3 between two calls'
grep -Fq '安装器下载源连通正常（IPv4，http://deb.debian.org，用时 0.4 秒）' "$work/last.out" || fail 'mirror retry pass log'
if grep -Fq 'Failed to connect' "$work/last.out"; then fail 'mirror retry printed the first error'; fi
[[ "$(sort -u "$work/mirror-curl.log" | grep -c '')" == 1 ]] || fail 'mirror retry used different arguments'

expect_die 'installer mirror: last attempt fails to resolve, direct IPv4 works' \
  '无法重装：本机 DNS 无法解析 deb.debian.org（curl: (6) Could not resolve host: deb.debian.org），IPv4 直连正常。安装器自己使用 1.1.1.1 / 8.8.8.8，但本机无法验证下载源，已中止，磁盘未改动' \
  t_mirror '28|curl: (28) Connection timed out after 10001 milliseconds|000 0 10.0' '6|curl: (6) Could not resolve host: deb.debian.org|000 0 0.01'
[[ "$(mirror_calls)" == 2 && "$(mirror_sleeps)" == 1 ]] || fail 'mirror failure: call or sleep count'
[[ $(<"$work/mirror-direct.log") == direct ]] || fail 'DNS failure did not run exactly one direct probe'
if grep -Fq 'Connection timed out' "$work/last.out"; then fail 'mirror failure shows the first error instead of the last'; fi
mapfile -t mirror_output <"$work/last.out"
[[ "${mirror_output[0]}" == '[WARN] 可先执行下面这一行临时改用 1.1.1.1，再重新运行（重装会覆盖整个系统，改这个文件不影响结果）：' &&
   "${mirror_output[1]}" == "echo 'nameserver 1.1.1.1' > /etc/resolv.conf" && "${mirror_output[2]}" == '[ERROR] '* ]] ||
  fail 'DNS failure must show the warning, standalone command and error in order'

MIRROR_DIRECT=fail MIRROR_TEST_MODE=dry-run expect_die 'installer mirror: resolver times out and direct IPv4 fails in dry run' \
  '无法重装：本机 IPv4 网络不可用：访问 http://deb.debian.org 失败（curl: (28) Resolving timed out after 10001 milliseconds），不经过 DNS 直连 1.1.1.1 / 8.8.8.8 的 443 端口也不通。已中止，磁盘未改动' \
  t_mirror '6|curl: (6) Could not resolve host: deb.debian.org|000 0 0.01' '28|curl: (28) Resolving timed out after 10001 milliseconds|000 0 10.0'
[[ $(<"$work/mirror-direct.log") == direct ]] || fail 'resolver timeout did not run exactly one direct probe'
if grep -Fq 'nameserver' "$work/last.out"; then fail 'IPv4 failure suggested a DNS change'; fi

expect_die 'installer mirror: last attempt fails to connect' "${mirror_fail_prefix}curl: (7) refused${mirror_fail_suffix}" \
  t_mirror '6|curl: (6) Could not resolve host: deb.debian.org|000 0 0.01' '7|curl: (7) refused|000 0 0.0'
[[ $(<"$work/last.out") == '[ERROR] 步骤“启动”：'"${mirror_fail_prefix}curl: (7) refused${mirror_fail_suffix}" ]] || fail 'connection failure text changed'
[[ ! -s "$work/mirror-direct.log" ]] || fail 'connection failure ran the direct probe'
expect_die 'installer mirror: connection timeout is not a resolver timeout' "${mirror_fail_prefix}curl: (28) Connection timed out${mirror_fail_suffix}" \
  t_mirror '28|curl: (28) Connection timed out|000 0 10.0' '28|curl: (28) Connection timed out|000 0 10.0'
[[ ! -s "$work/mirror-direct.log" ]] || fail 'connection timeout ran the direct probe'
expect_die 'installer mirror: curl error without a message' "${mirror_fail_prefix}curl 退出码 7${mirror_fail_suffix}" t_mirror '7||000 0 0.0' '7||000 0 0.0'
expect_die 'installer mirror: HTTP 301 is a failure' "${mirror_fail_prefix}HTTP 301，大小 162 字节${mirror_fail_suffix}" t_mirror '0||301 162 0.02' '0||301 162 0.02'
expect_die 'installer mirror: HTTP 404 is a failure' "${mirror_fail_prefix}HTTP 404，大小 300 字节${mirror_fail_suffix}" t_mirror '0||404 300 0.02' '0||404 300 0.02'
expect_die 'installer mirror: HTTP 200 with an empty body is a failure' "${mirror_fail_prefix}HTTP 200，大小 0 字节${mirror_fail_suffix}" t_mirror '0||200 0 0.02' '0||200 0 0.02'
expect_die 'installer mirror: rc 0 with an empty -w line is a failure' "${mirror_fail_prefix}HTTP 无，大小 0 字节${mirror_fail_suffix}" t_mirror '0||' '0||'
expect_die 'installer mirror: a non-numeric size is a failure' "${mirror_fail_prefix}HTTP 200，大小 abc 字节${mirror_fail_suffix}" t_mirror '0||200 abc 0.02' '0||200 abc 0.02'
# The duration is shown with one decimal place, or as 未知 when curl gives none.
expect_ok 'installer mirror: missing time_total still passes' t_mirror '0||200 1234'
grep -Fq '安装器下载源连通正常（IPv4，http://deb.debian.org，用时 未知 秒）' "$work/last.out" || fail 'mirror pass log without time_total'
expect_ok 'installer mirror: time_total rounded to one decimal' t_mirror '0||200 1234 3.104932'
grep -Fq '安装器下载源连通正常（IPv4，http://deb.debian.org，用时 3.1 秒）' "$work/last.out" || fail 'mirror pass log rounding'
expect_ok 'installer mirror: integer time_total' t_mirror '0||200 1234 3'
grep -Fq '用时 3.0 秒）' "$work/last.out" || fail 'mirror pass log with an integer time_total'
expect_die 'installer mirror: a 404 after a curl error reports the 404' "${mirror_fail_prefix}HTTP 404，大小 300 字节${mirror_fail_suffix}" t_mirror '7|curl: (7) refused|000 0 0.0' '0||404 300 0.02'

# The probe runs between the IPv6 and identity checks, and a failure stops the whole run before
# any later check, download or file under /boot.
(source "$work/installer"; trap - EXIT ERR HUP INT TERM; declare -f reinstall_preflight) | awk '/reinstall_check_ipv6/ {v=NR} /reinstall_check_installer_mirror/ {m=NR} /reinstall_check_identity/ {i=NR} END {exit !(v && m && i && v < m && m < i)}' ||
  fail 'mirror check is not between the IPv6 and identity checks'
t_mirror_flow() {
  local check
  unset VPS_INIT_REINSTALL_TEST VPS_INIT_REINSTALL_KEYS_FILE
  use_paths "$work/mirror-flow"
  REINSTALL_AUTHORIZED_KEYS="$work/ak-mixed"
  for check in leftover system virt firmware memory disk grub kexec tools boot_space ipv4 ipv6 identity; do
    eval "reinstall_check_$check() { log 'check $check'; }"
  done
  reinstall_fail() { [[ "$*" == '必须以 root 身份运行' ]] || die "无法重装：$*"; }
  reinstall_confirm() { :; }
  MIRROR_REPLIES=('0||404 300 0.02' '0||404 300 0.02')
  mirror_fakes
  reinstall_preflight
  run_reinstall
}
expect_die 'installer mirror failure stops the run' "${mirror_fail_prefix}HTTP 404，大小 300 字节${mirror_fail_suffix}" t_mirror_flow
[[ "$(mirror_calls)" == 2 ]] || fail 'downloads ran after the mirror check failed'
grep -Fq 'check ipv6' "$work/last.out" || fail 'mirror flow: earlier checks not run'
if grep -Fq 'check identity' "$work/last.out" || grep -Fq '重装环境检查全部通过' "$work/last.out"; then fail 'checks continued after the mirror failure'; fi
[[ "$(cd "$work/mirror-flow" && find . -mindepth 1 | sort | tr '\n' ' ')" == './boot ./boot/grub ./sys ' ]] || fail 'mirror failure wrote files'

expect_ok 'paste: missing file, valid key, y' t_paste "$work/no-such-ak" "$paste_pub" y
grep -Fq "本机 root 没有可用的 SSH 公钥（不存在可读的 $work/no-such-ak）。" "$work/last.out" || fail 'paste intro reason'
grep -Fq '重装后新系统只允许公钥登录，请粘贴一把公钥（一整行，例如 ssh-ed25519 AAAA... 备注）。' "$work/last.out" || fail 'paste intro line 2'
grep -Fq '直接回车放弃，不会做任何改动。' "$work/last.out" || fail 'paste intro line 3'
grep -Fxq "$paste_fp" "$work/last.out" || fail 'ssh-keygen -l output of the pasted key not shown'
grep -Fq '请在你的电脑上运行 ssh-keygen -lf ~/.ssh/id_ed25519.pub（换成你的公钥文件），确认指纹一致' "$work/last.out" || fail 'fingerprint hint'
grep -Fxq 'keys=1 pasted=0 opts=false' "$work/last.out" || fail 'pasted key bookkeeping'
grep -Fxq "line=$paste_pub" "$work/last.out" || fail 'pasted key line'
grep -Fxq "fp=$paste_fp" "$work/last.out" || fail 'pasted key fingerprint entry differs from the file format'
grep -Fq "${paste_fp}（当场粘贴）" "$work/last.out" || fail 'summary lacks the pasted marker'
[[ "$(prompt_count "$paste_prompt")" == 1 && "$(prompt_count "$use_prompt")" == 1 ]] || fail 'paste prompts'

expect_ok 'paste: no valid key, invalid then valid (blanks, CRLF)' t_paste "$work/ak-none" 'ssh-ed25519 not-base64!' 'hello world' "  $paste_pub  "$'\r' y
[[ "$(grep -Fc '公钥无效，请重新粘贴（直接回车放弃）' "$work/last.out")" == 2 ]] || fail 'invalid key warnings'
grep -Fxq "line=$paste_pub" "$work/last.out" || fail 'blanks or CR kept on the pasted key'
[[ "$(prompt_count "$paste_prompt")" == 3 ]] || fail 'invalid key not re-asked'

# The usual cloud image: the user's own key, locked by command=/restrict. Pasting the same key
# puts the clean copy first, so sshd (first matching line wins) lets the user in.
expect_ok 'paste: same key as a command= file line goes first' t_paste "$work/ak-command" "$pub" y
grep -Fxq 'keys=2 pasted=0 opts=false true' "$work/last.out" || fail 'pasted key not inserted at index 0'
[[ "$(head -n 1 "$work/paste.written")" == "$pub" ]] || fail "written authorized_keys does not start with the pasted key: $(head -n 1 "$work/paste.written")"
[[ "$(sed -n 2p "$work/paste.written")" == no-port-forwarding,command=* ]] || fail 'restricted file line not kept after the pasted key'
grep -Fq "${pub_fp}（当场粘贴）" "$work/last.out" || fail 'pasted marker'
awk -v fp="$pub_fp（当场粘贴）" -v r="$pub_fp（带限制选项）" 'index($0, fp) {p=NR} index($0, r) {q=NR} END {exit !(p && q && p < q)}' "$work/last.out" ||
  fail 'summary does not list the pasted key first'
expect_ok 'paste: same key as a restrict file line goes first' t_paste "$work/ak-restrict" "$pub" y
[[ "$(cat "$work/paste.written")" == "$pub"$'\n'"RESTRICT,pty $pub" ]] || fail "restrict + paste written order: $(cat "$work/paste.written")"

# Only a bare public key line: options, ssh-dss and anything else are refused.
expect_ok 'paste: options and ssh-dss refused' t_paste "$work/ak-command" "restrict $paste_pub" "command=\"/bin/true\" $paste_pub" "from=\"198.51.100.0/24\" $paste_pub" "cert-authority $paste_pub" "$dss_line" "$paste_pub" y
[[ "$(grep -Fc '请只粘贴 .pub 文件里的公钥，不要带 from=、command= 等选项' "$work/last.out")" == 4 ]] || fail 'option lines not refused'
[[ "$(grep -Fc 'ssh-dss（DSA）公钥在 Debian 13 上已不能使用，请换一把 ed25519 或 RSA 公钥' "$work/last.out")" == 1 ]] || fail 'ssh-dss paste not refused'
if grep -Fq '公钥无效' "$work/last.out"; then fail 'option or ssh-dss line reported as invalid'; fi
grep -Fxq 'keys=2 pasted=0 opts=false true' "$work/last.out" || fail 'bare key bookkeeping'
[[ "$(grep '^line=' "$work/last.out" | head -n 1)" == "line=$paste_pub" ]] || fail 'bare pasted key not first'
[[ "$(grep -c '（当场粘贴）' "$work/last.out")" == 1 ]] || fail 'pasted marker count'
[[ "$(prompt_count "$use_prompt")" == 1 ]] || fail 'refused lines reached the confirmation'

expect_ok 'paste: private key refused' t_paste "$work/ak-restrict" '-----BEGIN OPENSSH PRIVATE KEY-----' "$paste_pub" y
grep -Fq '这是私钥，不是公钥！请粘贴 .pub 文件的内容；这把私钥已经显示在屏幕上，建议更换' "$work/last.out" || fail 'private key warning'

PASTE_MULTI=1 expect_ok 'paste: multi-line private key refused' t_paste "$work/ak-none" '-----BEGIN OPENSSH PRIVATE KEY-----' "$paste_pub" y
grep -Fq '这是私钥，不是公钥！' "$work/last.out" || fail 'multi-line private key warning'
grep -Fq '检测到多行内容，请只粘贴一行公钥' "$work/last.out" || fail 'multi-line warning for a private key'

PASTE_MULTI=1 expect_ok 'paste: a valid key followed by more lines is refused' t_paste "$work/ak-none" "$second_pub" "$paste_pub" y
grep -Fq '检测到多行内容，请只粘贴一行公钥' "$work/last.out" || fail 'multi-line warning'
grep -Fxq "line=$paste_pub" "$work/last.out" || fail 'key after a multi-line paste'
if grep -Fq "line=$second_pub" "$work/last.out"; then fail 'multi-line paste accepted'; fi
[[ "$(prompt_count "$use_prompt")" == 1 ]] || fail 'multi-line paste reached the confirmation'

expect_ok 'paste: answer n, paste again' t_paste "$work/ak-none" "$second_pub" '' n "$paste_pub" y
grep -Fxq "line=$paste_pub" "$work/last.out" || fail 'second paste after n'
if grep -Fq "line=$second_pub" "$work/last.out"; then fail 'key kept after n'; fi
# Confirmations: Enter (asked again), n, then y for the second paste.
[[ "$(prompt_count "$paste_prompt")" == 2 && "$(prompt_count "$use_prompt")" == 3 ]] || fail 'n did not return to the paste prompt'

# An empty paste exits 0 without writing anything; the current authorized_keys is untouched.
t_paste_empty() {
  use_paths "$work/paste-empty"
  t_paste "$work/ak-command" '   '
  fail 'run continued after an empty paste'
}
expect_ok 'paste: empty answer exits 0' t_paste_empty
grep -Fq '已放弃，未做任何修改' "$work/last.out" || fail 'empty paste message'
[[ "$(cd "$work/paste-empty" && find . -mindepth 1 | sort | tr '\n' ' ')" == './boot ./boot/grub ./sys ' ]] || fail 'empty paste wrote files'
[[ "$(cat "$work/ak-command")" == "no-port-forwarding,command=\"echo 'Please login as the user \\\"debian\\\"';sleep 10;exit 142\" $pub" ]] || fail 'authorized_keys changed'

t_paste_no_tty() {
  REPLIES=()
  paste_fakes
  rm -f -- "$work/tty"
  REINSTALL_AUTHORIZED_KEYS="$work/no-such-ak"
  reinstall_check_keys
  reinstall_collect_pasted_key
}
expect_die 'paste: no terminal' "无法重装：不存在可读的 $work/no-such-ak，且没有交互终端可粘贴公钥" t_paste_no_tty
: >"$work/tty"

# ---- real terminal: what the drain leaves for the next question ------------------
# Input is written into a real PTY (script). Pieces arriving together are buffered like a paste;
# "@N" sleeps N seconds, so whatever follows a long sleep is typed after the drain is over.
command -v script >/dev/null 2>&1 || fail 'script (util-linux) is required for the PTY tests'
cat >"$work/pty-drain.sh" <<PROBE
source "$repo/debian-init.sh"
trap - EXIT ERR HUP INT TERM
before=\$(stty -g)
read_tty 'P: ' first
if reinstall_drain_tty; then echo DRAIN=multi; else echo DRAIN=clean; fi
after=\$(stty -g)
if [[ "\$before" == "\$after" ]]; then echo STTY=same; else echo STTY=changed; fi
read_tty 'NEXT: ' next
printf 'FIRST=[%s]\nNEXT=[%s]\n' "\$first" "\$next"
PROBE
cat >"$work/pty-paste.sh" <<PROBE
source "$repo/debian-init.sh"
trap - EXIT ERR HUP INT TERM
REINSTALL_KEYS_PASTE_REASON=fixture REINSTALL_KEYS=() REINSTALL_KEY_FPS=() REINSTALL_KEY_HAS_OPTS=()
before=\$(stty -g)
reinstall_collect_pasted_key
after=\$(stty -g)
if [[ "\$before" == "\$after" ]]; then echo STTY=same; else echo STTY=changed; fi
printf 'KEY0=[%s] COUNT=%s\n' "\${REINSTALL_KEYS[0]}" "\${#REINSTALL_KEYS[@]}"
PROBE
pty_run() {
  local probe=$1 out=$2 piece
  shift 2
  {
    for piece in "$@"; do
      if [[ "$piece" == @* ]]; then sleep "${piece#@}"; else printf '%b' "$piece"; fi
    done
    sleep 1
  } | timeout 60 env -u NO_COLOR TERM=xterm-256color script -qec "bash \"$probe\"" /dev/null >"$out" 2>&1 ||
    fail "PTY probe did not finish: $*"
  tr -d '\r' <"$out" | sed $'s/\033\\[[0-9;]*[A-Za-z]//g' >"$out.txt"
}
pty_case() {
  local name=$1 expect=$2 first=$3
  shift 3
  pty_run "$work/pty-drain.sh" "$work/pty-$name.out" "$@"
  grep -Fq "DRAIN=$expect" "$work/pty-$name.out.txt" || { cat "$work/pty-$name.out.txt" >&2; fail "PTY $name: drain not $expect"; }
  grep -Fq 'STTY=same' "$work/pty-$name.out.txt" || fail "PTY $name: terminal mode not restored"
  grep -Fq "FIRST=[$first]" "$work/pty-$name.out.txt" || fail "PTY $name: first line"
  grep -Fq 'NEXT=[y]' "$work/pty-$name.out.txt" || { cat "$work/pty-$name.out.txt" >&2; fail "PTY $name: next answer polluted"; }
}
pty_case lf clean 'ssh-ed25519 AAAA key1' 'ssh-ed25519 AAAA key1\n' @3 'y\n'
pty_case crlf clean 'ssh-ed25519 AAAA key1' 'ssh-ed25519 AAAA key1\r\n' @3 'y\n'
pty_case extra-enter clean 'ssh-ed25519 AAAA key1' 'ssh-ed25519 AAAA key1\n' @0.1 '\n' @3 'y\n'
pty_case no-final-newline multi 'ssh-ed25519 AAAA key1' 'ssh-ed25519 AAAA key1\nssh-ed25519 BBBB key2' @3 'y\n'
# Three-line private key through the real paste flow: both warnings, then a clean next prompt.
pty_run "$work/pty-paste.sh" "$work/pty-private.out" \
  '-----BEGIN OPENSSH PRIVATE KEY-----\nb3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAAEbm9uZQ\n-----END OPENSSH PRIVATE KEY-----\n' @3 "$paste_pub\\n" @3 'y\n'
grep -Fq '这是私钥，不是公钥！' "$work/pty-private.out.txt" || { cat "$work/pty-private.out.txt" >&2; fail 'PTY private key warning'; }
grep -Fq '检测到多行内容，请只粘贴一行公钥' "$work/pty-private.out.txt" || fail 'PTY multi-line warning'
if grep -Fq '公钥无效' "$work/pty-private.out.txt"; then fail 'PTY: private key lines leaked into the next paste prompt'; fi
grep -Fq "KEY0=[$paste_pub] COUNT=1" "$work/pty-private.out.txt" || { cat "$work/pty-private.out.txt" >&2; fail 'PTY: key pasted after the private key not taken as is'; }
grep -Fq 'STTY=same' "$work/pty-private.out.txt" || fail 'PTY paste: terminal mode not restored'
pty_run "$work/pty-paste.sh" "$work/pty-partial.out" \
  "$second_pub\\n"'partial second line' @3 "$paste_pub\\n" @3 'y\n'
grep -Fxq '[WARN] 检测到多行内容，请只粘贴一行公钥' "$work/pty-partial.out.txt" ||
  { cat "$work/pty-partial.out.txt" >&2; fail 'PTY warning did not start on a new line after a partial second line'; }
grep -Fq "KEY0=[$paste_pub] COUNT=1" "$work/pty-partial.out.txt" || fail 'PTY partial paste polluted the next prompt'

# ---- test switch for the key file -----------------------------------------------
t_keys_file_alone() { unset VPS_INIT_REINSTALL_TEST; VPS_INIT_REINSTALL_KEYS_FILE="$work/ak-none"; reinstall_parse_test_mode; }
expect_die 'keys file without a test mode' 'VPS_INIT_REINSTALL_KEYS_FILE 只能与 VPS_INIT_REINSTALL_TEST=dry-run 一起使用。' t_keys_file_alone
# Only dry-run: the other modes write a real boot entry, which must never carry a test key file.
t_keys_file_mode() { VPS_INIT_REINSTALL_TEST=$1 VPS_INIT_REINSTALL_KEYS_FILE="$work/ak-none"; reinstall_parse_test_mode; }
for mode in no-reboot selfcheck-fail; do
  expect_die "keys file with $mode" 'VPS_INIT_REINSTALL_KEYS_FILE 只能与 VPS_INIT_REINSTALL_TEST=dry-run 一起使用。' t_keys_file_mode "$mode"
done
t_keys_file_dry() {
  use_host
  UI_WIDTH=200
  VPS_INIT_REINSTALL_TEST=dry-run VPS_INIT_REINSTALL_KEYS_FILE="$work/ak-mixed"
  reinstall_parse_test_mode
  [[ "$REINSTALL_AUTHORIZED_KEYS" == "$work/ak-mixed" ]] || fail "keys file not used: $REINSTALL_AUTHORIZED_KEYS"
  reinstall_check_keys
  (( ${#REINSTALL_KEYS[@]} == 2 )) || fail 'keys not read from the override file'
  reinstall_print_summary
}
expect_ok 'keys file with dry-run' t_keys_file_dry
awk '/测试模式：dry-run/ {m=NR} /测试：公钥文件改读/ {k=NR} END {exit !(m && k && k == m + 1)}' "$work/last.out" || fail 'keys file summary line missing or misplaced'
grep -Fq "测试：公钥文件改读 $work/ak-mixed" "$work/last.out" || fail 'keys file summary path'
t_keys_file_unset() {
  local default=$REINSTALL_AUTHORIZED_KEYS
  unset VPS_INIT_REINSTALL_TEST VPS_INIT_REINSTALL_KEYS_FILE
  reinstall_parse_test_mode
  [[ "$REINSTALL_AUTHORIZED_KEYS" == "$default" && -z "$REINSTALL_KEYS_FILE_OVERRIDE" ]] || fail 'keys path changed without the switch'
  use_host
  reinstall_print_summary
}
expect_ok 'no keys file switch' t_keys_file_unset
if grep -Fq '测试：公钥文件改读' "$work/last.out"; then fail 'keys file line shown without the switch'; fi

# ---- confirmation and the password box ------------------------------------------
t_confirm() {
  use_host
  UI_WIDTH=200 # Keep each box line whole for grep.
  REPLIES=("$@")
  paste_fakes
  reinstall_generate_password() { :; }
  reinstall_confirm
  (( REPLY_I == ${#REPLIES[@]} )) || fail "only $REPLY_I of ${#REPLIES[@]} replies used"
  printf 'confirmed both questions\n'
}
expect_ok 'confirm: Enter and invalid replies re-ask both questions' t_confirm '' '' x ' YeS ' '' x y
grep -Fxq 'confirmed both questions' "$work/last.out" || fail 'two yes answers did not continue'
[[ "$(prompt_count "$disk_prompt")" == 3 && "$(prompt_count "$pass_prompt")" == 3 ]] ||
  fail "confirmation prompts: $(cat "$work/paste.prompts")"
grep -Fxq '请输入 y 确认，或 n 跳过/取消（Ctrl+C 退出）' "$work/tty" || fail 'confirmation re-ask hint'
if grep -Eq '请输入本机主机名|最后 4 位' "$work/last.out" "$work/paste.prompts"; then fail 'old confirmation prompt'; fi
if grep -Eq '确认主机名|主机名确认|请输入本机主机名|最后 4 位|asks for the current `hostname -s`' "$repo/debian-init.sh"; then fail 'old confirmation text left in debian-init.sh'; fi
: >"$work/tty"

password_box=(
  '请现在保存 root 密码'
  'root 密码：FixturePassword12345'
  '仅用于 VNC 控制台登录；重装后商家面板显示的旧密码会失效'
  '复制保存好后再继续'
  'Ctrl+C 退出，不会开始重装'
)
prev=$(grep -Fn '重装摘要' "$work/last.out" | head -n 1 | cut -d: -f1)
[[ -n "$prev" ]] || fail 'summary missing before the password box'
for line in "${password_box[@]}"; do
  n=$(awk -v s="$line" -v p="$prev" 'NR > p && index($0, s) {print NR; exit}' "$work/last.out")
  [[ -n "$n" ]] || fail "password box line missing or out of order: $line"
  prev=$n
done
# The summary still shows the password as before, and the password box renders it the same way.
[[ "$(grep -c 'root 密码：FixturePassword12345' "$work/last.out")" == 2 ]] || fail 'password not shown in both the summary and the password box'
[[ "$(grep -cF 'ui_box_line "root 密码：$REINSTALL_ROOT_PASS" "root 密码：${C_BOLD}${C_YELLOW}${REINSTALL_ROOT_PASS}${C_RESET}"' "$repo/debian-init.sh")" == 3 ]] ||
  fail 'password box does not render the password like the summary and ready boxes'
# At 72 columns every password box line stays whole: the box lines are exactly these, in order.
t_password_box_72() {
  use_host
  UI_WIDTH=72
  REPLIES=(y)
  paste_fakes
  reinstall_confirm_password
}
expect_ok 'password box at 72 columns' t_password_box_72
[[ "$(box_text "$work/last.out" | grep -Fx -A 4 '请现在保存 root 密码' | grep -v '请现在保存' | head -n 4)" == "$(printf '%s\n' "${password_box[@]:1}")" ]] ||
  fail "password box wraps at 72 columns: $(cat "$work/last.out")"

# ---- key selection --------------------------------------------------------------
fp_of() { ssh-keygen -l -f - <<<"$1"; }
fp_field() { local f=${1#* }; printf '%s' "${f%% *}"; }
second_fp=$(fp_of "$second_pub")
pub_sha=$(fp_field "$pub_fp")
# t_select <session fp> <pasted index> <key line>... -- <reply>...: run reinstall_select_keys on
# those keys, then print the arrays and the summary and write the new authorized_keys.
t_select() {
  local line
  use_host
  UI_WIDTH=200 # Keep each box line whole for grep.
  FAKE_SESSION_FP=$1
  REINSTALL_KEYS=() REINSTALL_KEY_FPS=() REINSTALL_KEY_HAS_OPTS=() REINSTALL_KEYS_DISCARDED=0
  REINSTALL_KEY_PASTED_INDEX=$2
  shift 2
  while [[ "$1" != -- ]]; do
    REINSTALL_KEYS+=("$1") REINSTALL_KEY_FPS+=("$(fp_of "$1")")
    if [[ -n "$(reinstall_key_options "$1")" ]]; then REINSTALL_KEY_HAS_OPTS+=(true); else REINSTALL_KEY_HAS_OPTS+=(false); fi
    shift
  done
  shift
  REPLIES=("$@")
  paste_fakes
  reinstall_select_keys
  (( REPLY_I == ${#REPLIES[@]} )) || fail "only $REPLY_I of ${#REPLIES[@]} replies used"
  printf 'keys=%s pasted=%s deselected=%s opts=%s session=%s\n' "${#REINSTALL_KEYS[@]}" "$REINSTALL_KEY_PASTED_INDEX" \
    "$REINSTALL_KEYS_DESELECTED" "$(reinstall_join "${REINSTALL_KEY_HAS_OPTS[@]}")" "$REINSTALL_SESSION_FP"
  printf 'replaced=%s\n' "$REINSTALL_KEYS_REPLACED"
  for line in "${REINSTALL_KEYS[@]}"; do printf 'line=%s\n' "$line"; done
  reinstall_print_summary
  reinstall_write_authorized_keys "$work/select.written"
}
unknown_line='无法确定当前会话使用的钥匙：不能去掉公钥，只能全部保留或替换为新公钥'

expect_ok 'keys: a single protected key is listed and cannot be removed' t_select "$pub_sha" -1 "$pub" -- 1 ''
grep -Fxq "keys=1 pasted=-1 deselected=0 opts=false session=$pub_sha" "$work/last.out" || fail 'single key state'
grep -Fq '现有公钥' "$work/last.out" || fail 'single key: list missing'
grep -Fq "[1] $pub_fp（当前会话，不能去掉）" "$work/last.out" || fail 'single key: session marker missing'
grep -Fxq '[WARN] 第 1 把是当前会话使用的钥匙，不能去掉。' "$work/last.out" || fail 'single key: removal allowed'
[[ "$(prompt_count "$keys_prompt")" == 2 ]] || fail 'single key: did not re-ask'
[[ "$(cat "$work/select.written")" == "$pub" ]] || fail 'single key: Enter did not keep the key'

expect_ok 'keys: unknown session refuses numbers and Enter keeps all' t_select '' -1 "$pub" "$second_pub" -- 1 ''
grep -Fxq "[INFO] $unknown_line" "$work/last.out" || fail 'unknown session: log line'
grep -Fxq 'keys=2 pasted=-1 deselected=0 opts=false false session=' "$work/last.out" || fail 'unknown session state'
grep -Fq '现有公钥' "$work/last.out" || fail 'unknown session: list missing'
grep -Fxq '[WARN] 无法确定当前会话使用的钥匙，不能去掉；回车 = 全部保留，输入 r = 替换为新公钥。' "$work/last.out" ||
  fail 'unknown session: removal warning'
[[ "$(prompt_count "$unknown_keys_prompt")" == 2 ]] || fail 'unknown session: did not re-ask'
expect_ok 'keys: session key not in the list keeps all' t_select 'SHA256:notInTheList' -1 "$pub" "$second_pub" -- ''
grep -Fxq "[INFO] $unknown_line" "$work/last.out" || fail 'session key not listed: log line'
# The session key only matches a line that cannot log in to the new system: keep everything.
expect_ok 'keys: session key only on a restricted line keeps all' t_select "$pub_sha" -1 "$second_pub" "restrict $pub" -- ''
grep -Fxq "[INFO] $unknown_line" "$work/last.out" || fail 'restricted session key: log line'
grep -Fxq 'keys=2 pasted=-1 deselected=0 opts=false true session='"$pub_sha" "$work/last.out" || fail 'restricted session key state'
# Any option on the only session line (expiry-time= here) is enough to keep everything: options
# are not judged one by one.
expect_ok 'keys: session key only with expiry-time= keeps all' t_select "$pub_sha" -1 "expiry-time=\"20990101\" $pub" "$second_pub" -- ''
grep -Fxq "[INFO] $unknown_line" "$work/last.out" || fail 'expiry-time session key: log line'
grep -Fxq 'keys=2 pasted=-1 deselected=0 opts=true false session='"$pub_sha" "$work/last.out" || fail 'expiry-time session key state'
grep -Fq '现有公钥' "$work/last.out" || fail 'expiry-time session key: list missing'
if grep -Fq '（当前会话，不能去掉）' "$work/last.out"; then fail 'expiry-time session key: session marked'; fi
[[ "$(prompt_count "$unknown_keys_prompt")" == 1 ]] || fail 'expiry-time session key: wrong prompt'
# A from= line plus a plain line of the same key: asked, and both lines stay.
expect_ok 'keys: session key with from= and a plain copy is asked' t_select "$pub_sha" -1 "from=\"198.51.100.0/24\" $pub" "$second_pub" "$pub" -- '1' '3' '2'
[[ "$(awk '/现有公钥/ {b=1} /重装摘要/ {b=0} b && /（当前会话，不能去掉）/ {c++} END {print c+0}' "$work/last.out")" == 2 ]] || fail 'from= case: session marker count'
grep -Fxq '[WARN] 第 1 把是当前会话使用的钥匙，不能去掉。' "$work/last.out" || fail 'from= copy of the session key removable'
grep -Fxq '[WARN] 第 3 把是当前会话使用的钥匙，不能去掉。' "$work/last.out" || fail 'plain copy of the session key removable'
[[ "$(cat "$work/select.written")" == "from=\"198.51.100.0/24\" $pub"$'\n'"$pub" ]] || fail 'from= case: written authorized_keys'
# The usual case: the session key on a plain line is asked.
expect_ok 'keys: plain session key is asked' t_select "$pub_sha" -1 "$pub" "$second_pub" -- ''
grep -Fq '现有公钥' "$work/last.out" || fail 'plain session key: list not shown'
[[ "$(cat "$work/paste.prompts")" == "$keys_prompt" ]] || fail 'plain session key: not asked once'
if grep -Fq '无法确定当前会话' "$work/last.out"; then fail 'plain session key: unknown log shown'; fi

# The real audit_session_key with ps, journalctl and SSH_CONNECTION replaced: asked only when an
# sshd / sshd-session ancestor logged exactly one key for this connection.
second_sha=$(fp_field "$second_fp")
t_session() {
  local scenario=$1
  shift
  eval "$(sed -n '/^audit_session_key() {/,/^}/p' "$work/installer")"
  SSH_CONNECTION='192.0.2.7 50000 203.0.113.10 22'
  declare -gA FAKE_PS_COMM=([$PPID]=bash [4242]=sshd [4241]=sshd) FAKE_PS_PPID=([$PPID]=4242 [4242]=1 [4241]=1)
  case "$scenario" in
    sshd-session) FAKE_PS_COMM[4242]=sshd-session FAKE_PS_PPID[4242]=4241 ;;
    no-sshd) FAKE_PS_COMM[4242]=bash ;;
    gone) unset 'FAKE_PS_COMM[4242]' 'FAKE_PS_PPID[4242]' ;;
  esac
  ps() {
    [[ "$1" == -o && "$3" == -p ]] || return 1
    [[ -n "${FAKE_PS_COMM[$4]+x}" ]] || return 1
    case "$2" in
      comm=) printf '%s\n' "${FAKE_PS_COMM[$4]}" ;;
      ppid=) printf ' %s\n' "${FAKE_PS_PPID[$4]}" ;;
      lstart=) printf 'Mon Nov 30 10:00:00 2026\n' ;;
      *) return 1 ;;
    esac
  }
  journalctl() {
    [[ "$scenario" != journal-fail ]] || return 1
    [[ "${*: -1}" == _PID=4242 ]] || return 0
    printf 'Accepted publickey for root from 192.0.2.7 port 50000 ssh2: ED25519 %s\n' "$pub_sha"
    printf 'Accepted publickey for root from 192.0.2.8 port 50000 ssh2: ED25519 %s\n' "$second_sha"
    if [[ "$scenario" == many ]]; then printf 'Accepted publickey for root from 192.0.2.7 port 50000 ssh2: ED25519 %s\n' "$second_sha"; fi
  }
  t_select '' "$@"
}
for scenario in sshd sshd-session; do
  expect_ok "keys: real session lookup ($scenario) is asked" t_session "$scenario" -1 "$pub" "$second_pub" -- '1' '2'
  grep -Fxq "keys=1 pasted=-1 deselected=1 opts=false session=$pub_sha" "$work/last.out" || fail "$scenario: state"
  grep -Fxq '[WARN] 第 1 把是当前会话使用的钥匙，不能去掉。' "$work/last.out" || fail "$scenario: session key removable"
done
for scenario in no-sshd gone journal-fail many; do
  expect_ok "keys: real session lookup ($scenario) keeps all" t_session "$scenario" -1 "$pub" "$second_pub" -- ''
  grep -Fxq "[INFO] $unknown_line" "$work/last.out" || fail "$scenario: log line"
  grep -Fxq 'keys=2 pasted=-1 deselected=0 opts=false false session=' "$work/last.out" || fail "$scenario: state"
  [[ "$(prompt_count "$unknown_keys_prompt")" == 1 ]] || fail "$scenario: wrong prompt"
done

# Invalid answers and the session key are refused and asked again; then two keys are left out.
expect_ok 'keys: refusals, then two keys left out' t_select "$pub_sha" -1 "$pub" "$second_pub" "restrict $paste_pub" -- \
  '1' '3 1' '4' '0' '2 2' 'a' '2,3' '-1' '2 3'
for line in \
  '[1] '"$pub_fp"'（当前会话，不能去掉）' \
  '[2] '"$second_fp" \
  '[3] '"$paste_fp"'（带限制选项）'; do
  awk -v s="$line" '/现有公钥/ {b=1} b && index($0, s) {f=1} END {exit !f}' "$work/last.out" || fail "key list line: $line"
done
[[ "$(grep -Fxc '[WARN] 第 1 把是当前会话使用的钥匙，不能去掉。' "$work/last.out")" == 2 ]] || fail 'session key removal not refused twice'
[[ "$(grep -Fxc '[WARN] 请输入 1～3 之间的编号，用空格分隔、不要重复；直接回车 = 全部保留；输入 r = 替换为新公钥。' "$work/last.out")" == 6 ]] || fail 'invalid answers not refused'
[[ "$(grep -Fxc -- "$keys_prompt" "$work/paste.prompts")" == 9 ]] || fail 'key prompt count'
grep -Fxq "keys=1 pasted=-1 deselected=2 opts=false session=$pub_sha" "$work/last.out" || fail 'state after leaving two keys out'
grep -Fxq '[INFO] 已按你的选择去掉 2 把公钥，带到新系统 1 把' "$work/last.out" || fail 'deselect log'
grep -Fq 'SSH 端口 22；公钥 1 把（丢弃 0 行）（按你的选择去掉 2 把）' "$work/last.out" || fail 'summary key count with the deselected note'
awk -v s="[1] $pub_fp" '/重装摘要/ {b=1} b && index($0, s) {f=1} END {exit !f}' "$work/last.out" || fail 'summary numbering after the selection'
if awk '/重装摘要/ {b=1} b && /\[2\]/ {f=1} END {exit !f}' "$work/last.out"; then fail 'summary still lists a removed key'; fi
[[ "$(cat "$work/select.written")" == "$pub" ]] || fail "written authorized_keys: $(cat "$work/select.written")"

expect_ok 'keys: Enter keeps all' t_select "$pub_sha" -1 "$pub" "$second_pub" "restrict $paste_pub" -- ''
grep -Fxq "keys=3 pasted=-1 deselected=0 opts=false false true session=$pub_sha" "$work/last.out" || fail 'Enter state'
grep -Fq 'SSH 端口 22；公钥 3 把（丢弃 0 行）' "$work/last.out" || fail 'Enter summary count'
if grep -Fq '按你的选择去掉' "$work/last.out"; then fail 'Enter: deselected note shown'; fi
for n in 1 2 3; do
  [[ "$(awk -v s="  [$n] " '/重装摘要/ {b=1} b && index($0, s) {c++} END {print c+0}' "$work/last.out")" == 1 ]] || fail "Enter: summary number [$n]"
done
[[ "$(cat "$work/select.written")" == "$pub"$'\n'"$second_pub"$'\n'"restrict $paste_pub" ]] || fail 'Enter: written authorized_keys'

# The pasted key: removed -> no pasted key; kept after a removed key -> index moves down.
expect_ok 'keys: removing the pasted key' t_select "$pub_sha" 0 "$second_pub" "$pub" "restrict $paste_pub" -- '1'
grep -Fxq "keys=2 pasted=-1 deselected=1 opts=false true session=$pub_sha" "$work/last.out" || fail 'pasted key removed: state'
awk '/重装摘要/ {b=1} b && /（当场粘贴）/ {f=1} END {exit f}' "$work/last.out" || fail 'removed pasted key still marked in the summary'
awk -v s="[1] ${second_fp}（当场粘贴）" '/现有公钥/ {b=1} /重装摘要/ {b=0} b && index($0, s) {f=1} END {exit !f}' "$work/last.out" || fail 'pasted marker in the key list'
expect_ok 'keys: pasted index follows a removal' t_select "$pub_sha" 2 "$pub" "$second_pub" "$paste_pub" -- '2'
grep -Fxq "keys=2 pasted=1 deselected=1 opts=false false session=$pub_sha" "$work/last.out" || fail 'pasted index not moved'
awk -v s="[2] ${paste_fp}（当场粘贴）" '/重装摘要/ {b=1} b && index($0, s) {f=1} END {exit !f}' "$work/last.out" || fail 'summary pasted marker after the move'
[[ "$(cat "$work/select.written")" == "$pub"$'\n'"$paste_pub" ]] || fail 'pasted index case: written authorized_keys'
# The pasted key first, a later line removed: its index stays.
expect_ok 'keys: pasted index before a removal stays' t_select "$pub_sha" 0 "$paste_pub" "$pub" "$second_pub" -- '3'
grep -Fxq "keys=2 pasted=0 deselected=1 opts=false false session=$pub_sha" "$work/last.out" || fail 'pasted index moved by a later removal'
awk -v s="[1] ${paste_fp}（当场粘贴）" '/重装摘要/ {b=1} b && index($0, s) {f=1} END {exit !f}' "$work/last.out" || fail 'summary pasted marker before a removal'
[[ "$(cat "$work/select.written")" == "$paste_pub"$'\n'"$pub" ]] || fail 'pasted first case: written authorized_keys'
# Full-width comma and full-width space are not separators: asked again.
expect_ok 'keys: full-width separators asked again' t_select "$pub_sha" -1 "$pub" "$second_pub" "$paste_pub" -- '2，3' '2　3' '2 3'
[[ "$(grep -Fxc '[WARN] 请输入 1～3 之间的编号，用空格分隔、不要重复；直接回车 = 全部保留；输入 r = 替换为新公钥。' "$work/last.out")" == 2 ]] || fail 'full-width separators not refused'
grep -Fxq "keys=1 pasted=-1 deselected=2 opts=false session=$pub_sha" "$work/last.out" || fail 'state after full-width separators'

# Every line with the session key's fingerprint stays, restricted copies included.
expect_ok 'keys: every line of the session key is protected' t_select "$pub_sha" -1 "$pub" "$second_pub" "command=\"/bin/false\" $pub" -- '3' '2'
[[ "$(grep -c '（当前会话，不能去掉）' "$work/last.out")" == 2 ]] || fail 'session marker count'
grep -Fxq '[WARN] 第 3 把是当前会话使用的钥匙，不能去掉。' "$work/last.out" || fail 'restricted copy of the session key removable'
[[ "$(cat "$work/select.written")" == "$pub"$'\n'"command=\"/bin/false\" $pub" ]] || fail 'session copies: written authorized_keys'

# From a real authorized_keys file: the file on this machine is never touched.
printf '%s\n' "$second_pub" "$pub" "restrict $paste_pub" >"$work/ak-select"
cp -- "$work/ak-select" "$work/ak-select.before"
t_select_file() {
  use_host
  UI_WIDTH=200
  FAKE_SESSION_FP=$pub_sha
  REINSTALL_AUTHORIZED_KEYS="$work/ak-select"
  reinstall_check_keys
  REPLIES=("$@")
  paste_fakes
  reinstall_select_keys
  reinstall_write_authorized_keys "$work/select.written"
}
expect_ok 'keys: selection from the authorized_keys file' t_select_file '1 3'
cmp -s -- "$work/ak-select" "$work/ak-select.before" || fail 'key selection changed the authorized_keys on this machine'
[[ "$(cat "$work/select.written")" == "$pub" ]] || fail "file selection: written $(cat "$work/select.written")"

expect_ok 'keys: replacing keys leaves the current authorized_keys file intact' t_select_file r "$paste_pub" n
cmp -s -- "$work/ak-select" "$work/ak-select.before" || fail 'key replacement changed the authorized_keys on this machine'
[[ "$(cat "$work/select.written")" == "$paste_pub" ]] || fail 'file replacement: wrong new authorized_keys'

# In reinstall_confirm the selection comes before the summary and both confirmations.
t_confirm_keys() {
  FAKE_SESSION_FP=$pub_sha
  use_host
  UI_WIDTH=200
  REINSTALL_KEYS=("$pub" "$second_pub") REINSTALL_KEY_FPS=("$pub_fp" "$second_fp") REINSTALL_KEY_HAS_OPTS=(false false)
  REPLIES=('2' y y)
  paste_fakes
  reinstall_generate_password() { :; }
  reinstall_confirm
  (( REPLY_I == 3 )) || fail "confirm with keys asked $REPLY_I times"
}
expect_ok 'confirm: key selection, summary, disk wipe, password saved' t_confirm_keys
[[ "$(cat "$work/paste.prompts")" == "$keys_prompt"$'\n'"$disk_prompt"$'\n'"$pass_prompt" ]] || fail "confirm prompt order: $(cat "$work/paste.prompts")"
awk '/现有公钥/ {k=NR} /已按你的选择去掉 1 把公钥/ {l=NR} /重装摘要/ {s=NR} /请现在保存 root 密码/ {p=NR} END {exit !(k && l && s && p && k < l && l < s && s < p)}' "$work/last.out" ||
  fail 'confirm output order'
grep -Fq 'SSH 端口 22；公钥 1 把（丢弃 0 行）（按你的选择去掉 1 把）' "$work/last.out" || fail 'confirm summary after the selection'

# After the preflight paste there is no additional key-selection question.
t_paste_skips_selection() {
  t_paste "$work/ak-command" "$paste_pub" y
  reinstall_select_keys
}
expect_ok 'keys: the preflight paste skips the numbered list' t_paste_skips_selection
if grep -Fq '现有公钥' "$work/last.out"; then fail 'numbered list shown after the preflight paste'; fi

# Replacement is available without a known session key. Only the new keys are kept, in order.
new_first='粘贴第 1 把新公钥（直接回车结束）: '
new_second='粘贴第 2 把新公钥（直接回车结束）: '
more_keys='继续粘贴下一把？[y/N]（回车 = 结束）: '
expect_ok 'keys: replace all keys without a known session key' t_select '' -1 "$pub" "restrict $pub" "pty $pub" -- \
  r "$paste_pub" x ' YeS ' "  $second_pub  " ''
[[ "$(cat "$work/paste.prompts")" == "$unknown_keys_prompt"$'\n'"$new_first"$'\n'"$more_keys"$'\n'"$more_keys"$'\n'"$new_second"$'\n'"$more_keys" ]] ||
  fail "replacement prompts: $(cat "$work/paste.prompts")"
grep -Fxq '将用新粘贴的公钥替换原有的全部 3 把；新系统只带新粘贴的公钥，当前机器不改。' "$work/last.out" || fail 'replacement notice'
grep -Fxq '每次粘贴一把（一整行，例如 ssh-ed25519 AAAA... 备注），直接回车结束。' "$work/last.out" || fail 'replacement paste instructions'
grep -Fxq '请输入 y 继续，或直接回车结束' "$work/last.out" || fail 'replacement continuation re-ask'
grep -Fxq 'keys=2 pasted=-1 deselected=0 opts=false false session=' "$work/last.out" || fail 'replacement key state'
grep -Fxq 'replaced=3' "$work/last.out" || fail 'replacement count'
grep -Fxq '[INFO] 已替换为 2 把新公钥，原有 3 把不带到新系统' "$work/last.out" || fail 'replacement result'
grep -Fq 'SSH 端口 22；公钥 2 把（已替换为新公钥，原有 3 把不带到新系统）' "$work/last.out" || fail 'replacement summary'
grep -Fq "[1] $paste_fp（当场粘贴）" "$work/last.out" || fail 'first replacement marker'
grep -Fq "[2] $second_fp（当场粘贴）" "$work/last.out" || fail 'second replacement marker'
[[ "$(grep -Fc '请在你的电脑上运行 ssh-keygen -lf ~/.ssh/id_ed25519.pub（换成你的公钥文件），确认指纹一致' "$work/last.out")" == 2 ]] ||
  fail 'replacement fingerprint guidance'
[[ "$(cat "$work/select.written")" == "$paste_pub"$'\n'"$second_pub" ]] || fail 'replacement authorized_keys'

expect_ok 'keys: empty first paste abandons replacement' t_select "$pub_sha" -1 "$pub" "restrict $pub" -- ' R ' '' ''
[[ "$(cat "$work/paste.prompts")" == "$keys_prompt"$'\n'"$new_first"$'\n'"$keys_prompt" ]] || fail 'abandon did not return to key selection'
grep -Fxq '[INFO] 未粘贴任何公钥，已放弃替换' "$work/last.out" || fail 'abandon message'
grep -Fxq "keys=2 pasted=-1 deselected=0 opts=false true session=$pub_sha" "$work/last.out" || fail 'abandon changed the key state'
grep -Fxq 'replaced=0' "$work/last.out" || fail 'abandon changed the replacement count'
[[ "$(cat "$work/select.written")" == "$pub"$'\n'"restrict $pub" ]] || fail 'abandon changed the keys'

# Fingerprints, not comments, identify duplicate pastes. Enter at the next key prompt finishes.
expect_ok 'keys: duplicate replacement fingerprint is ignored' t_select "$pub_sha" -1 "$pub" -- \
  r "$paste_pub" y "${paste_pub% *} different-comment" ''
grep -Fxq '[WARN] 这把已经粘贴过了' "$work/last.out" || fail 'duplicate paste warning'
[[ "$(prompt_count "$new_second")" == 2 && "$(prompt_count "$more_keys")" == 1 ]] || fail 'duplicate paste advanced the prompt'
[[ "$(cat "$work/select.written")" == "$paste_pub" ]] || fail 'duplicate paste changed the written key'

PASTE_MULTI=3 expect_ok 'keys: replacement uses the original paste validation' t_select '' -1 "$pub" -- \
  r '-----BEGIN OPENSSH PRIVATE KEY-----' "$second_pub" "$dss_line" "restrict $paste_pub" 'ssh-ed25519 not-base64!' "$paste_pub" ' NO '
for warning in \
  '这是私钥，不是公钥！请粘贴 .pub 文件的内容；这把私钥已经显示在屏幕上，建议更换' \
  '检测到多行内容，请只粘贴一行公钥' \
  'ssh-dss（DSA）公钥在 Debian 13 上已不能使用，请换一把 ed25519 或 RSA 公钥' \
  '请只粘贴 .pub 文件里的公钥，不要带 from=、command= 等选项' \
  '公钥无效，请重新粘贴（直接回车放弃替换）'; do
  grep -Fxq "[WARN] $warning" "$work/last.out" || fail "replacement warning: $warning"
done
[[ "$(prompt_count "$new_first")" == 6 && "$(prompt_count "$more_keys")" == 1 ]] || fail 'invalid replacement advanced the prompt'
[[ "$(cat "$work/select.written")" == "$paste_pub" ]] || fail 'invalid replacement reached authorized_keys'

expect_ok 'keys: Enter after an invalid second paste keeps the first replacement' t_select '' -1 "$pub" -- r "$paste_pub" y 'not a key' ''
grep -Fxq '[WARN] 公钥无效，请重新粘贴（直接回车结束）' "$work/last.out" || fail 'invalid second replacement hint'
[[ "$(cat "$work/select.written")" == "$paste_pub" ]] || fail 'Enter after invalid second paste lost the first replacement'

# Exercise the real terminal through the key list and both confirmation questions. All keys
# and the password shown here are test fixtures.
cat >"$work/pty-confirm.sh" <<PROBE
source "$repo/debian-init.sh"
trap - EXIT ERR HUP INT TERM
reinstall_generate_password() { REINSTALL_ROOT_PASS='FixturePassword12345'; }
audit_session_key() { [[ "\$REINSTALL_PTY_CASE" != replace ]] || return 1; printf '%s\n' '$pub_sha'; }
REINSTALL_HOST='VPS-Test' REINSTALL_NEW_HOST='vps-test' REINSTALL_HOST_VALID=true
REINSTALL_DISK=vda REINSTALL_DISK_SIZE=40G
REINSTALL_KEYS=('$pub') REINSTALL_KEY_FPS=('$pub_fp') REINSTALL_KEY_HAS_OPTS=(false)
if [[ "\$REINSTALL_PTY_CASE" != single ]]; then
  REINSTALL_KEYS+=('restrict $pub') REINSTALL_KEY_FPS+=('$pub_fp') REINSTALL_KEY_HAS_OPTS+=(true)
fi
UI_WIDTH=130
reinstall_confirm
printf 'confirmed both questions\n'
PROBE

REINSTALL_PTY_CASE=single pty_run "$work/pty-confirm.sh" "$work/pty-confirm-single.out" @0.5 '1\n' @0.5 '\n' @0.5 'n\n'
grep -Fq "$keys_prompt" "$work/pty-confirm-single.out.txt" || fail 'PTY single key: selection prompt'
grep -Fq '第 1 把是当前会话使用的钥匙，不能去掉。' "$work/pty-confirm-single.out.txt" || fail 'PTY single key: removal allowed'
grep -Fq '确认重装 VPS-Test？整块磁盘将被清空 [y/n] ' "$work/pty-confirm-single.out.txt" || fail 'PTY single key: disk prompt'
grep -Fq '已取消，未做任何修改' "$work/pty-confirm-single.out.txt" || fail 'PTY single key: cancellation'

REINSTALL_PTY_CASE=multiple pty_run "$work/pty-confirm.sh" "$work/pty-confirm-multiple.out" @0.5 '\n' @0.5 'y\n' @0.5 'y\n'
grep -Fq "$keys_prompt" "$work/pty-confirm-multiple.out.txt" || fail 'PTY multiple keys: selection prompt'
grep -Fxq 'confirmed both questions' "$work/pty-confirm-multiple.out.txt" || fail 'PTY multiple keys: both confirmations'

REINSTALL_PTY_CASE=replace pty_run "$work/pty-confirm.sh" "$work/pty-confirm-replace.out" \
  @0.5 'r\n' @0.5 "$paste_pub\\n" @1 'y\n' @0.5 "$second_pub\\n" @1 '\n' @0.5 'y\n' @0.5 'n\n'
grep -Fq "$unknown_keys_prompt" "$work/pty-confirm-replace.out.txt" || fail 'PTY replacement: selection prompt'
grep -Fq "$new_second" "$work/pty-confirm-replace.out.txt" || fail 'PTY replacement: second paste prompt'
awk -v pass="$pass_prompt" '
  /已替换为 2 把新公钥/ {r=NR}
  /重装摘要/ {s=NR}
  /确认重装 VPS-Test？整块磁盘将被清空 \[y\/n\]/ {d=NR}
  /请现在保存 root 密码/ {p=NR}
  index($0, pass) {y=NR}
  /已取消，未做任何修改/ {c=NR}
  END {exit !(r && s && d && p && y && c && r < s && s < d && d < p && p < y && y < c)}
' "$work/pty-confirm-replace.out.txt" || fail 'PTY replacement: summary, confirmation or cancellation out of order'

t_ready() {
  use_host
  UI_WIDTH=200 # Keep each box line whole for grep.
  if [[ "$1" == unset ]]; then unset SSH_CONNECTION; else SSH_CONNECTION=$1; fi
  reinstall_print_ready
}
ready_lines=(
  'ssh -p 22 root@203.0.113.10'
  '请用私钥连接（如 Termius 需在主机设置里绑定私钥）；密码登录已关闭'
  'root 密码：FixturePassword12345'
  'root 密码只在 VNC 控制台有效；商家面板显示的旧密码会失效'
  'ssh-keygen -R 203.0.113.10'
  '下一步：用 README 的一键命令运行 [1] 快速初始化'
  '安装通常需要 2～10 分钟，期间 SSH 连不上属正常现象'
  '超过 30 分钟仍连不上，再用 VNC 查看'
)
old_port_line='若用旧端口 2222 又能连上：说明安装器自检未通过、已自动回到旧系统，磁盘未改动'
same_port_line='若连上后发现仍是旧系统：说明安装器自检未通过、已自动回到旧系统，磁盘未改动'
for ssh_connection in '198.51.100.7 50000 203.0.113.10 2222' '198.51.100.7 50000 203.0.113.10 22' unset '198.51.100.7 50000 203.0.113.10 70000' '198.51.100.7 50000 203.0.113.10 22x' ''; do
  expect_ok "ready box with SSH_CONNECTION=[$ssh_connection]" t_ready "$ssh_connection"
  prev=0
  for line in "${ready_lines[@]}"; do
    n=$(grep -Fn -- "$line" "$work/last.out" | head -n 1 | cut -d: -f1)
    [[ -n "$n" && "$n" -gt "$prev" ]] || fail "ready box line missing or out of order: $line"
    prev=$n
  done
  if [[ "$ssh_connection" == *' 2222' ]]; then expected=$old_port_line; else expected=$same_port_line; fi
  n=$(grep -Fn -- "$expected" "$work/last.out" | head -n 1 | cut -d: -f1)
  [[ -n "$n" && "$n" -gt "$prev" ]] || fail "ready box old-port line for [$ssh_connection]"
  [[ "$(grep -c '若用旧端口\|若连上后发现仍是旧系统' "$work/last.out")" == 1 ]] || fail "ready box shows both old-port lines for [$ssh_connection]"
  [[ "$(grep -c 'root 密码' "$work/last.out")" == 2 ]] || fail 'ready box repeats the root password note'
  if grep -Fq '5～20 分钟' "$work/last.out"; then fail 'old install time still shown'; fi
done

# GRUB checks: each rejection condition.
grub_fixture() {
  use_paths "$work/grub-$1"
  printf '%s\n' 'if [ "${next_entry}" ] ; then' '### BEGIN /etc/grub.d/41_custom ###' >"$REINSTALL_GRUB_CFG"
  grub-reboot() { :; }
  grub-mkrelpath() { :; }
  grub-probe() {
    case "$1" in
      --target=abstraction) printf '%s\n' "${GRUB_ABS:-}" ;;
      --target=fs) printf '%s\n' "${GRUB_FS:-ext2}" ;;
    esac
  }
}
t_grub_ok() { grub_fixture ok; GRUB_FS=xfs; reinstall_check_grub; [[ "$REINSTALL_GRUB_FS" == xfs ]] || fail 'xfs not accepted'; }
expect_ok 'grub: accepted layout' t_grub_ok
t_grub_no_cfg() { grub_fixture nocfg; rm -f "$REINSTALL_GRUB_CFG"; reinstall_check_grub; }
expect_die 'grub: missing grub.cfg' '无法重装：缺少' t_grub_no_cfg
t_grub_no_next() { grub_fixture nonext; printf '### BEGIN /etc/grub.d/41_custom ###\n' >"$REINSTALL_GRUB_CFG"; reinstall_check_grub; }
expect_die 'grub: no next_entry logic' '中没有 next_entry 逻辑' t_grub_no_next
t_grub_no_41() { grub_fixture no41; printf 'if [ "${next_entry}" ] ; then\n' >"$REINSTALL_GRUB_CFG"; reinstall_check_grub; }
expect_die 'grub: no 41_custom' '中没有 41_custom' t_grub_no_41
t_grub_abstraction() { grub_fixture abstraction; GRUB_ABS=$1; reinstall_check_grub; }
expect_die 'grub: LVM' '/boot 在 LVM 逻辑卷里（GRUB 无法在那里清除一次性启动标记，自检失败时会反复进入安装器），只支持 /boot 为单独普通分区的 LVM 机器' t_grub_abstraction lvm
expect_die 'grub: multiple abstractions' '/boot 在 LVM 逻辑卷里' t_grub_abstraction 'mdraid1x lvm cryptodisk'
expect_die 'grub: other abstraction' '/boot/grub 使用了不支持的抽象层（mdraid1x）' t_grub_abstraction mdraid1x
t_grub_fs() { grub_fixture btrfs; GRUB_FS=btrfs; reinstall_check_grub; }
expect_die 'grub: unsupported filesystem' '/boot/grub 文件系统不支持（当前 btrfs' t_grub_fs
t_grub_tool() {
  grub_fixture tool
  unset -f grub-mkrelpath
  mkdir -p "$work/empty-bin"
  # shellcheck disable=SC2123 # Hide any real GRUB tools on the runner.
  PATH="$work/empty-bin"
  reinstall_check_grub
}
expect_die 'grub: missing grub-mkrelpath' '无法重装：缺少 GRUB 工具：grub-mkrelpath' t_grub_tool

# Tampered downloads and an empty verified Release.
tamper_curl() {
  TAMPER_SUFFIX=$1
  curl() {
    local IFS=' ' url='' out=''
    while (( $# )); do case "$1" in -o) out=$2; shift 2 ;; https://*) url=$1; shift ;; *) shift ;; esac; done
    if [[ "$url" == *"$TAMPER_SUFFIX" ]]; then printf 'tampered\n' >"$out"; return 0; fi
    cp -- "$fix/mirror/${url#https://deb.debian.org/debian/}" "$out"
  }
}
t_tampered() {
  use_paths "$work/tamper-$2"
  use_host
  install_download_fakes
  tamper_curl "$1"
  reinstall_confirm() { :; }
  run_reinstall
}
expect_die 'tampered SHA256SUMS' 'installer SHA256SUMS SHA256 校验失败' t_tampered /images/SHA256SUMS sums
[[ ! -e "$work/tamper-sums/boot/404-reinstall.tmp" ]] || fail 'SHA256SUMS failure did not clean up'
expect_die 'tampered initrd.gz' 'netboot initrd.gz SHA256 校验失败' t_tampered /initrd.gz initrd
[[ ! -e "$work/tamper-initrd/boot/404-reinstall.tmp" && ! -e "$work/tamper-initrd/boot/404-reinstall" ]] || fail 'initrd failure did not clean up'
t_empty_release() {
  use_paths "$work/empty-release"
  use_host
  install_download_fakes
  : >"$work/empty-release-file"
  FAKE_RELEASE="$work/empty-release-file"
  reinstall_confirm() { :; }
  run_reinstall
}
expect_die 'empty Release.verified' 'gpgv 没有输出已验证的 Release 正文' t_empty_release
[[ ! -e "$work/empty-release/boot/404-reinstall.tmp" ]] || fail 'empty Release failure did not clean up'

# Declining either question exits the whole flow before any install, download or boot changes.
t_confirm_cancel() {
  local name=$1
  shift
  use_paths "$work/$name"
  use_host
  install_download_fakes
  REINSTALL_NEED_GPGV=true
  reinstall_generate_password() { :; }
  REPLIES=('' "$@")
  paste_fakes
  apt_get() { fail 'apt_get ran before both confirmations'; }
  run_reinstall
  fail 'run_reinstall returned after declining'
}
for question in disk password; do
  rm -f "$fix/curl.log"
  if [[ "$question" == disk ]]; then
    expect_ok 'first confirmation: no exits 0' t_confirm_cancel cancel-disk n
    [[ "$(prompt_count "$pass_prompt")" == 0 ]] || fail 'first decline asked the second question'
    if grep -Fq '请现在保存 root 密码' "$work/last.out"; then fail 'first decline showed the password box'; fi
  else
    expect_ok 'second confirmation: no exits 0' t_confirm_cancel cancel-password y n
    [[ "$(prompt_count "$pass_prompt")" == 1 ]] || fail 'second decline did not ask the second question'
    grep -Fq '请现在保存 root 密码' "$work/last.out" || fail 'second decline did not show the password box'
  fi
  [[ "$(prompt_count "$disk_prompt")" == 1 ]] || fail "$question: wrong disk prompt"
  grep -Fxq '[INFO] 已取消，未做任何修改' "$work/last.out" || fail "$question: cancellation message"
  [[ ! -e "$fix/curl.log" ]] || fail "$question: downloaded before both confirmations"
  [[ "$(find "$work/cancel-$question/boot" -mindepth 1 -printf '%P\n')" == 'grub' ]] ||
    fail "$question: changed /boot after declining"
done

# GRUB mocks for the paths that write the one-shot entry.
grub_write_mocks() {
  grub-probe() { [[ "$1" == --target=fs_uuid ]] && echo 1111-2222; }
  grub-mkrelpath() { echo /404-reinstall; }
  grub-reboot() { printf 'next_entry=%s\n' "$1" >>"$FAKE_GRUBENV"; }
}

t_no_reboot() {
  use_paths "$work/noreboot"
  use_host
  install_download_fakes
  grub_write_mocks
  printf '# user entry\n' >"$REINSTALL_CUSTOM_CFG"
  printf 'saved_entry=0\n' >"$FAKE_GRUBENV"
  REINSTALL_TEST_MODE='no-reboot'
  # no-reboot still asks both confirmation questions.
  reinstall_generate_password() { :; }
  REPLIES=('' y y)
  paste_fakes
  reboot() { fail 'no-reboot mode rebooted'; }
  sleep() { fail 'no-reboot mode counted down'; }
  run_reinstall
  [[ "$(cat "$work/paste.prompts")" == "$unknown_keys_prompt"$'\n'"$disk_prompt"$'\n'"$pass_prompt" ]] || fail "no-reboot prompts: $(cat "$work/paste.prompts")"
  # The password itself is written nowhere (the preseed only carries its hash).
  if grep -rqF -- "$REINSTALL_ROOT_PASS" "$work/noreboot"; then fail 'root password written to a file'; fi
  gzip -dc "$REINSTALL_BOOT_DIR/initrd.gz" >"$work/noreboot-initrd"
  if grep -aqF -- "$REINSTALL_ROOT_PASS" "$work/noreboot-initrd"; then fail 'root password in the overlay'; fi
  [[ "$REINSTALL_ARMED" == false ]] || fail 'no-reboot stayed armed'
  [[ -s "$REINSTALL_BOOT_DIR/linux" && -s "$REINSTALL_BOOT_DIR/initrd.gz" ]] || fail 'no-reboot removed the installer files'
  grep -Fq '# user entry' "$REINSTALL_CUSTOM_CFG" || fail 'user custom.cfg content lost'
  grep -Fq 'search --no-floppy --fs-uuid --set=root 1111-2222' "$REINSTALL_CUSTOM_CFG" || fail 'menuentry search line'
  grep -Fq 'linux /404-reinstall/linux auto=true priority=critical' "$REINSTALL_CUSTOM_CFG" || fail 'menuentry linux line'
  [[ "$(cat "$REINSTALL_CUSTOM_BAK")" == '# user entry' ]] || fail 'custom.cfg backup'
  grep -Fxq 'next_entry=reinstall-debian13' "$FAKE_GRUBENV" || fail 'next_entry not set'
  reinstall_detect_leftover || fail 'no-reboot preparation not detectable as leftover'
}
expect_ok 'no-reboot keeps the prepared boot entry' t_no_reboot
for line in '准备就绪' 'ssh -p 22 root@203.0.113.10' 'ssh-keygen -R 203.0.113.10' 'no-reboot 测试模式'; do
  grep -Fq -- "$line" "$work/last.out" || fail "no-reboot output lacks [$line]"
done

t_reboot_fails() {
  use_paths "$work/reboot-fail"
  use_host
  install_download_fakes
  grub_write_mocks
  printf 'saved_entry=0\n' >"$FAKE_GRUBENV"
  reinstall_confirm() { :; }
  sleep() { :; }
  reboot() { return 1; }
  run_reinstall
}
expect_die 'reboot failure clears the boot entry' 'reboot 执行失败，已清除启动项，系统未改变；可重新运行 [9]' t_reboot_fails
[[ ! -e "$work/reboot-fail/boot/404-reinstall" && ! -e "$work/reboot-fail/boot/grub/custom.cfg" && ! -e "$work/reboot-fail/boot/grub/custom.cfg.404bak" ]] ||
  fail 'reboot failure left boot files'
[[ "$(cat "$work/reboot-fail/boot/grub/grubenv")" == 'saved_entry=0' ]] || fail 'reboot failure left next_entry'
grep -Fq '10...' "$work/last.out" || fail 'countdown not shown before reboot'

printf 'reinstall tests passed\n'
