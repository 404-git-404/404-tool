#!/usr/bin/env bash
# shellcheck disable=SC2329,SC2034
set -Eeuo pipefail
repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
# shellcheck disable=SC1091
source "$repo/debian-init.sh"
trap - EXIT ERR HUP INT TERM
test_dir=$(mktemp -d)
trap 'rm -rf -- "$test_dir"' EXIT
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }

openssl version

grub_cfg="$test_dir/grub.cfg"
cat >"$grub_cfg" <<'GRUB'
set default="${next_entry}"
set default="0"
### BEGIN /etc/grub.d/10_linux ###
menuentry 'Debian GNU/Linux' {
  linux /boot/vmlinuz-6.12.2-amd64 root=test
  initrd /boot/initrd.img-6.12.2-amd64
}
submenu 'Advanced options' {
}
### END /etc/grub.d/10_linux ###
GRUB
[[ "$(cleanup_parse_grub "$grub_cfg")" == 6.12.2-amd64 ]]
printf 'set default="saved"\n' >>"$grub_cfg"
if cleanup_parse_grub "$grub_cfg"; then fail 'accepted a custom GRUB default'; fi
[[ "$CLEANUP_KERNEL_REASON" == 'grub.cfg 不是标准布局' ]]
printf '3 upgraded, 0 newly installed, 0 to remove and 0 not upgraded.\n' >"$test_dir/unsafe-plan"
if cleanup_apt_plan "$(cat "$test_dir/unsafe-plan")"; then fail 'accepted package upgrades'; fi

# Debian 13 BIOS layout, with the firmware stanza emitted by trixie grub-common
# 2.12-9+deb13u4 (/etc/grub.d/30_uefi-firmware).
(
  root="$test_dir/trixie"
  boot="$root/boot"
  mkdir -p "$root/etc/default/grub.d" "$root/proc" "$boot/grub"
  sed "/CLEANUP_KERNEL_REASON=/! s|/etc/default/grub.d/|$root/etc/default/grub.d/|; s| /etc/default/grub | $root/etc/default/grub |; s|/proc/cmdline|$root/proc/cmdline|g; s|/sys/firmware/efi|$root/sys/firmware/efi|g" \
    "$repo/debian-init.sh" >"$root/installer"
  bash -s "$root" <<'TEST'
  set -Eeuo pipefail
  root=$1
  boot="$root/boot"
  # shellcheck disable=SC1091
  source "$root/installer"
  trap - EXIT ERR HUP INT TERM
  fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }

  cat >"$root/etc/default/grub" <<'DEFAULTS'
GRUB_DEFAULT=0
GRUB_TIMEOUT=5
GRUB_DISTRIBUTOR=`( . /etc/os-release && echo ${NAME} )`
GRUB_CMDLINE_LINUX_DEFAULT="quiet"
GRUB_CMDLINE_LINUX="net.ifnames=0 biosdevname=0"
DEFAULTS
  printf 'BOOT_IMAGE=/boot/vmlinuz-6.12.118+deb13-amd64 root=UUID=fixture ro net.ifnames=0 biosdevname=0 quiet\n' >"$root/proc/cmdline"
  : >"$boot/grub/grubenv"
  cat >"$boot/grub/grub.cfg" <<'GRUB'
set default="${next_entry}"
set default="0"
### BEGIN /etc/grub.d/10_linux ###
menuentry 'Debian GNU/Linux' {
  linux /boot/vmlinuz-6.12.118+deb13-amd64 root=UUID=fixture ro net.ifnames=0 biosdevname=0 quiet
  initrd /boot/initrd.img-6.12.118+deb13-amd64
}
submenu 'Advanced options for Debian GNU/Linux' {
  menuentry 'Debian GNU/Linux, with Linux 6.12.117+deb13-amd64' {
    linux /boot/vmlinuz-6.12.117+deb13-amd64 root=UUID=fixture ro
    initrd /boot/initrd.img-6.12.117+deb13-amd64
  }
}
### END /etc/grub.d/10_linux ###
### BEGIN /etc/grub.d/30_uefi-firmware ###
if [ "$grub_platform" = "efi" ]; then
	fwsetup --is-supported
	if [ "$?" = 0 ]; then
		menuentry 'UEFI Firmware Settings' $menuentry_id_option 'uefi-firmware' {
			fwsetup
		}
	fi
fi
### END /etc/grub.d/30_uefi-firmware ###
### BEGIN /etc/grub.d/41_custom ###
if [ -f  ${config_directory}/custom.cfg ]; then
  source ${config_directory}/custom.cfg
elif [ -z "${config_directory}" -a -f  $prefix/custom.cfg ]; then
  source $prefix/custom.cfg
fi
### END /etc/grub.d/41_custom ###
GRUB
  eval "fixture_$(declare -f cleanup_old_kernel_candidates)"
  cleanup_old_kernel_candidates() { fixture_cleanup_old_kernel_candidates "$boot" "$root/modules"; }
  grub-script-check() { [[ "$1" == "$boot/grub/grub.cfg" ]]; }
  grub-editenv() { [[ "$1" == "$boot/grub/grubenv" && "$2" == list ]]; cat "$1"; }
  uname() { [[ "$1" == -r ]]; echo 6.12.118+deb13-amd64; }
  dpkg() {
    if [[ "$1" == --audit ]]; then return 0; fi
    [[ "$1" == --compare-versions && "$3" == gt ]] || fail "unexpected dpkg arguments: $*"
    [[ "$2" > "$4" ]]
  }
  apt-get() { fail 'unexpected APT call for an empty or unsafe kernel selection'; }
  dpkg-query() {
    case "$1:${3:-}" in
      -W:grub-pc) echo installed ;;
      -W:linux-image-\*)
        printf 'ii linux-image-%s\n' "${installed_releases[@]}"
        printf 'ii linux-image-amd64\nrc linux-image-6.12.1-amd64\n' ;;
      *) [[ "$1" == -L ]] || fail "unexpected dpkg-query arguments: $*"
         printf '/boot/vmlinuz-%s\n' "${2#linux-image-}" ;;
    esac
  }
  for release in 6.12.{116,117,118}+deb13-amd64; do
    mkdir -p "$root/modules/$release/kernel"
    echo image >"$boot/vmlinuz-$release"
    echo initrd >"$boot/initrd.img-$release"
  done
  touch "$root/etc/default/grub.d/cloud.cfg"
  installed_releases=(6.12.118+deb13-amd64)
  cleanup_old_kernels
  [[ "$CLEANUP_RESULT" == '无需清理（只有当前内核）' ]] || fail "$CLEANUP_RESULT"
  installed_releases=(6.12.{117,118}+deb13-amd64)
  cleanup_old_kernels
  [[ "$CLEANUP_RESULT" == '跳过（无法可靠确认当前、默认或备用内核：/etc/default/grub.d 下有额外配置）' ]] || fail "$CLEANUP_RESULT"
  rm "$root/etc/default/grub.d/cloud.cfg"
  cleanup_old_kernels
  [[ "$CLEANUP_RESULT" == '无需清理（仅保留当前、默认与备用内核）' ]] || fail "$CLEANUP_RESULT"
  installed_releases=(6.12.{116,117,118}+deb13-amd64)
  [[ "$(cleanup_old_kernel_candidates)" == linux-image-6.12.116+deb13-amd64 ]] || fail 'wrong oldest kernel'

  cp "$root/etc/default/grub" "$root/trixie-defaults"
  sed '/^GRUB_DISTRIBUTOR=/d' "$root/trixie-defaults" >"$root/etc/default/grub"
  printf '%s\n' '  GRUB_DISTRIBUTOR=`lsb_release -i -s 2> /dev/null || echo Debian`  ' >>"$root/etc/default/grub"
  [[ "$(cleanup_old_kernel_candidates)" == linux-image-6.12.116+deb13-amd64 ]] || fail 'stock Bookworm distributor was rejected'
  sed -i 's/lsb_release -i -s/echo custom/' "$root/etc/default/grub"
  cleanup_old_kernels
  [[ "$CLEANUP_RESULT" == '跳过（无法可靠确认当前、默认或备用内核：/etc/default/grub 不是标准写法）' ]] || fail 'accepted a custom GRUB distributor'

  sed '/^GRUB_DISTRIBUTOR=/d' "$root/trixie-defaults" >"$root/defaults-without-distributor"
  distributor='GRUB_DISTRIBUTOR="$(. /etc/os-release && echo ${NAME})"'
  { cat "$root/defaults-without-distributor"; printf '  %s  \n' "$distributor"; } >"$root/etc/default/grub"
  [[ "$(cleanup_old_kernel_candidates)" == linux-image-6.12.116+deb13-amd64 ]] || fail 'cloud image GRUB distributor was rejected'
  for variant in "$distributor; true" 'GRUB_DISTRIBUTOR="$(. /etc/os-release && printf ${NAME})"'; do
    { cat "$root/defaults-without-distributor"; printf '%s\n' "$variant"; } >"$root/etc/default/grub"
    cleanup_old_kernels
    [[ "$CLEANUP_RESULT" == '跳过（无法可靠确认当前、默认或备用内核：/etc/default/grub 不是标准写法）' ]] ||
      fail "accepted GRUB distributor variant: $variant"
  done
  cp "$root/trixie-defaults" "$root/etc/default/grub"

  cp "$boot/grub/grub.cfg" "$root/grub.cfg.orig"
  sed -i 's|/30_uefi-firmware |/30_unknown |g' "$boot/grub/grub.cfg"
  cleanup_old_kernels
  [[ "$CLEANUP_RESULT" == '跳过（无法可靠确认当前、默认或备用内核：grub.cfg 不是标准布局）' ]] || fail 'accepted a menuentry in a foreign stanza'
  {
    sed -n '/^### BEGIN .*\/30_uefi-firmware/,/^### END .*\/30_uefi-firmware/p' "$root/grub.cfg.orig"
    cat "$root/grub.cfg.orig"
  } >"$boot/grub/grub.cfg"
  if cleanup_old_kernel_candidates; then fail 'accepted firmware entry before 10_linux'; fi

  expect_unsafe_grub() {
    local scenario=$1 edit=$2
    sed "$edit" "$root/grub.cfg.orig" >"$boot/grub/grub.cfg"
    cleanup_old_kernels
    [[ "$CLEANUP_RESULT" == '跳过（无法可靠确认当前、默认或备用内核：grub.cfg 不是标准布局）' ]] || fail "accepted $scenario"
  }
  expect_unsafe_grub 'firmware submenu' "/UEFI Firmware Settings/s/menuentry/submenu/"
  expect_unsafe_grub 'empty 10_linux' '/^### BEGIN .*\/10_linux ###$/,/^### END .*\/10_linux ###$/ { /^### /!d; }'
  expect_unsafe_grub 'missing firmware END before another section' '/^### END .*\/30_uefi-firmware ###$/d'
  expect_unsafe_grub 'missing firmware END at EOF' '/^### END .*\/30_uefi-firmware ###$/,$d'
  expect_unsafe_grub 'mismatched firmware END' 's|^### END /etc/grub\.d/30_uefi-firmware ###$|### END /etc/grub.d/30_other ###|'
  expect_unsafe_grub 'two firmware entries' "/menuentry 'UEFI Firmware Settings'/i\\    menuentry 'UEFI Firmware Settings' { fwsetup; }"
  for directive in linux linux16 linuxefi initrd initrd16 initrdefi; do
    expect_unsafe_grub "$directive in firmware" "/^[[:space:]]*fwsetup$/i\\    $directive /boot/fixture"
  done
  expect_unsafe_grub 'different firmware title' 's/UEFI Firmware Settings/Custom Firmware Settings/'
  expect_unsafe_grub 'wrong firmware directory marker' '/30_uefi-firmware/s/grub\.d/grubXd/'
  expect_unsafe_grub 'missing 10_linux END' '/^### END .*\/10_linux ###$/d'
  sed -n '/^### BEGIN .*\/30_uefi-firmware/,/^### END .*\/30_uefi-firmware/p' "$root/grub.cfg.orig" >"$root/firmware-stanza"
  expect_unsafe_grub 'two complete firmware sections' "\$r $root/firmware-stanza"
TEST
)

(
  uname() { [[ "$1" == -r ]]; echo 6.12.1-amd64; }
  cleanup_grub_kernel() { [[ "$2" == 6.12.1-amd64 ]]; echo 6.12.2-amd64; }
  dpkg() { [[ "$1" == --compare-versions ]]; [[ "$2" > "$4" ]]; }
  dpkg-query() {
    case "$1" in
      -W) printf 'ii linux-image-%s-amd64\n' 6.12.0 6.12.1 6.12.2 6.12.3 ;;
      -L) printf '/boot/vmlinuz-%s\n' "${2#linux-image-}" ;;
      *) return 1 ;;
    esac
  }
  for release in 6.12.{0,1,2,3}-amd64; do
    mkdir -p "$test_dir/boot" "$test_dir/modules/$release/kernel"
    echo image >"$test_dir/boot/vmlinuz-$release"
    echo initrd >"$test_dir/boot/initrd.img-$release"
  done
  [[ "$(cleanup_old_kernel_candidates "$test_dir/boot" "$test_dir/modules")" == linux-image-6.12.0-amd64 ]]
  cleanup_grub_kernel() { CLEANUP_KERNEL_REASON='unknown boot setup'; return 1; }
  if cleanup_old_kernel_candidates "$test_dir/boot" "$test_dir/modules"; then fail 'accepted unknown boot setup'; fi
  [[ "$CLEANUP_KERNEL_REASON" == 'unknown boot setup' ]]
)

(
  dpkg-query() {
    case "$1:${*: -1}" in
      -W:missing) return 1 ;;
      -W:essential) echo 'installed|yes|' ;;
      -W:protected) echo 'installed||yes' ;;
      -W:unpacked) echo 'unpacked||' ;;
      -W:*) echo 'installed||' ;;
      -L:missing-files) return 1 ;;
      -L:admin) echo /usr/sbin/fixture ;;
      -L:service) echo /usr/lib/systemd ;;
      -L:libaio1) printf '/usr/lib/libaio.so.1\n' ;;
      -L:postgresql-common) printf '/usr/share/postgresql-common\n' ;;
      -L:python-fixture) printf '/etc/fixture.conf\n/var/lib/fixture\n/root/fixture\n/home/fixture\n' ;;
      --control-list:libaio1) printf 'md5sums\ntriggers\n' ;;
      --control-list:python-fixture) printf 'md5sums\nprerm\n' ;;
      *) fail "unexpected dpkg-query arguments: $*" ;;
    esac
  }
  cleanup_autoremove_safe libaio1 || fail "$CLEANUP_BLOCK_REASON"
  cleanup_autoremove_safe python-fixture || fail "$CLEANUP_BLOCK_REASON"
  expect_protected() {
    if cleanup_autoremove_safe "$1"; then fail "could remove $1"; fi
    [[ "$CLEANUP_BLOCK_REASON" == "$2" ]] || fail "$1: $CLEANUP_BLOCK_REASON"
  }
  expect_protected missing '无法读取包信息'
  expect_protected missing-files '无法读取包信息'
  for package in essential protected unpacked; do expect_protected "$package" 'Essential/Protected 包'; done
  for package in ifupdown2:amd64 network-manager cloud-guest-utils cloud-initramfs-fixture; do
    expect_protected "$package" '属于受保护类别'
  done
  for package in zstd busybox-static dracut-core postgresql-15 tzdata shim-signed; do
    expect_protected "$package" '属于受保护类别'
  done
  if ! cleanup_autoremove_safe postgresql-common; then
    [[ "$CLEANUP_BLOCK_REASON" != '属于受保护类别' ]] || fail 'postgresql-common was blocked by name'
  fi
  for package in admin service; do expect_protected "$package" '会向启动、内核模块、服务或系统管理目录安装文件'; done
)

for scenario in yes no all-protected partial collateral incomplete changed; do
  (
    trace="$test_dir/$scenario"
    previews="$test_dir/$scenario-previews"
    : >"$trace"
    : >"$previews"
    case "$scenario" in
      all-protected) proposed=(linux-image-6.12.1-amd64 openssh-server); allowed=() ;;
      partial|collateral|incomplete) proposed=(libaio1 ifupdown2 python-fixture); allowed=(libaio1 python-fixture) ;;
      *) proposed=(libaio1); allowed=(libaio1) ;;
    esac
    apt-get() {
      local -a plan_packages
      case "$1 ${2:-}" in
        '-s autoremove') plan_packages=("${proposed[@]}") ;;
        '-s -o')
          [[ "$3 $4 $5" == 'APT::Get::AutomaticRemove=false remove --' ]] || fail 'remove simulation must disable automatic removal'
          [[ "${*:6}" == "${allowed[*]}" && ${#allowed[@]} -gt 0 ]] || fail 'simulated the wrong subset'
          printf 'remove\n' >>"$previews"
          plan_packages=("${@:6}")
          case "$scenario" in
            partial) plan_packages=(python-fixture libaio1) ;;
            collateral) plan_packages+=(ifupdown2) ;;
            incomplete) plan_packages=(libaio1) ;;
            changed) if grep -Fxq prompt "$trace"; then printf 'Inst unexpected (1)\n'; fi ;;
          esac ;;
        *) fail "unexpected apt arguments: $*" ;;
      esac
      printf 'Remv %s [1]\n' "${plan_packages[@]}"
      printf '0 upgraded, 0 newly installed, %s to remove and 0 not upgraded.\n' "${#plan_packages[@]}"
    }
    apt-mark() { [[ "$1" == showauto ]]; printf '%s\n' "${allowed[@]}"; }
    dpkg-query() {
      case "$1:${2:-}" in
        -W:-f=*) printf 'installed||' ;;
        -W:--) printf '%s\t1\n' "${@:3}" ;;
        -L:--) printf '/usr/lib/libfixture.so\n' ;;
        *) return 1 ;;
      esac
    }
    dpkg() {
      if [[ "$1" == --audit ]]; then return 0; fi
      [[ "$1" == --remove && "$2" == -- && "${*:3}" == "${allowed[*]}" && ${#allowed[@]} -gt 0 ]] || fail 'unsafe dpkg operation'
      echo removed >>"$trace"
    }
    ask_yes_no() { [[ "$2" == false ]] || fail 'package removal must default to N'; echo prompt >>"$trace"; [[ "$scenario" != no ]]; }
    cleanup_orphan_packages >"$test_dir/preview"
    for package in "${proposed[@]}"; do grep -Fxq "Remv $package [1]" "$test_dir/preview"; done
    case "$scenario" in
      yes) [[ "$CLEANUP_RESULT" == '已清理 1 个' && $(wc -l <"$previews") == 2 ]]; grep -Fxq removed "$trace" ;;
      no) [[ "$CLEANUP_RESULT" == 用户跳过 && $(wc -l <"$previews") == 1 ]]; [[ "$(cat "$trace")" == prompt ]] ;;
      all-protected) [[ "$CLEANUP_RESULT" == '跳过（全部 2 个候选都受保护）' && ! -s "$trace" ]] ;;
      partial)
        [[ "$CLEANUP_RESULT" == '已清理 2 个，受保护跳过 1 个' ]]; grep -Fxq removed "$trace"
        sed -n '/^以下包受保护，本次不删除：/,$p' "$test_dir/preview"
        grep -Fxq '  - ifupdown2（属于受保护类别）' "$test_dir/preview"
        grep -Fxq '将删除 2 个无用软件包：' "$test_dir/preview"
        grep -Fxq '提示：APT 看不到包管理器之外的程序（/usr/local、自建 venv 等）；若它们还在用上面的旧库或旧 Python，请选「否」' "$test_dir/preview"
        printf '%s\n' "$CLEANUP_RESULT" ;;
      collateral|incomplete) [[ "$CLEANUP_RESULT" == '跳过（只删除未受保护的包时，APT 计划会连带其他包）' && ! -s "$trace" ]] ;;
      changed) [[ "$CLEANUP_RESULT" == 失败* && "$(cat "$trace")" == prompt ]] ;;
    esac
  )
done

# Redirect the terminal probe in run_system_cleanup for both sets of tests.
(
  sed -n "
    /^run_system_cleanup() {$/,/^}$/ {
      s|/dev/tty|\"\$fixture/tty\"|
      p
    }
  " "$repo/debian-init.sh" >"$test_dir/cleanup-functions"
  # shellcheck disable=SC1091
  source "$test_dir/cleanup-functions"
  cleanup_certificates() { CLEANUP_RESULT=测试跳过; }
  trace="$test_dir/atop-trace"
  output="$test_dir/atop-output"
  VERSION_ID=13
  root_free_kib() { echo 2097152; }
  df() { printf 'header\n/dev/test 4194304 2097152 2097152 50%% /\n'; }
  swapon() { :; }
  journalctl() { :; }
  systemd-tmpfiles() { :; }
  cleanup_orphan_packages() { CLEANUP_RESULT=测试跳过; }
  cleanup_old_kernels() { CLEANUP_RESULT=测试跳过; }
  systemctl() { [[ "$1 $2" == 'is-active atop.service' ]] || fail "unexpected systemctl call: $*"; echo failed; return 3; }
  dpkg-query() {
    [[ "$# $1 $3" == '3 -W atop' ]] || fail "unexpected dpkg-query call: $*"
    case "$2" in
      "-f=\${db:Status-Abbrev}")
        [[ "$scenario" != absent ]] || { echo 'atop not found' >&2; return 1; }
        printf 'ii ' ;;
      --)
        if [[ "$scenario" == version && -s "$trace" ]]; then printf 'atop\t2\n'; else printf 'atop\t1\n'; fi ;;
      *) fail "unexpected dpkg-query call: $*" ;;
    esac
  }
  apt-get() {
    if [[ "$1" == clean ]]; then return 0; fi
    [[ "$# $1 $2 $3 $4 $5 $6" == '6 -s -o APT::Get::AutomaticRemove=false remove -- atop' ]] || fail "unexpected APT call: $*"
    printf 'Remv atop [1]\n'
    if [[ "$scenario" == collateral || ( "$scenario" == plan && -s "$trace" ) ]]; then
      printf 'Remv other [1]\n0 upgraded, 0 newly installed, 2 to remove and 0 not upgraded.\n'
    else
      printf '0 upgraded, 0 newly installed, 1 to remove and 0 not upgraded.\n'
    fi
  }
  dpkg() {
    if [[ "$1" == --audit ]]; then
      if [[ "$scenario" == audit ]]; then echo 'unfinished package'; fi
      return 0
    fi
    [[ "$# $1 $2 $3" == '3 --purge -- atop' ]] || fail "unexpected dpkg call: $*"
    echo purge >>"$trace"
    [[ "$scenario" != failure ]]
  }
  read_tty() {
    [[ "$1" == '卸载 atop（连同它的配置和 /var/log/atop 日志）？ [y/n] ' ]] || fail "unexpected prompt: $1"
    echo prompt >>"$trace"
    printf '%s\n' "$1"
    if [[ "$scenario" == no ]]; then printf -v "$2" n; else printf -v "$2" y; fi
  }

  rm() {
    [[ "$4" == "$fixture/atop" ]] || fail "unexpected log path: $4"
    if [[ "$scenario" == rm-failure ]]; then return 1; fi
    command rm "$@"
  }
  for scenario in no-tty absent audit no collateral plan version failure rm-failure yes symlink; do
    fixture="$test_dir/atop-$scenario"
    ATOP_LOG_DIR="$fixture/atop"
    mkdir "$fixture"
    : >"$trace"
    if [[ "$scenario" == no-tty ]]; then
      run_system_cleanup >"$output"
      grep -Fq 'atop：跳过（无交互终端）' "$output"
      grep -Fq '证书：跳过（无交互终端）' "$output"
      [[ ! -s "$trace" ]]
      continue
    fi
    touch "$fixture/tty"
    if [[ "$scenario" == symlink ]]; then
      mkdir "$fixture/keep"
      touch "$fixture/keep/log"
      ln -s "$fixture/keep" "$fixture/atop"
    else
      mkdir "$fixture/atop"
      touch "$fixture/atop/log"
    fi
    if [[ "$scenario" == yes ]]; then
      run_system_cleanup >"$output"
      grep -Fxq '检测到 atop（商家镜像常见预装）：atop.service 状态 failed' "$output"
      grep -Eq '^(│|\|) atop：已卸载 +(│|\|)$' "$output"
      [[ "$(cat "$trace")" == $'prompt\npurge' && ! -e "$fixture/atop" ]]
      grep -F atop "$output"
      continue
    fi
    cleanup_atop >"$output" 2>&1
    case "$scenario" in
      audit) [[ "$CLEANUP_RESULT" == '跳过（dpkg 状态异常）' && ! -s "$trace" ]] ;;
      rm-failure)
        [[ "$CLEANUP_RESULT" == 已卸载 && "$(cat "$trace")" == $'prompt\npurge' ]]
        grep -Fq "无法删除 $ATOP_LOG_DIR，请手动检查。" "$output" ;;
      absent) [[ "$CLEANUP_RESULT" == 未安装 && ! -s "$output" && ! -s "$trace" ]] ;;
      no) [[ "$CLEANUP_RESULT" == 用户跳过 && "$(cat "$trace")" == prompt ]] ;;
      collateral)
        [[ "$CLEANUP_RESULT" == '跳过（卸载 atop 会连带其他软件包）' && ! -s "$trace" ]]
        grep -Fxq 'Remv other [1]' "$output"
        grep -Fxq '0 upgraded, 0 newly installed, 2 to remove and 0 not upgraded.' "$output" ;;
      plan|version) [[ "$CLEANUP_RESULT" == '跳过（删除计划或包版本已变化）' && "$(cat "$trace")" == prompt ]] ;;
      failure) [[ "$CLEANUP_RESULT" == '失败（包管理器返回错误）' && "$(cat "$trace")" == $'prompt\npurge' ]] ;;
      symlink) [[ "$CLEANUP_RESULT" == 已卸载 && -L "$fixture/atop" && -f "$fixture/keep/log" ]] ;;
    esac
    [[ -f "$fixture/atop/log" ]] || fail "atop log unexpectedly removed: $scenario"
  done
)

# Exercise certificate cleanup with temporary keys, real dates and both SAN and CN names.
(
  # shellcheck disable=SC1091
  source "$test_dir/cleanup-functions"
  CLEANUP_RESULT=''
  CERT_SCAN_ROOT="$test_dir/ssl"
  CERT_REF_DIRS=("$test_dir/etc" "$test_dir/local" "$CERT_SCAN_ROOT")
  mkdir -p "${CERT_REF_DIRS[@]}" "$test_dir/ca"
  cd "$test_dir/ca"
  dpkg-query() {
    [[ "$1 $2" == '-S --' ]] || fail "unexpected package lookup: $*"
    [[ "$3" == "$CERT_SCAN_ROOT/managed" || "$3" == "$CERT_SCAN_ROOT/managed.pem" ]]
  }
  read_tty() {
    printf '%s\n' "$1"
    IFS= read -r "${2?}" || fail "unexpected prompt: $1"
    if [[ "$1" == 删除这* && "$swap_target" == true ]]; then
      mv "$a" "$test_dir/original"
      ln -s "$test_dir/original" "$a"
    fi
  }
  swap_target=false
  cert_out="$test_dir/cert-output"
  a="$CERT_SCAN_ROOT/a.example.com"
  b="$CERT_SCAN_ROOT/b.example.com"
  c="$CERT_SCAN_ROOT/c.example.com"
  loose="$CERT_SCAN_ROOT/loose.pem"
  PATH=/nonexistent cleanup_certificates
  [[ "$CLEANUP_RESULT" == '跳过（缺少 openssl，无法读取证书）' ]]
  cleanup_certificates
  [[ "$CLEANUP_RESULT" == 没有找到证书 ]]

  mkdir -p "$a" "$b" "$c/nested" "$CERT_SCAN_ROOT"/{empty,certs,private,managed}
  openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out "$a/privkey.pem"
  openssl req -new -key "$a/privkey.pem" -subj /CN=a.example.com -out expired.csr
  start=$(date -u -d '90 days ago' +%Y%m%d%H%M%SZ)
  end=$(date -u -d '7 days ago' +%Y%m%d%H%M%SZ)
  if grep -Fq -- '-not_after' <<<"$(openssl x509 -help 2>&1)"; then
    openssl x509 -req -in expired.csr -signkey "$a/privkey.pem" -not_before "$start" -not_after "$end" -out "$a/fullchain.pem"
  else
    openssl req -new -x509 -key "$a/privkey.pem" -subj /CN=ca.example.com -days 365 -out ca.pem
    touch index
    echo 01 >serial
    cat >ca.conf <<'CA'
[ca]
default_ca = fixture
[fixture]
certificate = ca.pem
database = index
new_certs_dir = .
serial = serial
default_md = sha256
policy = names
[names]
commonName = supplied
CA
    openssl ca -batch -notext -config ca.conf -keyfile "$a/privkey.pem" -in expired.csr \
      -startdate "$start" -enddate "$end" -out "$a/fullchain.pem"
  fi
  openssl req -new -x509 -key "$a/privkey.pem" -days 20 -subj /CN=fallback.example.com \
    -addext 'subjectAltName=DNS:b.example.com,DNS:other.example.com' -out "$b/fullchain.pem"
  openssl req -new -x509 -key "$a/privkey.pem" -days 90 -subj /CN=c.example.com -out "$c/nested/early.pem"
  openssl req -new -x509 -key "$a/privkey.pem" -days 365 -subj /CN=loose.example.com -out "$loose"
  cp "$loose" "$c/late.pem"
  cat "$loose" >>"$a/fullchain.pem"
  openssl x509 -noout -enddate -in "$b/fullchain.pem"
  openssl x509 -noout -ext subjectAltName -in "$b/fullchain.pem"
  openssl x509 -noout -subject -nameopt RFC2253 -in "$b/fullchain.pem"

  openssl req -new -x509 -key "$a/privkey.pem" -days 90 -subj /CN=fallback.example.com \
    -addext 'subjectAltName=URI:https://example.org/DNS:fake,DNS:real.example.com' -out uri.pem
  declare -A details=()
  cleanup_certificate_info uri.pem details
  [[ "${details[domain]}" == real.example.com ]] || fail 'matched DNS inside a URI'

  # Record the actual order across command substitutions and simulate a clock jump.
  (
    clock_trace="$test_dir/clock-trace"
    fake_end='notAfter=@4000000'
    openssl() {
      case "$3" in
        -enddate) printf '%s' "$fake_end" ;;
        -ext) echo DNS:real.example.com ;;
        -checkend)
          echo "$4" >>"$clock_trace"
          [[ "$4" == 0 && "$expired" == false ]] ;;
        *) fail "unexpected openssl arguments: $*" ;;
      esac
    }
    date() {
      if [[ "$2" == +%s ]]; then
        echo now >>"$clock_trace"
        echo "$fake_now"
      else
        command date "$@"
      fi
    }
    expired=false
    for fake_now in 1407999 4000001; do
      : >"$clock_trace"
      cleanup_certificate_info uri.pem details
      [[ "$(cat "$clock_trace")" == $'0\n2592000\nnow' ]]
      if [[ "$fake_now" == 1407999 ]]; then
        [[ "${details[status]}" == '30 天后到期' ]]
      else
        [[ "${details[status]}" == '1 天后到期' ]]
      fi
    done
    expired=true
    fake_now=3900000
    : >"$clock_trace"
    cleanup_certificate_info uri.pem details
    [[ "$(cat "$clock_trace")" == $'0\nnow' && "${details[status]}" == '已过期 0 天' ]]
    for fake_end in '' 'notAfter=' '@4000000'; do
      cleanup_certificate_info uri.pem details
      [[ "${details[date]}" == 未知 && "${details[status]}" == 无法读取 ]]
    done
  )

  for dir in certs private managed; do cp "$loose" "$CERT_SCAN_ROOT/$dir/cert.pem"; done
  cp "$loose" "$CERT_SCAN_ROOT/managed.pem"
  cp "$loose" "$CERT_SCAN_ROOT/empty/oversized"
  truncate -s 1048577 "$CERT_SCAN_ROOT/empty/oversized"
  ln -s "$a" "$CERT_SCAN_ROOT/link"
  ln -s "$loose" "$CERT_SCAN_ROOT/empty/link.pem"
  printf 'ssl_certificate %s/fullchain.pem;\n' "$b" >"$test_dir/etc/web.conf"
  printf '%s2/x\n' "$a" >"$test_dir/local/similar"
  printf '%s/aXexample.com/x\n' "$CERT_SCAN_ROOT" >"$test_dir/local/regex-lookalike"
  printf '%s/fullchain.pem\n' "$a" >"$a/self.conf"

  UI_WIDTH=256
  cleanup_certificates <<<'' >"$cert_out"
  [[ "$CLEANUP_RESULT" == '未删除（共 4 项）' && -f "$a/privkey.pem" && -f "$loose" ]]
  grep -Fq '证书（共 4 项）' "$cert_out"
  grep -F " [1] $a  a.example.com  到期 " "$cert_out" | grep -F '已过期 7 天' >/dev/null
  grep -F " [2] $b  b.example.com  到期 " "$cert_out" | grep -F "20 天后到期（仍被 $test_dir/etc/web.conf 引用，删除后相关服务会出问题）" >/dev/null
  grep -F " [3] $c  c.example.com  到期 " "$cert_out" | grep -F '有效（含 2 张证书）' >/dev/null
  grep -F " [4] $loose  loose.example.com  到期 " "$cert_out" | grep -F '有效' >/dev/null
  [[ $(grep -c '仍被' "$cert_out") == 1 ]]
  printf '"%s";\n' "$b" >"$test_dir/local/second.conf"
  [[ "$(cleanup_certificate_references "$b")" == "（仍被 $test_dir/etc/web.conf 等 2 个引用，删除后相关服务会出问题）" ]]
  unlink "$test_dir/local/second.conf"
  if grep -Fq $'\033' "$cert_out"; then fail 'color escaped into redirected output'; fi
  (
    eval "fixture_$(declare -f ui_use_target)"
    ui_set_palette C_TTY true
    ui_use_target() { fixture_ui_use_target tty; }
    cleanup_certificates <<<'' >"$cert_out"
    grep -Fq $'\033[31m已过期 7 天\033[0m' "$cert_out"
    grep -Fq $'\033[33m20 天后到期\033[0m' "$cert_out"

    CERT_SCAN_ROOT="$test_dir/mixed"
    mkdir -p "$CERT_SCAN_ROOT/mixed" "$CERT_SCAN_ROOT/damaged"
    cp "$a/fullchain.pem" "$CERT_SCAN_ROOT/mixed/expired.pem"
    printf '%s\n' '-----BEGIN CERTIFICATE-----' invalid >"$CERT_SCAN_ROOT/mixed/bad.pem"
    cp "$CERT_SCAN_ROOT/mixed/bad.pem" "$CERT_SCAN_ROOT/damaged/one.pem"
    cp "$CERT_SCAN_ROOT/mixed/bad.pem" "$CERT_SCAN_ROOT/damaged/two.pem"
    cleanup_certificates <<<'' >"$cert_out"
    expiry_day="${end:0:4}-${end:4:2}-${end:6:2}"
    grep -Fq "到期 $expiry_day  ${C_RED}已过期 7 天${C_RESET}（另有 1 个文件无法读取）" "$cert_out"
    grep -Fq "到期 未知  ${C_YELLOW}无法读取${C_RESET} " "$cert_out"
    grep -F "$CERT_SCAN_ROOT/" "$cert_out"
    cp "$loose" "$CERT_SCAN_ROOT/mixed/later.pem"
    cleanup_certificates <<<'' >"$cert_out"
    grep -Fq "${C_RED}已过期 7 天${C_RESET}（含 2 张证书）（另有 1 个文件无法读取）" "$cert_out"

    # The 68-column interior leaves four or eight columns for the status.
    UI_WIDTH=72
    prefix="[1] /etc/ssl/$(ui_repeat a 47)"
    cleanup_certificate_line "${prefix}aaaa" 无法读取 '（含 2 张证书）' "$C_YELLOW" >"$cert_out"
    mapfile -t wrapped <"$cert_out"
    [[ "${wrapped[0]}" == *"${C_YELLOW}无法${C_RESET}"* ]]
    [[ "${wrapped[1]}" == "${C_CYAN}${UI_V}${C_RESET}   ${C_YELLOW}读取${C_RESET}（含 2 张证书）"* ]]
    cat "$cert_out"
    cleanup_certificate_line "$prefix" 无法读取 '（含 2 张证书）' "$C_YELLOW" >"$cert_out"
    mapfile -t wrapped <"$cert_out"
    [[ "${wrapped[0]}" == *"${C_YELLOW}无法读取${C_RESET}"* ]]
    [[ "${wrapped[1]}" == "${C_CYAN}${UI_V}${C_RESET}   （含 2 张证书）"* && "${wrapped[1]}" != *"$C_YELLOW"* ]]
    cat "$cert_out"
  )
  cleanup_certificates <<<$'0\n5\n1 1\nx\n2\nn' >"$cert_out" 2>&1
  [[ $(grep -c '请输入 1～4 之间的编号' "$cert_out") == 4 ]]
  [[ "$CLEANUP_RESULT" == 用户跳过 && -f "$b/fullchain.pem" ]]
  swap_target=true
  cleanup_certificates <<<$'1\ny' >"$cert_out" 2>&1
  [[ "$CLEANUP_RESULT" == '已删除 0 项，跳过 1 项' && -L "$a" && -f "$a/privkey.pem" ]]
  grep -Fq "$a 已变化，跳过。" "$cert_out"
  unlink "$a"
  mv "$test_dir/original" "$a"
  swap_target=false

  VERSION_ID=13
  root_free_kib() { echo 2097152; }
  df() { printf 'header\n/dev/test 4194304 2097152 2097152 50%% /\n'; }
  swapon() { :; }
  apt-get() { [[ "$1" == clean ]]; }
  journalctl() { :; }
  systemd-tmpfiles() { :; }
  cleanup_orphan_packages() { CLEANUP_RESULT=测试跳过; }
  cleanup_old_kernels() { CLEANUP_RESULT=测试跳过; }
  cleanup_atop() { CLEANUP_RESULT=测试跳过; }
  fixture="$test_dir/interactive"
  mkdir "$fixture"
  touch "$fixture/tty"
  UI_WIDTH=72
  run_system_cleanup <<<$'  1 4  \ny' >"$cert_out"
  [[ ! -e "$a" && ! -e "$loose" && -f "$b/fullchain.pem" && -f "$c/late.pem" ]]
  grep -Fq '删除这 2 项（目录连同里面的全部文件，无法恢复）？ [y/n]' "$cert_out"
  grep -Fq '证书：已删除 2 项' "$cert_out"
  sed -n '/证书（共 4 项）/,$p' "$cert_out"

  CERT_SCAN_ROOT="$test_dir/broken"
  mkdir "$CERT_SCAN_ROOT"
  printf '%s\n' '-----BEGIN CERTIFICATE-----' invalid >"$CERT_SCAN_ROOT/broken.pem"
  (
    rm() { return 1; }
    cleanup_certificates <<<$'1\ny' >"$cert_out" 2>&1
    [[ "$CLEANUP_RESULT" == '已删除 0 项，失败 1 项' && -f "$CERT_SCAN_ROOT/broken.pem" ]]
    grep -Fq "删除 $CERT_SCAN_ROOT/broken.pem 失败。" "$cert_out"
  )
  cleanup_certificates <<<$'1\ny' >"$cert_out"
  grep -Fq '到期 未知  无法读取' "$cert_out"
  [[ "$CLEANUP_RESULT" == '已删除 1 项' && ! -e "$CERT_SCAN_ROOT/broken.pem" ]]
)

sed "s|^readonly BACKUP_ROOT=.*|readonly BACKUP_ROOT='$test_dir/exit-backups'|" "$repo/debian-init.sh" >"$test_dir/exit-installer"
for scenario in empty previous nonempty; do
  status=0
  bash -s "$test_dir" "$scenario" <<'TEST' || status=$?
  source "$1/exit-installer"
  BACKUP_DIR="$BACKUP_ROOT/current"
  mkdir -p "$BACKUP_DIR"
  case "$2" in
    previous) touch "$BACKUP_ROOT/previous" ;;
    nonempty) touch "$BACKUP_DIR/config" ;;
  esac
  exit 4
TEST
  [[ "$status" == 4 ]] || fail 'EXIT cleanup changed the exit status'
  case "$scenario" in
    empty) [[ ! -e "$test_dir/exit-backups" ]] ;;
    previous) [[ ! -e "$test_dir/exit-backups/current" && -f "$test_dir/exit-backups/previous" ]] ;;
    nonempty) [[ -f "$test_dir/exit-backups/current/config" ]] ;;
  esac
done

[[ "$(format_mib 0)" == '0 MiB' ]]
[[ "$(format_mib -5)" == '0 MiB' ]]
[[ "$(format_mib 1)" == '<1 MiB' ]]
[[ "$(format_mib 511)" == '<1 MiB' ]]
[[ "$(format_mib 512)" == '1 MiB' ]]
[[ "$(format_mib 1048063)" == '1023 MiB' ]]
[[ "$(format_mib 1048064)" == '1.0 GiB' ]]
[[ "$(format_mib 1048576)" == '1.0 GiB' ]]
[[ "$(format_mib 1310720)" == '1.3 GiB' ]]
[[ "$(format_mib 1099511627776)" == '1048576.0 GiB' ]]

(
  trace="$test_dir/automatic"
  cleanup_preflight() { VERSION_ID=13; }
  preflight() { fail 'cleanup reached installer preflight'; }
  root_free_kib() {
    if [[ -s "$trace" ]]; then
      if grep -Fq '系统清理报告' "$test_dir/report"; then fail 'reported before reading free space'; fi
      [[ "$after_cleanup" != unreadable ]] || return 1
      echo "$after_cleanup"
    else
      echo 665600
    fi
  }
  df() { printf 'header\n/dev/test 5138022 4000000 665600 90%% /\n'; }
  apt-get() { [[ "$1" == clean ]]; echo apt >>"$trace"; }
  journalctl() { [[ "$1" == --vacuum-size=50M ]]; echo journal >>"$trace"; return 1; }
  TMP_DIR="$test_dir/tmp"
  BACKUP_DIR="$test_dir/backup"
  mkdir -p "$TMP_DIR" "$BACKUP_DIR"
  systemd-tmpfiles() {
    [[ "$1" == --clean && "$2" == --prefix=/tmp && "$3" == --prefix=/var/tmp ]]
    local arg
    for arg in "$TMP_DIR" "$BACKUP_DIR" /tmp/smartdns /tmp/sing-box /tmp/fail2ban /var/tmp/smartdns /var/tmp/sing-box /var/tmp/fail2ban; do
      printf '%s\n' "$@" | grep -Fxq -- "--exclude-prefix=$arg" || fail "missing cleanup exclusion: $arg"
    done
    echo tmpfiles >>"$trace"
  }
  swapon() { [[ "$1" == --show=NAME,SIZE && "$2" == --bytes ]]; printf 'NAME SIZE\n/swapfile-vps-init 536866816\n'; }
  swapoff() { fail 'cleanup called swapoff'; }
  : >"$trace"
  # Set optional operations aside in this reporting fixture, even when
  # the developer launches it from an interactive terminal.
  cleanup_orphan_packages() { CLEANUP_RESULT='测试跳过'; }
  cleanup_old_kernels() { CLEANUP_RESULT='测试跳过'; }
  cleanup_atop() { CLEANUP_RESULT='测试跳过'; }
  cleanup_certificates() { CLEANUP_RESULT='测试跳过'; }
  after_cleanup=1048577
  main --cleanup-only >"$test_dir/report"
  [[ "$(cat "$trace")" == $'apt\njournal\ntmpfiles' ]]
  grep -Fq '系统清理报告' "$test_dir/report"
  for line in '系统：Debian 13' '清理前可用：650 MiB' '清理后可用：1.0 GiB' \
    '实际增加可用空间：374 MiB' '安装所需 2GiB 空间：FAIL，还需释放 1\.0 GiB' \
    'APT 缓存：完成' 'Journal：失败' '临时文件：完成' '无用软件包：' '旧内核：' 'Swap：未修改'; do
    grep -Eq "^(│|\|) $line.*(│|\|)$" "$test_dir/report" || fail "missing cleanup report row: $line"
  done
  for after_cleanup in 665600 663552 2097152; do
    : >"$trace"
    run_system_cleanup >"$test_dir/report"
    case "$after_cleanup" in
      665600) grep -Eq '^(│|\|) 实际增加可用空间：0 MiB +(│|\|)$' "$test_dir/report" ;;
      663552) grep -Fq '实际增加可用空间：约 0（清理期间有其他写入）' "$test_dir/report" ;;
      2097152) grep -Fq '安装所需 2GiB 空间：PASS' "$test_dir/report" ;;
    esac
  done
  : >"$trace"
  after_cleanup=unreadable
  run_system_cleanup >"$test_dir/report" 2>&1
  grep -Eq '^(│|\|) 清理后可用：读取失败 +(│|\|)$' "$test_dir/report"
  if grep -Eq '实际增加可用空间|安装所需 2GiB 空间' "$test_dir/report"; then
    fail 'unavailable disk figures appeared in report'
  fi
  awk '/^(╰|\+)/ { bottom=NR }
       /\[WARN\] 无法读取清理后的根分区空间。/ { warning=NR }
       END { exit !(bottom && warning > bottom) }' "$test_dir/report" || fail 'missing warning after cleanup frame'
)

(
  apt-get() { return 1; }
  journalctl() { return 1; }
  systemd-tmpfiles() { return 1; }
  run_safe_cleanup 2>"$test_dir/warning"
  [[ "$SAFE_CLEANUP_APT" == 失败 && "$SAFE_CLEANUP_JOURNAL" == 失败 && "$SAFE_CLEANUP_TMPFILES" == 失败 ]]
  grep -Fq '安全清理未全部完成' "$test_dir/warning"
  PRESERVE_SSH=true NETWORK_REQUEST=auto
  ssh_listener_addresses() { :; }
  fail2ban_package_installed() { return 1; }
  ufw() { echo unavailable; }
  smartdns() { echo fixture; }
  sing-box() { echo fixture; }
  print_report >"$test_dir/init-report" 2>/dev/null
  grep -Fq "安全清理      : $SAFE_CLEANUP_RESULT" "$test_dir/init-report"
  grep -Eq '^(│|\|) 重启后可运行 \[7\] 清理旧内核和无用包 +(│|\|)$' "$test_dir/init-report"
)

# A leftover network-stack state file from older versions is removed (with a backup); a symlink,
# a directory or a missing file is left alone.
sed "s|^readonly LEGACY_NETWORK_STACK_STATE=.*|readonly LEGACY_NETWORK_STACK_STATE='$test_dir/state/network-stack'|" "$repo/debian-init.sh" >"$test_dir/installer"
bash -Eeuo pipefail -s "$test_dir" <<'TEST'
source "$1/installer"
trap - EXIT ERR HUP INT TERM
BACKUP_DIR="$1/backups"
mkdir -p "$BACKUP_DIR" "$(dirname "$LEGACY_NETWORK_STACK_STATE")"
remove_legacy_network_stack_state
printf 'dual\n' >"$LEGACY_NETWORK_STACK_STATE"
remove_legacy_network_stack_state 2>"$BACKUP_DIR/log"
[[ ! -e "$LEGACY_NETWORK_STACK_STATE" ]]
[[ "$(cat "$BACKUP_DIR/files$LEGACY_NETWORK_STACK_STATE")" == dual ]]
[[ -d "$(dirname "$LEGACY_NETWORK_STACK_STATE")" ]]
printf 'keep\n' >"$BACKUP_DIR/elsewhere"
ln -s "$BACKUP_DIR/elsewhere" "$LEGACY_NETWORK_STACK_STATE"
remove_legacy_network_stack_state
[[ -L "$LEGACY_NETWORK_STACK_STATE" && "$(cat "$BACKUP_DIR/elsewhere")" == keep ]]
rm -f "$LEGACY_NETWORK_STACK_STATE"
mkdir "$LEGACY_NETWORK_STACK_STATE"
remove_legacy_network_stack_state
[[ -d "$LEGACY_NETWORK_STACK_STATE" ]]
# A file that cannot be made mutable or backed up is only reported: the run (and its report) goes on.
rmdir "$LEGACY_NETWORK_STACK_STATE"
printf 'dual\n' >"$LEGACY_NETWORK_STACK_STATE"
lsattr() { echo '----i---------e------- x'; }
chattr() { return 1; }
make_mutable() { echo 'make_mutable must not be used' >&2; return 1; }
remove_legacy_network_stack_state 2>"$BACKUP_DIR/warn"
[[ -f "$LEGACY_NETWORK_STACK_STATE" ]]
grep -Fq '保留' "$BACKUP_DIR/warn"
unset -f lsattr chattr
BACKUP_DIR=/dev/null/none
remove_legacy_network_stack_state 2>"$1/warn2"
[[ -f "$LEGACY_NETWORK_STACK_STATE" ]]
grep -Fq '无法备份' "$1/warn2"
echo report-still-printed >"$1/report"
TEST

if [[ "$(uname -s)" == Linux ]] && command -v script >/dev/null; then
  for mode in quick custom exit smartdns singbox fail2ban cleanup update; do
    case "$mode" in
      quick) input=$'1\n' ;;
      custom) input=$'2\n' ;;
      exit) input=$'0\n' ;;
      smartdns) input=$'6\n1\n' ;;
      singbox) input=$'6\n2\n' ;;
      fail2ban) input=$'6\n3\n' ;;
      update) input=$'6\n4\n' ;;
      cleanup) input=$'7\n' ;;
    esac
    printf '%s' "$input" | script -qec "bash -c 'source \"$repo/debian-init.sh\"; select_install_mode; echo selected=\$INSTALL_MODE'" /dev/null >"$test_dir/menu" ||
      { cat "$test_dir/menu"; fail "menu mode $mode failed"; }
    sed $'s/\033\\[[0-9;]*[A-Za-z]//g' "$test_dir/menu" >"$test_dir/menu.plain"
    grep -Fq '7. 系统清理' "$test_dir/menu.plain" || fail 'cleanup menu label missing'
    grep -Fq '6. 组件安装/更新（SmartDNS / sing-box / Fail2ban / 系统）' "$test_dir/menu.plain" || fail 'component menu label missing'
    if [[ "$mode" == smartdns || "$mode" == singbox || "$mode" == fail2ban || "$mode" == update ]]; then
      grep -Fq '4. 仅更新系统' "$test_dir/menu.plain" || fail 'update submenu label missing'
      grep -Fq '2. 安装/升级 sing-box' "$test_dir/menu.plain" || fail 'sing-box submenu label missing'
    fi
    if [[ "$mode" == exit ]]; then
      if grep -Fq 'selected=' "$test_dir/menu.plain"; then fail 'exit continued to dispatch'; fi
    else
      grep -Fq "selected=$mode" "$test_dir/menu.plain" || { cat "$test_dir/menu"; fail "unexpected dispatch for $mode"; }
    fi
  done
fi
echo 'PASS: Cleanup dispatch, disk accounting, optional removals and kernel protection'
