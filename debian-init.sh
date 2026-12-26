#!/usr/bin/env bash

set -Eeuo pipefail
IFS=$'\n\t'
umask 077

export PATH='/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin'
export DEBIAN_FRONTEND=noninteractive
export APT_LISTCHANGES_FRONTEND=none
export LC_ALL=C

readonly SCRIPT_VERSION='0.3.1'
readonly DEFAULT_SSH_PORT='53651'
readonly APT_WAIT_MAX="${VPS_INIT_APT_WAIT:-1800}"
readonly LOCK_FILE='/run/lock/vps-init.lock'
readonly BACKUP_ROOT='/root/vps-init-backups'
readonly SSH_MAIN='/etc/ssh/sshd_config'
readonly SSH_DIR='/etc/ssh/sshd_config.d'
readonly SSH_DROPIN='/etc/ssh/sshd_config.d/00-vps-init.conf'
readonly AUTHORIZED_KEYS='/root/.ssh/authorized_keys'
readonly UFW_DEFAULT='/etc/default/ufw'
readonly UFW_RULES='/etc/ufw/user.rules'
readonly UFW_RULES6='/etc/ufw/user6.rules'
readonly NETWORK_SYSCTL='/etc/sysctl.d/99-vps-init-network.conf'
readonly IPV4_POLICY_HELPER='/usr/local/libexec/vps-init-ipv4-only'
readonly IPV4_POLICY_SERVICE='/etc/systemd/system/vps-init-ipv4-only.service'
readonly IPV4_POLICY_TIMER='/etc/systemd/system/vps-init-ipv4-only.timer'
readonly IPV4_POLICY_IFUP='/etc/network/if-pre-up.d/vps-init-ipv4-only'
readonly -a IPV4_POLICY_FILES=("$IPV4_POLICY_HELPER" "$IPV4_POLICY_SERVICE" "$IPV4_POLICY_TIMER" "$IPV4_POLICY_IFUP")
readonly TCP_SYSCTL='/etc/sysctl.d/99-vps-init-tcp.conf'
readonly PRINTK_SYSCTL='/etc/sysctl.d/99-vps-init-printk.conf'
readonly BBR_MODULES='/etc/modules-load.d/vps-init-bbr.conf'
readonly TRUSTED_KEYS_STATE='/var/lib/404-tool/trusted-key-fingerprints'
readonly LEGACY_TRUSTED_KEYS_STATE='/var/lib/404-vps-tools/trusted-key-fingerprints'
readonly LEGACY_NETWORK_STACK_STATE='/var/lib/404-vps-tools/network-stack'
readonly SECURITY_APT_CONF='/etc/apt/apt.conf.d/zzzz-404-security'
AUTO_SECURITY=true
BOOT_REPORT='未检查'
declare -a AUDIT_FINDINGS=()
HARDENING_KEY_DELETED=false
HARDENING_MAIL_PURGED=false
AUDIT_SESSION_KEY=''
AUDIT_APT_SOURCES=''
readonly SMARTDNS_CONF='/etc/smartdns/smartdns.conf'
readonly SMARTDNS_CACHE='/var/cache/smartdns/smartdns.cache'
readonly SMARTDNS_APT_PIN='/etc/apt/preferences.d/vps-init-smartdns'
readonly SMARTDNS_RELEASE='Release48.4'
readonly SMARTDNS_VERSION='1.2026.08.05-0921'
readonly SMARTDNS_DEB_VERSION='2026.08.05-0921'
FAIL2BAN_DIR='/etc/fail2ban'
readonly SAGER_KEY_FINGERPRINT='2C317FBD5D886B4E89BAE8DA6D9152172A2B2F0C'
readonly SINGBOX_CONFIG='/etc/sing-box/config.json'
readonly SINGBOX_DROPIN_DIR='/etc/systemd/system/sing-box.service.d'
readonly SINGBOX_DROPIN='/etc/systemd/system/sing-box.service.d/10-vps-init-config-gate.conf'
readonly SINGBOX_MANAGED_MARKER='/var/lib/vps-init/sing-box-managed'
readonly POLICY_RC_D='/usr/sbin/policy-rc.d'
readonly POLICY_RC_D_BACKUP='/usr/sbin/policy-rc.d.404-vps-backup'
readonly POLICY_RC_D_MARK='# 404-tool: temporary sing-box service restart block'
readonly CF_TOOL='/usr/local/sbin/vps-init-cloudflare-8443'
readonly CF_SERVICE='/etc/systemd/system/vps-init-cloudflare-8443.service'
readonly CF_TIMER='/etc/systemd/system/vps-init-cloudflare-8443.timer'
readonly SWAPFILE='/swapfile-vps-init'
readonly SWAP_FSTAB='/etc/fstab'
readonly SWAP_RESERVE_KIB=$((1024 * 1024))
readonly MIN_ROOT_FREE_KIB=$((2 * 1024 * 1024))
readonly LEGACY_NETWORK_UNIT='/etc/systemd/system/404-network-stack.service'
readonly LEGACY_NETWORK_HELPER='/usr/local/libexec/404-network-stack'
readonly LEGACY_IPV6_SYSCTL='/etc/sysctl.d/99-disable-ipv6.conf'
readonly FALLBACK_DNS='1.1.1.1'
readonly DNS_PROBE_HOST='deb.debian.org'
# Second line of the network sysctl file written when the user chooses to restore IPv6.
readonly AUTO_RESTORE_MARK='# IPv6 restored by Auto: overrides unmanaged disable_ipv6 settings'

CURRENT_STEP='启动'
LOCK_HELD=false
TMP_DIR=''
BACKUP_DIR=''
SSH_PORT="$DEFAULT_SSH_PORT"
KEEP_SSH_22=true
DO_FULL_UPGRADE=true
SSH_PORT_SET=false
KEEP_SSH_22_SET=false
PRESERVE_SSH=false
declare -a SSH_TEMP_HOLDS=()
declare -a UPDATE_TEMP_HOLDS=()
CONFIG_CONFIRMED=false
SWAP_CHOICE_COLLECTED=false
SWAP_CONFIRMED_MIB=0
SSH_LISTENERS_CONFIRMED=false
SSH_CONFIRMED_LISTENERS=''
REUSED_KEY_FINGERPRINTS=''
DELETE_KEY_FINGERPRINTS=''
SELECTED_KEYS_SHA256=''
SELECTED_SESSION_KEY=''
declare -a DELETE_KEY_LABELS=()
SSH_KEYS_TX=false
SSH_KEY_DIR_STATE=''
BASE_ONLY=false
INSTALL_MODE=''
CLI_DIRECT_MODE=false
declare -a PROTOCOL_BENCHMARK_ARGS=()
declare -a DOMAIN_CHECK_ARGS=()
PB_TMP_DIR=''
PB_NEXT_ACTION=''
PB_CHILD_PID=''
PB_FORWARDED_SIGNAL=''
PB_INTERACTIVE_MODE=false
DC_TMP_DIR=''
DC_NEXT_ACTION=''
DC_PARSE_ERROR=''
declare -a DC_PARSED_DOMAINS=()
declare -a PB_MISSING_PKGS=()
declare -a PB_HISTORY_PEERS=()
declare -a PB_HISTORY_COUNTS=()
declare -a PB_HISTORY_LATEST=()
SINGBOX_RUNTIME_MASK=false
NETWORK_REQUEST='auto'
NETWORK_REQUEST_SET=false
NETWORK_STACK='unknown'
SAFE_CLEANUP_RESULT='未执行'
IPV6_BOOT_STATE='unknown'
IPV6_RESTORE_CHOICE=''
IPV6_BOOT_RESULT=''
IPV6_RESTORED=false
IPV6_WRITTEN_UNVERIFIED=false
IPV6_FORCE_IPV4=false
IPV6_PROBE_RESULT=''
IPV6_PREPROBE_UNREACHABLE=false
IPV6_UNREACHABLE=false
IPV6_OLD_ALL=''
SING_BOX_VERSION=''
PUBKEY_ARGUMENT=''
PUBKEY_FILE=''
PUBLIC_KEY=''
REUSE_PUBLIC_KEY=false
CF8443_MODE='auto' # auto = fresh install off; existing managed install preserved
CONTAINER_KIND='none'
SSH_TX=false
SSH_RELOAD_ATTEMPTED=false
DNS_TX=false
UFW_TX=false
FAIL2BAN_TX=false
FAIL2BAN_SERVICE_CHANGED=false
FAIL2BAN_RUNTIME_MASK=false
FAIL2BAN_OLD_ACTIVE=false
FAIL2BAN_OLD_ENABLED=false
FAIL2BAN_PROBE_JAIL=''
FAIL2BAN_PROBE_IP=''
UFW_OLD_ACTIVE=false
SMARTDNS_OLD_ACTIVE=false
SMARTDNS_OLD_ENABLED=false
SMARTDNS_DID_INSTALL=false
SMARTDNS_TRANSPORT='unknown'
RESOLVED_OLD_ACTIVE=false
RESOLVED_OLD_ENABLED=false
SINGBOX_WAS_INSTALLED=false
SINGBOX_CONFIG_PREEXISTED=false
SINGBOX_WAS_MANAGED=false
SINGBOX_CHECK_OUTPUT=''
SINGBOX_CHECK_BIN=''
SINGBOX_CHECK_CWD='/'
SINGBOX_CHECK_REASON=''
SINGBOX_CHECK_ARGS=()
POLICY_RC_D_ACTIVE=false
SWAP_RECOMMENDED_MIB=0
SWAP_REUSE_FILE=false
SWAPFILE_SNAPSHOT=''
PERSIST_RESOLV_IMMUTABLE=false
RESOLV_WRITTEN_SHA=''
EARLY_DNS_FIXED=false
EARLY_DNS_BACKUP=''
IPV6_OLD_DEFAULT=''
declare -A IPV6_OLD_INTERFACES=()
NETWORK_POLICY_CHANGED=false
IPV4_TIMER_WAS_ENABLED=false
IPV4_TIMER_WAS_ACTIVE=false
IPV4_POLICY_STATUS='未核验'
LEGACY_NETWORK_CHANGED=false
LEGACY_NETWORK_WAS_ACTIVE=false
LEGACY_NETWORK_WAS_ENABLED=false

# Files whose i/a attributes were temporarily cleared. Values are original lsattr flags.
declare -A ORIGINAL_ATTRS=()
declare -a IPV6_PROBE_CHANGED=()
declare -a IPV6_BOOT_LINES=()
declare -a FAIL2BAN_MANAGED_FILES=(
  jail.d/00-vps-init-defaults.local
  jail.d/vps-init-sshd.local
  filter.d/vps-init-sing-box-reality.conf
  jail.d/vps-init-sing-box-reality.local
)

C_OUT_RESET='' C_OUT_BOLD='' C_OUT_DIM='' C_OUT_RED='' C_OUT_GREEN='' C_OUT_YELLOW='' C_OUT_CYAN=''
C_ERR_RESET='' C_ERR_BOLD='' C_ERR_DIM='' C_ERR_RED='' C_ERR_GREEN='' C_ERR_YELLOW='' C_ERR_CYAN=''
C_TTY_RESET='' C_TTY_BOLD='' C_TTY_DIM='' C_TTY_RED='' C_TTY_GREEN='' C_TTY_YELLOW='' C_TTY_CYAN=''
C_RESET='' C_BOLD='' C_DIM='' C_RED='' C_GREEN='' C_YELLOW='' C_CYAN=''
UI_TARGET='out'
UI_TL='╭' UI_TR='╮' UI_BL='╰' UI_BR='╯' UI_V='│' UI_H='─' UI_ML='├' UI_MR='┤'
UI_WIDTH=72

ui_set_palette() {
  local prefix=$1 enabled=$2
  if [[ "$enabled" == true ]]; then
    printf -v "${prefix}_RESET" '%s' $'\033[0m'
    printf -v "${prefix}_BOLD" '%s' $'\033[1m'
    printf -v "${prefix}_DIM" '%s' $'\033[2m'
    printf -v "${prefix}_RED" '%s' $'\033[31m'
    printf -v "${prefix}_GREEN" '%s' $'\033[32m'
    printf -v "${prefix}_YELLOW" '%s' $'\033[33m'
    printf -v "${prefix}_CYAN" '%s' $'\033[36m'
  else
    printf -v "${prefix}_RESET" '%s' ''
    printf -v "${prefix}_BOLD" '%s' ''
    printf -v "${prefix}_DIM" '%s' ''
    printf -v "${prefix}_RED" '%s' ''
    printf -v "${prefix}_GREEN" '%s' ''
    printf -v "${prefix}_YELLOW" '%s' ''
    printf -v "${prefix}_CYAN" '%s' ''
  fi
}

ui_use_target() {
  local target=${1:-out}
  UI_TARGET=$target
  case "$target" in
    out)
      if [[ -t 1 && -n "$C_OUT_RESET" ]]; then
        C_RESET=$C_OUT_RESET C_BOLD=$C_OUT_BOLD C_DIM=$C_OUT_DIM
        C_RED=$C_OUT_RED C_GREEN=$C_OUT_GREEN C_YELLOW=$C_OUT_YELLOW C_CYAN=$C_OUT_CYAN
      else
        C_RESET='' C_BOLD='' C_DIM='' C_RED='' C_GREEN='' C_YELLOW='' C_CYAN=''
      fi ;;
    err)
      if [[ -t 2 && -n "$C_ERR_RESET" ]]; then
        C_RESET=$C_ERR_RESET C_BOLD=$C_ERR_BOLD C_DIM=$C_ERR_DIM
        C_RED=$C_ERR_RED C_GREEN=$C_ERR_GREEN C_YELLOW=$C_ERR_YELLOW C_CYAN=$C_ERR_CYAN
      else
        C_RESET='' C_BOLD='' C_DIM='' C_RED='' C_GREEN='' C_YELLOW='' C_CYAN=''
      fi ;;
    tty)
      C_RESET=$C_TTY_RESET C_BOLD=$C_TTY_BOLD C_DIM=$C_TTY_DIM
      C_RED=$C_TTY_RED C_GREEN=$C_TTY_GREEN C_YELLOW=$C_TTY_YELLOW C_CYAN=$C_TTY_CYAN ;;
  esac
}

ui_init() {
  local color_allowed=false out_color=false err_color=false tty_color=false
  local size='' cols=''
  if [[ -z "${NO_COLOR+x}" && "${TERM:-}" != dumb ]]; then
    color_allowed=true
  fi
  if [[ "$color_allowed" == true ]]; then
    if [[ -t 1 ]]; then out_color=true; fi
    if [[ -t 2 ]]; then err_color=true; fi
    if [[ -w /dev/tty ]] && ( exec 3>>/dev/tty && [[ -t 3 ]] ) 2>/dev/null; then
      tty_color=true
    fi
  fi
  ui_set_palette C_OUT "$out_color"
  ui_set_palette C_ERR "$err_color"
  ui_set_palette C_TTY "$tty_color"
  ui_use_target out

  if [[ "${TERM:-}" == linux ]]; then
    UI_TL='+' UI_TR='+' UI_BL='+' UI_BR='+'
    UI_V='|' UI_H='-' UI_ML='+' UI_MR='+'
  else
    UI_TL='╭' UI_TR='╮' UI_BL='╰' UI_BR='╯'
    UI_V='│' UI_H='─' UI_ML='├' UI_MR='┤'
  fi

  UI_WIDTH=72
  if [[ -r /dev/tty ]]; then
    size=$({ stty size </dev/tty; } 2>/dev/null || true)
  fi
  if [[ "$size" =~ ^[0-9]+[[:space:]]+([0-9]+)$ ]]; then
    cols=${BASH_REMATCH[1]}
    if (( cols > 0 && cols < 72 )); then
      UI_WIDTH=$cols
    fi
  fi
}

ui_tty_writable() {
  ( : >>/dev/tty ) 2>/dev/null
}

ui_repeat() {
  local char=$1 count=$2 out=''
  (( count > 0 )) || return 0
  printf -v out '%*s' "$count" ''
  printf '%s' "${out// /$char}"
}

ui_display_width() {
  local width
  width=$(LC_ALL=C.UTF-8 wc -L <<<"$1")
  printf '%s' "${width//[[:space:]]/}"
}

ui_box_top() {
  local title=${1:-} b_color=$C_CYAN t_color=$C_BOLD r_color=$C_RESET
  local tw fill
  if [[ "$UI_TARGET" == out && ! -t 1 ]]; then b_color='' t_color='' r_color=''; fi
  if [[ -z "$title" ]]; then
    fill=$((UI_WIDTH - 2))
    printf '%s%s%s%s%s\n' "$b_color" "$UI_TL" "$(ui_repeat "$UI_H" "$fill")" "$UI_TR" "$r_color"
    return 0
  fi
  tw=$(ui_display_width "$title")
  fill=$((UI_WIDTH - tw - 5))
  if (( fill >= 1 )); then
    printf '%s%s%s%s %s%s%s %s%s%s%s\n' \
      "$b_color" "$UI_TL" "$UI_H" "$r_color" \
      "$t_color" "$title" "$r_color" \
      "$b_color" "$(ui_repeat "$UI_H" "$fill")" "$UI_TR" "$r_color"
  else
    printf '%s%s%s%s %s%s%s\n' \
      "$b_color" "$UI_TL" "$UI_H" "$r_color" \
      "$t_color" "$title" "$r_color"
  fi
}

declare -A UI_CHAR_WIDTH_CACHE=()
UI_CHAR_WIDTH=1
declare -a UI_WRAP_SEGS=() UI_WRAP_WIDTHS=()

# Display width of one character into UI_CHAR_WIDTH. Printable ASCII is 1; anything else is
# measured once with wc -L and cached, so wrapping never spawns a process per character.
# Callers must already run under a UTF-8 LC_ALL (see ui_wrap_text).
ui_char_width() {
  local ch=$1 code=0 w
  printf -v code '%d' "'$ch" 2>/dev/null || code=0
  if (( code >= 32 && code <= 126 )); then
    UI_CHAR_WIDTH=1
    return 0
  fi
  if [[ -z "${UI_CHAR_WIDTH_CACHE[$ch]+x}" ]]; then
    w=$(LC_ALL=C.UTF-8 wc -L <<<"$ch")
    UI_CHAR_WIDTH_CACHE[$ch]=${w//[[:space:]]/}
  fi
  UI_CHAR_WIDTH=${UI_CHAR_WIDTH_CACHE[$ch]}
}

# Split plain text into segments no wider than $2 display columns (UI_WRAP_SEGS, with each segment's
# width in UI_WRAP_WIDTHS). Break after a space or Chinese punctuation found in the latter half of a
# segment, else hard-break; no character is dropped. Continuation segments are indented by the
# original leading spaces + 2 (capped at half the inner width so progress is always possible).
ui_wrap_text() {
  local text=$1 inner=$2
  local LC_ALL=C.UTF-8
  local punct='，。；、：' lead cont indent n=${#text} i j k start=0 avail cum brk seg first=true
  local -a ch=() cw=()
  UI_WRAP_SEGS=() UI_WRAP_WIDTHS=()
  lead=${text%%[! ]*}
  cont=$(( ${#lead} + 2 ))
  if (( cont > inner / 2 )); then cont=$(( inner / 2 )); fi
  printf -v indent '%*s' "$cont" ''
  for (( i = 0; i < n; i++ )); do
    ch[i]=${text:i:1}
    ui_char_width "${ch[i]}"
    cw[i]=$UI_CHAR_WIDTH
  done
  while (( start < n )); do
    if [[ "$first" == true ]]; then avail=$inner; else avail=$(( inner - cont )); fi
    cum=0 j=$start brk=-1
    while (( j < n && cum + cw[j] <= avail )); do
      cum=$(( cum + cw[j] ))
      if (( cum * 2 > avail )) && [[ "${ch[j]}" == ' ' || "$punct" == *"${ch[j]}"* ]]; then brk=$j; fi
      j=$(( j + 1 ))
    done
    if (( j == start )); then
      j=$(( start + 1 ))  # a character wider than the box still makes progress
      cum=${cw[start]}
    elif (( j < n && brk >= 0 )); then
      j=$(( brk + 1 ))
      cum=0
      for (( k = start; k < j; k++ )); do cum=$(( cum + cw[k] )); done
    fi
    seg=''
    for (( k = start; k < j; k++ )); do seg+=${ch[k]}; done
    if [[ "$first" == true ]]; then
      UI_WRAP_SEGS+=("$seg")
      UI_WRAP_WIDTHS+=("$cum")
    else
      UI_WRAP_SEGS+=("${indent}${seg}")
      UI_WRAP_WIDTHS+=("$(( cont + cum ))")
    fi
    first=false
    start=$j
  done
}

# Internal: $1 plain text, $2 rendered text (used only when the line fits), $3 optional whole-line color.
ui_box_emit() {
  local plain=$1 rendered=$2 color=$3 b_color=$C_CYAN r_color=$C_RESET
  local w inner pad i text
  if [[ "$UI_TARGET" == out && ! -t 1 ]]; then
    b_color='' r_color='' rendered=$plain color=''
  fi
  w=$(ui_display_width "$plain")
  inner=$((UI_WIDTH - 4))
  if (( w <= inner )); then
    if [[ -n "$color" ]]; then rendered="${color}${plain}${r_color}"; fi
    pad=$((inner - w))
    printf '%s%s%s %s%s %s%s%s\n' \
      "$b_color" "$UI_V" "$r_color" \
      "$rendered" "$(ui_repeat ' ' "$pad")" \
      "$b_color" "$UI_V" "$r_color"
    return 0
  fi
  ui_wrap_text "$plain" "$inner"
  for i in "${!UI_WRAP_SEGS[@]}"; do
    text=${UI_WRAP_SEGS[i]}
    if [[ -n "$color" ]]; then text="${color}${text}${r_color}"; fi
    pad=$((inner - UI_WRAP_WIDTHS[i]))
    printf '%s%s%s %s%s %s%s%s\n' \
      "$b_color" "$UI_V" "$r_color" \
      "$text" "$(ui_repeat ' ' "$pad")" \
      "$b_color" "$UI_V" "$r_color"
  done
}

# ui_box_line <plain> [rendered]: rendered may color part of the line; a wrapped line is uncolored.
ui_box_line() {
  ui_box_emit "$1" "${2-$1}" ''
}

# ui_box_line_color <color> <text>: color the whole line, every wrapped segment included.
ui_box_line_color() {
  ui_box_emit "$2" "$2" "$1"
}

ui_box_sep() {
  local b_color=$C_CYAN r_color=$C_RESET fill=$((UI_WIDTH - 2))
  if [[ "$UI_TARGET" == out && ! -t 1 ]]; then b_color='' r_color=''; fi
  printf '%s%s%s%s%s\n' "$b_color" "$UI_ML" "$(ui_repeat "$UI_H" "$fill")" "$UI_MR" "$r_color"
}

ui_box_bottom() {
  local b_color=$C_CYAN r_color=$C_RESET fill=$((UI_WIDTH - 2))
  if [[ "$UI_TARGET" == out && ! -t 1 ]]; then b_color='' r_color=''; fi
  printf '%s%s%s%s%s\n' "$b_color" "$UI_BL" "$(ui_repeat "$UI_H" "$fill")" "$UI_BR" "$r_color"
}

ui_menu_item() {
  local num=$1 label=$2 color=${3:-${C_BOLD}${C_GREEN}}
  ui_box_line "${num}. ${label}" "${color}${num}.${C_RESET} ${label}"
}

ui_box_kv() {
  local key=$1 val=$2 warn_flag=${3:-false}
  local plain="${key}${val}"
  if [[ "$warn_flag" == true && -n "$C_YELLOW" ]]; then
    ui_box_line "$plain" "${key}${C_YELLOW}${val}${C_RESET}"
  else
    ui_box_line "$plain"
  fi
}

ui_init

log() {
  if [[ -t 1 && -n "$C_OUT_CYAN" ]]; then
    printf '%s[INFO]%s %s\n' "$C_OUT_CYAN" "$C_OUT_RESET" "$*"
  else
    printf '[INFO] %s\n' "$*"
  fi
}

warn() {
  if [[ -t 2 && -n "$C_ERR_YELLOW" ]]; then
    printf '%s[WARN]%s %s\n' "$C_ERR_YELLOW" "$C_ERR_RESET" "$*" >&2
  else
    printf '[WARN] %s\n' "$*" >&2
  fi
}

usage() {
  cat <<'EOF'
用法：
  bash debian-init.sh
  bash debian-init.sh [选项]

交互菜单：1 快速初始化、2 自定义初始化、3 域名检测、4 Google 地区检测、5 双机协议测速、6 组件安装/更新（SmartDNS / sing-box / Fail2ban / 系统）、7 清理、8 安全加固、9 重装为官方 Debian 13（会清空整机）、0 退出。
选项 9 只能从菜单进入：仅 KVM + amd64（BIOS 或 UEFI，UEFI 需关闭 Secure Boot），保留当前 IPv4/IPv6 和 root 公钥，两次确认后下载校验官方安装器并重启。
选项 6 → 2 安装或升级 sing-box，配置通过检查后才重启；完整初始化只安装 sing-box，不创建节点。

默认流程：
  - Debian 12/13 amd64/arm64
  - 开始前收集 SSH、网络、公钥、安全确认和 Swap，显示摘要并统一确认
  - 快速/自定义安装默认 apt update 和 full-upgrade -y；--skip-upgrade 可跳过升级
  - SSH 公钥提示可直接回车，查看指纹并确认复用已有公钥
  - 低内存且无合适 Swap 时才询问是否创建推荐 Swap
  - 快速安装默认只监听 SSH 53651，可改选 22 或自定义单端口
  - Auto 探测当前 IPv6 连通性，只得出 ipv4 或 dual，永远不主动禁用 IPv6
  - Auto 在确认前用 systemd-sysctl 计算重启后 IPv6 是否被关闭；可写入脚本自己的覆盖文件恢复，或保留并按 ipv4 处理
  - 仅显式选择 ipv4 才持久禁用 IPv6，dual 则显式启用
  - SmartDNS 仅监听 127.0.0.1:53（UDP+TCP）；优先 DoH（H2），失败自动回退 UDP/TCP 53
  - /etc/resolv.conf 使用 127.0.0.1，备用 1.1.1.1，SmartDNS 异常时系统仍可解析
  - 443/tcp + 443/udp 默认开放
  - Cloudflare 8443 默认不启用，使用 --cloudflare-8443 显式启用

选项：
  --pubkey "KEY"             预先提供 SSH 公钥，跳过复用询问
  --pubkey-file FILE         从文件读取 SSH 公钥，跳过复用询问
  --ssh-port PORT            指定 SSH 端口并跳过端口菜单（默认 53651）
  --keep-22                  兼容旧部署，为非 22 的 SSH 端口保留 22 备用
  --close-22                 仅使用所选 SSH 端口（快速安装默认）
  --preserve-ssh             保留现有 SSH 监听、认证及 UFW，跳过公钥和端口配置
  --full-upgrade             执行 full-upgrade（默认）
  --skip-upgrade             仅 apt update，不执行 full-upgrade
  --sing-box-version VER     指定 sing-box 版本；初始化中已安装版本不会被重跑升级
  --network-stack MODE       auto、ipv4、dual（默认 auto），显式参数跳过网络菜单
                             ipv4 持久禁用各接口 IPv6，保留原始网络配置
  --cloudflare-8443          启用 Cloudflare-only 8443/tcp + 每日刷新
  --no-cloudflare-8443       删除本脚本管理的 Cloudflare 8443 规则/定时器
  --base-only                只完成系统更新和基础工具安装
  --smartdns-only            仅安装/更新 SmartDNS 并验证系统 DNS
  --sing-box-only            安装/升级 sing-box（等同菜单 6 → 2）
  --fail2ban-only            仅安装/更新 Fail2ban 并验证 Jail
  --cleanup-only             系统清理，删除软件包和旧内核需分别确认
  --update-only              仅系统更新，保留 sing-box/SmartDNS hold，不安装初始化工具
  --audit                    只读体检，完整报告输出到终端，不创建备份、锁或临时文件
  --protocol-benchmark ...   运行双机协议测速并透传后续全部参数（如 --server、--history、--help）
  --domain-check ...         运行域名检测（未安装时自动下载校验）并透传后续全部参数（如 --file、--help、--version）
  --version                  显示版本并退出
  --help                     显示帮助
EOF
}

# read_tty <prompt> <var> [warn]: a prompt ending in ' [y/n] ', or any prompt with the third
# argument warn, is shown entirely in bold yellow when the terminal allows color.
read_tty() {
  local prompt=$1 var=$2 style=${3:-}
  [[ "$CONFIG_CONFIRMED" == false ]] || die "执行阶段出现未预收集的交互：$prompt"
  { : </dev/tty && : >>/dev/tty; } 2>/dev/null || die '需要交互输入，但当前没有可用 /dev/tty。'
  if [[ -n "$C_TTY_BOLD" ]]; then
    if [[ "$prompt" == *' [Y/n] ' ]]; then
      printf '%s%s%s [%sY%s/n] ' "$C_TTY_BOLD" "${prompt%' [Y/n] '}" "$C_TTY_RESET" "${C_TTY_BOLD}${C_TTY_CYAN}" "$C_TTY_RESET" >/dev/tty
    elif [[ "$prompt" == *' [y/n] ' || "$style" == warn ]]; then
      printf '%s%s%s' "${C_TTY_BOLD}${C_TTY_YELLOW}" "$prompt" "$C_TTY_RESET" >/dev/tty
    else
      printf '%s%s%s' "$C_TTY_BOLD" "$prompt" "$C_TTY_RESET" >/dev/tty
    fi
  else
    printf '%s' "$prompt" >/dev/tty
  fi
  IFS= read -r "${var?}" </dev/tty || die '读取交互输入失败。'
}

# Answers are compared without surrounding blanks. default=true: [Y/n], an empty answer means yes.
# default=false: [y/n] without a default; an empty or any other answer asks again. EOF or a
# missing /dev/tty still dies inside read_tty.
ask_yes_no() {
  local prompt=$1 default=$2 answer=''
  while true; do
    if [[ "$default" == true ]]; then
      read_tty "$prompt [Y/n] " answer
    else
      read_tty "$prompt [y/n] " answer
    fi
    answer=${answer#"${answer%%[![:space:]]*}"}
    answer=${answer%"${answer##*[![:space:]]}"}
    if [[ "$default" == true ]]; then answer=${answer:-Y}; fi
    case "${answer,,}" in
      y|yes) return 0 ;;
      n|no) return 1 ;;
    esac
    if [[ "$default" == true ]]; then
      printf '请输入 y 或 n。\n' >/dev/tty
    else
      printf '请输入 y 确认，或 n 跳过/取消（Ctrl+C 退出）\n' >/dev/tty
    fi
  done
}

restore_attrs() {
  local path flags
  for path in "${!ORIGINAL_ATTRS[@]}"; do
    [[ -e "$path" || -L "$path" ]] || continue
    if [[ "$path" == /etc/resolv.conf && "$PERSIST_RESOLV_IMMUTABLE" == true && "$DNS_TX" == false ]]; then
      continue
    fi
    flags=${ORIGINAL_ATTRS[$path]}
    command -v chattr >/dev/null 2>&1 || continue
    chattr -i -a -- "$path" 2>/dev/null || true
    if [[ "$flags" == *i* ]]; then chattr +i -- "$path" 2>/dev/null || true; fi
    if [[ "$flags" == *a* ]]; then chattr +a -- "$path" 2>/dev/null || true; fi
  done
}

reject_symlink() {
  local path=$1
  [[ ! -L "$path" ]] || die "$path 不能是符号链接。"
}

# Create a missing directory (and missing parents) as 0755 despite the 077 umask.
# Existing directories are left exactly as they are.
ensure_dir() {
  local dir=$1 parent
  [[ ! -d "$dir" ]] || return 0
  parent=${dir%/*}
  if [[ -n "$parent" && "$parent" != "$dir" ]]; then ensure_dir "$parent"; fi
  install -d -m 0755 -- "$dir"
}

make_mutable() {
  local path=$1 failure=${2:-fatal} out flags
  [[ -e "$path" && ! -L "$path" ]] || return 0
  if [[ -n "$BACKUP_DIR" ]]; then
    local backup="$BACKUP_DIR/files$path"
    if [[ ! -e "$backup" && ! -L "$backup" ]]; then
      install -d -m 0700 "$(dirname "$backup")" || return 1
      cp -a -- "$path" "$backup" || return 1
    fi
  fi
  command -v lsattr >/dev/null 2>&1 || return 0
  command -v chattr >/dev/null 2>&1 || return 0
  out=$(lsattr -d -- "$path" 2>/dev/null || true)
  flags=${out%% *}
  if [[ -z "${ORIGINAL_ATTRS[$path]+x}" ]]; then
    ORIGINAL_ATTRS["$path"]=$flags
  fi
  if [[ "$flags" == *i* || "$flags" == *a* ]]; then
    log "临时解除文件属性 i/a：$path"
    if ! chattr -i -a -- "$path"; then
      [[ "$failure" == fatal ]] || return 1
      die "无法解除 $path 的 immutable/append-only 属性。"
    fi
  fi
}

cleanup() {
  local rc=$?
  set +e
  if [[ "${REINSTALL_ARMED:-false}" == true ]]; then reinstall_abort_cleanup; fi
  policy_rc_d_restore
  restore_update_package_holds
  restore_ssh_package_holds
  restore_ipv6_probe_state || true
  rollback_fail2ban || true
  if [[ "$SINGBOX_RUNTIME_MASK" == true ]]; then
    if [[ "$SINGBOX_WAS_INSTALLED" == false ]]; then
      systemctl disable sing-box.service >/dev/null 2>&1 || true
      systemctl stop sing-box.service >/dev/null 2>&1 || true
    fi
    systemctl unmask --runtime sing-box.service >/dev/null 2>&1 || true
  fi
  restore_attrs
  [[ -z "$TMP_DIR" || ! -d "$TMP_DIR" ]] || rm -rf -- "$TMP_DIR"
  [[ -z "$PB_TMP_DIR" || ! -d "$PB_TMP_DIR" ]] || rm -rf -- "$PB_TMP_DIR"
  [[ -z "$DC_TMP_DIR" || ! -d "$DC_TMP_DIR" ]] || rm -rf -- "$DC_TMP_DIR"
  if [[ -n "$BACKUP_DIR" && -d "$BACKUP_DIR" ]]; then rmdir -- "$BACKUP_DIR" 2>/dev/null || true; fi
  if [[ -d "$BACKUP_ROOT" ]]; then rmdir -- "$BACKUP_ROOT" 2>/dev/null || true; fi
  trap - EXIT
  exit "$rc"
}

rollback_ssh() {
  rollback_ssh_keys
  [[ "$SSH_TX" == true ]] || return 0
  SSH_TX=false
  warn '正在回滚 SSH 配置。'
  make_mutable "$SSH_MAIN"
  make_mutable "$SSH_DIR"
  if [[ -d "$BACKUP_DIR/ssh/sshd_config.d" ]]; then
    rm -rf -- "$SSH_DIR"
    cp -a -- "$BACKUP_DIR/ssh/sshd_config.d" "$SSH_DIR"
  elif [[ -e "$BACKUP_DIR/ssh/no-sshd_config.d" ]]; then
    rm -rf -- "$SSH_DIR"
  fi
  if [[ -e "$BACKUP_DIR/ssh/sshd_config" ]]; then
    cp -a -- "$BACKUP_DIR/ssh/sshd_config" "$SSH_MAIN"
  fi
  if [[ "$SSH_RELOAD_ATTEMPTED" == true ]]; then
    if ! sshd -t || ! systemctl reload ssh.service; then
      warn "无法重新加载恢复后的 SSH 配置；备份位于 $BACKUP_DIR/ssh"
    fi
  fi
}

rollback_dns() {
  [[ "$DNS_TX" == true ]] || return 0
  DNS_TX=false
  PERSIST_RESOLV_IMMUTABLE=false
  warn '正在回滚 SmartDNS / resolv.conf。'
  make_mutable "$SMARTDNS_CONF"
  make_mutable /etc/resolv.conf
  if [[ -e "$BACKUP_DIR/dns/smartdns.conf" ]]; then
    install -D -m 0644 "$BACKUP_DIR/dns/smartdns.conf" "$SMARTDNS_CONF" 2>/dev/null || true
  elif [[ -e "$BACKUP_DIR/dns/no-smartdns-conf" ]]; then
    rm -f -- "$SMARTDNS_CONF"
  fi
  if [[ "$NETWORK_POLICY_CHANGED" == true ]]; then
    rollback_legacy_network_stack
    rollback_network_policy
  fi
  if [[ -L "$BACKUP_DIR/dns/resolv.conf.symlink" ]]; then
    rm -f /etc/resolv.conf
    ln -s "$(readlink "$BACKUP_DIR/dns/resolv.conf.symlink")" /etc/resolv.conf 2>/dev/null || true
  elif [[ -e "$BACKUP_DIR/dns/no-resolv-conf" ]]; then
    # resolv.conf did not exist before this run. Remove only what this run wrote and that
    # is still byte-identical; anything a user or another service created since stays.
    if [[ -n "$RESOLV_WRITTEN_SHA" && -f /etc/resolv.conf && ! -L /etc/resolv.conf ]] &&
      [[ "$(sha256sum /etc/resolv.conf | awk '{print $1}')" == "$RESOLV_WRITTEN_SHA" ]]; then
      rm -f -- /etc/resolv.conf
    elif [[ -e /etc/resolv.conf || -L /etc/resolv.conf ]]; then
      warn '/etc/resolv.conf 原本不存在，但现在的内容不是本脚本写入的，已保留。'
    fi
  elif [[ -e "$BACKUP_DIR/dns/resolv.conf" ]]; then
    if mountpoint -q /etc/resolv.conf 2>/dev/null; then
      cat "$BACKUP_DIR/dns/resolv.conf" >/etc/resolv.conf || true
    else
      rm -f /etc/resolv.conf
      cp -a "$BACKUP_DIR/dns/resolv.conf" /etc/resolv.conf 2>/dev/null || true
    fi
  fi
  if [[ "$RESOLVED_OLD_ENABLED" == true ]]; then
    systemctl enable systemd-resolved.service >/dev/null 2>&1 || true
  else
    systemctl disable systemd-resolved.service >/dev/null 2>&1 || true
  fi
  if [[ "$RESOLVED_OLD_ACTIVE" == true ]]; then
    systemctl start systemd-resolved.service >/dev/null 2>&1 || true
  else
    systemctl stop systemd-resolved.service >/dev/null 2>&1 || true
  fi
  if [[ "$SMARTDNS_OLD_ENABLED" == true ]]; then
    systemctl enable smartdns.service >/dev/null 2>&1 || true
  else
    systemctl disable smartdns.service >/dev/null 2>&1 || true
  fi
  if [[ "$SMARTDNS_OLD_ACTIVE" == true ]]; then
    systemctl restart smartdns.service >/dev/null 2>&1 || true
  else
    systemctl stop smartdns.service >/dev/null 2>&1 || true
  fi
}

rollback_ufw() {
  [[ "$UFW_TX" == true ]] || return 0
  UFW_TX=false
  warn '正在回滚 UFW 配置文件。'
  if [[ -d "$BACKUP_DIR/ufw/etc-ufw" ]]; then
    rm -rf /etc/ufw
    cp -a "$BACKUP_DIR/ufw/etc-ufw" /etc/ufw
  fi
  [[ ! -e "$BACKUP_DIR/ufw/default-ufw" ]] || cp -a "$BACKUP_DIR/ufw/default-ufw" /etc/default/ufw
  if [[ "$UFW_OLD_ACTIVE" == true ]]; then
    if ! ufw reload >/dev/null 2>&1; then
      ufw --force enable >/dev/null 2>&1 || warn "无法恢复 UFW；备份位于 $BACKUP_DIR/ufw"
    fi
  else
    ufw --force disable >/dev/null 2>&1 || true
  fi
}

on_error() {
  local rc=$? line=$1
  trap - ERR
  rollback_ufw || true
  rollback_ssh || true
  rollback_dns || true
  if [[ -t 2 && -n "$C_ERR_RED" ]]; then
    printf '%s[ERROR]%s 步骤“%s”第 %s 行失败（退出码 %s）。\n' "${C_ERR_BOLD}${C_ERR_RED}" "$C_ERR_RESET" "$CURRENT_STEP" "$line" "$rc" >&2
  else
    printf '[ERROR] 步骤“%s”第 %s 行失败（退出码 %s）。\n' "$CURRENT_STEP" "$line" "$rc" >&2
  fi
  exit "$rc"
}

on_signal() {
  local sig=$1
  # Rollback must finish: ignore repeated signals from here on, and put policy-rc.d back first.
  trap - ERR
  trap '' HUP INT TERM
  if [[ "${REINSTALL_ARMED:-false}" == true ]]; then reinstall_abort_cleanup || true; fi
  policy_rc_d_restore || true
  restore_ipv6_probe_state || true
  rollback_ufw || true
  rollback_ssh || true
  rollback_dns || true
  warn "收到 $sig，中止执行。"
  exit 130
}

die() {
  rollback_ufw || true
  rollback_ssh || true
  rollback_dns || true
  if [[ -t 2 && -n "$C_ERR_RED" ]]; then
    printf '%s[ERROR]%s 步骤“%s”：%s\n' "${C_ERR_BOLD}${C_ERR_RED}" "$C_ERR_RESET" "$CURRENT_STEP" "$*" >&2
  else
    printf '[ERROR] 步骤“%s”：%s\n' "$CURRENT_STEP" "$*" >&2
  fi
  if [[ "${REINSTALL_ARMED:-false}" == true ]]; then reinstall_abort_cleanup || true; fi
  exit 1
}

trap 'on_error $LINENO' ERR
trap cleanup EXIT
trap 'on_signal HUP' HUP
trap 'on_signal INT' INT
trap 'on_signal TERM' TERM

validate_port() {
  local p=$1
  [[ "$p" =~ ^[1-9][0-9]{0,4}$ ]] || return 1
  (( 10#$p >= 1 && 10#$p <= 65535 )) || return 1
  case "$p" in 53|80|443|8443) return 1 ;; esac
}

parse_args() {
  while (( $# )); do
    case "$1" in
      --pubkey) [[ $# -ge 2 && -n "$2" && "$2" != --* ]] || die '--pubkey 需要非空公钥。'; PUBKEY_ARGUMENT=$2; shift 2 ;;
      --pubkey-file) [[ $# -ge 2 && -n "$2" && "$2" != --* ]] || die '--pubkey-file 需要非空文件路径。'; PUBKEY_FILE=$2; shift 2 ;;
      --ssh-port) [[ $# -ge 2 ]] || die '--ssh-port 缺少参数。'; SSH_PORT=$2; SSH_PORT_SET=true; shift 2 ;;
      --keep-22) KEEP_SSH_22=true; KEEP_SSH_22_SET=true; shift ;;
      --close-22) KEEP_SSH_22=false; KEEP_SSH_22_SET=true; shift ;;
      --preserve-ssh) PRESERVE_SSH=true; shift ;;
      --full-upgrade) DO_FULL_UPGRADE=true; shift ;;
      --skip-upgrade) DO_FULL_UPGRADE=false; shift ;;
      --sing-box-version) [[ $# -ge 2 ]] || die '--sing-box-version 缺少参数。'; SING_BOX_VERSION=${2#v}; shift 2 ;;
      --network-stack) [[ $# -ge 2 ]] || die '--network-stack 缺少参数。'; NETWORK_REQUEST=$2; NETWORK_REQUEST_SET=true; shift 2 ;;
      --cloudflare-8443) CF8443_MODE='enable'; shift ;;
      --no-cloudflare-8443) CF8443_MODE='disable'; shift ;;
      --base-only|--smartdns-only|--sing-box-only|--fail2ban-only|--cleanup-only|--update-only|--audit)
        [[ -z "$INSTALL_MODE" ]] || die '只能选择一种独立运行模式。'
        case "$1" in
          --base-only) BASE_ONLY=true; INSTALL_MODE=base ;;
          --smartdns-only) INSTALL_MODE=smartdns ;;
          --sing-box-only) INSTALL_MODE=singbox ;;
          --fail2ban-only) INSTALL_MODE=fail2ban ;;
          --cleanup-only) INSTALL_MODE=cleanup ;;
          --update-only) INSTALL_MODE=update ;;
          --audit) INSTALL_MODE=audit ;;
        esac
        shift ;;
      --protocol-benchmark)
        [[ -z "$INSTALL_MODE" ]] || die '只能选择一种独立运行模式。'
        INSTALL_MODE='protocol-benchmark'
        shift
        PROTOCOL_BENCHMARK_ARGS=("$@")
        break ;;
      --domain-check)
        [[ -z "$INSTALL_MODE" ]] || die '只能选择一种独立运行模式。'
        INSTALL_MODE='domain-check'
        shift
        DOMAIN_CHECK_ARGS=("$@")
        break ;;
      --help|-h) usage; exit 0 ;;
      --version|-V) printf 'debian-init.sh %s\n' "$SCRIPT_VERSION"; exit 0 ;;
      *) die "未知参数：$1" ;;
    esac
  done
  [[ -z "$PUBKEY_ARGUMENT" || -z "$PUBKEY_FILE" ]] || die '--pubkey 与 --pubkey-file 只能指定一个。'
  if [[ "$PRESERVE_SSH" == true ]]; then
    if [[ "$SSH_PORT_SET" == true || "$KEEP_SSH_22_SET" == true || -n "$PUBKEY_ARGUMENT$PUBKEY_FILE" ]]; then
      die '--preserve-ssh 不能与 SSH 端口、备用端口或公钥参数同时使用。'
    fi
    [[ "$CF8443_MODE" == auto ]] || die '--preserve-ssh 保留 UFW，不能同时调整 Cloudflare 8443 规则。'
  fi
  validate_port "$SSH_PORT" || die "SSH 端口无效：$SSH_PORT（保留端口为 53/80/443/8443）。"
  case "$NETWORK_REQUEST" in auto|ipv4|dual) ;; *) die '--network-stack 仅支持 auto、ipv4、dual。' ;; esac
  if [[ -n "$SING_BOX_VERSION" ]]; then
    [[ "$SING_BOX_VERSION" =~ ^[0-9A-Za-z.+:~_-]+$ ]] || die 'sing-box 版本格式无效。'
  fi
}

acquire_lock() {
  # Option 9 may take the lock early to clear leftovers; re-opening fd 9 would drop it briefly.
  [[ "$LOCK_HELD" == false ]] || return 0
  install -d -m 0755 /run/lock
  exec 9>"$LOCK_FILE"
  flock -n 9 || die '已有另一个 vps-init.sh 正在运行。'
  LOCK_HELD=true
}

preflight() {
  CURRENT_STEP='环境预检'
  (( EUID == 0 )) || die '必须使用 root 运行。'
  if [[ ! "$APT_WAIT_MAX" =~ ^[0-9]+$ ]] || (( APT_WAIT_MAX < 60 )); then die 'VPS_INIT_APT_WAIT 必须是 >=60 的整数秒。'; fi
  [[ -r /etc/os-release ]] || die '无法读取 /etc/os-release。'
  # shellcheck disable=SC1091
  . /etc/os-release
  [[ "${ID:-}" == debian && "${VERSION_ID:-}" =~ ^(12|13)$ ]] || die '仅支持 Debian 12/13。'
  if [[ "$INSTALL_MODE" == qemu-agent-remove || "$INSTALL_MODE" == hardening ]]; then return 0; fi
  if [[ ! -d /run/systemd/system ]] || ! command -v systemctl >/dev/null 2>&1; then
    die '需要正在运行的 systemd。'
  fi
  command -v dpkg >/dev/null 2>&1 || die '缺少 dpkg。'
  local arch audit
  arch=$(dpkg --print-architecture)
  [[ "$arch" == amd64 || "$arch" == arm64 ]] || die "仅支持 amd64/arm64，当前：$arch。"
  check_root_space
  audit=$(dpkg --audit 2>&1 || true)
  [[ -z "$audit" ]] || die "dpkg 当前存在未完成/损坏状态：$audit"
  if [[ "$INSTALL_MODE" == quick || "$INSTALL_MODE" == custom ]]; then
    if [[ "$PRESERVE_SSH" == false ]]; then
      systemctl is-active --quiet ssh.service || systemctl is-active --quiet ssh.socket ||
        die 'ssh.service 和 ssh.socket 均未运行。'
    fi
    [[ -r /dev/tty && -w /dev/tty ]] || die '完整初始化需要交互式 /dev/tty。'
  fi
  CONTAINER_KIND=$(systemd-detect-virt --container 2>/dev/null || true)
  [[ -n "$CONTAINER_KIND" && "$CONTAINER_KIND" != none ]] || CONTAINER_KIND='none'
  install -d -m 0700 "$BACKUP_ROOT"
  BACKUP_DIR="$BACKUP_ROOT/$(date -u '+%Y%m%dT%H%M%SZ')-$$"
  install -d -m 0700 "$BACKUP_DIR"
  TMP_DIR=$(mktemp -d /root/vps-init-tmp.XXXXXXXX)
  log "系统：${PRETTY_NAME:-Debian} / $arch；容器：$CONTAINER_KIND"
  log "资源：RAM=$(awk '/MemTotal:/{printf "%.0fMiB",$2/1024}' /proc/meminfo)，Swap=$(awk '/SwapTotal:/{printf "%.0fMiB",$2/1024}' /proc/meminfo)，RootFree=$(df -Ph / | awk 'NR==2{print $4}')"
  log "地址：$(ip -brief address show scope global 2>/dev/null | tr '\n' '; ' || true)"
  log "默认路由：$({ ip -4 route show default 2>/dev/null; ip -6 route show default 2>/dev/null; } | tr '\n' '; ' || true)"
  log "本轮备份：$BACKUP_DIR"
}

apt_get() {
  local lock_timeout=$APT_WAIT_MAX
  local NEEDRESTART_MODE=${NEEDRESTART_MODE:-a}
  if [[ "$PRESERVE_SSH" == true ]]; then NEEDRESTART_MODE=l; fi
  export NEEDRESTART_MODE
  apt-get \
    -o "DPkg::Lock::Timeout=$lock_timeout" \
    -o Dpkg::Options::='--force-confdef' \
    -o Dpkg::Options::='--force-confold' \
    "$@"
}

show_apt_holders() {
  command -v lslocks >/dev/null 2>&1 || return 0
  lslocks -n -o PID,COMMAND,PATH 2>/dev/null | awk '
    $3=="/var/lib/dpkg/lock" || $3=="/var/lib/dpkg/lock-frontend" ||
    $3=="/var/cache/apt/archives/lock" || $3=="/var/lib/apt/lists/lock" {print}
  ' || true
}

apt_mark_retry() {
  local start=$SECONDS error status remaining delay waited=false
  local lock_error='Could not get lock|Unable to acquire the dpkg frontend lock|Unable to lock the administration directory|is another process using it|dpkg (frontend|database) lock (was|is) locked by|dpkg status database is locked by another process'
  while true; do
    # Capture only stderr. The final dot preserves its trailing newlines.
    if error=$(
      status=0
      apt-mark "$@" 2>&1 >&3 || status=$?
      printf '.'
      exit "$status"
    ); then
      printf '%s' "${error%.}" >&2
      if [[ "$waited" == true ]]; then log "apt-mark 已等待 $((SECONDS - start)) 秒。" >&2; fi
      return 0
    else
      status=$?
    fi
    if [[ ! "$error" =~ $lock_error ]]; then
      printf '%s' "${error%.}" >&2
      return "$status"
    fi
    if [[ "$waited" == false ]]; then
      log 'apt-mark 等待 APT/dpkg 锁…' >&2
      show_apt_holders >&2
      waited=true
    fi
    remaining=$((APT_WAIT_MAX - (SECONDS - start)))
    if (( remaining <= 0 )); then
      printf '%s' "${error%.}" >&2
      return "$status"
    fi
    delay=2
    if (( remaining < delay )); then delay=$remaining; fi
    sleep "$delay"
  done 3>&1
}

wait_for_package_manager() {
  CURRENT_STEP='等待 apt/dpkg'
  local start=$SECONDS holders elapsed
  while true; do
    holders=$(show_apt_holders)
    [[ -n "$holders" ]] || return 0
    elapsed=$((SECONDS - start))
    if (( elapsed >= APT_WAIT_MAX )); then
      printf '%s\n' "$holders" >&2
      die "apt/dpkg 仍被正常进程占用超过 ${APT_WAIT_MAX}s；未强拆锁。可用 VPS_INIT_APT_WAIT 调整等待上限。"
    fi
    if (( elapsed % 30 < 5 )); then
      warn "apt/dpkg 正在被其他进程使用，继续等待（${elapsed}s/${APT_WAIT_MAX}s）：$(echo "$holders" | tr '\n' '; ')"
    fi
    sleep 5
  done
}

install_early_dependencies() {
  CURRENT_STEP='安装初始化依赖'
  wait_for_package_manager
  apt_get update
  local -a ssh_packages=()
  if [[ "$PRESERVE_SSH" == false ]]; then ssh_packages+=(openssh-client); fi
  apt_get install -y util-linux e2fsprogs ca-certificates curl gnupg "${ssh_packages[@]}"
}

root_free_kib() {
  df -Pk / | awk 'NR == 2 && $4 ~ /^[0-9]+$/ { print $4; found=1 } END { exit !found }'
}

format_mib() {
  LC_ALL=C awk -v kib="$1" 'BEGIN {
    mib=int(kib/1024 + 0.5)
    if (kib <= 0) print "0 MiB"
    else if (kib < 512) print "<1 MiB"
    else if (mib < 1024) printf "%.0f MiB\n", mib
    else printf "%.1f GiB\n", int(kib*10/1048576 + 0.5)/10
  }'
}

check_root_space() {
  local free_kib
  free_kib=$(root_free_kib) || die '无法读取根分区可用空间。'
  if (( free_kib < MIN_ROOT_FREE_KIB )); then
    die "$(printf '根分区可用：%s\n最低要求：%s\n还需释放：%s' \
      "$(format_mib "$free_kib")" "$(format_mib "$MIN_ROOT_FREE_KIB")" \
      "$(format_mib "$((MIN_ROOT_FREE_KIB - free_kib))")")"
  fi
}

mem_total_kib() { awk '/MemTotal:/ {print $2}' /proc/meminfo; }
swap_total_mib() { awk '/SwapTotal:/ {print int($2/1024)}' /proc/meminfo; }

swapfile_is_active() {
  grep -Fxq -- "$SWAPFILE" <<<"$1"
}

inactive_swapfile_bytes() {
  [[ ! -L "$SWAPFILE" ]] || return 1
  if [[ ! -e "$SWAPFILE" ]]; then printf '0\n'; return 0; fi
  [[ -f "$SWAPFILE" ]] || return 1
  local owner mode links bytes
  IFS=' ' read -r owner mode links bytes < <(stat -c '%u %a %h %s' -- "$SWAPFILE") || return 1
  [[ "$owner" == 0 && "$mode" == 600 && "$links" == 1 ]] || return 1
  [[ "$(blkid -p -s TYPE -o value -- "$SWAPFILE" 2>/dev/null)" == swap ]] || return 1
  printf '%s\n' "$bytes"
}

swapfile_snapshot() {
  if [[ -e "$SWAPFILE" || -L "$SWAPFILE" ]]; then
    stat -c '%d:%i:%s:%y:%z' -- "$SWAPFILE"
  fi
}

select_swap_capacity() {
  local maximum=$1 free_kib=$2 old_bytes=$3 candidate
  SWAP_RECOMMENDED_MIB=0
  SWAP_REUSE_FILE=false
  for candidate in 2048 1024 512; do
    (( candidate <= maximum )) || continue
    if (( old_bytes == candidate * 1024 * 1024 && free_kib >= SWAP_RESERVE_KIB )); then
      SWAP_RECOMMENDED_MIB=$candidate
      SWAP_REUSE_FILE=true
      return 0
    fi
    if (( candidate == 2048 && free_kib < 4 * 1024 * 1024 )); then continue; fi
    if (( free_kib >= candidate * 1024 + SWAP_RESERVE_KIB )); then
      SWAP_RECOMMENDED_MIB=$candidate
      return 0
    fi
  done
}

recommend_swap() {
  local mem_kib swap maximum free_kib active old_bytes reason
  SWAP_RECOMMENDED_MIB=0
  if [[ "$CONTAINER_KIND" != none ]]; then
    log '容器环境：跳过自动 Swap 文件建议。'
    return 0
  fi
  swap=$(swap_total_mib)
  (( swap < 512 )) || return 0
  mem_kib=$(mem_total_kib)
  if (( mem_kib <= 1024 * 1024 )); then
    maximum=2048
  elif (( mem_kib <= 2048 * 1024 )); then
    maximum=1024
  else
    return 0
  fi
  active=$(swapon --show=NAME --noheadings --raw) || { warn '无法检查已启用的 Swap，跳过。'; return 0; }
  if swapfile_is_active "$active"; then log "$SWAPFILE 已启用，跳过创建。"; return 0; fi
  old_bytes=$(inactive_swapfile_bytes) || { warn "$SWAPFILE 的类型、归属、权限或 Swap 签名无法验证，跳过。"; return 0; }
  SWAPFILE_SNAPSHOT=$(swapfile_snapshot) || { warn '无法确认旧 Swap 文件状态，跳过。'; return 0; }
  free_kib=$(root_free_kib) || { warn '无法检查根分区可用空间，跳过 Swap。'; return 0; }
  select_swap_capacity "$maximum" "$free_kib" "$old_bytes"
  reason='保留根分区安全空间'
  if [[ "$SWAP_REUSE_FILE" == true ]]; then
    reason='复用现有未启用的 Swap 文件，无需重新分配空间'
  elif (( SWAP_RECOMMENDED_MIB == 0 )); then
    reason='没有可在保留 1024MiB 后安全创建的容量，跳过'
  fi
  log "$(printf 'RAM：%s\n当前 Swap：%sMiB\n磁盘可用：%s\n原始推荐：%sMiB\n调整推荐：%sMiB\n原因：%s' \
    "$(format_mib "$mem_kib")" "$swap" "$(format_mib "$free_kib")" "$maximum" "$SWAP_RECOMMENDED_MIB" "$reason")"
}

create_swap() (
  local confirmed=$1 free_kib active old_bytes target current fstab_before
  local swap_work='' fstab_stage='' publishing=false activating=false committed=false
  ORIGINAL_ATTRS=()
  # Keep the old inode until both activation and the atomic fstab update succeed.
  trap '
    set +e
    if [[ -n "$fstab_stage" ]]; then rm -f -- "$fstab_stage"; fi
    if [[ "$committed" == false ]]; then
      if [[ "$activating" == true ]]; then
        if ! active=$(swapon --show=NAME --noheadings --raw) ||
          { swapfile_is_active "$active" && ! swapoff "$SWAPFILE"; }; then
          warn "无法安全撤销 $SWAPFILE；保留文件及恢复目录：$swap_work"
          restore_attrs
          exit 1
        fi
      fi
      if [[ "$publishing" == true && ! -e "$swap_work/new" ]]; then rm -f -- "$SWAPFILE"; fi
      if [[ -n "$swap_work" && -e "$swap_work/old" ]]; then
        mv -T -- "$swap_work/old" "$SWAPFILE" || {
          warn "无法恢复原 Swap 文件；备份保留在 $swap_work/old"
          restore_attrs
          exit 1
        }
      fi
    fi
    restore_attrs
    if [[ -n "$swap_work" ]]; then rm -f -- "$swap_work/new" "$swap_work/old"; rmdir -- "$swap_work"; fi
  ' EXIT
  trap 'exit 1' HUP INT TERM

  active=$(swapon --show=NAME --noheadings --raw) || return 1
  if swapfile_is_active "$active" || (( $(swap_total_mib) >= 512 )); then return 0; fi
  current=$(swapfile_snapshot) || return 1
  if [[ "$current" != "$SWAPFILE_SNAPSHOT" ]]; then warn 'Swap 文件自确认后已变化，跳过。'; return 0; fi
  old_bytes=$(inactive_swapfile_bytes) || { warn "$SWAPFILE 的状态已变化，跳过。"; return 0; }
  free_kib=$(root_free_kib) || return 1
  select_swap_capacity "$confirmed" "$free_kib" "$old_bytes"
  target=$SWAP_RECOMMENDED_MIB
  if (( target == 0 )); then warn '磁盘空间变化，已跳过 Swap。'; return 0; fi
  if (( target < confirmed )); then warn "磁盘空间变化，Swap 调整为 ${target}MiB。"; fi
  [[ -f "$SWAP_FSTAB" && ! -L "$SWAP_FSTAB" ]] || return 1
  fstab_before="$BACKUP_DIR/swap/fstab"
  install -d -m 0700 "$BACKUP_DIR/swap" || return 1
  cp -a -- "$SWAP_FSTAB" "$fstab_before" || return 1
  fstab_stage=$(mktemp "${SWAP_FSTAB}.vps-init.XXXXXXXX") || return 1
  cp --preserve=mode,ownership -- "$fstab_before" "$fstab_stage" || return 1
  awk -v path="$SWAPFILE" '
    $1 == path { if ($3 != "swap") exit 1; next }
    { print }
    END { print path " none swap sw 0 0" }
  ' "$fstab_before" >"$fstab_stage" || return 1

  if [[ "$SWAP_REUSE_FILE" == false ]]; then
    swap_work=$(mktemp -d "${SWAPFILE}.vps-init.XXXXXXXX") || return 1
    if ! dd if=/dev/zero of="$swap_work/new" bs=1M count="$target" conv=fsync status=none; then
      warn 'Swap 文件分配失败，保留现有文件并跳过。'
      return 0
    fi
    chmod 0600 "$swap_work/new" || return 1
    mkswap "$swap_work/new" >/dev/null || return 1
    current=$(swapfile_snapshot) || return 1
    active=$(swapon --show=NAME --noheadings --raw) || return 1
    if [[ "$current" != "$SWAPFILE_SNAPSHOT" ]] || swapfile_is_active "$active"; then
      warn 'Swap 文件或启用状态已变化，跳过。'
      return 0
    fi
    if (( old_bytes > 0 )); then mv -T -- "$SWAPFILE" "$swap_work/old" || return 1; fi
    publishing=true
    mv -T -- "$swap_work/new" "$SWAPFILE" || return 1
  fi
  free_kib=$(root_free_kib) || return 1
  if (( free_kib < SWAP_RESERVE_KIB )); then warn '磁盘可用空间已低于安全余量，已跳过 Swap。'; return 0; fi
  activating=true
  swapon "$SWAPFILE" || return 1
  active=$(swapon --show=NAME --noheadings --raw) && swapfile_is_active "$active" || return 1
  if ! cmp -s -- "$fstab_before" "$SWAP_FSTAB"; then warn 'fstab 在配置过程中已变化。'; return 1; fi
  if ! cmp -s -- "$fstab_stage" "$SWAP_FSTAB"; then
    make_mutable "$SWAP_FSTAB"
    # Defer signals across the atomic commit and rollback flag update.
    trap '' HUP INT TERM
    mv -T -- "$fstab_stage" "$SWAP_FSTAB" || return 1
  fi
  committed=true
  log "已启用 ${target}MiB Swap：$SWAPFILE"
)

collect_swap_choice() {
  SWAP_CHOICE_COLLECTED=true
  SWAP_CONFIRMED_MIB=0
  recommend_swap
  (( SWAP_RECOMMENDED_MIB > 0 )) || return 0
  local action='创建' question='创建？'
  if [[ "$SWAP_REUSE_FILE" == true ]]; then
    action='复用并启用'
    question='启用？'
  elif [[ -e "$SWAPFILE" ]]; then
    action='替换未启用的旧文件并创建'
    question='替换并创建？'
  fi
  if ask_yes_no "$(printf '检测到 %s RAM、当前 Swap %sMiB\n当前磁盘空间推荐%s %sMiB Swap\n%s' \
    "$(format_mib "$(mem_total_kib)")" "$(swap_total_mib)" "$action" "$SWAP_RECOMMENDED_MIB" "$question")" true; then
    SWAP_CONFIRMED_MIB=$SWAP_RECOMMENDED_MIB
  fi
}

configure_swap() {
  if [[ "$SWAP_CHOICE_COLLECTED" == false ]]; then collect_swap_choice; fi
  (( SWAP_CONFIRMED_MIB > 0 )) || return 0
  if ! create_swap "$SWAP_CONFIRMED_MIB"; then warn 'Swap 配置未完成，继续初始化。'; fi
}

collect_choices() {
  [[ "$BASE_ONLY" == true ]] && return 0
  local answer=''
  if [[ "$PRESERVE_SSH" == false && "$SSH_PORT_SET" == false ]]; then
    read_tty "SSH 端口 [$DEFAULT_SSH_PORT]: " answer
    [[ -z "$answer" ]] || SSH_PORT=$answer
  fi
  validate_port "$SSH_PORT" || die "SSH 端口无效：$SSH_PORT。"
  if [[ "$PRESERVE_SSH" == false && "$KEEP_SSH_22_SET" == false ]]; then
    if ask_yes_no '保留 SSH 22/tcp 作为备用？' true; then KEEP_SSH_22=true; else KEEP_SSH_22=false; fi
  fi
}

ssh_port_available() {
  local listeners
  listeners=$(ss -H -ltnp "sport = :$1") || return 1
  awk '
    NF {
      if (!/users:\(\("(sshd|sshd-session)",/) busy=1
      sub(/^.*users:/, "")
      gsub(/\("(sshd|sshd-session)",/, "")
      if (/\("/) busy=1
    }
    END { exit busy }
  ' <<<"$listeners"
}

collect_quick_choices() {
  local choice='' port=''
  if [[ "$KEEP_SSH_22_SET" == false ]]; then KEEP_SSH_22=false; fi
  if [[ "$PRESERVE_SSH" == false && "$SSH_PORT_SET" == false ]]; then
    while true; do
      if ui_tty_writable; then
        ui_use_target tty
        {
          printf '\n'
          ui_box_top 'SSH 端口'
          ui_menu_item 1 '22 only'
          ui_menu_item 2 '53651 only（默认）'
          ui_menu_item 3 '自定义端口 only'
          ui_menu_item 4 '保留现有 SSH 配置'
          ui_box_bottom
        } >/dev/tty
        ui_use_target out
      fi
      read_tty '请选择 SSH 端口 [1-4]: ' choice
      case "${choice:-2}" in
        1) port=22 ;;
        2) port=$DEFAULT_SSH_PORT ;;
        3) read_tty '输入 SSH 端口: ' port ;;
        4)
          [[ "$KEEP_SSH_22_SET" == false && -z "$PUBKEY_ARGUMENT$PUBKEY_FILE" && "$CF8443_MODE" == auto ]] ||
            die '保留 SSH 模式不能与备用端口、公钥参数或 Cloudflare 8443 修改同时使用。'
          PRESERVE_SSH=true
          break ;;
        *) warn '无效选择。'; continue ;;
      esac
      if validate_port "$port"; then ensure_port_validation_dependency; fi
      if validate_port "$port" && ssh_port_available "$port"; then
        SSH_PORT=$port
        KEEP_SSH_22=false
        break
      fi
      warn "端口无效、已占用或无法检查：$port"
    done
  fi
  collect_network_choice
  SSH_PORT_SET=true
  KEEP_SSH_22_SET=true
}

collect_network_choice() {
  local choice='' default_choice=1 network_prompt='请选择网络模式 [1-3]: '
  if [[ "$NETWORK_REQUEST_SET" == false ]]; then
    IPV6_PREPROBE_UNREACHABLE=false
    if [[ "$CONTAINER_KIND" == none ]] && tty_available && ! ssh_session_uses_ipv6; then
      if command -v curl >/dev/null 2>&1; then
        printf '%s\n' '正在检测 IPv6 连通性…' >/dev/tty
        if ipv6_configured_but_unreachable; then
          IPV6_PREPROBE_UNREACHABLE=true
          default_choice=2
          network_prompt='请选择网络模式 [1-3，回车=2]: '
        fi
      else
        log 'IPv6 连通性预检：跳过（没有 curl）'
      fi
    fi
    while true; do
      if ui_tty_writable; then
        ui_use_target tty
        {
          printf '\n'
          ui_box_top '网络模式'
          if [[ "$IPV6_PREPROBE_UNREACHABLE" == true ]]; then
            ui_box_line_color "$C_YELLOW" '检测到 IPv6 有地址和路由，但访问不通（常见于商家下发 RA 但未开通）'
            ui_box_line_color "$C_YELLOW" '选 Auto 会保留这条 IPv6，系统仍可能优先走它而卡顿'
            ui_menu_item 1 'Auto'
            ui_menu_item 2 'IPv4-only（推荐）'
          else
            ui_menu_item 1 'Auto（默认）'
            ui_menu_item 2 'IPv4-only'
          fi
          ui_menu_item 3 'Dual-Stack'
          ui_box_bottom
        } >/dev/tty
        ui_use_target out
      fi
      read_tty "$network_prompt" choice
      case "${choice:-$default_choice}" in
        1) NETWORK_REQUEST=auto; break ;;
        2) NETWORK_REQUEST=ipv4; break ;;
        3) NETWORK_REQUEST=dual; break ;;
        *) warn '无效选择。' ;;
      esac
    done
  fi
}

restore_ssh_package_holds() {
  (( ${#SSH_TEMP_HOLDS[@]} )) || return 0
  if apt_mark_retry unhold "${SSH_TEMP_HOLDS[@]}" >/dev/null; then
    SSH_TEMP_HOLDS=()
  else
    warn "无法恢复临时包 hold：${SSH_TEMP_HOLDS[*]}"
    return 1
  fi
}

restore_update_package_holds() {
  (( ${#UPDATE_TEMP_HOLDS[@]} )) || return 0
  if apt_mark_retry unhold "${UPDATE_TEMP_HOLDS[@]}" >/dev/null; then
    UPDATE_TEMP_HOLDS=()
  else
    warn "无法恢复临时包 hold：${UPDATE_TEMP_HOLDS[*]}"
    return 1
  fi
}

update_system() {
  CURRENT_STEP='系统更新'
  local package held installed
  local upgrade_rc=0
  wait_for_package_manager
  held=$(apt-mark showhold) || die '无法读取原有 APT hold 状态。'
  if [[ "$PRESERVE_SSH" == true ]]; then
    for package in openssh-server openssh-client openssh-sftp-server ufw fail2ban; do
      installed=$(dpkg-query -W -f='${db:Status-Status}' "$package" 2>/dev/null || true)
      if [[ "$installed" == installed ]] && ! grep -Fxq "$package" <<<"$held"; then
        SSH_TEMP_HOLDS+=("$package")
        apt_mark_retry hold "$package" >/dev/null
      fi
    done
  fi
  apt_get update
  if [[ "$DO_FULL_UPGRADE" == true ]]; then
    for package in sing-box smartdns; do
      installed=$(dpkg-query -W -f='${db:Status-Status}' "$package" 2>/dev/null || true)
      if [[ "$installed" == installed ]] && ! grep -Fxq "$package" <<<"$held"; then
        # Track before mutation so ERR/signal/EXIT can always restore the hold.
        UPDATE_TEMP_HOLDS+=("$package")
        apt_mark_retry hold "$package" >/dev/null
        log "full-upgrade 前临时 hold $package，避免非预期升级。"
      fi
    done
    if apt_get full-upgrade -y; then upgrade_rc=0; else upgrade_rc=$?; fi
    restore_update_package_holds || die '系统更新结束，但临时 hold 恢复失败。'
    (( upgrade_rc == 0 )) || die "apt full-upgrade 失败（退出码 $upgrade_rc）。"
  fi
  log "系统更新完成；full-upgrade=$DO_FULL_UPGRADE。"
}

run_system_update_only() {
  update_system
  restore_ssh_package_holds
  local boot_kernel=''
  if [[ -e /vmlinuz ]]; then boot_kernel=$(readlink -f /vmlinuz); boot_kernel=${boot_kernel##*/vmlinuz-}; fi
  if [[ -e /run/reboot-required || -e /var/run/reboot-required ]] ||
    [[ -n "$boot_kernel" && "$boot_kernel" != "$(uname -r)" ]]; then
    log '系统报告需要重启；请安排重启。'
  else
    log '系统未报告需要重启（/run/reboot-required）；内核升级后请核对运行版本。'
  fi
}

update_system_and_tools() {
  update_system
  CURRENT_STEP='安装基础工具'
  local -a access_packages=(openssh-server ufw fail2ban)
  if [[ "$PRESERVE_SSH" == true ]]; then access_packages=(); fi
  apt_get install -y \
    ca-certificates curl wget git rsync tar unzip xz-utils jq nano gnupg openssl socat cron \
    "${access_packages[@]}" dnsutils iproute2 iputils-ping netcat-openbsd mtr-tiny traceroute tcpdump \
    procps lsof htop chrony vnstat python3 python3-systemd util-linux file sudo e2fsprogs psmisc \
    kmod
  restore_ssh_package_holds
  if ! command -v curl >/dev/null; then
    die '基础工具验证失败。'
  fi
  if [[ "$PRESERVE_SSH" == false ]] && { ! command -v sshd >/dev/null || ! command -v ufw >/dev/null; }; then
    die '基础工具验证失败。'
  fi
  if [[ "$PRESERVE_SSH" == false ]] && ! fail2ban_package_installed; then
    die 'APT 基础工具安装已结束，但 dpkg 未确认 Fail2ban 已安装。'
  fi
}

ssh_public_key_fingerprints() {
  # ssh-keygen also accepts known_hosts and private keys. Pass only public
  # records after checking the optional authorized_keys prefix.
  awk '
    function strip_options(line,    name, option, i, ch) {
      for (;;) {
        if (!match(line, /^[A-Za-z-]+/)) return ""
        name = tolower(substr(line, 1, RLENGTH))
        line = substr(line, RLENGTH + 1)
        if (name ~ /^(command|environment|expiry-time|from|permitlisten|permitopen|principals|tunnel)$/) {
          if (substr(line, 1, 2) != "=\"") return ""
          option = substr(line, 3)
          for (i = 1; i <= length(option); i++) {
            ch = substr(option, i, 1)
            if (ch == "\\" && substr(option, i + 1, 1) == "\"") i++
            else if (ch == "\"") break
          }
          if (i > length(option)) return ""
          line = substr(option, i + 1)
        } else if (name !~ /^(restrict|cert-authority|(no-)?(agent-forwarding|port-forwarding|pty|user-rc|x11-forwarding|touch-required|verify-required))$/) {
          return ""
        }
        if (line ~ /^[ \t]/) {
          sub(/^[ \t]+/, "", line)
          return line
        }
        if (substr(line, 1, 1) != ",") return ""
        line = substr(line, 2)
      }
    }
    {
      sub(/\r$/, "")
      if (/[\r\x00]/) next
      sub(/^[ \t]+/, "")
      if ($0 == "" || /^#/ || length($0) > 8192) next
      if ($1 !~ /^(ssh-|ecdsa-|sk-)/) $0 = strip_options($0)
      if ($1 ~ /^(ssh-|ecdsa-|sk-)/ && $2 ~ /^[A-Za-z0-9+\/=]+$/) print $1, $2
    }
  ' "$@" | ssh-keygen -l -E sha256 -f - 2>/dev/null | awk '$2 ~ /^SHA256:/ { print $2 }'
}

check_authorized_keys_path() {
  local directory=${AUTHORIZED_KEYS%/*}
  reject_symlink "$directory"
  reject_symlink "$AUTHORIZED_KEYS"
  [[ ! -e "$directory" || -d "$directory" ]] || die "$directory 必须是目录。"
  [[ ! -e "$AUTHORIZED_KEYS" || -f "$AUTHORIZED_KEYS" ]] || die "$AUTHORIZED_KEYS 必须是普通文件。"
}

check_reused_key_permissions() {
  local path owner mode
  for path in "${AUTHORIZED_KEYS%/*}" "$AUTHORIZED_KEYS"; do
    IFS=' ' read -r owner mode < <(stat -c '%u %a' -- "$path") || die "无法检查 $path 的权限。"
    if [[ "$owner" != 0 ]] || (( 8#$mode & 022 )); then
      die "$path 必须归 root 所有，且不能允许组或其他用户写入。"
    fi
  done
}

initial_key_label() {
  local line=$1 comment='' key_type='未知' key_info
  local key_info_pattern='^[0-9]+[[:blank:]]+[^[:blank:]]+[[:blank:]](.*)[[:blank:]]\(([^()]*)\)$'
  if key_info=$(LC_ALL=C.UTF-8 ssh-keygen -l -f /dev/stdin < <(printf '%s\n' "$line") 2>/dev/null) &&
     [[ "$key_info" =~ $key_info_pattern ]]; then
    comment=${BASH_REMATCH[1]}
    comment=${comment//$'\t'/ }; comment=${comment//$'\n'/ }; comment=${comment//$'\r'/ }; comment=${comment//$'\e'/ }
    key_type=${BASH_REMATCH[2]}
  fi
  if [[ -z "$comment" || "$comment" == 'no comment' ]]; then comment='无注释'; fi
  printf '%s（%s）' "$comment" "$key_type"
}

# Bash read drops NULs. Leave an empty placeholder for each such invalid line
# so it cannot become a valid key and line numbers still match the original.
initial_key_lines() {
  sed '/\x00/s/.*//' -- "$1"
}

select_existing_keys() {
  local fingerprints=$1 original session line fp i count marks prompt answer token number invalid
  local session_number=0 loginable=false
  local -a keys=() tokens=() removed=() kept=()
  local -A labels=() options=() selected=()
  original=$(sha256sum -- "$AUTHORIZED_KEYS")
  session=$(audit_session_key) || session=''
  if [[ ! "$session" =~ ^SHA256:[A-Za-z0-9+/]+$ ]]; then session=''; fi
  while IFS= read -r line || [[ -n "$line" ]]; do
    fp=$(ssh_public_key_fingerprints <<<"$line") || continue
    [[ -n "$fp" ]] || continue
    if [[ -z "${labels[$fp]:-}" ]]; then
      keys+=("$fp")
      labels[$fp]=$(initial_key_label "$line")
    fi
    if [[ -n "$(reinstall_key_options "$line")" ]]; then
      options[$fp]='（带限制选项）'
    elif [[ "$fp" == "$session" ]] && reinstall_key_loginable "$line"; then
      loginable=true
    fi
  done < <(initial_key_lines "$AUTHORIZED_KEYS")

  count=${#keys[@]}
  (( count > 0 )) || die '已确认复用的 SSH 公钥发生变化，请重新运行配置。'
  ui_use_target out
  ui_box_top "现有公钥（共 $count 把）"
  for i in "${!keys[@]}"; do
    fp=${keys[i]}
    marks=${options[$fp]:-}
    if [[ "$loginable" == true && "$fp" == "$session" ]]; then
      session_number=$((i + 1))
      marks+='（当前会话，不能删）'
    fi
    ui_box_line "[$((i + 1))] $fp ${labels[$fp]}$marks"
  done
  ui_box_bottom
  if (( session_number && count == 1 )); then
    prompt='回车 = 保留；输入 n = 改为粘贴新公钥: '
  elif (( session_number )); then
    prompt='回车 = 全部保留；输入编号 = 删掉这几把（空格分隔）；输入 n = 改为粘贴新公钥: '
  else
    log '无法确定当前会话使用的钥匙：不能删除公钥，只能全部保留或改为粘贴新公钥'
    prompt='回车 = 全部保留；输入 n = 改为粘贴新公钥: '
  fi
  while true; do
    read_tty "$prompt" answer
    answer=${answer#"${answer%%[![:space:]]*}"}
    answer=${answer%"${answer##*[![:space:]]}"}
    case "$answer" in
      '') check_reused_key_permissions
          REUSE_PUBLIC_KEY=true
          REUSED_KEY_FINGERPRINTS=$fingerprints
          return 0 ;;
      n|N) return 0 ;;
    esac
    if (( ! session_number )); then
      warn '无法确定当前会话使用的钥匙，不能删除；回车 = 全部保留，输入 n = 改为粘贴新公钥。'
      continue
    elif (( count == 1 )); then
      warn '只有当前会话这一把，不能删；回车 = 保留，输入 n = 改为粘贴新公钥。'
      continue
    fi
    selected=()
    invalid=false
    IFS=' ' read -r -a tokens <<<"${answer//[[:space:]]/ }"
    for token in "${tokens[@]}"; do
      if [[ ! "$token" =~ ^[0-9]{1,4}$ ]]; then invalid=true; break; fi
      number=$((10#$token))
      if (( number < 1 || number > count )) || [[ -n "${selected[$number]:-}" ]]; then invalid=true; break; fi
      selected[$number]=1
    done
    if [[ "$invalid" == true ]]; then
      warn "请输入 1～$count 之间的编号，用空格分隔、不要重复；直接回车 = 全部保留；输入 n = 改为粘贴新公钥。"
    elif [[ -n "${selected[$session_number]:-}" ]]; then
      warn "第 $session_number 把是当前会话使用的钥匙，不能删。"
    else
      break
    fi
  done
  check_reused_key_permissions
  for i in "${!keys[@]}"; do
    fp=${keys[i]}
    if [[ -n "${selected[$((i + 1))]:-}" ]]; then
      removed+=("$fp")
      DELETE_KEY_LABELS+=("$fp ${labels[$fp]}")
    else
      kept+=("$fp")
    fi
  done
  REUSE_PUBLIC_KEY=true
  SELECTED_KEYS_SHA256=$original
  SELECTED_SESSION_KEY=$session
  DELETE_KEY_FINGERPRINTS=$(printf '%s\n' "${removed[@]}")
  REUSED_KEY_FINGERPRINTS=$(printf '%s\n' "${kept[@]}" | sort -u)
  log "将删除 ${#removed[@]} 把公钥，保留 ${#kept[@]} 把（最后确认后执行）"
}

collect_public_key() {
  CURRENT_STEP='验证 SSH 公钥'
  local fingerprints='' candidate=''
  command -v ssh-keygen >/dev/null || die '缺少 ssh-keygen，无法验证 SSH 公钥。'
  REUSE_PUBLIC_KEY=false
  DELETE_KEY_FINGERPRINTS='' SELECTED_KEYS_SHA256='' SELECTED_SESSION_KEY=''
  DELETE_KEY_LABELS=()
  PUBLIC_KEY=''
  check_authorized_keys_path
  if [[ -n "$PUBKEY_FILE" ]]; then
    [[ -f "$PUBKEY_FILE" && -r "$PUBKEY_FILE" ]] || die "无法读取公钥文件：$PUBKEY_FILE"
    candidate=$(awk 'NF && $1 !~ /^#/ {sub(/\r$/, ""); print; exit}' <"$PUBKEY_FILE")
  elif [[ -n "$PUBKEY_ARGUMENT" ]]; then
    candidate=$PUBKEY_ARGUMENT
  else
    read_tty 'SSH 公钥（直接回车检测已有密钥）: ' candidate
    if [[ -z "$candidate" ]]; then
      if [[ -f "$AUTHORIZED_KEYS" ]]; then
        fingerprints=$(ssh_public_key_fingerprints "$AUTHORIZED_KEYS" || true)
      fi
      if [[ -n "$fingerprints" ]]; then
        select_existing_keys "$fingerprints"
        if [[ "$REUSE_PUBLIC_KEY" == true ]]; then return 0; fi
      else
        log '未检测到有效 SSH 公钥。'
      fi
      read_tty '请输入新的 SSH 公钥: ' candidate
    fi
  fi
  while [[ "$candidate" == *$'\n'* ]] || ! ssh_public_key_fingerprints <<<"$candidate" >/dev/null; do
    if [[ -n "$PUBKEY_ARGUMENT" || -n "$PUBKEY_FILE" ]]; then
      die '显式提供的 SSH 公钥为空或无效。'
    fi
    warn 'SSH 公钥为空或无效，请重试。'
    read_tty '请输入新的 SSH 公钥: ' candidate
  done
  PUBLIC_KEY=${candidate%$'\r'}
}

install_selected_keys() {
  local line fp after session n=0 stage="$TMP_DIR/authorized-keys.new"
  local tmp="${AUTHORIZED_KEYS%/*}/.authorized_keys.404-tool.tmp"
  [[ "$(sha256sum -- "$AUTHORIZED_KEYS")" == "$SELECTED_KEYS_SHA256" ]] ||
    die '已确认复用的 SSH 公钥发生变化，请重新运行配置。'
  if ! session=$(audit_session_key) || [[ "$session" != "$SELECTED_SESSION_KEY" ]]; then
    die '当前 SSH 会话发生变化，请重新运行配置。'
  fi
  install -d -m 0700 "$BACKUP_DIR/ssh"
  cp -a -- "$AUTHORIZED_KEYS" "$BACKUP_DIR/ssh/authorized_keys"
  SSH_KEY_DIR_STATE=$(stat -c '%u:%g %a' -- "${AUTHORIZED_KEYS%/*}")
  SSH_KEYS_TX=true

  # Delete by line number from the original bytes, including a final unterminated line.
  while IFS= read -r line || [[ -n "$line" ]]; do
    n=$((n + 1))
    fp=$(ssh_public_key_fingerprints <<<"$line") || continue
    if [[ -n "$fp" ]] && grep -Fxq "$fp" <<<"$DELETE_KEY_FINGERPRINTS"; then
      printf '%sd\n' "$n"
    fi
  done < <(initial_key_lines "$BACKUP_DIR/ssh/authorized_keys") >"$TMP_DIR/authorized-keys.delete"
  sed -b -f "$TMP_DIR/authorized-keys.delete" -- "$BACKUP_DIR/ssh/authorized_keys" >"$stage"
  if ! after=$(ssh_public_key_fingerprints "$stage" | sort -u) ||
     [[ "$after" != "$REUSED_KEY_FINGERPRINTS" ]] || ! grep -Fxq "$session" <<<"$after"; then
    die '删除后的公钥校验失败，未修改 authorized_keys。'
  fi
  if ! make_mutable "$AUTHORIZED_KEYS" ||
     ! install -o root -g root -m 0600 -T -- "$stage" "$tmp" ||
     ! mv -fT -- "$tmp" "$AUTHORIZED_KEYS"; then
    rm -f -- "$tmp"
    die '替换 authorized_keys 失败。'
  fi
  if ! after=$(ssh_public_key_fingerprints "$AUTHORIZED_KEYS" | sort -u) ||
     [[ "$after" != "$REUSED_KEY_FINGERPRINTS" ]]; then
    die '替换后的公钥校验失败。'
  fi
  log "已删除 ${#DELETE_KEY_LABELS[@]} 把公钥：${DELETE_KEY_FINGERPRINTS//$'\n'/ }；保留 $(wc -l <<<"$after") 把"
}

install_authorized_key() {
  CURRENT_STEP='安装 SSH 公钥'
  if [[ "$REUSE_PUBLIC_KEY" == true ]]; then
    check_authorized_keys_path
    check_reused_key_permissions
    if [[ -n "$DELETE_KEY_FINGERPRINTS" ]]; then
      install_selected_keys
      return 0
    fi
    [[ -n "$REUSED_KEY_FINGERPRINTS" && "$(ssh_public_key_fingerprints "$AUTHORIZED_KEYS")" == "$REUSED_KEY_FINGERPRINTS" ]] ||
      die '已确认复用的 SSH 公钥发生变化，请重新运行配置。'
    return 0
  fi
  local fingerprint existing='' last_byte
  fingerprint=$(ssh_public_key_fingerprints <<<"$PUBLIC_KEY") || die 'SSH 公钥无法通过 ssh-keygen 校验。'
  check_authorized_keys_path
  if [[ -f "$AUTHORIZED_KEYS" ]]; then
    install -d -m 0700 "$BACKUP_DIR/ssh"
    cp -a -- "$AUTHORIZED_KEYS" "$BACKUP_DIR/ssh/authorized_keys"
    existing=$(ssh_public_key_fingerprints "$AUTHORIZED_KEYS" || true)
  fi
  if [[ -d "${AUTHORIZED_KEYS%/*}" ]]; then SSH_KEY_DIR_STATE=$(stat -c '%u:%g %a' -- "${AUTHORIZED_KEYS%/*}"); fi
  SSH_KEYS_TX=true
  install -d -o root -g root -m 0700 "${AUTHORIZED_KEYS%/*}"
  make_mutable "$AUTHORIZED_KEYS"
  touch "$AUTHORIZED_KEYS"
  chown root:root "$AUTHORIZED_KEYS"
  chmod 0600 "$AUTHORIZED_KEYS"
  if grep -Fqx "$fingerprint" <<<"$existing"; then
    log 'authorized_keys 已有相同公钥。'
  else
    last_byte=$(tail -c 1 -- "$AUTHORIZED_KEYS" | od -An -t u1)
    {
      if [[ -n "$last_byte" && ! "$last_byte" =~ ^[[:space:]]*10$ ]]; then printf '\n'; fi
      printf '%s\n' "$PUBLIC_KEY"
    } >>"$AUTHORIZED_KEYS"
    log "SSH 公钥已添加：$fingerprint"
  fi
}

rollback_ssh_keys() {
  [[ "$SSH_KEYS_TX" == true ]] || return 0
  SSH_KEYS_TX=false
  local mode owner directory="${AUTHORIZED_KEYS%/*}"
  make_mutable "$AUTHORIZED_KEYS"
  rm -f -- "$directory/.authorized_keys.404-tool.tmp"
  if [[ -f "$BACKUP_DIR/ssh/authorized_keys" ]]; then
    cp -a -- "$BACKUP_DIR/ssh/authorized_keys" "$AUTHORIZED_KEYS" || warn '无法恢复 authorized_keys。'
  else
    rm -f -- "$AUTHORIZED_KEYS" || warn '无法移除本次新建的 authorized_keys。'
  fi
  if [[ -n "$SSH_KEY_DIR_STATE" ]]; then
    IFS=' ' read -r owner mode <<<"$SSH_KEY_DIR_STATE"
    if ! chown "$owner" "$directory" || ! chmod "$mode" "$directory"; then warn '无法恢复 .ssh 权限。'; fi
  else
    rmdir -- "$directory" 2>/dev/null || true
  fi
}

ipv4_https_probe() {
  local provider=$1 host=$2 address=$3 result rc
  # Fixed IPs keep this probe independent of the system resolver. Disable curlrc and proxies,
  # keep the hostname in the URL for SNI and certificate checks. Any HTTP response proves the
  # HTTPS connection, including 400 from a bare DoH request.
  if result=$(curl --disable -4 --noproxy '*' --resolve "$host:443:$address" \
    --silent --show-error --output /dev/null --write-out '%{http_code}' \
    --connect-timeout 4 --max-time 6 "https://$host/dns-query" 2>&1); then
    if [[ "$result" =~ ^[1-5][0-9][0-9]$ ]]; then
      log "IPv4 HTTPS $provider: PASS (HTTP $result)"
      return 0
    fi
    warn "IPv4 HTTPS $provider: FAIL (no HTTP response: $result)"
  else
    rc=$?
    warn "IPv4 HTTPS $provider: FAIL (curl $rc: $result)"
  fi
  return 1
}

ipv4_https_works() {
  ipv4_https_probe Cloudflare cloudflare-dns.com 1.1.1.1 ||
    ipv4_https_probe Google dns.google 8.8.8.8
}

# Plain TCP check for a system that does not have curl yet (it cannot be installed without DNS).
ipv4_tcp_probe() {
  local provider=$1 address=$2
  # shellcheck disable=SC2016 # $1 is expanded by the inner bash on purpose.
  if timeout 6 bash -c 'exec 3<>"/dev/tcp/$1/443"' _ "$address" 2>/dev/null; then
    log "IPv4 TCP 443 $provider: PASS"
    return 0
  fi
  warn "IPv4 TCP 443 $provider: FAIL"
  return 1
}

ipv4_direct_reachable() {
  if command -v curl >/dev/null 2>&1; then
    ipv4_https_works
  else
    ipv4_tcp_probe Cloudflare 1.1.1.1 || ipv4_tcp_probe Google 8.8.8.8
  fi
}

system_dns_works() {
  if command -v timeout >/dev/null 2>&1; then
    timeout 20 getent ahostsv4 "$DNS_PROBE_HOST" >/dev/null 2>&1
  else
    getent ahostsv4 "$DNS_PROBE_HOST" >/dev/null 2>&1
  fi
}

dns_prompt_available() {
  ( : </dev/tty ) 2>/dev/null && ( : >/dev/tty ) 2>/dev/null
}

# lsattr flags of a regular file; empty for anything else or when lsattr is missing.
early_dns_flags() {
  local out
  [[ -f "$1" && ! -L "$1" ]] || return 0
  command -v lsattr >/dev/null 2>&1 || return 0
  out=$(lsattr -d -- "$1" 2>/dev/null) || return 0
  printf '%s\n' "${out%% *}"
}

# Put /etc/resolv.conf back exactly as backed up: content, existence, symlink and the
# i/a attributes. Returns non-zero (and says why) when anything could not be restored.
restore_early_dns_original() {
  local target=/etc/resolv.conf backup=$1 flags=$2 dir tmp want flag now ok=true
  dir=${target%/*}
  tmp="$dir/.resolv.conf.vps-init-restore.$$"
  if command -v chattr >/dev/null 2>&1; then chattr -i -a -- "$target" 2>/dev/null || true; fi
  if [[ -L "$backup/resolv.conf.symlink" ]]; then
    want=$(readlink "$backup/resolv.conf.symlink") || ok=false
    if [[ ! -L "$target" || "$(readlink "$target")" != "$want" ]]; then
      rm -f -- "$tmp" || ok=false
      if ln -s -- "$want" "$tmp" && mv -f -T -- "$tmp" "$target"; then :; else rm -f -- "$tmp"; ok=false; fi
    fi
    [[ -L "$target" && "$(readlink "$target")" == "$want" ]] || ok=false
  elif [[ -f "$backup/resolv.conf" ]]; then
    if mountpoint -q "$target" 2>/dev/null; then
      cat "$backup/resolv.conf" >"$target" || ok=false
    elif [[ -L "$target" || ! -f "$target" ]] || ! cmp -s -- "$backup/resolv.conf" "$target"; then
      if cp -a -- "$backup/resolv.conf" "$tmp" && mv -f -- "$tmp" "$target"; then :; else rm -f -- "$tmp"; ok=false; fi
    fi
    if [[ -L "$target" ]] || ! cmp -s -- "$backup/resolv.conf" "$target"; then ok=false; fi
  elif [[ -e "$backup/no-resolv-conf" ]]; then
    rm -f -- "$target" || ok=false
    if [[ -e "$target" || -L "$target" ]]; then ok=false; fi
  else
    ok=false
  fi
  for flag in i a; do
    if [[ "$flags" == *"$flag"* ]]; then
      if ! command -v chattr >/dev/null 2>&1 || ! chattr "+$flag" -- "$target" 2>/dev/null; then ok=false; fi
    fi
  done
  if [[ -n "$flags" ]]; then
    now=$(early_dns_flags "$target")
    for flag in i a; do
      if [[ "$flags" == *"$flag"* && "$now" != *"$flag"* ]]; then ok=false; fi
    done
  fi
  if [[ "$ok" != true ]]; then warn "未能完整恢复 $target（内容、链接或属性），请手动核对。"; fi
  [[ "$ok" == true ]]
}

# Write the new resolv.conf. Every step is checked explicitly (the caller runs this inside
# a condition, where errexit does not apply). A regular file is replaced by renaming a
# complete temporary file from the same directory, so a failed write never leaves an empty
# or missing resolv.conf.
early_dns_apply() {
  local target=$1 content=$2 flags=$3 tmp
  if [[ "$flags" == *i* || "$flags" == *a* ]]; then
    log "临时解除文件属性 i/a：$target"
    command -v chattr >/dev/null 2>&1 || return 1
    chattr -i -a -- "$target" || return 1
  fi
  if mountpoint -q "$target" 2>/dev/null; then
    cat "$content" >"$target" || return 1
    return 0
  fi
  tmp=$(mktemp "${target%/*}/.resolv.conf.vps-init.XXXXXXXX") || return 1
  if ! cat "$content" >"$tmp" || ! chmod 0644 "$tmp" || ! mv -f -- "$tmp" "$target"; then
    rm -f -- "$tmp"
    return 1
  fi
}

# Independent early repair: once it has succeeded it is deliberately not part of any
# rollback transaction, so a later failure never puts the broken resolver configuration
# back. Until it has succeeded, any failure restores the original and then exits.
early_repair_system_dns() {
  local target=/etc/resolv.conf staged="$TMP_DIR/resolv.conf.early" backup="$BACKUP_DIR/dns-precheck"
  local flags='' saved
  install -d -m 0700 "$backup"
  if [[ -L "$target" ]]; then
    saved="$backup/resolv.conf.symlink"
    ln -s -- "$(readlink "$target")" "$saved"
  elif [[ -e "$target" ]]; then
    saved="$backup/resolv.conf"
    cp -a -- "$target" "$saved"
  else
    saved="$backup/no-resolv-conf"
    : >"$saved"
  fi
  printf 'nameserver 127.0.0.1\nnameserver %s\noptions timeout:2 attempts:2\n' "$FALLBACK_DNS" >"$staged"
  flags=$(early_dns_flags "$target")
  if ! early_dns_apply "$target" "$staged" "$flags"; then
    if restore_early_dns_original "$backup" "$flags"; then
      die "无法写入备用 DNS；已恢复原 $target；备份在 $saved"
    fi
    die "无法写入备用 DNS，且未能完整恢复原 $target；原文件备份在 $saved"
  fi
  if ! system_dns_works; then
    if restore_early_dns_original "$backup" "$flags"; then
      die "已写入备用 DNS $FALLBACK_DNS，但仍无法解析 $DNS_PROBE_HOST（可能拦截了 UDP 53）。已恢复原 $target；备份在 $saved"
    fi
    die "已写入备用 DNS $FALLBACK_DNS，但仍无法解析 $DNS_PROBE_HOST，且未能完整恢复原 $target；原文件备份在 $saved"
  fi
  EARLY_DNS_FIXED=true
  EARLY_DNS_BACKUP=$saved
  log "已提前修复系统 DNS：写入 127.0.0.1 / $FALLBACK_DNS；原文件备份在 $saved"
}

# Runs after the lock is held and before the first apt or network use. A broken system resolver must not stop the
# installer, but a dead IPv4 network must be reported as such.
ensure_system_dns() {
  CURRENT_STEP='检查系统 DNS'
  system_dns_works && return 0
  warn "系统 DNS 无法解析 $DNS_PROBE_HOST，后续 apt 与下载都会失败。"
  if ! ipv4_direct_reachable; then
    die 'IPv4 网络不可用：不经过 DNS 直连 1.1.1.1 / 8.8.8.8 的 443 端口也不通。请检查服务器网络、网关和防火墙。'
  fi
  warn "IPv4 直连正常，故障在系统 DNS（resolv.conf 的 DNS 不应答，或只剩不可用的 127.0.0.1）。"
  warn "将先备份 /etc/resolv.conf，再写入 127.0.0.1 / $FALLBACK_DNS / options timeout:2 attempts:2（与初始化最终写入的内容相同），此修复不随后续回滚撤销。"
  if dns_prompt_available; then
    ask_yes_no '临时写入备用 DNS 以继续？' true ||
      die '已取消：系统 DNS 不可用，无法继续。未做任何修改。'
  else
    warn '没有可用的交互终端，自动写入备用 DNS 以继续。'
  fi
  early_repair_system_dns
}

ipv6_global_present() {
  ip -6 addr show scope global |
    awk '$1 == "inet6" && $2 ~ /^[23]/ && !/ (tentative|dadfailed|deprecated)( |$)/ { found=1 } END { exit !found }'
}

ipv6_route_present() {
  ip -6 route show table all default |
    awk '$1 == "default" && !/ (linkdown|dead)( |$)/ { found=1 } END { exit !found }'
}

ipv6_https_probe() {
  local provider=$1 host=$2 address=$3 result rc
  # Disable curlrc and proxies. Keep the hostname in the URL for SNI and certificate checks.
  # Any HTTP response proves the HTTPS connection, including 400 from a bare DoH request.
  if result=$(curl --disable -6 --noproxy '*' --resolve "$host:443:[$address]" \
    --silent --show-error --output /dev/null --write-out '%{http_code}' \
    --connect-timeout 4 --max-time 6 "https://$host/dns-query" 2>&1); then
    if [[ "$result" =~ ^[1-5][0-9][0-9]$ ]]; then
      log "IPv6 HTTPS $provider: PASS (HTTP $result)"
      return 0
    fi
    log "IPv6 HTTPS $provider: FAIL (no HTTP response: $result)"
  else
    rc=$?
    log "IPv6 HTTPS $provider: FAIL (curl $rc: $result)"
  fi
  return 1
}

ipv6_https_works() {
  local reachable=false
  ipv6_https_probe Cloudflare cloudflare-dns.com 2606:4700:4700::1111 && reachable=true
  ipv6_https_probe Google dns.google 2001:4860:4860::8888 && reachable=true
  [[ "$reachable" == true ]]
}

ipv6_configured_but_unreachable() {
  ipv6_global_present && ipv6_route_present && ! ipv6_https_works
}

detect_ipv6_stack() {
  local address=false route=false detail
  IPV6_UNREACHABLE=false
  NETWORK_STACK=ipv4
  if detail=$(ipv6_global_present 2>&1); then
    address=true
    log 'IPv6 Global Address: PASS'
  else
    log "IPv6 Global Address: FAIL (${detail:-no usable global unicast address})"
  fi
  if detail=$(ipv6_route_present 2>&1); then
    route=true
    log 'IPv6 Default Route: PASS'
  else
    log "IPv6 Default Route: FAIL (${detail:-no usable default route})"
  fi
  if [[ "$address" == true && "$route" == true ]]; then
    if ipv6_https_works; then
      NETWORK_STACK=dual
    else
      IPV6_UNREACHABLE=true
    fi
  else
    log 'IPv6 HTTPS Cloudflare: FAIL (skipped: address or default route unavailable)'
    log 'IPv6 HTTPS Google: FAIL (skipped: address or default route unavailable)'
  fi
  if [[ "$NETWORK_STACK" == ipv4 ]]; then
    log '未检测到可用的 IPv6，按 IPv4-only 处理（正常结果，不是错误）'
  fi
}

ipv6_probe_keys() {
  local path
  # Writing conf/all affects every interface. Touch only disabled interfaces so
  # the original per-interface state can be restored without disturbing live links.
  for path in /proc/sys/net/ipv6/conf/*/disable_ipv6; do
    [[ -e "$path" && "$path" != */all/* && "$path" != */default/* ]] || continue
    printf '%s\n' "${path#/proc/sys/}"
  done
}

enable_ipv6_for_probe() {
  local key value
  while IFS= read -r key; do
    if value=$(sysctl -n "$key" 2>/dev/null) && [[ "$value" == 1 ]]; then
      # Register before the write so a signal between commands still restores it.
      IPV6_PROBE_CHANGED+=("$key")
      if ! sysctl -q -w "$key=0"; then warn "IPv6 probe could not enable $key"; fi
    fi
  done < <(ipv6_probe_keys)
  if (( ${#IPV6_PROBE_CHANGED[@]} )); then sleep 3; fi
}

restore_ipv6_probe_state() {
  local key
  local -a failed=()
  for key in "${IPV6_PROBE_CHANGED[@]}"; do
    if [[ "$(sysctl -n "$key" 2>/dev/null)" != 1 ]] && ! sysctl -q -w "$key=1"; then
      warn "IPv6 probe could not restore $key"
      failed+=("$key")
    fi
  done
  IPV6_PROBE_CHANGED=("${failed[@]}")
  (( ${#failed[@]} == 0 ))
}

ssh_session_uses_ipv6() {
  local local_addr=''
  [[ -n "${SSH_CONNECTION:-}" ]] || return 1
  local_addr=$(awk '{print $3}' <<<"$SSH_CONNECTION")
  # A dual-stack socket can represent an IPv4 session as an IPv4-mapped address.
  [[ "$local_addr" == *:* && "${local_addr,,}" != ::ffff:*.* ]]
}

detect_network_stack() {
  CURRENT_STEP='检测网络栈'
  case "$NETWORK_REQUEST" in
    ipv4) NETWORK_STACK='ipv4' ;;
    dual) NETWORK_STACK='dual' ;;
    auto)
      if [[ "$NETWORK_POLICY_CHANGED" == false && "$CONTAINER_KIND" == none ]] &&
        ! ssh_session_uses_ipv6 && ! ipv6_global_present 2>/dev/null &&
        { managed_ipv6_policy "$NETWORK_SYSCTL" || legacy_ipv6_unit_managed || legacy_ipv6_sysctl_managed; }; then
        enable_ipv6_for_probe
      fi
      detect_ipv6_stack
      restore_ipv6_probe_state || die '无法恢复 IPv6 探测前的接口状态。'
      log "Selected Network Stack: $NETWORK_STACK"
      ;;
  esac
  if [[ "$NETWORK_REQUEST" == ipv4 ]] && ssh_session_uses_ipv6; then
    die '当前 SSH 会话正在通过 IPv6；为避免断线，拒绝关闭 IPv6。请先用 IPv4 SSH 登录后重跑。'
  fi
  log "网络模式：$NETWORK_STACK（请求：$NETWORK_REQUEST）"
}

# Open /dev/tty for real: the permission bits say nothing about a controlling terminal.
tty_available() {
  { : </dev/tty && : >>/dev/tty; } 2>/dev/null
}

systemd_sysctl_path() {
  local path
  for path in /usr/lib/systemd/systemd-sysctl /lib/systemd/systemd-sysctl; do
    if [[ -x "$path" ]]; then printf '%s\n' "$path"; return 0; fi
  done
  return 1
}

ipv6_kernel_present() {
  [[ -d /proc/sys/net/ipv6 ]]
}

# What would a reboot leave in net.ipv6.conf.{all,default}.disable_ipv6?
# systemd-sysctl itself evaluates the real configuration (all search paths,
# masking, wildcards, ordering) inside a throw-away network namespace, so the
# host is never touched. Prints on, off, kernel-off or unknown.
# Interface-specific keys have no device in the namespace and cannot be judged;
# lo is irrelevant because nothing here depends on ::1.
ipv6_boot_state() {
  local tool out inner
  # shellcheck disable=SC2016 # Evaluated by sh inside the namespace, not here.
  inner='
base=/proc/sys/net/ipv6/conf
for k in all default; do
  echo 0 >"$base/$k/disable_ipv6" || exit 3
  [ "$(cat "$base/$k/disable_ipv6")" = 0 ] || exit 3
done
"$1" --prefix=net.ipv6.conf >/dev/null 2>&1 || exit 4
printf "all=%s default=%s\n" "$(cat "$base/all/disable_ipv6")" "$(cat "$base/default/disable_ipv6")"
'
  if ! ipv6_kernel_present; then printf 'kernel-off\n'; return 0; fi
  if ! command -v unshare >/dev/null 2>&1 || ! tool=$(systemd_sysctl_path); then printf 'unknown\n'; return 0; fi
  if ! out=$(unshare --net -- sh -c "$inner" _ "$tool" 2>/dev/null); then printf 'unknown\n'; return 0; fi
  if [[ "$out" =~ ^all=([01])\ default=([01])$ ]]; then
    if [[ "${BASH_REMATCH[1]}${BASH_REMATCH[2]}" == 00 ]]; then printf 'on\n'; else printf 'off\n'; fi
  else
    printf 'unknown\n'
  fi
}

# Display only: the settings systemd-sysctl would apply, as "file: line". Never used for decisions.
ipv6_boot_disable_lines() {
  local tool
  tool=$(systemd_sysctl_path) || return 0
  "$tool" --cat-config 2>/dev/null | awk '
    /^# \// { file = substr($0, 3); next }
    /^[[:space:]]*[#;]/ { next }
    /disable_ipv6[[:space:]]*=[[:space:]]*1/ { printf "%s: %s\n", file, $0 }
  ' || true
}

auto_restore_policy_file() {
  managed_ipv6_policy "$1" && grep -Fxq "$AUTO_RESTORE_MARK" "$1"
}

# Policy files that Auto removes while migrating this script's older versions.
# The file written for "restore IPv6" must survive later Auto runs.
migratable_ipv6_policy() {
  managed_ipv6_policy "$1" || return 1
  if [[ "$NETWORK_REQUEST" == auto ]] && auto_restore_policy_file "$1"; then return 1; fi
  return 0
}

# Older managed settings that Auto removes later also show up in the boot state,
# so a check made before that migration cannot be trusted.
auto_will_migrate_ipv6_policy() {
  if migratable_ipv6_policy "$NETWORK_SYSCTL" && grep -Eq 'disable_ipv6[[:space:]]*=[[:space:]]*1' "$NETWORK_SYSCTL"; then return 0; fi
  legacy_ipv6_sysctl_managed
}

# Runs while choices are collected so the answer is part of the single confirmation.
collect_ipv6_boot_policy() {
  local line choice=''
  IPV6_BOOT_STATE='unknown'
  IPV6_RESTORE_CHOICE=''
  IPV6_BOOT_LINES=()
  [[ "$NETWORK_REQUEST" == auto && "$BASE_ONLY" == false ]] || return 0
  if auto_will_migrate_ipv6_policy; then
    IPV6_BOOT_STATE='pending'
    return 0
  fi
  IPV6_BOOT_STATE=$(ipv6_boot_state)
  case "$IPV6_BOOT_STATE" in
    on) return 0 ;;
    unknown)
      warn '无法判断重启后的 IPv6 状态（缺少 unshare/systemd-sysctl 或运行受限）；按探测结果继续。'
      return 0 ;;
    kernel-off)
      warn '内核层面已禁用 IPv6（/proc/sys/net/ipv6 不存在）；按 ipv4 处理。'
      return 0 ;;
  esac
  warn '重启后 IPv6 会被现有 sysctl 配置关闭（只判断 all/default；具体网卡名的设置无法判断）。相关配置（不一定都是最终生效值）：'
  while IFS= read -r line; do
    IPV6_BOOT_LINES+=("$line")
    printf '  %s\n' "$line" >&2
  done < <(ipv6_boot_disable_lines)
  if [[ -e "$NETWORK_SYSCTL" || -L "$NETWORK_SYSCTL" ]] && ! managed_ipv6_policy "$NETWORK_SYSCTL"; then
    IPV6_RESTORE_CHOICE=keep
    warn "$NETWORK_SYSCTL 不是脚本管理的文件，无法用脚本覆盖；保留，Auto 按 IPv4 处理。"
    return 0
  fi
  if [[ "$NETWORK_REQUEST_SET" == false ]] && tty_available; then
    while true; do
      if ui_tty_writable; then
        ui_use_target tty
        {
          printf '\n'
          ui_box_top '重启后 IPv6'
          ui_menu_item 1 '恢复 IPv6：写入脚本管理的 /etc/sysctl.d/99-vps-init-network.conf 覆盖上述设置（不修改原有文件）'
          ui_menu_item 2 '保留，Auto 按 IPv4 处理（默认）'
          ui_box_bottom
        } >/dev/tty
        ui_use_target out
      fi
      read_tty '请选择 [1-2]: ' choice
      case "${choice:-2}" in
        1) IPV6_RESTORE_CHOICE=restore; break ;;
        2) IPV6_RESTORE_CHOICE=keep; break ;;
        *) warn '无效选择。' ;;
      esac
    done
  else
    IPV6_RESTORE_CHOICE=keep
    warn '无交互选择：默认保留这些设置，Auto 按 IPv4 处理。'
  fi
}

restore_ipv6_runtime() {
  local key value
  if [[ "$IPV6_OLD_ALL" =~ ^[01]$ ]]; then
    sysctl -q -w "net.ipv6.conf.all.disable_ipv6=$IPV6_OLD_ALL" >/dev/null 2>&1 || warn '无法恢复 net.ipv6.conf.all.disable_ipv6'
  fi
  if [[ "$IPV6_OLD_DEFAULT" =~ ^[01]$ ]]; then
    sysctl -q -w "net.ipv6.conf.default.disable_ipv6=$IPV6_OLD_DEFAULT" >/dev/null 2>&1 || true
  fi
  for key in "${!IPV6_OLD_INTERFACES[@]}"; do
    value=${IPV6_OLD_INTERFACES[$key]}
    if [[ "$(sysctl -n "$key" 2>/dev/null)" != "$value" ]]; then
      sysctl -q -w "$key=$value" >/dev/null 2>&1 || warn "无法恢复 $key"
    fi
  done
}

write_ipv6_restore_policy() {
  # Debian 13 ships its sysctl defaults under /usr/lib; /etc/sysctl.d may not exist yet.
  ensure_dir "${NETWORK_SYSCTL%/*}"
  cat >"$NETWORK_SYSCTL" <<EOF
# Managed by 404-tool
$AUTO_RESTORE_MARK
net.ipv6.conf.all.disable_ipv6 = 0
net.ipv6.conf.default.disable_ipv6 = 0
net.ipv6.conf.lo.disable_ipv6 = 0
EOF
  chmod 0644 "$NETWORK_SYSCTL"
}

# Writes the script's own override and proves with systemd-sysctl that it wins.
restore_ipv6_boot_policy() {
  local scope out state line before=''
  if [[ -e "$NETWORK_SYSCTL" || -L "$NETWORK_SYSCTL" ]] && ! managed_ipv6_policy "$NETWORK_SYSCTL"; then
    warn "$NETWORK_SYSCTL 已变为非脚本管理的文件，不覆盖；保留，按 ipv4 处理。"
    IPV6_BOOT_RESULT='仍禁用'
    IPV6_FORCE_IPV4=true
    return 0
  fi
  if [[ "$NETWORK_POLICY_CHANGED" != true ]]; then backup_network_policy; fi
  IPV6_OLD_ALL=$(sysctl -n net.ipv6.conf.all.disable_ipv6 2>/dev/null || true)
  # A file left by an earlier run must survive a failed attempt: keep a copy before writing.
  if [[ -f "$NETWORK_SYSCTL" ]]; then
    before="$BACKUP_DIR/dns/network-sysctl.before-restore"
    install -d -m 0700 "$BACKUP_DIR/dns"
    cp -a -- "$NETWORK_SYSCTL" "$before"
  fi
  make_mutable "$NETWORK_SYSCTL"
  write_ipv6_restore_policy
  for scope in all default lo; do
    if ! out=$(sysctl -w "net.ipv6.conf.$scope.disable_ipv6=0" 2>&1); then
      warn "恢复 IPv6 运行时开关失败（$scope）：$out"
    fi
  done
  sleep 3
  state=$(ipv6_boot_state)
  case "$state" in
    on)
      IPV6_BOOT_RESULT='已恢复'
      IPV6_RESTORED=true
      log "已写入 $NETWORK_SYSCTL；重启后 IPv6 不再被关闭，原有文件未修改。" ;;
    unknown)
      IPV6_BOOT_RESULT='已写入、未验证'
      IPV6_WRITTEN_UNVERIFIED=true
      warn "已写入 $NETWORK_SYSCTL，但无法用 systemd-sysctl 验证效果；不能确认 IPv6 已恢复，重启后请核对。" ;;
    *)
      # A later file still wins: undo our change and fall back to ipv4.
      # Restore what was there before; only a file created by this attempt is removed.
      if [[ -n "$before" ]]; then
        cat "$before" >"$NETWORK_SYSCTL"
      else
        rm -f -- "$NETWORK_SYSCTL"
      fi
      restore_ipv6_runtime
      IPV6_BOOT_RESULT='仍禁用'
      IPV6_FORCE_IPV4=true
      warn '脚本的覆盖文件没有生效（有排序更靠后的配置覆盖了它），已撤销；相关配置（不一定都是最终生效值），均未被修改：'
      while IFS= read -r line; do printf '  %s\n' "$line" >&2; done < <(ipv6_boot_disable_lines)
      warn '保留，按 ipv4 处理。' ;;
  esac
}

# After migrating this script's older policy files: look again, never change files silently.
apply_ipv6_boot_policy() {
  CURRENT_STEP='复查重启后 IPv6'
  local state
  IPV6_FORCE_IPV4=false
  IPV6_RESTORED=false
  IPV6_WRITTEN_UNVERIFIED=false
  IPV6_BOOT_RESULT=''
  [[ "$NETWORK_REQUEST" == auto ]] || return 0
  if [[ "$IPV6_RESTORE_CHOICE" == restore ]]; then
    restore_ipv6_boot_policy
    return 0
  fi
  state=$(ipv6_boot_state)
  case "$state" in
    on) IPV6_BOOT_RESULT='无需处理' ;;
    unknown) IPV6_BOOT_RESULT='无法判断' ;;
    kernel-off)
      IPV6_BOOT_RESULT='仍禁用（内核已禁用）'
      IPV6_FORCE_IPV4=true ;;
    *)
      IPV6_BOOT_RESULT='仍禁用'
      IPV6_FORCE_IPV4=true
      warn '重启后 IPv6 会被现有 sysctl 配置关闭；未选择恢复，不改动任何文件，按 ipv4 处理。' ;;
  esac
}

# After the connectivity probe: configuration and probing are reported separately.
finalize_ipv6_stack() {
  [[ "$NETWORK_REQUEST" == auto ]] || return 0
  IPV6_PROBE_RESULT=$NETWORK_STACK
  if [[ "$IPV6_UNREACHABLE" == true && "$IPV6_FORCE_IPV4" != true ]]; then
    warn 'IPv6 有地址和默认路由但访问不通（常见于商家下发 RA 但未开通）；Auto 不会关闭 IPv6，系统仍可能优先走这条 IPv6 而卡顿。建议重新运行并选择 IPv4-only，或加参数 --network-stack ipv4。'
  elif [[ "$IPV6_RESTORED" == true && "$NETWORK_STACK" == ipv4 ]]; then
    warn 'IPv6 已恢复但当前探测未通过：本次按 ipv4 处理；IPv6 地址可能要等网络服务重新初始化或重启后才出现。'
  fi
  if [[ "$IPV6_WRITTEN_UNVERIFIED" == true && "$NETWORK_STACK" == ipv4 ]]; then
    warn 'IPv6 覆盖文件已写入但未验证，且当前探测未通过：本次按 ipv4 处理；重启后请核对 IPv6 状态。'
  fi
  if [[ "$IPV6_FORCE_IPV4" == true && "$NETWORK_STACK" == dual ]]; then
    NETWORK_STACK=ipv4
    warn '重启后 IPv6 仍会被关闭，网络栈按 ipv4 处理。'
  fi
}

ipv6_report_lines() {
  local line
  [[ -n "$IPV6_BOOT_RESULT" ]] || return 0
  printf '重启后 IPv6 : %s\n当前探测     : %s\n' "$IPV6_BOOT_RESULT" "${IPV6_PROBE_RESULT:-未探测}"
  if [[ "$IPV6_WRITTEN_UNVERIFIED" == true ]]; then
    printf '覆盖文件     : 已写入 %s，效果未验证\n' "$NETWORK_SYSCTL"
  fi
  if [[ "$IPV6_RESTORED" == true && ${#IPV6_BOOT_LINES[@]} -gt 0 ]]; then
    printf '已被脚本配置覆盖（%s）。相关配置（不一定都是最终生效值），原文件未修改：\n' "$NETWORK_SYSCTL"
    for line in "${IPV6_BOOT_LINES[@]}"; do printf '  %s\n' "$line"; done
  fi
}

managed_ipv6_policy() {
  [[ -f "$1" && ! -L "$1" ]] || return 1
  awk '
    NR == 1 && /^# Managed by (404-tool|404-vps-tools|vps-init\.sh|404notfound)/ { managed=1 }
    /^[[:space:]]*($|#)/ { next }
    /^[[:space:]]*net\.ipv6\.conf\.(all|default|lo)\.disable_ipv6[[:space:]]*=[[:space:]]*[01][[:space:]]*$/ { next }
    { invalid=1 }
    END { exit !(managed && !invalid) }
  ' "$1"
}

legacy_ipv6_unit_managed() {
  [[ -f "$LEGACY_NETWORK_UNIT" && ! -L "$LEGACY_NETWORK_UNIT" ]] &&
    grep -Eq '^Description=Apply (404-tool|404-vps-tools|404notfound) IPv4-only network stack$' "$LEGACY_NETWORK_UNIT"
}

managed_ipv4_policy_file() {
  [[ -f "$1" && ! -L "$1" ]] &&
    grep -Eq '^# Managed by (404-tool|404-vps-tools|vps-init\.sh): IPv4-only policy$' "$1"
}

install_ipv4_policy() {
  local path staged
  for path in "${IPV4_POLICY_FILES[@]}"; do
    ensure_dir "${path%/*}"
    make_mutable "$path"
  done
  staged=$(mktemp -d "$TMP_DIR/ipv4-policy.XXXXXXXX")
  cat >"$staged/helper" <<'IPV4_HELPER'
#!/bin/bash
# Managed by 404-tool: IPv4-only policy
set -Eeuo pipefail
export LC_ALL=C

# Keep ifupdown's inet6 static and DHCPv6 methods working. They need IPv6
# temporarily for the original configuration to complete.
if [[ "${1:-}" == --ifup ]]; then
  [[ "${ADDRFAM:-}" == inet6 && -n "${IFACE:-}" && "$IFACE" != */* ]] || exit 0
  exec 9>/run/lock/vps-init-ipv4-only.lock
  flock -w 5 9 || exit 0
  key="net/ipv6/conf/$IFACE/disable_ipv6"
  if [[ "$(sysctl -n "$key" 2>/dev/null)" == 1 ]]; then
    sysctl -q -w "$key=0" || :
  fi
  exit 0
fi

status=0
if [[ "${1:-}" != --check ]]; then
  exec 9>/run/lock/vps-init-ipv4-only.lock
  flock 9
  # A timer can fire during a hotplug ifup, not just during boot.
  if pgrep -x ifup >/dev/null; then
    printf 'IPv4-only deferred while ifupdown configures interfaces.\n' >&2
    exit 0
  fi
  # A device created during the scan inherits the policy from default.
  for scope in default all; do
    key="net/ipv6/conf/$scope/disable_ipv6"
    if [[ "$(sysctl -n "$key" 2>/dev/null)" != 1 ]]; then
      sysctl -q -w "$key=1" || status=1
    fi
  done
  for node in /proc/sys/net/ipv6/conf/*/disable_ipv6; do
    [[ -e "$node" && "$node" != */all/* && "$node" != */default/* ]] || continue
    key=${node#/proc/sys/}
    if [[ "$(sysctl -n "$key" 2>/dev/null)" != 1 ]]; then
      sysctl -q -w "$key=1" || { [[ ! -e "$node" ]] || status=1; }
    fi
  done
fi

nodes=(/proc/sys/net/ipv6/conf/{all,default,lo}/disable_ipv6)
for node in /proc/sys/net/ipv6/conf/*/disable_ipv6; do
  [[ -e "$node" && "$node" != */all/* && "$node" != */default/* && "$node" != */lo/* ]] || continue
  nodes+=("$node")
done
for node in "${nodes[@]}"; do
  key=${node#/proc/sys/}
  if ! value=$(sysctl -n "$key" 2>&1) || [[ "$value" != 1 ]]; then
    printf '%s: expected disable_ipv6=1, got %s\n' "${key%/disable_ipv6}" "${value:-unknown}" >&2
    status=1
  fi
done
for check in address route; do
  if [[ "$check" == address ]]; then
    args=(address show)
  else
    args=(route show table all exact ::/0)
  fi
  if ! out=$(ip -o -6 "${args[@]}" 2>&1); then
    printf 'Cannot check IPv6 %s: %s\n' "$check" "$out" >&2
    status=1
    continue
  fi
  # Nexthop-backed RA defaults can survive disable_ipv6, and "ip route
  # flush" can fail to replay their attributes as a delete request. Delete
  # by route selectors instead of replaying nexthop or gateway attributes.
  if [[ "$check" == route && -n "$out" && "${1:-}" != --check ]] && (( status == 0 )); then
    while IFS= read -r route; do
      read -r -a fields <<<"$route"
      selectors=()
      for ((i=0; i+1<${#fields[@]}; i++)); do
        case "${fields[i]}" in
          table|from|metric) selectors+=("${fields[i]}" "${fields[i+1]}"); ((i+=1)) ;;
          dev|via|proto|nhid|expires|pref) ((i+=1)) ;;
          nexthop) break ;;
        esac
      done
      ip -6 route del default "${selectors[@]}" || status=1
    done <<<"$out"
    if ! out=$(ip -o -6 "${args[@]}" 2>&1); then
      printf 'Cannot recheck IPv6 routes: %s\n' "$out" >&2
      status=1
      continue
    fi
  fi
  if [[ -n "$out" ]]; then
    printf 'IPv6 %s still present:\n%s\n' "$check" "$out" >&2
    status=1
  fi
done
exit "$status"
IPV4_HELPER
  cat >"$staged/service" <<EOF
# Managed by 404-tool: IPv4-only policy
[Unit]
Description=Enforce IPv4-only on network interfaces
After=systemd-sysctl.service network.target networking.service systemd-networkd.service NetworkManager.service
ConditionPathIsReadWrite=/proc/sys/net/ipv6/conf/default/disable_ipv6
ConditionCapability=CAP_NET_ADMIN

[Service]
Type=oneshot
TimeoutStartSec=10s
ExecStart=$IPV4_POLICY_HELPER
EOF
  cat >"$staged/timer" <<'EOF'
# Managed by 404-tool: IPv4-only policy
[Unit]
Description=Reapply IPv4-only after network interfaces are configured

[Timer]
OnActiveSec=1s
OnUnitInactiveSec=1h
AccuracySec=1min

[Install]
WantedBy=timers.target
EOF
  install -m 0755 -- "$staged/helper" "$IPV4_POLICY_HELPER"
  install -m 0644 -- "$staged/service" "$IPV4_POLICY_SERVICE"
  install -m 0644 -- "$staged/timer" "$IPV4_POLICY_TIMER"
  printf '#!/bin/bash\n# Managed by 404-tool: IPv4-only policy\nset -Eeuo pipefail\nexec %q --ifup\n' "$IPV4_POLICY_HELPER" >"$staged/ifup"
  install -m 0755 -- "$staged/ifup" "$IPV4_POLICY_IFUP"
  systemctl daemon-reload
}

verify_ipv4_policy() {
  local out
  if out=$("$IPV4_POLICY_HELPER" --check 2>&1); then
    IPV4_POLICY_STATUS='PASS（逐接口已禁用，无 IPv6 地址或默认路由）'
  else
    IPV4_POLICY_STATUS='FAIL（内核 IPv6 未完全禁用，SmartDNS 仍为 A only）'
    warn "$out"
  fi
  log "IPv4-only 内核核验：$IPV4_POLICY_STATUS"
}

backup_network_policy() {
  local key value path
  if [[ -e "$NETWORK_SYSCTL" || -L "$NETWORK_SYSCTL" ]]; then cp -a "$NETWORK_SYSCTL" "$BACKUP_DIR/dns/network-sysctl"; fi
  for path in "${IPV4_POLICY_FILES[@]}"; do
    if managed_ipv4_policy_file "$path"; then cp -a -- "$path" "$BACKUP_DIR/dns/${path##*/}"; fi
  done
  if [[ -f "$IPV4_POLICY_TIMER" ]]; then
    if systemctl is-enabled --quiet "${IPV4_POLICY_TIMER##*/}"; then IPV4_TIMER_WAS_ENABLED=true; fi
    if systemctl is-active --quiet "${IPV4_POLICY_TIMER##*/}"; then IPV4_TIMER_WAS_ACTIVE=true; fi
  fi
  IPV6_OLD_DEFAULT=$(sysctl -n net.ipv6.conf.default.disable_ipv6 2>/dev/null || true)
  while IFS= read -r key; do
    if value=$(sysctl -n "$key" 2>/dev/null) && [[ "$value" =~ ^[01]$ ]]; then
      IPV6_OLD_INTERFACES["$key"]=$value
    fi
  done < <(ipv6_probe_keys)
  NETWORK_POLICY_CHANGED=true
}

rollback_network_policy() {
  local path saved reload=false
  if managed_ipv4_policy_file "$IPV4_POLICY_TIMER"; then
    systemctl disable --now "${IPV4_POLICY_TIMER##*/}" || warn "无法停止 $IPV4_POLICY_TIMER"
    systemctl stop "${IPV4_POLICY_SERVICE##*/}" || warn "无法停止 $IPV4_POLICY_SERVICE"
  fi
  for path in "${IPV4_POLICY_FILES[@]}"; do
    saved="$BACKUP_DIR/dns/${path##*/}"
    if [[ -f "$saved" ]]; then
      cp -a -- "$saved" "$path" || warn "无法恢复 $path"
      reload=true
    elif managed_ipv4_policy_file "$path"; then
      rm -f -- "$path" || warn "无法移除 $path"
      reload=true
    fi
  done
  if [[ -L "$BACKUP_DIR/dns/network-sysctl" ]]; then
    : # Auto did not modify this provider-owned link.
  elif [[ -f "$BACKUP_DIR/dns/network-sysctl" ]]; then
    cp -a -- "$BACKUP_DIR/dns/network-sysctl" "$NETWORK_SYSCTL" || warn "无法恢复 $NETWORK_SYSCTL"
  else
    rm -f -- "$NETWORK_SYSCTL" || warn "无法移除 $NETWORK_SYSCTL"
  fi
  restore_ipv6_runtime
  if [[ "$reload" == true ]]; then
    systemctl daemon-reload || warn '无法重载 systemd 配置。'
    if [[ "$IPV4_TIMER_WAS_ENABLED" == true ]]; then systemctl enable "${IPV4_POLICY_TIMER##*/}" || warn "无法启用 $IPV4_POLICY_TIMER"; fi
    if [[ "$IPV4_TIMER_WAS_ACTIVE" == true ]]; then systemctl start "${IPV4_POLICY_TIMER##*/}" || warn "无法启动 $IPV4_POLICY_TIMER"; fi
  fi
  NETWORK_POLICY_CHANGED=false
}

apply_network_stack() {
  CURRENT_STEP='应用网络栈'
  local scope out path had_policy=false restore_runtime=false
  local -a policy_files=()
  if [[ "$NETWORK_REQUEST" == ipv4 ]] && ssh_session_uses_ipv6; then
    die '当前 SSH 会话正在通过 IPv6；为避免断线，拒绝关闭 IPv6。'
  fi
  for path in "${IPV4_POLICY_FILES[@]}"; do
    [[ -e "$path" || -L "$path" ]] || continue
    managed_ipv4_policy_file "$path" || die "$path 不是脚本管理的 IPv4-only 配置。"
    policy_files+=("$path")
    had_policy=true
  done
  if [[ -e "$NETWORK_SYSCTL" || -L "$NETWORK_SYSCTL" ]] && ! managed_ipv6_policy "$NETWORK_SYSCTL"; then
    if [[ "$NETWORK_REQUEST" != auto ]]; then die "$NETWORK_SYSCTL 不是脚本管理的配置。"; fi
    warn "保留非脚本管理的 $NETWORK_SYSCTL"
  fi
  if [[ "$NETWORK_REQUEST" == auto ]]; then
    [[ "$had_policy" == true ]] || migratable_ipv6_policy "$NETWORK_SYSCTL" ||
      legacy_ipv6_unit_managed || legacy_ipv6_sysctl_managed || return 0
  fi
  backup_network_policy
  if [[ "$had_policy" == true ]] || legacy_ipv6_unit_managed || legacy_ipv6_sysctl_managed; then
    restore_runtime=true
  fi
  if managed_ipv4_policy_file "$IPV4_POLICY_TIMER"; then
    systemctl disable --now "${IPV4_POLICY_TIMER##*/}"
  fi
  if managed_ipv4_policy_file "$IPV4_POLICY_SERVICE"; then
    systemctl stop "${IPV4_POLICY_SERVICE##*/}"
  fi
  if migratable_ipv6_policy "$NETWORK_SYSCTL"; then
    if grep -Eq 'disable_ipv6[[:space:]]*=[[:space:]]*1[[:space:]]*$' "$NETWORK_SYSCTL"; then restore_runtime=true; fi
    make_mutable "$NETWORK_SYSCTL"
    rm -f -- "$NETWORK_SYSCTL"
  fi
  if [[ "$NETWORK_REQUEST" == ipv4 ]]; then
    install_ipv4_policy
    if ! out=$("$IPV4_POLICY_HELPER" 2>&1); then warn "$out"; fi
    systemctl enable --now "${IPV4_POLICY_TIMER##*/}"
    return 0
  fi
  if [[ "$had_policy" == true ]]; then
    for path in "${policy_files[@]}"; do make_mutable "$path"; done
    rm -f -- "${policy_files[@]}"
    systemctl daemon-reload
  fi
  if [[ "$NETWORK_REQUEST" == auto ]]; then
    log "Auto 正在迁移脚本管理的 IPv6 策略；备份=$BACKUP_DIR"
    [[ "$restore_runtime" == true ]] || return 0
  else
    ensure_dir "${NETWORK_SYSCTL%/*}"
    cat >"$NETWORK_SYSCTL" <<EOF
# Managed by 404-tool
net.ipv6.conf.all.disable_ipv6 = 0
net.ipv6.conf.default.disable_ipv6 = 0
net.ipv6.conf.lo.disable_ipv6 = 0
EOF
  fi
  for scope in all default lo; do
    if ! out=$(sysctl -w "net.ipv6.conf.$scope.disable_ipv6=0" 2>&1); then
      warn "恢复 IPv6 能力失败（$scope）：$out"
    fi
  done
  if [[ "$restore_runtime" == true ]] && ! ipv6_global_present; then
    warn '原始 IPv6 配置已保留；静态地址和 DHCPv6 可能需等到网络服务下次初始化或计划重启后恢复。'
  fi
}

legacy_ipv6_sysctl_managed() {
  managed_ipv6_policy "$LEGACY_IPV6_SYSCTL" ||
    { [[ -f "$LEGACY_IPV6_SYSCTL" && ! -L "$LEGACY_IPV6_SYSCTL" ]] && legacy_ipv6_unit_managed &&
      awk '
        /^[[:space:]]*($|#)/ { next }
        /^[[:space:]]*net\.ipv6\.conf\.(all|default|lo)\.disable_ipv6[[:space:]]*=[[:space:]]*1[[:space:]]*$/ { found=1; next }
        { invalid=1 }
        END { exit !(found && !invalid) }
      ' "$LEGACY_IPV6_SYSCTL"; }
}

configure_chrony() {
  CURRENT_STEP='配置 Chrony'
  systemctl enable chrony.service >/dev/null 2>&1 || true
  if ! systemctl restart chrony.service; then
    if [[ "$CONTAINER_KIND" != none ]]; then
      warn "容器（$CONTAINER_KIND）内 Chrony 启动失败；继续安装。"
    else
      die 'Chrony 启动失败。'
    fi
  fi
}

sysctl_try() {
  local key=$1 value=$2 out=''
  if out=$(sysctl -w "$key=$value" 2>&1); then return 0; fi
  if grep -Eqi 'permission denied|operation not permitted|read-only|unknown key|cannot stat' <<<"$out"; then
    warn "$key 无法应用：$out"
    return 1
  fi
  die "sysctl $key 失败：$out"
}

configure_tcp_tuning() {
  CURRENT_STEP='配置 TCP/BBR'
  local available bbr=false
  if command -v tcpfit >/dev/null 2>&1; then
    tcpfit rollback || die 'tcpfit rollback 失败；为避免叠加未知旧调优，停止继续。'
  fi
  reject_symlink "$TCP_SYSCTL"
  reject_symlink "$BBR_MODULES"
  # Minimal Debian 13 installs may not have /etc/sysctl.d yet.
  ensure_dir "${TCP_SYSCTL%/*}"
  make_mutable "$TCP_SYSCTL"
  make_mutable "$BBR_MODULES"
  available=$(sysctl -n net.ipv4.tcp_available_congestion_control 2>/dev/null || true)
  if [[ " $available " != *' bbr '* ]]; then
    modprobe tcp_bbr >/dev/null 2>&1 || true
    available=$(sysctl -n net.ipv4.tcp_available_congestion_control 2>/dev/null || true)
  fi
  [[ " $available " == *' bbr '* ]] && bbr=true
  {
    echo '# Managed by 404-tool'
    cat <<'EOF'
net.core.rmem_max = 33554432
net.core.wmem_max = 33554432
net.ipv4.tcp_rmem = 4096 131072 33554432
net.ipv4.tcp_wmem = 4096 16384 33554432
net.ipv4.tcp_window_scaling = 1
net.ipv4.tcp_moderate_rcvbuf = 1
EOF
  } >"$TCP_SYSCTL"
  chmod 0644 "$TCP_SYSCTL"
  sysctl_try net.core.rmem_max 33554432 || true
  sysctl_try net.core.wmem_max 33554432 || true
  sysctl_try net.ipv4.tcp_rmem '4096 131072 33554432' || true
  sysctl_try net.ipv4.tcp_wmem '4096 16384 33554432' || true
  sysctl_try net.ipv4.tcp_window_scaling 1 || true
  sysctl_try net.ipv4.tcp_moderate_rcvbuf 1 || true
  if [[ "$bbr" == true ]]; then
    local out
    if out=$(sysctl -w net.core.default_qdisc=fq 2>&1); then
      printf 'net.core.default_qdisc = fq\n' >>"$TCP_SYSCTL"
    else
      warn "默认 qdisc 无法设为 fq：$out"
    fi
    if out=$(sysctl -w net.ipv4.tcp_congestion_control=bbr 2>&1); then
      ensure_dir "${BBR_MODULES%/*}"
      printf 'tcp_bbr\n' >"$BBR_MODULES"
      printf 'net.ipv4.tcp_congestion_control = bbr\n' >>"$TCP_SYSCTL"
    else
      rm -f -- "$BBR_MODULES"
      warn "当前环境无法启用 BBR：$out"
    fi
  else
    rm -f "$BBR_MODULES"
    warn '当前内核未报告 BBR 可用；TCP 参数的应用结果见上方日志。'
  fi
  log "TCP 实际拥塞算法：$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null || echo unavailable) / 默认 qdisc：$(sysctl -n net.core.default_qdisc 2>/dev/null || echo unavailable)"
}

sagernet_repo_source() {
  printf '%s\n' 'Types: deb
URIs: https://deb.sagernet.org/
Suites: *
Components: *
Enabled: yes
Signed-By: /etc/apt/keyrings/sagernet.gpg'
}

configure_sagernet_repo() {
  CURRENT_STEP='配置 SagerNet 仓库'
  local key="$TMP_DIR/sagernet.asc" gh="$TMP_DIR/gnupg" primary='' pub_count=0
  curl -fsSL --retry 3 https://sing-box.app/gpg.key -o "$key"
  install -d -m 0700 "$gh"
  gpg --batch --homedir "$gh" --import "$key" >/dev/null 2>&1 || die 'SagerNet GPG key 导入失败。'
  pub_count=$(gpg --batch --homedir "$gh" --with-colons --list-keys | awk -F: '$1=="pub"{c++} END{print c+0}')
  primary=$(gpg --batch --homedir "$gh" --with-colons --list-keys | awk -F: '$1=="pub"{want=1;next} want&&$1=="fpr"{print $10; exit}')
  [[ "$pub_count" -eq 1 && "$primary" == "$SAGER_KEY_FINGERPRINT" ]] || die "SagerNet key 不满足唯一主密钥指纹要求：$primary / count=$pub_count。"
  ensure_dir /etc/apt/keyrings
  ensure_dir /etc/apt/sources.list.d
  reject_symlink /etc/apt/keyrings/sagernet.gpg
  reject_symlink /etc/apt/sources.list.d/sagernet.sources
  make_mutable /etc/apt/keyrings/sagernet.gpg
  make_mutable /etc/apt/sources.list.d/sagernet.sources
  gpg --batch --homedir "$gh" --export "$SAGER_KEY_FINGERPRINT" >"$TMP_DIR/sagernet.gpg"
  install -m 0644 "$TMP_DIR/sagernet.gpg" /etc/apt/keyrings/sagernet.gpg
  sagernet_repo_source >/etc/apt/sources.list.d/sagernet.sources
}

# Any *.json counts: the stock unit starts "-C /etc/sing-box", which merges every file in it.
singbox_has_config() {
  compgen -G "${SINGBOX_CONFIG%/*}/*.json" >/dev/null
}

capture_singbox_state() {
  if [[ -e "$SINGBOX_CONFIG" || -L "$SINGBOX_CONFIG" ]]; then
    SINGBOX_CONFIG_PREEXISTED=true
  else
    SINGBOX_CONFIG_PREEXISTED=false
  fi

  if [[ -e "$SINGBOX_MANAGED_MARKER" || -e "$SINGBOX_DROPIN" ]]; then
    SINGBOX_WAS_MANAGED=true
  else
    SINGBOX_WAS_MANAGED=false
  fi

  if dpkg-query -W sing-box >/dev/null 2>&1; then
    SINGBOX_WAS_INSTALLED=true
  else
    SINGBOX_WAS_INSTALLED=false
  fi
}

configure_singbox_boot_gate() {
  CURRENT_STEP='配置 sing-box 启动条件'
  install -d -m 0755 "$SINGBOX_DROPIN_DIR"
  reject_symlink "$SINGBOX_DROPIN"
  make_mutable "$SINGBOX_DROPIN"
  cat >"$TMP_DIR/sing-box-config-gate.conf" <<'EOF'
[Unit]
ConditionPathExistsGlob=/etc/sing-box/*.json
EOF
  install -m 0644 "$TMP_DIR/sing-box-config-gate.conf" "$SINGBOX_DROPIN"
  systemctl daemon-reload
}

mark_singbox_managed() {
  install -d -m 0755 "$(dirname "$SINGBOX_MANAGED_MARKER")"
  printf 'managed-by-vps-init\n' >"$SINGBOX_MANAGED_MARKER"
}

# Only the config.json the package itself drops on a first install goes away: it did not exist
# before the install, so it cannot be the user's. Split files such as 00-main.json are never touched.
remove_fresh_singbox_default_config() {
  if [[ "$SINGBOX_WAS_INSTALLED" == false && "$SINGBOX_CONFIG_PREEXISTED" == false && -e "$SINGBOX_CONFIG" ]]; then
    [[ ! -L "$SINGBOX_CONFIG" ]] || die "拒绝删除符号链接形式的 sing-box 默认配置：$SINGBOX_CONFIG"
    make_mutable "$SINGBOX_CONFIG"
    rm -f -- "$SINGBOX_CONFIG"
    log "已删除官方包附带的默认配置：$SINGBOX_CONFIG；等待用户写入正式配置。"
  fi
}

restore_singbox_state() {
  if [[ "$SINGBOX_WAS_INSTALLED" == false ]]; then
    systemctl stop sing-box.service >/dev/null 2>&1 || true
  fi
  # The gate must exist before enabling. Never start/restart during initialization.
  configure_singbox_boot_gate
  systemctl enable sing-box.service
  systemctl is-enabled --quiet sing-box.service || die 'sing-box 开机自启验证失败。'
}

install_sing_box() {
  CURRENT_STEP='安装 sing-box'
  capture_singbox_state
  configure_sagernet_repo
  apt_get update

  if [[ "$SINGBOX_WAS_INSTALLED" == true && -z "$SING_BOX_VERSION" ]]; then
    restore_singbox_state
    if [[ "$SINGBOX_WAS_MANAGED" == true ]]; then
      configure_singbox_boot_gate
      mark_singbox_managed
      if ! singbox_has_config; then
        systemctl stop sing-box.service >/dev/null 2>&1 || true
      fi
      log "sing-box 重跑不升级；已启用开机自启，未启动：$(sing-box version 2>/dev/null | head -1 || true)"
    else
      log "已有 sing-box 未升级，已添加启动条件并设为开机自启，未启动：$(sing-box version 2>/dev/null | head -1 || true)"
    fi
    return 0
  fi

  [[ ! -e /run/systemd/system/sing-box.service && ! -L /run/systemd/system/sing-box.service ]] ||
    die 'sing-box 已有 runtime service 覆盖或 mask，请先检查。'
  systemctl mask --runtime sing-box.service
  SINGBOX_RUNTIME_MASK=true

  if [[ -n "$SING_BOX_VERSION" ]]; then
    apt-cache madison sing-box | awk '{print $3}' | grep -Fqx "$SING_BOX_VERSION" || die "仓库中找不到 sing-box=$SING_BOX_VERSION。"
    apt_get install -y --allow-downgrades "sing-box=$SING_BOX_VERSION"
  else
    apt_get install -y sing-box
  fi

  command -v sing-box >/dev/null 2>&1 || die '安装后找不到 sing-box。'
  install -d -m 0755 /etc/sing-box

  if [[ "$SINGBOX_WAS_INSTALLED" == false || "$SINGBOX_WAS_MANAGED" == true ]]; then
    configure_singbox_boot_gate
    remove_fresh_singbox_default_config
    mark_singbox_managed
  fi

  if [[ "$SINGBOX_RUNTIME_MASK" == true ]]; then
    systemctl unmask --runtime sing-box.service
    SINGBOX_RUNTIME_MASK=false
  fi
  restore_singbox_state
  log "sing-box：$(sing-box version 2>/dev/null | head -1)；状态=$(systemctl is-active sing-box.service 2>/dev/null || true)/$(systemctl is-enabled sing-box.service 2>/dev/null || true)"
}

# While sing-box is installed or changed, policy-rc.d (exit 101) stops maintainer scripts from
# restarting the service, so a new binary never runs before its config has been checked. A
# pre-existing policy-rc.d is moved aside and always put back, whatever the exit path. These
# functions run in || contexts where errexit is off, so every file operation is checked.
policy_rc_d_is_stub() {
  [[ -f "$POLICY_RC_D" && ! -L "$POLICY_RC_D" ]] && grep -Fq -e "$POLICY_RC_D_MARK" -e "${POLICY_RC_D_MARK/404-tool/404-vps-tools}" -- "$POLICY_RC_D" 2>/dev/null
}

policy_rc_d_block() {
  [[ "$POLICY_RC_D_ACTIVE" == false ]] || return 0
  if [[ -e "$POLICY_RC_D_BACKUP" || -L "$POLICY_RC_D_BACKUP" ]]; then
    # Left by an interrupted run: the user's file goes back before anything else happens.
    if [[ -e "$POLICY_RC_D" || -L "$POLICY_RC_D" ]] && ! policy_rc_d_is_stub; then
      die "发现 $POLICY_RC_D_BACKUP 且 $POLICY_RC_D 不是本脚本创建，请先手动确认并还原。"
    fi
    if { ! policy_rc_d_is_stub || rm -f -- "$POLICY_RC_D"; } && mv -f -- "$POLICY_RC_D_BACKUP" "$POLICY_RC_D"; then
      warn "已还原上次中断遗留的 $POLICY_RC_D。"
    else
      warn "无法还原上次中断遗留的 $POLICY_RC_D_BACKUP。"
      return 1
    fi
  elif policy_rc_d_is_stub; then
    # A stub without a backup means the user never had a policy-rc.d: delete it, never back it up.
    if ! rm -f -- "$POLICY_RC_D"; then
      warn "无法删除上次中断遗留的 policy-rc.d 脚桩：$POLICY_RC_D"
      return 1
    fi
    warn "已删除上次中断遗留的 policy-rc.d 脚桩：$POLICY_RC_D"
  fi
  # From here a failure or a signal must put things back, so restoring is armed first.
  POLICY_RC_D_ACTIVE=true
  if [[ -e "$POLICY_RC_D" || -L "$POLICY_RC_D" ]]; then
    if ! mv -- "$POLICY_RC_D" "$POLICY_RC_D_BACKUP"; then
      warn "无法移走现有 $POLICY_RC_D。"
      policy_rc_d_restore || true
      return 1
    fi
  fi
  if ! printf '#!/bin/sh\n%s\nexit 101\n' "$POLICY_RC_D_MARK" >"$TMP_DIR/policy-rc.d" ||
    ! install -m 0755 "$TMP_DIR/policy-rc.d" "$POLICY_RC_D"; then
    warn "无法写入临时 $POLICY_RC_D。"
    policy_rc_d_restore || true
    return 1
  fi
}

# Restoring is driven by what is on disk: drop our stub, then put a backup back if one exists.
policy_rc_d_restore() {
  [[ "$POLICY_RC_D_ACTIVE" == true ]] || return 0
  local rc=0
  if policy_rc_d_is_stub; then rm -f -- "$POLICY_RC_D" || rc=1; fi
  if [[ -e "$POLICY_RC_D_BACKUP" || -L "$POLICY_RC_D_BACKUP" ]]; then
    mv -f -- "$POLICY_RC_D_BACKUP" "$POLICY_RC_D" || rc=1
  fi
  if (( rc == 0 )); then
    POLICY_RC_D_ACTIVE=false
  else
    warn "无法还原 $POLICY_RC_D，原文件备份在 $POLICY_RC_D_BACKUP。"
  fi
  return "$rc"
}

# apt-get install for sing-box with service restarts blocked; needrestart only lists.
singbox_apt_install() {
  local rc=0
  policy_rc_d_block || return 1
  NEEDRESTART_MODE=l apt_get install -y "$@" || rc=$?
  policy_rc_d_restore || rc=1
  return "$rc"
}

singbox_installed_version() {
  local status
  status=$(dpkg-query -W -f='${db:Status-Status}' sing-box 2>/dev/null) || status=''
  [[ "$status" == installed ]] || return 1
  dpkg-query -W -f='${Version}' sing-box
}

singbox_repo_has_version() {
  local versions
  versions=$(apt-cache madison sing-box | awk '{print $3}') || return 1
  grep -Fxq -- "$1" <<<"$versions"
}

# Work out, before anything is installed, how to run "sing-box check" exactly like the service
# starts. Only the plain systemd form is trusted: one ExecStart whose program is an executable
# named sing-box, no quoting or escapes, standard -c/-C/-D arguments, no Environment/EnvironmentFile.
# Anything else sets SINGBOX_CHECK_REASON and fails, and the caller does not upgrade.
singbox_resolve_check() {
  local exec_out line argv path_field tok value wd env_value env_files cfg_path re n i run_count=0 have_config=false
  local -a toks=() exec_lines=()
  SINGBOX_CHECK_BIN=''
  SINGBOX_CHECK_CWD='/'
  SINGBOX_CHECK_REASON=''
  SINGBOX_CHECK_ARGS=()
  exec_out=$(systemctl show -p ExecStart --value sing-box.service 2>/dev/null) || exec_out=''
  mapfile -t exec_lines < <(printf '%s\n' "$exec_out" | sed '/^[[:space:]]*$/d')
  if (( ${#exec_lines[@]} != 1 )); then SINGBOX_CHECK_REASON="ExecStart 有 ${#exec_lines[@]} 条，只支持 1 条"; return 1; fi
  line=${exec_lines[0]}
  re='^\{ path=([^;]*) ; argv\[\]=(.*) ; ignore_errors='
  if [[ ! "$line" =~ $re ]]; then SINGBOX_CHECK_REASON='无法解析 systemctl show 的 ExecStart 输出'; return 1; fi
  path_field=${BASH_REMATCH[1]}
  argv=${BASH_REMATCH[2]}
  if [[ "$argv" == *[\"\'\\\$]* ]]; then SINGBOX_CHECK_REASON='ExecStart 含引号、反斜杠或变量'; return 1; fi
  if [[ "$argv" == *'  '* || "$argv" == ' '* || "$argv" == *' ' || "$argv" == *$'\t'* ]]; then
    SINGBOX_CHECK_REASON='ExecStart 含空参数、首尾空格或制表符'
    return 1
  fi
  IFS=' ' read -r -a toks <<<"$argv"
  n=${#toks[@]}
  if (( n == 0 )) || [[ "${toks[0]}" != /* || "${toks[0]}" != "$path_field" || "${toks[0]##*/}" != sing-box ||
    ! -f "${toks[0]}" || ! -x "${toks[0]}" ]]; then
    SINGBOX_CHECK_REASON="ExecStart 的程序不是名为 sing-box 的可执行文件（${toks[0]:-空}；env/sh 包装等不支持）"
    return 1
  fi
  env_value=$(systemctl show -p Environment --value sing-box.service 2>/dev/null) || env_value=''
  env_files=$(systemctl show -p EnvironmentFiles --value sing-box.service 2>/dev/null) || env_files=''
  if [[ -n "${env_value//[[:space:]]/}" || -n "${env_files//[[:space:]]/}" ]]; then
    SINGBOX_CHECK_REASON='服务设置了 Environment/EnvironmentFile，无法可靠还原运行环境'
    return 1
  fi
  wd=$(systemctl show -p WorkingDirectory --value sing-box.service 2>/dev/null) || wd=''
  if [[ -n "$wd" ]]; then
    if [[ "$wd" != /* || ! -d "$wd" ]]; then SINGBOX_CHECK_REASON="WorkingDirectory 不是现有的绝对目录：$wd"; return 1; fi
    SINGBOX_CHECK_CWD=$wd
  fi
  SINGBOX_CHECK_BIN=${toks[0]}
  for ((i = 1; i < n; i++)); do
    tok=${toks[i]}
    case "$tok" in
      run) run_count=$((run_count + 1)) ;;
      -c|-C|-D|--config|--config-directory|--directory)
        if (( i + 1 >= n )) || [[ "${toks[i + 1]}" == -* ]]; then SINGBOX_CHECK_REASON="ExecStart 参数 $tok 缺少值"; return 1; fi
        value=${toks[i + 1]}
        i=$((i + 1))
        cfg_path=$value
        if [[ "$cfg_path" != /* ]]; then cfg_path=$SINGBOX_CHECK_CWD/$cfg_path; fi
        case "$tok" in
          -c|--config)
            have_config=true
            if [[ ! -f "$cfg_path" ]]; then SINGBOX_CHECK_REASON="ExecStart 指向的配置文件不存在：$cfg_path"; return 1; fi ;;
          -C|--config-directory)
            have_config=true
            if [[ ! -d "$cfg_path" ]]; then SINGBOX_CHECK_REASON="ExecStart 指向的配置目录不存在：$cfg_path"; return 1; fi ;;
          *)
            if [[ ! -d "$cfg_path" ]]; then SINGBOX_CHECK_REASON="ExecStart 的工作目录（$tok）不存在：$cfg_path"; return 1; fi ;;
        esac
        SINGBOX_CHECK_ARGS+=("$tok" "$value") ;;
      *)
        SINGBOX_CHECK_REASON="ExecStart 含不在白名单内的参数：$tok"
        return 1 ;;
    esac
  done
  if (( run_count != 1 )); then SINGBOX_CHECK_REASON="ExecStart 中子命令 run 出现 $run_count 次，必须恰好 1 次"; return 1; fi
  if [[ "$have_config" == false ]]; then SINGBOX_CHECK_REASON='ExecStart 中没有 -c/-C 配置参数'; return 1; fi
}

# Run the check with the program and arguments singbox_resolve_check settled on, never another binary.
singbox_run_check() {
  SINGBOX_CHECK_OUTPUT=''
  ( IFS=' '; log "sing-box check ${SINGBOX_CHECK_ARGS[*]}（目录 $SINGBOX_CHECK_CWD）" )
  SINGBOX_CHECK_OUTPUT=$(cd "$SINGBOX_CHECK_CWD" && "$SINGBOX_CHECK_BIN" check "${SINGBOX_CHECK_ARGS[@]}" 2>&1) || return 1
}

# Put the previous package version back so program and config match on the next start.
singbox_downgrade() {
  local version=$1
  singbox_repo_has_version "$version" || return 1
  singbox_apt_install --allow-downgrades "sing-box=$version" || return 1
  [[ "$(singbox_installed_version || true)" == "$version" ]]
}

# After a downgrade, bring a service that went down back up from a clean unit state.
singbox_start_after_downgrade() {
  systemctl stop sing-box.service || true
  systemctl daemon-reload || true
  systemctl reset-failed sing-box.service || true
  systemctl start sing-box.service || true
  sleep 5
  systemctl is-active --quiet sing-box.service
}

# Menu option 4. A held, unconfigured or first-time install is never checked or started; a
# configured one is only restarted after the new version accepts the config the service uses.
# With a config whose start-up arguments cannot be determined, nothing is installed.
upgrade_sing_box() {
  CURRENT_STEP='安装/升级 sing-box'
  local old_ver='' new_ver='' final_ver='' held_list='' held=false was_active=false has_config=false
  local hold_note='否' check_note='未检查' restart_note='否' downgrade_note='否' pkg_note='否' fail_reason=''
  local pid_before='' pid_after='' rollback=false pkg_restarted=false args_known=true a
  local -a target=() alerts=()

  capture_singbox_state
  configure_sagernet_repo
  apt_get update

  old_ver=$(singbox_installed_version) || old_ver=''
  SINGBOX_WAS_INSTALLED=false
  if [[ -n "$old_ver" ]]; then SINGBOX_WAS_INSTALLED=true; fi
  if systemctl is-active --quiet sing-box.service; then was_active=true; fi
  if singbox_has_config || [[ "$was_active" == true ]]; then has_config=true; fi
  held_list=$(apt-mark showhold) || die '无法读取 APT hold 状态。'
  if grep -Fxq sing-box <<<"$held_list"; then held=true; fi
  if [[ "$was_active" == true ]]; then pid_before=$(systemctl show -p MainPID --value sing-box.service 2>/dev/null) || pid_before=''; fi
  log "sing-box 当前：版本=${old_ver:-未安装}，运行=$was_active，配置=$has_config，hold=$held"
  if [[ "$held" == false && -n "$old_ver" && "$has_config" == true ]] && ! singbox_resolve_check; then args_known=false; fi

  if [[ "$held" == true ]]; then
    hold_note='是（已被 hold，跳过升级）'
    log 'sing-box 已被 hold，跳过升级。'
  elif [[ "$args_known" == false ]]; then
    check_note="无法确定（$SINGBOX_CHECK_REASON）"
    warn "无法确定服务的启动参数（原因：$SINGBOX_CHECK_REASON），为安全起见未升级，请手动升级。"
  else
    if [[ -n "$SING_BOX_VERSION" ]]; then
      singbox_repo_has_version "$SING_BOX_VERSION" || die "仓库中找不到 sing-box=$SING_BOX_VERSION。"
      target=(--allow-downgrades "sing-box=$SING_BOX_VERSION")
    elif [[ -n "$old_ver" ]]; then
      target=(--only-upgrade sing-box)
    else
      target=(sing-box)
    fi
    singbox_apt_install "${target[@]}" || die 'sing-box 安装/升级失败。'
    new_ver=$(singbox_installed_version) || die '安装后找不到 sing-box。'
    install -d -m 0755 "${SINGBOX_CONFIG%/*}"
    if [[ "$was_active" == true ]]; then
      pid_after=$(systemctl show -p MainPID --value sing-box.service 2>/dev/null) || pid_after=''
      if [[ "$pid_after" != "$pid_before" ]]; then
        pkg_restarted=true
        pkg_note="是（MainPID $pid_before → ${pid_after:-无}）"
        warn "软件包自行重启了服务（MainPID $pid_before → ${pid_after:-无}），policy-rc.d 没能拦住；立即检查配置。"
      fi
    fi
    if [[ -z "$old_ver" || "$SINGBOX_WAS_MANAGED" == true ]]; then
      configure_singbox_boot_gate
      remove_fresh_singbox_default_config
      mark_singbox_managed
    fi

    if [[ -z "$old_ver" ]]; then
      check_note='未检查（首次安装）'
    elif [[ "$has_config" == false ]]; then
      check_note='未检查（没有配置）'
    elif [[ "$new_ver" == "$old_ver" ]]; then
      check_note='未检查（版本未变化）'
    elif singbox_run_check; then
      check_note='通过'
      if [[ "$was_active" == true ]]; then
        systemctl daemon-reload || true
        systemctl restart sing-box.service || true
        sleep 5
        if systemctl is-active --quiet sing-box.service; then
          restart_note='是'
        else
          restart_note='失败'
          fail_reason=$(journalctl -u sing-box.service -n 15 --no-pager -o cat 2>&1 || true)
          rollback=true
        fi
      else
        restart_note='否（原本未运行）'
      fi
    else
      check_note='未通过'
      fail_reason=$SINGBOX_CHECK_OUTPUT
      rollback=true
    fi

    if [[ "$rollback" == true ]]; then
      if singbox_downgrade "$old_ver"; then
        downgrade_note="是（$new_ver → $old_ver）"
        warn "新版本 $new_ver 与现有配置不兼容，已回退到 $old_ver。"
        # A service the package restarted (or that is down) must be started again so the old version runs.
        if [[ "$was_active" == true ]] && { [[ "$pkg_restarted" == true ]] || ! systemctl is-active --quiet sing-box.service; }; then
          if singbox_start_after_downgrade; then
            if [[ "$pkg_restarted" == true ]]; then restart_note='软件包重启了服务，已回退并重新启动'; else restart_note='服务曾中断，已回退并重新启动'; fi
          else
            restart_note='服务中断，回退后仍未能启动'
          fi
        elif [[ "$restart_note" != 失败 ]]; then
          restart_note='否（原进程未动）'
        fi
      else
        downgrade_note="失败（仓库中找不到 $old_ver 或降级未成功）"
        if [[ "$was_active" == true ]] && ! systemctl is-active --quiet sing-box.service; then
          alerts+=("服务已中断，当前未运行；无法回退到 $old_ver，请先修改配置")
        elif [[ "$pkg_restarted" == true ]]; then
          alerts+=("软件包已自行重启服务，当前运行的是不兼容的新版本 $new_ver，且无法回退到 $old_ver，请先修改配置")
        else
          alerts+=("未重启，但下次开机将无法启动：重启后 sing-box 将无法启动，请先修改配置（新版本 $new_ver 与现有配置不兼容，无法回退到 $old_ver）")
        fi
      fi
      if [[ -n "$fail_reason" ]]; then
        warn '失败原因：'
        printf '%s\n' "$fail_reason" | head -n 30 >&2 || true
      fi
    fi
  fi

  final_ver=$(singbox_installed_version) || final_ver=''
  if [[ -n "$final_ver" ]]; then restore_singbox_state; fi
  if [[ "$was_active" == true ]] && ! systemctl is-active --quiet sing-box.service; then
    alerts+=('sing-box 服务已中断，当前未运行')
  fi

  ui_use_target out
  ui_box_top 'sing-box 安装/升级报告'
  ui_box_line "版本：${old_ver:-未安装} → ${final_ver:-未安装}"
  ui_box_line "hold：$hold_note"
  ui_box_line "配置检查：$check_note"
  ui_box_line "软件包自行重启服务：$pkg_note"
  ui_box_line "已重启：$restart_note"
  ui_box_line "已降级：$downgrade_note"
  ui_box_line "服务状态：$(systemctl is-active sing-box.service 2>/dev/null || true)"
  ui_box_line "开机自启：$(systemctl is-enabled sing-box.service 2>/dev/null || true)"
  ui_box_bottom
  for a in "${alerts[@]}"; do warn "!!! $a !!!"; done
  (( ${#alerts[@]} == 0 )) || die 'sing-box 升级未能恢复到可用状态，见上方告警。'
}

# Best-effort cleanup of a state file older versions wrote. It must never stop the run, so a file
# that cannot be backed up or made mutable is only reported.
remove_legacy_network_stack_state() {
  local path=$LEGACY_NETWORK_STACK_STATE backup out flags
  [[ -f "$path" && ! -L "$path" ]] || return 0
  if [[ -n "$BACKUP_DIR" ]]; then
    backup="$BACKUP_DIR/files$path"
    if [[ ! -e "$backup" ]] && ! { install -d -m 0700 "${backup%/*}" && cp -a -- "$path" "$backup"; }; then
      warn "无法备份旧版网络栈状态文件，保留：$path"
      return 0
    fi
  fi
  if command -v lsattr >/dev/null 2>&1 && command -v chattr >/dev/null 2>&1; then
    out=$(lsattr -d -- "$path" 2>/dev/null || true)
    flags=${out%% *}
    if [[ "$flags" == *i* || "$flags" == *a* ]] && ! chattr -i -a -- "$path"; then
      warn "无法解除旧版网络栈状态文件的 immutable/append-only 属性，保留：$path"
      return 0
    fi
  fi
  if rm -f -- "$path"; then
    log "已删除旧版网络栈状态文件：$path"
  else
    warn "无法删除旧版网络栈状态文件：$path"
  fi
  return 0
}

smartdns_pkg_values() {
  local arch
  arch=$(dpkg --print-architecture)
  case "$arch" in
    amd64)
      SMARTDNS_PKG='smartdns.1.2026.08.05-0921.x86_64-debian-all.deb'
      SMARTDNS_SHA='4cc1b8f9db10110e1212d981cfee7eb89a3c80f5766760e3b5f7541c8da8b546'
      ;;
    arm64)
      SMARTDNS_PKG='smartdns.1.2026.08.05-0921.aarch64-debian-all.deb'
      SMARTDNS_SHA='2effd18abaa7b8a5e30a66bb087b8429ceb87cf1ee37b06571362cdc17dab229'
      ;;
    *) die "SmartDNS 不支持架构：$arch" ;;
  esac
  SMARTDNS_URL="https://github.com/pymumu/smartdns/releases/download/$SMARTDNS_RELEASE/$SMARTDNS_PKG"
}

backup_dns_state() {
  install -d -m 0700 "$BACKUP_DIR/dns"
  if [[ -f "$SMARTDNS_CONF" ]]; then cp -a "$SMARTDNS_CONF" "$BACKUP_DIR/dns/smartdns.conf"; else touch "$BACKUP_DIR/dns/no-smartdns-conf"; fi
  if [[ -L /etc/resolv.conf ]]; then
    ln -s "$(readlink /etc/resolv.conf)" "$BACKUP_DIR/dns/resolv.conf.symlink"
  elif [[ -e /etc/resolv.conf ]]; then
    cp -a /etc/resolv.conf "$BACKUP_DIR/dns/resolv.conf"
  else
    touch "$BACKUP_DIR/dns/no-resolv-conf"
  fi
  systemctl is-active --quiet smartdns.service 2>/dev/null && SMARTDNS_OLD_ACTIVE=true || SMARTDNS_OLD_ACTIVE=false
  systemctl is-enabled --quiet smartdns.service 2>/dev/null && SMARTDNS_OLD_ENABLED=true || SMARTDNS_OLD_ENABLED=false
  systemctl is-active --quiet systemd-resolved.service 2>/dev/null && RESOLVED_OLD_ACTIVE=true || RESOLVED_OLD_ACTIVE=false
  systemctl is-enabled --quiet systemd-resolved.service 2>/dev/null && RESOLVED_OLD_ENABLED=true || RESOLVED_OLD_ENABLED=false
}

write_smartdns_config() {
  local out=$1 transport=${2:-h2} aaaa_soa
  case "$NETWORK_STACK" in
    ipv4) aaaa_soa=yes ;;
    dual) aaaa_soa=no ;;
    *) die "内部错误：写 SmartDNS 配置时网络栈未确定（$NETWORK_STACK）。" ;;
  esac
  # Listen on IPv4 loopback only: it exists regardless of any later disable_ipv6 policy.
  {
    cat <<EOF
bind 127.0.0.1:53
bind-tcp 127.0.0.1:53

cache-persist yes
cache-file /var/cache/smartdns/smartdns.cache
cache-checkpoint-time 86400

serve-expired yes
serve-expired-ttl 259200
serve-expired-reply-ttl 3
serve-expired-prefetch-time 21600
prefetch-domain yes

speed-check-mode tcp:443,ping
response-mode first-ping

dualstack-ip-selection no
force-AAAA-SOA $aaaa_soa

log-level warn
log-console no
log-syslog yes
audit-enable no

ca-file /etc/ssl/certs/ca-certificates.crt
EOF
  } >"$out" || return 1

  case "$transport" in
    h2)
      cat >>"$out" <<'EOF'

# Preferred upstream: Cloudflare + Google DNS-over-HTTPS (HTTP/2 over IPv4).
server-https https://cloudflare-dns.com/dns-query -host-ip 1.1.1.1
server-https https://dns.google/dns-query -host-ip 8.8.8.8
EOF
      ;;
    dns53)
      cat >>"$out" <<'EOF'

# Automatic fallback when the DoH health check fails.
# Use both UDP/53 and TCP/53 over IPv4 transport; AAAA answers remain available in dual-stack mode.
server 1.1.1.1
server 8.8.8.8
server-tcp 1.1.1.1
server-tcp 8.8.8.8
EOF
      ;;
    *)
      die "未知 SmartDNS 上游模式：$transport"
      ;;
  esac
}

smartdns_health_check() {
  local a='' aaaa='' tcp_a='' upstream=''
  # Use a fresh name so persistent or expired cache entries cannot pass the upstream check.
  upstream=$(dig @127.0.0.1 "_smartdns-check-$RANDOM-$RANDOM-$RANDOM.google.com." TXT +noall +comments +time=6 +tries=2 2>/dev/null) || return 1
  [[ "$upstream" == *'status: NXDOMAIN,'* ]] || return 1

  tcp_a=$(dig @127.0.0.1 google.com A +tcp +short +time=6 +tries=2 2>/dev/null || true)
  grep -Eq '^([0-9]{1,3}\.){3}[0-9]{1,3}$' <<<"$tcp_a" || return 1
  a=$(dig @127.0.0.1 google.com A +short +time=6 +tries=2 2>/dev/null || true)
  grep -Eq '^([0-9]{1,3}\.){3}[0-9]{1,3}$' <<<"$a" || return 1

  aaaa=$(dig @127.0.0.1 google.com AAAA +short +time=6 +tries=2 2>/dev/null || true)
  if [[ "$NETWORK_STACK" == ipv4 ]]; then
    [[ -z "$aaaa" ]]
  else
    grep -Eq '^[0-9a-fA-F:]*:[0-9a-fA-F:]+$' <<<"$aaaa"
  fi
}

smartdns_try_transport() {
  local transport=$1 staged=$2
  write_smartdns_config "$staged" "$transport" || return 1
  make_mutable "$SMARTDNS_CONF"
  install -m 0644 "$staged" "$SMARTDNS_CONF" || return 1

  systemctl restart smartdns.service >/dev/null 2>&1 || return 1
  sleep 2
  systemctl is-active --quiet smartdns.service || return 1
  smartdns_health_check
}

install_smartdns_package() {
  local current='' current_text='' deb="$TMP_DIR/$SMARTDNS_PKG" actual=''
  SMARTDNS_DID_INSTALL=false
  if command -v smartdns >/dev/null 2>&1; then
    current_text=$(smartdns -v 2>/dev/null | awk 'NF{print; exit}' || true)
    current=$(awk '{print $2}' <<<"$current_text")
  fi
  apt_mark_retry unhold smartdns >/dev/null || true
  if [[ "$current" == "$SMARTDNS_VERSION" ]]; then
    log "SmartDNS 已是目标版本：$current；跳过安装。"
    return 0
  fi
  # Release40/46 的 Debian 包使用 40/46.x 版本号，不能和新的 1.YYYY.MM.DD 版本直接做 dpkg 大小比较。
  # 只有同属日期版本格式时，才把更高版本视为真正的 newer build。
  if [[ "$current" =~ ^1\.[0-9]{4}\.[0-9]{2}\.[0-9]{2}-[0-9]+$ ]] &&
     dpkg --compare-versions "$current" gt "$SMARTDNS_VERSION"; then
    log "SmartDNS 已是更新日期版本：$current；不降级。"
    return 0
  fi
  curl -fL --retry 3 --retry-delay 2 --connect-timeout 10 --max-time 180 "$SMARTDNS_URL" -o "$deb"
  actual=$(sha256sum "$deb" | awk '{print $1}')
  [[ "$actual" == "$SMARTDNS_SHA" ]] || die "SmartDNS SHA256 不匹配：$actual"
  [[ "$(dpkg-deb --field "$deb" Package)" == smartdns ]] || die 'SmartDNS 包名验证失败。'
  local package_arch
  package_arch=$(dpkg-deb --field "$deb" Architecture)
  # Upstream marks these architecture-specific, SHA256-pinned assets as "all".
  [[ "$package_arch" == all || "$package_arch" == "$(dpkg --print-architecture)" ]] || die 'SmartDNS 包架构验证失败。'
  local deb_version
  deb_version=$(dpkg-deb --field "$deb" Version 2>/dev/null || true)
  [[ "$deb_version" == "$SMARTDNS_DEB_VERSION" ]] || die "SmartDNS 包版本验证失败：期望 $SMARTDNS_DEB_VERSION，实际 ${deb_version:-unknown}。"
  apt_get install -y --allow-downgrades "$deb"
  current_text=$(smartdns -v 2>/dev/null | awk 'NF{print; exit}' || true)
  grep -Fq "$SMARTDNS_VERSION" <<<"$current_text" || die "SmartDNS 安装后程序版本验证失败：${current_text:-unknown}"
  SMARTDNS_DID_INSTALL=true
}

configure_smartdns_apt_policy() {
  local installed_version
  installed_version=$(dpkg-query -W -f='${Version}' smartdns 2>/dev/null || true)
  [[ -n "$installed_version" ]] || die '无法读取已安装 SmartDNS Debian 包版本。'
  install -d -m 0755 /etc/apt/preferences.d
  reject_symlink "$SMARTDNS_APT_PIN"
  make_mutable "$SMARTDNS_APT_PIN"
  cat >"$SMARTDNS_APT_PIN" <<'EOF'
# Managed by 404-tool
# SmartDNS is installed from the verified upstream GitHub .deb.
# Prevent Debian archive versions (e.g. 40/46.x) from replacing the verified
# upstream package. Upstream's .deb metadata uses YYYY.MM.DD-HHMM (binary prints 1.YYYY.MM.DD-HHMM).
Package: smartdns
Pin: release o=Debian
Pin-Priority: -1
EOF
  apt_mark_retry unhold smartdns >/dev/null || true
  log "SmartDNS APT policy 已设置：当前 $installed_version；不使用永久 apt-mark hold。"
}

install_and_configure_smartdns() {
  CURRENT_STEP='安装并配置 SmartDNS'
  local staged="$TMP_DIR/smartdns.conf" user group
  smartdns_pkg_values
  [[ ! -L /etc/smartdns ]] || die '/etc/smartdns 不能是符号链接。'
  [[ ! -L "$SMARTDNS_CONF" ]] || die "$SMARTDNS_CONF 不能是符号链接。"
  install_smartdns_package
  command -v smartdns >/dev/null 2>&1 || die '安装后找不到 smartdns。'
  configure_smartdns_apt_policy
  user=$(systemctl show smartdns.service -p User --value 2>/dev/null || true); [[ -n "$user" ]] || user=root
  if id "$user" >/dev/null 2>&1; then group=$(id -gn "$user"); else user=root; group=root; fi
  install -d -m 0755 /etc/smartdns
  install -d -o "$user" -g "$group" -m 0750 /var/cache/smartdns
  if [[ "$SMARTDNS_DID_INSTALL" == true && -f "$SMARTDNS_CACHE" ]]; then
    systemctl stop smartdns.service >/dev/null 2>&1 || true
    mv "$SMARTDNS_CACHE" "$BACKUP_DIR/dns/smartdns.cache.before-$SMARTDNS_RELEASE"
    log 'SmartDNS 升级后已隔离旧持久化缓存。'
  fi

  systemctl disable --now systemd-resolved.service >/dev/null 2>&1 || true
  systemctl daemon-reload
  systemctl enable smartdns.service >/dev/null

  SMARTDNS_TRANSPORT='unknown'
  if smartdns_try_transport h2 "$staged"; then
    SMARTDNS_TRANSPORT='DoH (H2 优先)'
    log 'SmartDNS DoH（H2 优先）健康检查通过。'
  else
    warn 'SmartDNS DoH（H2 优先）健康检查失败，自动回退到 Cloudflare/Google UDP+TCP 53。'
    if smartdns_try_transport dns53 "$staged"; then
      SMARTDNS_TRANSPORT='DNS53'
      log 'SmartDNS UDP/TCP 53 回退健康检查通过。'
    else
      journalctl -u smartdns -n 60 --no-pager >&2 || true
      die 'SmartDNS DoH 与 UDP/TCP 53 上游均未通过健康检查。'
    fi
  fi

  log "SmartDNS 健康检查通过：$(smartdns -v 2>/dev/null | head -1)；上游=$SMARTDNS_TRANSPORT"
}

cleanup_legacy_network_stack() {
  CURRENT_STEP='迁移旧网络栈组件'
  local path backup="$BACKUP_DIR/legacy-404-network"
  local -a files=()
  if legacy_ipv6_sysctl_managed; then
    files+=("$LEGACY_IPV6_SYSCTL")
  fi
  if legacy_ipv6_unit_managed; then
    files+=("$LEGACY_NETWORK_UNIT")
    if [[ -e "$LEGACY_NETWORK_HELPER" || -L "$LEGACY_NETWORK_HELPER" ]]; then files+=("$LEGACY_NETWORK_HELPER"); fi
    if systemctl is-active --quiet 404-network-stack.service; then LEGACY_NETWORK_WAS_ACTIVE=true; fi
    if systemctl is-enabled --quiet 404-network-stack.service; then LEGACY_NETWORK_WAS_ENABLED=true; fi
  fi
  (( ${#files[@]} )) || return 0
  install -d -m 0700 "$backup"
  for path in "${files[@]}"; do
    cp -a -- "$path" "$backup/"
    make_mutable "$path"
  done
  LEGACY_NETWORK_CHANGED=true
  if [[ -f "$backup/${LEGACY_NETWORK_UNIT##*/}" ]]; then
    systemctl disable --now 404-network-stack.service
  fi
  rm -f -- "${files[@]}"
  systemctl daemon-reload
  log "已迁移旧 IPv6 持久化组件；备份=$backup"
}

rollback_legacy_network_stack() {
  [[ "$LEGACY_NETWORK_CHANGED" == true ]] || return 0
  local path backup="$BACKUP_DIR/legacy-404-network"
  for path in "$LEGACY_NETWORK_UNIT" "$LEGACY_NETWORK_HELPER" "$LEGACY_IPV6_SYSCTL"; do
    if [[ -e "$backup/${path##*/}" || -L "$backup/${path##*/}" ]]; then
      cp -a -- "$backup/${path##*/}" "$path" || warn "无法恢复 $path"
    fi
  done
  if [[ -f "$backup/${LEGACY_NETWORK_UNIT##*/}" ]]; then
    systemctl daemon-reload || true
    if [[ "$LEGACY_NETWORK_WAS_ENABLED" == true ]]; then systemctl enable 404-network-stack.service || true; fi
    if [[ "$LEGACY_NETWORK_WAS_ACTIVE" == true ]]; then systemctl start 404-network-stack.service || true; fi
  fi
  LEGACY_NETWORK_CHANGED=false
}

configure_system_dns() {
  CURRENT_STEP='固定系统 DNS'
  local staged="$TMP_DIR/resolv.conf"
  # SmartDNS first; the fallback keeps the host resolvable if SmartDNS stops.
  printf 'nameserver 127.0.0.1\nnameserver %s\noptions timeout:2 attempts:2\n' "$FALLBACK_DNS" >"$staged"
  make_mutable /etc/resolv.conf
  if mountpoint -q /etc/resolv.conf 2>/dev/null; then
    if cp "$staged" /etc/resolv.conf 2>/dev/null; then
      warn '/etc/resolv.conf 是挂载点，已原地写入；运行时可能在重启后重新生成。'
    else
      die '/etc/resolv.conf 是不可写挂载点，无法安全接管系统 DNS。'
    fi
  else
    rm -f /etc/resolv.conf
    install -m 0644 "$staged" /etc/resolv.conf
    RESOLV_WRITTEN_SHA=$(sha256sum "$staged" | awk '{print $1}')
    if command -v chattr >/dev/null 2>&1; then
      if chattr +i /etc/resolv.conf 2>/dev/null; then
        PERSIST_RESOLV_IMMUTABLE=true
      else
        warn '无法将 /etc/resolv.conf 设为 immutable；DHCP/cloud-init 未来可能覆盖它。'
      fi
    fi
  fi
  getent ahostsv4 debian.org >/dev/null 2>&1 || die '切换到本机 SmartDNS 后系统解析失败。'
  DNS_TX=false
}

backup_ssh_state() {
  install -d -m 0700 "$BACKUP_DIR/ssh"
  [[ ! -e "$SSH_MAIN" ]] || cp -a "$SSH_MAIN" "$BACKUP_DIR/ssh/sshd_config"
  if [[ -d "$SSH_DIR" ]]; then cp -a "$SSH_DIR" "$BACKUP_DIR/ssh/sshd_config.d"; else touch "$BACKUP_DIR/ssh/no-sshd_config.d"; fi
}

neutralize_ssh_file() {
  local f=$1 staged="$TMP_DIR/ssh.$RANDOM.$RANDOM"
  [[ -f "$f" && ! -L "$f" ]] || return 0
  make_mutable "$f"
  awk '
    BEGIN {
      global=1
      split("port listenaddress permitrootlogin pubkeyauthentication authenticationmethods passwordauthentication kbdinteractiveauthentication challengeresponseauthentication permitemptypasswords usepam x11forwarding authorizedkeysfile authorizedkeyscommand authorizedkeyscommanduser allowusers allowgroups denyusers denygroups", a, " ")
      for (i in a) blocked[a[i]]=1
    }
    {
      t=$0; sub(/^[[:space:]]+/, "", t); split(t, f, /[[:space:]=]+/); k=tolower(f[1])
      if (k=="match") global=0
      if (global && blocked[k] && t !~ /^#/) { print "# Disabled by 404-tool: " $0; next }
      print
    }
  ' "$f" >"$staged"
  if ! cmp -s "$f" "$staged"; then install -m 0644 "$staged" "$f"; fi
}

ensure_ssh_include() {
  local staged="$TMP_DIR/sshd-main"
  make_mutable "$SSH_MAIN"
  if grep -Eqi '^[[:space:]]*Include[[:space:]=]+/etc/ssh/sshd_config\.d/\*\.conf([[:space:]]|$)' "$SSH_MAIN"; then return 0; fi
  { echo 'Include /etc/ssh/sshd_config.d/*.conf'; cat "$SSH_MAIN"; } >"$staged"
  install -m 0644 "$staged" "$SSH_MAIN"
}

write_ssh_dropin() {
  install -d -m 0755 "$SSH_DIR"
  make_mutable "$SSH_DROPIN"
  {
    echo '# Managed by 404-tool'
    if ssh_has_backup_port; then echo 'Port 22'; fi
    cat <<EOF
Port $SSH_PORT
PermitRootLogin prohibit-password
PubkeyAuthentication yes
AuthorizedKeysFile .ssh/authorized_keys
AuthorizedKeysCommand none
AuthenticationMethods publickey
PasswordAuthentication no
KbdInteractiveAuthentication no
ChallengeResponseAuthentication no
PermitEmptyPasswords no
UsePAM yes
X11Forwarding no
EOF
  } >"$SSH_DROPIN"
  chmod 0644 "$SSH_DROPIN"
}

ssh_has_backup_port() {
  [[ "$KEEP_SSH_22" == true && "$SSH_PORT" != 22 ]]
}

ufw_allow_port() {
  # prepend does not retag an existing rule with the same match.
  ufw prepend allow "$1/tcp" comment "$2" >/dev/null
}

preauthorize_ufw_ssh() {
  if ufw_is_active; then
    ufw_allow_port "$SSH_PORT" vps-init-ssh
    if ssh_has_backup_port; then ufw_allow_port 22 vps-init-ssh-backup; fi
  fi
}

validate_sshd_effective() {
  local context=${1:-user=root,host=localhost,addr=127.0.0.1} eff ports authfile authcmd
  eff=$(sshd -T -C "$context" 2>/dev/null) || return 1
  ports=$(awk '$1=="port"{print $2}' <<<"$eff" | sort -u)
  if ssh_has_backup_port; then
    [[ "$ports" == "22"$'\n'"$SSH_PORT" || "$ports" == "$SSH_PORT"$'\n22' ]] || return 1
  else
    [[ "$ports" == "$SSH_PORT" ]] || return 1
  fi
  awk -v selected="$SSH_PORT" -v backup="$KEEP_SSH_22" '
    $1 == "listenaddress" && $2 !~ (":" selected "$") && !(backup == "true" && $2 ~ /:22$/) { exit 1 }
  ' <<<"$eff" || return 1
  grep -Eq '^permitrootlogin (prohibit-password|without-password)$' <<<"$eff" || return 1
  grep -Eq '^pubkeyauthentication yes$' <<<"$eff" || return 1
  grep -Eq '^passwordauthentication no$' <<<"$eff" || return 1
  grep -Eq '^kbdinteractiveauthentication no$' <<<"$eff" || return 1
  grep -Fxq 'authenticationmethods publickey' <<<"$eff" || return 1
  authfile=$(awk '$1=="authorizedkeysfile"{$1=""; sub(/^ /,""); print; exit}' <<<"$eff")
  grep -Eq '(^|[[:space:]])\.ssh/authorized_keys([[:space:]]|$)|/root/\.ssh/authorized_keys' <<<"$authfile" || return 1
  authcmd=$(awk '$1=="authorizedkeyscommand"{print $2; exit}' <<<"$eff")
  [[ "$authcmd" == none ]] || return 1
}

validate_ssh_listeners() {
  local listeners ports
  listeners=$(ss -H -ltnp) || return 1
  ports=$(awk '/users:\(\("(sshd|sshd-session)",/ { sub(/^.*:/, "", $4); print $4 }' <<<"$listeners" | sort -u)
  if ssh_has_backup_port; then
    [[ "$ports" == "22"$'\n'"$SSH_PORT" || "$ports" == "$SSH_PORT"$'\n22' ]]
  else
    [[ "$ports" == "$SSH_PORT" ]]
  fi
}

validate_ssh_policy() {
  local peer='' _ local_addr=''
  validate_sshd_effective || return 1
  IFS=' ' read -r peer _ local_addr _ <<<"${SSH_CONNECTION:-}"
  if [[ -n "$peer" && -n "$local_addr" ]]; then
    validate_sshd_effective "user=root,host=$peer,addr=$peer,laddr=$local_addr,lport=$SSH_PORT"
  fi
}

ssh_listener_addresses() {
  local entries unit
  entries=$(ss -H -ltnp) || return 1
  awk '/users:.*\("(sshd|sshd-session)",/ { print $4 }' <<<"$entries"
  if systemctl is-active --quiet ssh.socket; then
    unit=$(systemctl show ssh.socket -p Listen --value) || return 1
    awk '{for (i=2; i<=NF; i++) if ($i=="(Stream)") print $(i-1)}' <<<"$unit"
  fi
}

confirm_ssh_listener_change() {
  local addresses ports
  addresses=$(ssh_listener_addresses) || die '无法读取现有 SSH 监听。'
  SSH_CONFIRMED_LISTENERS=$(sort -u <<<"$addresses")
  SSH_LISTENERS_CONFIRMED=true
  ports=$(awk 'NF { sub(/^.*:/, ""); print }' <<<"$addresses" | sort -u)
  if [[ "$ports" != *$'\n'* ]]; then return 0; fi
  warn "现有 SSH 监听多个端口，切换到端口 $SSH_PORT 可能改变 IPv4/IPv6 或 NAT 的访问路径。"
  printf '%s\n' "$addresses"
  if ! ask_yes_no '覆盖现有 SSH 分端口监听配置？' false; then
    die '已取消 SSH 切换。可用 --preserve-ssh 保留现有配置并继续初始化。'
  fi
}

configure_ssh() {
  CURRENT_STEP='配置 SSH'
  if [[ "$PRESERVE_SSH" == true ]]; then
    log '保留 SSH 监听、认证和服务。'
    return 0
  fi
  check_ssh_change_prerequisites
  if [[ "$SSH_LISTENERS_CONFIRMED" == true ]]; then
    [[ "$(ssh_listener_addresses | sort -u)" == "$SSH_CONFIRMED_LISTENERS" ]] ||
      die 'SSH 监听自确认后发生变化，拒绝覆盖；请重新运行配置。'
  fi
  backup_ssh_state
  backup_ufw_state
  SSH_TX=true
  UFW_TX=true
  preauthorize_ufw_ssh
  make_mutable "$SSH_MAIN"
  make_mutable "$SSH_DIR"
  local mf
  shopt -s nullglob
  for mf in "$SSH_DIR"/*; do make_mutable "$mf"; done
  shopt -u nullglob
  ensure_ssh_include
  neutralize_ssh_file "$SSH_MAIN"
  local f
  shopt -s nullglob
  for f in "$SSH_DIR"/*.conf; do [[ "$f" == "$SSH_DROPIN" ]] || neutralize_ssh_file "$f"; done
  shopt -u nullglob
  write_ssh_dropin
  sshd -t || die 'sshd -t 失败。'
  validate_ssh_policy || die 'sshd -T 最终监听或认证策略不符合目标。'
  SSH_RELOAD_ATTEMPTED=true
  systemctl reload ssh.service || die 'reload ssh.service 失败。'
  local attempt
  for ((attempt=0; attempt<10; attempt++)); do validate_ssh_listeners && break; sleep 1; done
  validate_ssh_listeners || die 'SSH 实际监听端口与目标不一致。'
  validate_ssh_policy || die 'reload 后 SSH 策略验证失败。'
  log "SSH 配置完成：$SSH_PORT/tcp；保留 22=$KEEP_SSH_22。"
}

backup_ufw_state() {
  install -d -m 0700 "$BACKUP_DIR/ufw"
  ufw_is_active && UFW_OLD_ACTIVE=true || UFW_OLD_ACTIVE=false
  [[ ! -d /etc/ufw ]] || cp -a /etc/ufw "$BACKUP_DIR/ufw/etc-ufw"
  [[ ! -e /etc/default/ufw ]] || cp -a /etc/default/ufw "$BACKUP_DIR/ufw/default-ufw"
}

ufw_is_active() {
  local status
  status=$(ufw status 2>/dev/null) || return 1
  grep -q '^Status: active$' <<<"$status"
}

ufw_delete_comment_rules() {
  local comment=$1 keep=${2:-} nums n
  while true; do
    nums=$(ufw status numbered | awk -v c="$comment" -v keep="$keep" '
      { line=$0; if (sub(/^.*[[:space:]]#[[:space:]]+/, "") && $0 == c) {
          n=line; sub(/^\[[[:space:]]*/,"",n); sub(/\].*/,"",n)
          sub(/^\[[^]]*\][[:space:]]*/,"",line); split(line, fields, /[[:space:]]+/)
          if (n~/^[0-9]+$/ && (keep == "" || fields[1] != keep)) print n
        }
      }
    ' | sort -rn) || return 1
    [[ -n "$nums" ]] || break
    while IFS= read -r n; do ufw --force delete "$n" >/dev/null || return 1; done <<<"$nums"
  done
}

set_ufw_ipv6() {
  [[ -f "$UFW_DEFAULT" && ! -L "$UFW_DEFAULT" ]] || die "$UFW_DEFAULT 必须是普通文件。"
  make_mutable "$UFW_DEFAULT"
  if grep -q '^IPV6=' "$UFW_DEFAULT"; then
    sed -i -E "s/^IPV6=.*/IPV6=$1/" "$UFW_DEFAULT"
  else
    printf '\nIPV6=%s\n' "$1" >>"$UFW_DEFAULT"
  fi
}

ufw_generic_ipv6_number() {
  local body=${1#'### tuple ### '} target source='Anywhere (v6)' action
  local -a parts=()
  body=${body%' comment='*}
  IFS=' ' read -r -a parts <<<"$body"
  (( ${#parts[@]} == 7 )) || return 0
  [[ "${parts[3]}" == ::/0 && "${parts[4]}" == any && "${parts[5]}" == ::/0 ]] || return 0
  case "${parts[6]}" in in|out) ;; *) return 0 ;; esac
  action=${parts[0]%%_*}
  target=${parts[2]}
  if [[ "$target" == any ]]; then
    target=Anywhere
    if [[ "${parts[1]}" != any ]]; then source="Anywhere/${parts[1]} (v6)"; fi
  fi
  if [[ "${parts[1]}" != any ]]; then target+="/${parts[1]}"; fi
  target+=" (v6) ${action^^} ${parts[6]^^} $source"
  ufw status numbered | awk -v target="$target" '
    /^\[[[:space:]]*[0-9]+\]/ {
      n=$0; sub(/^\[[[:space:]]*/,"",n); sub(/\].*/,"",n)
      sub(/^\[[^]]*\][[:space:]]*/,""); sub(/[[:space:]]+#.*/,"")
      sub(/ \((log|log-all|out)[^)]*\)$/,""); gsub(/[[:space:]]+/," "); sub(/ $/,"")
      if ($0==target) print n
    }'
}

ufw_sync_generic_ipv6() {
  # Read UFW's persisted tuples, including inactive rules. Never eval show-added
  # output or replay a generic command: that could change IPv4 actions/comments.
  local line body comment hex action protocol port destination source_port source direction reason existing match
  local i j anchor position
  local -a fields=() command_args=() originals=()
  [[ -r "$UFW_RULES" && -r "$UFW_RULES6" ]] || die '无法读取 UFW 规则文件。'
  mapfile -t originals <"$UFW_RULES"
  for ((i=0; i<${#originals[@]}; i++)); do
    line=${originals[i]}
    [[ "$line" == '### tuple ### '* ]] || continue
    body=${line#'### tuple ### '}
    comment=''
    hex=''
    if [[ "$body" == *' comment='* ]]; then
      hex=${body##*' comment='}
      body=${body%' comment='*}
    fi
    IFS=' ' read -r -a fields <<<"$body"
    reason=''
    if (( ${#fields[@]} != 7 )); then
      reason='应用配置或未知 tuple 格式'
    else
      action=${fields[0]} protocol=${fields[1]} port=${fields[2]} destination=${fields[3]}
      source_port=${fields[4]} source=${fields[5]} direction=${fields[6]}
      case "$action" in allow|deny|reject|allow_log|deny_log|reject_log|allow_log-all|deny_log-all|reject_log-all) ;; *) reason='LIMIT、路由或未知动作' ;; esac
      case "$protocol" in tcp|udp|any) ;; *) reason='无法安全映射的协议' ;; esac
      case "$direction" in in|out) ;; *) reason='接口限定或未知方向' ;; esac
      if [[ "$destination" != 0.0.0.0/0 || "$source" != 0.0.0.0/0 || "$source_port" != any ]]; then
        reason='源/目标地址、CIDR 或源端口限制'
      fi
      if [[ "$port" != any && ! "$port" =~ ^[0-9]+([,:][0-9]+)*$ ]]; then reason='未知端口格式'; fi
      if [[ -n "$hex" ]]; then
        if [[ "$hex" =~ ^([[:xdigit:]]{2})+$ && ! "$hex" =~ ^(..)*(00|0[aAdD]) ]]; then
          # shellcheck disable=SC2001 # Decode each hex byte, not a substring replacement.
          comment=$(printf '%b' "$(sed 's/../\\x&/g' <<<"$hex")")
        else
          reason='无法安全保留的注释编码'
        fi
      fi
    fi
    if [[ -n "$reason" ]]; then warn "跳过 IPv4 UFW 同步（$reason）：$line"; continue; fi
    match="$protocol $port ::/0 any ::/0 $direction"
    existing=$(awk -v key="$match" '
      /^### tuple ### / { line=$0; sub(/^### tuple ### /,"",line); sub(/ comment=.*/,"",line)
        sub(/^[^ ]+ /,"",line); if(line==key) print $0 }
    ' "$UFW_RULES6")
    if [[ -n "$existing" ]]; then
      # UFW may replace an existing action/comment on append. Preserve ownership
      # and policy, even when the operator's IPv6 action differs from IPv4.
      if [[ "$existing" != "### tuple ### $action $match"* ]]; then warn "保留冲突的 IPv6 UFW 规则，未覆盖：$existing"; fi
      continue
    fi
    command_args=("${action%%_*}" "$direction")
    if [[ "$action" == *_* ]]; then command_args+=("${action#*_}"); fi
    if [[ "$protocol" != any ]]; then command_args+=(proto "$protocol"); fi
    command_args+=(from ::/0 to ::/0)
    if [[ "$port" != any ]]; then command_args+=(port "$port"); fi
    if [[ -n "$comment" ]]; then command_args+=(comment "$comment"); fi
    # Insert before the next existing counterpart, preserving IPv4 rule order
    # (e.g. DENY an exception before a broader ALLOW) without moving user IPv6 rules.
    for ((j=i+1; j<${#originals[@]}; j++)); do
      anchor=${originals[j]//0.0.0.0\/0/::\/0}
      [[ "$anchor" == '### tuple ### '* ]] || continue
      grep -Fq -- "${anchor%' comment='*}" "$UFW_RULES6" || continue
      position=$(ufw_generic_ipv6_number "$anchor")
      if [[ "$position" =~ ^[0-9]+$ ]]; then command_args=(insert "$position" "${command_args[@]}"); break; fi
    done
    ufw "${command_args[@]}" >/dev/null
    grep -Fq "### tuple ### $action $match" "$UFW_RULES6" || die 'IPv6 UFW 规则写入验证失败。'
    log "已补充 IPv6 UFW：$action $direction $port/$protocol"
  done
  # The synchronizer must never rewrite an IPv4 rule, including its comment.
  cmp -s "$UFW_RULES" <(printf '%s\n' "${originals[@]}") || die '同步期间 IPv4 UFW 规则发生变化。'
}

ufw_ipv6_rule_numbers() {
  # Use UFW's own parser: specific IPv6 endpoints have no '(v6)' marker, while
  # an IPv4 comment may contain that text. It also groups app tuples
  # into the exact same numbers as `ufw status numbered` and `ufw delete NUM`.
  /usr/bin/python3 - <<'UFW_NUMBERS'
import gettext
import sys
gettext.install('ufw')
from ufw.frontend import UFWFrontend

# UFW validates its launcher and parent ownership, including sys.argv[0].
# Python stdin uses '-', so point that check at the actual packaged launcher.
sys.argv[0] = '/usr/sbin/ufw'
backend = UFWFrontend(False).backend
if not backend.use_ipv6():
    raise RuntimeError('IPV6=yes is required before enumerating IPv6 rules')
total = backend.get_rules_count(False) + backend.get_rules_count(True)
numbers = []
for number in range(total, 0, -1):
    rule = backend.get_rule_by_number(number)
    if rule is None:
        raise RuntimeError('Unrecognized UFW rule number')
    if rule.v6:
        numbers.append(number)
print('\n'.join(map(str, numbers)))
UFW_NUMBERS
}

ufw_remove_ipv6_rules() {
  local nums n before original_v4
  original_v4=$(sha256sum "$UFW_RULES") || return 1
  # The UFW parser also works while inactive. Re-read after every batch; app
  # profiles can expand to several tuples behind one visible rule number.
  while true; do
    nums=$(ufw_ipv6_rule_numbers) || return 1
    [[ -n "$nums" ]] || break
    before=$nums
    while IFS= read -r n; do
      [[ "$n" =~ ^[0-9]+$ ]] || return 1
      ufw --force delete "$n" >/dev/null || return 1
    done <<<"$nums"
    nums=$(ufw_ipv6_rule_numbers) || return 1
    [[ "$nums" != "$before" ]] || return 1
  done
  ! grep -q '^### tuple ### ' "$UFW_RULES6" || return 1
  [[ "$(sha256sum "$UFW_RULES")" == "$original_v4" ]]
}

configure_ufw() {
  CURRENT_STEP='配置 UFW'
  local ipv6_was_enabled=false status
  if [[ "$PRESERVE_SSH" == true ]]; then
    log '保留现有 UFW 状态与放行规则。'
    return 0
  fi
  if [[ "$UFW_TX" == false ]]; then
    backup_ufw_state
    UFW_TX=true
  fi
  if [[ "$NETWORK_REQUEST" != auto || "$NETWORK_STACK" == dual ]]; then
    if grep -Eiq "^IPV6=['\"]?yes['\"]?$" "$UFW_DEFAULT"; then ipv6_was_enabled=true; fi
    # Expose hidden user6.rules before numbered deletion. Load both families
    # with SSH protection in place before touching existing IPv6 rules.
    set_ufw_ipv6 yes
    if [[ "$ipv6_was_enabled" == false && "$UFW_OLD_ACTIVE" == true ]]; then
      # Rule commands reload user6.rules too. The IPv6 base chains must exist
      # first when moving from IPV6=no, or ip6tables-restore can fail mid-command.
      ufw reload >/dev/null
    fi
  fi
  if [[ "$NETWORK_REQUEST" == ipv4 ]]; then
    ufw_remove_ipv6_rules || die '清理 IPv6 UFW 失败，拒绝关闭 IPv6 支持。'
    set_ufw_ipv6 no
  fi
  ufw default deny incoming >/dev/null
  ufw default allow outgoing >/dev/null
  ufw_allow_port "$SSH_PORT" vps-init-ssh
  if ssh_has_backup_port; then ufw_allow_port 22 vps-init-ssh-backup; fi
  ufw prepend allow 443/tcp comment 'vps-init-443-tcp' >/dev/null
  ufw prepend allow 443/udp comment 'vps-init-443-udp' >/dev/null
  if [[ "$UFW_OLD_ACTIVE" == true ]]; then
    # Apply the updated IPv6 setting without disabling the active firewall.
    ufw reload >/dev/null
  else
    ufw --force enable >/dev/null
  fi
  ufw_is_active || die 'UFW 未成功启用。'
  if [[ "$NETWORK_REQUEST" == dual || ( "$NETWORK_REQUEST" == auto && "$NETWORK_STACK" == dual ) ]]; then
    ufw_sync_generic_ipv6
    ufw reload >/dev/null
  fi
  ufw_delete_comment_rules vps-init-ssh "$SSH_PORT/tcp"
  if ssh_has_backup_port; then
    ufw_delete_comment_rules vps-init-ssh-backup 22/tcp
  else
    # A previous backup rule may have the same match as the new primary rule.
    ufw_delete_comment_rules vps-init-ssh-backup
    ufw_allow_port "$SSH_PORT" vps-init-ssh
  fi
  status=$(ufw status) || die '无法验证 UFW 最终状态。'
  grep -q '^Status: active$' <<<"$status" || die 'UFW 未成功启用。'
  grep -Eq "^${SSH_PORT}/tcp[[:space:]]+ALLOW" <<<"$status" || die 'UFW 未放行新 SSH 端口。'
  if ssh_has_backup_port; then
    grep -Eq '^22/tcp[[:space:]]+ALLOW' <<<"$status" || die 'UFW 未放行 SSH 备用端口。'
  fi
  UFW_TX=false
  SSH_TX=false
  SSH_KEYS_TX=false
}

write_cf_tool() {
  local path
  for path in "$CF_TOOL" "$CF_SERVICE" "$CF_TIMER"; do
    reject_symlink "$path"
    ensure_dir "${path%/*}"
    make_mutable "$path"
  done
  cat >"$CF_TOOL" <<'CFEOF'
#!/usr/bin/env bash
set -Eeuo pipefail
IFS=$'\n\t'
export PATH='/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin'
readonly COMMENT='vps-init-cf8443'
readonly UFW_LOCK_FILE="${UFW_LOCK_FILE:-/run/lock/404-ufw.lock}"
TMP=$(mktemp -d /root/vps-init-cf.XXXXXXXX)
trap 'rm -rf "$TMP"' EXIT
[[ $EUID -eq 0 ]] || { echo 'root required' >&2; exit 1; }
ufw status | grep -q '^Status: active$' || { echo 'UFW inactive' >&2; exit 1; }
refuse() { echo "WARNING: $1; existing Cloudflare 8443 rules were left unchanged." >&2; exit 1; }
for family in v4 v6; do
  curl -fsSL --proto '=https' --retry 3 --connect-timeout 10 --max-time 60 "https://www.cloudflare.com/ips-$family" -o "$TMP/$family" ||
    refuse "downloading the Cloudflare IP$family list failed"
done
# Nothing below is touched unless both lists pass: every line a real network CIDR of the right
# family, a plausible count, and no catch-all, private, loopback or multicast range.
python3 - "$TMP/v4" "$TMP/v6" <<'PY' || refuse 'the downloaded Cloudflare IP lists failed validation'
import ipaddress, sys
LIMITS = {4: (5, 100, 8), 6: (3, 100, 16)}  # version: (min entries, max entries, min prefix length)
for version, path in zip((4, 6), sys.argv[1:]):
    low, high, min_prefix = LIMITS[version]
    with open(path, encoding='ascii', errors='strict') as handle:
        lines = [line.strip() for line in handle if line.strip()]
    networks = set()
    for line in lines:
        if '/' not in line:
            raise SystemExit(f'IPv{version} list: not a CIDR: {line[:60]!r}')
        try:
            network = ipaddress.ip_network(line, strict=True)
        except ValueError as error:
            raise SystemExit(f'IPv{version} list: invalid CIDR {line[:60]!r}: {error}')
        if network.version != version:
            raise SystemExit(f'IPv{version} list: wrong address family: {line}')
        if network.prefixlen < min_prefix:
            raise SystemExit(f'IPv{version} list: range too wide: {line}')
        if (not network.is_global or network.is_private or network.is_loopback or
                network.is_link_local or network.is_multicast or network.is_reserved or
                network.is_unspecified):
            raise SystemExit(f'IPv{version} list: non-public range: {line}')
        networks.add(network)
    if not low <= len(networks) <= high:
        raise SystemExit(f'IPv{version} list: {len(networks)} entries, expected {low}-{high}')
    with open(f'{path}.ok', 'w', newline='\n') as out:
        out.write(''.join(f'{network}\n' for network in sorted(networks)))
PY
# Acquire the shared short-lived UFW lock only after both lists are downloaded and validated.
ufw_lock_dir=${UFW_LOCK_FILE%/*}
if [[ -n "$ufw_lock_dir" && "$ufw_lock_dir" != "$UFW_LOCK_FILE" && ! -d "$ufw_lock_dir" ]]; then
  mkdir -p -- "$ufw_lock_dir"
fi
(
  exec 8>"$UFW_LOCK_FILE"
  flock -w 60 8 || { echo 'Failed to acquire UFW lock within 60s.' >&2; exit 1; }
  # Refuse to pretend 8443 is Cloudflare-only when an unmanaged global allow exists.
  if ufw status | grep -E '^8443/tcp[[:space:]]+ALLOW[[:space:]]+(Anywhere|Anywhere \(v6\))' | grep -vq "# $COMMENT"; then
    echo 'Unmanaged global 8443/tcp ALLOW exists; refusing to modify it.' >&2
    exit 1
  fi
  # Remove only rules owned by this tool, then install the current official list.
  while :; do
    nums=$(ufw status numbered | awk -v c="# $COMMENT" 'index($0,c){n=$0;sub(/^\[[[:space:]]*/,"",n);sub(/\].*/,"",n);gsub(/[[:space:]]/,"",n);if(n~/^[0-9]+$/)print n}' | sort -rn)
    [[ -n "$nums" ]] || break
    while IFS= read -r n; do [[ -n "$n" ]] && ufw --force delete "$n" >/dev/null; done <<<"$nums"
  done
  while IFS= read -r cidr; do [[ -n "$cidr" ]] && ufw allow proto tcp from "$cidr" to any port 8443 comment "$COMMENT" >/dev/null; done <"$TMP/v4.ok"
  if grep -Eq '^IPV6=yes' /etc/default/ufw 2>/dev/null; then
    while IFS= read -r cidr; do [[ -n "$cidr" ]] && ufw allow proto tcp from "$cidr" to any port 8443 comment "$COMMENT" >/dev/null; done <"$TMP/v6.ok"
  fi
  ufw status | grep -Fq "# $COMMENT" || { echo 'No managed rules installed' >&2; exit 1; }
)
CFEOF
  chmod 0755 "$CF_TOOL"
  cat >"$CF_SERVICE" <<EOF
[Unit]
Description=Refresh Cloudflare-only 8443 UFW rules
After=network-online.target ufw.service
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=$CF_TOOL
EOF
  cat >"$CF_TIMER" <<'EOF'
[Unit]
Description=Daily Cloudflare UFW refresh

[Timer]
OnBootSec=10min
OnUnitActiveSec=1d
RandomizedDelaySec=30min
Persistent=true

[Install]
WantedBy=timers.target
EOF
}

configure_console_logging() {
  local content output
  content=$'# 由 404-tool 写入：UFW 拦截日志保留在 journal，避免刷屏控制台。\nkernel.printk = 4 4 1 7'
  if [[ -L "$PRINTK_SYSCTL" || ( -e "$PRINTK_SYSCTL" && ! -f "$PRINTK_SYSCTL" ) ]]; then
    warn "$PRINTK_SYSCTL 不是普通文件，已跳过控制台日志配置。"
    return 0
  fi
  if ! cmp -s -- "$PRINTK_SYSCTL" <(printf '%s\n' "$content") &&
    ! cmp -s -- "$PRINTK_SYSCTL" <(printf '%s\n' "${content/404-tool/404-vps-tools}"); then
    if ! ensure_dir "${PRINTK_SYSCTL%/*}" || ! make_mutable "$PRINTK_SYSCTL" nonfatal ||
      ! printf '%s\n' "$content" >"$PRINTK_SYSCTL" || ! chmod 0644 "$PRINTK_SYSCTL"; then
      warn "无法写入控制台日志配置 $PRINTK_SYSCTL。"
      return 0
    fi
  fi
  if ! output=$(sysctl -q -p "$PRINTK_SYSCTL" 2>&1); then
    warn "控制台日志级别未能生效：$output"
  fi
}

configure_cf8443() {
  CURRENT_STEP='配置 Cloudflare 8443'
  [[ "$PRESERVE_SSH" == false ]] || return 0
  local currently=false
  [[ -x "$CF_TOOL" || -e "$CF_TIMER" ]] && currently=true
  if ufw status 2>/dev/null | grep -Fq '# vps-init-cf8443'; then currently=true || true; fi
  if [[ "$CF8443_MODE" == auto ]]; then
    [[ "$currently" == true ]] || { log 'Cloudflare 8443：默认关闭。'; return 0; }
    CF8443_MODE=enable
  fi
  if [[ "$CF8443_MODE" == enable ]]; then
    write_cf_tool
    systemctl daemon-reload
    "$CF_TOOL"
    systemctl enable --now vps-init-cloudflare-8443.timer >/dev/null
    log 'Cloudflare-only 8443 已启用，并设置每日刷新。'
  else
    ufw_delete_comment_rules 'vps-init-cf8443'
    systemctl disable --now vps-init-cloudflare-8443.timer >/dev/null 2>&1 || true
    rm -f "$CF_SERVICE" "$CF_TIMER" "$CF_TOOL"
    systemctl daemon-reload
    log '已删除本脚本管理的 Cloudflare 8443 配置。'
  fi
}

rollback_fail2ban() {
  local path saved
  clear_fail2ban_probe || warn '无法撤销 Fail2ban 测试封禁。'
  if [[ "$FAIL2BAN_TX" == true ]]; then
    FAIL2BAN_TX=false
    warn '正在回滚 Fail2ban 管理的配置。'
    for path in "${FAIL2BAN_MANAGED_FILES[@]}"; do
      saved="$BACKUP_DIR/fail2ban/$path"
      if [[ -f "$saved" ]]; then
        cp -a -- "$saved" "$FAIL2BAN_DIR/$path" || warn "无法恢复 $FAIL2BAN_DIR/$path"
      else
        rm -f -- "$FAIL2BAN_DIR/$path" || warn "无法移除 $FAIL2BAN_DIR/$path"
      fi
    done
    if [[ "$FAIL2BAN_SERVICE_CHANGED" == true ]]; then
      if [[ "$FAIL2BAN_OLD_ACTIVE" == true ]]; then
        systemctl reload-or-restart fail2ban.service || warn '无法恢复 Fail2ban 服务。'
      else
        systemctl stop fail2ban.service || warn '无法停止 Fail2ban 服务。'
      fi
      if [[ "$FAIL2BAN_OLD_ENABLED" == false ]]; then
        systemctl disable fail2ban.service || warn '无法恢复 Fail2ban 开机自启状态。'
      fi
    fi
  fi
  if [[ "$FAIL2BAN_RUNTIME_MASK" == true ]]; then
    systemctl disable fail2ban.service >/dev/null 2>&1 || true
    systemctl unmask --runtime fail2ban.service || warn '无法移除本次安装的 Fail2ban 临时 mask。'
  fi
}

fail2ban_ufw_active() {
  local status
  command -v ufw >/dev/null 2>&1 || return 1
  status=$(ufw status) || die '无法读取 UFW 状态。'
  [[ "$status" == 'Status: active'* ]]
}

fail2ban_reality_available() {
  local logs
  systemctl is-active --quiet sing-box.service || return 1
  logs=$(journalctl -u sing-box.service -b --no-pager -o cat -n 500) || return 1
  grep -Eq 'inbound/vless\[[^]]+\].*REALITY:' <<<"$logs" && return 0
  grep -Eq 'inbound/vless\[[^]]+\]' <<<"$logs" || return 1
  python3 - "${SINGBOX_CONFIG%/*}" <<'PY'
import json
import os
import sys

try:
    config_dir = sys.argv[1]
    paths = (os.path.join(config_dir, name) for name in os.listdir(config_dir) if name.endswith(".json"))
    config_files = sorted(path for path in paths if os.path.isfile(path))
    if not config_files:
        sys.exit(1)

    inbounds = []
    for path in config_files:
        with open(path, encoding="utf-8") as config:
            document = json.load(config)
        if not isinstance(document, dict):
            sys.exit(1)
        entries = document.get("inbounds", [])
        if not isinstance(entries, list) or not all(isinstance(entry, dict) for entry in entries):
            sys.exit(1)
        inbounds.extend(entries)

    found = False
    for inbound in inbounds:
        if (
            inbound.get("type") == "vless"
            and inbound.get("tls", {}).get("enabled") is True
            and inbound["tls"].get("reality", {}).get("enabled") is True
        ):
            found = True
    sys.exit(0 if found else 1)
except (OSError, ValueError, AttributeError, TypeError):
    sys.exit(1)
PY
}

fail2ban_default_ignoreip() {
  /usr/bin/python3 - "$FAIL2BAN_DIR" <<'PY'
import sys
from fail2ban.client.configreader import ConfigReader

reader = ConfigReader()
reader.setBaseDir(sys.argv[1])
reader.read("jail")
if reader.has_option("DEFAULT", "ignoreip"):
    print(" ".join(reader.get("DEFAULT", "ignoreip").split()))
PY
}

verify_fail2ban_action() {
  local jail=$1 expected=$2 actions
  actions=$(fail2ban-client get "$jail" actions) || return 1
  # Avoid exercising additional custom actions such as mail/webhook notifications.
  [[ "${actions##*$'\n'}" == "$expected" ]] || return 1
  # Force action initialization using an unused documentation address. Verify
  # the kernel-side result because Fail2ban can queue a ban before the action runs.
  local address=192.0.2.254 attempt ok=false firewall banned
  local peer=${SSH_CONNECTION:-}
  peer=${peer%% *}
  [[ "$address" != "$peer" ]] || address=198.51.100.254
  firewall=$(fail2ban_firewall_state "$expected") || return 1
  banned=$(fail2ban-client get "$jail" banip) || return 1
  if grep -Fqw "$address" <<<"$firewall"$'\n'"$banned"; then
    warn "Fail2ban 探测地址 $address 已存在于防火墙规则。"
    return 1
  fi
  FAIL2BAN_PROBE_JAIL=$jail
  FAIL2BAN_PROBE_IP=$address
  local added
  added=$(fail2ban-client set "$jail" banip "$address") || return 1
  if [[ "$added" != 1 ]]; then
    FAIL2BAN_PROBE_IP=''
    return 1
  fi
  for ((attempt=0; attempt<10; attempt++)); do
    if firewall=$(fail2ban_firewall_state "$expected") && grep -Fqw "$address" <<<"$firewall"; then
      ok=true
      break
    fi
    sleep 1
  done
  clear_fail2ban_probe || return 1
  for ((attempt=0; attempt<10; attempt++)); do
    firewall=$(fail2ban_firewall_state "$expected") || return 1
    if ! grep -Fqw "$address" <<<"$firewall"; then
      [[ "$ok" == true ]]
      return
    fi
    sleep 1
  done
  return 1
}

fail2ban_firewall_state() {
  if [[ "$1" == ufw ]]; then ufw status; else nft -n list ruleset; fi
}

clear_fail2ban_probe() {
  [[ -n "$FAIL2BAN_PROBE_IP" ]] || return 0
  fail2ban-client set "$FAIL2BAN_PROBE_JAIL" unbanip "$FAIL2BAN_PROBE_IP" >/dev/null || return 1
  FAIL2BAN_PROBE_IP=''
}

fail2ban_package_installed() {
  local status
  status=$(dpkg-query -W -f='${db:Status-Status}' fail2ban 2>/dev/null) && [[ "$status" == installed ]]
}

configure_fail2ban() {
  CURRENT_STEP='配置 Fail2ban'
  fail2ban_package_installed || die 'Fail2ban 软件包未安装或尚未完成配置。'
  local action=${1:-ufw} reality=true action_config='ufw[blocktype=deny]' path peer=''
  local -a jails=(sshd sshd-slow)
  if [[ "$INSTALL_MODE" == fail2ban ]]; then
    if ! fail2ban_reality_available; then reality=false; fi
    if [[ "$action" == nftables ]]; then action_config='nftables[type=allports]'; fi
    peer=${SSH_CONNECTION:-}
    peer=${peer%% *}
    # Only literal SSH peer addresses may be written to jail config.
    [[ "$peer" =~ ^[0-9A-Fa-f:.]+$ ]] || peer=''
    if systemctl is-active --quiet fail2ban.service; then
      FAIL2BAN_OLD_ACTIVE=true
      fail2ban-client status
    fi
    if systemctl is-enabled --quiet fail2ban.service; then FAIL2BAN_OLD_ENABLED=true; fi
    reject_symlink "$FAIL2BAN_DIR"
    reject_symlink "$FAIL2BAN_DIR/jail.d"
    reject_symlink "$FAIL2BAN_DIR/filter.d"
    install -d -m 0700 "$BACKUP_DIR/fail2ban/jail.d" "$BACKUP_DIR/fail2ban/filter.d"
  fi
  install -d -m 0755 "$FAIL2BAN_DIR/jail.d" "$FAIL2BAN_DIR/filter.d"
  for path in "${FAIL2BAN_MANAGED_FILES[@]}"; do
    reject_symlink "$FAIL2BAN_DIR/$path"
    if [[ "$INSTALL_MODE" == fail2ban && -f "$FAIL2BAN_DIR/$path" ]]; then
      cp -a -- "$FAIL2BAN_DIR/$path" "$BACKUP_DIR/fail2ban/$path"
    fi
    make_mutable "$FAIL2BAN_DIR/$path"
  done
  if [[ "$INSTALL_MODE" == fail2ban ]]; then
    FAIL2BAN_TX=true
    # Replace our legacy global defaults with jail-scoped settings below.
    rm -f -- "$FAIL2BAN_DIR/jail.d/00-vps-init-defaults.local"
  else
    cat >"$FAIL2BAN_DIR/jail.d/00-vps-init-defaults.local" <<'EOF'
[DEFAULT]
backend = systemd
banaction = ufw[blocktype=deny]
ignoreip = 127.0.0.1/8 ::1
EOF
  fi
  cat >"$FAIL2BAN_DIR/jail.d/vps-init-sshd.local" <<'EOF'
[sshd]
enabled = true
filter = sshd
backend = systemd
maxretry = 5
findtime = 10m
bantime = 1d

[sshd-slow]
enabled = true
filter = sshd
backend = systemd
maxretry = 20
findtime = 24h
bantime = 7d
EOF
  if [[ "$reality" == true ]]; then
    if [[ "$INSTALL_MODE" == fail2ban ]]; then jails+=(sing-box-reality sing-box-reality-slow); fi
    cat >"$FAIL2BAN_DIR/filter.d/vps-init-sing-box-reality.conf" <<'EOF'
[Definition]
failregex = ^.*inbound/vless\[[^]]+\]: process connection from \[?<HOST>\]?:\d+: TLS handshake: REALITY: processed invalid connection$
ignoreregex =
journalmatch = _SYSTEMD_UNIT=sing-box.service
EOF
    cat >"$FAIL2BAN_DIR/jail.d/vps-init-sing-box-reality.local" <<'EOF'
[sing-box-reality]
enabled = true
filter = vps-init-sing-box-reality
backend = systemd
maxretry = 300
findtime = 10m
bantime = 7d

[sing-box-reality-slow]
enabled = true
filter = vps-init-sing-box-reality
backend = systemd
maxretry = 500
findtime = 7d
bantime = 28d
EOF
  else
    # Keep the filter available for custom jails that reference it.
    rm -f -- "$FAIL2BAN_DIR/jail.d/vps-init-sing-box-reality.local"
  fi
  if [[ "$INSTALL_MODE" == fail2ban ]]; then
    local ignore_defaults
    ignore_defaults=$(fail2ban_default_ignoreip)
    for path in "$FAIL2BAN_DIR/jail.d/vps-init-sshd.local" "$FAIL2BAN_DIR/jail.d/vps-init-sing-box-reality.local"; do
      [[ -f "$path" ]] || continue
      awk -v action="$action_config" -v ignore="$ignore_defaults 127.0.0.1/8 ::1 $peer" '
        { print }
        /^backend = systemd$/ { print "banaction = " action; print "ignoreip = " ignore }
      ' "$path" >"$TMP_DIR/fail2ban-jail.local"
      install -m 0600 "$TMP_DIR/fail2ban-jail.local" "$path"
    done
  fi
  fail2ban-client -t >/dev/null || die 'Fail2ban 配置测试失败。'
  if [[ "$INSTALL_MODE" == fail2ban ]]; then
    FAIL2BAN_SERVICE_CHANGED=true
    systemctl reload-or-restart fail2ban.service
  else
    systemctl enable fail2ban.service >/dev/null
    systemctl restart fail2ban.service
  fi
  systemctl is-active --quiet fail2ban.service || die 'Fail2ban 服务未运行。'
  local attempt jail
  for ((attempt=0; attempt<15; attempt++)); do fail2ban-client ping >/dev/null 2>&1 && break; sleep 1; done
  fail2ban-client ping >/dev/null 2>&1 || die 'Fail2ban 未响应 fail2ban-client ping。'
  for jail in "${jails[@]}"; do
    fail2ban-client status "$jail" >/dev/null || die "Fail2ban Jail 未运行：$jail"
    if [[ "$INSTALL_MODE" == fail2ban ]]; then
      verify_fail2ban_action "$jail" "$action" || die "Fail2ban 封禁动作验证失败：$jail ($action)"
    fi
  done
  if [[ "$INSTALL_MODE" == fail2ban ]]; then
    systemctl enable fail2ban.service >/dev/null
  fi
  systemctl is-enabled --quiet fail2ban.service || die 'Fail2ban 未设置为开机自启。'
  if [[ "$INSTALL_MODE" == fail2ban ]]; then
    FAIL2BAN_TX=false
    log "Fail2ban 封禁后端=$action；REALITY=$reality；备份=$BACKUP_DIR/fail2ban"
  fi
  log "Fail2ban jails：$(fail2ban-client status | sed -n 's/.*Jail list:[[:space:]]*//p')"
}

# No files, locks, APT refreshes or temporary files are created by audit helpers.
# This prefix is empty in production; offline tests replace the constant in a copy.
readonly AUDIT_ROOT=''

hardening_backup() {
  local path=$1 dest="$BACKUP_DIR/files$1"
  [[ -n "$BACKUP_DIR" ]] || die '缺少备份目录，拒绝修改。'
  reject_symlink "$path"
  if [[ -e "$path" && ! -e "$dest" ]]; then
    install -d -m 0700 "${dest%/*}"
    cp -a -- "$path" "$dest"
  fi
}

trusted_keys_state_path() {
  if [[ ! -e "$TRUSTED_KEYS_STATE" && ! -L "$TRUSTED_KEYS_STATE" && -f "$LEGACY_TRUSTED_KEYS_STATE" ]]; then
    printf '%s\n' "$LEGACY_TRUSTED_KEYS_STATE"
  else
    printf '%s\n' "$TRUSTED_KEYS_STATE"
  fi
}

record_trusted_keys() {
  local fingerprints
  if [[ "$REUSE_PUBLIC_KEY" == true ]]; then fingerprints=$REUSED_KEY_FINGERPRINTS
  else fingerprints=$(ssh_public_key_fingerprints <<<"$PUBLIC_KEY"); fi
  [[ -n "$fingerprints" ]] || die '没有已确认的公钥指纹。'
  write_trusted_keys "$AUTHORIZED_KEYS" "$fingerprints"
}

write_trusted_keys() {
  local file=$1 fingerprints=$2 session=${3:-} state fp
  reject_symlink "${TRUSTED_KEYS_STATE%/*}"
  reject_symlink "$TRUSTED_KEYS_STATE"
  hardening_backup "$TRUSTED_KEYS_STATE"
  state=$(trusted_keys_state_path)
  if [[ -f "$LEGACY_TRUSTED_KEYS_STATE" || -L "$LEGACY_TRUSTED_KEYS_STATE" ]]; then
    reject_symlink "${LEGACY_TRUSTED_KEYS_STATE%/*}"
    hardening_backup "$LEGACY_TRUSTED_KEYS_STATE"
  fi
  install -d -o root -g root -m 0700 "${TRUSTED_KEYS_STATE%/*}"
  if [[ ! -f "$state" ]]; then state=/dev/null; fi
  if (( $# == 3 )); then
    # Hardening always appends, even when the session key is absent from this file.
    awk -F '\t' -v p="$file" -v session="$session" -v fp="$fingerprints" '
      { print }
      $1 == p { recorded=1; if ($2 == fp) known=1 }
      END {
        if (!recorded && session != "" && session != fp) print p "\t" session
        if (!known) print p "\t" fp
      }' "$state" >"$TMP_DIR/trusted-keys" || die '公钥指纹记录生成失败。'
  else
    # Initialization replaces this account's record only.
    { awk -F '\t' -v p="$file" '$1 != p' "$state"
      while IFS= read -r fp; do printf '%s\t%s\n' "$file" "$fp"; done <<<"$fingerprints"
    } >"$TMP_DIR/trusted-keys"
  fi
  install -o root -g root -m 0600 "$TMP_DIR/trusted-keys" "$TRUSTED_KEYS_STATE" || die '公钥指纹记录写入失败。'
  cmp -s "$TMP_DIR/trusted-keys" "$TRUSTED_KEYS_STATE" || die '公钥指纹记录验证失败。'
  if [[ -f "$LEGACY_TRUSTED_KEYS_STATE" ]]; then
    rm -- "$LEGACY_TRUSTED_KEYS_STATE"
    rmdir -- "${LEGACY_TRUSTED_KEYS_STATE%/*}" 2>/dev/null || true
  fi
}

write_security_update_policy() {
  cat <<'EOF'
// Managed by 404-tool. Preserve dpkg holds and exclude external packages.
#clear Unattended-Upgrade::Allowed-Origins;
#clear Unattended-Upgrade::Origins-Pattern;
Unattended-Upgrade::Origins-Pattern {
  "origin=Debian,codename=${distro_codename}-security,label=Debian-Security";
};
Unattended-Upgrade::Package-Blacklist { "^sing-box$"; "^smartdns$"; };
Unattended-Upgrade::Automatic-Reboot "false";
Unattended-Upgrade::Mail "";
APT::Periodic::Enable "1";
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
EOF
}

security_update_units_unmasked() {
  local unit status
  for unit; do
    status=$(systemctl is-enabled "$unit" 2>/dev/null || true)
    case "$status" in masked|masked-runtime) return 1 ;; esac
  done
  return 0
}

security_updates_enabled() {
  local config
  config=$(apt-config dump 2>/dev/null) || return 1
  grep -Fxq 'APT::Periodic::Unattended-Upgrade "1";' <<<"$config" &&
    grep -Fxq 'APT::Periodic::Enable "1";' <<<"$config" &&
    systemctl is-enabled --quiet apt-daily.timer && systemctl is-enabled --quiet apt-daily-upgrade.timer &&
    security_update_units_unmasked apt-daily.service apt-daily-upgrade.service
}

configure_security_updates() {
  CURRENT_STEP='配置自动安全更新'
  [[ "$AUTO_SECURITY" == true ]] || { log '未选择自动安全更新，保留现状。'; return 0; }
  local unit status masked_units='' unmask_error='解除自动更新服务的屏蔽失败，请检查 systemctl 输出。'
  local -a update_units=(unattended-upgrades.service apt-daily.service apt-daily-upgrade.service
                         apt-daily.timer apt-daily-upgrade.timer)
  local -a masked=() masked_runtime=()
  for unit in "${update_units[@]}"; do
    status=$(systemctl is-enabled "$unit" 2>/dev/null || true)
    case "$status" in
      masked) masked+=("$unit") ;;
      masked-runtime) masked_runtime+=("$unit") ;;
      *) continue ;;
    esac
    masked_units+="${masked_units:+ }$unit"
  done
  if [[ -n "$masked_units" ]]; then
    warn "商家镜像屏蔽了自动更新服务，按你的选择解除屏蔽：$masked_units"
    if (( ${#masked[@]} )); then systemctl unmask -- "${masked[@]}" || die "$unmask_error"; fi
    if (( ${#masked_runtime[@]} )); then systemctl unmask --runtime -- "${masked_runtime[@]}" || die "$unmask_error"; fi

    # A persistent mask in /etc can hide a second mask in /run.
    masked_runtime=()
    for unit in "${update_units[@]}"; do
      status=$(systemctl is-enabled "$unit" 2>/dev/null || true)
      if [[ "$status" == masked-runtime ]]; then masked_runtime+=("$unit"); fi
    done
    if (( ${#masked_runtime[@]} )); then systemctl unmask --runtime -- "${masked_runtime[@]}" || die "$unmask_error"; fi
    security_update_units_unmasked "${update_units[@]}" || die "$unmask_error"
    log "已解除屏蔽：$masked_units（如需恢复：systemctl mask $masked_units）"
  fi
  ensure_dir "${SECURITY_APT_CONF%/*}"
  hardening_backup "$SECURITY_APT_CONF"
  write_security_update_policy >"$TMP_DIR/security-policy"
  install -m 0644 "$TMP_DIR/security-policy" "$SECURITY_APT_CONF"
  # Install only after the restrictive policy is in place.
  apt_get install -y unattended-upgrades
  local effective origins
  effective=$(apt-config dump)
  origins=$(awk '/^Unattended-Upgrade::(Origins-Pattern|Allowed-Origins):: /' <<<"$effective")
  # shellcheck disable=SC2016 # APT expands this placeholder at upgrade time.
  [[ "$origins" == 'Unattended-Upgrade::Origins-Pattern:: "origin=Debian,codename=${distro_codename}-security,label=Debian-Security";' ]] ||
    die '自动安全更新来源验证失败，请检查其他 APT 配置。'
  grep -Fxq 'Unattended-Upgrade::Automatic-Reboot "false";' <<<"$effective" || die '禁止自动重启的配置未生效。'
  grep -Fxq 'Unattended-Upgrade::Mail "";' <<<"$effective" || die '禁止邮件的配置未生效。'
  systemctl enable apt-daily.timer apt-daily-upgrade.timer
  security_updates_enabled || die '自动安全更新开机自启验证失败。'
}

start_security_update_timers() {
  [[ "$AUTO_SECURITY" == true ]] || return 0
  CURRENT_STEP='启动自动安全更新定时器'
  systemctl reset-failed apt-daily.timer apt-daily-upgrade.timer 2>/dev/null || true
  if systemctl start apt-daily.timer apt-daily-upgrade.timer &&
     systemctl is-active --quiet apt-daily.timer &&
     systemctl is-active --quiet apt-daily-upgrade.timer; then
    log '已启动自动安全更新定时器（apt-daily.timer、apt-daily-upgrade.timer）。'
  else
    warn '自动安全更新定时器未能立即启动，重启后会自动启动；也可手动运行 systemctl start apt-daily.timer apt-daily-upgrade.timer'
  fi
  return 0
}

check_boot_services() {
  local unit result enabled active extra before
  local -a units=(ssh.service ufw.service smartdns.service fail2ban.service chrony.service cron.service vnstat.service sing-box.service)
  [[ ! -f "$CF_TIMER" ]] || units+=(vps-init-cloudflare-8443.timer)
  units+=(apt-daily.timer apt-daily-upgrade.timer)
  BOOT_REPORT=''
  for unit in "${units[@]}"; do
    before=$(systemctl is-enabled "$unit" 2>/dev/null || true)
    enabled=$before
    result=''
    if [[ "$PRESERVE_SSH" == true && "$unit" =~ ^(ssh|ufw|fail2ban)\.service$ ]]; then
      result='保留 SSH：只报告'
    elif [[ "$unit" == ssh.service ]] && systemctl is-enabled --quiet ssh.socket 2>/dev/null; then
      result='检测到 ssh.socket 自启：只报告，避免冲突'
    elif [[ "$AUTO_SECURITY" != true && "$unit" =~ ^apt-daily(-upgrade)?\.timer$ &&
            ( "$before" == masked || "$before" == masked-runtime ) ]]; then
      result='已被屏蔽（未选自动安全更新，保留现状）'
    else
      if [[ "$unit" == sing-box.service ]]; then configure_singbox_boot_gate; fi
      if [[ "$before" != enabled ]]; then
        printf '%s\t%s\n' "$unit" "$before" >>"$BACKUP_DIR/boot-before.tsv"
        if ! systemctl enable "$unit"; then result='启用失败，请检查'; fi
      fi
      enabled=$(systemctl is-enabled "$unit" 2>/dev/null || true)
      [[ "$enabled" == enabled ]] || result="${result}；未获得持久自启状态"
    fi
    active=$(systemctl is-active "$unit" 2>/dev/null || true)
    extra=''
    if [[ "$unit" == ufw.service ]]; then
      extra="；$(ufw status 2>/dev/null | head -1 || true)"
      if [[ "$PRESERVE_SSH" == false && "$extra" != *'Status: active'* ]]; then result="${result}；ufw 状态不是 active，请检查"; fi
    fi
    if [[ "$unit" == sing-box.service && "$enabled" == enabled ]] && ! singbox_has_config; then extra='；已启用，等待配置'; fi
    BOOT_REPORT+="$unit: ${enabled:-未知} / ${active:-未知}${extra} ${result}"$'\n'
  done
}

audit_add() {
  local target=$3 detail=$4
  target=${target//$'\t'/ }; target=${target//$'\n'/ }; target=${target//$'\r'/ }; target=${target//$'\e'/ }
  detail=${detail//$'\t'/ }; detail=${detail//$'\n'/ }; detail=${detail//$'\r'/ }; detail=${detail//$'\e'/ }
  AUDIT_FINDINGS+=("$1"$'\t'"$2"$'\t'"$target"$'\t'"$detail")
}

# Owner package of a path. Debian 12 dpkg does not resolve the merged-/usr aliases, so a
# package that registered /usr/lib/... is not found through /lib/... (and vice versa);
# try the alias before concluding that nothing owns the path.
audit_package_owner() {
  local candidate record package
  local -a candidates=("$1")
  case "$1" in
    /lib/*|/bin/*|/sbin/*) candidates+=("/usr$1") ;;
    /usr/lib/*|/usr/bin/*|/usr/sbin/*) candidates+=("${1#/usr}") ;;
  esac
  for candidate in "${candidates[@]}"; do
    record=$(dpkg-query -S -- "$candidate" 2>/dev/null | head -1) || continue
    [[ "$record" == *': '* ]] || continue
    package=${record%%: *}
    printf '%s\n' "${package%%,*}"
    return 0
  done
  return 1
}

# FragmentPath of a unit. systemd cannot show template units such as getty@.service, so
# fall back to the standard unit directories.
audit_unit_fragment() {
  local unit=$1 path dir
  path=$(systemctl show -p FragmentPath --value "$unit" 2>/dev/null || true)
  if [[ -z "$path" ]]; then
    for dir in /etc/systemd/system /usr/lib/systemd/system /lib/systemd/system; do
      if [[ -f "$AUDIT_ROOT$dir/$unit" ]]; then path="$dir/$unit"; break; fi
    done
  fi
  printf '%s\n' "$path"
}

audit_apt_policy() {
  LC_ALL=C apt-cache -o Dir::Cache::pkgcache= -o Dir::Cache::srcpkgcache= policy "$@" 2>/dev/null
}

audit_preload_apt_policies() {
  local arch=$1 batch line key
  shift
  for (( batch = 0; batch < $#; batch += 500 )); do
    key=''
    while IFS= read -r line; do
      if [[ "$line" =~ ^([a-z0-9][a-z0-9+.-]*(:[a-z0-9-]+)?):$ ]]; then
        key=${BASH_REMATCH[1]}
        AUDIT_APT_POLICIES[$key]=''
      elif [[ -n "$key" ]]; then
        AUDIT_APT_POLICIES[$key]+="$line"$'\n'
      fi
    done < <(audit_apt_policy -- "${@:batch+1:500}")
    wait "$!" || return 1
    [[ -n "$key" ]] || return 1
  done
  # APT omits the native architecture in its heading, even for e.g. libc6:amd64.
  [[ -n "$arch" ]] || return 0
  for key in "${!AUDIT_APT_POLICIES[@]}"; do
    if [[ "$key" != *:* ]]; then
      AUDIT_APT_POLICIES[$key:$arch]=${AUDIT_APT_POLICIES[$key]}
    fi
  done
}

audit_read_package_policy() {
  local package=$1
  local -n result=$2
  if [[ ${audit_cache_mode:-off} == batched && -n "${AUDIT_APT_POLICIES[$package]+x}" ]]; then
    result=${AUDIT_APT_POLICIES[$package]}
  else
    result=$(audit_apt_policy -- "$package") || return 1
    if [[ ${audit_cache_mode:-off} == batched ]]; then AUDIT_APT_POLICIES[$package]=$result; fi
  fi
}

audit_read_package_version() {
  local package=$1
  local -n result=$2
  if [[ ${audit_cache_mode:-off} != off && -n "${AUDIT_PACKAGE_VERSIONS[$package]-}" ]]; then
    result=${AUDIT_PACKAGE_VERSIONS[$package]}
  else
    result=$(dpkg-query -W -f='${Version}' -- "$package" 2>/dev/null) || return 1
    if [[ ${audit_cache_mode:-off} != off ]]; then AUDIT_PACKAGE_VERSIONS[$package]=$result; fi
  fi
  [[ -n "$result" ]]
}

audit_apt_version_sources() {
  printf '%s\n' "$2" | awk -v version="$1" -v scope="${3:-}" '
    /^[ ]*Version table:[ ]*$/ { in_table=1; selected=0; next }
    !in_table { next }
    /^ \*\*\* / || /^     [^[:space:]]/ {
      versions++
      current=($1 == "***" ? $2 : $1)
      selected=((current "") == (version ""))
      next
    }
    /^       [ ]*-?[0-9]+([[:space:]]|$)/ { if (selected) print; next }
    { selected=0 }
    END { if (scope == "single" && versions != 1) exit 1 }
  '
}

audit_apt_status_only_version() {
  local sources
  sources=$(audit_apt_version_sources "$1" "$2" single) || return 1
  [[ "$sources" =~ ^[[:blank:]]*-?[0-9]+[[:blank:]]+/var/lib/dpkg/status$ ]]
}

audit_debian_official_sources() {
  printf '%s\n' "$AUDIT_APT_SOURCES" | awk '
    /^[ ]*[0-9]+ / {source=$0; sub(/^[ ]*[0-9]+ /,"",source)}
    /release / && /(^|[, ])o=Debian([, ]|$)/ {print source}
  '
}

audit_debian_version() {
  audit_apt_version_sources "$1" "$2" | awk -v sources="$3" '
    BEGIN {n=split(sources,s,"\n"); for(i=1;i<=n;i++) official[s[i]]=1}
    {sub(/^[ ]*-?[0-9]+[ ]+/,""); if(official[$0]) ok=1}
    END {exit !ok}'
}

audit_debian_package() {
  # Require the *installed version* to have an official origin in the local APT cache.
  # No network access. Unknown/obsolete versions are intentionally reported for review.
  local version policy sources
  audit_read_package_version "$1" version || return 1
  audit_read_package_policy "$1" policy || return 1
  if [[ ${audit_cache_mode:-off} == off ]]; then
    sources=$(audit_debian_official_sources) || return 1
  else
    sources=$AUDIT_DEBIAN_SOURCES
  fi
  audit_debian_version "$version" "$policy" "$sources"
}

audit_singbox_sagernet_origin() {
  local version policy
  audit_read_package_version sing-box version || return 1
  audit_read_package_policy sing-box policy || return 1
  audit_apt_version_sources "$version" "$policy" | awk '
    $2 ~ /^https:\/\/deb\.sagernet\.org\/?$/ { found=1 }
    END { exit !found }
  '
}

audit_sagernet_repo_matches() {
  local source="$AUDIT_ROOT/etc/apt/sources.list.d/sagernet.sources"
  local key="$AUDIT_ROOT/etc/apt/keyrings/sagernet.gpg"
  local file status
  [[ -f "$source" && ! -L "$source" && -f "$key" && ! -L "$key" && -s "$key" ]] &&
    cmp -s -- "$source" <(sagernet_repo_source) || return 1
  for file in "$AUDIT_ROOT/etc/apt/sources.list" \
    "$AUDIT_ROOT/etc/apt/sources.list.d/"*.list "$AUDIT_ROOT/etc/apt/sources.list.d/"*.sources; do
    [[ "$file" != "$source" && -f "$file" ]] || continue
    status=0
    LC_ALL=C grep -Fqi -- sagernet.org "$file" 2>/dev/null || status=$?
    [[ "$status" == 1 ]] || return 1
  done
}

audit_smartdns_tool_origin() {
  local installed verification pin="$AUDIT_ROOT$SMARTDNS_APT_PIN"
  installed=$(dpkg-query -W -f='${db:Status-Status}\t${Version}' -- smartdns 2>/dev/null) || return 1
  [[ "$installed" == $'installed\t'"$SMARTDNS_DEB_VERSION" && -f "$pin" && ! -L "$pin" ]] || return 1
  verification=$(LC_ALL=C dpkg --verify smartdns 2>/dev/null) || return 1
  [[ -z "$verification" ]] || awk '$2 != "c" {exit 1}' < <(printf '%s\n' "$verification")
}

audit_session_key() {
  local ip port server serverport pid=$PPID parent comm since logs fp found=''
  IFS=' ' read -r ip port server serverport <<<"${SSH_CONNECTION:-}"
  [[ -n "$ip" && "$port" =~ ^[0-9]+$ && -n "$server" && "$serverport" =~ ^[0-9]+$ ]] || return 1
  # Bind the log to a live sshd ancestor and its start time, not an arbitrary old login.
  while [[ "$pid" =~ ^[0-9]+$ ]] && (( pid > 1 )); do
    comm=$(ps -o comm= -p "$pid") || return 1
    if [[ "$comm" == sshd || "$comm" == sshd-session ]]; then
      since=$(ps -o lstart= -p "$pid") || return 1
      since=$(date -d "$since" '+%Y-%m-%d %H:%M:%S') || return 1
      logs=$(journalctl -b --since "$since" --no-pager -o cat "_PID=$pid" 2>/dev/null) || return 1
      fp=$(printf '%s\n' "$logs" | awk -v ip="$ip" -v port="$port" '
        $1 == "Accepted" && $2 == "publickey" && $5 == "from" && $6 == ip && $7 == "port" && $8 == port {
          for(i=9;i<=NF;i++) if($i ~ /^SHA256:[A-Za-z0-9+\/]+$/) print $i
        }' | sort -u)
      if [[ -n "$fp" ]]; then found+="$fp"$'\n'; fi
    fi
    parent=$(ps -o ppid= -p "$pid") || return 1
    pid=${parent//[[:space:]]/}
  done
  found=$(printf '%s' "$found" | sed '/^$/d' | sort -u)
  [[ -n "$found" && "$found" != *$'\n'* ]] || return 1
  printf '%s\n' "$found"
}

audit_regular_key_path() {
  local path=$1 parent=$1
  [[ -f "$path" && ! -L "$path" ]] || return 1
  while [[ "$parent" != / && -n "$parent" ]]; do
    [[ ! -L "$parent" ]] || return 1
    parent=${parent%/*}
  done
}

audit_keys() {
  local file line fp comment key_type key_info recorded count owner mode ownership state
  local -A seen_fingerprints=()
  local key_info_pattern='^[0-9]+[[:blank:]]+[^[:blank:]]+[[:blank:]](.*)[[:blank:]]\(([^()]*)\)$'
  state=$(trusted_keys_state_path)
  for file in "$AUDIT_ROOT"/root/.ssh/authorized_keys "$AUDIT_ROOT"/home/*/.ssh/authorized_keys; do
    [[ -e "$file" || -L "$file" ]] || continue
    if ! audit_regular_key_path "$file"; then audit_add B keys "$file" '路径不是普通文件或含软链接，只报告'; continue; fi
    recorded=''
    if audit_regular_key_path "$state"; then
      IFS=' ' read -r owner mode < <(stat -c '%u %a' "$state")
      if [[ "$owner" == 0 ]] && (( !(8#$mode & 022) )); then
        recorded=$(awk -F '\t' -v p="$file" '$1 == p {print $2}' "$state")
      fi
    fi
    count=$(ssh_public_key_fingerprints "$file" | sort -u | wc -l) || count=0
    seen_fingerprints=()
    # shellcheck disable=SC2094 # audit_add only appends an in-memory finding.
    while IFS= read -r line || [[ -n "$line" ]]; do
      fp=$(ssh_public_key_fingerprints < <(printf '%s\n' "$line")) || continue
      [[ -n "$fp" ]] || continue
      [[ -z "${seen_fingerprints[$fp]:-}" ]] || continue
      seen_fingerprints[$fp]=1
      [[ -z "$AUDIT_SESSION_KEY" || "$fp" != "$AUDIT_SESSION_KEY" ]] || continue
      if [[ -n "$recorded" ]] && grep -Fxq "$fp" < <(printf '%s\n' "$recorded"); then continue; fi
      comment='' key_type='未知'
      if key_info=$(LC_ALL=C.UTF-8 ssh-keygen -l -f /dev/stdin < <(printf '%s\n' "$line") 2>/dev/null) &&
         [[ "$key_info" =~ $key_info_pattern ]]; then
        comment=${BASH_REMATCH[1]}
        key_type=${BASH_REMATCH[2]}
      fi
      if [[ -z "$comment" || "$comment" == 'no comment' ]]; then comment='无注释'; fi
      ownership='没有归属记录'
      if [[ -n "$recorded" ]]; then ownership='不是你提供的'; fi
      if [[ -n "$AUDIT_SESSION_KEY" ]]; then
        if [[ -z "$recorded" ]]; then ownership+='，请选择保留哪些'; fi
        audit_add A key "$file" "$fp；$ownership；$comment（$key_type）；共 $count 把；当前会话=未匹配"
      else
        audit_add B keys "$file" "$fp；$ownership；$comment（$key_type）；共 $count 把；当前会话=无法确定，只报告"
      fi
    done <"$file"
  done
}

readonly CLOUD_DISABLED_FLAG='/etc/cloud/cloud-init.disabled'
readonly CLOUD_STATIC_HINT='如果商家迁移机器、更换 IP，需要用 VNC 修改网络配置，或删除 /etc/cloud/cloud-init.disabled 重新启用 cloud-init。'
CLOUD_NET_KIND=''
CLOUD_NET_STATIC=false
CLOUD_NET_REASON=''

# True when any cloud-init configuration lists the plain "boot" event under
# updates: network: when: (network is regenerated on every boot). Block lists, inline
# lists and one-line flow mappings are understood; boot-new-instance is not "boot".
audit_cloud_boot_regenerates() {
  local file
  for file in "$AUDIT_ROOT"/etc/cloud/cloud.cfg "$AUDIT_ROOT"/etc/cloud/cloud.cfg.d/*.cfg; do
    [[ -f "$file" ]] || continue
    if awk '
      function indent(s) { match(s, /^ */); return RLENGTH }
      function scan(s,    n, t, k) {
        n = split(s, t, /[^A-Za-z0-9_-]+/)
        for (k = 1; k <= n; k++) if (t[k] == "boot") bad = 1
      }
      { sub(/\r$/, "") }
      /^[[:space:]]*(#|$)/ { next }
      { i = indent($0) }
      inupd && i <= ui { inupd = 0; innet = 0; inwhen = 0 }
      innet && i <= ni { innet = 0; inwhen = 0 }
      inwhen && i <= wi && $0 !~ /^[[:space:]]*-/ { inwhen = 0 }
      /^[[:space:]]*updates:[[:space:]]*(#.*)?$/ { inupd = 1; ui = i; next }
      /^[[:space:]]*updates:.*when:/ { r = $0; sub(/.*when:/, "", r); scan(r); next }
      inupd && /^[[:space:]]*network:[[:space:]]*(#.*)?$/ { innet = 1; ni = i; next }
      inupd && /^[[:space:]]*network:.*when:/ { r = $0; sub(/.*when:/, "", r); scan(r); next }
      innet && /^[[:space:]]*when:/ { inwhen = 1; wi = i; r = $0; sub(/^[^:]*:/, "", r); scan(r); next }
      inwhen { scan($0) }
      END { exit !bad }' "$file"; then return 0; fi
  done
  return 1
}

audit_network_regular_file() {
  [[ -f "$1" && ! -L "$1" && -s "$1" ]]
}

# R4: cloud-init may be switched off only when the network configuration already lives in
# regular files under /etc (ifupdown, netplan or systemd-networkd) and cloud-init is not
# told to regenerate it on every boot. DHCP, SLAAC and static addresses are all fine.
# Returns 0 when safe; always sets CLOUD_NET_KIND / CLOUD_NET_STATIC / CLOUD_NET_REASON.
audit_cloud_network_classify() {
  local file kinds='' static=false methods
  CLOUD_NET_KIND='' CLOUD_NET_STATIC=false CLOUD_NET_REASON=''
  if audit_cloud_boot_regenerates; then
    CLOUD_NET_REASON='cloud-init 配置了每次开机重新生成网络（updates: network: when 含 boot）'
    return 1
  fi
  local -a ifupdown_files=("$AUDIT_ROOT/etc/network/interfaces")
  if grep -Eqs '^[[:space:]]*source(-directory)?[[:space:]]+/etc/network/interfaces\.d(/\*)?[[:space:]]*$' "$AUDIT_ROOT/etc/network/interfaces"; then
    ifupdown_files+=("$AUDIT_ROOT"/etc/network/interfaces.d/*)
  fi
  for file in "${ifupdown_files[@]}"; do
    audit_network_regular_file "$file" || continue
    methods=$(awk '/^[[:space:]]*#/ {next}
      $1 == "iface" && $2 != "lo" && $3 ~ /^inet6?$/ && $4 ~ /^(dhcp|static|auto)$/ {print $4}' "$file")
    [[ -n "$methods" ]] || continue
    kinds+=' ifupdown'
    if grep -Fxq static < <(printf '%s\n' "$methods"); then static=true; fi
  done
  for file in "$AUDIT_ROOT"/etc/netplan/*.yaml; do
    audit_network_regular_file "$file" || continue
    grep -Eq '^[[:space:]]*(ethernets|bonds|bridges|vlans|wifis):' "$file" || continue
    kinds+=' netplan'
    # nameservers: addresses: are DNS servers, not interface addresses.
    if awk '
      function indent(s) { match(s, /^ */); return RLENGTH }
      /^[[:space:]]*(#|$)/ { next }
      { i = indent($0); if (ns && i <= nsi) ns = 0 }
      /^[[:space:]]*nameservers:/ { ns = 1; nsi = i; next }
      !ns && /^[[:space:]]*(addresses|gateway4|gateway6):/ { found = 1 }
      END { exit !found }' "$file"; then static=true; fi
  done
  for file in "$AUDIT_ROOT"/etc/systemd/network/*.network; do
    audit_network_regular_file "$file" || continue
    grep -Eq '^[[:space:]]*(DHCP|Address|Gateway|IPv6AcceptRA)=' "$file" || continue
    kinds+=' systemd-networkd'
    if grep -Eq '^[[:space:]]*(Address|Gateway)=' "$file"; then static=true; fi
  done
  if [[ -z "$kinds" ]]; then
    CLOUD_NET_REASON='/etc 下没有 ifupdown、netplan 或 systemd-networkd 的普通网络配置文件，网络配置可能只存在于 /run'
    return 1
  fi
  CLOUD_NET_KIND=${kinds# }
  CLOUD_NET_STATIC=$static
  return 0
}

audit_cloud_init_present() {
  [[ "$(dpkg-query -W -f='${db:Status-Status}' -- cloud-init 2>/dev/null || true)" == installed || -f "$AUDIT_ROOT/etc/cloud/cloud.cfg" ]]
}

# R5 vendor agent names, matched case-insensitively against process names, service
# names and install paths (any path component).
readonly -a VENDOR_AGENT_NAMES=(
  aliyun-service assist_daemon AliYunDun AliYunDunUpdate aegis argusagent cloudmonitor
  YDService YDLive barad_agent sgagent tat_agent
  hostguard uniagent telescope
  amazon-ssm-agent google-guest-agent walinuxagent waagent oracle-cloud-agent
)

audit_agent_name_for() {
  local text=${1,,} name lname
  [[ -n "$text" ]] || return 1
  for name in "${VENDOR_AGENT_NAMES[@]}"; do
    lname=${name,,}
    if [[ "$text" == "$lname" || "/$text/" == *"/$lname/"* ]]; then printf '%s\n' "$name"; return 0; fi
  done
  return 1
}

# ps truncates process names to 15 characters.
audit_agent_comm_prefix() {
  local comm=${1,,} name
  (( ${#comm} == 15 )) || return 1
  for name in "${VENDOR_AGENT_NAMES[@]}"; do
    if [[ "${name,,}" == "$comm"* ]]; then printf '%s\n' "$name"; return 0; fi
  done
  return 1
}

audit_agents() {
  local pid comm exe name unit frag exec prefix path kind package owner seen=$'\n' key
  local -a evidence=() units=()
  while IFS=' ' read -r pid comm; do
    [[ "$pid" =~ ^[0-9]+$ ]] || continue
    exe=$(readlink -f "$AUDIT_ROOT/proc/$pid/exe" 2>/dev/null || true)
    name=$(audit_agent_name_for "$comm" || audit_agent_comm_prefix "$comm" || audit_agent_name_for "$exe" || true)
    [[ -z "$name" ]] || evidence+=("$name"$'\t'process$'\t'"${exe:-$comm}")
  done < <(ps -eo pid=,comm= 2>/dev/null || true)
  # systemctl show rejects template units (getty@.service) and then prints nothing for the
  # whole call, so templates are matched by name only.
  mapfile -t units < <(systemctl list-unit-files --type=service --no-legend --no-pager 2>/dev/null | awk 'NF && $1 !~ /@\.service$/ {print $1}' || true)
  while IFS= read -r unit; do
    name=$(audit_agent_name_for "${unit%.service}" || true)
    [[ -z "$name" ]] || evidence+=("$name"$'	'service$'	'"$(audit_unit_fragment "$unit")")
  done < <(systemctl list-unit-files --type=service --no-legend --no-pager 2>/dev/null | awk 'NF && $1 ~ /@\.service$/ {print $1}' || true)
  if (( ${#units[@]} > 0 )); then
    while IFS=$'\t' read -r unit frag exec; do
      name=$(audit_agent_name_for "${unit%.service}" || audit_agent_name_for "$frag" || audit_agent_name_for "$exec" || true)
      [[ -z "$name" ]] || evidence+=("$name"$'\t'service$'\t'"${frag:-$unit}")
    done < <(systemctl show -p Id,FragmentPath,ExecStart --no-pager -- "${units[@]}" 2>/dev/null | awk '
      function flush() { if (id != "") printf "%s\t%s\t%s\n", id, frag, ex; id = frag = ex = "" }
      /^$/ { flush() }
      /^Id=/ { id = substr($0, 4) }
      /^FragmentPath=/ { frag = substr($0, 14) }
      /^ExecStart=/ { if (match($0, /path=[^ ;]+/)) ex = substr($0, RSTART + 5, RLENGTH - 5) }
      END { flush() }' || true)
  fi
  for package; do
    name=$(audit_agent_name_for "${package%%:*}" || true)
    [[ -z "$name" ]] || evidence+=("$name"$'\t'package$'\t'"$package")
  done
  for prefix in /usr/local /usr/local/share /usr/local/qcloud /opt /usr/sbin /usr/bin /usr/local/sbin /usr/local/bin; do
    for name in "${VENDOR_AGENT_NAMES[@]}"; do
      for path in "$prefix/$name" "$prefix/${name,,}"; do
        if [[ -e "$AUDIT_ROOT$path" ]]; then evidence+=("$name"$'\t'path$'\t'"$path"); break; fi
      done
    done
  done
  for key in "${evidence[@]}"; do
    IFS=$'\t' read -r name kind path <<<"$key"
    if [[ "$kind" == package ]]; then owner=${path%%:*}; else owner=$(audit_package_owner "$path" || true); fi
    if [[ -n "$owner" ]]; then
      # Same-name packages from the official Debian archive are not vendor agents.
      if audit_debian_package "$owner"; then continue; fi
      [[ "$seen" != *$'\n'"pkg:$owner"$'\n'* ]] || continue
      seen+="pkg:$owner"$'\n'
      audit_add A agent "$owner" "商家 agent「$name」由软件包 $owner 安装，该包不是 Debian 官方源；可预览 purge 后确认。卸载后该商家的监控、重置密码等面板功能可能失效"
    else
      [[ "$seen" != *$'\n'"file:$name"$'\n'* ]] || continue
      seen+="file:$name"$'\n'
      audit_add B agent "$name" "商家 agent（$kind：$path）不是软件包安装的，只报告；请按商家文档手动卸载（例如官方卸载脚本），拿不准就联系商家或用官方系统重装"
    fi
  done
}

collect_security_audit() {
  AUDIT_FINDINGS=()
  AUDIT_SESSION_KEY=$(audit_session_key) || AUDIT_SESSION_KEY=''
  AUDIT_APT_SOURCES=$(audit_apt_policy || true)
  local file package status unit path uid user effective command keys listener local_address pid exe cloud_detail exim4_found=false key_ok=true key_path
  local arch version audit_cache_mode=batched
  local release flavour meta policy candidate package_detail
  local auto_packages='' auto_state=unread auto_alias
  local AUDIT_DEBIAN_SOURCES
  AUDIT_DEBIAN_SOURCES=$(audit_debian_official_sources)
  local -a key_paths=() installed_packages=()
  # The origin helpers share these caches for the lifetime of this audit only.
  local -A AUDIT_APT_POLICIES=() AUDIT_PACKAGE_VERSIONS=()
  arch=$(dpkg --print-architecture 2>/dev/null) || arch=''
  while IFS=$'\t' read -r package status version; do
    [[ "$status" == installed ]] || continue
    installed_packages+=("$package")
    AUDIT_PACKAGE_VERSIONS[$package]=$version
    if [[ -n "$arch" ]]; then
      case "$package" in
        *:"$arch") AUDIT_PACKAGE_VERSIONS[${package%:*}]=$version ;;
        *:*) ;;
        *) AUDIT_PACKAGE_VERSIONS[$package:$arch]=$version ;;
      esac
    fi
  done < <(dpkg-query -W -f='${binary:Package}\t${db:Status-Status}\t${Version}\n' 2>/dev/null || true)
  if ! audit_preload_apt_policies "$arch" "${installed_packages[@]}"; then
    AUDIT_APT_POLICIES=()
    audit_cache_mode=per-package
  fi
  audit_keys
  [[ -n "$AUDIT_SESSION_KEY" ]] || audit_add B keys session '无法确定当前 SSH 公钥，禁止删除任何公钥'
  if audit_cloud_init_present && [[ ! -e "$CLOUD_DISABLED_FLAG" ]]; then
    if audit_cloud_network_classify; then
      cloud_detail="网络配置已写在 /etc 的普通文件里（$CLOUD_NET_KIND），关闭后网络不受影响；关闭方式：创建 /etc/cloud/cloud-init.disabled；恢复：删除这个文件"
      [[ "$CLOUD_NET_STATIC" != true ]] || cloud_detail+="；使用静态地址：$CLOUD_STATIC_HINT"
      audit_add A cloud cloud-init "$cloud_detail"
    else
      audit_add B cloud-skip cloud-init "不关闭 cloud-init：$CLOUD_NET_REASON；只跳过这一项，其他项照常进行"
    fi
  fi
  [[ $(qemu_guest_agent_status) != installed ]] || audit_add A qga qemu-guest-agent '面板通信助手，可复用现有安全卸载流程'
  audit_agents "${installed_packages[@]}"
  release=$(uname -r) || release=''
  for package in "${installed_packages[@]}"; do
    case "${package%%:*}" in exim4|exim4-*) exim4_found=true ;; esac
    if audit_debian_package "$package"; then continue; fi
    if [[ "$package" == sing-box ]] && audit_singbox_sagernet_origin; then
      if audit_sagernet_repo_matches; then continue; fi
      audit_add B package "$package" 'sing-box 来自 deb.sagernet.org，但源配置或密钥文件不是本工具写入的版本，请核实'
    elif [[ "$package" == smartdns ]] && audit_smartdns_tool_origin; then
      continue
    else
      package_detail='本地缓存不能证明已安装版本来自 Debian 官方源（包括缓存缺失或旧版本），请核实'
      if [[ -n "$release" && "${package%%:*}" == "linux-image-$release" ]]; then
        package_detail='当前正在运行的内核，不能删除'
        flavour=${release##*[0-9]-}
        meta=linux-image-$flavour
        if [[ -z "${AUDIT_PACKAGE_VERSIONS[$meta]-}" ]]; then
          candidate=''
          if audit_read_package_policy "$meta" policy; then
            candidate=$(awk '$1 == "Candidate:" {print $2; exit}' <<<"$policy")
          fi
          if [[ -n "$candidate" && "$candidate" != '(none)' ]]; then
            package_detail+="；系统里没有内核元包 $meta，大版本升级后内核拿不到更新：请运行 apt-get install $meta 后重启"
          else
            package_detail+="；系统里没有内核元包 $meta，当前软件源里也找不到它，请确认内核来源"
          fi
        fi
      elif audit_read_package_policy "$package" policy; then
        candidate=$(awk '$1 == "Candidate:" {print $2; exit}' <<<"$policy")
        if [[ "$candidate" == '(none)' ]] || audit_apt_status_only_version "${AUDIT_PACKAGE_VERSIONS[$package]}" "$policy"; then
          package_detail='当前软件源里已没有这个包（多为系统大版本升级后遗留的旧包），不需要可用 [7] 系统清理'
          if [[ "$auto_state" == unread ]]; then
            if auto_packages=$(apt-mark showauto 2>/dev/null); then auto_state=known; else auto_state=failed; fi
          fi
          if [[ "$auto_state" == known ]]; then
            # APT may omit the native architecture; keep foreign architectures distinct.
            auto_alias=$package
            if [[ -n "$arch" ]]; then
              case "$package" in
                *:"$arch") auto_alias=${package%:*} ;;
                *:*) ;;
                *) auto_alias=$package:$arch ;;
              esac
            fi
            if ! grep -Fxq -e "$package" -e "$auto_alias" <<<"$auto_packages"; then
              package_detail="当前软件源里已没有这个包（多为系统大版本升级后遗留的旧包）；它是手动安装的，[7] 不会删，不需要可运行 apt-get remove $package"
            fi
          fi
        elif [[ -n "$candidate" && "$candidate" != "${AUDIT_PACKAGE_VERSIONS[$package]}" ]] &&
             audit_debian_version "$candidate" "$policy" "$AUDIT_DEBIAN_SOURCES"; then
          package_detail="已安装版本不在当前软件源里，源里有 $candidate：先运行 [6] 更新系统再看"
        fi
      fi
      audit_add B package "$package" "$package_detail"
    fi
  done
  if [[ "$exim4_found" == true ]]; then
    audit_add A mail exim4 'Debian 邮件服务，VPS 上一般用不上；卸载后 cron 任务的输出邮件将无法投递。先模拟 purge，连带删除其他包时还需额外确认'
  fi
  while IFS=' ' read -r unit _; do
    [[ -n "$unit" ]] || continue
    path=$(audit_unit_fragment "$unit")
    if [[ -z "$path" ]] || ! audit_package_owner "$path" >/dev/null; then audit_add B service "$unit" "已启用但服务文件不属于软件包：${path:-找不到服务文件}"; fi
    # Drop-ins can change an otherwise official service's executable. The sing-box start
    # condition written by this installer is its own file and expected.
    for path in $(systemctl show -p DropInPaths --value "$unit" 2>/dev/null | tr ' ' '\n' || true); do
      if [[ "$unit" == sing-box.service && "$path" == "$SINGBOX_DROPIN" ]]; then continue; fi
      if ! audit_package_owner "$path" >/dev/null; then audit_add B service "$unit" "额外的服务覆盖文件：$path"; fi
    done
  done < <(systemctl list-unit-files --state=enabled --type=service --no-legend --no-pager 2>/dev/null || true)
  for file in "$AUDIT_ROOT"/etc/crontab "$AUDIT_ROOT"/etc/cron.d/* "$AUDIT_ROOT"/etc/cron.{hourly,daily,weekly,monthly}/* "$AUDIT_ROOT"/var/spool/cron/crontabs/*; do
    [[ -f "$file" ]] || continue
    if ! audit_package_owner "$file" >/dev/null; then audit_add B cron "$file" '计划任务文件不属于软件包，请看一眼其中的命令'; fi
  done
  for file in "$AUDIT_ROOT"/etc/sudoers.d/*; do
    [[ -s "$file" && "$file" != */README ]] || continue
    if [[ -r "$file" ]] && awk '
      /\\[[:space:]]*$/ || /^[[:space:]]*#(include|[0-9])/ { exit 1 }
      /^[[:space:]]*(#|$)/ { next }
      !/^[[:space:]]*root[[:space:]]+ALL[[:space:]]*=[[:space:]]*(\(ALL(:ALL)?\)[[:space:]]*)?(NOPASSWD:[[:space:]]*)?ALL[[:space:]]*$/ { exit 1 }
    ' "$file" 2>/dev/null; then continue; fi
    audit_add B sudo "$file" '额外的提权规则，请确认谁可以获得 root 权限'
  done
  while IFS= read -r listener; do
    IFS=$' \t' read -r _ _ _ _ local_address _ <<<"$listener"
    while IFS= read -r pid; do
      [[ -n "$pid" ]] || continue
      exe=$(readlink -f "$AUDIT_ROOT/proc/$pid/exe" 2>/dev/null || true)
      package=$(audit_package_owner "$exe" || true)
      if [[ "$package" == smartdns ]] && audit_smartdns_tool_origin; then
        [[ "$local_address" == 127.0.0.1:53 || "$local_address" == '[::1]:53' ]] && continue
      elif [[ -n "$package" ]] && audit_debian_package "$package"; then
        continue
      elif [[ "$package" == sing-box ]] && audit_singbox_sagernet_origin && audit_sagernet_repo_matches; then
        continue
      fi
      audit_add B port "$pid" "$listener；程序=$exe；来源=${package:-不属于软件包}"
    done < <(grep -oE 'pid=[0-9]+' <<<"$listener" | cut -d= -f2 | sort -u)
  done < <(ss -H -lntup 2>/dev/null || true)
  [[ ! -s "$AUDIT_ROOT/etc/ld.so.preload" ]] || audit_add C preload /etc/ld.so.preload '存在全局预加载，可能影响每个程序；建议用官方镜像重装'
  while IFS=: read -r user _ uid _; do
    [[ "$uid" != 0 || "$user" == root ]] || audit_add C uid "$user" '除 root 外还有 UID 0 用户；建议用官方镜像重装'
  done <"$AUDIT_ROOT/etc/passwd"
  if effective=$(sshd -T 2>/dev/null); then
    command=$(printf '%s\n' "$effective" | awk '$1=="authorizedkeyscommand" {$1=""; sub(/^ /, ""); print}')
    keys=$(printf '%s\n' "$effective" | awk '$1=="authorizedkeysfile" {$1=""; sub(/^ /, ""); print}')
    [[ "$command" == none ]] || audit_add C ssh AuthorizedKeysCommand "公钥通过额外命令获取：$command；只报告，不改 sshd，建议官方重装"
    # Defaults are .ssh/authorized_keys (+ .ssh/authorized_keys2 on older OpenSSH); the
    # installer itself pins .ssh/authorized_keys. Anything else is reported.
    IFS=' ' read -ra key_paths < <(printf '%s\n' "$keys")
    for key_path in "${key_paths[@]}"; do
      case "$key_path" in .ssh/authorized_keys|.ssh/authorized_keys2) ;; *) key_ok=false ;; esac
    done
    [[ "$keys" == *.ssh/authorized_keys* && "$key_ok" == true ]] || audit_add C ssh AuthorizedKeysFile "公钥文件位置不是 Debian 默认值：$keys；只报告，不改 sshd，建议官方重装"
  else audit_add B ssh sshd 'sshd -T 无法读取有效配置，未能完成 SSH 配置检查'; fi
}

audit_type_label() {
  case "$1" in
    key|keys) printf '登录公钥' ;;
    cloud) printf 'cloud-init' ;;
    cloud-skip) printf 'cloud-init（已跳过）' ;;
    qga) printf 'QEMU Guest Agent' ;;
    agent) printf '商家 agent' ;;
    mail) printf '邮件服务 exim4' ;;
    package) printf '非 Debian 官方源软件包' ;;
    service) printf '非软件包服务' ;;
    cron) printf '非软件包计划任务' ;;
    sudo) printf '额外 sudo 规则' ;;
    port) printf '监听端口' ;;
    preload) printf '全局预加载' ;;
    uid) printf '额外 UID 0 用户' ;;
    ssh) printf 'SSH 公钥配置' ;;
    *) printf '%s' "$1" ;;
  esac
}

# One plain-language sentence per category, printed once under each level.
audit_type_help() {
  case "$1" in
    key|keys) printf '能用来登录这台服务器的钥匙；不是你提供的钥匙等于别人手里有备用钥匙。' ;;
    cloud) printf '商家镜像里的开机配置程序，每次开机可能改网络、改密码；网络已固定在 /etc 里时可以关掉。' ;;
    cloud-skip) printf '这台机器网络可能依赖 cloud-init，关掉有失联风险，所以只跳过它这一项。' ;;
    qga) printf '商家面板和虚拟机之间的通信助手，面板的重置密码等功能要靠它。' ;;
    agent) printf '云厂商装的监控、安全或管理客户端，常驻后台。' ;;
    mail) printf '本机邮件服务，VPS 一般用不上；卸载后 cron 的邮件通知无法投递。' ;;
    package) printf '不是从 Debian 官方源装的软件，可能是你自己装的，请确认来源。' ;;
    service) printf '开机自动运行、但不属于任何软件包的服务，请确认是你装的。' ;;
    cron) printf '定时任务文件不属于任何软件包，请看一眼里面执行什么。' ;;
    sudo) printf '额外授予的 root 提权规则，请确认谁拥有。' ;;
    port) printf '由非官方软件监听的网络端口，请确认你知道它是什么。' ;;
    preload) printf '系统层面强制给所有程序加载的库，正常系统里应该是空的。' ;;
    uid) printf 'root 之外还有拥有 root 权限的账号。' ;;
    ssh) printf 'SSH 获取登录公钥的方式被改过，可能存在你看不到的后门入口。' ;;
  esac
}

print_security_audit() {
  local mode=${1:-summary} level title desc level_color row count type target detail seen label help
  ui_use_target out
  printf '\n'
  ui_box_top '安全体检报告'
  for level in A B C; do
    if [[ "$level" != A ]]; then ui_box_sep; fi
    case "$level" in
      A)
        title='A 建议删除'
        desc='这些是登录钥匙或商家助手；确认不需要再处理，默认保留。'
        level_color="$C_YELLOW" ;;
      B)
        title='B 需要你看一眼'
        desc='这些有额外权限或后台行为；可能是你装的，只报告。'
        level_color="$C_CYAN" ;;
      C)
        title='C 严重异常'
        desc='这些会改变系统或登录信任；只报告，建议用官方系统重装。'
        level_color="${C_BOLD}${C_RED}" ;;
    esac
    count=0
    for row in "${AUDIT_FINDINGS[@]}"; do [[ "$row" != "$level"$'\t'* ]] || count=$((count + 1)); done
    ui_box_line_color "$level_color" "${title}（${count} 项）"
    ui_box_line_color "$C_DIM" "  ${desc}"
    if [[ "$mode" == full ]]; then
      seen=$'\n'
      for row in "${AUDIT_FINDINGS[@]}"; do
        [[ "$row" == "$level"$'\t'* ]] || continue
        IFS=$'\t' read -r _ type target detail <<<"$row"
        if [[ "$seen" != *$'\n'"$type"$'\n'* ]]; then
          seen+="$type"$'\n'
          label=$(audit_type_label "$type")
          help=$(audit_type_help "$type")
          ui_box_line "  ▸ ${label}：${help}" "  ${level_color}▸ ${label}${C_RESET}：${help}"
        fi
        ui_box_line "      - ${target} — ${detail}"
      done
    fi
  done
  ui_box_sep
  ui_box_line "当前会话公钥：${AUDIT_SESSION_KEY:-无法确定，禁止删除公钥}"
  ui_box_bottom
}

hardening_trust_key() {
  local file=$1 fp=$2 session fingerprints
  if ! session=$(audit_session_key) || [[ "$session" != "$AUDIT_SESSION_KEY" ]]; then
    warn '当前会话发生变化，跳过。'
    return 0
  fi
  if ! audit_regular_key_path "$file"; then
    warn '公钥路径不安全，跳过。'
    return 0
  fi
  if ! fingerprints=$(ssh_public_key_fingerprints "$file") || ! grep -Fxq "$fp" <<<"$fingerprints"; then
    warn '这把公钥已不在文件里，跳过。'
    return 0
  fi
  if ! grep -Fxq "$session" <<<"$fingerprints"; then session=''; fi
  write_trusted_keys "$file" "$fp" "$session"
  log "已标记为你的钥匙，以后体检不再列出：$fp"
  HARDENING_ACTIONS+=("已把 $file 中的 $fp 标记为你的钥匙；恢复：从 $TRUSTED_KEYS_STATE 删掉这一行")
}

hardening_delete_key() {
  HARDENING_KEY_DELETED=false
  local file=$1 remove=$2 session before after line fp stage="$TMP_DIR/authorized-keys" original count
  session=$(audit_session_key) || { warn '无法确定当前会话公钥，只报告，禁止删除。'; return 0; }
  [[ "$remove" != "$session" ]] || { warn '不能删除当前 SSH 会话的公钥。'; return 0; }
  audit_regular_key_path "$file" || { warn '公钥路径不安全，跳过。'; return 0; }
  original=$(sha256sum -- "$file")
  before=$(ssh_public_key_fingerprints "$file" | sort -u) || { warn '无法完整解析公钥，跳过。'; return 0; }
  if ! grep -Fxq "$remove" <<<"$before"; then
    warn '这把公钥已不在文件里，跳过。'
    return 0
  fi
  count=$(wc -l <<<"$before")
  (( count > 1 )) || { warn '至少保留一把公钥，跳过。'; return 0; }
  : >"$stage"
  while IFS= read -r line || [[ -n "$line" ]]; do
    fp=$(ssh_public_key_fingerprints <<<"$line" || true)
    [[ "$fp" == "$remove" ]] || printf '%s\n' "$line" >>"$stage"
  done <"$file"
  after=$(ssh_public_key_fingerprints "$stage" | sort -u) || { warn '删除后的公钥校验失败，跳过。'; return 0; }
  [[ -n "$after" ]] || { warn '至少保留一把有效公钥。'; return 0; }
  if grep -Fxq "$session" <<<"$before"; then grep -Fxq "$session" <<<"$after" || die '当前会话公钥保护失败。'; fi
  [[ "$(sha256sum -- "$file")" == "$original" && "$(audit_session_key || true)" == "$session" ]] || { warn '公钥或当前会话发生变化，跳过。'; return 0; }
  command -v python3 >/dev/null || { warn '缺少 python3，无法安全原子替换公钥，只报告。'; return 0; }
  # Open every parent with O_NOFOLLOW and pin it by fd: a user's writable home
  # must never let a rename/symlink race redirect root's writes elsewhere.
  # The stage stays in root's private temp dir; cross-filesystem moves safely fail.
  if ! python3 - "$file" "$stage" "${original%% *}" "$BACKUP_DIR" <<'KEY_REPLACE'
import hashlib
import os
import stat
import sys

path, stage, digest, backup = sys.argv[1:]
directory = os.open('/', os.O_RDONLY | os.O_DIRECTORY)
try:
    parts = path.split('/')[1:]
    if not parts or any(p in ('', '.', '..') for p in parts):
        raise ValueError('unsafe path')
    for part in parts[:-1]:
        child = os.open(part, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=directory)
        os.close(directory)
        directory = child
    source = os.open(parts[-1], os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=directory)
    try:
        attrs = os.fstat(source)
        if not stat.S_ISREG(attrs.st_mode) or attrs.st_nlink != 1:
            raise ValueError('not a single regular file')
        with os.fdopen(os.dup(source), 'rb') as stream:
            data = stream.read()
        if hashlib.sha256(data).hexdigest() != digest:
            raise ValueError('authorized_keys changed')
        destination = backup + '/files' + path
        os.makedirs(os.path.dirname(destination), mode=0o700, exist_ok=True)
        if not os.path.lexists(destination):
            with open(destination, 'xb') as stream:
                stream.write(data)
                stream.flush()
                os.fsync(stream.fileno())
            os.chown(destination, attrs.st_uid, attrs.st_gid)
            os.chmod(destination, stat.S_IMODE(attrs.st_mode))
        os.chown(stage, attrs.st_uid, attrs.st_gid)
        os.chmod(stage, stat.S_IMODE(attrs.st_mode))
        for name in os.listxattr(source):
            os.setxattr(stage, name, os.getxattr(source, name))
        # Reject a replacement of the original inode during verification/backup.
        latest = os.stat(parts[-1], dir_fd=directory, follow_symlinks=False)
        if (latest.st_ino, latest.st_dev, latest.st_mtime_ns, latest.st_size) != (attrs.st_ino, attrs.st_dev, attrs.st_mtime_ns, attrs.st_size):
            raise ValueError('authorized_keys changed during backup')
        os.replace(stage, parts[-1], dst_dir_fd=directory)
        os.fsync(directory)
    finally:
        os.close(source)
finally:
    os.close(directory)
KEY_REPLACE
  then warn '公钥原子替换未完成，已停止删除，请检查备份与文件系统。'; return 0; fi
  HARDENING_KEY_DELETED=true
  log "已删除 $file 中的 $remove；保留 $(wc -l <<<"$after") 把有效公钥。"
}

hardening_purge_plan() {
  local plan=$1
  plan=${plan/#Purg /Remv }
  cleanup_apt_plan "${plan//$'\n'Purg /$'\n'Remv }"
}

hardening_purge_exim4() {
  HARDENING_MAIL_PURGED=false
  local plan planned current versions observed_versions package status path rc found=false
  local -a packages=() extra=()
  CURRENT_STEP='模拟卸载 exim4 邮件服务'
  wait_for_package_manager
  # Quote the wildcard: APT must simulate the entire exim4 family, not shell matches.
  plan=$(apt_get -s -o APT::Get::AutomaticRemove=false purge -- 'exim4*') || return 1
  planned=$(hardening_purge_plan "$plan" | sort) || { warn '无法安全解析 exim4 purge 计划，已停止。'; return 1; }
  [[ -n "$planned" ]] || { log '没有需要清除的 exim4 软件包。'; return 0; }
  mapfile -t packages <<<"$planned"
  for package in "${packages[@]}"; do
    case "${package%%:*}" in
      exim4|exim4-*) found=true ;;
      openssh-server) warn '计划涉及 openssh-server，可能修改 sshd 配置，已停止加固。'; return 1 ;;
      *) extra+=("$package") ;;
    esac
  done
  [[ "$found" == true ]] || { warn '计划中没有 exim4 系列，拒绝仅删除其他软件包。'; return 1; }
  versions=$(dpkg-query -W -- "${packages[@]}") || return 1
  printf 'exim4 完整卸载预览：\n%s\n' "$plan"
  warn '卸载 exim4 后，cron 任务的输出邮件将无法投递；仍需要邮件通知时请保留。'
  if (( ${#extra[@]} > 0 )); then
    printf '除 exim4 系列外，还会连带删除以下软件包：\n'
    printf '  %s\n' "${extra[@]}"
  fi
  ask_yes_no '确认卸载 exim4 邮件服务（cron 输出邮件将无法投递）？' false || return 0
  if (( ${#extra[@]} > 0 )); then
    ask_yes_no '额外确认：也删除上面列出的非 exim4 软件包？' false || return 0
  fi
  wait_for_package_manager
  # Recheck after both confirmations. Never widen an already approved removal list.
  plan=$(apt_get -s -o APT::Get::AutomaticRemove=false purge -- 'exim4*') || return 1
  current=$(hardening_purge_plan "$plan" | sort) || return 1
  observed_versions=$(dpkg-query -W -- "${packages[@]}") || return 1
  if [[ "$current" != "$planned" || "$observed_versions" != "$versions" ]]; then
    warn 'exim4 删除计划或包版本发生变化，已停止；请重新体检和确认。'
    return 1
  fi
  [[ -n "$BACKUP_DIR" ]] || die '缺少备份目录，拒绝卸载 exim4。'
  printf '%s\n' "$plan" >"$BACKUP_DIR/exim4-purge-plan.txt"
  printf '%s\n' "$versions" >"$BACKUP_DIR/exim4-purge-versions.txt"
  # Include local Exim configuration as well as conffiles of every approved package.
  hardening_backup /etc/exim4
  for package in "${packages[@]}"; do
    dpkg-query -L -- "$package" >"$BACKUP_DIR/$package.files"
    while IFS= read -r path; do
      if [[ "$path" == /etc/* && -f "$path" && ! -L "$path" ]]; then hardening_backup "$path"; fi
    done <"$BACKUP_DIR/$package.files"
  done
  # Purge exactly the reviewed list. dpkg enforces dependencies under its own lock;
  # a new dependency may stop removal, but cannot silently add another package.
  CURRENT_STEP='清除已确认的 exim4 邮件服务软件包'
  dpkg --no-force-depends,depends-version --purge -- "${packages[@]}" || return 1
  for package in "${packages[@]}"; do
    if status=$(dpkg-query -W -f='${db:Status-Status}' -- "$package" 2>/dev/null); then
      [[ "$status" == not-installed ]] || { warn "$package 未完成 purge：$status"; return 1; }
    else
      rc=$?
      (( rc == 1 )) || { warn "无法验证 $package 的卸载状态。"; return 1; }
    fi
  done
  HARDENING_MAIL_PURGED=true
  log 'exim4 及已额外确认的软件包已清除；cron 输出邮件将无法投递。'
}

hardening_purge_agent() {
  local package=$1 plan actual
  wait_for_package_manager
  plan=$(apt_get -s -o APT::Get::AutomaticRemove=false purge -- "$package") || return 1
  actual=$(hardening_purge_plan "$plan") || return 1
  [[ "$actual" == "$package" ]] || { warn '卸载会影响其他软件包，已跳过。'; return 0; }
  printf '%s\n' "$plan"
  ask_yes_no "确认这个 purge 预览（$package）？" false || return 0
  dpkg-query -L "$package" >"$BACKUP_DIR/$package.files"
  # Preserve package-owned configuration and the simulated plan before apt runs.
  printf '%s\n' "$plan" >"$BACKUP_DIR/$package.purge-plan"
  local path
  while IFS= read -r path; do
    if [[ "$path" == /etc/* && -f "$path" && ! -L "$path" ]]; then hardening_backup "$path"; fi
  done <"$BACKUP_DIR/$package.files"
  # Hold the native package-manager lock across the final dependency check and purge.
  # dpkg will refuse any removal that breaks dependencies; never force dependencies.
  dpkg --no-force-depends,depends-version --purge -- "$package"
  [[ $(dpkg-query -W -f='${db:Status-Status}' -- "$package" 2>/dev/null || true) != installed ]] || return 1
}

readonly HARDENING_RISK_NOTICE='关闭 cloud-init 和 Guest Agent 后，面板上的重置密码等功能可能失效。请确认你在面板上能看到 root 密码，或者自己知道 root 密码。'
declare -a HARDENING_ACTIONS=()

# Flow (R3): read-only audit -> three levels -> per-item confirmation -> report.
# Show the risk notice before the first cloud-init or Guest Agent question.
# Prepare the backup directory before any action and remove it if no action runs.
run_security_hardening() {
  local row level type target detail fp ownership key_label key_count answer actionable=0 risk_shown=false
  HARDENING_ACTIONS=()
  collect_security_audit
  print_security_audit full
  for row in "${AUDIT_FINDINGS[@]}"; do
    if [[ "$row" == A$'\t'* ]]; then actionable=$((actionable + 1)); fi
  done
  if (( actionable == 0 )); then
    log '没有 A 级建议项：未做任何修改，也没有创建备份。'
    return 0
  fi
  install -d -m 0700 "$BACKUP_ROOT"
  BACKUP_DIR=$(mktemp -d "$BACKUP_ROOT/hardening-XXXXXXXX")
  TMP_DIR=$(mktemp -d /root/vps-hardening-XXXXXXXX)
  print_security_audit full >"$BACKUP_DIR/audit-before.txt"
  for row in "${AUDIT_FINDINGS[@]}"; do
    IFS=$'\t' read -r level type target detail <<<"$row"
    [[ "$level" == A ]] || continue
    if [[ "$type" != key ]]; then printf '\n%s：%s\n' "$target" "$detail"; fi
    if [[ "$risk_shown" == false && ( "$type" == cloud || "$type" == qga ) ]]; then
      printf '%s\n' "$HARDENING_RISK_NOTICE"
      risk_shown=true
    fi
    case "$type" in
      key)
        fp=${detail%%；*}
        key_label=${detail#*；}
        ownership=${key_label%%；*}
        # The free-form comment can itself contain the field separator.
        key_label=${key_label#*；}
        key_label=${key_label%；*}
        key_label=${key_label%；*}
        key_count=0
        if audit_regular_key_path "$target"; then
          key_count=$(ssh_public_key_fingerprints "$target" | sort -u | wc -l) || key_count=0
        fi
        key_count="共 $key_count 把"
        printf '\n%s：%s；%s\n' "$target" "$ownership" "$key_count"
        if [[ -z "$AUDIT_SESSION_KEY" || "$fp" == "$AUDIT_SESSION_KEY" ]]; then log '当前会话的钥匙或会话无法确定，禁止删除。'; continue; fi
        while true; do
          read_tty "这把公钥 $fp $key_label：d = 删除，m = 标记为我的钥匙（以后体检不再列出），直接回车 = 跳过: " answer warn
          answer=${answer#"${answer%%[![:space:]]*}"}
          answer=${answer%"${answer##*[![:space:]]}"}
          case "${answer,,}" in
            '') log '已跳过，下次体检仍会列出。'; continue 2 ;;
            d) break ;;
            m) hardening_trust_key "$target" "$fp"; continue 2 ;;
            *) printf '请输入 d 或 m，或直接回车跳过（Ctrl+C 退出）\n' >/dev/tty ;;
          esac
        done
        HARDENING_KEY_DELETED=false
        hardening_delete_key "$target" "$fp"
        if [[ "$HARDENING_KEY_DELETED" == true ]]; then
          HARDENING_ACTIONS+=("已从 $target 删除公钥 $fp；恢复：用 $BACKUP_DIR/files$target 覆盖回原文件")
        fi ;;
      cloud)
        ask_yes_no '关闭 cloud-init？' false || continue
        # Re-check right before acting; a skip only affects this item.
        if ! audit_cloud_network_classify; then warn "网络检查结果变化，跳过 cloud-init：$CLOUD_NET_REASON"; continue; fi
        reject_symlink "${CLOUD_DISABLED_FLAG%/*}"
        hardening_backup "${CLOUD_DISABLED_FLAG%/*}"
        hardening_backup /etc/network/interfaces
        hardening_backup /etc/network/interfaces.d
        hardening_backup /etc/netplan
        hardening_backup /etc/systemd/network
        install -m 0644 /dev/null "$CLOUD_DISABLED_FLAG"
        [[ -f "$CLOUD_DISABLED_FLAG" ]] || die 'cloud-init 关闭标记验证失败。'
        log "cloud-init 已关闭（下次开机生效）；恢复：删除 $CLOUD_DISABLED_FLAG"
        if [[ "$CLOUD_NET_STATIC" == true ]]; then warn "$CLOUD_STATIC_HINT"; fi
        HARDENING_ACTIONS+=("已关闭 cloud-init（创建 /etc/cloud/cloud-init.disabled）；恢复：删除这个文件即可重新启用") ;;
      qga)
        ask_yes_no '卸载 QEMU Guest Agent？' false || continue
        hardening_backup /etc/qemu
        remove_qemu_guest_agent
        if [[ $(qemu_guest_agent_status || true) != installed ]]; then
          HARDENING_ACTIONS+=("已卸载 QEMU Guest Agent；恢复：apt-get install qemu-guest-agent；备份：$BACKUP_DIR/files/etc/qemu")
        fi ;;
      agent)
        ask_yes_no "卸载商家 agent 软件包 $target？" false || continue
        hardening_purge_agent "$target" || warn "商家 agent $target 未能卸载，已跳过。"
        if [[ $(dpkg-query -W -f='${db:Status-Status}' -- "$target" 2>/dev/null || true) != installed ]]; then
          HARDENING_ACTIONS+=("已 purge 商家 agent 软件包 $target；配置备份：$BACKUP_DIR/files；需要时从商家渠道重新安装")
        fi ;;
      mail)
        HARDENING_MAIL_PURGED=false
        hardening_purge_exim4 || warn 'exim4 未完成卸载，已跳过；系统状态以 dpkg 为准。'
        if [[ "$HARDENING_MAIL_PURGED" == true ]]; then
          HARDENING_ACTIONS+=("已 purge exim4 邮件服务；cron 输出邮件将无法投递；恢复：apt-get install exim4；配置备份：$BACKUP_DIR/files/etc/exim4")
        fi ;;
    esac
  done
  if (( ${#HARDENING_ACTIONS[@]} == 0 )); then
    rm -rf -- "$BACKUP_DIR"
    log '没有执行任何修改，已删除未使用的备份目录。'
    BACKUP_DIR=''
    return 0
  fi
  install -m 0600 /dev/null "$BACKUP_DIR/actions.txt"
  printf -- '- %s\n' "${HARDENING_ACTIONS[@]}" >"$BACKUP_DIR/actions.txt"
  collect_security_audit
  print_security_audit full >"$BACKUP_DIR/audit-after.txt"
  print_security_audit full
  printf '\n加固报告：\n'
  printf '  - %s\n' "${HARDENING_ACTIONS[@]}"
  log "备份与体检报告：$BACKUP_DIR（audit-before.txt、audit-after.txt、actions.txt）"
}

print_report() {
  local ssh_listeners fail2ban_status='已安装、自启并运行；sshd 和 sshd-slow 已验证'
  local ssh_display ufw_status smartdns_ver smartdns_mode singbox_ver tcp_cc tcp_qdisc swap_val sys_dns auto_sec reboot_needed
  local ipv6_lines line printk printk_level
  local ssh_warn=false ufw_warn=false smartdns_warn=false singbox_warn=false fail2ban_warn=false auto_sec_warn=false reboot_warn=false cleanup_warn=false
  ssh_listeners=$(ssh_listener_addresses | sort -u | paste -sd ' ' -) || ssh_listeners=''
  if [[ "$NETWORK_REQUEST" == ipv4 ]]; then verify_ipv4_policy; fi
  if [[ "$PRESERVE_SSH" == true ]]; then
    if fail2ban_package_installed; then
      fail2ban_status="保留现状（已安装，服务状态 $(systemctl is-active fail2ban.service 2>/dev/null || true)）"
    else
      fail2ban_status='保留现状（未安装）'
      warn 'Fail2ban 未安装，保留 SSH 模式已跳过安装与配置。'
    fi
  fi
  ssh_display="${ssh_listeners:-未检测到}"
  if [[ "$PRESERVE_SSH" == true ]]; then ssh_display+='（保留现有配置）'; fi
  if [[ -z "$ssh_listeners" ]]; then ssh_warn=true; fi
  ufw_status=$(ufw status 2>/dev/null | sed -n '1p' || echo unavailable)
  if [[ "$ufw_status" != 'Status: active' ]]; then ufw_warn=true; fi
  printk=$(sysctl -n kernel.printk 2>/dev/null) || printk=''
  IFS=$' \t' read -r printk_level _ <<<"$printk"
  smartdns_ver=$(smartdns -v 2>/dev/null | head -1 || echo unavailable)
  if [[ "$smartdns_ver" == unavailable ]]; then smartdns_warn=true; fi
  smartdns_mode="$([[ "$NETWORK_STACK" == ipv4 ]] && echo 'A only' || echo 'A + AAAA') / $SMARTDNS_TRANSPORT"
  singbox_ver=$(sing-box version 2>/dev/null | head -1 || echo unavailable)
  if [[ "$singbox_ver" == unavailable ]]; then singbox_warn=true; fi
  if [[ "$fail2ban_status" == *未安装* ]]; then fail2ban_warn=true; fi
  tcp_cc=$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null || echo unavailable)
  tcp_qdisc=$(sysctl -n net.core.default_qdisc 2>/dev/null || echo unavailable)
  swap_val=$(awk '/SwapTotal:/ {printf "%.0f MiB", $2/1024}' /proc/meminfo)
  if [[ "$EARLY_DNS_FIXED" == true ]]; then
    sys_dns="已提前修复系统 DNS，原文件备份在 $EARLY_DNS_BACKUP"
  else
    sys_dns='未提前修复（系统 DNS 原本可用）'
  fi
  if security_updates_enabled; then auto_sec='已启用'; else auto_sec='未启用'; auto_sec_warn=true; fi
  if [[ -e /run/reboot-required ]]; then reboot_needed='yes'; reboot_warn=true; else reboot_needed='no'; fi
  if [[ "$SAFE_CLEANUP_RESULT" == *未全部完成* || "$SAFE_CLEANUP_RESULT" == 未执行 ]]; then cleanup_warn=true; fi
  ipv6_lines=$(ipv6_report_lines)

  ui_use_target out
  printf '\n'
  ui_box_top 'VPS 初始化完成'
  ui_box_line "脚本版本      : $SCRIPT_VERSION"
  ui_box_line "系统          : ${PRETTY_NAME:-Debian}"
  ui_box_line "网络栈        : $NETWORK_STACK（策略 $NETWORK_REQUEST）"
  if [[ "$NETWORK_REQUEST" == auto && "$IPV6_UNREACHABLE" == true && "$NETWORK_STACK" == ipv4 && "$IPV6_FORCE_IPV4" != true ]]; then
    ui_box_kv 'IPv6 提示     : ' '有地址和路由但不通，建议改用 IPv4-only' true
  fi
  if [[ "$NETWORK_REQUEST" == ipv4 ]]; then
    ui_box_line "内核 IPv6     : $IPV4_POLICY_STATUS"
  fi
  ui_box_kv 'SSH 实际监听  : ' "$ssh_display" "$ssh_warn"
  ui_box_kv 'UFW           : ' "$ufw_status" "$ufw_warn"
  if [[ ! "$printk_level" =~ ^[0-9]+$ ]]; then
    ui_box_kv '控制台日志    : ' '未知' true
  elif (( 10#$printk_level <= 4 )); then
    ui_box_line '控制台日志    : 只显示错误及以上（UFW 拦截日志只记入 journal）'
  else
    ui_box_kv '控制台日志    : ' "实际级别 $printk_level" true
  fi
  ui_box_kv 'SmartDNS      : ' "$smartdns_ver" "$smartdns_warn"
  ui_box_line "SmartDNS 模式 : $smartdns_mode"
  ui_box_line 'SmartDNS 监听 : 127.0.0.1:53（UDP+TCP）'
  ui_box_line "备用 DNS      : $FALLBACK_DNS（resolv.conf 第二个 nameserver）"
  if [[ -n "$ipv6_lines" ]]; then
    while IFS= read -r line; do
      ui_box_line "$line"
    done <<<"$ipv6_lines"
  fi
  ui_box_kv 'sing-box      : ' "$singbox_ver" "$singbox_warn"
  ui_box_kv 'Fail2ban      : ' "$fail2ban_status" "$fail2ban_warn"
  ui_box_line "TCP / qdisc   : $tcp_cc / $tcp_qdisc"
  ui_box_line "Swap          : $swap_val"
  ui_box_line "系统 DNS      : $sys_dns"
  ui_box_line "备份目录      : $BACKUP_DIR"
  ui_box_kv '自动安全更新  : ' "$auto_sec" "$auto_sec_warn"
  ui_box_kv '需要重启      : ' "$reboot_needed" "$reboot_warn"
  ui_box_kv '安全清理      : ' "$SAFE_CLEANUP_RESULT" "$cleanup_warn"
  ui_box_line '重启后可运行 [7] 清理旧内核和无用包'
  ui_box_line '开机自启检查（不额外启动）：'
  if [[ -n "$BOOT_REPORT" ]]; then
    while IFS= read -r line; do
      [[ -n "$line" ]] || continue
      if [[ "$line" == *失败* || "$line" == *'不是 active'* || "$line" == *未获得持久自启状态* || "$line" == *冲突* ]]; then
        ui_box_line "$line" "${C_YELLOW}${line}${C_RESET}"
      else
        ui_box_line "$line"
      fi
    done <<<"$BOOT_REPORT"
  fi
  ui_box_bottom
  printf '%s请保持当前 SSH 会话，并从另一终端验证所需的 SSH 监听地址和端口。%s\n' "$C_YELLOW" "$C_RESET"
}

google_region_source() {
  cat <<'GG_STATUS_EOF'
#!/bin/sh

set -eu

LC_ALL=C
export LC_ALL

unknown_result() {
  case $1 in
    youtube) printf 'YouTube: UNKNOWN\n' ;;
    search) printf 'Google Search: UNKNOWN\n' ;;
    login) printf 'Google Sign-in: UNKNOWN\n' ;;
    gemini) printf 'Gemini: UNKNOWN\n' ;;
  esac
}

if ! command -v curl >/dev/null 2>&1 || ! command -v awk >/dev/null 2>&1; then
  unknown_result youtube
  unknown_result search
  unknown_result login
  unknown_result gemini
  exit 0
fi

marker='
__GG_STATUS_METADATA__:'
user_agent='Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/145.0.0.0 Safari/537.36'
readonly marker user_agent

check_service() {
  check_mode=$1
  check_url=$2
  check_cookie=$3
  response=''
  result=''

  if [ -n "$check_cookie" ]; then
    set -- --header "Cookie: $check_cookie"
  else
    set --
  fi

  if ! response=$(curl \
    -4 \
    --silent \
    --location \
    --compressed \
    --connect-timeout 3 \
    --max-time 6 \
    --max-redirs 5 \
    --proto '=https' \
    --proto-redir '=https' \
    --user-agent "$user_agent" \
    --header 'Accept-Language: en-US,en;q=0.9' \
    "$@" \
    --write-out "${marker}%{http_code}|%{url_effective}|%{content_type}" \
    "$check_url" 2>/dev/null); then
    unknown_result "$check_mode"
    return
  fi

  if ! result=$(printf '%s' "$response" | awk -v mode="$check_mode" '
    function unknown(mode) {
      if (mode == "youtube") return "YouTube: UNKNOWN"
      if (mode == "search") return "Google Search: UNKNOWN"
      if (mode == "login") return "Google Sign-in: UNKNOWN"
      return "Gemini: UNKNOWN"
    }

    function last_index(text, needle, offset, found, relative) {
      offset = 1
      found = 0
      while ((relative = index(substr(text, offset), needle)) != 0) {
        found = offset + relative - 1
        offset = found + 1
      }
      return found
    }

    function valid_region(value) {
      return length(value) == 2 && value ~ /^[A-Z][A-Z]$/
    }

    function scan_youtube_regions(text, key, kind, needle, position, relative, value) {
      needle = "\"" key "\""
      position = 1
      while ((relative = index(substr(text, position), needle)) != 0) {
        position += relative - 1 + length(needle)
        while (substr(text, position, 1) ~ /^[[:space:]]$/) position++
        if (substr(text, position, 1) != ":") continue
        position++
        while (substr(text, position, 1) ~ /^[[:space:]]$/) position++
        if (substr(text, position, 1) != "\"") continue
        value = substr(text, position + 1, 2)
        if (substr(text, position + 3, 1) != "\"" || !valid_region(value)) {
          position++
          continue
        }
        if (value == "CN") {
          youtube_cn = 1
        } else if (kind == "inner" && youtube_inner == "") {
          youtube_inner = value
        } else if (kind == "content" && youtube_content == "") {
          youtube_content = value
        }
        position += 4
      }
    }

    function youtube_result(body, status, url, type) {
      if (body == "" || status != "200" ||
          !(url == "https://www.youtube.com" ||
            index(url, "https://www.youtube.com/") == 1) ||
          index(type, "text/html") != 1) return unknown("youtube")
      if (index(body, "<title>Before you continue to YouTube</title>") ||
          index(body, "consent.youtube.com/save")) return unknown("youtube")
      if (index(body, "www.google.cn")) youtube_cn = 1
      scan_youtube_regions(body, "INNERTUBE_CONTEXT_GL", "inner")
      scan_youtube_regions(body, "contentRegion", "content")
      if (youtube_cn) return "YouTube: CN"
      if (youtube_inner != "") return "YouTube: NOT_CN [" youtube_inner "]"
      if (youtube_content != "") return "YouTube: NOT_CN [" youtube_content "]"
      return unknown("youtube")
    }

    function search_result(body, status, url, type, lower, prefix, rest, slash, suffix, path) {
      prefix = "https://www.google."
      if (body == "" || index(type, "text/html") != 1 ||
          index(url, prefix) != 1) return unknown("search")
      rest = substr(url, length(prefix) + 1)
      slash = index(rest, "/")
      if (!slash) return unknown("search")
      suffix = substr(rest, 1, slash - 1)
      path = substr(rest, slash)
      if (suffix !~ /^([a-z][a-z]|[a-z][a-z][a-z]|(com|co)\.[a-z][a-z])$/) {
        return unknown("search")
      }
      lower = tolower(body)
      if (index(path, "/sorry/") == 1 ||
          index(lower, "unusual traffic from your computer network") ||
          index(lower, "our systems have detected unusual traffic") ||
          index(lower, "recaptcha/api") || index(lower, "g-recaptcha")) {
        return "Google Search: CHALLENGE"
      }
      if (index(lower, "unaddressed abuse") ||
          index(lower, "your request has been blocked") ||
          index(lower, "this request has been blocked") ||
          index(lower, "<title>access denied</title>")) {
        return "Google Search: BLOCKED"
      }
      if (status == "403" || status == "429" || status == "451") {
        return "Google Search: BLOCKED"
      }
      if (status == "200" &&
          (path == "/search" || index(path, "/search?") == 1) &&
          index(lower, "google search</title>") &&
          (index(lower, "/search?") || index(lower, "action=\"/search\"") ||
           index(lower, "name=\"q\""))) {
        return "Google Search: OK"
      }
      return unknown("search")
    }

    function login_result(body, status, url, type, lower) {
      if (body == "" || index(type, "text/html") != 1 ||
          index(url, "https://accounts.google.com/") != 1) return unknown("login")
      lower = tolower(body)
      if (index(url, "/challenge/") || index(url, "/signin/challenge") ||
          index(url, "/signin/v2/challenge") ||
          index(lower, "<title>verify your identity</title>") ||
          index(lower, "unusual traffic from your computer network")) {
        return "Google Sign-in: CHALLENGE"
      }
      if (index(lower, "your request has been blocked") ||
          index(lower, "this request has been blocked") ||
          index(lower, "<title>access denied</title>")) {
        return "Google Sign-in: BLOCKED"
      }
      if (status == "403" || status == "429" || status == "451") {
        return "Google Sign-in: BLOCKED"
      }
      if (status == "200" && index(url, "/signin/identifier") &&
          index(lower, "<title>sign in - google accounts</title>") &&
          index(lower, "id=\"identifierid\"") &&
          index(lower, "identifiernext") && index(lower, "name=\"identifier\"")) {
        return "Google Sign-in: REACHABLE"
      }
      return unknown("login")
    }

    function gemini_region(body, needle, offset, relative, position, value) {
      needle = ",2,1,200,\""
      offset = 1
      while ((relative = index(substr(body, offset), needle)) != 0) {
        position = offset + relative - 1
        value = substr(body, position + length(needle), 3)
        if (value ~ /^[A-Z][A-Z][A-Z]$/ &&
            substr(body, position + length(needle) + 3, 1) == "\"") return value
        offset = position + length(needle)
      }
      return ""
    }

    function gemini_result(body, status, url, type, lower, region) {
      if (body == "" || index(type, "text/html") != 1 ||
          !(url == "https://gemini.google.com" ||
            index(url, "https://gemini.google.com/") == 1)) return unknown("gemini")
      lower = tolower(body)
      if (index(body, "45631641,null,false") ||
          index(lower, "gemini is not currently supported in your country") ||
          index(lower, "gemini is not available in your location") ||
          index(lower, "gemini is not available in your country") ||
          index(lower, "gemini does not currently support your country/region") ||
          index(lower, "this country is not supported")) {
        return "Gemini: BLOCKED"
      }
      if (status == "403" || status == "451") return "Gemini: BLOCKED"
      if (status == "200" && index(lower, "google gemini</title>") &&
          index(body, "45631641,null,true")) {
        region = gemini_region(body)
        if (region != "") return "Gemini: AVAILABLE [" region "]"
        return "Gemini: AVAILABLE"
      }
      return unknown("gemini")
    }

    BEGIN {
      RS = sprintf("%c", 1)
      marker = "\n__GG_STATUS_METADATA__:"
    }

    {
      marker_at = last_index($0, marker)
      if (marker_at == 0) {
        print unknown(mode)
        next
      }
      body = substr($0, 1, marker_at - 1)
      metadata = substr($0, marker_at + length(marker))
      first_separator = index(metadata, "|")
      if (first_separator == 0) {
        print unknown(mode)
        next
      }
      status = substr(metadata, 1, first_separator - 1)
      metadata = substr(metadata, first_separator + 1)
      second_separator = index(metadata, "|")
      if (second_separator == 0) {
        print unknown(mode)
        next
      }
      url = substr(metadata, 1, second_separator - 1)
      type = substr(metadata, second_separator + 1)

      if (mode == "youtube") print youtube_result(body, status, url, type)
      else if (mode == "search") print search_result(body, status, url, type)
      else if (mode == "login") print login_result(body, status, url, type)
      else print gemini_result(body, status, url, type)
    }
  '); then
    unknown_result "$check_mode"
    return
  fi

  if [ -n "$result" ]; then
    printf '%s\n' "$result"
  else
    unknown_result "$check_mode"
  fi
}

check_service youtube 'https://www.youtube.com/premium' 'CONSENT=YES+cb.20220301-11-p0.en+FX+700'
check_service search 'https://www.google.com/search?q=curl&hl=en' ''
check_service login 'https://accounts.google.com/' ''
check_service gemini 'https://gemini.google.com/' ''
GG_STATUS_EOF
}

run_google_region_check() {
  log 'Google 地区检测（只读）…'
  command -v curl >/dev/null 2>&1 || { warn '缺少 curl，无法检测；可运行 apt-get install -y curl 后重试'; return 0; }
  sh -c "$(google_region_source)" gg-status
}

pb_trim() {
  local s=$1
  s=${s#"${s%%[![:space:]]*}"}
  s=${s%"${s##*[![:space:]]}"}
  printf '%s' "$s"
}

pb_normalize_uint() {
  local value=$1
  while [[ ${#value} -gt 1 && "$value" == 0* ]]; do
    value=${value#0}
  done
  printf '%s\n' "$value"
}

pb_uint_in_range() {
  local value=$1 min=$2 max=$3 stripped=''
  [[ "$value" =~ ^[0-9]+$ ]] || return 1
  stripped=$(pb_normalize_uint "$value")
  (( ${#stripped} <= ${#max} && ${#stripped} >= ${#min} )) || return 1
  (( 10#$stripped >= 10#$min && 10#$stripped <= 10#$max ))
}

pb_read_choice() {
  local prompt=$1 var=$2 min=$3 max=$4 raw=''
  while true; do
    read_tty "$prompt" raw
    raw=$(pb_trim "$raw")
    if [[ -z "$raw" ]]; then
      printf '输入不能为空，请输入 %s-%s 之间的编号。\n' "$min" "$max" >/dev/tty
      continue
    fi
    if [[ "$raw" =~ ^(0|[1-9][0-9]*)$ ]] && pb_uint_in_range "$raw" "$min" "$max"; then
      printf -v "${var?}" '%s' "$raw"
      return 0
    fi
    printf '无效选择，请输入 %s-%s 之间的编号。\n' "$min" "$max" >/dev/tty
  done
}

pb_validate_peer() {
  local value=$1
  local LC_ALL=C
  [[ -n "$value" && "$value" != -* && "$value" != *[[:space:]]* &&
    "$value" =~ ^[A-Za-z0-9._:-]+$ && "$value" =~ [A-Za-z0-9] ]]
}

pb_is_positive_number() {
  local value=$1
  [[ "$value" =~ ^[0-9]+([.][0-9]+)?$ && "$value" =~ [1-9] ]]
}

pb_number_not_greater_than_100000() {
  local value=$1
  local whole=${value%%.*} fraction=''
  [[ "$value" == *.* ]] && fraction=${value#*.}
  while [[ ${#whole} -gt 1 && "$whole" == 0* ]]; do
    whole=${whole#0}
  done
  (( ${#whole} < 6 )) && return 0
  (( ${#whole} > 6 )) && return 1
  [[ "$whole" == '100000' && ( -z "$fraction" || ! "$fraction" =~ [1-9] ) ]]
}

pb_normalize_positive_number() {
  local value=$1
  local whole=${value%%.*} fraction=''
  [[ "$value" == *.* ]] && fraction=${value#*.}
  while [[ ${#whole} -gt 1 && "$whole" == 0* ]]; do
    whole=${whole#0}
  done
  if [[ -n "$fraction" ]]; then
    printf '%s.%s\n' "$whole" "$fraction"
  else
    printf '%s\n' "$whole"
  fi
}

pb_normalize_dir_path() {
  local path=$1
  while [[ "$path" == */ && "$path" != '/' ]]; do
    path=${path%/}
  done
  printf '%s\n' "$path"
}

pb_path_has_symlink_component() {
  local path=$1 cur='' seg=''
  local -a parts=()
  local IFS='/'
  [[ "$path" != *$'\n'* ]] || return 0
  path=$(pb_normalize_dir_path "$path")
  [[ -n "$path" ]] || return 1
  if [[ "$path" == /* ]]; then
    cur='/'
    path=${path#/}
  fi
  read -r -a parts <<<"$path"
  for seg in "${parts[@]}"; do
    [[ -n "$seg" ]] || continue
    if [[ "$cur" == '/' ]]; then
      cur="/$seg"
    elif [[ -n "$cur" ]]; then
      cur="$cur/$seg"
    else
      cur="$seg"
    fi
    [[ ! -L "$cur" ]] || return 0
  done
  return 1
}

pb_state_dir() {
  local dir=''
  if [[ -n "${PROTOCOL_BENCHMARK_STATE_DIR:-}" ]]; then
    dir=$PROTOCOL_BENCHMARK_STATE_DIR
  elif (( EUID == 0 )); then
    dir='/var/lib/protocol-benchmark'
  else
    dir="${XDG_STATE_HOME:-${HOME}/.local/state}/protocol-benchmark"
  fi
  pb_normalize_dir_path "$dir"
}

pb_peer_key() {
  local value=$1 character='' encoded='' index=0 code=''
  local LC_ALL=C
  [[ -n "$value" ]] || return 1
  for (( index = 0; index < ${#value}; index++ )); do
    character=${value:index:1}
    printf -v code '%02X' "'$character"
    encoded+=$code
  done
  [[ -n "$encoded" ]] || return 1
  printf 'peer-%s\n' "$encoded"
}

pb_decode_peer_key() {
  local key=$1 hex='' decoded='' index=0 pair='' decoded_char='' val=0
  local LC_ALL=C
  [[ "$key" =~ ^peer-([0-9A-Fa-f]{2})+$ ]] || return 1
  hex=${key#peer-}
  for (( index = 0; index < ${#hex}; index += 2 )); do
    pair=${hex:index:2}
    val=$(( 16#$pair ))
    if ! { (( val >= 48 && val <= 57 )) || (( val >= 65 && val <= 90 )) ||
           (( val >= 97 && val <= 122 )) ||
           (( val == 45 || val == 46 || val == 58 || val == 95 )); }; then
      return 1
    fi
    printf -v decoded_char '%b' "\\x$pair"
    decoded+=$decoded_char
  done
  pb_validate_peer "$decoded" || return 1
  printf '%s\n' "$decoded"
}

pb_has_valid_baseline() {
  local peer=$1 state_dir='' key='' file=''
  state_dir=$(pb_state_dir)
  ! pb_path_has_symlink_component "$state_dir" || return 1
  [[ -d "$state_dir" && ! -L "$state_dir" ]] || return 1
  key=$(pb_peer_key "$peer") || return 1
  file="$state_dir/$key.json"
  [[ -f "$file" && ! -L "$file" ]] || return 1
  if command -v jq >/dev/null 2>&1; then
    jq -e --arg peer "$peer" '
      .version == 1 and .peer == $peer and
      (.tcp_score | type == "number") and
      (.udp_score | type == "number") and
      (.link_health | type == "number") and
      (.rtt_ms == null or (.rtt_ms | type == "number"))
    ' "$file" >/dev/null 2>&1
    return $?
  fi
  if command -v python3 >/dev/null 2>&1; then
    python3 -c '
import json, sys
with open(sys.argv[1], "r", encoding="utf-8") as fh:
    data = json.load(fh)
def is_num(v):
    return isinstance(v, (int, float)) and not isinstance(v, bool)
ok = (
    isinstance(data, dict)
    and data.get("version") == 1
    and data.get("peer") == sys.argv[2]
    and is_num(data.get("tcp_score"))
    and is_num(data.get("udp_score"))
    and is_num(data.get("link_health"))
    and (data.get("rtt_ms") is None or is_num(data.get("rtt_ms")))
)
sys.exit(0 if ok else 1)
' "$file" "$peer" >/dev/null 2>&1
    return $?
  fi
  return 1
}

pb_format_history_filename_time() {
  local name=$1
  printf '%s-%s-%s %s:%s:%sZ'     "${name:0:4}" "${name:4:2}" "${name:6:2}"     "${name:9:2}" "${name:11:2}" "${name:13:2}"
}

pb_scan_history_peers() {
  local state_dir='' history_dir='' entry='' base='' peer='' file='' fname=''
  local count=0 newest='' line=''
  local -a records=() sorted=()
  PB_HISTORY_PEERS=()
  PB_HISTORY_COUNTS=()
  PB_HISTORY_LATEST=()

  state_dir=$(pb_state_dir)
  ! pb_path_has_symlink_component "$state_dir" || return 2
  history_dir="$state_dir/history"
  ! pb_path_has_symlink_component "$history_dir" || return 2
  [[ -d "$history_dir" ]] || return 0

  for entry in "$history_dir"/*; do
    [[ -e "$entry" ]] || continue
    [[ -d "$entry" && ! -L "$entry" ]] || continue
    base=${entry##*/}
    peer=$(pb_decode_peer_key "$base" 2>/dev/null) || continue
    count=0
    newest=''
    for file in "$entry"/*.json; do
      [[ -e "$file" ]] || continue
      [[ -f "$file" && ! -L "$file" ]] || continue
      fname=${file##*/}
      [[ "$fname" =~ ^[0-9]{8}T[0-9]{15}Z[.]json$ ]] || continue
      count=$((count + 1))
      if [[ -z "$newest" || "$fname" > "$newest" ]]; then
        newest=$fname
      fi
    done
    if (( count > 0 )); then
      records+=("$(printf '%s	%s	%s	%s' "$newest" "$peer" "$count" "$(pb_format_history_filename_time "$newest")")")
    fi
  done

  (( ${#records[@]} > 0 )) || return 0
  mapfile -t sorted < <(printf '%s\n' "${records[@]}" | LC_ALL=C sort -r)
  for line in "${sorted[@]}"; do
    IFS=$'\t' read -r _ peer count newest <<<"$line"
    PB_HISTORY_PEERS+=("$peer")
    PB_HISTORY_COUNTS+=("$count")
    PB_HISTORY_LATEST+=("$newest")
  done
}

pb_add_missing_pkg() {
  local pkg=$1 existing=''
  for existing in "${PB_MISSING_PKGS[@]}"; do
    [[ "$existing" != "$pkg" ]] || return 0
  done
  PB_MISSING_PKGS+=("$pkg")
}

pb_has_gnu_sed() {
  local ver=''
  command -v sed >/dev/null 2>&1 || return 1
  ver=$(sed --version 2>/dev/null) || return 1
  [[ "$ver" == 'sed (GNU sed) '* ]]
}

pb_has_coreutils_timeout() {
  local ver=''
  command -v timeout >/dev/null 2>&1 || return 1
  ver=$(timeout --version 2>/dev/null) || return 1
  [[ "$ver" == *'GNU coreutils'* ]]
}

pb_has_coreutils_sort() {
  local ver=''
  command -v sort >/dev/null 2>&1 || return 1
  ver=$(sort --version 2>/dev/null) || return 1
  [[ "$ver" == *'GNU coreutils'* ]]
}

pb_has_coreutils_date() {
  local val=''
  command -v date >/dev/null 2>&1 || return 1
  val=$(date -u +%N 2>/dev/null) || return 1
  [[ "$val" =~ ^[0-9]{9}$ ]]
}

pb_has_iputils_ping() {
  local ver=''
  command -v ping >/dev/null 2>&1 || return 1
  ver=$(ping -V 2>&1) || return 1
  [[ "${ver,,}" == *iputils* ]]
}

pb_collect_missing_deps() {
  local mode=$1
  PB_MISSING_PKGS=()
  if [[ "$mode" == history ]]; then
    command -v jq >/dev/null 2>&1 || pb_add_missing_pkg jq
    pb_has_coreutils_sort || pb_add_missing_pkg coreutils
    return 0
  fi
  command -v mawk >/dev/null 2>&1 || pb_add_missing_pkg mawk
  pb_has_gnu_sed || pb_add_missing_pkg sed
  command -v iperf3 >/dev/null 2>&1 || pb_add_missing_pkg iperf3
  pb_has_coreutils_timeout || pb_add_missing_pkg coreutils
  if [[ "$mode" == server ]]; then
    command -v ss >/dev/null 2>&1 || pb_add_missing_pkg iproute2
    command -v python3 >/dev/null 2>&1 || pb_add_missing_pkg python3
  elif [[ "$mode" == client ]]; then
    command -v jq >/dev/null 2>&1 || pb_add_missing_pkg jq
    pb_has_coreutils_date || pb_add_missing_pkg coreutils
    pb_has_iputils_ping || pb_add_missing_pkg iputils-ping
  fi
}

pb_install_deps_worker() {
  local iperf3_missing=false pkg='' pb_dep_rc=0 pb_apt_rc=0
  local active_state='' enabled_state='' active_rc=0 enabled_rc=0
  POLICY_RC_D_ACTIVE=false
  LOCK_HELD=false
  TMP_DIR=$(mktemp -d "${TMPDIR:-/tmp}/vps-init-pb-deps.XXXXXXXX") || return 1
  # shellcheck disable=SC2064 # Expand TMP_DIR now so exit trap cleans this worker's temp dir.
  trap "pb_dep_rc=\$?; set +e; policy_rc_d_restore; rm -rf -- $(printf '%q' "$TMP_DIR"); trap - EXIT; exit \"\$pb_dep_rc\"" EXIT
  trap - ERR
  acquire_lock || return 1
  wait_for_package_manager || return 1
  umask 022
  for pkg in "${PB_MISSING_PKGS[@]}"; do
    [[ "$pkg" != iperf3 ]] || iperf3_missing=true
  done
  if [[ "$iperf3_missing" == true ]]; then
    policy_rc_d_block || return 1
    if command -v debconf-set-selections >/dev/null 2>&1; then
      printf 'iperf3 iperf3/start_daemon boolean false\n' |
        debconf-set-selections >/dev/null 2>&1 || true
    fi
  fi
  if ! NEEDRESTART_MODE=l APT_LISTCHANGES_FRONTEND=none DEBIAN_FRONTEND=noninteractive \
    apt_get update ||
    ! NEEDRESTART_MODE=l APT_LISTCHANGES_FRONTEND=none DEBIAN_FRONTEND=noninteractive \
    apt_get install -y --no-install-recommends "${PB_MISSING_PKGS[@]}"; then
    pb_apt_rc=1
  fi
  if ! policy_rc_d_restore || policy_rc_d_is_stub; then
    warn "临时 ${POLICY_RC_D} 未能完全恢复，请检查。"
    return 1
  fi
  (( pb_apt_rc == 0 )) || return "$pb_apt_rc"
  if [[ "$iperf3_missing" == true ]]; then
    if [[ -d /run/systemd/system ]] && command -v systemctl >/dev/null 2>&1; then
      systemctl stop iperf3.service >/dev/null 2>&1 || true
      systemctl disable iperf3.service >/dev/null 2>&1 || true
      active_state=$(systemctl is-active iperf3.service 2>/dev/null) || active_rc=$?
      enabled_state=$(systemctl is-enabled iperf3.service 2>/dev/null) || enabled_rc=$?
      case "$active_state" in
        inactive|dead|failed|unknown) ;;
        *)
          warn "新安装的 iperf3.service 活动状态异常（${active_state:-查询失败}, rc=$active_rc）。"
          return 1 ;;
      esac
      case "$enabled_state" in
        disabled|masked|masked-runtime|static|indirect|not-found) ;;
        *)
          warn "新安装的 iperf3.service 自启状态异常（${enabled_state:-查询失败}, rc=$enabled_rc）。"
          return 1 ;;
      esac
    elif [[ -e /etc/init.d/iperf3 ]]; then
      if command -v service >/dev/null 2>&1 && service iperf3 status >/dev/null 2>&1; then
        service iperf3 stop >/dev/null 2>&1 || { warn '停止 iperf3 服务失败。'; return 1; }
        if service iperf3 status >/dev/null 2>&1; then
          warn '新安装的 iperf3 服务未能停止。'
          return 1
        fi
      fi
      if compgen -G '/etc/rc*.d/S*iperf3' >/dev/null 2>&1; then
        command -v update-rc.d >/dev/null 2>&1 || { warn '缺少 update-rc.d，无法禁用 iperf3 自启。'; return 1; }
        update-rc.d iperf3 disable >/dev/null 2>&1 || { warn '禁用 iperf3 服务失败。'; return 1; }
        if compgen -G '/etc/rc*.d/S*iperf3' >/dev/null 2>&1; then
          warn '新安装的 iperf3 仍存在 SysV 自启链接。'
          return 1
        fi
      fi
    fi
  fi
}

ensure_protocol_benchmark_dependencies() {
  local mode=$1 dep_rc=0
  pb_collect_missing_deps "$mode"
  (( ${#PB_MISSING_PKGS[@]} > 0 )) || return 0
  if (( EUID != 0 )); then
    warn "缺少依赖软件包（${PB_MISSING_PKGS[*]}）；需要 root 权限自动安装，或请手动执行 apt-get install -y --no-install-recommends ${PB_MISSING_PKGS[*]}。"
    return 1
  fi
  if [[ ! -r /etc/os-release ]]; then
    warn '无法读取 /etc/os-release，跳过自动安装依赖。'
    return 1
  fi
  if ! (
    # shellcheck disable=SC1091
    . /etc/os-release
    [[ "${ID:-}" == debian && "${VERSION_ID:-}" =~ ^(12|13)$ ]]
  ); then
    warn '双机协议测速仅支持 Debian 12/13。'
    return 1
  fi
  log "正在安装双机协议测速所需依赖：${PB_MISSING_PKGS[*]}"
  (
    set -Eeuo pipefail
    pb_install_deps_worker
  ) || dep_rc=$?
  if (( dep_rc != 0 )); then
    warn "双机协议测速依赖安装失败（退出码 $dep_rc）。"
    return "$dep_rc"
  fi
  return 0
}

pb_cli_dep_mode() {
  local mode='client' peer='' port='' allow_peer='' server_wait='600' bandwidth='' limit='20'
  local limit_set=false deep=false save_base=false cmp_base=false
  while (( $# > 0 )); do
    case "$1" in
      -h|--help)
        printf 'skip\n'
        return 0 ;;
      --server)
        [[ "$mode" == client && -z "$peer" ]] || { printf 'skip\n'; return 0; }
        mode='server'
        shift ;;
      --history)
        [[ $# -ge 2 && "$mode" == client && -z "$peer" ]] || { printf 'skip\n'; return 0; }
        mode='history'
        peer=$2
        shift 2 ;;
      --port)
        [[ $# -ge 2 ]] || { printf 'skip\n'; return 0; }
        port=$2
        shift 2 ;;
      --allow-peer)
        [[ $# -ge 2 && -n "$2" ]] || { printf 'skip\n'; return 0; }
        allow_peer=$2
        shift 2 ;;
      --server-wait)
        [[ $# -ge 2 ]] || { printf 'skip\n'; return 0; }
        server_wait=$2
        shift 2 ;;
      --bandwidth)
        [[ $# -ge 2 ]] || { printf 'skip\n'; return 0; }
        bandwidth=$2
        shift 2 ;;
      --limit)
        [[ $# -ge 2 ]] || { printf 'skip\n'; return 0; }
        limit=$2
        limit_set=true
        shift 2 ;;
      --deep) deep=true; shift ;;
      --save-baseline) save_base=true; shift ;;
      --compare) cmp_base=true; shift ;;
      --*)
        printf 'skip\n'
        return 0 ;;
      *)
        [[ -z "$peer" ]] || { printf 'skip\n'; return 0; }
        peer=$1
        shift ;;
    esac
  done

  if [[ "$mode" == server ]]; then
    [[ -z "$peer" && -z "$bandwidth" && "$deep" == false &&
      "$save_base" == false && "$cmp_base" == false && "$limit_set" == false ]] ||
      { printf 'skip\n'; return 0; }
    pb_uint_in_range "$server_wait" 30 3600 || { printf 'skip\n'; return 0; }
    if [[ -n "$port" ]] && ! pb_uint_in_range "$port" 49152 65535; then
      printf 'skip\n'; return 0
    fi
    if [[ -n "$allow_peer" ]] &&
      [[ ! "$allow_peer" =~ ^[0-9A-Fa-f:.]+$ || "$allow_peer" != *[.:]* ]]; then
      printf 'skip\n'; return 0
    fi
    printf 'server\n'
  elif [[ "$mode" == history ]]; then
    pb_validate_peer "$peer" || { printf 'skip\n'; return 0; }
    [[ -z "$port" && -z "$allow_peer" && -z "$bandwidth" &&
      "$deep" == false && "$save_base" == false && "$cmp_base" == false ]] ||
      { printf 'skip\n'; return 0; }
    pb_uint_in_range "$limit" 1 100 || { printf 'skip\n'; return 0; }
    printf 'history\n'
  else
    pb_validate_peer "$peer" || { printf 'skip\n'; return 0; }
    [[ -z "$allow_peer" && -n "$port" && "$limit_set" == false ]] ||
      { printf 'skip\n'; return 0; }
    pb_uint_in_range "$port" 49152 65535 || { printf 'skip\n'; return 0; }
    if [[ -n "$bandwidth" ]] &&
      { ! pb_is_positive_number "$bandwidth" || ! pb_number_not_greater_than_100000 "$bandwidth"; }; then
      printf 'skip\n'; return 0
    fi
    printf 'client\n'
  fi
}

protocol_benchmark_source() {
  cat <<'PROTOCOL_BENCHMARK_EOF'
#!/usr/bin/env bash

set -Eeuo pipefail

readonly PROGRAM_NAME='protocol-benchmark'
readonly DEFAULT_DURATION=2
readonly DEEP_DURATION=3
readonly DEFAULT_COOLDOWN=1
readonly DEFAULT_BUDGET_MB=200
readonly DEEP_BUDGET_HEADROOM_PERCENT=25
readonly DEEP_BUDGET_MAX_MB=4000
readonly DEFAULT_SERVER_WAIT=600
readonly SERVER_SESSION_IDLE=20
readonly SERVER_ACTIVE_SESSION_TIMEOUT=120
readonly SERVER_TIMEOUT_KILL_GRACE=5
readonly SERVER_ERROR_LIMIT=3
readonly DEFAULT_MAX_PERCENT=20
readonly DEEP_MAX_PERCENT=35
readonly MIN_PORT=49152
readonly MAX_PORT=65535
readonly ASYMMETRY_THROUGHPUT_RATIO=0.65
readonly ASYMMETRY_UDP_SEVERE_DELTA=2.0
readonly ASYMMETRY_UDP_PERSISTENT_DELTA=0.30
readonly ASYMMETRY_TCP_SEVERE_RETRANS=100
readonly ASYMMETRY_TCP_PERSISTENT_RETRANS=50
readonly ASYMMETRY_TCP_RETRANS_RATIO=4
readonly ASYMMETRY_TCP_DENSITY=50
readonly ASYMMETRY_LOAD_RTT_DELTA=30
readonly ASYMMETRY_LOAD_RTT_HIGH=40
readonly PREFERENCE_MATERIAL_MARGIN=15
readonly PREFERENCE_USABLE_SCORE=65
# Retransmission density is normalized per direction. A 5 MB effective sample
# prevents a single retransmission in a tiny transfer from being magnified.
readonly TCP_RETRANS_MIN_DIRECTION_BYTES=5000000
readonly TCP_RETRANS_NOISE_FLOOR=20
readonly TCP_RETRANS_NOISE_MAX_PENALTY=2
readonly TCP_RETRANS_PENALTY_PER_DOUBLING=6
readonly TCP_RETRANS_MAX_PENALTY=50
readonly TCP_RETRANS_DIAGNOSTIC_PENALTY=15
readonly TCP_CONFIRM_MIN_SAMPLE_BYTES=5000000
readonly TCP_CONFIRM_MIN_RETRANSMISSIONS=100
readonly TCP_CONFIRM_MIN_DENSITY=200
readonly DEFAULT_HISTORY_LIMIT=20
readonly MAX_HISTORY_LIMIT=100
readonly HISTORY_RETENTION=100
readonly TEST_RESULT_OK=0
readonly TEST_RESULT_FAILED=1
readonly TEST_RESULT_BUDGET_DENIED=2

MODE='client'
PEER=''
PORT=''
ALLOW_PEER=''
SERVER_WAIT=$DEFAULT_SERVER_WAIT
NOMINAL_MBPS=''
DEEP=false
SAVE_BASELINE=false
COMPARE_BASELINE=false
HISTORY_LIMIT=$DEFAULT_HISTORY_LIMIT
HISTORY_LIMIT_SET=false
DURATION=$DEFAULT_DURATION
COOLDOWN=$DEFAULT_COOLDOWN
BUDGET_MB=$DEFAULT_BUDGET_MB
MAX_PERCENT=$DEFAULT_MAX_PERCENT
BUDGET_BYTES=0
TRAFFIC_RESERVED_BYTES=0
TRAFFIC_ACCOUNTED_BYTES=0
TRAFFIC_ACTUAL_BYTES=0
TEMP_DIR=''
RESULT_FILE=''
FAILURE_FILE=''
ACTIVE_IPERF_PID=''
ACTIVE_PING_PID=''
FIREWALL_RULE_ADDED=false
FIREWALL_CLEANUP_PENDING=false
FIREWALL_COMMENT=''
FIREWALL_STATUS='unchanged'
UFW_LOCK_FILE=${UFW_LOCK_FILE:-/run/lock/404-ufw.lock}
UFW_LOCK_HELD=false
SERVER_TESTS=0
TEST_FAILURES=0
TCP_FAILURES=0
UDP_FAILURES=0
CPU_LIMITED=false
BUDGET_LIMITED=false
EARLY_STOP=false
TCP_ADAPTIVE_STOP=false
UDP_ADAPTIVE_STOP=false
TCP_STOP_STAGE=0
UDP_STOP_STAGE=0
TCP_HIGHEST_STAGE=0
UDP_HIGHEST_STAGE=0
IDLE_RTT=''
IDLE_VARIATION=''
IDLE_LOSS=''
IDLE_BASELINE_AVAILABLE=false
PING_AVG=''
PING_VARIATION=''
PING_LOSS=''
MAX_LOAD_INCREASE=0
MAX_CPU=0
MAX_LOAD_AVERAGE=0
TCP_SCORE=0
UDP_SCORE=0
TCP_RETRANS_DENSITY_A_TO_B=0
TCP_RETRANS_DENSITY_B_TO_A=0
TCP_RETRANS_WORST_DIRECTION='NONE'
TCP_RETRANS_PENALTY=0
TCP_TRANSFERRED_BYTES_A_TO_B=0
TCP_TRANSFERRED_BYTES_B_TO_A=0
TCP_RETRANSMISSIONS_A_TO_B=0
TCP_RETRANSMISSIONS_B_TO_A=0
LINK_HEALTH=0
LINK_HEALTH_AVAILABLE=false
CONFIDENCE='NONE'
RECOMMENDATION_CONFIDENCE='NONE'
STATUS='POOR'
PREFERRED='FIX LINK'
REASON='Insufficient evidence to classify this VPS-to-VPS link.'
RESULT_STATE='COMPLETE'
TCP_EVALUABLE=false
UDP_EVALUABLE=false
TCP_EVIDENCE_STATE='INSUFFICIENT'
UDP_EVIDENCE_STATE='INSUFFICIENT'
ASYMMETRY_REASON=''
LABELS=''
PLATFORM_FAMILY=''
PLATFORM_VERSION=''
AWK_BIN=''
PRIVILEGE_HELPER=''
IPERF3_INSTALLED_NOW=false
OS_RELEASE_FILE=${PROTOCOL_BENCHMARK_OS_RELEASE_FILE:-/etc/os-release}
declare -a UFW_COMMAND=()
declare -a MISSING_COMMANDS=()
declare -a MISSING_PACKAGES=()
MAIN_BASHPID=$BASHPID
readonly MAIN_BASHPID

print_usage() {
  printf '%s - LOW-IMPACT VPS-to-VPS link diagnosis\n\n' "$PROGRAM_NAME"
  cat <<'EOF'

Usage:
  debian-init.sh --protocol-benchmark --server [--port PORT] [--allow-peer IP]
  debian-init.sh --protocol-benchmark PEER --port PORT [options]
  debian-init.sh --protocol-benchmark --history PEER [--limit COUNT]

Server options:
  --server              Run the temporary iperf3 server supervisor.
  --port PORT           Use this high port instead of a random one.
  --allow-peer IP       Temporarily allow only this IP through active UFW.
  --server-wait SEC     Stop if no first test arrives (default: 600).

Client options:
  --port PORT           Port printed by the temporary server (required).
  --bandwidth MBPS      Nominal package bandwidth; skips the prompt.
  --deep                Explicit bounded deeper mode (max 35%, adaptive budget).
  --save-baseline       Save the current healthy-link baseline.
  --compare             Compare the current result with a saved baseline.

History options:
  --history PEER        Show recent controller-side history for PEER.
  --limit COUNT         Show 1-100 entries (default: 20).

Two-VPS workflow:
  VPS-B: bash debian-init.sh --protocol-benchmark --server --allow-peer A_IP
  VPS-A: bash debian-init.sh --protocol-benchmark B_IP --port PORT

The server prints its random PORT and temporarily manages an already active UFW.
Use --allow-peer to enforce a peer-only temporary TCP/UDP rule.
The result describes the underlying VPS-to-VPS link, not sing-box or proxies.
EOF
}

die() {
  printf 'ERROR: %s\n' "$*" >&2
  exit 1
}

warn() {
  printf 'WARNING: %s\n' "$*" >&2
}

command_exists() {
  command -v "$1" >/dev/null 2>&1
}

is_root() {
  (( EUID == 0 ))
}

awk() {
  if [[ -n "$AWK_BIN" ]]; then
    "$AWK_BIN" "$@"
  else
    command awk "$@"
  fi
}

is_uint() {
  [[ "$1" =~ ^[0-9]+$ ]]
}

is_positive_number() {
  local value=$1
  [[ "$value" =~ ^[0-9]+([.][0-9]+)?$ &&
    "$value" =~ [1-9] ]]
}

number_not_greater_than_100000() {
  local value=$1
  local whole=${value%%.*}
  local fraction=''

  [[ "$value" == *.* ]] && fraction=${value#*.}
  while [[ ${#whole} -gt 1 && "$whole" == 0* ]]; do
    whole=${whole#0}
  done
  (( ${#whole} < 6 )) && return 0
  (( ${#whole} > 6 )) && return 1
  [[ "$whole" == '100000' && ( -z "$fraction" ||
    ! "$fraction" =~ [1-9] ) ]]
}

normalize_positive_number() {
  local value=$1
  local whole=${value%%.*}
  local fraction=''

  [[ "$value" == *.* ]] && fraction=${value#*.}
  while [[ ${#whole} -gt 1 && "$whole" == 0* ]]; do
    whole=${whole#0}
  done
  if [[ -n "$fraction" ]]; then
    printf '%s.%s\n' "$whole" "$fraction"
  else
    printf '%s\n' "$whole"
  fi
}

normalize_uint() {
  local value=$1
  while [[ ${#value} -gt 1 && "$value" == 0* ]]; do
    value=${value#0}
  done
  printf '%s\n' "$value"
}

uint_in_range() {
  local value=$1
  local min=$2
  local max=$3
  local stripped=''

  is_uint "$value" || return 1
  stripped=$(normalize_uint "$value")
  (( ${#stripped} <= ${#max} && ${#stripped} >= ${#min} )) || return 1
  (( 10#$stripped >= 10#$min && 10#$stripped <= 10#$max ))
}

validate_port() {
  uint_in_range "$1" "$MIN_PORT" "$MAX_PORT"
}

validate_peer() {
  local value=$1
  [[ -n "$value" && "$value" != -* && "$value" != *[[:space:]]* &&
    "$value" =~ ^[A-Za-z0-9._:-]+$ && "$value" =~ [A-Za-z0-9] ]]
}

normalize_firewall_peer() {
  local value=$1
  local normalized=''

  [[ -n "$value" && "$value" =~ ^[0-9A-Fa-f:.]+$ && "$value" == *[.:]* ]] ||
    return 1
  command_exists python3 || return 2
  normalized=$(python3 -c 'import ipaddress, sys; print(ipaddress.ip_address(sys.argv[1]))' "$value" 2>/dev/null) ||
    return 1
  [[ -n "$normalized" ]] || return 1
  printf '%s\n' "$normalized"
}

validate_firewall_peer() {
  local value=$1
  local rc=0

  if normalize_firewall_peer "$value" >/dev/null; then
    return 0
  else
    rc=$?
  fi
  if (( rc == 2 )); then
    [[ "$value" =~ ^[0-9A-Fa-f:.]+$ && "$value" == *[.:]* ]]
    return $?
  fi
  return 1
}

check_platform() {
  local os_id=''
  local version_id=''

  [[ -r "$OS_RELEASE_FILE" ]] ||
    die 'Debian 12 or 13 is required.'
  # shellcheck disable=SC1090
  source "$OS_RELEASE_FILE"
  os_id=${ID:-}
  version_id=${VERSION_ID:-}
  case "$os_id" in
    debian)
      [[ "$version_id" == '12' || "$version_id" == '13' ]] ||
        die 'Debian 12 or 13 is required.'
      PLATFORM_FAMILY='debian'
      PLATFORM_VERSION=$version_id
      ;;
    *)
      die 'Debian 12 or 13 is required.'
      ;;
  esac
  [[ -n "$PLATFORM_FAMILY" && -n "$PLATFORM_VERSION" ]] ||
    die 'Unable to identify the supported platform.'
}

add_missing_dependency() {
  local description=$1
  local package=$2
  local existing

  MISSING_COMMANDS+=("$description")
  for existing in "${MISSING_PACKAGES[@]}"; do
    [[ "$existing" != "$package" ]] || return 0
  done
  MISSING_PACKAGES+=("$package")
}

has_gnu_sed() {
  local version

  command_exists sed || return 1
  version=$(sed --version 2>/dev/null) || return 1
  [[ "$version" == 'sed (GNU sed) '* ]]
}

has_coreutils_date() {
  local value
  command_exists date || return 1
  value=$(date -u +%N 2>/dev/null) || return 1
  [[ "$value" =~ ^[0-9]{9}$ ]]
}

has_coreutils_timeout() {
  local version

  command_exists timeout || return 1
  version=$(timeout --version 2>/dev/null) || return 1
  [[ "$version" == *'GNU coreutils'* ]]
}

has_coreutils_sort() {
  local version

  command_exists sort || return 1
  version=$(sort --version 2>/dev/null) || return 1
  [[ "$version" == *'GNU coreutils'* ]]
}

has_iputils_ping() {
  local version

  command_exists ping || return 1
  version=$(ping -V 2>&1) || return 1
  [[ "${version,,}" == *iputils* ]]
}

collect_missing_dependencies() {
  MISSING_COMMANDS=()
  MISSING_PACKAGES=()

  if [[ "$MODE" == 'history' ]]; then
    command_exists jq || add_missing_dependency 'jq' 'jq'
    has_coreutils_sort || add_missing_dependency 'coreutils sort' 'coreutils'
    return 0
  fi

  command_exists mawk || add_missing_dependency 'mawk-compatible awk' 'mawk'
  has_gnu_sed || add_missing_dependency 'GNU sed' 'sed'
  command_exists iperf3 || add_missing_dependency 'iperf3' 'iperf3'
  has_coreutils_timeout ||
    add_missing_dependency 'coreutils timeout --foreground' 'coreutils'
  if [[ "$MODE" == 'server' ]]; then
    command_exists ss || add_missing_dependency 'iproute2 ss' 'iproute2'
    if [[ -n "$ALLOW_PEER" ]]; then
      command_exists python3 || add_missing_dependency 'python3' 'python3'
    fi
  elif [[ "$MODE" == 'client' ]]; then
    command_exists jq || add_missing_dependency 'jq' 'jq'
    has_coreutils_date ||
      add_missing_dependency 'coreutils date with nanoseconds' 'coreutils'
    has_iputils_ping || add_missing_dependency 'iputils ping' 'iputils-ping'
  fi
}

manual_install_command() {
  local packages=${MISSING_PACKAGES[*]}
  printf 'apt-get -o DPkg::Lock::Timeout=120 update && DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=l APT_LISTCHANGES_FRONTEND=none apt-get -o DPkg::Lock::Timeout=120 install -y --no-install-recommends %s' \
    "$packages"
}

choose_privilege_helper() {
  PRIVILEGE_HELPER=''
  ! is_root || return 0
  if command_exists sudo; then
    PRIVILEGE_HELPER='sudo'
  else
    return 1
  fi
}

install_runtime_packages() {
  local package
  local installing_iperf3=false

  (( ${#MISSING_PACKAGES[@]} > 0 )) || return 0
  choose_privilege_helper || die "Missing runtime capabilities: ${MISSING_COMMANDS[*]}. Required packages: ${MISSING_PACKAGES[*]}. Run as root: $(manual_install_command)"
  for package in "${MISSING_PACKAGES[@]}"; do
    [[ "$package" != 'iperf3' ]] || installing_iperf3=true
  done
  (
    umask 022
    if [[ "$installing_iperf3" == true ]] && command_exists debconf-set-selections; then
      printf 'iperf3 iperf3/start_daemon boolean false\n' |
        run_privileged debconf-set-selections >/dev/null 2>&1 || true
    fi
    if [[ -z "$PRIVILEGE_HELPER" ]]; then
      DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=l         APT_LISTCHANGES_FRONTEND=none         apt-get -o DPkg::Lock::Timeout=120 update ||
        die 'apt-get update failed; no benchmark was started.'
      DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=l         APT_LISTCHANGES_FRONTEND=none         apt-get -o DPkg::Lock::Timeout=120 install -y         --no-install-recommends "${MISSING_PACKAGES[@]}" ||
        die 'apt-get install failed; no benchmark was started.'
    else
      "$PRIVILEGE_HELPER" env DEBIAN_FRONTEND=noninteractive         NEEDRESTART_MODE=l APT_LISTCHANGES_FRONTEND=none         apt-get -o DPkg::Lock::Timeout=120 update ||
        die 'apt-get update failed; no benchmark was started.'
      "$PRIVILEGE_HELPER" env DEBIAN_FRONTEND=noninteractive         NEEDRESTART_MODE=l APT_LISTCHANGES_FRONTEND=none         apt-get -o DPkg::Lock::Timeout=120 install -y         --no-install-recommends "${MISSING_PACKAGES[@]}" ||
        die 'apt-get install failed; no benchmark was started.'
    fi
  )
}

run_privileged() {
  if is_root; then
    "$@"
  elif [[ -n "$PRIVILEGE_HELPER" ]]; then
    "$PRIVILEGE_HELPER" "$@"
  else
    return 1
  fi
}

ensure_new_iperf3_daemon_disabled() {
  [[ "$PLATFORM_FAMILY" == 'debian' &&
    "$IPERF3_INSTALLED_NOW" == true ]] || return 0
  if command_exists systemctl; then
    run_privileged systemctl stop iperf3.service >/dev/null 2>&1 || true
    run_privileged systemctl disable iperf3.service >/dev/null 2>&1 || true
    if systemctl is-active --quiet iperf3.service 2>/dev/null ||
      [[ "$(systemctl is-enabled iperf3.service 2>/dev/null || true)" == 'enabled' ]]; then
      die 'The newly installed iperf3 service could not be left inactive and disabled.'
    fi
  else
    if command_exists service; then
      run_privileged service iperf3 stop >/dev/null 2>&1 || true
    fi
    if command_exists update-rc.d; then
      run_privileged update-rc.d iperf3 disable >/dev/null 2>&1 || true
    fi
  fi
}

check_dependencies() {
  local iperf3_was_missing=false

  [[ "$MODE" == 'history' ]] || command_exists iperf3 ||
    iperf3_was_missing=true
  collect_missing_dependencies
  install_runtime_packages
  collect_missing_dependencies
  if (( ${#MISSING_COMMANDS[@]} > 0 )); then
    die "Runtime dependencies remain unavailable after installation: ${MISSING_COMMANDS[*]} (packages: ${MISSING_PACKAGES[*]})."
  fi
  if [[ "$MODE" != 'history' ]]; then
    AWK_BIN=$(command -v mawk)
    [[ -x "$AWK_BIN" ]] || die 'A verified mawk executable is required.'
  fi

  if [[ "$iperf3_was_missing" == true && "$MODE" != 'history' ]]; then
    IPERF3_INSTALLED_NOW=true
    ensure_new_iperf3_daemon_disabled
  fi
}

parse_args() {
  while (( $# > 0 )); do
    case "$1" in
      --server)
        [[ "$MODE" == 'client' && -z "$PEER" ]] ||
          die 'Choose only one of client, --server, or --history mode.'
        MODE='server'
        shift
        ;;
      --history)
        (( $# >= 2 )) || die '--history requires a peer.'
        [[ "$MODE" == 'client' && -z "$PEER" ]] ||
          die 'Choose only one of client, --server, or --history mode.'
        MODE='history'
        PEER=$2
        shift 2
        ;;
      --limit)
        (( $# >= 2 )) || die '--limit requires a positive integer.'
        HISTORY_LIMIT=$2
        HISTORY_LIMIT_SET=true
        shift 2
        ;;
      --port)
        (( $# >= 2 )) || die '--port requires a value.'
        PORT=$2
        shift 2
        ;;
      --allow-peer)
        [[ $# -ge 2 && -n "$2" ]] || die '--allow-peer requires an IP address.'
        ALLOW_PEER=$2
        shift 2
        ;;
      --server-wait)
        (( $# >= 2 )) || die '--server-wait requires seconds.'
        SERVER_WAIT=$2
        shift 2
        ;;
      --bandwidth)
        (( $# >= 2 )) || die '--bandwidth requires Mbps.'
        NOMINAL_MBPS=$2
        shift 2
        ;;
      --deep)
        DEEP=true
        shift
        ;;
      --save-baseline)
        SAVE_BASELINE=true
        shift
        ;;
      --compare)
        COMPARE_BASELINE=true
        shift
        ;;
      -h|--help)
        print_usage
        exit 0
        ;;
      --*)
        die "Unknown option: $1"
        ;;
      *)
        [[ -z "$PEER" ]] || die 'Only one peer may be specified.'
        PEER=$1
        shift
        ;;
    esac
  done

  if [[ "$MODE" == 'server' ]]; then
    [[ -z "$PEER" ]] || die 'Server mode does not accept a peer argument.'
    [[ -z "$NOMINAL_MBPS" ]] || die '--bandwidth is a client option.'
    [[ "$DEEP" == false && "$SAVE_BASELINE" == false &&
      "$COMPARE_BASELINE" == false ]] || die 'Client options cannot be used with --server.'
    if ! uint_in_range "$SERVER_WAIT" 30 3600; then
      die '--server-wait must be between 30 and 3600 seconds.'
    fi
    SERVER_WAIT=$(normalize_uint "$SERVER_WAIT")
    if [[ -n "$ALLOW_PEER" ]]; then
      if command_exists python3; then
        ALLOW_PEER=$(normalize_firewall_peer "$ALLOW_PEER") ||
          die '--allow-peer must be a literal IPv4 or IPv6 address.'
      else
        validate_firewall_peer "$ALLOW_PEER" ||
          die '--allow-peer must be a literal IPv4 or IPv6 address.'
      fi
    fi
    [[ "$HISTORY_LIMIT_SET" == false ]] || die '--limit is a history option.'
  elif [[ "$MODE" == 'history' ]]; then
    validate_peer "$PEER" || die 'A valid history peer is required.'
    [[ -z "$PORT" && -z "$ALLOW_PEER" && -z "$NOMINAL_MBPS" &&
      "$DEEP" == false && "$SAVE_BASELINE" == false &&
      "$COMPARE_BASELINE" == false ]] ||
      die 'Benchmark and server options cannot be used with --history.'
    if ! uint_in_range "$HISTORY_LIMIT" 1 "$MAX_HISTORY_LIMIT"; then
      die "--limit must be between 1 and $MAX_HISTORY_LIMIT."
    fi
    HISTORY_LIMIT=$(normalize_uint "$HISTORY_LIMIT")
  else
    validate_peer "$PEER" || die 'A valid peer host or IP is required.'
    [[ -z "$ALLOW_PEER" ]] || die '--allow-peer is a server option.'
    [[ -n "$PORT" ]] || die 'Specify the random server port with --port PORT.'
    [[ "$HISTORY_LIMIT_SET" == false ]] || die '--limit is a history option.'
  fi

  if [[ -n "$PORT" ]]; then
    validate_port "$PORT" || die "Port must be between $MIN_PORT and $MAX_PORT."
    PORT=$(normalize_uint "$PORT")
  fi
  if [[ -n "$NOMINAL_MBPS" ]]; then
    is_positive_number "$NOMINAL_MBPS" || die 'Bandwidth must be a positive Mbps value.'
    number_not_greater_than_100000 "$NOMINAL_MBPS" ||
      die 'Bandwidth is unreasonably large.'
    NOMINAL_MBPS=$(normalize_positive_number "$NOMINAL_MBPS")
  fi
}

read_answer() {
  local prompt=$1
  local answer

  if { : </dev/tty && : >>/dev/tty; } 2>/dev/null; then
    printf '%s' "$prompt" >/dev/tty
    IFS= read -r answer </dev/tty || return 1
  else
    printf '%s' "$prompt" >&2
    IFS= read -r answer || return 1
  fi
  printf '%s' "$answer"
}

choose_bandwidth() {
  local choice
  local custom

  [[ -z "$NOMINAL_MBPS" ]] || return 0
  cat >&2 <<'EOF'
Nominal bandwidth:

1) 100 Mbps
2) 200 Mbps
3) 500 Mbps
4) 1 Gbps
5) 2 Gbps
6) Custom
EOF
  choice=$(read_answer 'Selection: ') || die 'Unable to read bandwidth selection.'
  case "$choice" in
    1) NOMINAL_MBPS=100 ;;
    2) NOMINAL_MBPS=200 ;;
    3) NOMINAL_MBPS=500 ;;
    4) NOMINAL_MBPS=1000 ;;
    5) NOMINAL_MBPS=2000 ;;
    6)
      custom=$(read_answer 'Custom bandwidth (Mbps): ') ||
        die 'Unable to read custom bandwidth.'
      is_positive_number "$custom" || die 'Custom bandwidth must be positive Mbps.'
      number_not_greater_than_100000 "$custom" ||
        die 'Bandwidth is unreasonably large.'
      NOMINAL_MBPS=$(normalize_positive_number "$custom")
      ;;
    *) die 'Invalid bandwidth selection.' ;;
  esac
}

port_is_listening() {
  local target_port=$1

  command_exists ss || return 1
  ss -H -lntu 2>/dev/null | awk -v port="$target_port" '
    {
      local_addr=$5;
      if (local_addr ~ ("(:|^)" port "$")) {
        found=1;
        exit 0;
      }
    }
    END { exit !found }
  '
}

random_port() {
  local candidate
  local span=$((MAX_PORT - MIN_PORT + 1))

  for _ in {1..30}; do
    candidate=$(od -An -N4 -tu4 /dev/urandom 2>/dev/null | awk '{$1=$1; print}')
    [[ -n "$candidate" ]] || candidate=$RANDOM
    candidate=$((candidate % span + MIN_PORT))
    if port_is_listening "$candidate"; then
      continue
    fi
    printf '%s\n' "$candidate"
    return 0
  done
  return 1
}

run_ufw() {
  if (( ${#UFW_COMMAND[@]} > 0 )); then
    "${UFW_COMMAND[@]}" "$@"
  else
    ufw "$@"
  fi
}

acquire_ufw_lock() {
  local lock_dir=''

  [[ "$UFW_LOCK_HELD" == false ]] || return 0
  command_exists flock || return 0
  lock_dir=${UFW_LOCK_FILE%/*}
  if [[ -n "$lock_dir" && "$lock_dir" != "$UFW_LOCK_FILE" && ! -d "$lock_dir" ]]; then
    mkdir -p -- "$lock_dir" 2>/dev/null || return 1
  fi
  if ! { exec 8>"$UFW_LOCK_FILE"; } 2>/dev/null; then
    return 1
  fi
  if ! flock -w 60 8; then
    exec 8>&-
    return 1
  fi
  UFW_LOCK_HELD=true
}

release_ufw_lock() {
  [[ "$UFW_LOCK_HELD" == true ]] || return 0
  flock -u 8 2>/dev/null || true
  exec 8>&-
  UFW_LOCK_HELD=false
}

cleanup_firewall() {
  local number
  local status_output
  local cleanup_failed=false
  local locked_here=false
  local iterations=0
  local max_iterations=64

  [[ "$FIREWALL_CLEANUP_PENDING" == true || "$FIREWALL_RULE_ADDED" == true ]] || return 0
  if [[ "$UFW_LOCK_HELD" == false ]]; then
    if acquire_ufw_lock; then
      locked_here=true
    else
      warn 'Could not acquire UFW lock during cleanup; inspect ufw status numbered.'
      return 1
    fi
  fi
  while (( iterations < max_iterations )); do
    if ! status_output=$(LC_ALL=C run_ufw status numbered 2>/dev/null); then
      warn 'Could not query ufw status numbered during cleanup; temporary rules may remain.'
      cleanup_failed=true
      break
    fi
    number=$(printf '%s\n' "$status_output" | awk \
      -v marker="$FIREWALL_COMMENT" '
      function has_exact_comment(line, m,    trimmed, suffix) {
        trimmed = line;
        sub(/[[:space:]]+$/, "", trimmed);
        suffix = "# " m;
        return (length(trimmed) >= length(suffix) &&
          substr(trimmed, length(trimmed) - length(suffix) + 1) == suffix);
      }
      has_exact_comment($0, marker) {
        n=$0; sub(/^[^[]*\[[[:space:]]*/, "", n);
        sub(/\].*$/, "", n); gsub(/[^0-9]/, "", n);
        if (n != "" && n+0 > max) max=n+0
      } END { if (max > 0) print max }')
    [[ -n "$number" ]] || break
    (( iterations += 1 ))
    if ! run_ufw --force delete "$number" >/dev/null 2>&1; then
      warn "Could not remove temporary UFW rule $number; inspect ufw status numbered."
      cleanup_failed=true
      break
    fi
  done
  if ! status_output=$(LC_ALL=C run_ufw status numbered 2>/dev/null); then
    if [[ "$locked_here" == true ]]; then
      release_ufw_lock
    fi
    warn 'Could not verify UFW cleanup (ufw status numbered failed); inspect ufw status numbered.'
    return 1
  fi
  if [[ "$locked_here" == true ]]; then
    release_ufw_lock
  fi
  if printf '%s\n' "$status_output" | awk -v marker="$FIREWALL_COMMENT" '
    {
      trimmed = $0;
      sub(/[[:space:]]+$/, "", trimmed);
      suffix = "# " marker;
      if (length(trimmed) >= length(suffix) &&
        substr(trimmed, length(trimmed) - length(suffix) + 1) == suffix) {
        found = 1;
        exit 0;
      }
    }
    END { exit !found }
  '; then
    warn 'Temporary UFW rule cleanup could not be verified; inspect ufw status numbered.'
    return 1
  fi
  if [[ "$cleanup_failed" == true ]]; then
    warn 'One or more temporary UFW rule deletions failed.'
    return 1
  fi
  FIREWALL_RULE_ADDED=false
  FIREWALL_CLEANUP_PENDING=false
}

firewall_has_broad_port_allow() {
  local status_output=$1
  local target_port=$2
  local allow_peer=$3

  printf '%s\n' "$status_output" | awk \
    -v port="$target_port" -v peer="$allow_peer" '
    function trim(s) {
      sub(/^[[:space:]]+/, "", s);
      sub(/[[:space:]]+$/, "", s);
      return s;
    }
    function port_matches_spec(spec, p,    i, j, n, m, parts, subparts, bounds, s, e) {
      spec = tolower(spec);
      sub(/[[:space:]]*\(v6\)[[:space:]]*$/, "", spec);
      spec = trim(spec);
      if (spec == "anywhere") return 1;
      n = split(spec, parts, /[[:space:]]+/);
      for (i = 1; i <= n; i++) {
        token = parts[i];
        sub(/\/(tcp|udp)$/, "", token);
        m = split(token, subparts, /,/);
        for (j = 1; j <= m; j++) {
          if (subparts[j] ~ /^[0-9]+$/) {
            if (subparts[j] + 0 == p + 0) return 1;
          } else if (subparts[j] ~ /^[0-9]+:[0-9]+$/) {
            split(subparts[j], bounds, /:/);
            s = bounds[1] + 0;
            e = bounds[2] + 0;
            if (p + 0 >= s && p + 0 <= e) return 1;
          }
        }
      }
      return 0;
    }
    BEGIN { peer_lc = tolower(peer); conflict = 0 }
    {
      line = $0;
      sub(/^[^[]*\[[[:space:]]*[0-9]+[[:space:]]*\][[:space:]]*/, "", line);
      sub(/[[:space:]]*#.*$/, "", line);
      if (line !~ /[[:space:]](ALLOW|LIMIT)[[:space:]]+IN([[:space:]]|$)/ &&
          line !~ /[[:space:]](ALLOW|LIMIT)([[:space:]]|$)/) next;
      if (line ~ /[[:space:]](ALLOW|LIMIT)[[:space:]]+(OUT|FWD)([[:space:]]|$)/) next;
      pos = match(line, /[[:space:]](ALLOW|LIMIT)([[:space:]]+IN)?[[:space:]]+/);
      if (pos == 0) next;
      to_part = trim(substr(line, 1, pos - 1));
      from_part = trim(substr(line, pos + RLENGTH));
      from_lc = tolower(from_part);
      sub(/[[:space:]]*\(v6\)[[:space:]]*$/, "", from_lc);
      from_lc = trim(from_lc);
      if (port_matches_spec(to_part, port) && from_lc != peer_lc) {
        conflict = 1;
        exit 0;
      }
    }
    END { exit !conflict }
  '
}

firewall_rules_verified() {
  local status_output=$1

  printf '%s\n' "$status_output" | awk -v marker="$FIREWALL_COMMENT" \
    -v port="$PORT" -v peer="$ALLOW_PEER" '
    BEGIN { suffix="# " marker; tcp=port "/tcp"; udp=port "/udp"; peer_lc=tolower(peer) }
    {
      trimmed=$0;
      sub(/[[:space:]]+$/, "", trimmed);
      if (length(trimmed) < length(suffix) ||
        substr(trimmed, length(trimmed) - length(suffix) + 1) != suffix) next;
      line_lc=tolower(trimmed);
      if (peer_lc != "" && index(line_lc, peer_lc) == 0) next;
      if (index(line_lc, tcp)) tcp_found=1;
      if (index(line_lc, udp)) udp_found=1;
    }
    END { exit !(tcp_found && udp_found) }
  '
}

cleanup() {
  local status=$?

  if [[ "$BASHPID" != "$MAIN_BASHPID" ]]; then
    return "$status"
  fi
  trap - EXIT INT TERM HUP
  if [[ -n "$ACTIVE_PING_PID" ]]; then
    kill "$ACTIVE_PING_PID" 2>/dev/null || true
    wait "$ACTIVE_PING_PID" 2>/dev/null || true
    ACTIVE_PING_PID=''
  fi
  if [[ -n "$ACTIVE_IPERF_PID" ]]; then
    kill "$ACTIVE_IPERF_PID" 2>/dev/null || true
    wait "$ACTIVE_IPERF_PID" 2>/dev/null || true
    ACTIVE_IPERF_PID=''
  fi
  cleanup_firewall ||
    warn 'Automatic UFW cleanup was incomplete; inspect the unique benchmark comment.'
  release_ufw_lock
  if [[ -n "$TEMP_DIR" && "$TEMP_DIR" == /tmp/* && -d "$TEMP_DIR" ]]; then
    rm -rf -- "$TEMP_DIR"
  fi
  exit "$status"
}

signal_exit() {
  if [[ "$MODE" == 'server' ]]; then
    printf '\nServer stopped: manual signal; listener and firewall cleanup are automatic.\n' >&2
  fi
  exit 130
}

trap cleanup EXIT
trap signal_exit INT TERM HUP

validate_allow_peer_ufw_policy() {
  local status_verbose=''
  local status_output=''

  [[ -n "$ALLOW_PEER" ]] || return 0
  if ! status_verbose=$(LC_ALL=C "${UFW_COMMAND[@]}" status verbose 2>/dev/null); then
    release_ufw_lock
    die '--allow-peer refused: unable to query ufw status verbose.'
  fi
  if printf '%s\n' "$status_verbose" | grep -Eqi '^Default:.*allow \(incoming\)'; then
    release_ufw_lock
    die '--allow-peer refused: UFW default incoming policy is allow, so peer-only restriction cannot be guaranteed.'
  fi
  if ! status_output=$(LC_ALL=C "${UFW_COMMAND[@]}" status numbered 2>/dev/null); then
    release_ufw_lock
    die '--allow-peer refused: unable to query ufw status numbered.'
  fi
  if firewall_has_broad_port_allow "$status_output" "$PORT" "$ALLOW_PEER"; then
    release_ufw_lock
    die "--allow-peer refused: existing UFW rule already allows broader access to port $PORT."
  fi
}

preflight_allow_peer_firewall() {
  local ufw_status=''

  [[ -n "$ALLOW_PEER" ]] || return 0
  UFW_COMMAND=()
  if ! command_exists ufw; then
    die '--allow-peer requested but peer-only firewall enforcement is unavailable (UFW is not installed).'
  fi
  if is_root; then
    UFW_COMMAND=(ufw)
  elif command_exists sudo && sudo -n ufw status >/dev/null 2>&1; then
    UFW_COMMAND=(sudo -n ufw)
  else
    die '--allow-peer requested but peer-only firewall enforcement is unavailable (cannot inspect UFW).'
  fi
  acquire_ufw_lock || die 'Unable to acquire UFW lock within 60s.'
  ufw_status=$(LC_ALL=C "${UFW_COMMAND[@]}" status 2>/dev/null | sed -n '1p')
  if [[ "$ufw_status" != 'Status: active' ]]; then
    release_ufw_lock
    die '--allow-peer requested but peer-only firewall enforcement is unavailable (UFW is not active).'
  fi
  validate_allow_peer_ufw_policy
  release_ufw_lock
}

setup_firewall() {
  local ufw_status
  local status_output
  local protocol

  FIREWALL_STATUS='unchanged (UFW is not active)'
  UFW_COMMAND=()
  if ! command_exists ufw; then
    [[ -z "$ALLOW_PEER" ]] ||
      die '--allow-peer requested but peer-only firewall enforcement is unavailable (UFW is not installed).'
    warn 'Firewall unchanged: UFW is not installed.'
    return 0
  fi
  if is_root; then
    UFW_COMMAND=(ufw)
  elif command_exists sudo && sudo -n ufw status >/dev/null 2>&1; then
    UFW_COMMAND=(sudo -n ufw)
  else
    [[ -z "$ALLOW_PEER" ]] ||
      die '--allow-peer requested but peer-only firewall enforcement is unavailable (cannot inspect UFW).'
    FIREWALL_STATUS='unchanged (UFW status unavailable)'
    warn 'Firewall unchanged: UFW is installed but cannot be inspected without privilege.'
    return 0
  fi
  acquire_ufw_lock || die 'Unable to acquire UFW lock within 60s.'
  ufw_status=$(LC_ALL=C "${UFW_COMMAND[@]}" status 2>/dev/null | sed -n '1p')
  if [[ "$ufw_status" != 'Status: active' ]]; then
    release_ufw_lock
    [[ -z "$ALLOW_PEER" ]] ||
      die '--allow-peer requested but peer-only firewall enforcement is unavailable (UFW is not active).'
    warn 'Firewall unchanged: UFW is not active.'
    return 0
  fi
  if [[ -f /usr/local/sbin/vps-init-cloudflare-8443 ]] &&
    ! grep -Fq '404-ufw.lock' /usr/local/sbin/vps-init-cloudflare-8443 2>/dev/null; then
    warn 'Detected legacy /usr/local/sbin/vps-init-cloudflare-8443 without 404-ufw.lock; update it via 404-tool to avoid concurrent UFW races.'
  fi
  validate_allow_peer_ufw_policy
  FIREWALL_COMMENT="protocol-benchmark-${MAIN_BASHPID}-${PORT}-${RANDOM}"
  FIREWALL_CLEANUP_PENDING=true
  FIREWALL_RULE_ADDED=false
  for protocol in tcp udp; do
    if [[ -n "$ALLOW_PEER" ]]; then
      if ! "${UFW_COMMAND[@]}" prepend allow from "$ALLOW_PEER" to any \
        port "$PORT" proto "$protocol" comment "$FIREWALL_COMMENT" >/dev/null; then
        cleanup_firewall || true
        release_ufw_lock
        die "Unable to add the temporary $protocol UFW rule."
      fi
    elif ! "${UFW_COMMAND[@]}" prepend allow to any port "$PORT" \
      proto "$protocol" comment "$FIREWALL_COMMENT" >/dev/null; then
      cleanup_firewall || true
      release_ufw_lock
      die "Unable to add the temporary $protocol UFW rule."
    fi
    FIREWALL_RULE_ADDED=true
  done
  if ! status_output=$(LC_ALL=C "${UFW_COMMAND[@]}" status numbered 2>/dev/null) ||
    ! firewall_rules_verified "$status_output"; then
    cleanup_firewall || true
    release_ufw_lock
    die 'Temporary UFW rules could not be verified; rules were rolled back.'
  fi
  release_ufw_lock
  if [[ -n "$ALLOW_PEER" ]]; then
    FIREWALL_STATUS="temporary TCP/UDP allow from $ALLOW_PEER"
  else
    FIREWALL_STATUS='temporary TCP/UDP allow added'
  fi
}

print_server_banner() {
  printf '\nProtocol Benchmark temporary server\n'
  printf '%s\n' '-----------------------------------'
  printf 'Port:         %s (TCP and UDP)\n' "$PORT"
  printf 'Firewall:     %s\n' "$FIREWALL_STATUS"
  printf 'First wait:   %s seconds\n' "$SERVER_WAIT"
  printf 'Auto-close:   %s seconds after the last test\n' "$SERVER_SESSION_IDLE"
  printf 'Active guard: %s seconds beyond each idle window\n' \
    "$SERVER_ACTIVE_SESSION_TIMEOUT"
  printf '\nClient options (run on VPS-A):\n'
  printf '  1) Run 404-tool (debian-init.sh) and select [5] -> [2]\n'
  printf '  2) bash debian-init.sh --protocol-benchmark <SERVER_IP> --port %s\n' "$PORT"
  printf '\nStop: Ctrl+C (cleanup is automatic)\n\n'
}

port_is_listening_by_iperf3() {
  local target_port=$1
  local output=''

  command_exists ss || return 1
  output=$(ss -H -lntup 2>/dev/null || ss -H -lntu 2>/dev/null || true)
  printf '%s\n' "$output" | awk -v port="$target_port" '
    {
      local_addr=$5;
      if (local_addr ~ ("(:|^)" port "$")) {
        if ($0 ~ /users:\(\(/) {
          if ($0 ~ /"iperf3"/) { found=1; exit 0 }
        } else {
          found=1; exit 0
        }
      }
    }
    END { exit !found }
  '
}

wait_for_server_listener_ready() {
  local pid=$1
  local target_port=$2
  local attempt=0

  for (( attempt=0; attempt<20; attempt++ )); do
    if ! kill -0 "$pid" 2>/dev/null; then
      return 2
    fi
    if port_is_listening_by_iperf3 "$target_port"; then
      kill -0 "$pid" 2>/dev/null || return 2
      return 0
    fi
    sleep 0.1
  done
  if ! kill -0 "$pid" 2>/dev/null; then
    return 2
  fi
  if command_exists ss && ! port_is_listening_by_iperf3 "$target_port"; then
    return 1
  fi
  return 0
}

run_server() {
  local consecutive_errors=0
  local active_deadline
  local wait_seconds
  local status
  local server_log
  local firewall_ready=false
  local ready_state=0

  [[ -n "$PORT" ]] || PORT=$(random_port) || die 'Unable to choose a free high port.'
  if port_is_listening "$PORT"; then
    die "Port $PORT is already in use on TCP or UDP; firewall was not modified."
  fi
  preflight_allow_peer_firewall
  TEMP_DIR=$(mktemp -d /tmp/protocol-benchmark-server.XXXXXXXX)
  server_log="$TEMP_DIR/iperf3-server.json"

  while true; do
    if (( SERVER_TESTS == 0 )); then
      wait_seconds=$SERVER_WAIT
    else
      wait_seconds=$SERVER_SESSION_IDLE
    fi
    active_deadline=$((wait_seconds + SERVER_ACTIVE_SESSION_TIMEOUT))
    : >"$server_log"
    # iperf3's one-off idle timeout applies only while waiting in IPERF_START;
    # after accept, the separate outer guard leaves a full active allowance.
    timeout --foreground --kill-after="$SERVER_TIMEOUT_KILL_GRACE" \
      "$active_deadline" iperf3 -s -1 -J --idle-timeout "$wait_seconds" \
      -p "$PORT" \
      >"$server_log" 2>&1 &
    ACTIVE_IPERF_PID=$!
    if [[ "$firewall_ready" == false ]]; then
      if wait_for_server_listener_ready "$ACTIVE_IPERF_PID" "$PORT"; then
        ready_state=0
      else
        ready_state=$?
      fi
      if (( ready_state == 0 )); then
        setup_firewall
        firewall_ready=true
        print_server_banner
      elif (( ready_state == 1 )); then
        kill "$ACTIVE_IPERF_PID" 2>/dev/null || true
        wait "$ACTIVE_IPERF_PID" 2>/dev/null || true
        ACTIVE_IPERF_PID=''
        die "iperf3 server did not bind port $PORT; firewall was not modified."
      fi
    fi
    if wait "$ACTIVE_IPERF_PID"; then
      status=0
    else
      status=$?
    fi
    ACTIVE_IPERF_PID=''
    if [[ "$firewall_ready" == false ]] &&
      grep -Eqi 'address already in use|unable to start listener|cannot assign requested address' "$server_log"; then
      die "iperf3 server failed to bind port $PORT; firewall was not modified."
    fi
    if (( status == 124 || status == 137 )); then
      printf 'Server stopped: active session timeout (hard limit %ss: %ss idle window + %ss active allowance); listener and firewall cleanup are automatic.\n' \
        "$active_deadline" "$wait_seconds" "$SERVER_ACTIVE_SESSION_TIMEOUT" >&2
      return 1
    fi
    if (( status == 0 )) &&
      ! grep -Eq '"(end|error)"[[:space:]]*:' "$server_log"; then
      if (( SERVER_TESTS == 0 )); then
        printf 'Server closed: idle timeout before the first client session; no listener retained.\n'
      else
        printf 'Server closed: idle timeout after the last test (%ss, %d completed); no listener retained.\n' \
          "$SERVER_SESSION_IDLE" "$SERVER_TESTS"
      fi
      return 0
    fi
    if (( status == 0 )) &&
      ! grep -Eq '"error"[[:space:]]*:' "$server_log"; then
      (( SERVER_TESTS += 1 ))
      consecutive_errors=0
      printf 'Completed test %d; waiting %ss for the next stage.\n' \
        "$SERVER_TESTS" "$SERVER_SESSION_IDLE"
      continue
    fi
    if (( status == 130 || status == 143 )); then
      printf 'Server stopped: manual signal; listener and firewall cleanup are automatic.\n' >&2
      return "$status"
    fi
    (( consecutive_errors += 1 ))
    warn "iperf3 server session exited with status $status; retrying listener ($consecutive_errors/$SERVER_ERROR_LIMIT)."
    if (( consecutive_errors >= SERVER_ERROR_LIMIT )); then
      printf 'Server stopped: unrecoverable iperf3 server failure after %d consecutive error(s); cleanup is automatic.\n' \
        "$consecutive_errors" >&2
      return 1
    fi
    sleep 1
  done
}

float_max() {
  awk -v a="$1" -v b="$2" 'BEGIN { print (a > b ? a : b) }'
}

read_cpu_sample() {
  awk '/^cpu / {
    idle=$5+$6; total=0;
    for (i=2; i<=NF; i++) total+=$i;
    printf "%.0f %.0f\n", total, idle;
    exit
  }' /proc/stat
}

cpu_between() {
  local before_total=$1
  local before_idle=$2
  local after_total=$3
  local after_idle=$4
  awk -v bt="$before_total" -v bi="$before_idle" -v at="$after_total" -v ai="$after_idle" '
    BEGIN {
      delta=at-bt; idle=ai-bi;
      if (delta <= 0) print 0;
      else printf "%.2f", 100 * (delta-idle) / delta;
    }'
}

parse_ping_file() {
  local file=$1
  PING_LOSS=$(awk '
    /packet loss/ {
      for (i=1; i<=NF; i++) if ($i ~ /%/) {
        gsub(/%/, "", $i); print $i; exit
      }
    }' "$file")
  PING_AVG=$(awk -F/ '/^(rtt|round-trip)/ {print $5; exit}' "$file")
  PING_VARIATION=$(awk -F/ '/^(rtt|round-trip)/ {
    value=$7; sub(/[[:space:]].*/, "", value); print value; exit
  }' "$file")
}

collect_idle_baseline() {
  local ping_file="$TEMP_DIR/idle-ping.txt"
  local status

  printf 'Collecting idle RTT baseline...\n'
  set +e
  LC_ALL=C ping -n -c 6 -i 0.2 -W 2 "$PEER" >"$ping_file" 2>&1
  status=$?
  set -e
  parse_ping_file "$ping_file"
  IDLE_BASELINE_AVAILABLE=false
  IDLE_LOSS=''
  IDLE_RTT=''
  IDLE_VARIATION=''
  if (( status == 0 )) &&
    [[ "$PING_LOSS" =~ ^[0-9]+([.][0-9]+)?$ &&
      "$PING_AVG" =~ ^[0-9]+([.][0-9]+)?$ &&
      "$PING_VARIATION" =~ ^[0-9]+([.][0-9]+)?$ ]]; then
    IDLE_BASELINE_AVAILABLE=true
    IDLE_LOSS=$PING_LOSS
    IDLE_RTT=$PING_AVG
    IDLE_VARIATION=$PING_VARIATION
  else
    warn 'Idle ICMP baseline unavailable; confidence will be reduced.'
  fi
}

rate_for_percent() {
  awk -v nominal="$NOMINAL_MBPS" -v percent="$1" \
    'BEGIN { printf "%.3f", nominal * percent / 100 }'
}

rate_bps_for_percent() {
  awk -v nominal="$NOMINAL_MBPS" -v percent="$1" '
    BEGIN {
      bps = int(nominal * 1000000 * percent / 100 + 0.5);
      if (bps < 1) bps = 1;
      printf "%.0f", bps;
    }'
}

planned_bytes() {
  local rate_mbps=$1
  local duration=$2
  local streams=${3:-1}
  awk -v rate="$rate_mbps" -v seconds="$duration" -v streams="$streams" \
    'BEGIN { printf "%.0f", rate * 1000000 * streams * seconds / 8 * 1.10 }'
}

planned_bytes_from_bps() {
  local per_stream_bps=$1
  local streams=$2
  local duration=$3
  awk -v bps="$per_stream_bps" -v streams="$streams" -v seconds="$duration" '
    BEGIN {
      bytes = bps * streams * seconds / 8 * 1.10;
      if (bytes < 1) bytes = 1;
      printf "%.0f", (bytes == int(bytes) ? bytes : int(bytes) + 1);
    }'
}

calculate_deep_budget_mb() {
  awk -v nominal="$NOMINAL_MBPS" -v duration="$DEEP_DURATION" \
    -v headroom="$DEEP_BUDGET_HEADROOM_PERCENT" '
    BEGIN {
      primary=nominal*1000000*duration/8*4*(.05+.10+.20+.35)*1.10;
      budget=primary*(100+headroom)/100/1000000;
      printf "%.0f", (budget == int(budget) ? budget : int(budget)+1);
    }'
}

configure_deep_budget() {
  local calculated

  calculated=$(calculate_deep_budget_mb)
  if (( calculated > DEEP_BUDGET_MAX_MB )); then
    die "DEEP bandwidth requires a ${calculated} MB budget, above the ${DEEP_BUDGET_MAX_MB} MB safety limit."
  fi
  BUDGET_MB=$calculated
}

reserve_budget() {
  local bytes=$1
  if (( TRAFFIC_ACCOUNTED_BYTES + TRAFFIC_RESERVED_BYTES + bytes > BUDGET_BYTES )); then
    BUDGET_LIMITED=true
    return "$TEST_RESULT_BUDGET_DENIED"
  fi
  (( TRAFFIC_RESERVED_BYTES += bytes ))
}

release_budget_reservation() {
  local bytes=$1
  if (( bytes >= TRAFFIC_RESERVED_BYTES )); then
    TRAFFIC_RESERVED_BYTES=0
  else
    (( TRAFFIC_RESERVED_BYTES -= bytes ))
  fi
}

sanitize_failure_text() {
  local value=$1

  [[ -z "$TEMP_DIR" ]] || value=${value//"$TEMP_DIR"/<temporary>}
  value=$(printf '%s' "$value" | LC_ALL=C sed -E \
    $'s/\033\[[0-9;?]*[ -\/]*[@-~]//g; s#/tmp/[^[:space:]]+#<temporary>#g' |
    LC_ALL=C tr -cd '[:print:]\t')
  value=${value//$'\t'/ }
  while [[ "$value" == *'  '* ]]; do value=${value//'  '/' '}; done
  value=${value# }
  value=${value% }
  printf '%.180s' "$value"
}

extract_failure_reason() {
  local json_file=$1
  local status=$2
  local reason=''
  local line

  if jq -e . "$json_file" >/dev/null 2>&1; then
    reason=$(jq -r '.error // empty' "$json_file" 2>/dev/null || true)
  fi
  if [[ -z "$reason" && -r "$json_file.stderr" ]]; then
    while IFS= read -r line; do
      line=$(sanitize_failure_text "$line")
      if [[ -n "$line" ]]; then
        reason=$line
        break
      fi
    done <"$json_file.stderr"
  fi
  reason=$(sanitize_failure_text "$reason")
  if [[ -z "$reason" ]]; then
    if (( status == 124 || status == 137 )); then
      reason="iperf3 client timed out (exit $status)"
    elif ! jq -e . "$json_file" >/dev/null 2>&1; then
      reason="invalid iperf3 JSON (exit $status)"
    else
      reason="iperf3 exited with status $status"
    fi
  fi
  printf '%s\n' "$reason"
}

failure_bytes_from_json() {
  local json_file=$1
  local bytes

  bytes=$(jq -r '
    .end.sum.bytes // .end.sum_received.bytes // .end.sum_sent.bytes // 0
  ' "$json_file" 2>/dev/null || printf '0')
  bytes=${bytes%.*}
  is_uint "$bytes" || bytes=0
  printf '%s\n' "$bytes"
}

failure_has_no_transfer() {
  local reason=${1,,}
  [[ "$reason" == *'unable to connect'* ||
    "$reason" == *'connection refused'* ||
    "$reason" == *'connection timed out'* ||
    "$reason" == *'timed out'* ||
    "$reason" == *'no route to host'* ||
    "$reason" == *'network is unreachable'* ||
    "$reason" == *'name or service not known'* ||
    "$reason" == *'temporary failure in name resolution'* ]]
}

failure_is_transport_error() {
  local reason=${1,,}

  [[ "$reason" == *'unable to read from stream socket'* ||
    "$reason" == *'unable to write to stream socket'* ||
    "$reason" == *'unable to receive control message'* ||
    "$reason" == *'control socket has closed unexpectedly'* ||
    "$reason" == *'stream socket has closed unexpectedly'* ]]
}

classify_failure_kind() {
  local reason=$1

  if failure_has_no_transfer "$reason"; then
    printf 'INFRASTRUCTURE\n'
  elif failure_is_transport_error "$reason"; then
    printf 'TRANSPORT\n'
  else
    printf 'ENVIRONMENT\n'
  fi
}

protocol_failure_count_by_kind() {
  local protocol=$1
  local kind=$2

  [[ -n "$FAILURE_FILE" && -s "$FAILURE_FILE" ]] || {
    printf '0\n'
    return 0
  }
  awk -F '\t' -v protocol="$protocol" -v kind="$kind" \
    '$1 == protocol && $6 == kind {count++} END {print count+0}' \
    "$FAILURE_FILE"
}

protocol_transport_failure_directions() {
  local protocol=$1

  [[ -n "$FAILURE_FILE" && -s "$FAILURE_FILE" ]] || {
    printf '0\n'
    return 0
  }
  awk -F '\t' -v protocol="$protocol" '
    $1 == protocol && $6 == "TRANSPORT" &&
      ($2 == "A_TO_B" || $2 == "B_TO_A") {failed[$2]=1}
    END {print failed["A_TO_B"]+failed["B_TO_A"]}
  ' "$FAILURE_FILE"
}

protocol_evidence_state() {
  local protocol=$1

  if protocol_is_evaluable "$protocol"; then
    printf 'EVALUABLE\n'
  elif (( $(protocol_count "$protocol") == 0 &&
    $(protocol_transport_failure_directions "$protocol") == 2 )); then
    printf 'TRANSPORT_FAILED\n'
  else
    printf 'INSUFFICIENT\n'
  fi
}

benchmark_server_became_unavailable() {
  local protocol direction percent status origin kind reason
  local tcp_connection_failure=false
  local udp_connection_failure=false

  [[ -n "$RESULT_FILE" && -s "$RESULT_FILE" &&
    -n "$FAILURE_FILE" && -s "$FAILURE_FILE" ]] || return 1
  while IFS=$'\t' read -r protocol direction percent status origin kind reason; do
    [[ "$kind" == 'INFRASTRUCTURE' ]] || continue
    case "$protocol" in
      TCP) tcp_connection_failure=true ;;
      UDP) udp_connection_failure=true ;;
    esac
  done <"$FAILURE_FILE"
  [[ "$tcp_connection_failure" == true && "$udp_connection_failure" == true ]]
}

account_failed_test() {
  local reserve=$1
  local json_file=$2
  local reason=$3
  local bytes

  release_budget_reservation "$reserve"
  bytes=$(failure_bytes_from_json "$json_file")
  if (( bytes > 0 )); then
    (( TRAFFIC_ACTUAL_BYTES += bytes ))
    (( TRAFFIC_ACCOUNTED_BYTES += bytes ))
  elif ! failure_has_no_transfer "$reason"; then
    (( TRAFFIC_ACCOUNTED_BYTES += reserve ))
  fi
}

append_label() {
  local label=$1
  [[ ",$LABELS," == *",$label,"* ]] || LABELS=${LABELS:+$LABELS,}$label
}

display_direction() {
  case "$1" in
    A_TO_B) printf 'CLIENT->SERVER' ;;
    B_TO_A) printf 'SERVER->CLIENT' ;;
    *) printf '%s' "$1" ;;
  esac
}

record_failure() {
  local protocol=$1
  local direction=${2:-UNKNOWN}
  local percent=${3:-0}
  local status=${4:-1}
  local reason=${5:-'iperf3 execution failed'}
  local origin=${6:-process}
  local kind

  kind=$(classify_failure_kind "$reason")

  (( TEST_FAILURES += 1 ))
  if [[ "$protocol" == 'TCP' ]]; then
    (( TCP_FAILURES += 1 ))
  else
    (( UDP_FAILURES += 1 ))
  fi
  if [[ -n "$FAILURE_FILE" ]]; then
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$protocol" "$direction" \
      "$percent" "$status" "$origin" "$kind" "$reason" >>"$FAILURE_FILE"
  fi
}

run_controlled_test() {
  local protocol=$1
  local direction=$2
  local percent=$3
  local streams=$4
  local output_file=${5:-$RESULT_FILE}
  local sample_kind=${6:-primary}
  local rate_mbps
  local per_stream_bps
  local total_offered_bps
  local achieved_bps
  local reserve
  local json_file
  local ping_file
  local status
  local before_total
  local before_idle
  local after_total
  local after_idle
  local local_cpu
  local remote_cpu
  local current_load_average
  local achieved
  local ratio
  local retrans=0
  local loss=0
  local jitter=0
  local bytes
  local load_rtt=''
  local load_increase=0
  local error
  local json_valid=false
  local failure_origin=process
  local -a command=(iperf3 -c "$PEER" -p "$PORT" --connect-timeout 5000 -J -t "$DURATION")

  per_stream_bps=$(rate_bps_for_percent "$percent")
  total_offered_bps=$(awk -v bps="$per_stream_bps" -v streams="$streams" \
    'BEGIN { printf "%.0f", bps * streams }')
  rate_mbps=$(awk -v bps="$per_stream_bps" -v streams="$streams" \
    'BEGIN { printf "%.3f", bps * streams / 1000000 }')
  reserve=$(planned_bytes_from_bps "$per_stream_bps" "$streams" "$DURATION")
  reserve_budget "$reserve" || return "$TEST_RESULT_BUDGET_DENIED"
  json_file="$TEMP_DIR/${protocol,,}-${direction,,}-${percent}-${streams}-${sample_kind}.json"
  ping_file="$TEMP_DIR/${protocol,,}-${direction,,}-${percent}-${streams}-${sample_kind}.ping"
  command+=(-b "$per_stream_bps" -P "$streams")
  [[ "$protocol" == 'UDP' ]] && command+=(-u)
  [[ "$direction" == 'B_TO_A' ]] && command+=(-R)

  printf '  %-3s %-14s %5s%%  %7s Mbps  P=%s ... ' \
    "$protocol" "$(display_direction "$direction")" "$percent" "$rate_mbps" "$streams"
  read -r before_total before_idle < <(read_cpu_sample)
  LC_ALL=C ping -n -i 0.2 -w "$((DURATION + 1))" "$PEER" \
    >"$ping_file" 2>&1 &
  ACTIVE_PING_PID=$!
  set +e
  LC_ALL=C timeout --foreground --kill-after=3 $((DURATION + 15)) \
    "${command[@]}" >"$json_file" 2>"$json_file.stderr" &
  ACTIVE_IPERF_PID=$!
  wait "$ACTIVE_IPERF_PID"
  status=$?
  ACTIVE_IPERF_PID=''
  wait "$ACTIVE_PING_PID" 2>/dev/null
  ACTIVE_PING_PID=''
  set -e
  read -r after_total after_idle < <(read_cpu_sample)
  local_cpu=$(cpu_between "$before_total" "$before_idle" "$after_total" "$after_idle")

  if jq -e . "$json_file" >/dev/null 2>&1; then
    json_valid=true
  fi
  if [[ "$json_valid" == true ]]; then
    error=$(jq -r '.error // empty' "$json_file")
  else
    error=''
  fi
  if (( status != 0 )) || [[ "$json_valid" == false || -n "$error" ]]; then
    if [[ "$json_valid" == true && -n "$error" ]]; then
      failure_origin=iperf3
    elif (( status == 0 )); then
      failure_origin=result-validation
    fi
    error=$(extract_failure_reason "$json_file" "$status")
    printf 'FAILED: %s\n' "$error"
    account_failed_test "$reserve" "$json_file" "$error"
    record_failure "$protocol" "$direction" "$percent" "$status" "$error" \
      "$failure_origin"
    sleep "$COOLDOWN"
    return "$TEST_RESULT_FAILED"
  fi

  if [[ "$protocol" == 'TCP' ]]; then
    achieved_bps=$(jq -r '.end.sum_received.bits_per_second // .end.sum_sent.bits_per_second // 0' "$json_file")
    retrans=$(jq -r '(.end.sum_sent.retransmits // 0) | if type == "number" and . >= 0 then floor else 0 end' "$json_file")
    bytes=$(jq -r '.end.sum_received.bytes // .end.sum_sent.bytes // 0' "$json_file")
  else
    achieved_bps=$(jq -r '.end.sum_received.bits_per_second // .end.sum.bits_per_second // 0' "$json_file")
    loss=$(jq -r '.end.sum_received.lost_percent // .end.sum.lost_percent // 100' "$json_file")
    jitter=$(jq -r '.end.sum_received.jitter_ms // .end.sum.jitter_ms // 0' "$json_file")
    bytes=$(jq -r '.end.sum_received.bytes // .end.sum.bytes // 0' "$json_file")
  fi
  achieved=$(awk -v value="$achieved_bps" 'BEGIN { printf "%.3f", value / 1000000 }')
  ratio=$(awk -v achieved_bps="$achieved_bps" -v offered_bps="$total_offered_bps" '
    BEGIN { if (offered_bps <= 0) print 0; else printf "%.4f", achieved_bps / offered_bps }')
  remote_cpu=$(jq -r '.end.cpu_utilization_percent.remote_total // 0' "$json_file")
  current_load_average=$(awk '{print $1}' /proc/loadavg)
  MAX_LOAD_AVERAGE=$(float_max "$MAX_LOAD_AVERAGE" "$current_load_average")
  parse_ping_file "$ping_file"
  if [[ ! "$PING_AVG" =~ ^[0-9]+([.][0-9]+)?$ ]]; then
    PING_AVG=''
  fi
  load_rtt=$PING_AVG
  if [[ -n "$load_rtt" && -n "$IDLE_RTT" ]]; then
    load_increase=$(awk -v loaded_rtt="$load_rtt" -v idle="$IDLE_RTT" \
      'BEGIN { value=loaded_rtt-idle; printf "%.3f", (value > 0 ? value : 0) }')
  fi
  MAX_LOAD_INCREASE=$(float_max "$MAX_LOAD_INCREASE" "$load_increase")
  MAX_CPU=$(float_max "$MAX_CPU" "$(float_max "$local_cpu" "$remote_cpu")")
  if awk -v cpu="$local_cpu" -v remote="$remote_cpu" \
    'BEGIN { exit !(cpu >= 90 || remote >= 90) }'; then
    CPU_LIMITED=true
  fi
  bytes=${bytes%.*}
  is_uint "$bytes" || bytes=0
  release_budget_reservation "$reserve"
  (( TRAFFIC_ACTUAL_BYTES += bytes ))
  (( TRAFFIC_ACCOUNTED_BYTES += bytes ))
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
    "$protocol" "$direction" "$percent" "$streams" "$rate_mbps" \
    "$achieved" "$ratio" "$retrans" "$loss" "$jitter" \
    "$load_increase" "$bytes" >>"$output_file"
  if [[ "$protocol" == 'TCP' ]]; then
    printf '%s Mbps, retrans=%s, RTT +%sms\n' "$achieved" "$retrans" "$load_increase"
  else
    printf '%s Mbps, loss=%s%%, jitter=%sms, RTT +%sms\n' \
      "$achieved" "$loss" "$jitter" "$load_increase"
  fi
  sleep "$COOLDOWN"
  return 0
}

protocol_count() {
  awk -F '\t' -v protocol="$1" '$1 == protocol {count++} END {print count+0}' "$RESULT_FILE"
}

protocol_is_evaluable() {
  awk -F '\t' -v protocol="$1" '
    $1 == protocol && $2 == "A_TO_B" {forward=1}
    $1 == protocol && $2 == "B_TO_A" {reverse=1}
    END {exit !(forward && reverse)}
  ' "$RESULT_FILE"
}

tcp_is_severe() {
  awk -F '\t' '$1 == "TCP" {
    count++; if ($7 < min || count == 1) min=$7;
    if ($11 > max_rtt) max_rtt=$11;
    retrans+=$8; bytes+=$12;
  } END {
    density=(bytes > 0 ? retrans*100000000/bytes : 0);
    exit !(count >= 2 && (min < 0.50 || max_rtt >= 150 || density >= 1000));
  }' "$RESULT_FILE"
}

udp_is_severe() {
  awk -F '\t' '$1 == "UDP" {
    count++; if ($7 < min || count == 1) min=$7;
    if ($9 > max_loss) max_loss=$9;
    if ($10 > max_jitter) max_jitter=$10;
    if ($11 > max_rtt) max_rtt=$11;
  } END {
    exit !(count >= 2 && (min < 0.70 || max_loss >= 2 ||
      max_jitter >= 30 || max_rtt >= 120));
  }' "$RESULT_FILE"
}

tcp_is_healthy() {
  awk -F '\t' '$1 == "TCP" {
    count++; if ($7 < min || count == 1) min=$7;
    if ($11 > max_rtt) max_rtt=$11;
    retrans+=$8; bytes+=$12;
  } END {
    density=(bytes > 0 ? retrans*100000000/bytes : 9999);
    exit !(count >= 4 && min >= 0.85 && max_rtt <= 50 && density <= 100);
  }' "$RESULT_FILE"
}

udp_is_healthy() {
  awk -F '\t' '$1 == "UDP" {
    count++; if ($7 < min || count == 1) min=$7;
    if ($9 > max_loss) max_loss=$9;
    if ($10 > max_jitter) max_jitter=$10;
    if ($11 > max_rtt) max_rtt=$11;
  } END {
    exit !(count >= 4 && min >= 0.85 && max_loss <= 0.20 &&
      max_jitter <= 10 && max_rtt <= 50);
  }' "$RESULT_FILE"
}

sample_is_severe() {
  local file=$1
  local protocol=$2
  local direction=$3
  local percent=$4
  local streams=$5

  awk -F '\t' -v protocol="$protocol" -v direction="$direction" \
    -v percent="$percent" -v streams="$streams" \
    -v min_bytes="$TCP_CONFIRM_MIN_SAMPLE_BYTES" \
    -v min_retrans="$TCP_CONFIRM_MIN_RETRANSMISSIONS" \
    -v min_density="$TCP_CONFIRM_MIN_DENSITY" '
    $1 == protocol && $2 == direction && $3 == percent && $4 == streams {
      found=1; ratio=$7; retrans=$8; loss=$9; jitter=$10; load=$11; bytes=$12
    }
    END {
      if (!found) exit 1;
      if (protocol == "TCP") {
        density=(bytes > 0 ? retrans*100000000/bytes : 0);
        density_severe=(bytes >= min_bytes && density >= 1000);
        retrans_severe=(bytes >= min_bytes && retrans >= min_retrans &&
          density >= min_density);
        exit !(ratio < .50 || load >= 150 || density_severe || retrans_severe);
      }
      exit !(ratio < .70 || loss >= 2 || jitter >= 30 || load >= 120);
    }
  ' "$file"
}

sample_confirmation_pending() {
  local protocol=$1
  local direction=$2
  local percent=$3
  local streams=$4

  awk -F '\t' -v protocol="$protocol" -v direction="$direction" \
    -v percent="$percent" -v streams="$streams" '
    $1 == protocol && $2 == direction && $3 == percent && $4 == streams && $13 == "" {
      found=1
    }
    END { exit !found }
  ' "$RESULT_FILE"
}

attach_confirmation() {
  local protocol=$1
  local direction=$2
  local percent=$3
  local streams=$4
  local outcome=$5
  local confirmation_file=${6:-}
  local _c_protocol='' _c_direction='' _c_percent='' _c_streams=''
  local _c_offered='' c_achieved='' c_ratio='' c_retrans=''
  local c_loss='' c_jitter='' c_load='' c_bytes=''
  local updated_file="$TEMP_DIR/results-confirmed.tsv"

  if [[ -n "$confirmation_file" && -s "$confirmation_file" ]]; then
    IFS=$'\t' read -r _c_protocol _c_direction _c_percent _c_streams _c_offered \
      c_achieved c_ratio c_retrans c_loss c_jitter c_load c_bytes \
      <"$confirmation_file"
  fi
  awk -F '\t' -v OFS='\t' -v protocol="$protocol" -v direction="$direction" \
    -v percent="$percent" -v streams="$streams" -v outcome="$outcome" \
    -v c_achieved="$c_achieved" -v c_ratio="$c_ratio" \
    -v c_retrans="$c_retrans" -v c_loss="$c_loss" -v c_jitter="$c_jitter" \
    -v c_load="$c_load" -v c_bytes="$c_bytes" '
    $1 == protocol && $2 == direction && $3 == percent && $4 == streams && $13 == "" {
      for (column=6; column<=12; column++) original[column]=$column;
      $13=outcome;
      for (column=6; column<=12; column++) $column=original[column];
      $14=original[6]; $15=original[7]; $16=original[8]; $17=original[9];
      $18=original[10]; $19=original[11]; $20=original[12];
      $21=c_achieved; $22=c_ratio; $23=c_retrans; $24=c_loss;
      $25=c_jitter; $26=c_load; $27=c_bytes;
      if (outcome == "TRANSIENT") {
        $6=c_achieved; $7=c_ratio; $8=c_retrans; $9=c_loss;
        $10=c_jitter; $11=c_load; $12=c_bytes;
      }
    }
    {print}
  ' "$RESULT_FILE" >"$updated_file"
  mv -- "$updated_file" "$RESULT_FILE"
}

confirm_severe_sample() {
  local protocol=$1
  local direction=$2
  local percent=$3
  local streams=$4
  local confirmation_file
  local confirmation_status

  sample_confirmation_pending "$protocol" "$direction" "$percent" "$streams" ||
    return 0
  sample_is_severe "$RESULT_FILE" "$protocol" "$direction" "$percent" "$streams" ||
    return 0
  confirmation_file="$TEMP_DIR/confirmation-${protocol,,}-${direction,,}-${percent}-${streams}.tsv"
  : >"$confirmation_file"
  printf '  Confirmation: repeating %s %s %s%% once.\n' \
    "$protocol" "$(display_direction "$direction")" "$percent"
  if run_controlled_test "$protocol" "$direction" "$percent" "$streams" \
    "$confirmation_file" confirmation; then
    confirmation_status=$TEST_RESULT_OK
  else
    confirmation_status=$?
  fi
  if (( confirmation_status == TEST_RESULT_BUDGET_DENIED )); then
    attach_confirmation "$protocol" "$direction" "$percent" "$streams" \
      UNCONFIRMED
    append_label 'SEVERE-UNCONFIRMED'
    printf '  Confirmation skipped: traffic budget has insufficient headroom.\n'
    return 0
  fi
  if (( confirmation_status != TEST_RESULT_OK )); then
    attach_confirmation "$protocol" "$direction" "$percent" "$streams" \
      UNCONFIRMED
    append_label 'SEVERE-UNCONFIRMED'
    printf '  Confirmation unavailable: primary severe evidence remains valid.\n'
    return 0
  fi
  if sample_is_severe "$confirmation_file" "$protocol" "$direction" \
    "$percent" "$streams"; then
    attach_confirmation "$protocol" "$direction" "$percent" "$streams" \
      PERSISTENT "$confirmation_file"
    append_label 'PERSISTENT-DEGRADATION'
    printf '  Confirmation result: PERSISTENT severe degradation.\n'
  else
    attach_confirmation "$protocol" "$direction" "$percent" "$streams" \
      TRANSIENT "$confirmation_file"
    append_label 'TRANSIENT-ANOMALY'
    printf '  Confirmation result: TRANSIENT one-stage anomaly.\n'
  fi
}

run_direction_pair() {
  local protocol=$1
  local percent=$2
  local streams=${3:-1}
  local forward_result=0
  local reverse_result=0

  if run_controlled_test "$protocol" 'A_TO_B' "$percent" "$streams"; then
    forward_result=$TEST_RESULT_OK
    confirm_severe_sample "$protocol" 'A_TO_B' "$percent" "$streams"
  else
    forward_result=$?
  fi
  if (( forward_result == TEST_RESULT_BUDGET_DENIED )); then
    return "$TEST_RESULT_BUDGET_DENIED"
  fi
  if run_controlled_test "$protocol" 'B_TO_A' "$percent" "$streams"; then
    reverse_result=$TEST_RESULT_OK
    confirm_severe_sample "$protocol" 'B_TO_A' "$percent" "$streams"
  else
    reverse_result=$?
  fi
  (( reverse_result != TEST_RESULT_BUDGET_DENIED )) ||
    return "$TEST_RESULT_BUDGET_DENIED"
  if (( forward_result != TEST_RESULT_OK || reverse_result != TEST_RESULT_OK )); then
    return "$TEST_RESULT_FAILED"
  fi
  return "$TEST_RESULT_OK"
}

should_try_two_streams() {
  [[ "$CPU_LIMITED" == false ]] || return 1
  awk -F '\t' '$1 == "TCP" && $4 == 1 {
    count++; ratio+=$7
  } END { exit !(count >= 2 && ratio/count < 0.75) }' "$RESULT_FILE"
}

run_adaptive_matrix() {
  local percent
  local pair_result
  local tcp_stopped=false
  local udp_stopped=false
  local tcp_healthy=false
  local udp_healthy=false
  local tcp_execution_failed=false
  local udp_execution_failed=false
  local budget_denied=false
  local -a levels=(5 10 20)

  TCP_ADAPTIVE_STOP=false
  UDP_ADAPTIVE_STOP=false
  TCP_STOP_STAGE=0
  UDP_STOP_STAGE=0
  TCP_HIGHEST_STAGE=0
  UDP_HIGHEST_STAGE=0

  if [[ "$DEEP" == true ]]; then
    levels=(5 10 20 35)
  fi
  printf '\nControlled tests (%s, hard ceiling %s%%, budget %s MB)\n' \
    "$([[ "$DEEP" == true ]] && printf 'DEEP' || printf 'LOW-IMPACT')" \
    "$MAX_PERCENT" "$BUDGET_MB"
  printf '%s\n' '----------------------------------------------------------------'
  for percent in "${levels[@]}"; do
    (( percent <= MAX_PERCENT )) || break
    if [[ "$tcp_stopped" == false &&
      ( "$tcp_healthy" == false || "$DEEP" == true ) ]]; then
      if run_direction_pair 'TCP' "$percent"; then
        pair_result=$TEST_RESULT_OK
      else
        pair_result=$?
      fi
      if (( pair_result == TEST_RESULT_BUDGET_DENIED )); then
        budget_denied=true
      elif (( pair_result == TEST_RESULT_FAILED )); then
        tcp_stopped=true
        tcp_execution_failed=true
        if (( percent < MAX_PERCENT )); then
          TCP_ADAPTIVE_STOP=true
          TCP_STOP_STAGE=$percent
        fi
      elif tcp_is_severe; then
        tcp_stopped=true
        append_label 'TCP-DEGRADED'
        if (( percent < MAX_PERCENT )); then
          TCP_ADAPTIVE_STOP=true
          TCP_STOP_STAGE=$percent
        fi
      elif tcp_is_healthy; then
        tcp_healthy=true
        if [[ "$DEEP" == false ]] && (( percent < MAX_PERCENT )); then
          TCP_ADAPTIVE_STOP=true
          TCP_STOP_STAGE=$percent
        fi
      fi
    fi
    [[ "$budget_denied" == false ]] || break
    if [[ "$udp_stopped" == false &&
      ( "$udp_healthy" == false || "$DEEP" == true ) ]]; then
      if run_direction_pair 'UDP' "$percent"; then
        pair_result=$TEST_RESULT_OK
      else
        pair_result=$?
      fi
      if (( pair_result == TEST_RESULT_BUDGET_DENIED )); then
        budget_denied=true
      elif (( pair_result == TEST_RESULT_FAILED )); then
        udp_stopped=true
        udp_execution_failed=true
        if (( percent < MAX_PERCENT )); then
          UDP_ADAPTIVE_STOP=true
          UDP_STOP_STAGE=$percent
        fi
      elif udp_is_severe; then
        udp_stopped=true
        append_label 'UDP-DEGRADED'
        if (( percent < MAX_PERCENT )); then
          UDP_ADAPTIVE_STOP=true
          UDP_STOP_STAGE=$percent
        fi
      elif udp_is_healthy; then
        udp_healthy=true
        if [[ "$DEEP" == false ]] && (( percent < MAX_PERCENT )); then
          UDP_ADAPTIVE_STOP=true
          UDP_STOP_STAGE=$percent
        fi
      fi
    fi
    [[ "$budget_denied" == false ]] || break

    if (( percent == 5 )) && ! protocol_is_evaluable TCP &&
      ! protocol_is_evaluable UDP; then
      printf '  Active benchmark stopped: no valid bidirectional 5%% samples.\n'
      break
    fi

    if [[ "$DEEP" == false && "$tcp_healthy" == true &&
      "$udp_healthy" == true ]]; then
      EARLY_STOP=true
      printf '  Early Stop: %s%% data is sufficient for high-confidence classification.\n' \
        "$percent"
      break
    fi
    if [[
      ( "$tcp_healthy" == true || "$tcp_stopped" == true ) &&
      ( "$udp_healthy" == true || "$udp_stopped" == true ) &&
      ( "$tcp_execution_failed" == true || "$udp_execution_failed" == true )
    ]]; then
      EARLY_STOP=true
      printf '  Early Stop: execution failure prevents further useful escalation.\n'
      break
    fi
    if [[ "$DEEP" == false &&
      ( "$tcp_healthy" == true || "$tcp_stopped" == true ) &&
      ( "$udp_healthy" == true || "$udp_stopped" == true ) ]]; then
      EARLY_STOP=true
      printf '  Early Stop: available data resolves both protocol classifications.\n'
      break
    fi
    if [[ "$udp_stopped" == true ]]; then
      printf '  UDP escalation stopped: degradation threshold reached.\n'
    fi
  done

  if [[ "$tcp_execution_failed" == false ]] && protocol_is_evaluable TCP &&
    should_try_two_streams; then
    printf '  Diagnostic: one bounded 2-stream TCP confirmation.\n'
    run_controlled_test 'TCP' 'A_TO_B' 10 2 || true
  fi
  TCP_HIGHEST_STAGE=$(awk -F '\t' '$1 == "TCP" && $3 > max {max=$3}
    END {print max+0}' "$RESULT_FILE")
  UDP_HIGHEST_STAGE=$(awk -F '\t' '$1 == "UDP" && $3 > max {max=$3}
    END {print max+0}' "$RESULT_FILE")
}

calculate_tcp_retransmission_metrics() {
  awk -F '\t' \
    -v min_bytes="$TCP_RETRANS_MIN_DIRECTION_BYTES" \
    -v noise_floor="$TCP_RETRANS_NOISE_FLOOR" \
    -v noise_max_penalty="$TCP_RETRANS_NOISE_MAX_PENALTY" \
    -v penalty_per_doubling="$TCP_RETRANS_PENALTY_PER_DOUBLING" \
    -v max_penalty="$TCP_RETRANS_MAX_PENALTY" '
    $1 == "TCP" {
      retrans[$2]+=$8;
      bytes[$2]+=$12;
    }
    function density(direction, effective_bytes) {
      if (retrans[direction] <= 0) return 0;
      effective_bytes=bytes[direction];
      if (effective_bytes < min_bytes) effective_bytes=min_bytes;
      return retrans[direction]*100000000/effective_bytes;
    }
    END {
      forward=density("A_TO_B");
      reverse=density("B_TO_A");
      worst_density=(forward > reverse ? forward : reverse);
      if (forward > reverse) worst_direction="A_TO_B";
      else if (reverse > forward) worst_direction="B_TO_A";
      else if (worst_density > 0) worst_direction="BOTH";
      else worst_direction="NONE";

      # Noise-scale evidence is worth at most two points. Above that floor,
      # each density doubling adds a fixed penalty, preserving high-severity
      # separation without letting one retransmission dominate a tiny sample.
      if (worst_density <= noise_floor)
        penalty=noise_max_penalty*worst_density/noise_floor;
      else
        penalty=noise_max_penalty+penalty_per_doubling*log(worst_density/noise_floor)/log(2);
      if (penalty > max_penalty) penalty=max_penalty;
      printf "%.2f\t%.2f\t%s\t%.2f\t%.0f\t%.0f\t%.0f\t%.0f\n",
        forward, reverse, worst_direction, penalty,
        bytes["A_TO_B"]+0, bytes["B_TO_A"]+0,
        retrans["A_TO_B"]+0, retrans["B_TO_A"]+0;
    }' "$RESULT_FILE"
}

calculate_protocol_score() {
  local protocol=$1
  local failures=$2
  local tcp_retrans_penalty=${3:-}
  local tcp_retrans_metrics

  if [[ "$protocol" == 'TCP' && -z "$tcp_retrans_penalty" ]]; then
    tcp_retrans_metrics=$(calculate_tcp_retransmission_metrics)
    IFS=$'\t' read -r _ _ _ tcp_retrans_penalty _ <<<"$tcp_retrans_metrics"
  fi
  awk -F '\t' -v protocol="$protocol" -v failures="$failures" \
    -v tcp_retrans_penalty="${tcp_retrans_penalty:-0}" '
    function min(a,b) { return a < b ? a : b }
    $1 == protocol {
      count++; ratio+=$7; load_sum+=$11;
      if ($11 > max_load) max_load=$11;
      if ($2 == "A_TO_B") { a_rate+=$6; a_count++ }
      else { b_rate+=$6; b_count++ }
      if (protocol != "TCP") {
        loss+=$9; if ($9 > max_loss) max_loss=$9; jitter+=$10
      }
    }
    END {
      if (count == 0) { print 0; exit }
      avg_ratio=ratio/count;
      ratio_penalty=(avg_ratio < .95 ? min(35, (.95-avg_ratio)*75) : 0);
      load_penalty=(max_load > 15 ? min(22, (max_load-15)/3) : 0);
      asymmetry=1;
      if (a_count && b_count) {
        a=a_rate/a_count; b=b_rate/b_count;
        if (a > 0 && b > 0) asymmetry=(a < b ? a/b : b/a);
      }
      asym_penalty=(asymmetry < .75 ? min(15, (.75-asymmetry)*35) : 0);
      if (protocol == "TCP") {
        quality_penalty=tcp_retrans_penalty;
      } else {
        avg_loss=loss/count; avg_jitter=jitter/count;
        quality_penalty=min(40, avg_loss*12)+min(20, max_loss*4)+(avg_jitter > 2 ? min(15, (avg_jitter-2)/2) : 0);
      }
      score=100-ratio_penalty-load_penalty-asym_penalty-quality_penalty-failures*10;
      if (score < 0) score=0; if (score > 100) score=100;
      printf "%.0f", score;
    }' "$RESULT_FILE"
}

detect_asymmetry() {
  local evidence

  ASYMMETRY_REASON=''
  evidence=$(awk -F '\t' \
    -v throughput_ratio="$ASYMMETRY_THROUGHPUT_RATIO" \
    -v udp_severe_delta="$ASYMMETRY_UDP_SEVERE_DELTA" \
    -v udp_persistent_delta="$ASYMMETRY_UDP_PERSISTENT_DELTA" \
    -v tcp_severe_retrans="$ASYMMETRY_TCP_SEVERE_RETRANS" \
    -v tcp_persistent_retrans="$ASYMMETRY_TCP_PERSISTENT_RETRANS" \
    -v tcp_retrans_ratio="$ASYMMETRY_TCP_RETRANS_RATIO" \
    -v tcp_density_min="$ASYMMETRY_TCP_DENSITY" \
    -v load_delta_min="$ASYMMETRY_LOAD_RTT_DELTA" \
    -v load_high_min="$ASYMMETRY_LOAD_RTT_HIGH" '
    function abs(value) { return value < 0 ? -value : value }
    function max(a, b) { return a > b ? a : b }
    function min(a, b) { return a < b ? a : b }
    {
      protocol=$1; direction=$2; stage=$3 SUBSEP $4;
      rate_sum[protocol, direction]+=$6;
      rate_count[protocol, direction]++;
      load_sum[direction]+=$11;
      load_count[direction]++;
      if (protocol == "TCP") {
        tcp_retrans[direction]+=$8;
        tcp_bytes[direction]+=$12;
        tcp_stage[stage]=1;
        tcp_stage_retrans[stage, direction]=$8;
        tcp_stage_seen[stage, direction]=1;
      } else if (protocol == "UDP") {
        udp_loss_sum[direction]+=$9;
        udp_loss_count[direction]++;
        udp_stage[stage]=1;
        udp_stage_loss[stage, direction]=$9;
        udp_stage_seen[stage, direction]=1;
      }
    }
    END {
      forward="A_TO_B"; reverse="B_TO_A";

      if (udp_loss_count[forward] && udp_loss_count[reverse]) {
        forward_loss=udp_loss_sum[forward]/udp_loss_count[forward];
        reverse_loss=udp_loss_sum[reverse]/udp_loss_count[reverse];
        loss_high=max(forward_loss, reverse_loss);
        loss_low=min(forward_loss, reverse_loss);
        loss_delta=abs(forward_loss-reverse_loss);
        for (stage in udp_stage) {
          if (udp_stage_seen[stage, forward] && udp_stage_seen[stage, reverse]) {
            stage_delta=udp_stage_loss[stage, forward]-udp_stage_loss[stage, reverse];
            if (abs(stage_delta) >= udp_persistent_delta &&
              max(udp_stage_loss[stage, forward], udp_stage_loss[stage, reverse]) >= udp_persistent_delta) {
              if (stage_delta > 0) forward_loss_worse++;
              else reverse_loss_worse++;
            }
          }
        }
        severe_loss=(loss_delta >= udp_severe_delta && loss_high >= udp_severe_delta &&
          (loss_low <= .5 || loss_high >= loss_low*1.75));
        persistent_loss=(loss_delta >= udp_persistent_delta &&
          loss_high >= udp_persistent_delta &&
          (loss_low <= .1 || loss_high >= loss_low*2) &&
          (forward_loss_worse >= 2 || reverse_loss_worse >= 2));
        if (severe_loss || persistent_loss) {
          worse=(forward_loss > reverse_loss ? "CLIENT->SERVER" : "SERVER->CLIENT");
          printf "UDP loss is materially worse on %s (CLIENT->SERVER %.2f%% vs SERVER->CLIENT %.2f%%).", worse, forward_loss, reverse_loss;
          exit;
        }
      }

      forward_retrans=tcp_retrans[forward]+0;
      reverse_retrans=tcp_retrans[reverse]+0;
      forward_density=(tcp_bytes[forward] > 0 ? forward_retrans*100000000/tcp_bytes[forward] : 0);
      reverse_density=(tcp_bytes[reverse] > 0 ? reverse_retrans*100000000/tcp_bytes[reverse] : 0);
      retrans_high=max(forward_retrans, reverse_retrans);
      retrans_low=min(forward_retrans, reverse_retrans);
      retrans_delta=abs(forward_retrans-reverse_retrans);
      density_high=max(forward_density, reverse_density);
      for (stage in tcp_stage) {
        if (tcp_stage_seen[stage, forward] && tcp_stage_seen[stage, reverse]) {
          stage_delta=tcp_stage_retrans[stage, forward]-tcp_stage_retrans[stage, reverse];
          if (abs(stage_delta) >= 10) {
            if (stage_delta > 0) forward_retrans_worse++;
            else reverse_retrans_worse++;
          }
        }
      }
      severe_retrans=(retrans_high >= tcp_severe_retrans &&
        retrans_delta >= tcp_severe_retrans && density_high >= tcp_density_min &&
        (retrans_low <= 5 || retrans_high >= retrans_low*tcp_retrans_ratio));
      persistent_retrans=(retrans_high >= tcp_persistent_retrans &&
        retrans_delta >= tcp_persistent_retrans && density_high >= tcp_density_min &&
        (retrans_low <= 5 || retrans_high >= retrans_low*tcp_retrans_ratio) &&
        (forward_retrans_worse >= 2 || reverse_retrans_worse >= 2));
      if (severe_retrans || persistent_retrans) {
        worse=(forward_retrans > reverse_retrans ? "CLIENT->SERVER" : "SERVER->CLIENT");
        printf "%s TCP path shows substantially more retransmissions (CLIENT->SERVER %.0f vs SERVER->CLIENT %.0f).", worse, forward_retrans, reverse_retrans;
        exit;
      }

      if (load_count[forward] >= 2 && load_count[reverse] >= 2) {
        forward_load=load_sum[forward]/load_count[forward];
        reverse_load=load_sum[reverse]/load_count[reverse];
        load_high=max(forward_load, reverse_load);
        load_low=min(forward_load, reverse_load);
        if (abs(forward_load-reverse_load) >= load_delta_min &&
          load_high >= load_high_min &&
          (load_low <= 10 || load_high >= load_low*2)) {
          worse=(forward_load > reverse_load ? "CLIENT->SERVER" : "SERVER->CLIENT");
          printf "load RTT is materially worse on %s (CLIENT->SERVER +%.1f ms vs SERVER->CLIENT +%.1f ms).", worse, forward_load, reverse_load;
          exit;
        }
      }

      for (protocol_index=1; protocol_index<=2; protocol_index++) {
        protocol=(protocol_index == 1 ? "TCP" : "UDP");
        if (rate_count[protocol, forward] && rate_count[protocol, reverse]) {
          forward_rate=rate_sum[protocol, forward]/rate_count[protocol, forward];
          reverse_rate=rate_sum[protocol, reverse]/rate_count[protocol, reverse];
          if (forward_rate > 0 && reverse_rate > 0) {
            rate_ratio=(forward_rate < reverse_rate ? forward_rate/reverse_rate : reverse_rate/forward_rate);
            if (rate_ratio < throughput_ratio) {
              worse=(forward_rate < reverse_rate ? "CLIENT->SERVER" : "SERVER->CLIENT");
              printf "%s achieved throughput is materially lower on %s (CLIENT->SERVER %.2f Mbps vs SERVER->CLIENT %.2f Mbps).", protocol, worse, forward_rate, reverse_rate;
              exit;
            }
          }
        }
      }
    }' "$RESULT_FILE")
  [[ -n "$evidence" ]] || return 1
  ASYMMETRY_REASON=$evidence
  return 0
}

choose_preferred_transport() {
  local tcp_degraded=false
  local udp_degraded=false

  [[ ",$LABELS," == *',TCP-DEGRADED,'* ]] && tcp_degraded=true
  [[ ",$LABELS," == *',UDP-DEGRADED,'* ]] && udp_degraded=true

  if (( TCP_SCORE < PREFERENCE_USABLE_SCORE &&
    UDP_SCORE < PREFERENCE_USABLE_SCORE )); then
    PREFERRED='FIX LINK'
    REASON='Both TCP and UDP are materially degraded; fix or replace the underlying path before choosing a transport.'
  elif (( TCP_SCORE >= PREFERENCE_USABLE_SCORE &&
    UDP_SCORE < PREFERENCE_USABLE_SCORE )); then
    PREFERRED='TCP'
    REASON='UDP is materially degraded while TCP remains the more usable transport.'
  elif (( UDP_SCORE >= PREFERENCE_USABLE_SCORE &&
    TCP_SCORE < PREFERENCE_USABLE_SCORE )); then
    PREFERRED='UDP'
    REASON='UDP quality is materially better than TCP on this path.'
  elif [[ "$udp_degraded" == true && "$tcp_degraded" == false ]]; then
    PREFERRED='TCP'
    REASON='UDP is materially degraded while TCP remains the more usable transport.'
  elif [[ "$tcp_degraded" == true && "$udp_degraded" == false ]]; then
    PREFERRED='UDP'
    REASON='UDP quality is materially better than TCP on this path.'
  elif (( TCP_SCORE >= UDP_SCORE + PREFERENCE_MATERIAL_MARGIN )); then
    PREFERRED='TCP'
    if [[ "$udp_degraded" == true ]]; then
      REASON='UDP is materially degraded while TCP remains the more usable transport.'
    else
      REASON='TCP quality is materially better than UDP on this path.'
    fi
  elif (( UDP_SCORE >= TCP_SCORE + PREFERENCE_MATERIAL_MARGIN )); then
    PREFERRED='UDP'
    REASON='UDP quality is materially better than TCP on this path.'
  else
    PREFERRED='EITHER'
    REASON='TCP and UDP are both healthy with no material quality advantage.'
  fi
}

partial_recommendation_confidence() {
  local protocol=$1
  local failures

  if [[ "$protocol" == 'TCP' ]]; then
    failures=$TCP_FAILURES
  else
    failures=$UDP_FAILURES
  fi
  if (( $(protocol_count "$protocol") >= 4 && failures == 0 )) &&
    [[ "$CPU_LIMITED" == false ]]; then
    printf 'HIGH\n'
  else
    printf 'MEDIUM\n'
  fi
}

calculate_results() {
  local sample_count
  local idle_penalty=0
  local load_average
  local cpu_count
  local tcp_transport_failures
  local udp_transport_failures

  TCP_EVALUABLE=false
  UDP_EVALUABLE=false
  protocol_is_evaluable TCP && TCP_EVALUABLE=true
  protocol_is_evaluable UDP && UDP_EVALUABLE=true
  TCP_EVIDENCE_STATE=$(protocol_evidence_state TCP)
  UDP_EVIDENCE_STATE=$(protocol_evidence_state UDP)
  LINK_HEALTH_AVAILABLE=false
  CONFIDENCE='NONE'
  RECOMMENDATION_CONFIDENCE='NONE'
  tcp_transport_failures=$(protocol_failure_count_by_kind TCP TRANSPORT)
  udp_transport_failures=$(protocol_failure_count_by_kind UDP TRANSPORT)
  if benchmark_server_became_unavailable; then
    RESULT_STATE='INFRASTRUCTURE_FAILURE'
    STATUS='INCOMPLETE'
    PREFERRED='INCONCLUSIVE'
    REASON='Benchmark server became unavailable during the test; protocol classification is invalid/incomplete.'
    append_label 'INFRASTRUCTURE-FAILURE'
    return 0
  fi
  if [[ "$TCP_EVALUABLE" == false && "$UDP_EVALUABLE" == false ]]; then
    RESULT_STATE='FAILED'
    STATUS='NO VALID DATA'
    if [[ "$TCP_EVIDENCE_STATE" == 'TRANSPORT_FAILED' &&
      "$UDP_EVIDENCE_STATE" == 'TRANSPORT_FAILED' ]]; then
      PREFERRED='FIX LINK'
      RECOMMENDATION_CONFIDENCE='MEDIUM'
      REASON='TCP and UDP both failed in both directions before producing valid samples; fix the underlying path before selecting a transport.'
      append_label 'TCP-TRANSPORT-FAILED'
      append_label 'UDP-TRANSPORT-FAILED'
    else
      PREFERRED='INCONCLUSIVE'
      REASON='Unable to complete controlled iperf3 tests; the available failures are insufficient for a transport recommendation.'
    fi
    append_label 'EXECUTION-FAILED'
    return 0
  fi

  IFS=$'\t' read -r TCP_RETRANS_DENSITY_A_TO_B \
    TCP_RETRANS_DENSITY_B_TO_A TCP_RETRANS_WORST_DIRECTION \
    TCP_RETRANS_PENALTY TCP_TRANSFERRED_BYTES_A_TO_B \
    TCP_TRANSFERRED_BYTES_B_TO_A TCP_RETRANSMISSIONS_A_TO_B \
    TCP_RETRANSMISSIONS_B_TO_A < <(calculate_tcp_retransmission_metrics)
  TCP_SCORE=0
  UDP_SCORE=0
  if [[ "$TCP_EVALUABLE" == true ]]; then
    TCP_SCORE=$(calculate_protocol_score 'TCP' "$tcp_transport_failures" \
      "$TCP_RETRANS_PENALTY")
  fi
  if [[ "$UDP_EVALUABLE" == true ]]; then
    UDP_SCORE=$(calculate_protocol_score 'UDP' "$udp_transport_failures")
  fi
  if [[ "$TCP_EVALUABLE" != "$UDP_EVALUABLE" ]]; then
    RESULT_STATE='PARTIAL'
    STATUS='INCOMPLETE'
    append_label 'PARTIAL-DATA'
    [[ "$CPU_LIMITED" == false ]] || append_label 'CPU-LIMITED'
    if [[ "$TCP_EVALUABLE" == true ]] && (( TCP_SCORE < 65 )); then
      append_label 'TCP-DEGRADED'
    fi
    if [[ "$UDP_EVALUABLE" == true ]] && (( UDP_SCORE < 65 )); then
      append_label 'UDP-DEGRADED'
    fi
    if [[ "$TCP_EVALUABLE" == true &&
      "$UDP_EVIDENCE_STATE" == 'TRANSPORT_FAILED' ]]; then
      PREFERRED='TCP'
      RECOMMENDATION_CONFIDENCE=$(partial_recommendation_confidence TCP)
      REASON='TCP produced valid bidirectional samples. UDP failed in both directions before producing a valid sample; TCP is therefore the preferred transport for this link.'
      append_label 'UDP-TRANSPORT-FAILED'
    elif [[ "$UDP_EVALUABLE" == true &&
      "$TCP_EVIDENCE_STATE" == 'TRANSPORT_FAILED' ]]; then
      PREFERRED='UDP'
      RECOMMENDATION_CONFIDENCE=$(partial_recommendation_confidence UDP)
      REASON='UDP produced valid bidirectional samples. TCP failed in both directions before producing a valid sample; UDP is therefore the preferred transport for this link.'
      append_label 'TCP-TRANSPORT-FAILED'
    else
      PREFERRED='INCONCLUSIVE'
      REASON='Only one protocol produced valid bidirectional samples; the other protocol has insufficient attributable evidence, so no transport recommendation was produced.'
    fi
    return 0
  fi
  RESULT_STATE='COMPLETE'
  LINK_HEALTH_AVAILABLE=true
  if [[ "$IDLE_BASELINE_AVAILABLE" == true ]]; then
    idle_penalty=$(awk -v loss="$IDLE_LOSS" -v variation="${IDLE_VARIATION:-0}" '
      BEGIN {
        penalty=loss*1.5;
        if (variation > 10) penalty+=(variation-10)/2;
        if (penalty > 20) penalty=20;
        printf "%.0f", penalty;
      }')
  fi
  LINK_HEALTH=$(awk -v tcp="$TCP_SCORE" -v udp="$UDP_SCORE" -v penalty="$idle_penalty" '
    BEGIN {
      score=tcp*.45+udp*.55-penalty;
      if (score < 0) score=0; if (score > 100) score=100;
      printf "%.0f", score;
    }')

  load_average=$(float_max "$MAX_LOAD_AVERAGE" "$(awk '{print $1}' /proc/loadavg)")
  MAX_LOAD_AVERAGE=$load_average
  cpu_count=$(getconf _NPROCESSORS_ONLN 2>/dev/null || printf '1')
  if awk -v average="$load_average" -v cpus="$cpu_count" \
    'BEGIN { exit !(average > cpus*1.5) }'; then
    CPU_LIMITED=true
  fi
  if [[ "$CPU_LIMITED" == true ]]; then
    append_label 'CPU-LIMITED'
  fi
  if awk -v value="$MAX_LOAD_INCREASE" 'BEGIN { exit !(value >= 80) }'; then
    append_label 'HIGH-LOAD-LATENCY'
  fi
  if detect_asymmetry; then
    append_label 'ASYMMETRIC'
  fi
  (( TCP_SCORE < 65 )) && append_label 'TCP-DEGRADED'
  (( UDP_SCORE < 65 )) && append_label 'UDP-DEGRADED'
  (( tcp_transport_failures == 0 )) || append_label 'TCP-TRANSPORT-ERROR'
  (( udp_transport_failures == 0 )) || append_label 'UDP-TRANSPORT-ERROR'

  sample_count=$(awk 'END {print NR+0}' "$RESULT_FILE")
  if (( sample_count >= 8 && TEST_FAILURES == 0 &&
    $(protocol_count TCP) >= 4 && $(protocol_count UDP) >= 4 )) &&
    [[ "$IDLE_BASELINE_AVAILABLE" == true && "$CPU_LIMITED" == false ]]; then
    CONFIDENCE='HIGH'
  elif (( sample_count >= 4 )); then
    CONFIDENCE='MEDIUM'
  else
    CONFIDENCE='LOW'
  fi
  if [[ "$BUDGET_LIMITED" == true || "$CPU_LIMITED" == true ]]; then
    [[ "$CONFIDENCE" == 'HIGH' ]] && CONFIDENCE='MEDIUM'
  fi
  [[ "$IDLE_BASELINE_AVAILABLE" == true ]] ||
    append_label 'ICMP-BASELINE-UNAVAILABLE'
  [[ "$CONFIDENCE" != 'LOW' ]] || append_label 'LOW-CONFIDENCE'

  if (( LINK_HEALTH >= 80 )); then
    STATUS='HEALTHY'
  elif (( LINK_HEALTH >= 55 )); then
    STATUS='DEGRADED'
  else
    STATUS='POOR'
  fi

  choose_preferred_transport
  RECOMMENDATION_CONFIDENCE=$CONFIDENCE
}

human_bandwidth() {
  awk -v value="$NOMINAL_MBPS" 'BEGIN {
    if (value >= 1000 && value % 1000 == 0) printf "%g Gbps", value/1000;
    else printf "%g Mbps", value;
  }'
}

human_traffic() {
  awk -v bytes="$TRAFFIC_ACTUAL_BYTES" 'BEGIN { printf "%.1f MB", bytes/1000000 }'
}

human_bytes() {
  awk -v bytes="$1" 'BEGIN { printf "%.1f MB (%s bytes)", bytes/1000000, bytes }'
}

adaptive_stop_summary() {
  local protocol=$1
  local stopped highest stop_stage

  if [[ "$protocol" == 'TCP' ]]; then
    stopped=$TCP_ADAPTIVE_STOP
    highest=$TCP_HIGHEST_STAGE
    stop_stage=$TCP_STOP_STAGE
  else
    stopped=$UDP_ADAPTIVE_STOP
    highest=$UDP_HIGHEST_STAGE
    stop_stage=$UDP_STOP_STAGE
  fi
  if [[ "$stopped" == true ]]; then
    printf 'yes (after %s%%; highest test %s%%)' "$stop_stage" "$highest"
  else
    printf 'no (reached %s%%)' "$highest"
  fi
}

print_protocol_score() {
  local protocol=$1
  local evidence_state
  local score

  if [[ "$protocol" == 'TCP' ]]; then
    evidence_state=$TCP_EVIDENCE_STATE
    score=$TCP_SCORE
  else
    evidence_state=$UDP_EVIDENCE_STATE
    score=$UDP_SCORE
  fi
  case "$evidence_state" in
    EVALUABLE) printf '%s SCORE:     %s / 100\n' "$protocol" "$score" ;;
    TRANSPORT_FAILED)
      printf '%s SCORE:     unavailable (transport failed)\n' "$protocol"
      ;;
    *) printf '%s SCORE:     unavailable (insufficient evidence)\n' "$protocol" ;;
  esac
}

print_results() {
  local LC_ALL=C
  local idle_display='unavailable'
  local variation_display='unavailable'
  local idle_loss_display='unavailable'
  local icmp_baseline_display='unavailable'
  local labels_display='none'
  local retrans_direction_display

  [[ -z "$IDLE_RTT" ]] || idle_display="${IDLE_RTT} ms"
  [[ -z "$IDLE_VARIATION" ]] || variation_display="${IDLE_VARIATION} ms"
  if [[ "$IDLE_BASELINE_AVAILABLE" == true ]]; then
    idle_loss_display="${IDLE_LOSS}%"
    icmp_baseline_display='available'
  fi
  [[ -z "$LABELS" ]] || labels_display=$LABELS
  case "$TCP_RETRANS_WORST_DIRECTION" in
    A_TO_B) retrans_direction_display='CLIENT->SERVER' ;;
    B_TO_A) retrans_direction_display='SERVER->CLIENT' ;;
    BOTH) retrans_direction_display='both' ;;
    *) retrans_direction_display='none' ;;
  esac
  printf '\nProtocol Benchmark\n'
  printf '%s\n' '------------------------------------'
  printf 'Peer:          %s:%s\n' "$PEER" "$PORT"
  printf 'Mode:          %s\n' "$([[ "$DEEP" == true ]] && printf 'DEEP' || printf 'LOW-IMPACT')"
  printf 'Nominal BW:    %s\n' "$(human_bandwidth)"
  printf 'Test ceiling:  %s%% adaptive\n' "$MAX_PERCENT"
  printf 'Traffic used:  %s (hard budget %s MB)\n' "$(human_traffic)" "$BUDGET_MB"
  printf 'Adaptive stop: %s\n' "$([[ "$EARLY_STOP" == true ]] && printf 'yes' || printf 'no')"
  printf 'TCP adaptive stop: %s\n' "$(adaptive_stop_summary TCP)"
  printf 'UDP adaptive stop: %s\n' "$(adaptive_stop_summary UDP)"
  printf '\nIdle RTT:      %s\n' "$idle_display"
  printf 'RTT variation: %s\n' "$variation_display"
  printf 'Idle loss:     %s\n' "$idle_loss_display"
  printf 'ICMP baseline: %s\n' "$icmp_baseline_display"
  printf 'Load RTT:      +%s ms max\n' "$MAX_LOAD_INCREASE"
  printf 'Peak CPU:      %.2f%%\n' "$MAX_CPU"
  printf 'Max load avg:  %s\n' "$MAX_LOAD_AVERAGE"
  if [[ "$RESULT_STATE" == 'INFRASTRUCTURE_FAILURE' ]]; then
    printf '\nTEST RESULT:   INCOMPLETE / INFRASTRUCTURE FAILURE\n'
    printf 'LINK CONFIDENCE: NONE\n'
    printf 'RECOMMENDATION CONFIDENCE: NONE\n'
    printf 'TCP SCORE:     not produced\n'
    printf 'UDP SCORE:     not produced\n'
    printf 'LINK HEALTH:   not produced\n'
    printf 'STATUS:        INCOMPLETE\n'
    printf '\nPreferred:     INCONCLUSIVE\n'
    printf '\nReason:\n%s\n' "$REASON"
    print_successful_sample_summary
    print_failure_summary
    printf '\nEarlier successful samples are retained for diagnosis but were not used for protocol classification.\n'
    return 0
  fi
  if [[ "$RESULT_STATE" == 'FAILED' ]]; then
    printf '\nTEST RESULT:   FAILED\n'
    printf 'LINK CONFIDENCE: NONE\n'
    printf 'RECOMMENDATION CONFIDENCE: %s\n' "$RECOMMENDATION_CONFIDENCE"
    printf 'Budget stop:   %s\n' "$BUDGET_LIMITED"
    print_protocol_score TCP
    print_protocol_score UDP
    printf 'LINK HEALTH:   not produced\n'
    printf 'STATUS:        %s\n' "$STATUS"
    printf '\nPreferred:     %s\n' "$PREFERRED"
    printf '\nNo valid bidirectional TCP or UDP benchmark samples were collected.\n'
    printf '\nReason:\n%s\n' "$REASON"
    print_failure_summary
    printf '\nNo combined link-quality score was produced.\n'
    return 0
  fi
  if [[ "$RESULT_STATE" == 'PARTIAL' ]]; then
    printf '\nTEST RESULT:   PARTIAL DATA\n'
    printf 'LINK CONFIDENCE: NONE\n'
    printf 'RECOMMENDATION CONFIDENCE: %s\n' "$RECOMMENDATION_CONFIDENCE"
    print_protocol_score TCP
    print_protocol_score UDP
    printf 'LINK HEALTH:   not produced\n'
    printf 'STATUS:        INCOMPLETE\n'
    printf '\nPreferred:     %s\n' "$PREFERRED"
    printf '\nReason:\n%s\n' "$REASON"
    print_failure_summary
    if [[ "$BUDGET_LIMITED" == true ]]; then
      printf '\nBudget stop: no further active stages were allowed.\n'
    fi
    printf '\nNo combined link-quality conclusion was produced.\n'
    return 0
  fi
  printf '\nTCP SCORE:     %s / 100\n' "$TCP_SCORE"
  printf 'TCP retransmissions:\n'
  printf '  CLIENT->SERVER: %s\n' "$TCP_RETRANSMISSIONS_A_TO_B"
  printf '  SERVER->CLIENT: %s\n' "$TCP_RETRANSMISSIONS_B_TO_A"
  printf 'TCP transferred:\n'
  printf '  CLIENT->SERVER: %s\n' "$(human_bytes "$TCP_TRANSFERRED_BYTES_A_TO_B")"
  printf '  SERVER->CLIENT: %s\n' "$(human_bytes "$TCP_TRANSFERRED_BYTES_B_TO_A")"
  printf 'TCP retrans density:\n'
  printf '  CLIENT->SERVER: %s retrans / 100MB\n' \
    "$TCP_RETRANS_DENSITY_A_TO_B"
  printf '  SERVER->CLIENT: %s retrans / 100MB\n' \
    "$TCP_RETRANS_DENSITY_B_TO_A"
  printf '  Worst path:  %s\n' "$retrans_direction_display"
  printf '  Penalty:     %s / %s\n' "$TCP_RETRANS_PENALTY" \
    "$TCP_RETRANS_MAX_PENALTY"
  printf 'UDP SCORE:     %s / 100\n' "$UDP_SCORE"
  if [[ "$LINK_HEALTH_AVAILABLE" == true ]]; then
    printf 'LINK HEALTH:   %s / 100\n' "$LINK_HEALTH"
  else
    printf 'LINK HEALTH:   not produced\n'
  fi
  printf 'LINK CONFIDENCE: %s\n' "$CONFIDENCE"
  printf 'RECOMMENDATION CONFIDENCE: %s\n' \
    "$RECOMMENDATION_CONFIDENCE"
  printf 'STATUS:        %s\n' "$STATUS"
  printf 'LABELS:        %s\n' "$labels_display"
  printf '\nPreferred:     %s\n' "$PREFERRED"
  printf '\nReason:\n%s\n' "$REASON"
  print_confirmation_summary
  if [[ -n "$ASYMMETRY_REASON" ]]; then
    printf 'ASYMMETRIC: %s\n' "$ASYMMETRY_REASON"
  fi
  if awk -v penalty="$TCP_RETRANS_PENALTY" \
    -v threshold="$TCP_RETRANS_DIAGNOSTIC_PENALTY" \
    'BEGIN { exit !(penalty >= threshold) }'; then
    case "$TCP_RETRANS_WORST_DIRECTION" in
      A_TO_B) printf 'TCP retransmission density is materially worse on CLIENT->SERVER.\n' ;;
      B_TO_A) printf 'TCP retransmission density is materially worse on SERVER->CLIENT.\n' ;;
      *) printf 'TCP retransmission density is materially elevated in both directions.\n' ;;
    esac
  fi
  if [[ "$CPU_LIMITED" == true ]]; then
    printf '\nWARNING: CPU-LIMITED\nConfidence reduced; network scores may be CPU-polluted.\n'
  fi
  if [[ "$BUDGET_LIMITED" == true ]]; then
    printf '\nBudget stop: no further active stages were allowed.\n'
  fi
  print_failure_summary
  printf '\nUnderlying VPS<->VPS link appears %s.\n' "${STATUS,,}"
  printf 'This does NOT prove the sing-box/proxy layer is healthy.\n'
}

print_confirmation_summary() {
  local protocol direction percent _streams _offered _achieved _ratio _retrans _loss
  local _jitter _load _bytes outcome _original_achieved _original_ratio
  local original_retrans original_loss _original_jitter _original_load _original_bytes
  local _confirmation_achieved _confirmation_ratio confirmation_retrans
  local confirmation_loss _confirmation_jitter _confirmation_load _confirmation_bytes
  local heading_printed=false

  [[ -n "$RESULT_FILE" && -s "$RESULT_FILE" ]] || return 0
  while IFS=$'\t' read -r protocol direction percent _streams _offered _achieved \
    _ratio _retrans _loss _jitter _load _bytes outcome _original_achieved _original_ratio \
    original_retrans original_loss _original_jitter _original_load _original_bytes \
    _confirmation_achieved _confirmation_ratio confirmation_retrans confirmation_loss \
    _confirmation_jitter _confirmation_load _confirmation_bytes; do
    [[ -n "$outcome" ]] || continue
    if [[ "$heading_printed" == false ]]; then
      printf '\nSevere-stage confirmations:\n'
      heading_printed=true
    fi
    if [[ "$outcome" == 'UNCONFIRMED' ]]; then
      printf '  %s %s %s%%: UNCONFIRMED; primary severe evidence retained.\n' \
        "$protocol" "$(display_direction "$direction")" "$percent"
    elif [[ "$protocol" == 'TCP' ]]; then
      printf '  TCP %s %s%%: %s (primary retrans=%s, confirmation retrans=%s).\n' \
        "$(display_direction "$direction")" "$percent" "$outcome" \
        "$original_retrans" "$confirmation_retrans"
    else
      printf '  UDP %s %s%%: %s (primary loss=%s%%, confirmation loss=%s%%).\n' \
        "$(display_direction "$direction")" "$percent" "$outcome" \
        "$original_loss" "$confirmation_loss"
    fi
  done <"$RESULT_FILE"
}

print_successful_sample_summary() {
  local protocol direction percent streams _offered achieved ratio retrans loss
  local jitter load_increase bytes

  [[ -n "$RESULT_FILE" && -s "$RESULT_FILE" ]] || return 0
  printf '\nSuccessful samples retained (not scored):\n'
  while IFS=$'\t' read -r protocol direction percent streams _offered achieved \
    ratio retrans loss jitter load_increase bytes; do
    if [[ "$protocol" == 'TCP' ]]; then
      printf '  TCP %s %s%%: %s Mbps, retrans=%s\n' \
        "$(display_direction "$direction")" "$percent" "$achieved" "$retrans"
    else
      printf '  UDP %s %s%%: %s Mbps, loss=%s%%, jitter=%sms\n' \
        "$(display_direction "$direction")" "$percent" "$achieved" "$loss" "$jitter"
    fi
  done <"$RESULT_FILE"
}

print_failure_summary() {
  local protocol direction percent status origin kind reason

  [[ -n "$FAILURE_FILE" && -s "$FAILURE_FILE" ]] || return 0
  printf '\nExecution failures:\n'
  while IFS=$'\t' read -r protocol direction percent status origin kind reason; do
    if [[ "$origin" == 'iperf3' ]]; then
      printf '  %s %s %s%% (iperf3 reported error; process exit %s): %s\n' \
        "$protocol" "$(display_direction "$direction")" "$percent" \
        "$status" "$reason"
    elif [[ "$origin" == 'result-validation' ]]; then
      printf '  %s %s %s%% (invalid result; process exit %s): %s\n' \
        "$protocol" "$(display_direction "$direction")" "$percent" \
        "$status" "$reason"
    else
      printf '  %s %s %s%% (process exit %s): %s\n' "$protocol" \
        "$(display_direction "$direction")" "$percent" "$status" "$reason"
    fi
  done <"$FAILURE_FILE"
}

normalize_dir_path() {
  local path=$1
  while [[ "$path" == */ && "$path" != '/' ]]; do
    path=${path%/}
  done
  printf '%s\n' "$path"
}

path_has_symlink_component() {
  local path=$1 cur='' seg=''
  local -a parts=()
  local IFS='/'

  [[ "$path" != *$'\n'* ]] || return 0
  path=$(normalize_dir_path "$path")
  [[ -n "$path" ]] || return 1
  if [[ "$path" == /* ]]; then
    cur='/'
    path=${path#/}
  fi
  read -r -a parts <<<"$path"
  for seg in "${parts[@]}"; do
    [[ -n "$seg" ]] || continue
    if [[ "$cur" == '/' ]]; then
      cur="/$seg"
    elif [[ -n "$cur" ]]; then
      cur="$cur/$seg"
    else
      cur="$seg"
    fi
    [[ ! -L "$cur" ]] || return 0
  done
  return 1
}

baseline_directory() {
  local dir=''
  if [[ -n ${PROTOCOL_BENCHMARK_STATE_DIR:-} ]]; then
    dir=$PROTOCOL_BENCHMARK_STATE_DIR
  elif (( EUID == 0 )); then
    dir='/var/lib/protocol-benchmark'
  else
    dir="${XDG_STATE_HOME:-${HOME}/.local/state}/protocol-benchmark"
  fi
  normalize_dir_path "$dir"
}

history_peer_key() {
  local value=$1
  local character
  local encoded=''
  local index
  local code
  local LC_ALL=C

  [[ -n "$value" ]] || return 1
  for (( index=0; index<${#value}; index++ )); do
    character=${value:index:1}
    printf -v code '%02X' "'$character"
    encoded+=$code
  done
  [[ -n "$encoded" ]] || return 1
  printf 'peer-%s\n' "$encoded"
}

history_root_directory() {
  printf '%s/history\n' "$(baseline_directory)"
}

history_peer_directory() {
  local key
  key=$(history_peer_key "$1") || return 1
  printf '%s/%s\n' "$(history_root_directory)" "$key"
}

ensure_private_directory() {
  local directory=$1

  directory=$(normalize_dir_path "$directory")
  ! path_has_symlink_component "$directory" || return 1
  mkdir -p -- "$directory" || return 1
  ! path_has_symlink_component "$directory" || return 1
  [[ -d "$directory" && ! -L "$directory" ]] || return 1
  chmod 0700 -- "$directory" || return 1
}

ensure_history_directory() {
  local state_directory
  local history_directory
  local peer_directory

  state_directory=$(baseline_directory)
  history_directory=$(history_root_directory)
  peer_directory=$(history_peer_directory "$PEER") || return 1
  ensure_private_directory "$state_directory" || return 1
  ensure_private_directory "$history_directory" || return 1
  ensure_private_directory "$peer_directory" || return 1
  printf '%s\n' "$peer_directory"
}

history_filename() {
  date -u +%Y%m%dT%H%M%S%NZ.json
}

list_history_files() {
  local directory=$1
  local path
  local name
  local -a names=()

  [[ -d "$directory" && ! -L "$directory" ]] || return 0
  for path in "$directory"/*.json; do
    [[ -f "$path" && ! -L "$path" ]] || continue
    name=${path##*/}
    [[ "$name" =~ ^[0-9]{8}T[0-9]{15}Z[.]json$ ]] || continue
    names+=("$name")
  done
  (( ${#names[@]} > 0 )) || return 0
  printf '%s\n' "${names[@]}" | LC_ALL=C sort -r
}

prune_history() {
  local directory=$1
  local index
  local -a files=()

  mapfile -t files < <(list_history_files "$directory")
  for (( index=HISTORY_RETENTION; index<${#files[@]}; index++ )); do
    rm -f -- "$directory/${files[index]}" || return 1
  done
}

history_samples_json() {
  jq -Rn '[inputs | split("\t") | select(length >= 12) | {
    protocol: .[0], direction: .[1], stage_percent: (.[2] | tonumber),
    streams: (.[3] | tonumber), offered_mbps: (.[4] | tonumber),
    achieved_mbps: (.[5] | tonumber), achieved_ratio: (.[6] | tonumber),
    retransmissions: (.[7] | tonumber), loss_percent: (.[8] | tonumber),
    jitter_ms: (.[9] | tonumber), load_rtt_delta_ms: (.[10] | tonumber),
    transferred_bytes: (.[11] | tonumber)
  }]' <"$RESULT_FILE"
}

write_history_json() {
  local timestamp=$1
  local samples
  local benchmark_mode='LOW-IMPACT'
  local highest_stage

  samples=$(history_samples_json) || return 1
  [[ "$DEEP" == false ]] || benchmark_mode='DEEP'
  highest_stage=$(( TCP_HIGHEST_STAGE > UDP_HIGHEST_STAGE ?
    TCP_HIGHEST_STAGE : UDP_HIGHEST_STAGE ))
  jq -n \
    --arg timestamp "$timestamp" \
    --arg peer "$PEER" \
    --arg benchmark_mode "$benchmark_mode" \
    --arg confidence "$CONFIDENCE" \
    --arg status "$STATUS" \
    --arg tags "$LABELS" \
    --arg asymmetry_reason "$ASYMMETRY_REASON" \
    --arg preferred "$PREFERRED" \
    --arg preferred_reason "$REASON" \
    --argjson nominal "$NOMINAL_MBPS" \
    --argjson highest_stage "$highest_stage" \
    --argjson idle_rtt "${IDLE_RTT:-null}" \
    --argjson idle_loss "${IDLE_LOSS:-null}" \
    --argjson load_rtt "${PING_AVG:-null}" \
    --argjson load_delta "$MAX_LOAD_INCREASE" \
    --argjson tcp_score "$TCP_SCORE" \
    --argjson udp_score "$UDP_SCORE" \
    --argjson link_health "$LINK_HEALTH" \
    --argjson tcp_bytes_forward "$TCP_TRANSFERRED_BYTES_A_TO_B" \
    --argjson tcp_bytes_reverse "$TCP_TRANSFERRED_BYTES_B_TO_A" \
    --argjson tcp_retrans_forward "$TCP_RETRANSMISSIONS_A_TO_B" \
    --argjson tcp_retrans_reverse "$TCP_RETRANSMISSIONS_B_TO_A" \
    --argjson tcp_density_forward "$TCP_RETRANS_DENSITY_A_TO_B" \
    --argjson tcp_density_reverse "$TCP_RETRANS_DENSITY_B_TO_A" \
    --arg tcp_worst_direction "$TCP_RETRANS_WORST_DIRECTION" \
    --argjson tcp_penalty "$TCP_RETRANS_PENALTY" \
    --argjson tcp_adaptive_stop "$TCP_ADAPTIVE_STOP" \
    --argjson udp_adaptive_stop "$UDP_ADAPTIVE_STOP" \
    --argjson tcp_stop_stage "$TCP_STOP_STAGE" \
    --argjson udp_stop_stage "$UDP_STOP_STAGE" \
    --argjson tcp_highest_stage "$TCP_HIGHEST_STAGE" \
    --argjson udp_highest_stage "$UDP_HIGHEST_STAGE" \
    --argjson traffic_bytes "$TRAFFIC_ACTUAL_BYTES" \
    --argjson overall_adaptive_stop "$EARLY_STOP" \
    --argjson samples "$samples" '
    {
      version: 1,
      timestamp: $timestamp,
      peer: $peer,
      nominal_bandwidth_mbps: $nominal,
      benchmark_mode: $benchmark_mode,
      highest_overall_stage_reached_percent: $highest_stage,
      latency: {
        idle_rtt_ms: $idle_rtt,
        idle_loss_percent: $idle_loss,
        load_rtt_ms: $load_rtt,
        load_rtt_delta_ms: $load_delta
      },
      tcp: {
        score: $tcp_score,
        stages: [$samples[] | select(.protocol == "TCP") | {
          direction, stage_percent, streams, offered_mbps, achieved_mbps,
          retransmissions, transferred_bytes, load_rtt_delta_ms
        }],
        directions: {
          a_to_b: {
            retransmissions: $tcp_retrans_forward,
            transferred_bytes: $tcp_bytes_forward,
            retransmission_density_per_100mb: $tcp_density_forward
          },
          b_to_a: {
            retransmissions: $tcp_retrans_reverse,
            transferred_bytes: $tcp_bytes_reverse,
            retransmission_density_per_100mb: $tcp_density_reverse
          }
        },
        worst_retransmission_direction: $tcp_worst_direction,
        retransmission_penalty: $tcp_penalty,
        adaptive_stop: $tcp_adaptive_stop,
        adaptive_stop_after_percent: (if $tcp_adaptive_stop then $tcp_stop_stage else null end),
        highest_stage_reached_percent: $tcp_highest_stage
      },
      udp: {
        score: $udp_score,
        stages: [$samples[] | select(.protocol == "UDP") | {
          direction, stage_percent, streams, offered_mbps, achieved_mbps,
          loss_percent, jitter_ms, transferred_bytes, load_rtt_delta_ms
        }],
        adaptive_stop: $udp_adaptive_stop,
        adaptive_stop_after_percent: (if $udp_adaptive_stop then $udp_stop_stage else null end),
        highest_stage_reached_percent: $udp_highest_stage
      },
      overall: {
        link_health: $link_health,
        confidence: $confidence,
        status: $status,
        tags: $tags,
        asymmetry_reason: $asymmetry_reason,
        preferred_transport: $preferred,
        preferred_reason: $preferred_reason,
        traffic_used_bytes: $traffic_bytes,
        adaptive_stop: $overall_adaptive_stop
      }
    }'
}

save_history() {
  local directory
  local filename
  local final_file
  local temporary=''
  local timestamp

  directory=$(ensure_history_directory) || return 1
  filename=$(history_filename) || return 1
  final_file="$directory/$filename"
  [[ ! -e "$final_file" && ! -L "$final_file" ]] || return 1
  temporary=$(mktemp "$directory/.history.XXXXXXXX") || return 1
  timestamp=$(date -u +%FT%TZ) || {
    rm -f -- "$temporary"
    return 1
  }
  if ! write_history_json "$timestamp" >"$temporary" ||
    ! jq -e . "$temporary" >/dev/null ||
    ! chmod 0600 -- "$temporary" ||
    ! mv -- "$temporary" "$final_file"; then
    rm -f -- "$temporary"
    return 1
  fi
  if ! prune_history "$directory"; then
    warn "History was saved, but retention cleanup failed in $directory."
  fi
  printf 'History saved: %s\n' "$final_file"
}

persist_history() {
  if [[ "$RESULT_STATE" != 'COMPLETE' || ! -s "$RESULT_FILE" ]] ||
    ! protocol_is_evaluable TCP || ! protocol_is_evaluable UDP; then
    return 0
  fi
  if ! save_history; then
    warn 'History could not be saved; benchmark result and exit status are unchanged.'
  fi
  return 0
}

show_history() {
  local state_directory
  local history_directory
  local directory
  local file
  local date_display
  local tcp_score
  local udp_score
  local link_health
  local status
  local preferred
  local tags
  local count=0
  local -a files=()
  local -a fields=()

  state_directory=$(baseline_directory)
  history_directory=$(history_root_directory)
  ! path_has_symlink_component "$state_directory" ||
    die 'Refusing an unsafe history state directory.'
  ! path_has_symlink_component "$history_directory" ||
    die 'Refusing an unsafe history state directory.'
  directory=$(history_peer_directory "$PEER") ||
    die 'Unable to derive a safe history peer key.'
  ! path_has_symlink_component "$directory" ||
    die 'Refusing an unsafe history directory.'
  if [[ ! -e "$directory" ]]; then
    printf 'No history found for %s.\n' "$PEER"
    return 0
  fi
  [[ -d "$directory" && ! -L "$directory" ]] ||
    die 'Refusing an unsafe history directory.'
  mapfile -t files < <(list_history_files "$directory")
  if (( ${#files[@]} == 0 )); then
    printf 'No history found for %s.\n' "$PEER"
    return 0
  fi
  printf '%-19s %4s %4s %4s %-10s %-10s %s\n' \
    'DATE' 'TCP' 'UDP' 'LINK' 'STATUS' 'PREFERRED' 'TAGS'
  for file in "${files[@]}"; do
    (( count < HISTORY_LIMIT )) || break
    file="$directory/$file"
    if ! jq -e '
      (.timestamp | type == "string" and test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$")) and
      (.tcp.score | type == "number") and
      (.udp.score | type == "number") and
      (.overall.link_health | type == "number") and
      (.overall.status | type == "string" and length > 0 and (test("[\\r\\n]") | not)) and
      (.overall.preferred_transport | type == "string" and length > 0 and (test("[\\r\\n]") | not)) and
      ((.overall.tags // "") | tostring | test("[\\r\\n]") | not)
    ' "$file" >/dev/null 2>&1; then
      warn "Skipping invalid history entry: ${file##*/}"
      continue
    fi
    mapfile -t fields < <(jq -r '
      (.timestamp | sub("T"; " ") | sub("Z$"; "")),
      (.tcp.score | tostring),
      (.udp.score | tostring),
      (.overall.link_health | tostring),
      .overall.status,
      .overall.preferred_transport,
      (if (.overall.tags // "") == "" then "none" else (.overall.tags | tostring) end)
    ' "$file")
    if (( ${#fields[@]} != 7 )) || [[ -z "${fields[0]}" ]]; then
      warn "Skipping invalid history entry: ${file##*/}"
      continue
    fi
    date_display=${fields[0]}
    local raw_ts="${date_display/ /T}Z"
    if [[ "$(LC_ALL=C date -u -d "$raw_ts" +%FT%TZ 2>/dev/null || true)" != "$raw_ts" ]]; then
      warn "Skipping invalid history entry: ${file##*/}"
      continue
    fi
    tcp_score=${fields[1]}
    udp_score=${fields[2]}
    link_health=${fields[3]}
    status=${fields[4]}
    preferred=${fields[5]}
    tags=${fields[6]%$'\r'}
    printf '%-19s %4s %4s %4s %-10s %-10s %s\n' \
      "$date_display" "$tcp_score" "$udp_score" "$link_health" \
      "$status" "$preferred" "$tags"
    (( count += 1 ))
  done
}

baseline_file() {
  local key
  key=$(history_peer_key "$PEER") || return 1
  printf '%s/%s.json\n' "$(baseline_directory)" "$key"
}

ensure_baseline_directory() {
  local directory
  directory=$(baseline_directory)
  ensure_private_directory "$directory" ||
    die 'Refusing a symlink or unsafe baseline directory.'
}

save_baseline() {
  local file
  local temporary=''

  [[ "$STATUS" == 'HEALTHY' ]] ||
    die 'Refusing to save a baseline unless the current link is HEALTHY.'
  ensure_baseline_directory
  file=$(baseline_file) || die 'Unable to derive a safe baseline path.'
  [[ ! -L "$file" ]] || die 'Refusing to replace a symlink baseline file.'
  temporary=$(mktemp "$(baseline_directory)/.baseline.XXXXXXXX") ||
    die 'Unable to create temporary baseline file.'
  if ! jq -n \
    --arg timestamp "$(date -u +%FT%TZ)" \
    --arg peer "$PEER" \
    --argjson nominal "$NOMINAL_MBPS" \
    --argjson rtt "${IDLE_RTT:-null}" \
    --argjson tcp "$TCP_SCORE" \
    --argjson udp "$UDP_SCORE" \
    --argjson health "$LINK_HEALTH" \
    '{version:1,timestamp:$timestamp,peer:$peer,nominal_mbps:$nominal,
      rtt_ms:$rtt,tcp_score:$tcp,udp_score:$udp,link_health:$health}' \
    >"$temporary" ||
    ! chmod 0600 -- "$temporary" ||
    ! mv -f -- "$temporary" "$file"; then
    rm -f -- "$temporary"
    die 'Unable to save baseline file.'
  fi
  printf '\nBaseline saved: %s\n' "$file"
}

compare_baseline() {
  local file
  local baseline_rtt
  local baseline_tcp
  local baseline_udp
  local baseline_health
  local change
  local rtt_delta=0
  local score_delta

  ! path_has_symlink_component "$(baseline_directory)" ||
    die 'Refusing a symlink baseline directory.'
  file=$(baseline_file) || die 'Unable to derive a safe baseline path.'
  [[ -f "$file" && ! -L "$file" ]] || die "No safe baseline exists for $PEER."
  jq -e --arg peer "$PEER" '
    .version == 1 and .peer == $peer and
    (.tcp_score | type == "number") and
    (.udp_score | type == "number") and
    (.link_health | type == "number") and
    (.rtt_ms == null or (.rtt_ms | type == "number"))
  ' "$file" >/dev/null || die 'Baseline file is invalid or belongs to another peer.'
  baseline_rtt=$(jq -r '.rtt_ms // "unavailable"' "$file")
  baseline_tcp=$(jq -r '.tcp_score' "$file")
  baseline_udp=$(jq -r '.udp_score' "$file")
  baseline_health=$(jq -r '.link_health' "$file")
  if [[ "$baseline_rtt" != 'unavailable' && -n "$IDLE_RTT" ]]; then
    rtt_delta=$(awk -v current="$IDLE_RTT" -v baseline="$baseline_rtt" \
      'BEGIN { printf "%.2f", current-baseline }')
  fi
  score_delta=$((LINK_HEALTH - baseline_health))
  if (( score_delta <= -30 )) ||
    awk -v delta="$rtt_delta" -v baseline="$baseline_rtt" \
      'BEGIN { exit !(baseline != "unavailable" && delta >= 30 && delta >= baseline*.5) }'; then
    change='SEVERE DEGRADATION'
  elif (( score_delta <= -12 )) ||
    awk -v delta="$rtt_delta" 'BEGIN { exit !(delta >= 15) }'; then
    change='DEGRADED'
  else
    change='insignificant'
  fi
  printf '\nCURRENT vs BASELINE\n'
  printf '%s\n' '------------------------------------'
  printf '%-16s %-12s %-12s\n' '' 'BASELINE' 'CURRENT'
  printf '%-16s %-12s %-12s\n' 'RTT' "${baseline_rtt} ms" "${IDLE_RTT:-unavailable} ms"
  printf '%-16s %-12s %-12s\n' 'TCP Score' "$baseline_tcp" "$TCP_SCORE"
  printf '%-16s %-12s %-12s\n' 'UDP Score' "$baseline_udp" "$UDP_SCORE"
  printf '%-16s %-12s %-12s\n' 'Link Health' "$baseline_health" "$LINK_HEALTH"
  printf '\nChange:         %s\n' "$change"
  printf 'Link Status:    %s\n' "$STATUS"
}

run_client() {
  choose_bandwidth
  if [[ "$DEEP" == true ]]; then
    DURATION=$DEEP_DURATION
    MAX_PERCENT=$DEEP_MAX_PERCENT
    configure_deep_budget
  fi
  BUDGET_BYTES=$((BUDGET_MB * 1000 * 1000))
  TEMP_DIR=$(mktemp -d /tmp/protocol-benchmark-client.XXXXXXXX)
  RESULT_FILE="$TEMP_DIR/results.tsv"
  FAILURE_FILE="$TEMP_DIR/failures.tsv"
  : >"$RESULT_FILE"
  : >"$FAILURE_FILE"
  collect_idle_baseline
  run_adaptive_matrix
  calculate_results
  print_results
  persist_history
  if [[ "$RESULT_STATE" == 'COMPLETE' ]]; then
    [[ "$COMPARE_BASELINE" == false ]] || compare_baseline
    [[ "$SAVE_BASELINE" == false ]] || save_baseline
  elif [[ "$COMPARE_BASELINE" == true || "$SAVE_BASELINE" == true ]]; then
    warn 'Baseline operations were skipped because the benchmark result is incomplete.'
  fi
  [[ "$RESULT_STATE" != 'FAILED' &&
    "$RESULT_STATE" != 'INFRASTRUCTURE_FAILURE' ]] || return 1
}

main() {
  parse_args "$@"
  check_platform
  check_dependencies
  if [[ "$MODE" == 'server' && -n "$ALLOW_PEER" ]]; then
    ALLOW_PEER=$(normalize_firewall_peer "$ALLOW_PEER") ||
      die '--allow-peer must be a literal IPv4 or IPv6 address.'
  fi
  case "$MODE" in
    server) run_server ;;
    history) show_history ;;
    *) run_client ;;
  esac
}

if [[ ${PROTOCOL_BENCHMARK_SOURCE_ONLY:-0} != 1 ]]; then
  main "$@"
fi
PROTOCOL_BENCHMARK_EOF
}

run_embedded_protocol_benchmark() {
  local interactive=${PB_INTERACTIVE_MODE:-false}
  local pb_dir='' pb_script='' rc=0
  local prev_int='' prev_term='' prev_hup=''
  pb_dir=$(mktemp -d "${TMPDIR:-/tmp}/404-tool-pb.XXXXXXXX") || {
    warn '无法创建临时目录以运行双机协议测速。'
    return 1
  }
  chmod 0700 -- "$pb_dir" || {
    rm -rf -- "$pb_dir"
    warn '无法设置临时目录权限。'
    return 1
  }
  PB_TMP_DIR=$pb_dir
  pb_script="$pb_dir/protocol-benchmark.sh"
  if ! protocol_benchmark_source >"$pb_script"; then
    rm -rf -- "$pb_dir"
    PB_TMP_DIR=''
    warn '无法写出内嵌双机协议测速脚本。'
    return 1
  fi
  prev_int=$(trap -p INT)
  prev_term=$(trap -p TERM)
  prev_hup=$(trap -p HUP)
  PB_FORWARDED_SIGNAL=''
  PB_CHILD_PID=''
  if [[ "$interactive" == true ]]; then
    # Background non-interactive bash ignores SIGINT by POSIX; send TERM so the child cleans up.
    trap 'if [[ -n "$PB_CHILD_PID" ]]; then kill -TERM "$PB_CHILD_PID" 2>/dev/null || true; fi' INT
  else
    trap 'PB_FORWARDED_SIGNAL=INT; if [[ -n "$PB_CHILD_PID" ]]; then kill -TERM "$PB_CHILD_PID" 2>/dev/null || true; fi' INT
  fi
  trap 'PB_FORWARDED_SIGNAL=TERM; if [[ -n "$PB_CHILD_PID" ]]; then kill -TERM "$PB_CHILD_PID" 2>/dev/null || true; fi' TERM
  trap 'PB_FORWARDED_SIGNAL=HUP; if [[ -n "$PB_CHILD_PID" ]]; then kill -HUP "$PB_CHILD_PID" 2>/dev/null || true; fi' HUP
  bash "$pb_script" "$@" <&0 9>&- &
  PB_CHILD_PID=$!
  while true; do
    if wait "$PB_CHILD_PID"; then
      rc=0
      break
    else
      rc=$?
    fi
    if (( rc > 128 )) && kill -0 "$PB_CHILD_PID" 2>/dev/null; then
      continue
    fi
    break
  done
  PB_CHILD_PID=''
  rm -rf -- "$pb_dir"
  PB_TMP_DIR=''
  if [[ -n "$prev_int" ]]; then eval "$prev_int"; else trap - INT; fi
  if [[ -n "$prev_term" ]]; then eval "$prev_term"; else trap - TERM; fi
  if [[ -n "$prev_hup" ]]; then eval "$prev_hup"; else trap - HUP; fi
  if [[ -n "$PB_FORWARDED_SIGNAL" ]]; then
    local sig=$PB_FORWARDED_SIGNAL
    PB_FORWARDED_SIGNAL=''
    if (( rc == 0 )); then
      case "$sig" in
        TERM) rc=143 ;;
        HUP) rc=129 ;;
        *) rc=130 ;;
      esac
    fi
    if [[ "$interactive" == true ]]; then
      trap - ERR
      exit "$rc"
    fi
  fi
  return "$rc"
}

run_embedded_protocol_benchmark_interactive() {
  local rc=0
  PB_INTERACTIVE_MODE=true
  if run_embedded_protocol_benchmark "$@"; then
    rc=0
  else
    rc=$?
  fi
  PB_INTERACTIVE_MODE=false
  return "$rc"
}

pb_post_run_menu() {
  local title=$1 allow_restart=$2 choice=''
  if ui_tty_writable; then
    ui_use_target tty
    {
      printf '\n'
      ui_box_top "$title"
      ui_menu_item 1 '回到主菜单'
      ui_menu_item 2 '回到子菜单'
      if [[ "$allow_restart" == true ]]; then
        ui_menu_item 3 '重新开始测试'
        ui_menu_item 4 '退出' "$C_DIM"
      else
        ui_menu_item 3 '退出' "$C_DIM"
      fi
      ui_box_bottom
    } >/dev/tty
    ui_use_target out
  fi
  if [[ "$allow_restart" == true ]]; then
    pb_read_choice '请选择 [1-4]: ' choice 1 4
    case "$choice" in
      1) PB_NEXT_ACTION='main' ;;
      2) PB_NEXT_ACTION='submenu' ;;
      3) PB_NEXT_ACTION='restart' ;;
      4) PB_NEXT_ACTION='exit' ;;
    esac
  else
    pb_read_choice '请选择 [1-3]: ' choice 1 3
    case "$choice" in
      1) PB_NEXT_ACTION='main' ;;
      2) PB_NEXT_ACTION='submenu' ;;
      3) PB_NEXT_ACTION='exit' ;;
    esac
  fi
}

pb_flow_server() {
  local choice='' raw='' server_port='' allow_peer='' server_wait='600'
  local normalized_ip='' pb_rc=0 use_all_defaults=false
  local -a pb_args=()
  while true; do
    server_port=''
    allow_peer=''
    server_wait='600'
    use_all_defaults=false

    if ui_tty_writable; then
      ui_use_target tty
      {
        printf '\n'
        ui_box_top '服务端监听端口'
        ui_menu_item 1 '随机分配空闲高端口（49152-65535）'
        ui_menu_item 2 '指定端口'
        ui_menu_item 0 '返回上级菜单' "$C_DIM"
        ui_box_sep
        ui_box_line '直接回车 = 全部默认（随机端口 + 不限 IP + 600 秒）' "$C_DIM"
        ui_box_bottom
      } >/dev/tty
      ui_use_target out
    fi
    while true; do
      read_tty '请选择 [0-2]（直接回车 = 全部默认）: ' choice
      choice=$(pb_trim "$choice")
      if [[ -z "$choice" ]]; then
        use_all_defaults=true
        break
      fi
      if pb_uint_in_range "$choice" 0 2; then
        choice=$(pb_normalize_uint "$choice")
        break
      fi
      printf '无效选择，请输入 0-2 之间的编号，或直接回车使用全部默认。\n' >/dev/tty
    done

    if [[ "$use_all_defaults" == false ]]; then
      case "$choice" in
        0) PB_NEXT_ACTION=submenu; return 0 ;;
        1) server_port='' ;;
        2)
          while true; do
            read_tty '请输入监听端口（49152-65535）: ' raw
            raw=$(pb_trim "$raw")
            if [[ -z "$raw" ]]; then
              printf '输入不能为空，请输入 49152-65535 之间的端口。\n' >/dev/tty
              continue
            fi
            if pb_uint_in_range "$raw" 49152 65535; then
              server_port=$(pb_normalize_uint "$raw")
              break
            fi
            printf '端口无效，请输入 49152-65535 之间的整数。\n' >/dev/tty
          done ;;
      esac

      if ui_tty_writable; then
        ui_use_target tty
        {
          printf '\n'
          ui_box_top 'UFW 临时放行策略'
          ui_menu_item 1 '不限制对端 IP（临时放行端口）'
          ui_menu_item 2 '仅允许指定对端 IP（临时 UFW 规则）'
          ui_menu_item 0 '返回上级菜单' "$C_DIM"
          ui_box_bottom
        } >/dev/tty
        ui_use_target out
      fi
      pb_read_choice '请选择 [0-2]: ' choice 0 2
      case "$choice" in
        0) PB_NEXT_ACTION=submenu; return 0 ;;
        1) allow_peer='' ;;
        2)
          if ! command -v python3 >/dev/null 2>&1; then
            local py_dep_rc=0
            ensure_protocol_benchmark_dependencies server || py_dep_rc=$?
            if (( py_dep_rc != 0 )); then
              warn '缺少 python3，无法校验对端 IP 地址。'
              PB_NEXT_ACTION='submenu'
              return 0
            fi
          fi
          while true; do
            read_tty '请输入允许连接的对端 IPv4 或 IPv6 地址: ' raw
            raw=$(pb_trim "$raw")
            if [[ -z "$raw" ]]; then
              printf '输入不能为空，请输入合法的 IPv4 或 IPv6 地址。\n' >/dev/tty
              continue
            fi
            if [[ "$raw" =~ ^[0-9A-Fa-f:.]+$ && "$raw" == *[.:]* ]] &&
              normalized_ip=$(python3 -c 'import ipaddress, sys; print(ipaddress.ip_address(sys.argv[1]))' "$raw" 2>/dev/null) &&
              [[ -n "$normalized_ip" ]]; then
              allow_peer=$normalized_ip
              break
            fi
            printf 'IP 地址无效，请输入合法的 IPv4 或 IPv6 地址。\n' >/dev/tty
          done ;;
      esac

      if ui_tty_writable; then
        ui_use_target tty
        {
          printf '\n'
          ui_box_top '首次连接等待超时'
          ui_menu_item 1 '使用默认（600 秒）'
          ui_menu_item 2 '自定义超时（30-3600 秒）'
          ui_menu_item 0 '返回上级菜单' "$C_DIM"
          ui_box_bottom
        } >/dev/tty
        ui_use_target out
      fi
      pb_read_choice '请选择 [0-2]: ' choice 0 2
      case "$choice" in
        0) PB_NEXT_ACTION=submenu; return 0 ;;
        1) server_wait='600' ;;
        2)
          while true; do
            read_tty '请输入首次连接等待超时（30-3600 秒）: ' raw
            raw=$(pb_trim "$raw")
            if [[ -z "$raw" ]]; then
              printf '输入不能为空，请输入 30-3600 之间的秒数。\n' >/dev/tty
              continue
            fi
            if pb_uint_in_range "$raw" 30 3600; then
              server_wait=$(pb_normalize_uint "$raw")
              break
            fi
            printf '超时秒数无效，请输入 30-3600 之间的整数。\n' >/dev/tty
          done ;;
      esac
    fi

    if ui_tty_writable; then
      ui_use_target tty
      {
        printf '\n'
        ui_box_top '临时服务端配置确认'
        if [[ -n "$server_port" ]]; then
          ui_box_kv '监听端口      : ' "${server_port}（TCP / UDP）"
        else
          ui_box_kv '监听端口      : ' '随机分配空闲高端口（49152-65535）'
        fi
        if [[ -n "$allow_peer" ]]; then
          ui_box_kv 'UFW 放行策略  : ' "仅允许 ${allow_peer}（临时 UFW 规则）"
        else
          ui_box_kv 'UFW 放行策略  : ' '不限制对端 IP（临时放行端口）'
        fi
        ui_box_kv '首次等待超时  : ' "${server_wait} 秒"
        ui_box_bottom
      } >/dev/tty
      ui_use_target out
    fi
    if ! ask_yes_no '确认启动临时服务端？' false; then
      PB_NEXT_ACTION=submenu
      return 0
    fi

    pb_args=(--server --server-wait "$server_wait")
    [[ -z "$server_port" ]] || pb_args+=(--port "$server_port")
    [[ -z "$allow_peer" ]] || pb_args+=(--allow-peer "$allow_peer")

    local dep_rc=0
    ensure_protocol_benchmark_dependencies server || dep_rc=$?
    if (( dep_rc == 0 )); then
      if run_embedded_protocol_benchmark_interactive "${pb_args[@]}"; then
        pb_rc=0
      else
        pb_rc=$?
      fi
      if (( pb_rc != 0 && pb_rc != 130 )); then
        warn "临时服务端已退出（退出码 $pb_rc）。"
      fi
    else
      warn '依赖准备失败，未启动临时服务端。'
    fi

    pb_post_run_menu '临时服务端已结束' true
    if [[ "$PB_NEXT_ACTION" == restart ]]; then
      continue
    fi
    return 0
  done
}

pb_flow_client() {
  local choice='' raw='' peer='' server_port='' bandwidth_mbps='' bandwidth_label=''
  local deep_mode=false has_baseline=false compare_baseline=false save_baseline=false
  local pb_rc=0
  local -a pb_args=()
  while true; do
    peer=''
    server_port=''
    bandwidth_mbps=''
    bandwidth_label=''
    deep_mode=false
    has_baseline=false
    compare_baseline=false
    save_baseline=false

    while true; do
      read_tty '请输入服务端 IP 或主机名（输入 0 返回）: ' raw
      raw=$(pb_trim "$raw")
      if [[ -z "$raw" ]]; then
        printf '输入不能为空，请输入合法的服务端 IP 或主机名（输入 0 返回）。\n' >/dev/tty
        continue
      fi
      if [[ "$raw" == '0' ]]; then
        PB_NEXT_ACTION=submenu
        return 0
      fi
      if pb_validate_peer "$raw"; then
        peer=$raw
        break
      fi
      printf '服务端地址无效，请勿包含空白、控制字符或非法符号（输入 0 返回）。\n' >/dev/tty
    done

    while true; do
      read_tty '请输入服务端端口（49152-65535，输入 0 返回）: ' raw
      raw=$(pb_trim "$raw")
      if [[ -z "$raw" ]]; then
        printf '输入不能为空，请输入 49152-65535 之间的端口（输入 0 返回）。\n' >/dev/tty
        continue
      fi
      if [[ "$raw" == '0' ]]; then
        PB_NEXT_ACTION=submenu
        return 0
      fi
      if pb_uint_in_range "$raw" 49152 65535; then
        server_port=$(pb_normalize_uint "$raw")
        break
      fi
      printf '端口无效，请输入 49152-65535 之间的整数（输入 0 返回）。\n' >/dev/tty
    done

    if ui_tty_writable; then
      ui_use_target tty
      {
        printf '\n'
        ui_box_top '链路标称带宽'
        ui_menu_item 1 '100 Mbps'
        ui_menu_item 2 '200 Mbps'
        ui_menu_item 3 '500 Mbps'
        ui_menu_item 4 '1 Gbps'
        ui_menu_item 5 '2 Gbps'
        ui_menu_item 6 '自定义（Mbps）'
        ui_menu_item 0 '返回上级菜单' "$C_DIM"
        ui_box_bottom
      } >/dev/tty
      ui_use_target out
    fi
    pb_read_choice '请选择 [0-6]: ' choice 0 6
    case "$choice" in
      0) PB_NEXT_ACTION=submenu; return 0 ;;
      1) bandwidth_mbps='100'; bandwidth_label='100 Mbps' ;;
      2) bandwidth_mbps='200'; bandwidth_label='200 Mbps' ;;
      3) bandwidth_mbps='500'; bandwidth_label='500 Mbps' ;;
      4) bandwidth_mbps='1000'; bandwidth_label='1 Gbps' ;;
      5) bandwidth_mbps='2000'; bandwidth_label='2 Gbps' ;;
      6)
        while true; do
          read_tty '请输入自定义带宽（正数 Mbps，上限 100000）: ' raw
          raw=$(pb_trim "$raw")
          if [[ -z "$raw" ]]; then
            printf '输入不能为空，请输入大于 0 且不超过 100000 的数字。\n' >/dev/tty
            continue
          fi
          if pb_is_positive_number "$raw" && pb_number_not_greater_than_100000 "$raw"; then
            bandwidth_mbps=$(pb_normalize_positive_number "$raw")
            bandwidth_label="${bandwidth_mbps} Mbps"
            break
          fi
          printf '带宽值无效，请输入大于 0 且不超过 100000 的正数（Mbps）。\n' >/dev/tty
        done ;;
    esac

    if ui_tty_writable; then
      ui_use_target tty
      {
        printf '\n'
        ui_box_top '测速强度模式'
        ui_menu_item 1 '低影响标准模式（≤20% 带宽，200 MB 预算）'
        ui_menu_item 2 '深度模式 --deep（≤35% 带宽，自适应预算）'
        ui_menu_item 0 '返回上级菜单' "$C_DIM"
        ui_box_bottom
      } >/dev/tty
      ui_use_target out
    fi
    pb_read_choice '请选择 [0-2]: ' choice 0 2
    case "$choice" in
      0) PB_NEXT_ACTION=submenu; return 0 ;;
      1) deep_mode=false ;;
      2) deep_mode=true ;;
    esac

    if pb_has_valid_baseline "$peer"; then
      has_baseline=true
      if ask_yes_no "检测到 ${peer} 已有健康基线，是否与基线对比？" false; then
        compare_baseline=true
      fi
    fi
    if ask_yes_no '若本次链路判定 HEALTHY，是否保存/更新为基线？' false; then
      save_baseline=true
    fi

    if ui_tty_writable; then
      ui_use_target tty
      {
        printf '\n'
        ui_box_top '客户端测速配置确认'
        ui_box_kv '目标服务端    : ' "${peer}:${server_port}"
        ui_box_kv '标称带宽      : ' "$bandwidth_label"
        if [[ "$deep_mode" == true ]]; then
          ui_box_kv '测速强度      : ' '深度模式 --deep（≤35% 带宽，自适应预算）'
        else
          ui_box_kv '测速强度      : ' '低影响标准模式（≤20% 带宽，200 MB 预算）'
        fi
        if [[ "$compare_baseline" == true ]]; then
          ui_box_kv '基线对比      : ' '是'
        elif [[ "$has_baseline" == true ]]; then
          ui_box_kv '基线对比      : ' '否'
        else
          ui_box_kv '基线对比      : ' '否（无已有基线）'
        fi
        if [[ "$save_baseline" == true ]]; then
          ui_box_kv '保存基线      : ' '是（仅 HEALTHY 时保存）'
        else
          ui_box_kv '保存基线      : ' '否'
        fi
        ui_box_bottom
      } >/dev/tty
      ui_use_target out
    fi
    if ! ask_yes_no '确认开始客户端测速？' false; then
      PB_NEXT_ACTION=submenu
      return 0
    fi

    pb_args=("$peer" --port "$server_port" --bandwidth "$bandwidth_mbps")
    [[ "$deep_mode" == false ]] || pb_args+=(--deep)
    [[ "$compare_baseline" == false ]] || pb_args+=(--compare)
    [[ "$save_baseline" == false ]] || pb_args+=(--save-baseline)

    local dep_rc=0
    ensure_protocol_benchmark_dependencies client || dep_rc=$?
    if (( dep_rc == 0 )); then
      if run_embedded_protocol_benchmark_interactive "${pb_args[@]}"; then
        pb_rc=0
      else
        pb_rc=$?
      fi
      if (( pb_rc != 0 && pb_rc != 130 )); then
        warn "客户端测速已退出（退出码 $pb_rc）。"
      fi
    else
      warn '依赖准备失败，未启动客户端测速。'
    fi

    pb_post_run_menu '客户端测速已结束' true
    if [[ "$PB_NEXT_ACTION" == restart ]]; then
      continue
    fi
    return 0
  done
}

pb_flow_history() {
  local scan_rc=0 peer_count=0 index=0 choice='' raw='' selected_peer='' history_limit='20' pb_rc=0
  local manual_choice=1
  if pb_scan_history_peers; then
    scan_rc=0
  else
    scan_rc=$?
  fi
  if (( scan_rc == 2 )); then
    warn '检测到历史记录目录为符号链接，出于安全考虑已拒绝读取。'
    PB_NEXT_ACTION=submenu
    return 0
  fi

  peer_count=${#PB_HISTORY_PEERS[@]}
  if (( peer_count > 0 )); then
    manual_choice=$((peer_count + 1))
    if ui_tty_writable; then
      ui_use_target tty
      {
        printf '\n'
        ui_box_top '历史测速记录'
        for (( index = 0; index < peer_count; index++ )); do
          ui_menu_item "$((index + 1))" "${PB_HISTORY_PEERS[index]}（${PB_HISTORY_COUNTS[index]} 条，最近 ${PB_HISTORY_LATEST[index]}）"
        done
        ui_menu_item "$manual_choice" '手动输入其他 IP / 主机名'
        ui_menu_item 0 '返回上级菜单' "$C_DIM"
        ui_box_bottom
      } >/dev/tty
      ui_use_target out
    fi
    pb_read_choice "请选择 [0-${manual_choice}]: " choice 0 "$manual_choice"
    if [[ "$choice" == '0' ]]; then
      PB_NEXT_ACTION=submenu
      return 0
    elif (( choice <= peer_count )); then
      selected_peer=${PB_HISTORY_PEERS[choice - 1]}
    fi
  else
    if ui_tty_writable; then
      ui_use_target tty
      {
        printf '\n'
        ui_box_top '历史测速记录'
        ui_box_line_color "$C_YELLOW" '当前暂无历史测速记录'
        ui_box_sep
        ui_menu_item 1 '手动输入 IP / 主机名查询'
        ui_menu_item 0 '返回上级菜单' "$C_DIM"
        ui_box_bottom
      } >/dev/tty
      ui_use_target out
    fi
    pb_read_choice '请选择 [0-1]: ' choice 0 1
    if [[ "$choice" == '0' ]]; then
      PB_NEXT_ACTION=submenu
      return 0
    fi
  fi

  if [[ -z "$selected_peer" ]]; then
    while true; do
      read_tty '请输入服务端 IP 或主机名（输入 0 返回）: ' raw
      raw=$(pb_trim "$raw")
      if [[ -z "$raw" ]]; then
        printf '输入不能为空，请输入合法的服务端 IP 或主机名（输入 0 返回）。\n' >/dev/tty
        continue
      fi
      if [[ "$raw" == '0' ]]; then
        PB_NEXT_ACTION=submenu
        return 0
      fi
      if pb_validate_peer "$raw"; then
        selected_peer=$raw
        break
      fi
      printf '服务端地址无效，请勿包含空白、控制字符或非法符号（输入 0 返回）。\n' >/dev/tty
    done
  fi

  if ui_tty_writable; then
    ui_use_target tty
    {
      printf '\n'
      ui_box_top '历史记录显示条数'
      ui_menu_item 1 '使用默认（最近 20 条）'
      ui_menu_item 2 '自定义条数（1-100）'
      ui_menu_item 0 '返回上级菜单' "$C_DIM"
      ui_box_bottom
    } >/dev/tty
    ui_use_target out
  fi
  pb_read_choice '请选择 [0-2]: ' choice 0 2
  case "$choice" in
    0) PB_NEXT_ACTION=submenu; return 0 ;;
    1) history_limit='20' ;;
    2)
      while true; do
        read_tty '请输入显示条数（1-100）: ' raw
        raw=$(pb_trim "$raw")
        if [[ -z "$raw" ]]; then
          printf '输入不能为空，请输入 1-100 之间的整数。\n' >/dev/tty
          continue
        fi
        if pb_uint_in_range "$raw" 1 100; then
          history_limit=$(pb_normalize_uint "$raw")
          break
        fi
        printf '显示条数无效，请输入 1-100 之间的整数。\n' >/dev/tty
      done ;;
  esac

  local dep_rc=0
  ensure_protocol_benchmark_dependencies history || dep_rc=$?
  if (( dep_rc == 0 )); then
    if run_embedded_protocol_benchmark_interactive --history "$selected_peer" --limit "$history_limit"; then
      pb_rc=0
    else
      pb_rc=$?
    fi
    if (( pb_rc != 0 && pb_rc != 130 )); then
      warn "查询历史测速记录失败（退出码 $pb_rc）。"
    fi
  else
    warn '依赖准备失败，无法查询历史测速记录。'
  fi

  pb_post_run_menu '历史记录查询已结束' false
}

run_protocol_benchmark_menu() {
  local choice=''
  while true; do
    PB_NEXT_ACTION=''
    if ui_tty_writable; then
      ui_use_target tty
      {
        printf '\n'
        ui_box_top '双机协议测速（TCP / UDP 链路基准）'
        ui_menu_item 1 '启动临时服务端（目标机 VPS-B）'
        ui_menu_item 2 '启动客户端测速（发起机 VPS-A）'
        ui_menu_item 3 '查看历史测速记录'
        ui_menu_item 0 '返回主菜单' "$C_DIM"
        ui_box_bottom
      } >/dev/tty
      ui_use_target out
    fi
    pb_read_choice '请选择 [0-3]: ' choice 0 3
    case "$choice" in
      0) INSTALL_MODE=''; return 0 ;;
      1) pb_flow_server ;;
      2) pb_flow_client ;;
      3) pb_flow_history ;;
    esac
    case "$PB_NEXT_ACTION" in
      main) INSTALL_MODE=''; return 0 ;;
      exit) return 1 ;;
      *) continue ;;
    esac
  done
}

run_google_region_menu_flow() {
  local choice=''
  while true; do
    run_google_region_check || true
    if ui_tty_writable; then
      ui_use_target tty
      {
        printf '\n'
        ui_box_top 'Google 地区检测已结束'
        ui_menu_item 1 '回到主菜单'
        ui_menu_item 2 '重新检测'
        ui_menu_item 3 '退出' "$C_DIM"
        ui_box_bottom
      } >/dev/tty
      ui_use_target out
    fi
    pb_read_choice '请选择 [1-3]: ' choice 1 3
    case "$choice" in
      1) INSTALL_MODE=''; return 0 ;;
      2) continue ;;
      3) return 1 ;;
    esac
  done
}

dc_bin_path() {
  local bin=${DOMAIN_CHECK_BIN:-/usr/local/bin/domain-check}
  printf '%s' "$bin"
}

dc_release_base() {
  local base=${DOMAIN_CHECK_RELEASE_BASE:-"https://github.com/404-git-404/404-tool/releases/download/v${SCRIPT_VERSION}"}
  while [[ "$base" == */ && "$base" != 'https://' && "$base" != 'http://' ]]; do
    base=${base%/}
  done
  printf '%s' "$base"
}

dc_cleanup_tmp() {
  if [[ -n "$DC_TMP_DIR" && -d "$DC_TMP_DIR" ]]; then
    rm -rf -- "$DC_TMP_DIR"
  fi
  DC_TMP_DIR=''
}

dc_detect_arch() {
  local machine=''
  machine=$(uname -m 2>/dev/null || true)
  case "$machine" in
    x86_64) printf 'amd64\n' ;;
    aarch64|arm64) printf 'arm64\n' ;;
    *)
      warn "不支持的系统架构：${machine:-unknown}（仅支持 x86_64 / aarch64）。"
      return 1 ;;
  esac
}

dc_can_write_target() {
  local bin=$1 bin_dir='' probe=''
  if [[ -z "$bin" || "$bin" == *$'\n'* ]]; then
    return 1
  fi
  if [[ "$bin" == '/usr/local/bin/domain-check' && $EUID -ne 0 ]]; then
    return 1
  fi
  if [[ "$bin" == */* ]]; then
    bin_dir=${bin%/*}
    [[ -n "$bin_dir" ]] || bin_dir='/'
  else
    bin_dir='.'
  fi
  if [[ -L "$bin_dir" ]]; then
    return 1
  fi
  probe=$bin_dir
  while [[ ! -e "$probe" && "$probe" != '/' && "$probe" != '.' ]]; do
    probe=${probe%/*}
    [[ -n "$probe" ]] || probe='/'
  done
  [[ -d "$probe" && -w "$probe" && ! -L "$probe" ]]
}

# Print installed state as: missing | symlink | invalid | latest:<ver> | outdated:<ver>
dc_installed_state() {
  local bin='' ver_out='' ver=''
  bin=$(dc_bin_path)
  if [[ -z "$bin" || "$bin" == *$'\n'* ]]; then
    printf 'invalid\n'
    return 0
  fi
  if [[ -L "$bin" ]]; then
    printf 'symlink\n'
    return 0
  fi
  if [[ ! -e "$bin" ]]; then
    printf 'missing\n'
    return 0
  fi
  if [[ ! -f "$bin" || ! -x "$bin" ]]; then
    printf 'outdated:unknown\n'
    return 0
  fi
  ver_out=$("$bin" --version 2>/dev/null || true)
  if [[ "$ver_out" =~ ^domain-check\ Go\ ([^[:space:]]+)\ \( ]]; then
    ver=${BASH_REMATCH[1]}
  else
    ver='unknown'
  fi
  if [[ "$ver" == "v${SCRIPT_VERSION}" ]]; then
    printf 'latest:%s\n' "$ver"
  else
    printf 'outdated:%s\n' "$ver"
  fi
}

dc_install_or_update() {
  local bin='' base='' arch='' asset='' bin_dir=''
  local dc_tmp='' sums_file='' staged='' sum_line='' match_count=0
  local ver_out='' ver_rc=0

  bin=$(dc_bin_path)
  if [[ -z "$bin" || "$bin" == *$'\n'* ]]; then
    warn 'DOMAIN_CHECK_BIN 路径无效，已中止安装并保留现状。'
    return 1
  fi
  if [[ -L "$bin" ]]; then
    warn "${bin} 是符号链接，已拒绝覆盖并保留现状。"
    return 1
  fi
  if [[ -d "$bin" ]]; then
    warn "${bin} 是目录，已拒绝覆盖并保留现状。"
    return 1
  fi
  if ! dc_can_write_target "$bin"; then
    if [[ "$bin" == '/usr/local/bin/domain-check' && $EUID -ne 0 ]]; then
      warn "安装 domain-check 到 ${bin} 需要 root 权限，已保留现状。"
    else
      warn "目标路径不可写或包含符号链接目录（${bin}），已中止安装并保留现状。"
    fi
    return 1
  fi

  local cmd=''
  for cmd in curl sha256sum install mv mktemp; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
      warn "缺少必需命令 ${cmd}，无法安装 domain-check。"
      return 1
    fi
  done

  arch=$(dc_detect_arch) || return 1
  asset="domain-check-linux-${arch}"
  base=$(dc_release_base)

  if [[ "$bin" == */* ]]; then
    bin_dir=${bin%/*}
    [[ -n "$bin_dir" ]] || bin_dir='/'
  else
    bin_dir='.'
  fi
  if [[ ! -d "$bin_dir" ]]; then
    if ! install -d -m 0755 -- "$bin_dir"; then
      warn "无法创建目标目录 ${bin_dir}，已中止安装并保留现状。"
      return 1
    fi
  fi

  local -a curl_args=()
  if [[ "$base" == https://* ]]; then
    curl_args=(--disable -fsSL --connect-timeout 15 --max-time 120 --proto '=https' --proto-redir '=https')
  elif [[ -n "${DOMAIN_CHECK_RELEASE_BASE:-}" && "$base" =~ ^http://(127\.0\.0\.1|\[::1\])(:[0-9]+)?(/.*)?$ ]]; then
    curl_args=(--disable -fsS --connect-timeout 15 --max-time 120 --proto '=http' --max-redirs 0 --noproxy '*')
  else
    warn "不支持的下载地址协议（仅允许 HTTPS 或本地回环测试地址）：${base}"
    return 1
  fi

  dc_tmp=$(mktemp -d "${bin_dir}/.404-tool-dc.XXXXXXXX") || {
    warn "无法在 ${bin_dir} 创建临时目录以下载 domain-check。"
    return 1
  }
  DC_TMP_DIR=$dc_tmp
  if ! chmod 0700 -- "$dc_tmp"; then
    dc_cleanup_tmp
    warn '无法设置临时目录权限，已中止安装。'
    return 1
  fi

  sums_file="$dc_tmp/SHA256SUMS"
  staged="$dc_tmp/$asset"
  log "正在下载 domain-check v${SCRIPT_VERSION}（${arch}）与 SHA256SUMS..."
  if ! curl "${curl_args[@]}" --output "$sums_file" "${base}/SHA256SUMS"; then
    warn "下载 SHA256SUMS 失败（${base}/SHA256SUMS），已保留现状。"
    dc_cleanup_tmp
    return 1
  fi
  if ! curl "${curl_args[@]}" --output "$staged" "${base}/${asset}"; then
    warn "下载 ${asset} 失败（${base}/${asset}），已保留现状。"
    dc_cleanup_tmp
    return 1
  fi

  local line=''
  while IFS= read -r line || [[ -n "$line" ]]; do
    if [[ "$line" =~ ^[0-9A-Fa-f]{64}\ \ ${asset}$ ]]; then
      sum_line=$line
      match_count=$((match_count + 1))
    fi
  done <"$sums_file"

  if (( match_count != 1 )); then
    warn "SHA256SUMS 校验行匹配异常（期望 1 行 ${asset}，实际 ${match_count} 行），已中止安装并保留现状。"
    dc_cleanup_tmp
    return 1
  fi

  if ! (cd -- "$dc_tmp" && printf '%s\n' "$sum_line" | sha256sum -c - >/dev/null 2>&1); then
    warn "${asset} SHA-256 校验失败，已中止安装并保留现状。"
    dc_cleanup_tmp
    return 1
  fi

  if ! chmod 0755 -- "$staged"; then
    warn '无法为暂存二进制设置可执行权限，已中止安装并保留现状。'
    dc_cleanup_tmp
    return 1
  fi

  if ver_out=$("$staged" --version 2>&1); then
    ver_rc=0
  else
    ver_rc=$?
  fi
  if (( ver_rc != 0 )) || [[ "$ver_out" != *"domain-check Go v${SCRIPT_VERSION} ("* ]]; then
    warn "暂存二进制版本校验失败（期望包含 domain-check Go v${SCRIPT_VERSION} (），已中止安装并保留现状。"
    dc_cleanup_tmp
    return 1
  fi

  if [[ -L "$bin" ]]; then
    warn "${bin} 在安装前变为符号链接，已拒绝覆盖并保留现状。"
    dc_cleanup_tmp
    return 1
  fi
  if ! mv -f -- "$staged" "$bin"; then
    warn "原子替换 ${bin} 失败，已保留现状。"
    dc_cleanup_tmp
    return 1
  fi

  dc_cleanup_tmp
  log "已安装并校验 domain-check v${SCRIPT_VERSION}（${bin}）。"
  return 0
}

dc_uninstall_binary() {
  local bin='' bin_dir=''
  bin=$(dc_bin_path)
  if [[ -z "$bin" || "$bin" == *$'\n'* ]]; then
    warn 'DOMAIN_CHECK_BIN 路径无效，已取消卸载。'
    return 1
  fi
  if [[ -L "$bin" ]]; then
    warn "${bin} 是符号链接，已拒绝删除。"
    return 1
  fi
  if [[ ! -e "$bin" ]]; then
    log "domain-check 当前未安装（${bin} 不存在）。"
    return 0
  fi
  if [[ ! -f "$bin" ]]; then
    warn "${bin} 不是普通文件，已拒绝删除。"
    return 1
  fi
  if ! ask_yes_no "确认卸载 ${bin}？（保留 HTML 历史报告）" false; then
    log '已取消卸载 domain-check。'
    return 0
  fi
  if [[ "$bin" == '/usr/local/bin/domain-check' && $EUID -ne 0 ]]; then
    warn "卸载 ${bin} 需要 root 权限。"
    return 1
  fi
  if [[ "$bin" == */* ]]; then
    bin_dir=${bin%/*}
    [[ -n "$bin_dir" ]] || bin_dir='/'
  else
    bin_dir='.'
  fi
  if [[ ! -w "$bin_dir" ]]; then
    warn "目标目录不可写，无法卸载 ${bin}。"
    return 1
  fi
  if [[ -L "$bin" || ! -f "$bin" ]]; then
    warn "${bin} 状态已变化，已拒绝删除。"
    return 1
  fi
  if ! rm -f -- "$bin" || [[ -e "$bin" || -L "$bin" ]]; then
    warn "卸载 ${bin} 失败。"
    return 1
  fi
  log "已卸载 domain-check（${bin}），历史 HTML 报告已保留（${HOME:-~}/domain-check-logs）。"
  return 0
}

dc_valid_domain() {
  local domain=$1 label=''
  local -a labels=()
  local LC_ALL=C
  (( ${#domain} >= 3 && ${#domain} <= 253 )) || return 1
  [[ "$domain" == *.* && "$domain" != .* && "$domain" != *. && "$domain" != *..* ]] || return 1
  [[ "$domain" =~ ^[a-z0-9.-]+$ ]] || return 1
  [[ "$domain" =~ [^0-9.] ]] || return 1
  local IFS='.'
  read -r -a labels <<<"$domain"
  for label in "${labels[@]}"; do
    (( ${#label} >= 1 && ${#label} <= 63 )) || return 1
    [[ "$label" != -* && "$label" != *- ]] || return 1
  done
  return 0
}

dc_format_invalid_token() {
  local raw=$1 truncated='' out='' dc_ch='' i=0 len=0 byte=0
  local LC_ALL=C.UTF-8
  if (( ${#raw} > 80 )); then
    truncated="${raw:0:80}..."
  else
    truncated=$raw
  fi
  LC_ALL=C
  len=${#truncated}
  for (( i = 0; i < len; i++ )); do
    dc_ch=${truncated:i:1}
    if [[ "$dc_ch" == [[:cntrl:]] ]]; then
      printf -v byte '%d' "'$dc_ch"
      printf -v dc_ch '\\x%02x' "$byte"
    elif [[ "$dc_ch" == "\\" || "$dc_ch" == '"' ]]; then
      dc_ch="\\$dc_ch"
    fi
    out+=$dc_ch
  done
  printf '"%s"' "$out"
}

dc_parse_domains() {
  local raw=$1
  DC_PARSED_DOMAINS=()
  DC_PARSE_ERROR=''
  local -a invalid_tokens=() segs=()
  local -A seen=()
  local cleaned='' chunk='' lower='' host='' seg='' orig_seg=''

  cleaned=${raw//，/$'\n'}
  cleaned=${cleaned//,/$'\n'}
  cleaned=${cleaned//$'\r'/$'\n'}
  cleaned=${cleaned//$'\t'/$'\n'}
  cleaned=${cleaned// /$'\n'}

  while IFS= read -r chunk; do
    chunk=$(pb_trim "$chunk")
    [[ -n "$chunk" ]] || continue
    lower=${chunk,,}
    if [[ "$lower" == http://* || "$lower" == https://* ]]; then
      host=${lower#http://}
      host=${host#https://}
      host=${host%%/*}
      host=${host%%\?*}
      host=${host%%#*}
      if [[ "$lower" == https://* ]]; then
        host=${host%:443}
      else
        host=${host%:80}
      fi
      host=${host%.}
      if [[ -z "$host" ]] || ! dc_valid_domain "$host"; then
        invalid_tokens+=("$chunk")
      elif [[ -z "${seen[$host]+x}" ]]; then
        seen[$host]=1
        DC_PARSED_DOMAINS+=("$host")
      fi
    else
      local bare=${lower%%\?*}
      bare=${bare%%#*}
      segs=()
      IFS='/' read -r -a segs <<<"$bare"
      for seg in "${segs[@]}"; do
        seg=$(pb_trim "$seg")
        [[ -n "$seg" ]] || continue
        orig_seg=$seg
        if [[ -z "$seg" ]] || ! dc_valid_domain "$seg"; then
          invalid_tokens+=("$orig_seg")
        elif [[ -z "${seen[$seg]+x}" ]]; then
          seen[$seg]=1
          DC_PARSED_DOMAINS+=("$seg")
        fi
      done
    fi
  done <<<"$cleaned"

  if (( ${#invalid_tokens[@]} > 0 )); then
    local shown='' dc_idx=0 limit=${#invalid_tokens[@]}
    if (( limit > 5 )); then limit=5; fi
    for (( dc_idx = 0; dc_idx < limit; dc_idx++ )); do
      if (( dc_idx > 0 )); then shown+='、'; fi
      shown+=$(dc_format_invalid_token "${invalid_tokens[dc_idx]}")
    done
    if (( ${#invalid_tokens[@]} > 5 )); then
      shown+=" 等共 ${#invalid_tokens[@]} 项"
    fi
    DC_PARSED_DOMAINS=()
    DC_PARSE_ERROR="包含非法域名：${shown}"
    return 1
  fi

  if (( ${#DC_PARSED_DOMAINS[@]} == 0 )); then
    DC_PARSE_ERROR='未解析到有效域名，请重新输入。'
    return 1
  fi

  if (( ${#DC_PARSED_DOMAINS[@]} > 10000 )); then
    DC_PARSED_DOMAINS=()
    DC_PARSE_ERROR='域名数量超过上限（最多 10000 个）。'
    return 1
  fi
  return 0
}

dc_validate_domain_file() {
  local path=$1
  if [[ -z "$path" ]]; then
    printf '文件路径不能为空。\n' >/dev/tty
    return 1
  fi
  if [[ "$path" == *$'\n'* ]]; then
    printf '文件路径不能包含换行符。\n' >/dev/tty
    return 1
  fi
  if [[ "$path" == '-' ]]; then
    printf '请输入普通文本文件路径，不能为 -。\n' >/dev/tty
    return 1
  fi
  if [[ -d "$path" ]]; then
    printf '目标路径是目录而非文本文件：%s\n' "$(dc_format_invalid_token "$path")" >/dev/tty
    return 1
  fi
  if [[ ! -f "$path" ]]; then
    printf '文件不存在或不是普通文件：%s\n' "$(dc_format_invalid_token "$path")" >/dev/tty
    return 1
  fi
  if [[ ! -r "$path" ]]; then
    printf '文件不可读：%s\n' "$(dc_format_invalid_token "$path")" >/dev/tty
    return 1
  fi
  return 0
}

dc_ensure_ready_interactive() {
  local bin='' state='' ver=''
  bin=$(dc_bin_path)
  state=$(dc_installed_state)
  case "$state" in
    invalid)
      warn 'DOMAIN_CHECK_BIN 路径无效。'
      return 1 ;;
    symlink)
      warn "${bin} 是符号链接，已拒绝使用。"
      return 1 ;;
    missing)
      dc_install_or_update || return 1
      return 0 ;;
    latest:*)
      return 0 ;;
    outdated:*)
      ver=${state#outdated:}
      if ask_yes_no "检测到当前版本为 ${ver}，是否更新到 v${SCRIPT_VERSION}？" false; then
        if ! dc_install_or_update; then
          warn "更新失败，将继续使用当前版本（${ver}）。"
        fi
      fi
      if [[ -L "$bin" || ! -f "$bin" || ! -x "$bin" ]]; then
        warn "当前二进制不可执行：${bin}"
        return 1
      fi
      return 0 ;;
  esac
}

dc_exec_stdin_domains() {
  local concurrency=${1:-} ready_concurrency=${2:-}
  local bin='' payload='' rc=0
  local -a env_args=()
  bin=$(dc_bin_path)
  if [[ -L "$bin" || ! -f "$bin" || ! -x "$bin" ]]; then
    warn "domain-check 不可用：${bin}"
    return 1
  fi
  printf -v payload '%s\n' "${DC_PARSED_DOMAINS[@]}"
  payload=${payload%$'\n'}
  if [[ -n "$concurrency" ]]; then env_args+=("DOMAIN_CHECK_CONCURRENCY=$concurrency"); fi
  if [[ -n "$ready_concurrency" ]]; then env_args+=("DOMAIN_CHECK_READY_CONCURRENCY=$ready_concurrency"); fi
  if (( ${#env_args[@]} > 0 )); then
    if env "${env_args[@]}" "$bin" --file - <<<"$payload"; then
      rc=0
    else
      rc=$?
    fi
  else
    if "$bin" --file - <<<"$payload"; then
      rc=0
    else
      rc=$?
    fi
  fi
  if (( rc == 0 )); then
    log '域名检测已完成（全部通过或仅含提示）。'
  elif (( rc == 1 )); then
    log '域名检测已完成（部分域名未通过，请查看上方表格与明细）。'
  else
    warn "域名检测异常结束（退出码 ${rc}）。"
  fi
  return 0
}

dc_exec_file_domains() {
  local file_path=$1 concurrency=${2:-} ready_concurrency=${3:-}
  local bin='' rc=0
  local -a env_args=()
  bin=$(dc_bin_path)
  if [[ -L "$bin" || ! -f "$bin" || ! -x "$bin" ]]; then
    warn "domain-check 不可用：${bin}"
    return 1
  fi
  if [[ -n "$concurrency" ]]; then env_args+=("DOMAIN_CHECK_CONCURRENCY=$concurrency"); fi
  if [[ -n "$ready_concurrency" ]]; then env_args+=("DOMAIN_CHECK_READY_CONCURRENCY=$ready_concurrency"); fi
  if (( ${#env_args[@]} > 0 )); then
    if env "${env_args[@]}" "$bin" --file "$file_path"; then
      rc=0
    else
      rc=$?
    fi
  else
    if "$bin" --file "$file_path"; then
      rc=0
    else
      rc=$?
    fi
  fi
  if (( rc == 0 )); then
    log '域名检测已完成（全部通过或仅含提示）。'
  elif (( rc == 1 )); then
    log '域名检测已完成（部分域名未通过，请查看上方表格与明细）。'
  else
    warn "域名检测异常结束（退出码 ${rc}）。"
  fi
  return 0
}

dc_show_post_run_box() {
  local title=$1
  if ui_tty_writable; then
    ui_use_target tty
    {
      printf '\n'
      ui_box_top "$title"
      ui_menu_item 1 '回到主菜单'
      ui_menu_item 2 '回到子菜单'
      ui_menu_item 3 '退出' "$C_DIM"
      ui_box_bottom
    } >/dev/tty
    ui_use_target out
  fi
}

dc_post_run_menu() {
  local title=$1 choice=''
  dc_show_post_run_box "$title"
  pb_read_choice '请选择 [1-3]: ' choice 1 3
  case "$choice" in
    1) DC_NEXT_ACTION='main' ;;
    2) DC_NEXT_ACTION='submenu' ;;
    3) DC_NEXT_ACTION='exit' ;;
  esac
}

dc_manual_input_truncated() {
  local raw=$1
  local LC_ALL=C
  (( ${#raw} >= 4095 ))
}

dc_read_domains_loop() {
  local raw=''
  while true; do
    read_tty '请输入域名（支持 /、空格或逗号分隔，自动去除 https://，输入 0 返回）: ' raw
    if dc_manual_input_truncated "$raw"; then
      printf '输入达到终端单行上限（4095 字节），粘贴可能已被截断，请改用「2. 高级检测 → 从文本文件读取列表」。\n' >/dev/tty
      continue
    fi
    raw=$(pb_trim "$raw")
    if [[ -z "$raw" ]]; then
      printf '输入不能为空，请输入域名或输入 0 返回。\n' >/dev/tty
      continue
    fi
    if [[ "$raw" == '0' ]]; then
      return 1
    fi
    if dc_parse_domains "$raw"; then
      return 0
    fi
    printf '%s，请重新输入。\n' "$DC_PARSE_ERROR" >/dev/tty
  done
}

dc_run_manual_loop() {
  local concurrency=${1:-} ready_concurrency=${2:-} raw=''
  while true; do
    dc_exec_stdin_domains "$concurrency" "$ready_concurrency"
    dc_show_post_run_box '域名检测已结束'
    while true; do
      read_tty '请选择 [1-3] 或直接输入域名继续检测: ' raw
      if dc_manual_input_truncated "$raw"; then
        printf '输入达到终端单行上限（4095 字节），粘贴可能已被截断，请改用「2. 高级检测 → 从文本文件读取列表」。\n' >/dev/tty
        continue
      fi
      raw=$(pb_trim "$raw")
      if [[ -z "$raw" ]]; then
        printf '输入不能为空，请选择 1-3 或直接输入域名。\n' >/dev/tty
        continue
      fi
      case "$raw" in
        1) DC_NEXT_ACTION='main'; return 0 ;;
        2) DC_NEXT_ACTION='submenu'; return 0 ;;
        3) DC_NEXT_ACTION='exit'; return 0 ;;
        *)
          if dc_parse_domains "$raw"; then
            break
          fi
          printf '无效选择或非法域名（%s），请重新输入。\n' "$DC_PARSE_ERROR" >/dev/tty ;;
      esac
    done
  done
}

dc_flow_quick() {
  if ! dc_ensure_ready_interactive; then
    DC_NEXT_ACTION='submenu'
    return 0
  fi
  if ! dc_read_domains_loop; then
    DC_NEXT_ACTION='submenu'
    return 0
  fi
  dc_run_manual_loop '' ''
}

dc_read_concurrency() {
  local title=$1 default_label=$2 custom_label=$3 custom_prompt=$4 default_val=$5 out_var=$6
  local choice='' raw=''
  if ui_tty_writable; then
    ui_use_target tty
    {
      printf '\n'
      ui_box_top "$title"
      ui_menu_item 1 "$default_label"
      ui_menu_item 2 "$custom_label"
      ui_menu_item 0 '返回上级菜单' "$C_DIM"
      ui_box_bottom
    } >/dev/tty
    ui_use_target out
  fi
  pb_read_choice '请选择 [0-2]: ' choice 0 2
  case "$choice" in
    0) return 1 ;;
    1) printf -v "${out_var?}" '%s' "$default_val"; return 0 ;;
    2)
      while true; do
        read_tty "$custom_prompt" raw
        raw=$(pb_trim "$raw")
        if [[ -z "$raw" ]]; then
          printf '输入不能为空，请输入 1-256 之间的整数。\n' >/dev/tty
          continue
        fi
        if pb_uint_in_range "$raw" 1 256; then
          printf -v "${out_var?}" '%s' "$(pb_normalize_uint "$raw")"
          return 0
        fi
        printf '并发数无效，请输入 1-256 之间的整数。\n' >/dev/tty
      done ;;
  esac
}

dc_flow_advanced() {
  local choice='' source_mode='' concurrency='24' ready_concurrency='4' raw='' file_path=''
  if ! dc_ensure_ready_interactive; then
    DC_NEXT_ACTION='submenu'
    return 0
  fi

  if ui_tty_writable; then
    ui_use_target tty
    {
      printf '\n'
      ui_box_top '高级检测 · 选择域名来源'
      ui_menu_item 1 '手动输入域名'
      ui_menu_item 2 '从文本文件读取（每行一个，支持 # 注释）'
      ui_menu_item 0 '返回上级菜单' "$C_DIM"
      ui_box_bottom
    } >/dev/tty
    ui_use_target out
  fi
  pb_read_choice '请选择 [0-2]: ' choice 0 2
  if [[ "$choice" == '0' ]]; then
    DC_NEXT_ACTION='submenu'
    return 0
  fi
  source_mode=$choice

  if ! dc_read_concurrency \
      '高级检测 · 设置总并发数' \
      '使用默认（24 并发）' \
      '自定义总并发（1-256）' \
      '请输入总并发数（1-256）: ' \
      '24' concurrency; then
    DC_NEXT_ACTION='submenu'
    return 0
  fi

  if ! dc_read_concurrency \
      '高级检测 · 设置 READY 并发数' \
      '使用默认（4 并发）' \
      '自定义 READY 并发（1-256）' \
      '请输入 READY 并发数（1-256）: ' \
      '4' ready_concurrency; then
    DC_NEXT_ACTION='submenu'
    return 0
  fi

  if [[ "$source_mode" == '1' ]]; then
    if ! dc_read_domains_loop; then
      DC_NEXT_ACTION='submenu'
      return 0
    fi
    dc_run_manual_loop "$concurrency" "$ready_concurrency"
    return 0
  fi

  while true; do
    read_tty '请输入域名文本文件路径（输入 0 返回）: ' raw
    raw=$(pb_trim "$raw")
    if [[ -z "$raw" ]]; then
      printf '输入不能为空，请输入域名文本文件路径或输入 0 返回。\n' >/dev/tty
      continue
    fi
    if [[ "$raw" == '0' ]]; then
      DC_NEXT_ACTION='submenu'
      return 0
    fi
    if dc_validate_domain_file "$raw"; then
      file_path=$raw
      break
    fi
  done

  while true; do
    dc_exec_file_domains "$file_path" "$concurrency" "$ready_concurrency"
    dc_show_post_run_box '域名检测已结束'
    while true; do
      read_tty '请选择 [1-3] 或直接输入新的域名文件路径继续检测: ' raw
      raw=$(pb_trim "$raw")
      if [[ -z "$raw" ]]; then
        printf '输入不能为空，请选择 1-3 或输入新的域名文件路径。\n' >/dev/tty
        continue
      fi
      case "$raw" in
        1) DC_NEXT_ACTION='main'; return 0 ;;
        2) DC_NEXT_ACTION='submenu'; return 0 ;;
        3) DC_NEXT_ACTION='exit'; return 0 ;;
        *)
          if dc_validate_domain_file "$raw"; then
            file_path=$raw
            break
          fi ;;
      esac
    done
  done
}

dc_format_bytes() {
  local bytes=$1 whole=0 tenth=0
  if [[ ! "$bytes" =~ ^[0-9]+$ ]]; then
    printf '%s B' "$bytes"
    return 0
  fi
  if (( bytes < 1024 )); then
    printf '%s B' "$bytes"
  elif (( bytes < 1048576 )); then
    whole=$(( bytes / 1024 ))
    tenth=$(( (bytes % 1024) * 10 / 1024 ))
    printf '%d.%d KiB' "$whole" "$tenth"
  else
    whole=$(( bytes / 1048576 ))
    tenth=$(( (bytes % 1048576) * 10 / 1048576 ))
    printf '%d.%d MiB' "$whole" "$tenth"
  fi
}

dc_flow_reports() {
  local home_dir=${HOME:-} log_dir='' f='' base='' mtime='' size='' human_size=''
  local -a entries=() sorted=()
  local count=0 dc_idx=0

  if [[ -z "$home_dir" || "$home_dir" != /* || "$home_dir" == *$'\n'* ]]; then
    warn '当前 HOME 路径无效，无法读取 HTML 检测报告目录。'
    dc_post_run_menu 'HTML 报告查看已结束'
    return 0
  fi

  local norm_home=''
  norm_home=$(pb_normalize_dir_path "$home_dir")
  if [[ "$norm_home" == '/' ]]; then
    log_dir='/domain-check-logs'
  else
    log_dir="${norm_home}/domain-check-logs"
  fi
  if pb_path_has_symlink_component "$log_dir"; then
    warn "检测到报告目录包含符号链接或非法路径，已拒绝读取：${log_dir}"
    dc_post_run_menu 'HTML 报告查看已结束'
    return 0
  fi

  if [[ ! -e "$log_dir" ]]; then
    if ui_tty_writable; then
      ui_use_target tty
      {
        printf '\n'
        ui_box_top '最近 HTML 检测报告'
        ui_box_line "当前暂无 HTML 检测报告（目录尚未创建：${log_dir}）。"
        ui_box_bottom
      } >/dev/tty
      ui_use_target out
    fi
    dc_post_run_menu 'HTML 报告查看已结束'
    return 0
  fi

  if [[ ! -d "$log_dir" ]]; then
    warn "报告路径不是目录：${log_dir}"
    dc_post_run_menu 'HTML 报告查看已结束'
    return 0
  fi

  shopt -s nullglob
  for f in "$log_dir"/domain-check-*.html; do
    [[ ! -L "$f" && -f "$f" ]] || continue
    base=${f##*/}
    [[ "$base" != *$'\n'* ]] || continue
    mtime=$(stat -c '%Y' -- "$f" 2>/dev/null) || continue
    size=$(stat -c '%s' -- "$f" 2>/dev/null) || continue
    entries+=("${mtime}"$'\t'"${size}"$'\t'"${base}")
  done
  shopt -u nullglob

  if (( ${#entries[@]} > 0 )); then
    while IFS=$'\t' read -r mtime size base; do
      [[ -n "$base" ]] || continue
      count=$((count + 1))
      if (( count <= 10 )); then
        sorted+=("${size}"$'\t'"${base}")
      fi
    done < <(printf '%s\n' "${entries[@]}" | LC_ALL=C sort -t $'\t' -k1,1nr -k3,3r)
  fi

  if ui_tty_writable; then
    ui_use_target tty
    {
      printf '\n'
      ui_box_top '最近 HTML 检测报告（最多 10 份）'
      ui_box_kv '报告目录 : ' "$log_dir"
      ui_box_sep
      if (( ${#sorted[@]} == 0 )); then
        ui_box_line '当前暂无 HTML 检测报告。'
      else
        for (( dc_idx = 0; dc_idx < ${#sorted[@]}; dc_idx++ )); do
          size=${sorted[dc_idx]%%$'\t'*}
          base=${sorted[dc_idx]#*$'\t'}
          human_size=$(dc_format_bytes "$size")
          ui_box_line "$((dc_idx + 1)). ${base}（${human_size}）"
        done
      fi
      ui_box_bottom
    } >/dev/tty
    ui_use_target out
  fi

  dc_post_run_menu 'HTML 报告查看已结束'
}

dc_emit_status_kv() {
  local bin='' state='' ver=''
  bin=$(dc_bin_path)
  state=$(dc_installed_state)
  case "$state" in
    missing)
      ui_box_kv '当前状态 : ' "未安装（开始检测时自动下载校验 v$SCRIPT_VERSION）" true ;;
    latest:*)
      ui_box_kv '当前状态 : ' "已安装 v$SCRIPT_VERSION（${bin}）" ;;
    outdated:*)
      ver=${state#outdated:}
      ui_box_kv '当前状态 : ' "已安装 ${ver}（可更新至 v$SCRIPT_VERSION）" true ;;
    symlink)
      ui_box_kv '当前状态 : ' "异常（${bin} 为符号链接，已拒绝使用）" true ;;
    *)
      ui_box_kv '当前状态 : ' '异常（DOMAIN_CHECK_BIN 路径无效）' true ;;
  esac
}

dc_flow_manage() {
  local choice=''
  if ui_tty_writable; then
    ui_use_target tty
    {
      printf '\n'
      ui_box_top '安装 / 更新 / 卸载 domain-check'
      dc_emit_status_kv
      ui_box_sep
      ui_menu_item 1 "安装 / 更新到 v$SCRIPT_VERSION（校验 SHA256SUMS）"
      ui_menu_item 2 '卸载 domain-check（保留 HTML 历史报告）'
      ui_menu_item 0 '返回上级菜单' "$C_DIM"
      ui_box_bottom
    } >/dev/tty
    ui_use_target out
  fi
  pb_read_choice '请选择 [0-2]: ' choice 0 2
  case "$choice" in
    0) DC_NEXT_ACTION='submenu'; return 0 ;;
    1)
      dc_install_or_update || true
      dc_post_run_menu 'domain-check 安装/更新已结束' ;;
    2)
      dc_uninstall_binary || true
      dc_post_run_menu 'domain-check 卸载已结束' ;;
  esac
}

run_domain_check_menu() {
  local choice=''
  while true; do
    DC_NEXT_ACTION=''
    if ui_tty_writable; then
      ui_use_target tty
      {
        printf '\n'
        ui_box_top '域名检测（TLS 1.3 / X25519 / H2）'
        dc_emit_status_kv
        ui_box_sep
        ui_menu_item 1 '检测域名（默认 24 并发）'
        ui_menu_item 2 '高级检测（自定义并发 / 从文件读取列表）'
        ui_menu_item 3 '查看最近 HTML 检测报告'
        ui_menu_item 4 '安装 / 更新 / 卸载 domain-check'
        ui_menu_item 0 '返回主菜单' "$C_DIM"
        ui_box_bottom
      } >/dev/tty
      ui_use_target out
    fi
    pb_read_choice '请选择 [0-4]: ' choice 0 4
    case "$choice" in
      0) INSTALL_MODE=''; return 0 ;;
      1) dc_flow_quick ;;
      2) dc_flow_advanced ;;
      3) dc_flow_reports ;;
      4) dc_flow_manage ;;
    esac
    case "$DC_NEXT_ACTION" in
      main) INSTALL_MODE=''; return 0 ;;
      exit) return 1 ;;
      *) continue ;;
    esac
  done
}

run_domain_check_cli() {
  local bin='' rc=0
  bin=$(dc_bin_path)
  if [[ -z "$bin" || "$bin" == *$'\n'* ]]; then
    warn 'DOMAIN_CHECK_BIN 路径无效。'
    return 1
  fi
  if [[ -L "$bin" ]]; then
    warn "${bin} 是符号链接，已拒绝执行。"
    return 1
  fi
  if [[ ! -f "$bin" || ! -x "$bin" ]]; then
    dc_install_or_update || return 1
  fi
  if [[ -L "$bin" || ! -f "$bin" || ! -x "$bin" ]]; then
    warn "domain-check 不可执行：${bin}"
    return 1
  fi
  if "$bin" "$@"; then
    rc=0
  else
    rc=$?
  fi
  return "$rc"
}

select_component_mode() {
  local choice=''
  while true; do
    if ui_tty_writable; then
      ui_use_target tty
      {
        printf '\n'
        ui_box_top '组件安装/更新'
        ui_menu_item 1 '仅安装/更新 SmartDNS'
        ui_menu_item 2 '安装/升级 sing-box'
        ui_menu_item 3 '仅安装/更新 Fail2ban'
        ui_menu_item 4 '仅更新系统'
        ui_menu_item 0 '返回主菜单' "$C_DIM"
        ui_box_bottom
      } >/dev/tty
      ui_use_target out
    fi
    read_tty '请选择 [0-4]: ' choice
    choice=$(pb_trim "$choice")
    if [[ -z "$choice" ]]; then
      printf '输入不能为空，请输入 0-4 之间的编号。\n' >/dev/tty
      continue
    fi
    case "$choice" in
      1) INSTALL_MODE=smartdns; return 0 ;;
      2) INSTALL_MODE=singbox; return 0 ;;
      3) INSTALL_MODE=fail2ban; return 0 ;;
      4) INSTALL_MODE=update; return 0 ;;
      0) INSTALL_MODE=''; return 1 ;;
      *) printf '无效选择，请输入 0-4 之间的编号。\n' >/dev/tty ;;
    esac
  done
}

select_install_mode() {
  [[ -z "$INSTALL_MODE" ]] || return 0
  local choice=''
  while true; do
    if ui_tty_writable; then
      ui_use_target tty
      {
        printf '\n'
        ui_box_top "404-tool · debian-init.sh v$SCRIPT_VERSION"
        ui_menu_item 1 '快速初始化'
        ui_menu_item 2 '自定义初始化'
        ui_menu_item 3 '域名检测（TLS 1.3 / X25519 / H2）'
        ui_menu_item 4 'Google 地区检测'
        ui_menu_item 5 '双机协议测速（TCP / UDP 链路基准）'
        ui_menu_item 6 '组件安装/更新（SmartDNS / sing-box / Fail2ban / 系统）'
        ui_menu_item 7 '系统清理'
        ui_menu_item 8 '安全加固（体检 → 建议 → 确认后执行）' "$C_YELLOW"
        ui_menu_item 9 '重装为官方 Debian 13（会清空整机）' "${C_BOLD}${C_RED}"
        ui_menu_item 0 '退出' "$C_DIM"
        ui_box_bottom
      } >/dev/tty
      ui_use_target out
    fi
    read_tty '请选择 [0-9]: ' choice
    choice=$(pb_trim "$choice")
    if [[ -z "$choice" ]]; then
      printf '输入不能为空，请输入 0-9 之间的编号。\n' >/dev/tty
      continue
    fi
    case "$choice" in
      1) INSTALL_MODE=quick; return 0 ;;
      2) INSTALL_MODE=custom; return 0 ;;
      3) INSTALL_MODE='domain-check'; return 0 ;;
      4) INSTALL_MODE=google-region; return 0 ;;
      5) INSTALL_MODE='protocol-benchmark'; return 0 ;;
      6)
        if select_component_mode; then
          return 0
        fi
        ;;
      7) INSTALL_MODE=cleanup; return 0 ;;
      8) INSTALL_MODE=hardening; return 0 ;;
      9) INSTALL_MODE=reinstall; return 0 ;;
      0) exit 0 ;;
      *) printf '无效选择，请输入 0-9 之间的编号。\n' >/dev/tty ;;
    esac
  done
}

collect_custom_phase_choice() {
  local choice=''
  while true; do
    if ui_tty_writable; then
      ui_use_target tty
      {
        printf '\n'
        ui_box_top '选择基础工具安装后的流程'
        ui_menu_item 1 '继续完整初始化'
        ui_menu_item 2 '完成基础工具后退出，用于测试 IP、线路和基础环境'
        ui_box_bottom
      } >/dev/tty
      ui_use_target out
    fi
    read_tty '请选择 [1-2]: ' choice
    case "$choice" in
      1) return 0 ;;
      2) BASE_ONLY=true; return 0 ;;
      *) printf '无效选择。\n' >/dev/tty ;;
    esac
  done
}

ensure_key_validation_dependency() {
  command -v ssh-keygen >/dev/null 2>&1 && return 0
  CURRENT_STEP='安装公钥验证所需的最小依赖'
  wait_for_package_manager
  apt_get update
  apt_get install -y --no-install-recommends openssh-client
  command -v ssh-keygen >/dev/null || die '安装后仍缺少 ssh-keygen。'
}

ensure_port_validation_dependency() {
  command -v ss >/dev/null 2>&1 && return 0
  wait_for_package_manager
  apt_get update
  apt_get install -y --no-install-recommends iproute2
  command -v ss >/dev/null || die '缺少 ss，无法检查 SSH 端口。'
}

check_ssh_change_prerequisites() {
  systemctl is-active --quiet ssh.service || die 'ssh.service 未运行。'
  [[ -f "$SSH_MAIN" && ! -L "$SSH_MAIN" ]] || die "$SSH_MAIN 必须是普通文件。"
  [[ ! -L "$SSH_DIR" ]] || die "$SSH_DIR 不能是符号链接。"
  reject_symlink "$SSH_DROPIN"
  if systemctl is-active --quiet ssh.socket 2>/dev/null; then die '检测到 ssh.socket 激活；为避免锁死，请先转换为 ssh.service 后再运行。'; fi
  ssh_port_available "$SSH_PORT" || die "$SSH_PORT/tcp 已被占用或无法检查。"
}

collect_initialization_config() {
  CURRENT_STEP='收集初始化配置'
  case "$INSTALL_MODE" in
    quick) collect_quick_choices; collect_choices ;;
    custom)
      collect_custom_phase_choice
      collect_choices
      if [[ "$BASE_ONLY" == false ]]; then collect_network_choice; fi
      if ask_yes_no '是否开启 Debian 自动安全更新？' true; then AUTO_SECURITY=true; else AUTO_SECURITY=false; fi
      ;;
  esac
  if [[ "$BASE_ONLY" == false ]]; then
    if [[ "$NETWORK_REQUEST" == ipv4 ]] && ssh_session_uses_ipv6; then
      die '当前 SSH 会话正在通过 IPv6；请用 IPv4 SSH 登录后再关闭 IPv6。'
    fi
    if [[ "$PRESERVE_SSH" == false ]]; then
      ensure_port_validation_dependency
      ensure_key_validation_dependency
      collect_public_key
      check_ssh_change_prerequisites
      confirm_ssh_listener_change
    fi
    collect_ipv6_boot_policy
  fi
  collect_swap_choice
  print_initialization_summary
  # --base-only historically supports automation without a terminal confirmation.
  if [[ "$INSTALL_MODE" != base ]]; then
    ask_yes_no '确认以上配置并开始自动安装？' true || die '用户取消，未开始初始化。'
  fi
  CONFIG_CONFIRMED=true
}

print_initialization_summary() {
  local ssh="端口 $SSH_PORT/tcp；备用 22=$KEEP_SSH_22" key='使用已验证的新公钥' network=$NETWORK_REQUEST
  if [[ "$REUSE_PUBLIC_KEY" == true ]]; then key='复用已确认的公钥'; fi
  if [[ "$PRESERVE_SSH" == true ]]; then ssh='保留原有监听、认证及 UFW'; key='保留原有公钥'; fi
  if [[ "$BASE_ONLY" == true ]]; then ssh='不配置'; key='不配置'; network='不修改'; fi
  ui_use_target out
  printf '\n'
  ui_box_top '本次执行配置'
  ui_box_line "模式：${INSTALL_MODE}；仅基础工具：${BASE_ONLY}"
  ui_box_line "SSH：${ssh}"
  if [[ -n "$DELETE_KEY_FINGERPRINTS" ]]; then
    local label
    ui_box_line "公钥：复用已有公钥，删除 ${#DELETE_KEY_LABELS[@]} 把（确认后执行）"
    for label in "${DELETE_KEY_LABELS[@]}"; do ui_box_line "  删除：$label"; done
  else
    ui_box_line "公钥：${key}"
  fi
  ui_box_line "网络：${network}"
  ui_box_line "full-upgrade：${DO_FULL_UPGRADE}；Swap：${SWAP_CONFIRMED_MIB}MiB（0 表示不创建）"
  ui_box_line "自动安全更新：${AUTO_SECURITY}"
  if [[ "$NETWORK_REQUEST" == auto && "$BASE_ONLY" == false ]]; then
    case "$IPV6_BOOT_STATE:$IPV6_RESTORE_CHOICE" in
      off:restore) ui_box_line "重启后 IPv6：将被现有配置关闭；选择恢复，写入 ${NETWORK_SYSCTL} 覆盖，不改原文件" ;;
      off:keep) ui_box_line '重启后 IPv6：将被现有配置关闭；保留，Auto 按 ipv4 处理' ;;
      kernel-off:*) ui_box_line '重启后 IPv6：内核已禁用，按 ipv4 处理' ;;
      pending:*) ui_box_line '重启后 IPv6：迁移脚本旧策略后复查' ;;
    esac
  fi
  if [[ "$BASE_ONLY" == false ]]; then
    ui_box_line "DNS：SmartDNS 仅监听 127.0.0.1:53；resolv.conf 备用 ${FALLBACK_DNS}"
  fi
  ui_box_bottom
}

install_component_dependencies() {
  CURRENT_STEP='安装组件依赖'
  wait_for_package_manager
  apt_get update
  case "$INSTALL_MODE" in
    smartdns) apt_get install -y ca-certificates curl dnsutils iproute2 util-linux e2fsprogs ;;
    singbox) apt_get install -y ca-certificates curl gnupg util-linux e2fsprogs ;;
  esac
}

run_smartdns_only() {
  install_component_dependencies
  # Only select the DNS answer/upstream family; do not toggle the host IPv6 stack.
  case "$NETWORK_REQUEST" in
    ipv4) NETWORK_STACK=ipv4 ;;
    dual) NETWORK_STACK=dual ;;
    auto) detect_ipv6_stack; log "Selected Network Stack: $NETWORK_STACK" ;;
  esac
  backup_dns_state
  DNS_TX=true
  install_and_configure_smartdns
  configure_system_dns
  log "SmartDNS 完成：网络=$NETWORK_STACK（策略 $NETWORK_REQUEST）；上游=$SMARTDNS_TRANSPORT；备份=$BACKUP_DIR"
  if [[ "$EARLY_DNS_FIXED" == true ]]; then log "已提前修复系统 DNS，原文件备份在 $EARLY_DNS_BACKUP"; fi
}

run_singbox_only() {
  install_component_dependencies
  remove_legacy_network_stack_state
  upgrade_sing_box
}

run_fail2ban_only() {
  CURRENT_STEP='安装 Fail2ban 依赖'
  local action=nftables package installed fresh=false
  local -a packages=(fail2ban python3-systemd) missing=()
  if fail2ban_ufw_active; then action=ufw; else packages+=(nftables); fi
  for package in "${packages[@]}"; do
    installed=$(dpkg-query -W -f='${Status}' "$package" 2>/dev/null) || installed=''
    if [[ "$installed" != 'install ok installed' && "$installed" != 'hold ok installed' ]]; then
      missing+=("$package")
      if [[ "$package" == fail2ban ]]; then fresh=true; fi
    fi
  done
  if (( ${#missing[@]} )); then
    ensure_system_dns
    CURRENT_STEP='安装 Fail2ban 依赖'
    wait_for_package_manager
    if [[ "$fresh" == true ]]; then
      if [[ "$(systemctl is-enabled fail2ban.service 2>/dev/null || true)" == masked* ]]; then
        die 'Fail2ban 已被管理员 mask，请先确认服务策略。'
      fi
      FAIL2BAN_RUNTIME_MASK=true
      systemctl mask --runtime fail2ban.service
    fi
    apt_get update
    apt_get install -y --no-install-recommends --no-upgrade "${missing[@]}"
    if [[ "$FAIL2BAN_RUNTIME_MASK" == true ]]; then
      systemctl disable fail2ban.service >/dev/null
      systemctl unmask --runtime fail2ban.service
      FAIL2BAN_RUNTIME_MASK=false
    fi
  fi
  if [[ "$action" == nftables ]]; then
    # Check permission and kernel support without committing firewall changes.
    nft --check add table inet vps_init_fail2ban_check || die 'UFW 未启用，nftables 也无法写入规则。'
  fi
  configure_fail2ban "$action"
}

qemu_guest_agent_status() {
  local status
  if status=$(dpkg-query -W -f='${db:Status-Status}' -- qemu-guest-agent 2>/dev/null); then
    printf '%s\n' "$status"
  elif [[ $? == 1 ]]; then
    printf '%s\n' 'not-installed'
  else
    return 1
  fi
}

remove_qemu_guest_agent() {
  local status plan packages
  CURRENT_STEP='检查 QEMU Guest Agent 安装状态'
  status=$(qemu_guest_agent_status) || die '无法查询 qemu-guest-agent 安装状态。'
  case "$status" in
    not-installed|config-files) log 'qemu-guest-agent 未安装，无需卸载。'; return 0 ;;
    installed) ;;
    *) die "qemu-guest-agent 状态异常（$status），无法卸载。" ;;
  esac

  wait_for_package_manager
  CURRENT_STEP='模拟卸载 QEMU Guest Agent'
  plan=$(LC_ALL=C apt_get -s -o APT::Get::AutomaticRemove=false -o APT::Get::Purge=false remove -- qemu-guest-agent) ||
    die 'APT 模拟卸载 qemu-guest-agent 失败。'
  if [[ "$INSTALL_MODE" == qemu-agent-remove || "$INSTALL_MODE" == hardening ]]; then
    log 'QEMU Guest Agent 卸载预览：'
    printf '%s\n' "$plan"
  fi
  if ! packages=$(cleanup_apt_plan "$plan") || [[ ! "$packages" =~ ^qemu-guest-agent(:[a-z0-9-]+)?$ ]]; then
    die 'APT 模拟结果并非仅卸载 qemu-guest-agent，已阻止执行。'
  fi
  if [[ "$INSTALL_MODE" == qemu-agent-remove || "$INSTALL_MODE" == hardening ]]; then
    if ! ask_yes_no '确认卸载 QEMU Guest Agent？' false; then
      log '已取消卸载 QEMU Guest Agent。'
      return 0
    fi
    wait_for_package_manager
  fi

  CURRENT_STEP='卸载 QEMU Guest Agent'
  # dpkg checks dependencies under its own lock and only removes the specified
  # package, even if package state changes after the APT simulation.
  dpkg --no-force-depends,depends-version --remove -- "$packages" ||
    die '卸载 qemu-guest-agent 失败（dpkg 返回错误）。'
  status=$(qemu_guest_agent_status) || die '无法验证 qemu-guest-agent 卸载结果。'
  [[ "$status" == not-installed || "$status" == config-files ]] ||
    die "qemu-guest-agent 卸载后状态异常（$status）。"
  log 'qemu-guest-agent 已卸载。'
}

cleanup_preflight() {
  CURRENT_STEP='清理预检'
  (( EUID == 0 )) || die '必须使用 root 运行。'
  [[ -r /etc/os-release && -d /run/lock ]] || die '缺少系统版本信息或锁目录。'
  # shellcheck disable=SC1091
  . /etc/os-release
  [[ "${ID:-}" == debian && "${VERSION_ID:-}" =~ ^(12|13)$ ]] || die '仅支持 Debian 12/13。'
  local tool
  for tool in df awk flock; do command -v "$tool" >/dev/null || die "缺少 $tool。"; done
  exec 9>"$LOCK_FILE"
  flock -n 9 || die '已有另一个 vps-init.sh 正在运行。'
}

cleanup_apt_plan() {
  local plan=$1
  awk '
    /^(Inst|Conf|Purg)[[:space:]]/ { invalid=1 }
    /^Remv[[:space:]]/ {
      if ($2 !~ /^[a-z0-9][a-z0-9+.-]*(:[a-z0-9-]+)?$/ || seen[$2]++) invalid=1
      print $2
    }
    /^[0-9]+ upgraded, [0-9]+ newly installed, [0-9]+ to remove/ {
      summary++; if ($1 != 0 || $3 != 0) invalid=1
      removals=$6
    }
    END { exit (invalid || summary != 1 || removals != length(seen)) }
  ' <<<"$plan"
}

cleanup_autoremove_safe() {
  local package=$1 metadata files
  CLEANUP_BLOCK_REASON=''
  if ! metadata=$(dpkg-query -W -f='${db:Status-Status}|${Essential}|${Protected}' -- "$package") ||
     [[ ! "$metadata" =~ ^[a-z-]+\|(yes|no)?\|(yes|no)?$ ]]; then
    CLEANUP_BLOCK_REASON='无法读取包信息'
    return 1
  fi
  if [[ ! "$metadata" =~ ^installed\|(no)?\|(no)?$ ]]; then
    CLEANUP_BLOCK_REASON='Essential/Protected 包'
    return 1
  fi
  # The existing *initramfs* protection also covers cloud-initramfs-*.
  # zstd, busybox, busybox-static, cpio and klibc-utils are used to build initramfs images.
  case "${package%%:*}" in
    linux-*|kernel-*|kmod|grub*|*initramfs*|*systemd*|*pam*|*nss*|*ssh*|*smartdns*|*sing-box*|*fail2ban*|*nft*|*iptables*|*ufw*|\
    ifupdown|ifupdown2|isc-dhcp-client|isc-dhcp-common|dhcpcd|dhcpcd-base|dhcpcd5|udhcpc|netplan.io|network-manager|cloud-init|cloud-guest-utils|openresolv|resolvconf|ifenslave|vlan|bridge-utils|\
    zstd|busybox|busybox-static|cpio|klibc-utils|dracut*|postgresql-[0-9]*|tzdata|shim*)
      CLEANUP_BLOCK_REASON='属于受保护类别'
      return 1 ;;
  esac
  if ! files=$(dpkg-query -L -- "$package"); then
    CLEANUP_BLOCK_REASON='无法读取包信息'
    return 1
  fi
  if grep -Eq '^/boot(/|$)|^/(usr/)?lib/(systemd|modules|udev|firmware)(/|$)|^/(usr/)?sbin(/|$)' <<<"$files"; then
    CLEANUP_BLOCK_REASON='会向启动、内核模块、服务或系统管理目录安装文件'
    return 1
  fi
}

cleanup_remove_packages() {
  local kind=$1 preview=$2 planned current plan package
  shift 2
  local -a packages=("$@")
  if ! ask_yes_no "删除上述$kind？" false; then
    CLEANUP_RESULT='用户跳过'
    return
  fi
  # Recheck dependencies after confirmation. dpkg removes only these exact
  # packages and enforces dependencies under its own locks.
  if ! plan=$(apt-get -s -o APT::Get::AutomaticRemove=false remove -- "${packages[@]}") || ! current=$(cleanup_apt_plan "$plan"); then
    CLEANUP_RESULT='失败（无法重新验证删除计划）'
    return
  fi
  planned=$(printf '%s\n' "${packages[@]}" | sort)
  if [[ "$(sort <<<"$current")" != "$planned" ]] || ! cmp -s <(dpkg-query -W -- "${packages[@]}") <(printf '%s\n' "$preview"); then
    CLEANUP_RESULT='跳过（删除计划或包版本已变化）'
    return
  fi
  if [[ "$kind" == 旧内核 ]]; then
    current=$(cleanup_old_kernel_candidates) || current=''
    for package in "${packages[@]}"; do
      if ! grep -Fxq -- "$package" <<<"$current"; then
        CLEANUP_RESULT='跳过（启动保护状态已变化）'
        return
      fi
    done
  else
    local auto
    auto=$(apt-mark showauto) || { CLEANUP_RESULT='跳过（无法复核自动安装状态）'; return; }
    for package in "${packages[@]}"; do
      if ! grep -Fxq -- "$package" <<<"$auto" || ! cleanup_autoremove_safe "$package"; then
        CLEANUP_RESULT='跳过（软件包保护状态已变化）'
        return
      fi
    done
  fi
  if dpkg --remove -- "${packages[@]}"; then CLEANUP_RESULT='已清理'; else CLEANUP_RESULT='失败（包管理器返回错误）'; fi
}

cleanup_orphan_packages() {
  local plan candidates package versions audit actual
  local -a packages=() protected=()
  CLEANUP_RESULT='跳过（缺少 APT 或 dpkg 工具）'
  command -v apt-get >/dev/null && command -v apt-mark >/dev/null && command -v dpkg >/dev/null && command -v dpkg-query >/dev/null || return 0
  audit=$(dpkg --audit) && [[ -z "$audit" ]] || { CLEANUP_RESULT='跳过（dpkg 状态异常）'; return; }
  CLEANUP_RESULT='失败（无法预览 APT 删除计划）'
  plan=$(apt-get -s autoremove) || return 0
  printf '\nAPT autoremove 完整预览\n%s\n' "$plan"
  candidates=$(cleanup_apt_plan "$plan") || return 0
  if [[ -z "$candidates" ]]; then CLEANUP_RESULT='无候选'; return; fi
  while IFS= read -r package; do
    if cleanup_autoremove_safe "$package"; then
      packages+=("$package")
    else
      protected+=("$package（$CLEANUP_BLOCK_REASON）")
    fi
  done <<<"$candidates"
  if (( ${#protected[@]} )); then
    printf '以下包受保护，本次不删除：\n'
    printf '  - %s\n' "${protected[@]}"
  fi
  if (( ${#packages[@]} == 0 )); then
    CLEANUP_RESULT="跳过（全部 ${#protected[@]} 个候选都受保护）"
    return
  fi
  if ! plan=$(apt-get -s -o APT::Get::AutomaticRemove=false remove -- "${packages[@]}") || ! actual=$(cleanup_apt_plan "$plan") ||
     [[ "$(sort <<<"$actual")" != "$(printf '%s\n' "${packages[@]}" | sort)" ]]; then
    CLEANUP_RESULT='跳过（只删除未受保护的包时，APT 计划会连带其他包）'
    return
  fi
  versions=$(dpkg-query -W -- "${packages[@]}") || return 0
  printf '将删除 %s 个无用软件包：\n' "${#packages[@]}"
  printf '  - %s\n' "${packages[@]}"
  printf '%s\n' '提示：APT 看不到包管理器之外的程序（/usr/local、自建 venv 等）；若它们还在用上面的旧库或旧 Python，请选「否」'
  cleanup_remove_packages 无用软件包 "$versions" "${packages[@]}"
  if [[ "$CLEANUP_RESULT" == 已清理 ]]; then
    CLEANUP_RESULT="已清理 ${#packages[@]} 个"
    if (( ${#protected[@]} )); then CLEANUP_RESULT+="，受保护跳过 ${#protected[@]} 个"; fi
  fi
}

cleanup_grub_kernel() {
  local boot=$1 running=$2 file config environment
  # Only the stock GRUB first-entry layout can be resolved conservatively.
  if ! command -v grub-script-check >/dev/null || ! command -v grub-editenv >/dev/null; then
    CLEANUP_KERNEL_REASON='缺少 grub-script-check 或 grub-editenv'
    return 1
  fi
  [[ -f "$boot/grub/grub.cfg" && -r "$boot/grub/grubenv" ]] ||
    { CLEANUP_KERNEL_REASON='缺少 grub.cfg 或无法读取 grubenv'; return 1; }
  # The kernel post-removal hook regenerates GRUB. The source defaults must
  # also select the first entry; never source local shell configuration.
  [[ -f /etc/default/grub ]] || { CLEANUP_KERNEL_REASON='找不到 /etc/default/grub'; return 1; }
  for file in /etc/default/grub.d/*.cfg; do
    [[ ! -e "$file" ]] || { CLEANUP_KERNEL_REASON='/etc/default/grub.d 下有额外配置'; return 1; }
  done
  awk '
    /^[[:space:]]*($|#)/ { next }
    /^GRUB_DEFAULT=(0|"0"|\0470\047)[[:space:]]*$/ { defaults++; next }
    /^GRUB_[A-Z0-9_]+=/ && !/^GRUB_DEFAULT=/ && !/[`$;&|]/ { next }
    {
      distributor=$0
      sub(/^[[:space:]]+/, "", distributor)
      sub(/[[:space:]]+$/, "", distributor)
      if (distributor == "GRUB_DISTRIBUTOR=`( . /etc/os-release && echo ${NAME} )`" ||
          distributor == "GRUB_DISTRIBUTOR=`lsb_release -i -s 2> /dev/null || echo Debian`" ||
          distributor == "GRUB_DISTRIBUTOR=\"$(. /etc/os-release && echo ${NAME})\"") next
      unsafe=1
    }
    END { exit (unsafe || defaults > 1) }
  ' /etc/default/grub || { CLEANUP_KERNEL_REASON='/etc/default/grub 不是标准写法'; return 1; }
  grub-script-check "$boot/grub/grub.cfg" >/dev/null || { CLEANUP_KERNEL_REASON='grub.cfg 语法检查失败'; return 1; }
  environment=$(grub-editenv "$boot/grub/grubenv" list) || { CLEANUP_KERNEL_REASON='无法列出 grubenv 内容'; return 1; }
  if grep -Eq '^(next_entry|saved_entry|prev_saved_entry)=' <<<"$environment"; then
    CLEANUP_KERNEL_REASON='grubenv 里有 next_entry、saved_entry 或 prev_saved_entry'
    return 1
  fi
  # A BOOT_IMAGE for the running kernel and a GRUB installation are both
  # required. With UEFI, confirm firmware is booting Debian's GRUB/shim.
  file=$(awk '{ for (i=1; i<=NF; i++) if ($i ~ /^BOOT_IMAGE=([^[:space:]]*\/)?vmlinuz-/) {
    sub(/^BOOT_IMAGE=([^[:space:]]*\/)?vmlinuz-/, "", $i); print $i
  }}' /proc/cmdline) || { CLEANUP_KERNEL_REASON='无法读取内核启动参数'; return 1; }
  [[ "$file" == "$running" ]] || { CLEANUP_KERNEL_REASON='BOOT_IMAGE 与当前内核不匹配'; return 1; }
  if [[ -d /sys/firmware/efi ]]; then
    command -v efibootmgr >/dev/null || { CLEANUP_KERNEL_REASON='缺少 efibootmgr'; return 1; }
    config=$(efibootmgr -v) || { CLEANUP_KERNEL_REASON='无法读取 UEFI 启动项'; return 1; }
    awk '
      /^BootCurrent:/ { current=$2 }
      /^BootNext:/ { uncertain=1 }
      /^BootOrder:/ { split($2, order, ","); first=order[1] }
      /^Boot[0-9A-Fa-f]/ && tolower($0) ~ /\\efi\\debian\\(grub|shim)(x64|aa64)\.efi/ { debian[substr($1,5,4)]=1 }
      END { exit (uncertain || current == "" || first != current || !debian[current]) }
    ' <<<"$config" || { CLEANUP_KERNEL_REASON='UEFI 当前项不是 Debian GRUB 默认启动项'; return 1; }
  else
    dpkg-query -W -f='${db:Status-Status}' grub-pc 2>/dev/null | grep -Fxq installed ||
      { CLEANUP_KERNEL_REASON='未确认已安装 BIOS GRUB 软件包 grub-pc'; return 1; }
  fi
  cleanup_parse_grub "$boot/grub/grub.cfg"
}

cleanup_parse_grub() {
  awk '
    /^### BEGIN([[:space:]]|$)/ {
      if (section_end != "") { unsafe=1; next }
      if ($0 ~ /^### BEGIN .*\/10_linux ###$/) {
        standard=1
        linux_done=0
      } else if ($0 ~ /^### BEGIN \/etc\/grub\.d\/30_uefi-firmware ###$/) {
        if (!linux_done) unsafe=1
        firmware=1
      }
      if (standard || firmware) {
        section_end=$0
        sub(/^### BEGIN /, "### END ", section_end)
      }
      next
    }
    /^### END([[:space:]]|$)/ {
      if (section_end != "") {
        if ($0 != section_end) { unsafe=1; next }
        if (standard) linux_done=1
        section_end=""
        standard=firmware=0
      } else if ($0 ~ /^### END .*\/10_linux ###$/ ||
                 $0 ~ /^### END \/etc\/grub\.d\/30_uefi-firmware ###$/) {
        unsafe=1
      }
      next
    }
    /^[[:space:]]*source[[:space:]]/ && $0 !~ /^[[:space:]]*source[[:space:]]+\$\{?(prefix|config_directory)\}?\/custom\.cfg[[:space:]]*$/ { unsafe=1 }
    /^[[:space:]]*(configfile|chainloader|blscfg)([[:space:]]|$)/ { unsafe=1 }
    /^[[:space:]]*set default=/ && $0 !~ /^[[:space:]]*set default="(0|\$\{next_entry\})"[[:space:]]*$/ { unsafe=1 }
    /^[[:space:]]*set default="0"[[:space:]]*$/ { fallback=1 }
    /^[[:space:]]*(linux|linux16|linuxefi|initrd|initrd16|initrdefi)([[:space:]]|$)/ && firmware { unsafe=1 }
    /^[[:space:]]*(menuentry|submenu)[[:space:]]/ {
      if (firmware) {
        if (!entries || $0 !~ /^[[:space:]]*menuentry[[:space:]]+\047UEFI Firmware Settings\047([[:space:]]|$)/ ||
            ++firmware_entries > 1) unsafe=1
        next
      }
      if (!standard || (!entries && $1 != "menuentry")) unsafe=1
      entries++
    }
    /^[[:space:]]*linux[[:space:]]/ && entries == 1 && standard {
      if ($2 !~ /^\/(boot\/)?vmlinuz-[a-zA-Z0-9.+~-]+$/ || kernel != "") unsafe=1
      kernel=$2; sub(/^.*\/vmlinuz-/, "", kernel)
    }
    END { if (unsafe || section_end != "" || !fallback || kernel == "") exit 1; print kernel }
  ' "$1" || { CLEANUP_KERNEL_REASON='grub.cfg 不是标准布局'; return 1; }
}

cleanup_old_kernel_candidates() {
  local boot=${1:-/boot} modules=${2:-/lib/modules} running default package release output files backup='' abi='' state
  local -a eligible=() releases=()
  CLEANUP_KERNEL_REASON=''
  running=$(uname -r) || { CLEANUP_KERNEL_REASON='无法读取当前内核版本'; return 1; }
  [[ ! -e "$boot/grub/custom.cfg" && ! -L "$boot/grub/custom.cfg" ]] ||
    { CLEANUP_KERNEL_REASON='存在 /boot/grub/custom.cfg'; return 1; }
  default=$(cleanup_grub_kernel "$boot" "$running" || { printf '%s' "$CLEANUP_KERNEL_REASON"; exit 1; }) ||
    { CLEANUP_KERNEL_REASON=$default; return 1; }
  output=$(dpkg-query -W -f='${db:Status-Abbrev} ${Package}\n' 'linux-image-*') ||
    { CLEANUP_KERNEL_REASON='无法读取内核软件包列表'; return 1; }
  while IFS=' ' read -r state package; do
    [[ "$state" == ii && "$package" =~ ^linux-image-[0-9][a-zA-Z0-9.+~-]+$ ]] || continue
    release=${package#linux-image-}
    release=${release%-unsigned}
    [[ -s "$boot/vmlinuz-$release" && -s "$boot/initrd.img-$release" && -d "$modules/$release/kernel" ]] || continue
    files=$(dpkg-query -L "$package") || continue
    awk -v release="$release" '
      $0 == "/boot/vmlinuz-" release { image=1 }
      /^\/boot\// && substr($0,length($0)-length(release)) != "-" release { unsafe=1 }
      /^\/(usr\/)?lib\/modules\// {
        sub(/^\/(usr\/)?lib\/modules\//, "")
        split($0, part, "/")
        if (part[1] != release) unsafe=1
      }
      END { exit (!image || unsafe) }
    ' <<<"$files" || continue
    eligible+=("$package")
    releases+=("$release")
    if [[ "$release" != "$running" ]] && { [[ -z "$backup" ]] || dpkg --compare-versions "$release" gt "$backup"; }; then
      backup=$release
    fi
  done <<<"$output"
  [[ -n "$backup" ]] || { CLEANUP_KERNEL_REASON='找不到备用内核'; return 1; }
  printf '%s\n' "${releases[@]}" | grep -Fx -- "$running" >/dev/null || { CLEANUP_KERNEL_REASON='找不到完整的当前内核'; return 1; }
  printf '%s\n' "${releases[@]}" | grep -Fx -- "$default" >/dev/null || { CLEANUP_KERNEL_REASON='找不到完整的 GRUB 默认内核'; return 1; }
  for package in "${eligible[@]}"; do
    release=${package#linux-image-}; release=${release%-unsigned}
    [[ "$release" != "$running" && "$release" != "$default" && "$release" != "$backup" ]] || continue
    # Protect a boot-related alias pointing to this kernel or initramfs.
    for abi in /vmlinuz /initrd.img /vmlinuz.old /initrd.img.old "$boot/vmlinuz" "$boot/initrd.img" "$boot/vmlinuz.old" "$boot/initrd.img.old"; do
      [[ -L "$abi" ]] || continue
      case "$(readlink -f -- "$abi")" in */vmlinuz-"$release"|*/initrd.img-"$release") continue 2 ;; esac
    done
    printf '%s\n' "$package"
  done
  return 0
}

cleanup_old_kernels() {
  local candidates plan actual versions audit size installed_count
  local -a packages
  CLEANUP_RESULT='跳过（无法可靠确认当前、默认或备用内核）'
  command -v apt-get >/dev/null && command -v dpkg >/dev/null && command -v dpkg-query >/dev/null || return 0
  audit=$(dpkg --audit) && [[ -z "$audit" ]] || { CLEANUP_RESULT='跳过（dpkg 状态异常）'; return; }
  installed_count=$(dpkg-query -W -f='${db:Status-Abbrev} ${Package}\n' 'linux-image-*' |
    awk '$1 == "ii" && $2 ~ /^linux-image-[0-9]/ {count++} END {print count+0}') || installed_count=0
  if (( installed_count == 1 )); then CLEANUP_RESULT='无需清理（只有当前内核）'; return; fi
  # The status distinguishes a package list from the reason carried out of the subshell.
  if ! candidates=$(cleanup_old_kernel_candidates || { printf '%s' "${CLEANUP_KERNEL_REASON:-}"; exit 1; }); then
    CLEANUP_KERNEL_REASON=$candidates
    if [[ -n "$CLEANUP_KERNEL_REASON" ]]; then
      CLEANUP_RESULT="跳过（无法可靠确认当前、默认或备用内核：$CLEANUP_KERNEL_REASON）"
    fi
    return 0
  fi
  if [[ -z "$candidates" ]]; then CLEANUP_RESULT='无需清理（仅保留当前、默认与备用内核）'; return; fi
  mapfile -t packages <<<"$candidates"
  CLEANUP_RESULT='跳过（内核删除计划涉及额外操作或无法预览）'
  plan=$(apt-get -s remove -- "${packages[@]}") && actual=$(cleanup_apt_plan "$plan") || return 0
  printf '\n旧内核完整删除预览\n%s\n' "$plan"
  [[ "$(sort <<<"$actual")" == "$(sort <<<"$candidates")" ]] || return 0
  size=$(dpkg-query -W -f='${Installed-Size}\n' -- "${packages[@]}" | awk '{ total += $1 } END { print total+0 }') || return 0
  printf '候选包的预计已安装大小：%s\n' "$(format_mib "$size")"
  versions=$(dpkg-query -W -- "${packages[@]}") || return 0
  cleanup_remove_packages 旧内核 "$versions" "${packages[@]}"
}

cleanup_atop() {
  local status audit service plan actual versions current
  CLEANUP_RESULT='跳过（缺少 APT 或 dpkg 工具）'
  command -v apt-get >/dev/null && command -v dpkg >/dev/null && command -v dpkg-query >/dev/null || return 0
  CLEANUP_RESULT='未安装'
  status=$(dpkg-query -W -f='${db:Status-Abbrev}' atop 2>/dev/null) && [[ "$status" == ii* ]] || return 0
  if ! audit=$(dpkg --audit) || [[ -n "$audit" ]]; then
    CLEANUP_RESULT='跳过（dpkg 状态异常）'
    return
  fi

  service=$(systemctl is-active atop.service 2>/dev/null || true)
  printf '检测到 atop（商家镜像常见预装）：atop.service 状态 %s\n' "${service:-未知}"
  if ! plan=$(apt-get -s -o APT::Get::AutomaticRemove=false remove -- atop) ||
     ! actual=$(cleanup_apt_plan "$plan") || [[ "$actual" != atop ]]; then
    printf '%s\n' "$plan"
    CLEANUP_RESULT='跳过（卸载 atop 会连带其他软件包）'
    return
  fi
  CLEANUP_RESULT='跳过（删除计划或包版本已变化）'
  versions=$(dpkg-query -W -- atop) && [[ -n "$versions" ]] || return 0
  if ! ask_yes_no '卸载 atop（连同它的配置和 /var/log/atop 日志）？' false; then
    CLEANUP_RESULT='用户跳过'
    return
  fi
  plan=$(apt-get -s -o APT::Get::AutomaticRemove=false remove -- atop) &&
    actual=$(cleanup_apt_plan "$plan") && [[ "$actual" == atop ]] &&
    current=$(dpkg-query -W -- atop) && [[ "$current" == "$versions" ]] || return 0
  if ! dpkg --purge -- atop; then
    CLEANUP_RESULT='失败（包管理器返回错误）'
    return
  fi
  if [[ -d "$ATOP_LOG_DIR" && ! -L "$ATOP_LOG_DIR" ]]; then
    rm -rf --one-file-system -- "$ATOP_LOG_DIR" || warn "无法删除 $ATOP_LOG_DIR，请手动检查。"
  fi
  CLEANUP_RESULT='已卸载'
}

ATOP_LOG_DIR=/var/log/atop
CERT_SCAN_ROOT=/etc/ssl
CERT_REF_DIRS=(/etc /usr/local/etc)

# Inspect the first certificate in each PEM file, retaining the earliest expiry.
cleanup_certificate_info() {
  local path=$1 file end parsed epoch day earliest='' first='' san subject now days
  local -n cert_info=$2
  cert_info=(["count"]=0 ["unreadable"]=0 ["domain"]=未知域名 ["date"]=未知 ["status"]=无法读取 ["color"]="$C_YELLOW")
  while IFS= read -r -d '' file; do
    grep -Fxq -e '-----BEGIN CERTIFICATE-----' -e $'-----BEGIN CERTIFICATE-----\r' "$file" || continue
    if ! end=$(openssl x509 -noout -enddate -in "$file" 2>/dev/null) ||
       [[ "$end" != notAfter=* || -z "${end#notAfter=}" ]] ||
       ! parsed=$(date -u -d "${end#notAfter=}" '+%s %F' 2>/dev/null); then
      (( ++cert_info["unreadable"] ))
      continue
    fi
    (( ++cert_info["count"] ))
    IFS=' ' read -r epoch day <<<"$parsed"
    if [[ -z "$earliest" ]] || (( epoch < earliest )); then
      earliest=$epoch
      first=$file
      cert_info["date"]=$day
    fi
  done < <(find "$path" -xdev -type f -size -1048577c -print0)

  (( cert_info["count"] + cert_info["unreadable"] > 0 )) || return 1
  [[ -n "$first" ]] || return 0
  san=$(openssl x509 -noout -ext subjectAltName -in "$first" 2>/dev/null) || san=''
  if [[ "$san" =~ (^|[,[:space:]])DNS:([^,[:space:]]+) ]]; then
    cert_info["domain"]=${BASH_REMATCH[2]}
  else
    subject=$(openssl x509 -noout -subject -nameopt RFC2253 -in "$first" 2>/dev/null) || subject=''
    if [[ "${subject#subject=}" =~ (^|[,+])CN=([^,+]+) ]]; then cert_info["domain"]=${BASH_REMATCH[2]}; fi
  fi
  if ! openssl x509 -noout -checkend 0 -in "$first" >/dev/null 2>&1; then
    now=$(date -u +%s)
    days=$(( (now - earliest) / 86400 ))
    if (( days < 0 )); then days=0; fi
    cert_info["status"]="已过期 $days 天"
    cert_info["color"]=$C_RED
  elif ! openssl x509 -noout -checkend 2592000 -in "$first" >/dev/null 2>&1; then
    now=$(date -u +%s)
    days=$(( (earliest - now + 86399) / 86400 ))
    if (( days < 1 )); then days=1; elif (( days > 30 )); then days=30; fi
    cert_info["status"]="$days 天后到期"
  else
    cert_info["status"]=有效
    cert_info["color"]=''
  fi
}

cleanup_certificate_references() {
  local path=$1 dir pattern ref first='' count=0
  local -a dirs=()
  for dir in "${CERT_REF_DIRS[@]}"; do
    if [[ -d "$dir" && ! -L "$dir" ]]; then dirs+=("$dir"); fi
  done
  (( ${#dirs[@]} )) || return 0
  # Escape the literal path before adding the allowed trailing delimiters.
  # shellcheck disable=SC2001 # Each matched ERE metacharacter needs its own backslash.
  pattern=$(sed 's/[][\\.^$*+?(){}|]/\\&/g' <<<"$path")
  while IFS= read -r -d '' ref; do
    [[ "$ref" != "$path" && "$ref" != "$path/"* ]] || continue
    if (( ++count == 1 )); then first=$ref; fi
  done < <(grep -rlsIZE -- "$pattern([/\"'[:space:];,]|$)" "${dirs[@]}" | sort -zu || true)
  (( count )) || return 0
  if (( count > 1 )); then
    printf '（仍被 %s 等 %d 个引用，删除后相关服务会出问题）' "$first" "$count"
  else
    printf '（仍被 %s 引用，删除后相关服务会出问题）' "$first"
  fi
}

# ui_box_line drops inline color on wrap. Split first and color just the status.
cleanup_certificate_line() {
  local prefix=$1 status=$2 suffix=$3 color=$4
  local LC_ALL=C.UTF-8
  local text="$prefix$status$suffix" segment rendered start=${#prefix} length=${#status} offset=0 pad=0 left right
  if [[ -z "$color" ]]; then ui_box_line "$text"; return; fi
  ui_wrap_text "$text" "$(( UI_WIDTH - 4 ))"
  for segment in "${UI_WRAP_SEGS[@]}"; do
    left=$((pad + start - offset))
    right=$((left + length))
    rendered=$segment
    if (( left < ${#segment} && right > pad )); then
      if (( left < pad )); then left=$pad; fi
      rendered="${segment:0:left}$color${segment:left:right-left}$C_RESET${segment:right}"
    fi
    ui_box_line "$segment" "$rendered"
    offset=$((offset + ${#segment} - pad))
    pad=2
  done
}

cleanup_certificates() {
  local path device identity kind count=0 prefix suffix answer i valid deleted=0 skipped=0 failures=0
  local -A info=() items=() seen=()
  local -a choices=()
  CLEANUP_RESULT='跳过（缺少 openssl，无法读取证书）'
  command -v openssl >/dev/null || return 0
  CLEANUP_RESULT='没有找到证书'
  [[ -d "$CERT_SCAN_ROOT" && ! -L "$CERT_SCAN_ROOT" ]] || return 0
  device=$(stat -c %d -- "$CERT_SCAN_ROOT") || return 0
  ui_use_target out
  while IFS= read -r -d '' path; do
    if [[ -d "$path" ]]; then
      [[ "${path##*/}" != certs && "${path##*/}" != private ]] || continue
      kind=dir
    else
      kind='file'
    fi
    # A direct child may itself be a mount point, even with find -xdev.
    identity=$(stat -c '%d:%i' -- "$path") || continue
    [[ ! -L "$path" && "${identity%%:*}" == "$device" ]] || continue
    if dpkg-query -S -- "$path" >/dev/null 2>&1; then continue; fi
    cleanup_certificate_info "$path" info || continue
    (( ++count ))
    items[$count,path]=$path
    items[$count,kind]=$kind
    items[$count,identity]=$identity
    prefix="[$count] $path  ${info[domain]}  到期 ${info[date]}  "
    suffix=''
    if (( info[count] > 1 )); then suffix="（含 ${info[count]} 张证书）"; fi
    if (( info[count] && info[unreadable] )); then suffix+="（另有 ${info[unreadable]} 个文件无法读取）"; fi
    suffix+=$(cleanup_certificate_references "$path")
    items[$count,prefix]=$prefix
    items[$count,status]=${info[status]}
    items[$count,suffix]=$suffix
    items[$count,color]=${info[color]}
  done < <(find "$CERT_SCAN_ROOT" -xdev -mindepth 1 -maxdepth 1 \( -type d -o -type f \) -print0 | sort -z)
  (( count )) || return 0

  ui_box_top "证书（共 $count 项）"
  for (( i=1; i<=count; i++ )); do
    cleanup_certificate_line "${items[$i,prefix]}" "${items[$i,status]}" "${items[$i,suffix]}" "${items[$i,color]}"
  done
  ui_box_bottom
  while true; do
    read_tty '回车 = 都不动；输入编号 = 删除这几项（空格分隔）: ' answer
    answer=${answer#"${answer%%[![:space:]]*}"}
    answer=${answer%"${answer##*[![:space:]]}"}
    IFS=$' \t' read -r -a choices <<<"$answer"
    if (( ${#choices[@]} == 0 )); then
      CLEANUP_RESULT="未删除（共 $count 项）"
      return
    fi
    valid=true
    seen=()
    for i in "${choices[@]}"; do
      if [[ ! "$i" =~ ^[1-9][0-9]*$ || ${#i} -gt ${#count} ]] || (( i > count )) || [[ -n "${seen[$i]:-}" ]]; then
        valid=false
        break
      fi
      seen[$i]=1
    done
    [[ "$valid" == true ]] && break
    warn "请输入 1～$count 之间的编号，用空格分隔、不要重复；直接回车 = 都不动。"
  done
  for i in "${choices[@]}"; do
    printf '%s%s%s\n' "${items[$i,prefix]}" "${items[$i,status]}" "${items[$i,suffix]}"
  done
  if ! ask_yes_no "删除这 ${#choices[@]} 项（目录连同里面的全部文件，无法恢复）？" false; then
    CLEANUP_RESULT='用户跳过'
    return
  fi
  for i in "${choices[@]}"; do
    path=${items[$i,path]}
    kind=${items[$i,kind]}
    if [[ -L "$CERT_SCAN_ROOT" || -L "$path" || ( "$kind" == dir && ! -d "$path" ) || ( "$kind" == file && ! -f "$path" ) ]] ||
       [[ "$(stat -c '%d:%i' -- "$path" 2>/dev/null)" != "${items[$i,identity]}" ]]; then
      warn "$path 已变化，跳过。"
      (( ++skipped ))
      continue
    fi
    if { [[ "$kind" == dir ]] && rm -rf --one-file-system -- "$path"; } ||
       { [[ "$kind" == file ]] && rm -f -- "$path"; }; then
      log "已删除 $path"
      (( ++deleted ))
    else
      warn "删除 $path 失败。"
      (( ++failures ))
    fi
  done
  CLEANUP_RESULT="已删除 $deleted 项"
  if (( skipped )); then CLEANUP_RESULT+="，跳过 $skipped 项"; fi
  if (( failures )); then CLEANUP_RESULT+="，失败 $failures 项"; fi
}

run_safe_cleanup() {
  SAFE_CLEANUP_APT='跳过（缺少 apt-get）'
  SAFE_CLEANUP_JOURNAL='跳过（缺少 journalctl）'
  SAFE_CLEANUP_TMPFILES='跳过（缺少 systemd-tmpfiles）'
  local -a exclusions=()
  if [[ -n "$TMP_DIR" ]]; then exclusions+=("--exclude-prefix=$TMP_DIR"); fi
  if [[ -n "$BACKUP_DIR" ]]; then exclusions+=("--exclude-prefix=$BACKUP_DIR"); fi
  if command -v apt-get >/dev/null; then
    if apt-get clean; then SAFE_CLEANUP_APT='完成'; else SAFE_CLEANUP_APT='失败'; fi
  fi
  if command -v journalctl >/dev/null; then
    if journalctl --vacuum-size=50M; then SAFE_CLEANUP_JOURNAL='完成（归档日志，目标 50MiB）'; else SAFE_CLEANUP_JOURNAL='失败'; fi
  fi
  if command -v systemd-tmpfiles >/dev/null; then
    if systemd-tmpfiles --clean --prefix=/tmp --prefix=/var/tmp \
      --exclude-prefix=/tmp/smartdns --exclude-prefix=/tmp/sing-box --exclude-prefix=/tmp/fail2ban \
      --exclude-prefix=/var/tmp/smartdns --exclude-prefix=/var/tmp/sing-box --exclude-prefix=/var/tmp/fail2ban "${exclusions[@]}"; then
      SAFE_CLEANUP_TMPFILES='完成'
    else
      SAFE_CLEANUP_TMPFILES='失败'
    fi
  fi
  SAFE_CLEANUP_RESULT="APT 缓存：$SAFE_CLEANUP_APT；Journal：$SAFE_CLEANUP_JOURNAL；临时文件：$SAFE_CLEANUP_TMPFILES"
  if [[ "$SAFE_CLEANUP_RESULT" == *失败* || "$SAFE_CLEANUP_RESULT" == *跳过* ]]; then
    warn "安全清理未全部完成：$SAFE_CLEANUP_RESULT"
  fi
}

run_system_cleanup() {
  CURRENT_STEP='系统清理'
  local before after total used orphans kernels atop certs gained swaps=''
  local before_display after_display='' space_status enough_space=false
  local CLEANUP_RESULT
  before=$(root_free_kib) || die '无法读取清理前的根分区空间。'
  IFS=' ' read -r total used < <(df -Pk / | awk 'NR == 2 { print $2, $3 }') || die '无法读取根分区容量。'
  before_display=$(format_mib "$before")
  printf '磁盘总容量：%s\n已用空间：%s\n可用空间：%s\n' "$(format_mib "$total")" "$(format_mib "$used")" "$before_display"
  if command -v swapon >/dev/null && swaps=$(swapon --show=NAME,SIZE --bytes); then
    printf '活动 Swap（容量以字节显示）\n%s\n' "${swaps:-无}"
  else
    warn '无法读取活动 Swap。'
  fi
  if [[ -e "$SWAPFILE" || -L "$SWAPFILE" ]]; then log "检测到脚本 Swap 路径：$SWAPFILE"; fi
  run_safe_cleanup
  if ( : </dev/tty ) 2>/dev/null; then
    cleanup_orphan_packages; orphans=$CLEANUP_RESULT
    cleanup_old_kernels; kernels=$CLEANUP_RESULT
    cleanup_atop; atop=$CLEANUP_RESULT
    cleanup_certificates; certs=$CLEANUP_RESULT
  else
    orphans='跳过（无交互终端）'; kernels=$orphans; atop=$orphans; certs=$orphans
  fi
  if after=$(root_free_kib); then
    after_display=$(format_mib "$after")
    if (( after > before )); then
      gained=$(format_mib "$((after - before))")
    elif (( after == before )); then
      gained='0 MiB'
    else
      gained='约 0（清理期间有其他写入）'
    fi
    if (( after >= MIN_ROOT_FREE_KIB )); then
      enough_space=true
      space_status='PASS'
    else
      space_status="FAIL，还需释放 $(format_mib "$((MIN_ROOT_FREE_KIB - after))")"
    fi
  fi

  printf '\n'
  ui_use_target out
  ui_box_top '系统清理报告'
  ui_box_line "系统：Debian $VERSION_ID"
  ui_box_line "清理前可用：$before_display"
  if [[ -n "$after_display" ]]; then
    ui_box_line "清理后可用：$after_display"
    ui_box_line "实际增加可用空间：$gained"
    if [[ "$enough_space" == true ]]; then
      ui_box_line_color "$C_GREEN" "安装所需 2GiB 空间：$space_status"
    else
      ui_box_line_color "$C_RED" "安装所需 2GiB 空间：$space_status"
    fi
  else
    ui_box_line_color "$C_YELLOW" '清理后可用：读取失败'
  fi
  ui_box_line "APT 缓存：$SAFE_CLEANUP_APT"
  ui_box_line "Journal：$SAFE_CLEANUP_JOURNAL"
  ui_box_line "临时文件：$SAFE_CLEANUP_TMPFILES"
  ui_box_line "无用软件包：$orphans"
  ui_box_line "旧内核：$kernels"
  ui_box_line "atop：$atop"
  ui_box_line "证书：$certs"
  ui_box_line 'Swap：未修改'
  ui_box_bottom
  if [[ -z "$after_display" ]]; then warn '无法读取清理后的根分区空间。'; fi
}

# ==============================================================================
# 菜单 [9]：重装为官方 Debian 13（trixie）amd64，仅 KVM（BIOS 或 64 位 UEFI，不支持 Secure Boot），GPT 分区，无 swap。
# 只能从菜单进入，没有命令行参数。
#
# 测试专用开关：只读环境变量 VPS_INIT_REINSTALL_TEST（不写进 --help 和 README）
#   dry-run         完成检查、确认、下载校验和应答生成，打印 preseed、net.env 和网卡配置预览；
#                   不改 GRUB、不重启，结束时自动清理 /boot/404-reinstall*
#   selfcheck-fail  预期扇区数故意加 1，安装器分区前自检失败，等待 SELFCHECK_DELAY（120 秒）后重启回旧系统
#   no-reboot       完成全部准备（包括 GRUB 一次性启动项），但不重启
#   为空或未设置时正常运行；其他取值直接 die。
# 测试专用开关：只读环境变量 VPS_INIT_REINSTALL_KEYS_FILE（不写进 --help 和 README）
#   非空时改读这个路径作为 root 的 authorized_keys（可以不存在，用来模拟没有公钥）；
#   只能与 VPS_INIT_REINSTALL_TEST=dry-run 一起使用（dry-run 不改 GRUB、不重启），否则直接 die。
# ==============================================================================
readonly REINSTALL_SUITE='trixie'
readonly REINSTALL_ARCH='amd64'
readonly REINSTALL_MIRROR='https://deb.debian.org/debian'
# The installer (preseed mirror/http/hostname) fetches over plain HTTP, IPv4 only (early.sh net
# disables IPv6 before netcfg); reinstall_check_installer_mirror probes the same host beforehand.
readonly REINSTALL_INSTALLER_MIRROR_HOST='deb.debian.org'
readonly REINSTALL_GRUB_ENTRY_ID='reinstall-debian13'
readonly REINSTALL_MARK_BEGIN='### BEGIN 404-reinstall ###'
readonly REINSTALL_MARK_END='### END 404-reinstall ###'
readonly REINSTALL_SELFCHECK_TEST_DELAY=120
readonly REINSTALL_MIN_SECTORS=8388608
readonly -a REINSTALL_CURL_OPTS=(--proto '=https' --tlsv1.2 -fsSL --retry 3 --connect-timeout 15)
# Paths are plain variables (not readonly) so offline tests can point them at a temporary tree.
REINSTALL_SYS_ROOT='/sys'
REINSTALL_KEYRING_DIR='/usr/share/keyrings'
REINSTALL_KEYRING=''
REINSTALL_BOOT_DIR='/boot/404-reinstall'
REINSTALL_BOOT_TMP_DIR='/boot/404-reinstall.tmp'
REINSTALL_GRUB_CFG='/boot/grub/grub.cfg'
REINSTALL_CUSTOM_CFG='/boot/grub/custom.cfg'
REINSTALL_CUSTOM_BAK='/boot/grub/custom.cfg.404bak'
REINSTALL_ESP_DIR='/boot/efi'
REINSTALL_KEXEC_DEFAULT='/etc/default/kexec'
REINSTALL_AUTHORIZED_KEYS=$AUTHORIZED_KEYS

REINSTALL_TEST_MODE=''
# true from the start of the download until right before reboot: every failure, Ctrl+C, HUP or
# TERM in that window runs reinstall_cleanup through the existing cleanup/die/on_signal paths.
REINSTALL_ARMED=false
REINSTALL_STAGE_DIR=''
REINSTALL_HOST=''
REINSTALL_NEW_HOST=''
REINSTALL_HOST_VALID=true
REINSTALL_NEED_GPGV=false
REINSTALL_FIRMWARE='bios'
REINSTALL_DISK=''
REINSTALL_ROOT_VG=''
REINSTALL_DISK_SECTORS=0
REINSTALL_DISK_SIZE=''
REINSTALL_GRUB_FS=''
REINSTALL_V4_MODE=''
REINSTALL_V4_IFACE=''
REINSTALL_V4_ADDR=''
REINSTALL_V4_PREFIX=''
REINSTALL_V4_NETMASK=''
REINSTALL_V4_GW=''
REINSTALL_V4_MAC=''
REINSTALL_V6_MODE='none'
REINSTALL_V6_IFACE=''
REINSTALL_V6_ADDR=''
REINSTALL_V6_GW=''
REINSTALL_V6_EXTRA=''
REINSTALL_V6_MAC=''
# Number of IPv6 default routes found while their NICs had no global IPv6 address (mode stays none).
REINSTALL_V6_ROUTES_NOADDR=0
REINSTALL_KEYS_DISCARDED=0
# Set by reinstall_check_keys when no usable key exists; the key is then pasted after all
# read-only checks. REINSTALL_KEY_PASTED_INDEX is the REINSTALL_KEYS index of that key (-1: none).
REINSTALL_KEYS_NEED_PASTE=false
REINSTALL_KEYS_PASTE_REASON=''
REINSTALL_KEY_PASTED_INDEX=-1
# Set by reinstall_select_keys: the SHA256 fingerprint of the key this SSH session logged in with
# (empty: unknown), and the counts of keys deselected or replaced.
REINSTALL_SESSION_FP=''
REINSTALL_KEYS_DESELECTED=0
REINSTALL_KEYS_REPLACED=0
REINSTALL_PASTED_LINE=''
REINSTALL_PASTED_FP=''
REINSTALL_KEYS_FILE_OVERRIDE=''
REINSTALL_ROOT_PASS=''
REINSTALL_ROOT_HASH=''
declare -a REINSTALL_KEYS=() REINSTALL_KEY_FPS=() REINSTALL_KEY_HAS_OPTS=() REINSTALL_LEFTOVERS=() REINSTALL_CUSTOM_TMPS=()

# Overridable wrapper so offline tests can feed recorded `ip` output.
reinstall_ip() {
  ip "$@"
}

reinstall_fail() {
  local IFS=' '
  die "无法重装：$*"
}

# Join arguments with single spaces. The script runs with IFS=$'\n\t', so a bare "${arr[*]}"
# would put each element on its own line.
reinstall_join() {
  local IFS=' '
  printf '%s' "$*"
}

# Dotted-quad IPv4 with four fields of 0-255.
reinstall_is_ipv4() {
  local IFS=. part
  local -a parts=()
  [[ "$1" =~ ^[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}$ ]] || return 1
  read -r -a parts <<<"$1"
  for part in "${parts[@]}"; do
    (( 10#$part <= 255 )) || return 1
  done
}

reinstall_parse_test_mode() {
  case "${VPS_INIT_REINSTALL_TEST:-}" in
    '') REINSTALL_TEST_MODE='' ;;
    dry-run|selfcheck-fail|no-reboot) REINSTALL_TEST_MODE=$VPS_INIT_REINSTALL_TEST ;;
    *) die "VPS_INIT_REINSTALL_TEST 取值无效：${VPS_INIT_REINSTALL_TEST}（仅支持 dry-run、selfcheck-fail、no-reboot）。" ;;
  esac
  REINSTALL_KEYS_FILE_OVERRIDE=''
  if [[ -n "${VPS_INIT_REINSTALL_KEYS_FILE:-}" ]]; then
    [[ "${VPS_INIT_REINSTALL_TEST:-}" == dry-run ]] || die 'VPS_INIT_REINSTALL_KEYS_FILE 只能与 VPS_INIT_REINSTALL_TEST=dry-run 一起使用。'
    REINSTALL_KEYS_FILE_OVERRIDE=$VPS_INIT_REINSTALL_KEYS_FILE
    REINSTALL_AUTHORIZED_KEYS=$VPS_INIT_REINSTALL_KEYS_FILE
  fi
}

# ---- 遗留检测与清理 ----------------------------------------------------------

reinstall_strip_mark_block() {
  awk -v b="$REINSTALL_MARK_BEGIN" -v e="$REINSTALL_MARK_END" '
    $0 == b { skip = 1; next }
    $0 == e { skip = 0; next }
    !skip { print }
  ' "$1"
}

reinstall_custom_cfg_has_mark() {
  [[ -f "$REINSTALL_CUSTOM_CFG" ]] && grep -Fxq -- "$REINSTALL_MARK_BEGIN" "$REINSTALL_CUSTOM_CFG"
}

reinstall_next_entry_is_ours() {
  command -v grub-editenv >/dev/null 2>&1 || return 1
  grub-editenv list 2>/dev/null | grep -Fxq -- "next_entry=$REINSTALL_GRUB_ENTRY_ID"
}

# Temporary custom.cfg rewrites (mktemp next to custom.cfg) left behind by an interrupted run.
reinstall_custom_tmp_files() {
  local f
  REINSTALL_CUSTOM_TMPS=()
  for f in "$REINSTALL_CUSTOM_CFG".404tmp.*; do
    if [[ -e "$f" || -L "$f" ]]; then REINSTALL_CUSTOM_TMPS+=("$f"); fi
  done
  (( ${#REINSTALL_CUSTOM_TMPS[@]} > 0 ))
}

# Fill REINSTALL_LEFTOVERS; succeed when any of the six signals is present. The custom.cfg
# backup is tested with -f here and in reinstall_cleanup alike.
reinstall_detect_leftover() {
  REINSTALL_LEFTOVERS=()
  if [[ -e "$REINSTALL_BOOT_DIR" ]]; then REINSTALL_LEFTOVERS+=("$REINSTALL_BOOT_DIR"); fi
  if [[ -e "$REINSTALL_BOOT_TMP_DIR" ]]; then REINSTALL_LEFTOVERS+=("$REINSTALL_BOOT_TMP_DIR"); fi
  if reinstall_custom_cfg_has_mark; then REINSTALL_LEFTOVERS+=("$REINSTALL_CUSTOM_CFG 中的 404-reinstall 启动项"); fi
  if reinstall_next_entry_is_ours; then REINSTALL_LEFTOVERS+=("GRUB next_entry=$REINSTALL_GRUB_ENTRY_ID"); fi
  if [[ -f "$REINSTALL_CUSTOM_BAK" ]]; then REINSTALL_LEFTOVERS+=("$REINSTALL_CUSTOM_BAK（custom.cfg 备份）"); fi
  if reinstall_custom_tmp_files; then REINSTALL_LEFTOVERS+=("${REINSTALL_CUSTOM_TMPS[@]}"); fi
  (( ${#REINSTALL_LEFTOVERS[@]} > 0 ))
}

# Remove everything a reinstall preparation may have created. Safe to run repeatedly, and it
# only touches custom.cfg / next_entry when they carry this script's marker or entry id.
reinstall_cleanup() {
  local tmp
  if [[ -n "$REINSTALL_STAGE_DIR" ]]; then rm -rf -- "$REINSTALL_STAGE_DIR"; fi
  REINSTALL_STAGE_DIR=''
  rm -rf -- "$REINSTALL_BOOT_DIR" "$REINSTALL_BOOT_TMP_DIR"
  if reinstall_custom_tmp_files; then
    rm -f -- "${REINSTALL_CUSTOM_TMPS[@]}"
    log '已删除中断留下的 custom.cfg 临时文件'
  fi
  if [[ -f "$REINSTALL_CUSTOM_BAK" ]]; then
    mv -f -- "$REINSTALL_CUSTOM_BAK" "$REINSTALL_CUSTOM_CFG"
    log "已从备份还原 $REINSTALL_CUSTOM_CFG"
  elif reinstall_custom_cfg_has_mark; then
    tmp=$(mktemp "$REINSTALL_CUSTOM_CFG.404tmp.XXXXXX")
    reinstall_strip_mark_block "$REINSTALL_CUSTOM_CFG" >"$tmp"
    if grep -q '[^[:space:]]' "$tmp"; then
      chmod 0644 -- "$tmp"
      mv -f -- "$tmp" "$REINSTALL_CUSTOM_CFG"
      log "已移除 $REINSTALL_CUSTOM_CFG 中的 404-reinstall 启动项"
    else
      rm -f -- "$tmp" "$REINSTALL_CUSTOM_CFG"
      log "已删除只含 404-reinstall 启动项的 $REINSTALL_CUSTOM_CFG"
    fi
  fi
  if reinstall_next_entry_is_ours; then
    grub-editenv - unset next_entry
    log '已清除 GRUB next_entry'
  fi
}

# Called from cleanup, die and on_signal while REINSTALL_ARMED is true.
reinstall_abort_cleanup() {
  [[ "${REINSTALL_ARMED:-false}" == true ]] || return 0
  REINSTALL_ARMED=false
  trap '' HUP INT TERM
  warn '重装准备未完成，正在清理已下载的文件和 GRUB 启动项。'
  reinstall_cleanup || true
  if reinstall_detect_leftover; then
    warn "仍有遗留：$(reinstall_join "${REINSTALL_LEFTOVERS[@]}")；请重新运行 [9] 清除，或手动删除后再重启。"
  else
    warn '已清理，系统启动项未改变。'
  fi
}

reinstall_check_leftover() {
  local item
  reinstall_detect_leftover || return 0
  warn '检测到上次未完成的重装准备（下次重启可能会清空整机）'
  for item in "${REINSTALL_LEFTOVERS[@]}"; do warn "  - $item"; done
  if ! ask_yes_no '是否清除这些遗留？' true; then
    log '已保留上次的重装准备，未做任何修改。'
    exit 0
  fi
  acquire_lock
  reinstall_cleanup
  if reinstall_detect_leftover; then
    reinstall_fail "清除后仍有遗留：$(reinstall_join "${REINSTALL_LEFTOVERS[@]}")"
  fi
  log '已清除上次的重装准备。'
}

# ---- 环境检查（只读） --------------------------------------------------------

reinstall_ip4_to_int() {
  local IFS=.
  local a b c d
  read -r a b c d <<<"$1"
  printf '%u\n' $(( (a << 24) + (b << 16) + (c << 8) + d ))
}

reinstall_prefix_to_mask4() {
  local p=$1 mask=0
  if (( p > 0 )); then mask=$(( (0xFFFFFFFF << (32 - p)) & 0xFFFFFFFF )); fi
  printf '%d.%d.%d.%d\n' $(( (mask >> 24) & 255 )) $(( (mask >> 16) & 255 )) $(( (mask >> 8) & 255 )) $(( mask & 255 ))
}

reinstall_ipv4_in_subnet() {
  local ip_i gw_i mask_i=0 prefix=$2
  ip_i=$(reinstall_ip4_to_int "$1")
  gw_i=$(reinstall_ip4_to_int "$3")
  if (( prefix > 0 )); then mask_i=$(( (0xFFFFFFFF << (32 - prefix)) & 0xFFFFFFFF )); fi
  (( (ip_i & mask_i) == (gw_i & mask_i) ))
}

# Print the word after $1 in the route line $2 (e.g. "via", "dev", "src").
reinstall_route_field() {
  awk -v k="$1" '{ for (i = 1; i < NF; i++) if ($i == k) { print $(i + 1); exit } }' <<<"$2"
}

# 1. root（已在入口检查）、Debian 12/13、amd64
reinstall_check_system() {
  local os_id='' os_ver='' arch
  [[ -r /etc/os-release ]] || reinstall_fail '无法读取 /etc/os-release'
  os_id=$(awk -F= '$1 == "ID" { gsub(/"/, "", $2); print $2 }' /etc/os-release)
  os_ver=$(awk -F= '$1 == "VERSION_ID" { gsub(/"/, "", $2); print $2 }' /etc/os-release)
  if [[ "$os_id" != debian || ! "$os_ver" =~ ^(12|13)$ ]]; then
    reinstall_fail "仅支持 Debian 12 或 13（当前 ID=${os_id:-未知} VERSION_ID=${os_ver:-未知}）"
  fi
  command -v dpkg >/dev/null 2>&1 || reinstall_fail '缺少 dpkg，无法确认架构'
  arch=$(dpkg --print-architecture 2>/dev/null || true)
  [[ "$arch" == amd64 ]] || reinstall_fail "仅支持 amd64 架构（当前 ${arch:-未知}）"
}

# 2. KVM、非容器、无 /proc/vz
reinstall_check_virt() {
  local virt
  command -v systemd-detect-virt >/dev/null 2>&1 || reinstall_fail '缺少 systemd-detect-virt，无法确认虚拟化环境'
  virt=$(systemd-detect-virt 2>/dev/null || true)
  [[ "$virt" == kvm ]] || reinstall_fail "仅支持 KVM 虚拟化（当前 systemd-detect-virt=${virt:-unknown}）"
  if systemd-detect-virt -qc 2>/dev/null; then reinstall_fail '不支持容器环境'; fi
  [[ ! -e /proc/vz ]] || reinstall_fail '不支持 OpenVZ 环境（检测到 /proc/vz）'
}

# 3. 固件：BIOS，或 64 位 UEFI 且 Secure Boot 未开启（读 REINSTALL_SYS_ROOT）
# The SecureBoot variable starts with 4 attribute bytes; the 5th byte is the state (0 off, 1 on).
reinstall_check_firmware() {
  local efi="$REINSTALL_SYS_ROOT/firmware/efi" file size sb
  REINSTALL_FIRMWARE='bios'
  if [[ ! -d "$efi" ]]; then
    log '固件：BIOS'
    return 0
  fi
  file="$efi/fw_platform_size"
  size=$(cat -- "$file" 2>/dev/null) || reinstall_fail "无法读取 UEFI 固件位数（$file）"
  [[ "$size" == 64 ]] || reinstall_fail "仅支持 64 位 UEFI（当前 $size 位）"
  file="$efi/efivars/SecureBoot-8be4df61-93ca-11d2-aa0d-00e098032b8c"
  if [[ ! -e "$file" ]]; then
    log '固件没有 Secure Boot 变量，按未开启处理'
  else
    sb=$(od -An -tu1 -j4 -N1 -- "$file" 2>/dev/null | tr -d '[:space:]') || sb=''
    if [[ "$sb" == 1 ]]; then
      reinstall_fail 'Secure Boot 已开启：请先在商家面板或固件设置里关闭 Secure Boot，再运行 [9]'
    fi
    [[ "$sb" == 0 ]] || reinstall_fail "无法确认 Secure Boot 状态（读取 $file 失败）"
  fi
  REINSTALL_FIRMWARE='uefi'
  log '固件：UEFI（64 位，Secure Boot 未开启）'
}

# 4. 内存 >= 512 MiB
reinstall_check_memory() {
  local mem_kb
  mem_kb=$(awk '$1 == "MemTotal:" { print $2 }' /proc/meminfo)
  if [[ ! "$mem_kb" =~ ^[0-9]+$ ]] || (( mem_kb < 524288 )); then
    reinstall_fail "内存不足 512 MiB（MemTotal=${mem_kb:-0} KiB）"
  fi
}

# 5b. 目标盘 >= 4 GiB，且同扇区数的块设备恰好 1 块（读 REINSTALL_SYS_ROOT）
reinstall_check_disk_sizes() {
  local disk=$1 sectors blk name size count=0
  [[ -r "$REINSTALL_SYS_ROOT/block/$disk/size" ]] || reinstall_fail "无法读取目标盘 /dev/$disk 的扇区数"
  sectors=$(<"$REINSTALL_SYS_ROOT/block/$disk/size")
  if [[ ! "$sectors" =~ ^[0-9]+$ ]] || (( sectors < REINSTALL_MIN_SECTORS )); then
    reinstall_fail "目标盘 /dev/$disk 小于 4 GiB（扇区数 ${sectors:-0}）"
  fi
  for blk in "$REINSTALL_SYS_ROOT"/block/*; do
    [[ -r "$blk/size" ]] || continue
    name=${blk##*/}
    case "$name" in loop*|ram*|zram*|sr*|nbd*|fd*|dm-*) continue ;; esac
    size=$(<"$blk/size")
    if [[ "$size" == "$sectors" ]]; then count=$((count + 1)); fi
  done
  if (( count != 1 )); then
    reinstall_fail "与目标盘 /dev/$disk 扇区数（$sectors）相同的块设备有 $count 块，要求恰好 1 块"
  fi
  REINSTALL_DISK=$disk
  REINSTALL_DISK_SECTORS=$sectors
}

reinstall_is_plain_partition() {
  [[ "$1" =~ ^/dev/(vd[a-z]+[0-9]+|sd[a-z]+[0-9]+|nvme[0-9]+n[0-9]+p[0-9]+)$ ]]
}

# lsblk 只列出根逻辑卷用到的盘。还要检查整块目标盘涉及的所有卷组。
reinstall_check_lvm_groups() {
  local disk=$1 rows pv vg chain type other
  local -A on_disk=() outside=() pv_disks=()
  rows=$(LVM_SUPPRESS_FD_WARNINGS=1 pvs --noheadings -o pv_name,vg_name 2>/dev/null) ||
    reinstall_fail '无法读取 LVM 物理卷列表'
  [[ -n "$rows" ]] || reinstall_fail '无法读取 LVM 物理卷列表'
  while IFS=$' \t' read -r pv vg; do
    [[ -n "$vg" ]] || continue
    # 物理卷可能位于加密层或 RAID 上，直接父设备未必是整盘。
    chain=$(lsblk -rn --inverse -o NAME,TYPE "$pv" 2>/dev/null) ||
      reinstall_fail "无法确认物理卷 $pv 所在的盘"
    pv_disks=()
    while IFS=$' \t' read -r other type; do
      if [[ "$type" == disk ]]; then pv_disks[$other]=1; fi
    done <<<"$chain"
    (( ${#pv_disks[@]} > 0 )) || reinstall_fail "无法确认物理卷 $pv 所在的盘"
    for other in "${!pv_disks[@]}"; do
      if [[ "$other" == "$disk" ]]; then
        on_disk[$vg]=1
      else
        outside[$vg]="$pv 在 /dev/$other 上"
      fi
    done
  done <<<"$rows"
  [[ -n "${on_disk[$REINSTALL_ROOT_VG]:-}" ]] || reinstall_fail '无法读取 LVM 物理卷列表'
  # 同一卷组在其他盘上的物理卷可能先列出。
  for vg in "${!on_disk[@]}"; do
    if [[ -n "${outside[$vg]:-}" ]]; then
      reinstall_fail "卷组 $vg 有物理卷在 /dev/$disk 以外（${outside[$vg]}），重装会破坏它，不支持"
    fi
  done
}

reinstall_resolve_lvm_disk() {
  local root_src=$1 type chain name disk vg lv_dev=$1
  local -A seen=()
  local -a disks=()
  type=$(lsblk -ndo TYPE "$root_src" 2>/dev/null) || type=''
  [[ "$type" == lvm ]] || reinstall_fail "根分区 $root_src 不是 LVM 逻辑卷（类型 ${type:-未知}），不支持"
  chain=$(lsblk -rn --inverse -o NAME,TYPE "$root_src" 2>/dev/null) || chain=''
  [[ -n "$chain" ]] || reinstall_fail "无法读取根分区 $root_src 的设备链"
  while IFS=$' \t' read -r name type; do
    case "$type" in
      lvm|part) ;;
      disk)
        if [[ -z "${seen[$name]:-}" ]]; then
          seen[$name]=1
          disks+=("$name")
        fi
        ;;
      *) reinstall_fail "根分区所在的设备链里有 $type（$name），只支持单盘 LVM，不支持加密、软 RAID 等" ;;
    esac
  done <<<"$chain"
  if (( ${#disks[@]} != 1 )); then
    reinstall_fail "根分区所在的 LVM 逻辑卷用到了 ${#disks[@]} 块盘（$(reinstall_join "${disks[@]}")），只支持单盘 LVM"
  fi
  disk=${disks[0]}
  [[ "$disk" =~ ^(vd[a-z]+|sd[a-z]+|nvme[0-9]+n[0-9]+)$ ]] ||
    reinstall_fail "根分区所在的盘 /dev/$disk 不是支持的磁盘类型"
  if ! command -v lvs >/dev/null 2>&1 || ! command -v pvs >/dev/null 2>&1; then
    reinstall_fail '缺少 LVM 工具（lvs/pvs），无法确认卷组'
  fi
  # lvs 会把 /dev/dm-N 当作卷组名，需传入对应的 mapper 路径。
  if [[ "$root_src" == /dev/dm-* ]]; then
    name=$(lsblk -ndo NAME "$root_src" 2>/dev/null) || name=''
    [[ -n "$name" ]] || reinstall_fail "无法确认根分区 $root_src 所在的卷组"
    lv_dev="/dev/mapper/$name"
  fi
  vg=$(LVM_SUPPRESS_FD_WARNINGS=1 lvs --noheadings -o vg_name "$lv_dev" 2>/dev/null) || vg=''
  IFS=$' \t' read -r REINSTALL_ROOT_VG <<<"$vg"
  [[ -n "$REINSTALL_ROOT_VG" ]] || reinstall_fail "无法确认根分区 $root_src 所在的卷组"
  reinstall_check_lvm_groups "$disk"
  REINSTALL_DISK=$disk
  log "根分区在 LVM 上：卷组 $REINSTALL_ROOT_VG，所在盘 /dev/$disk"
}

reinstall_check_boot_disk() {
  local src bdisk
  src=$(findmnt -n -o SOURCE /boot 2>/dev/null || true)
  [[ -n "$src" ]] || return 0
  reinstall_is_plain_partition "$src" || reinstall_fail "/boot 不是普通分区（当前 $src），不支持"
  bdisk=$(lsblk -ndo PKNAME "$src" 2>/dev/null) || bdisk=''
  [[ "$bdisk" == "$REINSTALL_DISK" ]] || reinstall_fail "/boot 在 $src（/dev/$bdisk）上，与根分区不在同一块盘，不支持"
}

# 5. 根分区支持普通分区和单盘 LVM，独立 /boot 必须在同盘普通分区上
reinstall_check_disk() {
  local root_src disk size
  REINSTALL_ROOT_VG=''
  root_src=$(findmnt -n -o SOURCE / 2>/dev/null || true)
  [[ -n "$root_src" ]] || reinstall_fail '无法识别根分区设备'
  if reinstall_is_plain_partition "$root_src"; then
    disk=$(lsblk -no PKNAME "$root_src" 2>/dev/null | head -n 1 || true)
    [[ -n "$disk" ]] || reinstall_fail "无法获取根分区所在整盘（root=$root_src）"
  elif [[ "$root_src" =~ ^/dev/mapper/[A-Za-z0-9._+-]+$ || "$root_src" =~ ^/dev/dm-[0-9]+$ ]]; then
    reinstall_resolve_lvm_disk "$root_src"
    disk=$REINSTALL_DISK
  else
    reinstall_fail "根分区设备不支持（当前 $root_src，只支持普通分区和单盘 LVM）"
  fi
  reinstall_check_disk_sizes "$disk"
  reinstall_check_boot_disk
  size=$(lsblk -ndo SIZE "/dev/$disk" 2>/dev/null | tr -d '[:space:]' || true)
  REINSTALL_DISK_SIZE=${size:-"$REINSTALL_DISK_SECTORS 扇区"}
}

# 6. GRUB：工具、next_entry 与 41_custom 逻辑、无抽象层、ext2/xfs
reinstall_check_grub() {
  local cmd abstraction
  for cmd in grub-reboot grub-editenv grub-probe grub-mkrelpath; do
    command -v "$cmd" >/dev/null 2>&1 || reinstall_fail "缺少 GRUB 工具：$cmd"
  done
  [[ -r "$REINSTALL_GRUB_CFG" ]] || reinstall_fail "缺少 $REINSTALL_GRUB_CFG"
  grep -Fq 'next_entry' "$REINSTALL_GRUB_CFG" || reinstall_fail "$REINSTALL_GRUB_CFG 中没有 next_entry 逻辑"
  grep -Fq '41_custom' "$REINSTALL_GRUB_CFG" || reinstall_fail "$REINSTALL_GRUB_CFG 中没有 41_custom"
  abstraction=$(grub-probe --target=abstraction /boot/grub 2>/dev/null || true)
  if [[ "$abstraction" =~ (^|[[:space:]])lvm([[:space:]]|$) ]]; then
    reinstall_fail '/boot 在 LVM 逻辑卷里（GRUB 无法在那里清除一次性启动标记，自检失败时会反复进入安装器），只支持 /boot 为单独普通分区的 LVM 机器'
  fi
  [[ -z "$abstraction" ]] || reinstall_fail "/boot/grub 使用了不支持的抽象层（$abstraction）"
  REINSTALL_GRUB_FS=$(grub-probe --target=fs /boot/grub 2>/dev/null || true)
  if [[ "$REINSTALL_GRUB_FS" != ext2 && "$REINSTALL_GRUB_FS" != xfs ]]; then
    reinstall_fail "/boot/grub 文件系统不支持（当前 ${REINSTALL_GRUB_FS:-unknown}，仅支持 ext2/3/4 和 xfs）"
  fi
}

# 6b. 仅 UEFI：EFI 分区是与根分区同盘的普通 vfat 分区，且由 Debian 的 GRUB-EFI 引导。
# 不读写固件启动项（NVRAM）：一次性启动仍由 /boot/grub/custom.cfg + grub-reboot 完成。
reinstall_check_esp() {
  local line src fstype edisk pkg ok=false cfg="$REINSTALL_ESP_DIR/EFI/debian/grub.cfg"
  local efi_bin="$REINSTALL_ESP_DIR/EFI/debian/grubx64.efi"
  line=$(findmnt -n -o SOURCE,FSTYPE "$REINSTALL_ESP_DIR" 2>/dev/null || true)
  [[ -n "$line" ]] || reinstall_fail "UEFI 机器上没有挂载 $REINSTALL_ESP_DIR（EFI 分区），不支持"
  IFS=$' \t' read -r src fstype <<<"$line"
  [[ "$fstype" == vfat ]] || reinstall_fail "$REINSTALL_ESP_DIR 不是 FAT 文件系统（当前 $fstype），不支持"
  if [[ ! "$src" =~ ^/dev/(vd[a-z]+[0-9]+|sd[a-z]+[0-9]+|nvme[0-9]+n[0-9]+p[0-9]+)$ ]]; then
    reinstall_fail "EFI 分区不是普通分区（当前 $src），不支持"
  fi
  edisk=$(lsblk -no PKNAME "$src" 2>/dev/null | head -n 1 || true)
  [[ "$edisk" == "$REINSTALL_DISK" ]] ||
    reinstall_fail "EFI 分区 $src 在 /dev/$edisk 上，与根分区不在同一块盘，不支持"
  # Two layouts. Signed (vendor images): EFI/debian/grub.cfg is a stub that must hand over with
  # configfile. Unsigned grub-efi-amd64 (what [9] installs itself): no stub, the GRUB prefix is
  # compiled into EFI/debian/grubx64.efi, so that file and the package must be there.
  if [[ -e "$cfg" ]]; then
    if [[ ! -r "$cfg" ]] || ! grep -Eq '^[[:space:]]*configfile[[:space:]]' "$cfg"; then
      reinstall_fail "没有找到 Debian 的 GRUB-EFI 引导配置（$cfg），不支持"
    fi
  elif [[ ! -f "$efi_bin" ]] ||
    [[ "$(dpkg-query -W -f='${Status}' grub-efi-amd64 2>/dev/null || true)" != 'install ok installed' ]]; then
    reinstall_fail "EFI 分区上既没有 Debian 的 GRUB-EFI 引导配置（$cfg），也没有 grub-efi-amd64 安装的 $efi_bin，不支持"
  fi
  for pkg in grub-efi-amd64 grub-efi-amd64-signed; do
    if [[ "$(dpkg-query -W -f='${Status}' "$pkg" 2>/dev/null || true)" == 'install ok installed' ]]; then
      ok=true
      break
    fi
  done
  [[ "$ok" == true ]] ||
    reinstall_fail '未安装 Debian 的 GRUB-EFI 软件包（grub-efi-amd64 或 grub-efi-amd64-signed），不支持'
  log "EFI 分区：$src（vfat），Debian GRUB-EFI"
}

# 7. kexec 不能绕过 GRUB
# Matches LOAD_KEXEC=true, LOAD_KEXEC="true" and LOAD_KEXEC='true'.
reinstall_check_kexec() {
  if [[ -f "$REINSTALL_KEXEC_DEFAULT" ]] &&
    grep -Eq "^[[:space:]]*LOAD_KEXEC[[:space:]]*=[[:space:]]*[\"']?true[\"']?" "$REINSTALL_KEXEC_DEFAULT"; then
    reinstall_fail "$REINSTALL_KEXEC_DEFAULT 启用了 LOAD_KEXEC=true，重启会绕过 GRUB"
  fi
}

# Prefer debian-archive-keyring.gpg, fall back to the .pgp next to it (Debian 13 ships .pgp).
reinstall_pick_keyring() {
  local candidate
  REINSTALL_KEYRING=''
  for candidate in "$REINSTALL_KEYRING_DIR/debian-archive-keyring.gpg" "$REINSTALL_KEYRING_DIR/debian-archive-keyring.pgp"; do
    if [[ -r "$candidate" ]]; then
      REINSTALL_KEYRING=$candidate
      return 0
    fi
  done
  reinstall_fail "缺少 Debian 密钥环：$REINSTALL_KEYRING_DIR/debian-archive-keyring.gpg 或 .pgp"
}

# 8. 工具与密钥环。gpgv 不是必需项：Debian 13 的 apt 改用 sqv，缺少时确认后再安装。
reinstall_check_tools() {
  local cmd
  for cmd in curl cpio gzip sha256sum openssl ssh-keygen wc stty; do
    command -v "$cmd" >/dev/null 2>&1 || reinstall_fail "缺少必要工具：$cmd"
  done
  REINSTALL_NEED_GPGV=false
  if ! command -v gpgv >/dev/null 2>&1; then REINSTALL_NEED_GPGV=true; fi
  reinstall_pick_keyring
}

# 9. /boot 所在文件系统剩余 >= 200 MiB
reinstall_check_boot_space() {
  local avail
  avail=$(df -Pk /boot 2>/dev/null | awk 'NR == 2 { print $4 }')
  if [[ ! "$avail" =~ ^[0-9]+$ ]] || (( avail < 204800 )); then
    reinstall_fail "/boot 所在文件系统剩余空间不足 200 MiB（当前 $(( ${avail:-0} / 1024 )) MiB）"
  fi
}

# Print the options field of an authorized_keys line (empty when the line starts with the key
# type). The field ends at the first whitespace outside double quotes; \" inside quotes is kept.
reinstall_key_options() {
  local line=$1 first ch opts='' quoted=false i
  line=${line#"${line%%[![:space:]]*}"}
  first=${line%%[[:space:]]*}
  if [[ "$first" =~ ^(ssh-|ecdsa-|sk-) ]]; then return 0; fi
  for (( i = 0; i < ${#line}; i++ )); do
    ch=${line:i:1}
    if [[ "$quoted" == true && "$ch" == "\\" ]]; then
      opts+=${line:i:2}
      i=$((i + 1))
      continue
    fi
    if [[ "$ch" == '"' ]]; then
      if [[ "$quoted" == true ]]; then quoted=false; else quoted=true; fi
    elif [[ "$quoted" == false && ( "$ch" == ' ' || "$ch" == $'\t' ) ]]; then
      break
    fi
    opts+=$ch
  done
  printf '%s' "$opts"
}

# Succeed when an options field contains command= or restrict (option names are case-insensitive).
reinstall_key_options_restricted() {
  local opts=$1 ch name='' in_name=true quoted=false i
  for (( i = 0; i <= ${#opts}; i++ )); do
    ch=${opts:i:1}
    if [[ "$quoted" == true ]]; then
      if [[ "$ch" == "\\" ]]; then i=$((i + 1)); elif [[ "$ch" == '"' ]]; then quoted=false; fi
      continue
    fi
    if [[ -z "$ch" || "$ch" == ',' ]]; then
      name=${name,,}
      if [[ "$name" == command || "$name" == restrict ]]; then return 0; fi
      name='' in_name=true
      continue
    fi
    if [[ "$ch" == '"' ]]; then quoted=true; continue; fi
    if [[ "$ch" == '=' ]]; then in_name=false; continue; fi
    if [[ "$in_name" == true ]]; then name+=$ch; fi
  done
  return 1
}

# Print the key type of an authorized_keys line: the first field after the options field.
reinstall_key_type() {
  local line=$1 opts rest
  line=${line#"${line%%[![:space:]]*}"}
  opts=$(reinstall_key_options "$line")
  rest=${line:${#opts}}
  rest=${rest#"${rest%%[![:space:]]*}"}
  printf '%s' "${rest%%[[:space:]]*}"
}

# Key types the new Debian 13 sshd accepts for login (ssh-dss is gone).
reinstall_key_type_allowed() {
  case "$1" in
    ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp256|ecdsa-sha2-nistp384|ecdsa-sha2-nistp521|sk-ssh-ed25519@openssh.com|sk-ecdsa-sha2-nistp256@openssh.com) return 0 ;;
  esac
  return 1
}

# A line can log in to the new system: no command=/restrict option and an allowed key type.
reinstall_key_loginable() {
  local line=$1 opts
  opts=$(reinstall_key_options "$line")
  if [[ -n "$opts" ]] && reinstall_key_options_restricted "$opts"; then return 1; fi
  reinstall_key_type_allowed "$(reinstall_key_type "$line")"
}

# 10. root 的 authorized_keys：有效行原样保留（含 options），可登录行在前、其余行在后（各自保持原顺序），
# 因为 sshd 按文件顺序使用第一条匹配的行。没有可读文件、没有有效公钥或没有可登录行时不再失败，只记录
# 原因，由 reinstall_collect_pasted_key 在全部只读检查后当场粘贴。
reinstall_check_keys() {
  local line='' fp has_opts usable=0
  local -a other_keys=() other_fps=() other_opts=()
  REINSTALL_KEYS=() REINSTALL_KEY_FPS=() REINSTALL_KEY_HAS_OPTS=() REINSTALL_KEYS_DISCARDED=0
  REINSTALL_KEYS_NEED_PASTE=false REINSTALL_KEYS_PASTE_REASON='' REINSTALL_KEY_PASTED_INDEX=-1
  if [[ ! -r "$REINSTALL_AUTHORIZED_KEYS" || -d "$REINSTALL_AUTHORIZED_KEYS" ]]; then
    REINSTALL_KEYS_NEED_PASTE=true
    REINSTALL_KEYS_PASTE_REASON="不存在可读的 $REINSTALL_AUTHORIZED_KEYS"
    return 0
  fi
  while IFS= read -r line || [[ -n "$line" ]]; do
    line=${line%$'\r'}
    if [[ -z "${line//[[:space:]]/}" || "$line" =~ ^[[:space:]]*# ]]; then
      REINSTALL_KEYS_DISCARDED=$((REINSTALL_KEYS_DISCARDED + 1))
      continue
    fi
    if fp=$(printf '%s\n' "$line" | ssh-keygen -l -f - 2>/dev/null) && [[ -n "$fp" ]]; then
      if [[ -n "$(reinstall_key_options "$line")" ]]; then has_opts=true; else has_opts=false; fi
      if reinstall_key_loginable "$line"; then
        REINSTALL_KEYS+=("$line") REINSTALL_KEY_FPS+=("$fp") REINSTALL_KEY_HAS_OPTS+=("$has_opts")
        usable=$((usable + 1))
      else
        other_keys+=("$line") other_fps+=("$fp") other_opts+=("$has_opts")
      fi
    else
      REINSTALL_KEYS_DISCARDED=$((REINSTALL_KEYS_DISCARDED + 1))
    fi
  done <"$REINSTALL_AUTHORIZED_KEYS"
  REINSTALL_KEYS+=("${other_keys[@]}") REINSTALL_KEY_FPS+=("${other_fps[@]}") REINSTALL_KEY_HAS_OPTS+=("${other_opts[@]}")
  log "公钥检查：有效 ${#REINSTALL_KEYS[@]} 把（可交互登录 $usable 把），丢弃空行/注释/无效行 $REINSTALL_KEYS_DISCARDED 行"
  if (( ${#REINSTALL_KEYS[@]} == 0 )); then
    REINSTALL_KEYS_NEED_PASTE=true
    REINSTALL_KEYS_PASTE_REASON="$REINSTALL_AUTHORIZED_KEYS 中没有有效的 SSH 公钥"
  elif (( usable == 0 )); then
    REINSTALL_KEYS_NEED_PASTE=true
    REINSTALL_KEYS_PASTE_REASON='已有公钥都不能用于新系统登录（带 command=/restrict 限制，或是 Debian 13 不再支持的 ssh-dss）'
  fi
}

# Discard whatever is still buffered on /dev/tty after the pasted line, so the rest of an
# accidental multi-line paste (a private key, say) never answers a later question. read -N
# switches the terminal to non-canonical mode for that read and bash restores it afterwards, so
# a last line without a newline is read too. At most 64 reads of up to 4096 bytes, each waiting
# at most 0.2 s; 256 KiB counts as multi-line straight away. Below that limit, extra Enter
# presses and CRLF line ends just vanish. End a partial echoed line before any warning.
reinstall_drain_tty() {
  local LC_ALL=C chunk buf='' i
  for (( i = 0; i < 64; i++ )); do
    chunk=''
    IFS= read -r -t 0.2 -N 4096 chunk </dev/tty || true
    buf+=$chunk
    if (( ${#buf} >= 262144 )); then break; fi
    [[ -n "$chunk" ]] || break
  done
  (( ${#buf} >= 262144 )) || [[ -n "${buf//[$' \t\r\n']/}" ]] || return 1
  if [[ "$buf" != *$'\n' ]]; then printf '\n' >/dev/tty || true; fi
}

# Read and validate a bare public key. Return 1 for an empty reply.
reinstall_read_pasted_line() {
  local prompt=$1 enter_hint=$2 line='' first fps fp
  while true; do
    line=''
    read_tty "$prompt" line
    line=${line%$'\r'}
    line=${line#"${line%%[![:space:]]*}"}
    line=${line%"${line##*[![:space:]]}"}
    if reinstall_drain_tty; then
      if [[ "$line" == -----BEGIN* ]]; then
        warn '这是私钥，不是公钥！请粘贴 .pub 文件的内容；这把私钥已经显示在屏幕上，建议更换'
      fi
      warn '检测到多行内容，请只粘贴一行公钥'
      continue
    fi
    [[ -n "$line" ]] || return 1
    if [[ "$line" == -----BEGIN* ]]; then
      warn '这是私钥，不是公钥！请粘贴 .pub 文件的内容；这把私钥已经显示在屏幕上，建议更换'
      continue
    fi
    # Only a bare public key line: its first field must be an allowed key type, no options.
    first=${line%%[[:space:]]*}
    if [[ "$first" == ssh-dss ]]; then
      warn 'ssh-dss（DSA）公钥在 Debian 13 上已不能使用，请换一把 ed25519 或 RSA 公钥'
      continue
    fi
    fps=$(ssh_public_key_fingerprints <<<"$line" 2>/dev/null || true)
    if ! reinstall_key_type_allowed "$first"; then
      if [[ -n "$fps" && -n "$(reinstall_key_options "$line")" ]]; then
        warn '请只粘贴 .pub 文件里的公钥，不要带 from=、command= 等选项'
      else
        warn "公钥无效，请重新粘贴（$enter_hint）"
      fi
      continue
    fi
    fp=$(printf '%s\n' "$line" | ssh-keygen -l -f - 2>/dev/null || true)
    if [[ -z "$fps" || "$fps" == *$'\n'* || -z "$fp" || "$fp" == *$'\n'* ]]; then
      warn "公钥无效，请重新粘贴（$enter_hint）"
      continue
    fi
    REINSTALL_PASTED_LINE=$line REINSTALL_PASTED_FP=$fp
    return 0
  done
}

reinstall_print_pasted_fingerprint() {
  printf '%s\n' "$REINSTALL_PASTED_FP"
  printf '请在你的电脑上运行 ssh-keygen -lf ~/.ssh/id_ed25519.pub（换成你的公钥文件），确认指纹一致\n'
}

# No usable key on this machine: ask for one pasted line. Nothing is written anywhere here; an
# empty answer cancels the reinstall.
reinstall_collect_pasted_key() {
  if ! tty_available; then
    reinstall_fail "${REINSTALL_KEYS_PASTE_REASON}，且没有交互终端可粘贴公钥"
  fi
  printf '本机 root 没有可用的 SSH 公钥（%s）。\n' "$REINSTALL_KEYS_PASTE_REASON"
  printf '重装后新系统只允许公钥登录，请粘贴一把公钥（一整行，例如 ssh-ed25519 AAAA... 备注）。\n'
  printf '直接回车放弃，不会做任何改动。\n'
  while true; do
    if ! reinstall_read_pasted_line '粘贴 SSH 公钥（直接回车放弃）: ' '直接回车放弃'; then
      log '已放弃，未做任何修改'
      exit 0
    fi
    reinstall_print_pasted_fingerprint
    if ask_yes_no '是否使用这把公钥？' false; then
      # First line of the new authorized_keys: sshd uses the first matching line, so a restricted
      # copy of the same key further down can no longer win.
      REINSTALL_KEYS=("$REINSTALL_PASTED_LINE" "${REINSTALL_KEYS[@]}")
      REINSTALL_KEY_FPS=("$REINSTALL_PASTED_FP" "${REINSTALL_KEY_FPS[@]}")
      REINSTALL_KEY_HAS_OPTS=(false "${REINSTALL_KEY_HAS_OPTS[@]}")
      REINSTALL_KEY_PASTED_INDEX=0
      return 0
    fi
  done
}

# 11. IPv4（必须有）：恰好 1 条默认路由、默认网卡上恰好 1 个全局地址
reinstall_check_ipv4() {
  local -a v4_routes=() v4_addrs=()
  local route cidr
  mapfile -t v4_routes < <(reinstall_ip -4 route show default | sed '/^[[:space:]]*$/d' || true)
  (( ${#v4_routes[@]} == 1 )) || reinstall_fail "IPv4 默认路由必须恰好 1 条（当前 ${#v4_routes[@]} 条）"
  route=${v4_routes[0]}
  REINSTALL_V4_GW=$(reinstall_route_field via "$route")
  REINSTALL_V4_IFACE=$(reinstall_route_field dev "$route")
  if [[ -z "$REINSTALL_V4_GW" || -z "$REINSTALL_V4_IFACE" ]]; then
    reinstall_fail "无法解析 IPv4 默认路由的网关或网卡（$route）"
  fi
  # e.g. RFC 5549 "default via inet6 fe80::1": the word after via is not an IPv4 address.
  reinstall_is_ipv4 "$REINSTALL_V4_GW" || reinstall_fail 'IPv4 默认路由的网关不是 IPv4 地址，暂不支持'
  mapfile -t v4_addrs < <(reinstall_ip -4 -o addr show scope global dev "$REINSTALL_V4_IFACE" | sed '/^[[:space:]]*$/d' || true)
  if (( ${#v4_addrs[@]} != 1 )); then
    reinstall_fail "IPv4 默认网卡 $REINSTALL_V4_IFACE 上的全局地址必须恰好 1 个（当前 ${#v4_addrs[@]} 个）"
  fi
  cidr=$(awk '{ print $4 }' <<<"${v4_addrs[0]}")
  REINSTALL_V4_ADDR=${cidr%/*}
  REINSTALL_V4_PREFIX=${cidr#*/}
  reinstall_is_ipv4 "$REINSTALL_V4_ADDR" || reinstall_fail "IPv4 地址不是合法的 IPv4 地址（$cidr），暂不支持"
  if [[ "$cidr" != */* || ! "$REINSTALL_V4_PREFIX" =~ ^[0-9]{1,2}$ ]] || (( 10#$REINSTALL_V4_PREFIX > 32 )); then
    reinstall_fail "无法解析 IPv4 地址/前缀（$cidr）"
  fi
  REINSTALL_V4_PREFIX=$((10#$REINSTALL_V4_PREFIX))
  REINSTALL_V4_NETMASK=$(reinstall_prefix_to_mask4 "$REINSTALL_V4_PREFIX")
  if grep -qw dynamic <<<"${v4_addrs[0]}"; then
    REINSTALL_V4_MODE='dhcp'
  else
    REINSTALL_V4_MODE='static'
    if (( REINSTALL_V4_PREFIX != 32 )) &&
      ! reinstall_ipv4_in_subnet "$REINSTALL_V4_ADDR" "$REINSTALL_V4_PREFIX" "$REINSTALL_V4_GW"; then
      reinstall_fail 'IPv4 网关不在本网段，第一版不支持'
    fi
  fi
}

# 12. IPv6（可选）：0 条默认路由、或默认路由的网卡上都没有全局地址时不配置；多条不同的默认路由拒绝
reinstall_check_ipv6() {
  local -a v6_routes=() v6_addrs=() cidrs=() extras=()
  local -A v6_kinds=() v6_devs=()
  local route line dynamic=false src c dev noaddr=true
  REINSTALL_V6_MODE='none' REINSTALL_V6_IFACE='' REINSTALL_V6_ADDR='' REINSTALL_V6_GW='' REINSTALL_V6_EXTRA=''
  REINSTALL_V6_ROUTES_NOADDR=0
  mapfile -t v6_routes < <(reinstall_ip -6 route show default | sed '/^[[:space:]]*$/d' || true)
  if (( ${#v6_routes[@]} == 0 )); then
    log '未检测到 IPv6 默认路由，重装后不配置 IPv6'
    return 0
  fi
  # Every default route names a NIC, and none of those NICs has a usable global IPv6 address:
  # IPv6 does not work now, so it is left unconfigured instead of rejected.
  for line in "${v6_routes[@]}"; do
    dev=$(reinstall_route_field dev "$line")
    if [[ -z "$dev" ]]; then noaddr=false; break; fi
    v6_devs["$dev"]=1
  done
  if [[ "$noaddr" == true ]]; then
    for dev in "${!v6_devs[@]}"; do
      mapfile -t v6_addrs < <(reinstall_ip -6 -o addr show scope global dev "$dev" |
        grep -Evw 'temporary|deprecated|tentative' | sed '/^[[:space:]]*$/d' || true)
      if (( ${#v6_addrs[@]} > 0 )); then noaddr=false; break; fi
    done
  fi
  if [[ "$noaddr" == true ]]; then
    REINSTALL_V6_ROUTES_NOADDR=${#v6_routes[@]}
    warn "检测到 ${#v6_routes[@]} 条 IPv6 默认路由，但对应网卡上没有全局 IPv6 地址：当前 IPv6 不可用，重装后不配置 IPv6"
    return 0
  fi
  # dhcpcd and the kernel may both install the RA route: same gateway and NIC, only the metric
  # differs. Those count as one; a route without via or dev is one more kind (empty value).
  for line in "${v6_routes[@]}"; do
    v6_kinds["$(reinstall_route_field via "$line")|$(reinstall_route_field dev "$line")"]=1
  done
  (( ${#v6_kinds[@]} == 1 )) ||
    reinstall_fail "存在多条不同的 IPv6 默认路由（当前 ${#v6_routes[@]} 条，网关或网卡不同）"
  if (( ${#v6_routes[@]} > 1 )); then
    log "IPv6 默认路由有 ${#v6_routes[@]} 条，网关和网卡相同，按 1 条处理"
  fi
  route=${v6_routes[0]}
  REINSTALL_V6_GW=$(reinstall_route_field via "$route")
  REINSTALL_V6_IFACE=$(reinstall_route_field dev "$route")
  if [[ -z "$REINSTALL_V6_GW" || -z "$REINSTALL_V6_IFACE" ]]; then
    reinstall_fail "无法解析 IPv6 默认路由的网关或网卡（$route）"
  fi
  mapfile -t v6_addrs < <(reinstall_ip -6 -o addr show scope global dev "$REINSTALL_V6_IFACE" |
    grep -Evw 'temporary|deprecated|tentative' | sed '/^[[:space:]]*$/d' || true)
  (( ${#v6_addrs[@]} > 0 )) || reinstall_fail "IPv6 默认网卡 $REINSTALL_V6_IFACE 上没有可用的全局 IPv6 地址"
  for line in "${v6_addrs[@]}"; do
    if grep -qw dynamic <<<"$line"; then dynamic=true; break; fi
  done
  if [[ "$dynamic" == true ]]; then
    REINSTALL_V6_MODE='auto'
    REINSTALL_V6_ADDR=$(awk '{ print $4 }' <<<"${v6_addrs[0]}")
    return 0
  fi
  REINSTALL_V6_MODE='static'
  for line in "${v6_addrs[@]}"; do cidrs+=("$(awk '{ print $4 }' <<<"$line")"); done
  src=$(reinstall_ip -6 route get 2001:4860:4860::8888 2>/dev/null || true)
  src=$(reinstall_route_field src "$src")
  if [[ -n "$src" ]]; then
    for c in "${cidrs[@]}"; do
      if [[ "${c%/*}" == "$src" ]]; then REINSTALL_V6_ADDR=$c; break; fi
    done
  fi
  REINSTALL_V6_ADDR=${REINSTALL_V6_ADDR:-${cidrs[0]}}
  for c in "${cidrs[@]}"; do
    if [[ "$c" != "$REINSTALL_V6_ADDR" ]]; then extras+=("$c"); fi
  done
  if (( ${#extras[@]} > 0 )); then
    REINSTALL_V6_EXTRA=$(printf '%s ' "${extras[@]}")
    REINSTALL_V6_EXTRA=${REINSTALL_V6_EXTRA% }
  fi
}

# 12a. 安装器下载源：安装器只用 IPv4（early.sh net 关闭了 IPv6）、按 preseed 走 HTTP 下载组件，
# 先用同样的方式从本机试一次，不通就在改动磁盘和启动项之前中止。只读检查，dry-run 也执行。
# 不跟随重定向；只测 HTTP 80 与本机的域名解析，不测安装器使用的 1.1.1.1 / 8.8.8.8 解析。
# 解析失败时，用 IPv4 直连区分本机网络不通和本机 DNS 不通。
reinstall_check_installer_mirror() {
  local url="http://$REINSTALL_INSTALLER_MIRROR_HOST/debian/dists/$REINSTALL_SUITE/Release"
  local attempt combined result err rc code size took reason=''
  for attempt in 1 2; do
    if (( attempt > 1 )); then sleep 3; fi
    # curl's stderr goes to fd 3 while it runs; the exit code and the -w line are printed only after
    # curl has exited, so they are always the last line of the capture. --disable must come first.
    combined=$( {
      result=$(curl --disable -4 --noproxy '*' --proto '=http' -sS -o /dev/null --connect-timeout 10 --max-time 30 \
        -w '%{http_code} %{size_download} %{time_total}' "$url" 2>&3) && rc=0 || rc=$?
      printf '\n%s %s' "$rc" "$result"
    } 3>&1 )
    err=${combined%$'\n'*}
    err=${err//$'\r'/}
    err=${err//$'\n'/ }
    err=${err%"${err##*[![:space:]]}"}
    err=${err#"${err%%[![:space:]]*}"}
    code='' size='' took=''
    IFS=' ' read -r rc code size took <<<"${combined##*$'\n'}" || true
    if [[ "$rc" == 0 && "$code" == 200 && "$size" =~ ^[0-9]+$ ]] && (( 10#$size > 0 )); then
      if [[ "$took" =~ ^[0-9]+(\.[0-9]+)?$ ]]; then
        printf -v took '%.1f' "$took"
      else
        took='未知'
      fi
      log "安装器下载源连通正常（IPv4，http://$REINSTALL_INSTALLER_MIRROR_HOST，用时 ${took} 秒）"
      return 0
    fi
    if [[ "$rc" != 0 ]]; then
      reason=${err:-curl 退出码 $rc}
    else
      reason="HTTP ${code:-无}，大小 ${size:-0} 字节"
    fi
  done
  if [[ "$rc" == 6 || ( "$rc" == 28 && "$err" == *'Resolving timed out'* ) ]]; then
    if ! ipv4_direct_reachable; then
      reinstall_fail "本机 IPv4 网络不可用：访问 http://$REINSTALL_INSTALLER_MIRROR_HOST 失败（$reason），不经过 DNS 直连 1.1.1.1 / 8.8.8.8 的 443 端口也不通。已中止，磁盘未改动"
    fi
    # The continuation is printed without a warning prefix so the line can be copied as-is.
    warn $'可先执行下面这一行临时改用 1.1.1.1，再重新运行（重装会覆盖整个系统，改这个文件不影响结果）：\necho \'nameserver 1.1.1.1\' > /etc/resolv.conf'
    reinstall_fail "本机 DNS 无法解析 $REINSTALL_INSTALLER_MIRROR_HOST（$reason），IPv4 直连正常。安装器自己使用 1.1.1.1 / 8.8.8.8，但本机无法验证下载源，已中止，磁盘未改动"
  fi
  reinstall_fail "安装器只能用 IPv4 从 http://$REINSTALL_INSTALLER_MIRROR_HOST 下载，当前用 IPv4 访问失败（$reason）。为避免安装中途卡住，已中止，磁盘未改动"
}

# 13. 网卡 MAC 与短主机名
reinstall_check_identity() {
  local path="$REINSTALL_SYS_ROOT/class/net/$REINSTALL_V4_IFACE/address"
  [[ -r "$path" ]] || reinstall_fail "无法读取 IPv4 网卡 $REINSTALL_V4_IFACE 的 MAC 地址"
  REINSTALL_V4_MAC=$(tr '[:upper:]' '[:lower:]' <"$path")
  REINSTALL_V6_MAC=''
  if [[ "$REINSTALL_V6_MODE" != none ]]; then
    path="$REINSTALL_SYS_ROOT/class/net/$REINSTALL_V6_IFACE/address"
    [[ -r "$path" ]] || reinstall_fail "无法读取 IPv6 网卡 $REINSTALL_V6_IFACE 的 MAC 地址"
    REINSTALL_V6_MAC=$(tr '[:upper:]' '[:lower:]' <"$path")
  fi
  REINSTALL_HOST=$(hostname -s 2>/dev/null || true)
  [[ -n "$REINSTALL_HOST" ]] || reinstall_fail '无法获取本机短主机名（hostname -s）'
  reinstall_pick_new_hostname
}

# The new system gets the lowercased short hostname when it is a valid label, otherwise "debian".
# The disk-wipe question names the current `hostname -s` unchanged.
reinstall_pick_new_hostname() {
  local lower=${REINSTALL_HOST,,}
  if [[ "$lower" =~ ^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$ ]]; then
    REINSTALL_NEW_HOST=$lower
    REINSTALL_HOST_VALID=true
  else
    REINSTALL_NEW_HOST='debian'
    REINSTALL_HOST_VALID=false
  fi
}

# Read-only checks. Unlike preflight, this creates no backup directory or temporary files.
reinstall_preflight() {
  CURRENT_STEP='重装环境检查'
  reinstall_parse_test_mode
  # Same rule as preflight: gpgv may have to be installed through apt_get later.
  if [[ ! "$APT_WAIT_MAX" =~ ^[0-9]+$ ]] || (( APT_WAIT_MAX < 60 )); then die 'VPS_INIT_APT_WAIT 必须是 >=60 的整数秒。'; fi
  (( EUID == 0 )) || reinstall_fail '必须以 root 身份运行'
  reinstall_check_leftover
  CURRENT_STEP='重装环境检查'
  log '开始重装环境检查（只读）...'
  reinstall_check_system
  reinstall_check_virt
  reinstall_check_firmware
  reinstall_check_memory
  reinstall_check_disk
  reinstall_check_grub
  if [[ "$REINSTALL_FIRMWARE" == uefi ]]; then reinstall_check_esp; fi
  reinstall_check_kexec
  reinstall_check_tools
  reinstall_check_boot_space
  reinstall_check_keys
  reinstall_check_ipv4
  reinstall_check_ipv6
  reinstall_check_installer_mirror
  reinstall_check_identity
  if [[ "$REINSTALL_KEYS_NEED_PASTE" == true ]]; then reinstall_collect_pasted_key; fi
  log '重装环境检查全部通过。'
}

# ---- 摘要与确认 --------------------------------------------------------------

reinstall_generate_password() {
  local buf=''
  while (( ${#buf} < 20 )); do
    buf+=$(dd if=/dev/urandom bs=512 count=1 2>/dev/null | LC_ALL=C tr -dc 'A-Za-z0-9' || true)
  done
  REINSTALL_ROOT_PASS=${buf:0:20}
  REINSTALL_ROOT_HASH=$(printf '%s' "$REINSTALL_ROOT_PASS" | openssl passwd -6 -stdin)
  [[ "$REINSTALL_ROOT_HASH" == \$6\$* ]] || die '生成 root 密码哈希失败。'
}

reinstall_print_summary() {
  local count i note v4="静态 $REINSTALL_V4_ADDR/$REINSTALL_V4_PREFIX，网关 $REINSTALL_V4_GW" boot='BIOS'
  local v6_none='IPv6：不配置（当前系统没有 IPv6 默认路由；若面板分配了 IPv6，重装后需手动添加）'
  if [[ "$REINSTALL_V4_MODE" == dhcp ]]; then v4="DHCP（当前 $REINSTALL_V4_ADDR/$REINSTALL_V4_PREFIX）"; fi
  if [[ "$REINSTALL_FIRMWARE" == uefi ]]; then boot='UEFI'; fi
  if (( REINSTALL_V6_ROUTES_NOADDR > 0 )); then
    v6_none='IPv6：不配置（当前有 IPv6 默认路由但没有全局 IPv6 地址；若面板分配了 IPv6，重装后需手动添加）'
  fi
  ui_use_target out
  printf '\n'
  ui_box_top '重装摘要'
  ui_box_line_color "${C_BOLD}${C_RED}" "将清空 /dev/$REINSTALL_DISK（$REINSTALL_DISK_SIZE）上的全部数据"
  ui_box_line "目标系统：Debian 13 ($REINSTALL_SUITE) $REINSTALL_ARCH，$boot / GPT，无 swap"
  if [[ -n "$REINSTALL_TEST_MODE" ]]; then
    ui_box_line_color "$C_YELLOW" "测试模式：$REINSTALL_TEST_MODE"
  fi
  if [[ -n "$REINSTALL_KEYS_FILE_OVERRIDE" ]]; then
    ui_box_line_color "$C_YELLOW" "测试：公钥文件改读 $REINSTALL_KEYS_FILE_OVERRIDE"
  fi
  if [[ -n "$REINSTALL_ROOT_VG" ]]; then
    ui_box_line "原根分区在 LVM（卷组 $REINSTALL_ROOT_VG）上，重装后不再使用 LVM"
  fi
  if [[ "$REINSTALL_HOST_VALID" == true && "$REINSTALL_NEW_HOST" == "$REINSTALL_HOST" ]]; then
    ui_box_line "主机名：$REINSTALL_NEW_HOST"
  elif [[ "$REINSTALL_HOST_VALID" == true ]]; then
    note='（新系统用小写）'
    if (( $(ui_display_width "主机名：$REINSTALL_NEW_HOST$note") <= UI_WIDTH - 4 )); then
      ui_box_line "主机名：$REINSTALL_NEW_HOST$note"
    else
      ui_box_line "主机名：$REINSTALL_NEW_HOST"
      ui_box_line "$note"
    fi
  else
    ui_box_line_color "$C_YELLOW" '当前主机名不合法，新系统将使用 debian'
  fi
  if [[ "$REINSTALL_NEED_GPGV" == true ]]; then
    ui_box_line '将先安装 gpgv（Debian 官方包，用于校验安装文件签名）'
  fi
  ui_box_line "IPv4：$v4；MAC $REINSTALL_V4_MAC（当前网卡 $REINSTALL_V4_IFACE）"
  case "$REINSTALL_V6_MODE" in
    none) ui_box_line "$v6_none" ;;
    auto) ui_box_line "IPv6：自动（SLAAC/RA，当前 $REINSTALL_V6_ADDR）；MAC $REINSTALL_V6_MAC（当前网卡 $REINSTALL_V6_IFACE）" ;;
    *) ui_box_line "IPv6：静态 $REINSTALL_V6_ADDR，网关 $REINSTALL_V6_GW；MAC $REINSTALL_V6_MAC（当前网卡 $REINSTALL_V6_IFACE）" ;;
  esac
  if [[ -n "$REINSTALL_V6_EXTRA" ]]; then ui_box_line "IPv6 附加地址：$REINSTALL_V6_EXTRA"; fi
  ui_box_line_color "${C_BOLD}${C_YELLOW}" '重装后 SSH 只允许公钥登录（密码登录已关闭）'
  count="SSH 端口 22；公钥 ${#REINSTALL_KEYS[@]} 把"
  if (( REINSTALL_KEYS_REPLACED > 0 )); then
    count+="（已替换为新公钥，原有 $REINSTALL_KEYS_REPLACED 把不带到新系统）"
  else
    count+="（丢弃 $REINSTALL_KEYS_DISCARDED 行）"
    if (( REINSTALL_KEYS_DESELECTED > 0 )); then count+="（按你的选择去掉 $REINSTALL_KEYS_DESELECTED 把）"; fi
  fi
  ui_box_line "$count"
  for i in "${!REINSTALL_KEY_FPS[@]}"; do
    ui_box_line "  [$((i + 1))] ${REINSTALL_KEY_FPS[i]}$(reinstall_key_marks "$i")"
  done
  ui_box_line "root 密码：$REINSTALL_ROOT_PASS" "root 密码：${C_BOLD}${C_YELLOW}${REINSTALL_ROOT_PASS}${C_RESET}"
  ui_box_line '仅用于 VNC 控制台登录，请存进密码管理器；商家面板显示的旧密码会失效'
  ui_box_bottom
}

# Print the summary markers of REINSTALL_KEYS[i]; the current session's key (reinstall_select_keys)
# is marked only when $2 is session.
reinstall_key_marks() {
  local i=$1 marks=''
  if [[ "$(reinstall_key_type "${REINSTALL_KEYS[i]}")" == ssh-dss ]]; then marks+='（ssh-dss，新系统不支持）'; fi
  if [[ "${REINSTALL_KEY_HAS_OPTS[i]:-false}" == true ]]; then marks+='（带限制选项）'; fi
  if (( REINSTALL_KEYS_REPLACED > 0 || i == REINSTALL_KEY_PASTED_INDEX )); then marks+='（当场粘贴）'; fi
  if [[ "${2:-}" == session ]]; then marks+='（当前会话，不能去掉）'; fi
  printf '%s' "$marks"
}

# The SHA256:... field of an `ssh-keygen -l` line.
reinstall_fp_field() {
  local fp=${1#*[[:space:]]}
  printf '%s' "${fp%%[[:space:]]*}"
}

# Collect replacements before touching the arrays used to write the new authorized_keys.
reinstall_replace_keys() {
  local n=${#REINSTALL_KEYS[@]} answer='' sha enter_hint='直接回车放弃替换'
  local -a keys=() fps=() opts=()
  local -A seen=()
  printf '将用新粘贴的公钥替换原有的全部 %s 把；新系统只带新粘贴的公钥，当前机器不改。\n' "$n"
  printf '每次粘贴一把（一整行，例如 ssh-ed25519 AAAA... 备注），直接回车结束。\n'
  while reinstall_read_pasted_line "粘贴第 $((${#keys[@]} + 1)) 把新公钥（直接回车结束）: " "$enter_hint"; do
    sha=$(reinstall_fp_field "$REINSTALL_PASTED_FP")
    if [[ -n "${seen[$sha]+x}" ]]; then
      warn '这把已经粘贴过了'
      continue
    fi
    seen[$sha]=1
    keys+=("$REINSTALL_PASTED_LINE") fps+=("$REINSTALL_PASTED_FP") opts+=(false)
    enter_hint='直接回车结束'
    reinstall_print_pasted_fingerprint
    while true; do
      read_tty '继续粘贴下一把？[y/N]（回车 = 结束）: ' answer
      answer=${answer#"${answer%%[![:space:]]*}"}
      answer=${answer%"${answer##*[![:space:]]}"}
      case "${answer,,}" in
        y|yes) break ;;
        ''|n|no) break 2 ;;
      esac
      printf '请输入 y 继续，或直接回车结束\n'
    done
  done
  if (( ${#keys[@]} == 0 )); then
    log '未粘贴任何公钥，已放弃替换'
    return 1
  fi
  REINSTALL_KEYS=("${keys[@]}") REINSTALL_KEY_FPS=("${fps[@]}") REINSTALL_KEY_HAS_OPTS=("${opts[@]}")
  REINSTALL_KEYS_REPLACED=$n REINSTALL_KEY_PASTED_INDEX=-1 REINSTALL_KEYS_DESELECTED=0
  log "已替换为 ${#REINSTALL_KEYS[@]} 把新公钥，原有 $n 把不带到新系统"
}

# Keep, remove or replace the keys carried to the new system. Numbered removal is allowed only
# when the session key matches a login-capable line with no options; all matching lines stay.
# Only the arrays change: nothing on this machine is written.
reinstall_select_keys() {
  local n=${#REINSTALL_KEYS[@]} answer='' tok bad k i prompt loginable=false
  local -a protected=() toks=() keys=() fps=() opts=()
  local -A drop=()
  REINSTALL_KEYS_DESELECTED=0 REINSTALL_KEYS_REPLACED=0
  if [[ "$REINSTALL_KEYS_NEED_PASTE" == true ]] || (( n == 0 )); then return 0; fi
  REINSTALL_SESSION_FP=$(audit_session_key 2>/dev/null) || REINSTALL_SESSION_FP=''
  if [[ ! "$REINSTALL_SESSION_FP" =~ ^SHA256:[A-Za-z0-9+/]+$ ]]; then REINSTALL_SESSION_FP=''; fi
  for (( i = 0; i < n; i++ )); do
    protected[i]=false
    if [[ -n "$REINSTALL_SESSION_FP" && "$(reinstall_fp_field "${REINSTALL_KEY_FPS[i]}")" == "$REINSTALL_SESSION_FP" ]]; then
      protected[i]=true
      if reinstall_key_loginable "${REINSTALL_KEYS[i]}" && [[ "${REINSTALL_KEY_HAS_OPTS[i]:-false}" != true ]]; then loginable=true; fi
    fi
  done
  ui_use_target out
  printf '\n'
  ui_box_top '现有公钥'
  for (( i = 0; i < n; i++ )); do
    if [[ "$loginable" == true && "${protected[i]}" == true ]]; then k=session; else k=''; fi
    ui_box_line "[$((i + 1))] ${REINSTALL_KEY_FPS[i]}$(reinstall_key_marks "$i" "$k")"
  done
  ui_box_bottom
  if [[ "$loginable" == true ]]; then
    prompt='回车 = 全部保留；输入编号 = 去掉这几把（空格分隔）；输入 r = 替换为新公钥: '
  else
    log '无法确定当前会话使用的钥匙：不能去掉公钥，只能全部保留或替换为新公钥'
    prompt='回车 = 全部保留；输入 r = 替换为新公钥: '
  fi
  while true; do
    read_tty "$prompt" answer
    answer=${answer#"${answer%%[![:space:]]*}"}
    answer=${answer%"${answer##*[![:space:]]}"}
    case "$answer" in
      '') return 0 ;;
      r|R)
        if reinstall_replace_keys; then return 0; fi
        continue
        ;;
    esac
    if [[ "$loginable" != true ]]; then
      warn '无法确定当前会话使用的钥匙，不能去掉；回车 = 全部保留，输入 r = 替换为新公钥。'
      continue
    fi
    IFS=$' \t' read -r -a toks <<<"$answer" || true
    drop=() bad=false k=''
    for tok in "${toks[@]}"; do
      if [[ ! "$tok" =~ ^[0-9]{1,4}$ ]] || (( 10#$tok < 1 || 10#$tok > n )) || [[ -n "${drop[$((10#$tok - 1))]+x}" ]]; then
        bad=true
        break
      fi
      drop[$((10#$tok - 1))]=1
      if [[ -z "$k" && "${protected[10#$tok - 1]}" == true ]]; then k=$((10#$tok)); fi
    done
    if [[ "$bad" == true ]]; then
      warn "请输入 1～$n 之间的编号，用空格分隔、不要重复；直接回车 = 全部保留；输入 r = 替换为新公钥。"
      continue
    fi
    if [[ -n "$k" ]]; then
      warn "第 $k 把是当前会话使用的钥匙，不能去掉。"
      continue
    fi
    break
  done
  k=-1
  for (( i = 0; i < n; i++ )); do
    [[ -z "${drop[$i]+x}" ]] || continue
    if (( i == REINSTALL_KEY_PASTED_INDEX )); then k=${#keys[@]}; fi
    keys+=("${REINSTALL_KEYS[i]}") fps+=("${REINSTALL_KEY_FPS[i]}") opts+=("${REINSTALL_KEY_HAS_OPTS[i]:-false}")
  done
  REINSTALL_KEYS=("${keys[@]}") REINSTALL_KEY_FPS=("${fps[@]}") REINSTALL_KEY_HAS_OPTS=("${opts[@]}")
  REINSTALL_KEY_PASTED_INDEX=$k
  REINSTALL_KEYS_DESELECTED=${#drop[@]}
  log "已按你的选择去掉 $REINSTALL_KEYS_DESELECTED 把公钥，带到新系统 ${#REINSTALL_KEYS[@]} 把"
}

# Show the root password again and ask the user to confirm they saved it.
reinstall_confirm_password() {
  ui_use_target out
  printf '\n'
  ui_box_top '请现在保存 root 密码'
  ui_box_line "root 密码：$REINSTALL_ROOT_PASS" "root 密码：${C_BOLD}${C_YELLOW}${REINSTALL_ROOT_PASS}${C_RESET}"
  ui_box_line '仅用于 VNC 控制台登录；重装后商家面板显示的旧密码会失效'
  ui_box_line '复制保存好后再继续'
  ui_box_line 'Ctrl+C 退出，不会开始重装'
  ui_box_bottom
  if ! ask_yes_no '已保存 root 密码，开始重装？' false; then
    log '已取消，未做任何修改'
    exit 0
  fi
}

# Select the keys and show the summary, then confirm the disk wipe and that the password was saved.
# Nothing has been changed yet; Ctrl+C goes through the usual signal handling.
reinstall_confirm() {
  CURRENT_STEP='重装确认'
  reinstall_generate_password
  reinstall_select_keys
  reinstall_print_summary
  if ! ask_yes_no "确认重装 $REINSTALL_HOST？整块磁盘将被清空" false; then
    log '已取消，未做任何修改'
    exit 0
  fi
  reinstall_confirm_password
}

# Runs after both confirmations and before anything is written under /boot, so a failure
# leaves no boot entry behind. dry-run installs gpgv as well: the download and signature check
# are part of the dry run.
reinstall_install_gpgv() {
  [[ "$REINSTALL_NEED_GPGV" == true ]] || return 0
  CURRENT_STEP='安装 gpgv'
  log '安装 gpgv（Debian 官方包，用于校验安装文件签名）...'
  # Package lists may be missing (cleared in images) or stale; refresh them first.
  apt_get update || die '更新软件包索引失败，无法安装 gpgv；尚未改动任何启动项。'
  apt_get install -y --no-install-recommends gpgv || die '安装 gpgv 失败；尚未改动任何启动项。'
  command -v gpgv >/dev/null 2>&1 || die '安装后仍找不到 gpgv；尚未改动任何启动项。'
  REINSTALL_NEED_GPGV=false
  log 'gpgv 已安装。'
}

# ---- 下载与校验 --------------------------------------------------------------

# Judge gpgv by its status output, never by the exit code: at least one VALIDSIG; any BADSIG,
# EXPKEYSIG, REVKEYSIG or EXPSIG fails; ERRSIG is tolerated only when its return code field is
# 9 (missing public key) and gpgv also reports NO_PUBKEY for the same key (a newer signing key
# missing from the local keyring). ERRSIG <keyid> <pkalgo> <hashalgo> <class> <time> <rc> [<fpr>]
reinstall_check_gpg_status() {
  local status_file=$1 tag kw keyid err_rc valid=0 k n found
  local -a bad=() errsig=() nopub=() ignored=()
  [[ -r "$status_file" ]] || { warn "无法读取 gpgv 状态输出：$status_file"; return 1; }
  while IFS=' ' read -r tag kw keyid _ _ _ _ err_rc _; do
    [[ "$tag" == '[GNUPG:]' ]] || continue
    case "$kw" in
      VALIDSIG) valid=$((valid + 1)) ;;
      BADSIG|EXPKEYSIG|REVKEYSIG|EXPSIG) bad+=("$kw ${keyid:-?}") ;;
      ERRSIG)
        if [[ "${err_rc:-}" == 9 ]]; then errsig+=("${keyid:-?}"); else bad+=("ERRSIG ${keyid:-?} rc=${err_rc:-?}"); fi ;;
      NO_PUBKEY) nopub+=("${keyid:-?}") ;;
    esac
  done <"$status_file"
  if (( ${#bad[@]} > 0 )); then
    warn "InRelease 签名异常：$(reinstall_join "${bad[@]}")"
    return 1
  fi
  for k in "${errsig[@]}"; do
    found=false
    for n in "${nopub[@]}"; do
      if [[ "$n" == "$k" ]]; then found=true; break; fi
    done
    if [[ "$found" == false ]]; then
      warn "InRelease 签名无法校验（ERRSIG $k，没有对应的 NO_PUBKEY）"
      return 1
    fi
    ignored+=("$k")
  done
  if (( valid < 1 )); then
    warn 'InRelease 没有任何有效签名（VALIDSIG）'
    return 1
  fi
  if (( ${#ignored[@]} > 0 )); then
    log "InRelease 有 ${#ignored[@]} 个签名的公钥不在本机密钥环（$(reinstall_join "${ignored[@]}")），已忽略；其余 $valid 个签名有效"
  fi
}

reinstall_fetch() {
  curl "${REINSTALL_CURL_OPTS[@]}" "$1" -o "$2" || die "下载失败：$1"
}

reinstall_verify_sha256() {
  local expected=$1 file=$2 label=$3 actual
  [[ "$expected" =~ ^[0-9a-f]{64}$ ]] || die "$label 的期望 SHA256 格式无效。"
  actual=$(sha256sum -- "$file" | awk '{ print $1 }')
  [[ "$actual" == "$expected" ]] || die "$label SHA256 校验失败（期望 $expected，实际 $actual）。"
  log "$label SHA256 校验通过"
}

reinstall_download_and_verify() {
  local tmp=$REINSTALL_BOOT_TMP_DIR codename sums_hash linux_hash initrd_hash
  local dist="$REINSTALL_MIRROR/dists/$REINSTALL_SUITE"
  local entry="main/installer-$REINSTALL_ARCH/current/images/SHA256SUMS"
  local netboot="$dist/main/installer-$REINSTALL_ARCH/current/images/netboot/debian-installer/$REINSTALL_ARCH"
  CURRENT_STEP='下载并校验安装器'
  log "下载并校验 Debian $REINSTALL_SUITE $REINSTALL_ARCH 官方 netboot..."
  rm -rf -- "$tmp"
  install -d -m 0700 -- "$tmp"

  reinstall_fetch "$dist/InRelease" "$tmp/InRelease"
  gpgv --status-fd 3 --keyring "$REINSTALL_KEYRING" --output "$tmp/Release.verified" "$tmp/InRelease" \
    3>"$tmp/gpgv.status" 2>"$tmp/gpgv.log" || true
  if ! reinstall_check_gpg_status "$tmp/gpgv.status"; then
    cat -- "$tmp/gpgv.log" >&2 || true
    die 'InRelease GPG 签名校验失败。'
  fi
  [[ -s "$tmp/Release.verified" ]] || die 'gpgv 没有输出已验证的 Release 正文。'
  codename=$(awk '$1 == "Codename:" { print $2; exit }' "$tmp/Release.verified")
  [[ "$codename" == "$REINSTALL_SUITE" ]] || die "Release 的 Codename 不是 $REINSTALL_SUITE（实际 ${codename:-空}）。"
  log "InRelease 签名有效，Codename=$codename"

  sums_hash=$(awk -v t="$entry" '
    /^SHA256:/ { in_sha = 1; next }
    /^[^ ]/ { in_sha = 0 }
    in_sha && $3 == t { print $1; exit }
  ' "$tmp/Release.verified")
  [[ -n "$sums_hash" ]] || die "已验证的 Release 中没有 $entry 的 SHA256。"
  reinstall_fetch "$dist/$entry" "$tmp/SHA256SUMS"
  reinstall_verify_sha256 "$sums_hash" "$tmp/SHA256SUMS" 'installer SHA256SUMS'

  linux_hash=$(awk -v p="./netboot/debian-installer/$REINSTALL_ARCH/linux" '$2 == p { print $1; exit }' "$tmp/SHA256SUMS")
  initrd_hash=$(awk -v p="./netboot/debian-installer/$REINSTALL_ARCH/initrd.gz" '$2 == p { print $1; exit }' "$tmp/SHA256SUMS")
  [[ -n "$linux_hash" && -n "$initrd_hash" ]] || die 'SHA256SUMS 中没有 netboot linux 或 initrd.gz。'
  reinstall_fetch "$netboot/linux" "$tmp/linux"
  reinstall_verify_sha256 "$linux_hash" "$tmp/linux" 'netboot linux'
  reinstall_fetch "$netboot/initrd.gz" "$tmp/initrd.gz"
  reinstall_verify_sha256 "$initrd_hash" "$tmp/initrd.gz" 'netboot initrd.gz'

  rm -f -- "$tmp/InRelease" "$tmp/Release.verified" "$tmp/SHA256SUMS" "$tmp/gpgv.status" "$tmp/gpgv.log"
  rm -rf -- "$REINSTALL_BOOT_DIR"
  mv -- "$tmp" "$REINSTALL_BOOT_DIR"
  chmod 0700 -- "$REINSTALL_BOOT_DIR"
  log "下载与三级校验全部通过：$REINSTALL_BOOT_DIR"
}

# ---- preseed 与追加包 --------------------------------------------------------

reinstall_sh_quote() {
  local s=$1
  printf "'%s'" "${s//\'/\'\\\'\'}"
}

reinstall_env_line() {
  printf '%s=%s\n' "$1" "$(reinstall_sh_quote "$2")"
}

reinstall_write_net_env() {
  local out=$1 expected=$REINSTALL_DISK_SECTORS delay=0
  if [[ "$REINSTALL_TEST_MODE" == selfcheck-fail ]]; then
    expected=$((REINSTALL_DISK_SECTORS + 1))
    delay=$REINSTALL_SELFCHECK_TEST_DELAY
  fi
  {
    reinstall_env_line TARGET_DISK "$REINSTALL_DISK"
    reinstall_env_line EXPECTED_SECTORS "$expected"
    reinstall_env_line SELFCHECK_DELAY "$delay"
    reinstall_env_line IPV4_MODE "$REINSTALL_V4_MODE"
    reinstall_env_line IPV4_ADDR "$REINSTALL_V4_ADDR"
    reinstall_env_line IPV4_PREFIX "$REINSTALL_V4_PREFIX"
    reinstall_env_line IPV4_NETMASK "$REINSTALL_V4_NETMASK"
    reinstall_env_line IPV4_GW "$REINSTALL_V4_GW"
    reinstall_env_line IPV4_MAC "$REINSTALL_V4_MAC"
    reinstall_env_line IPV4_IFACE_OLD "$REINSTALL_V4_IFACE"
    reinstall_env_line IPV6_MODE "$REINSTALL_V6_MODE"
    reinstall_env_line IPV6_ADDR "$REINSTALL_V6_ADDR"
    reinstall_env_line IPV6_GW "$REINSTALL_V6_GW"
    reinstall_env_line IPV6_EXTRA_ADDRS "$REINSTALL_V6_EXTRA"
    reinstall_env_line IPV6_MAC "$REINSTALL_V6_MAC"
    reinstall_env_line FIRMWARE "$REINSTALL_FIRMWARE"
  } >"$out"
}

# BIOS: 1M biosgrub partition. UEFI: a new 300M ESP (never reused, always formatted), efibootmgr
# installed explicitly and GRUB also copied to the removable path EFI/BOOT/BOOTX64.EFI.
reinstall_write_preseed() {
  local out=$1 layout='BIOS + GPT, 1M biosgrub' extra_pkgs=''
  if [[ "$REINSTALL_FIRMWARE" == uefi ]]; then
    layout='UEFI + GPT, 300M ESP'
    extra_pkgs=' efibootmgr'
  fi
  {
    cat <<EOF
# Localization & time
d-i debian-installer/language string en
d-i debian-installer/country string US
d-i debian-installer/locale string en_US.UTF-8
d-i keyboard-configuration/xkb-keymap select us
d-i time/zone string UTC
d-i clock-setup/utc boolean true
d-i clock-setup/ntp boolean true

# Early MAC-based NIC selection before netcfg
d-i preseed/early_command string sh /404/early.sh net

# Network (installer stage: IPv4 only)
d-i netcfg/do_not_use_netplan boolean true
d-i netcfg/choose_interface select auto
EOF
    if [[ "$REINSTALL_V4_MODE" == static ]]; then
      cat <<EOF
d-i netcfg/disable_autoconfig boolean true
d-i netcfg/get_ipaddress string $REINSTALL_V4_ADDR
d-i netcfg/get_netmask string $REINSTALL_V4_NETMASK
d-i netcfg/get_gateway string $REINSTALL_V4_GW
d-i netcfg/get_nameservers string 1.1.1.1 8.8.8.8
d-i netcfg/confirm_static boolean true
EOF
    else
      printf '%s\n' 'd-i netcfg/disable_autoconfig boolean false'
    fi
    cat <<EOF
d-i netcfg/get_hostname string $REINSTALL_NEW_HOST
d-i netcfg/get_domain string
d-i netcfg/hostname string $REINSTALL_NEW_HOST
d-i hw-detect/load_firmware boolean true

# Mirror & APT setup
d-i mirror/country string manual
d-i mirror/http/hostname string $REINSTALL_INSTALLER_MIRROR_HOST
d-i mirror/http/directory string /debian
d-i mirror/http/proxy string
d-i mirror/suite string $REINSTALL_SUITE
d-i apt-setup/non-free-firmware boolean true
d-i apt-setup/contrib boolean false
d-i apt-setup/non-free boolean false
d-i apt-setup/enable-source-repositories boolean false
d-i apt-setup/services-select multiselect security, updates

# Account setup
d-i passwd/root-login boolean true
d-i passwd/make-user boolean false
d-i passwd/root-password-crypted password $REINSTALL_ROOT_HASH

# Pre-partition self-check
d-i partman/early_command string sh /404/early.sh check

# Partitioning ($layout + ext4 /, no swap)
d-i partman-auto/disk string /dev/$REINSTALL_DISK
d-i partman-auto/method string regular
d-i partman-partitioning/choose_label string gpt
d-i partman-partitioning/default_label string gpt
d-i partman/default_filesystem string ext4
d-i partman-auto/expert_recipe string \\
    404root :: \\
EOF
    if [[ "$REINSTALL_FIRMWARE" == uefi ]]; then
      cat <<EOF
        300 300 300 free \\
            \$iflabel{ gpt } \\
            method{ efi } \\
            format{ } \\
        . \\
EOF
    else
      cat <<EOF
        1 1 1 free \\
            \$iflabel{ gpt } \\
            \$reusemethod{ } \\
            method{ biosgrub } \\
        . \\
EOF
    fi
    cat <<EOF
        1024 1024 -1 ext4 \\
            method{ format } \\
            format{ } \\
            use_filesystem{ } \\
            filesystem{ ext4 } \\
            mountpoint{ / } \\
        .
d-i partman-auto/choose_recipe select 404root
d-i partman-basicfilesystems/no_swap boolean false
d-i partman-lvm/device_remove_lvm boolean true
d-i partman-lvm/confirm boolean true
d-i partman-lvm/confirm_nooverwrite boolean true
d-i partman-md/device_remove_md boolean true
d-i partman-md/confirm boolean true
d-i partman-md/confirm_nooverwrite boolean true
d-i partman-partitioning/confirm_write_new_label boolean true
d-i partman/choose_partition select finish
d-i partman/confirm boolean true
d-i partman/confirm_nooverwrite boolean true

# Base system & packages
d-i base-installer/kernel/image string linux-image-$REINSTALL_ARCH
d-i base-installer/install-recommends boolean false
tasksel tasksel/first multiselect ssh-server
d-i pkgsel/include string ifupdown curl ca-certificates systemd-timesyncd$extra_pkgs
d-i pkgsel/upgrade select safe-upgrade
popularity-contest popularity-contest/participate boolean false

# Bootloader
d-i grub-installer/only_debian boolean true
d-i grub-installer/with_other_os boolean false
d-i grub-installer/bootdev string /dev/$REINSTALL_DISK
EOF
    if [[ "$REINSTALL_FIRMWARE" == uefi ]]; then
      printf '%s\n' 'd-i grub-installer/force-efi-extra-removable boolean true'
    fi
    cat <<EOF
d-i debian-installer/add-kernel-opts string net.ifnames=0 biosdevname=0

# Finish
d-i finish-install/reboot_in_progress note
d-i preseed/late_command string sh /404/late.sh
EOF
  } >"$out"
}

# Shared POSIX sh: locate a NIC by MAC, skipping lo and enslaved (e.g. SR-IOV VF) devices.
reinstall_emit_find_iface_lib() {
  cat <<'EOF'
find_iface_by_mac() {
    target_mac=$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')
    for p in /sys/class/net/*; do
        [ -r "$p/address" ] || continue
        name=${p##*/}
        [ "$name" = "lo" ] && continue
        [ -e "$p/master" ] && continue
        mac=$(tr '[:upper:]' '[:lower:]' < "$p/address")
        if [ "$mac" = "$target_mac" ]; then
            printf '%s\n' "$name"
            return 0
        fi
    done
    return 1
}
EOF
}

# POSIX sh used by late.sh (and the dry-run preview): print /etc/network/interfaces from the
# net.env variables for the given IPv4 and IPv6 interface names.
reinstall_emit_render_lib() {
  cat <<'EOF'
render_interfaces() {
    r_v4_if=$1
    r_v6_if=$2
    printf 'source /etc/network/interfaces.d/*\n\n'
    printf 'auto lo\n'
    printf 'iface lo inet loopback\n\n'
    printf 'auto %s\n' "$r_v4_if"
    if [ "$IPV4_MODE" = "static" ]; then
        printf 'iface %s inet static\n' "$r_v4_if"
        printf '    address %s/%s\n' "$IPV4_ADDR" "$IPV4_PREFIX"
        printf '    gateway %s\n' "$IPV4_GW"
    else
        printf 'iface %s inet dhcp\n' "$r_v4_if"
    fi
    if [ "$IPV6_MODE" != "none" ]; then
        if [ "$r_v6_if" != "$r_v4_if" ]; then
            printf '\nauto %s\n' "$r_v6_if"
        fi
        if [ "$IPV6_MODE" = "static" ]; then
            printf 'iface %s inet6 static\n' "$r_v6_if"
            printf '    address %s\n' "$IPV6_ADDR"
            printf '    gateway %s\n' "$IPV6_GW"
            printf '    accept_ra 0\n'
            printf '    autoconf 0\n'
            if [ -n "$IPV6_EXTRA_ADDRS" ]; then
                for r_extra in $IPV6_EXTRA_ADDRS; do
                    printf '    up ip -6 addr add %s dev %s || true\n' "$r_extra" "$r_v6_if"
                    printf '    down ip -6 addr del %s dev %s || true\n' "$r_extra" "$r_v6_if"
                done
            fi
        else
            printf 'iface %s inet6 auto\n' "$r_v6_if"
        fi
    fi
}
EOF
}

# POSIX sh used by late.sh for a DHCP IPv4: the provider may answer ARP for the leased address
# (proxy ARP), and dhcpcd's address conflict check then drops the lease in a loop. Add noarp to
# <root>/etc/dhcpcd.conf once. Every failure is only logged: late.sh runs under set -eu and this
# must never make the installation fail.
reinstall_emit_dhcpcd_lib() {
  cat <<'EOF'
ensure_dhcpcd_noarp() {
    dn_conf="$1/etc/dhcpcd.conf"
    if [ ! -f "$dn_conf" ]; then
        log_msg "late: $dn_conf not found, noarp not added"
        return 0
    fi
    dn_rc=0
    grep -Eq '^[[:space:]]*noarp[[:space:]]*$' "$dn_conf" 2>/dev/null || dn_rc=$?
    if [ "$dn_rc" -eq 0 ]; then
        log_msg "late: dhcpcd noarp already present"
        return 0
    fi
    if [ "$dn_rc" -ne 1 ]; then
        log_msg "late: cannot read $dn_conf, noarp not added"
        return 0
    fi
    if ! (printf '\n# Added by 404-tool [9]: the provider may answer ARP for the leased address (proxy ARP);\n# dhcpcd'\''s address conflict check would then drop the lease in a loop.\nnoarp\n' >> "$dn_conf") 2>/dev/null; then
        log_msg "late: failed to add noarp to $dn_conf"
        return 0
    fi
    log_msg "late: dhcpcd noarp added"
    return 0
}
EOF
}

reinstall_write_early_sh() {
  local out=$1
  {
    cat <<'EOF'
#!/bin/sh
set -eu

# shellcheck source=/dev/null
. /404/net.env

log_msg() {
    logger -t 404-reinstall "$*" || true
    printf '404-reinstall: %s\n' "$*" >&2
}

EOF
    reinstall_emit_find_iface_lib
    cat <<'EOF'

abort_and_reboot() {
    log_msg "SELFCHECK FAILED: $1 - rebooting without touching disk"
    if [ "${SELFCHECK_DELAY:-0}" -gt 0 ]; then
        log_msg "test mode: waiting ${SELFCHECK_DELAY}s before reboot"
        sleep "$SELFCHECK_DELAY"
    fi
    sync || true
    reboot || true
    sleep 10
    reboot -f || true
    sleep 60
    exit 1
}

# The installer only configures IPv4; a router advertisement would otherwise still give the kernel
# an IPv6 address and default route, and component downloads would try that (possibly dead) path
# first. Write 1 to disable_ipv6 under default, all and every NIC in $1. Never fails.
disable_installer_ipv6() {
    d6_root=$1
    if [ ! -d "$d6_root" ]; then
        log_msg "early net: IPv6 not available in installer kernel, nothing to disable"
        return 0
    fi
    for d6_name in default all; do
        if ! (printf '1\n' > "$d6_root/$d6_name/disable_ipv6") 2>/dev/null; then
            log_msg "early net: failed to write $d6_root/$d6_name/disable_ipv6"
        fi
    done
    for d6_dir in "$d6_root"/*; do
        [ -d "$d6_dir" ] || continue
        d6_name=${d6_dir##*/}
        case "$d6_name" in
            default|all) continue ;;
        esac
        if ! (printf '1\n' > "$d6_dir/disable_ipv6") 2>/dev/null; then
            log_msg "early net: failed to write $d6_dir/disable_ipv6"
        fi
    done
    return 0
}

mode=${1:-}
case "$mode" in
    net)
        disable_installer_ipv6 /proc/sys/net/ipv6/conf
        v4_if=""
        i=0
        while [ "$i" -lt 15 ]; do
            if v4_if=$(find_iface_by_mac "$IPV4_MAC"); then
                break
            fi
            i=$((i + 1))
            sleep 1
        done
        # Again for NICs that only appeared while waiting for the MAC.
        disable_installer_ipv6 /proc/sys/net/ipv6/conf
        v6_left=unknown
        if command -v ip >/dev/null 2>&1; then
            if v6_out=$(ip -6 addr show scope global 2>/dev/null); then
                v6_left=$(printf '%s\n' "$v6_out" | grep -c '^[[:space:]]*inet6[[:space:]]' || true)
            fi
        fi
        log_msg "early net: IPv6 disabled for installer; global IPv6 addresses left: ${v6_left:-unknown}"
        if [ -n "$v4_if" ]; then
            log_msg "early net: matched IPv4 MAC $IPV4_MAC -> $v4_if"
            debconf-set netcfg/choose_interface "$v4_if"
        elif printf '%s\n' "${IPV4_IFACE_OLD:-}" | grep -Eq '^eth[0-9]+$'; then
            log_msg "early net: IPv4 MAC $IPV4_MAC not found after 15s, fallback to old name $IPV4_IFACE_OLD"
            debconf-set netcfg/choose_interface "$IPV4_IFACE_OLD"
        else
            log_msg "early net: IPv4 MAC $IPV4_MAC not found after 15s, old name ${IPV4_IFACE_OLD:-empty} invalid for fallback, keeping auto"
        fi
        ;;
    check)
        if [ ! -r "/sys/block/$TARGET_DISK/size" ]; then
            abort_and_reboot "disk /sys/block/$TARGET_DISK/size missing"
        fi
        actual_sectors=$(cat "/sys/block/$TARGET_DISK/size")
        if [ "$actual_sectors" != "$EXPECTED_SECTORS" ]; then
            abort_and_reboot "disk $TARGET_DISK sectors mismatch: actual=$actual_sectors expected=$EXPECTED_SECTORS"
        fi
        case "${FIRMWARE:-}" in
            uefi)
                if [ ! -d /sys/firmware/efi ]; then
                    abort_and_reboot "firmware mismatch: expected uefi, installer booted in BIOS mode"
                fi
                ;;
            bios)
                if [ -e /sys/firmware/efi ]; then
                    abort_and_reboot "firmware mismatch: expected bios, installer booted in UEFI mode"
                fi
                ;;
            *)
                abort_and_reboot "unknown firmware mode: ${FIRMWARE:-empty}"
                ;;
        esac
        if ! v4_if=$(find_iface_by_mac "$IPV4_MAC"); then
            abort_and_reboot "IPv4 MAC $IPV4_MAC not found"
        fi
        v6_if="none"
        if [ "$IPV6_MODE" != "none" ]; then
            if ! v6_if=$(find_iface_by_mac "$IPV6_MAC"); then
                abort_and_reboot "IPv6 MAC $IPV6_MAC not found"
            fi
        fi
        log_msg "selfcheck OK: disk=$TARGET_DISK sectors=$actual_sectors v4_if=$v4_if v6_if=$v6_if firmware=${FIRMWARE:-unknown}"
        ;;
    *)
        log_msg "unknown mode: $mode"
        exit 1
        ;;
esac
EOF
  } >"$out"
  chmod 0755 -- "$out"
}

reinstall_write_late_sh() {
  local out=$1
  {
    cat <<'EOF'
#!/bin/sh
set -eu

# shellcheck source=/dev/null
. /404/net.env

# Logging must never stop late.sh (set -e): a failed write is ignored.
log_msg() {
    logger -t 404-reinstall "$*" || true
    printf '404-reinstall: %s\n' "$*" || true
}

EOF
    reinstall_emit_find_iface_lib
    printf '\n'
    reinstall_emit_render_lib
    printf '\n'
    reinstall_emit_dhcpcd_lib
    cat <<'EOF'

v4_if=$(find_iface_by_mac "$IPV4_MAC")
v6_if=""
if [ "$IPV6_MODE" != "none" ]; then
    v6_if=$(find_iface_by_mac "$IPV6_MAC")
fi

log_msg "late.sh: v4_if=$v4_if v6_if=${v6_if:-none}"

# 1. /target/etc/network/interfaces
mkdir -p /target/etc/network /target/etc/network/interfaces.d
render_interfaces "$v4_if" "$v6_if" > /target/etc/network/interfaces

# 1b. DHCP IPv4: keep dhcpcd from dropping a lease the provider answers ARP for.
if [ "$IPV4_MODE" = "dhcp" ]; then
    ensure_dhcpcd_noarp /target
fi

# 2. /target/etc/resolv.conf
{
    printf 'nameserver 1.1.1.1\n'
    printf 'nameserver 8.8.8.8\n'
    if [ "$IPV6_MODE" != "none" ]; then
        printf 'nameserver 2606:4700:4700::1111\n'
    fi
} > /target/etc/resolv.conf

# 3. /target/root/.ssh/authorized_keys
mkdir -p /target/root/.ssh
chmod 700 /target/root/.ssh
cp /404/authorized_keys /target/root/.ssh/authorized_keys
chmod 600 /target/root/.ssh/authorized_keys
chown -R 0:0 /target/root/.ssh

# 4. /target/etc/ssh/sshd_config.d/00-404-reinstall.conf
mkdir -p /target/etc/ssh/sshd_config.d
cat <<'SSHEOF' > /target/etc/ssh/sshd_config.d/00-404-reinstall.conf
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin prohibit-password
SSHEOF
chmod 644 /target/etc/ssh/sshd_config.d/00-404-reinstall.conf

# 5. Dump generated files into installer log
log_msg "=== /target/etc/network/interfaces ==="
cat /target/etc/network/interfaces
log_msg "=== /target/etc/resolv.conf ==="
cat /target/etc/resolv.conf
log_msg "=== /target/etc/ssh/sshd_config.d/00-404-reinstall.conf ==="
cat /target/etc/ssh/sshd_config.d/00-404-reinstall.conf
log_msg "=== /target/root/.ssh/authorized_keys ==="
ls -la /target/root/.ssh/authorized_keys
cat /target/root/.ssh/authorized_keys
if [ "$IPV4_MODE" = "dhcp" ]; then
    log_msg "=== /target/etc/dhcpcd.conf (noarp lines) ==="
    grep -n noarp /target/etc/dhcpcd.conf || true
fi
log_msg "late.sh finished successfully."
EOF
  } >"$out"
  chmod 0755 -- "$out"
}

# finish-install hook, ordered after the installer's 08hw-detect (which adds qemu-guest-agent on
# KVM). in-target sends stdout to syslog unless --pass-stdout is given, so the status query needs
# it. Every step only logs on failure: this hook must never make the installation fail.
reinstall_write_finish_cleanup() {
  local out=$1
  cat <<'EOF' >"$out"
#!/bin/sh
set -u

log_msg() {
    logger -t 404-reinstall "$*" 2>/dev/null || true
}

candidates="qemu-guest-agent os-prober installation-report laptop-detect task-english iamerican ibritish ienglish-common ispell wamerican dictionaries-common emacsen-common"
installed=""
log_msg "finish cleanup: checking installed packages"
for pkg in $candidates; do
    # shellcheck disable=SC2016 # ${Status} is a dpkg-query format field.
    status=$(in-target --pass-stdout dpkg-query -W -f='${Status}' "$pkg" 2>/dev/null) || status=""
    case "$status" in
        *" installed") installed="$installed $pkg" ;;
    esac
done

if [ -n "$installed" ]; then
    log_msg "finish cleanup: purging$installed"
    # shellcheck disable=SC2086 # The package list is split on purpose.
    if in-target apt-get -y purge $installed; then
        log_msg "finish cleanup: purge OK"
    else
        log_msg "finish cleanup: purge failed (rc=$?), continuing"
    fi
else
    log_msg "finish cleanup: nothing to purge"
fi

if in-target apt-get -y autoremove --purge; then
    log_msg "finish cleanup: autoremove OK"
else
    log_msg "finish cleanup: autoremove failed (rc=$?), continuing"
fi

log_msg "finish cleanup: done"
exit 0
EOF
  chmod 0755 -- "$out"
}

reinstall_write_authorized_keys() {
  local out=$1 key
  : >"$out"
  for key in "${REINSTALL_KEYS[@]}"; do printf '%s\n' "$key" >>"$out"; done
  chmod 0600 -- "$out"
}

# Print the interfaces file late.sh would write, using the same POSIX sh renderer.
reinstall_render_interfaces_preview() {
  local net_env=$1 v4_if=$2 v6_if=$3
  # shellcheck disable=SC2016 # Expanded by the inner sh.
  sh -c '. "$1"; eval "$2"; render_interfaces "$3" "$4"' sh "$net_env" "$(reinstall_emit_render_lib)" "$v4_if" "$v6_if"
}

reinstall_build_overlay() {
  local stage overlay="$REINSTALL_BOOT_DIR/overlay.cpio.gz"
  CURRENT_STEP='生成安装应答'
  log '生成 preseed 与追加 cpio 包...'
  REINSTALL_STAGE_DIR=$(mktemp -d "$REINSTALL_BOOT_DIR/overlay.XXXXXX")
  stage=$REINSTALL_STAGE_DIR
  install -d -m 0700 -- "$stage/404"
  # These directories already exist in the installer initrd; the kernel applies the archive's
  # mode to them, so they must stay 0755.
  install -d -m 0755 -- "$stage/usr" "$stage/usr/lib" "$stage/usr/lib/finish-install.d"
  reinstall_write_preseed "$stage/preseed.cfg"
  reinstall_write_net_env "$stage/404/net.env"
  reinstall_write_early_sh "$stage/404/early.sh"
  reinstall_write_late_sh "$stage/404/late.sh"
  reinstall_write_authorized_keys "$stage/404/authorized_keys"
  reinstall_write_finish_cleanup "$stage/usr/lib/finish-install.d/50404-reinstall-cleanup"

  if [[ "$REINSTALL_TEST_MODE" == dry-run ]]; then
    printf '\n'
    log '==================== preseed.cfg ===================='
    cat -- "$stage/preseed.cfg"
    log '==================== 404/net.env ===================='
    cat -- "$stage/404/net.env"
    log '==================== 网卡配置预览（按当前网卡名示意，安装时按 MAC 定位） ===================='
    reinstall_render_interfaces_preview "$stage/404/net.env" "$REINSTALL_V4_IFACE" "${REINSTALL_V6_IFACE:-$REINSTALL_V4_IFACE}"
    log '==================== 404/authorized_keys（将写入新系统） ===================='
    ssh-keygen -l -f "$stage/404/authorized_keys"
    log '====================================================='
    printf '\n'
  fi

  (
    cd -- "$stage"
    printf '%s\n' preseed.cfg 404 404/authorized_keys 404/net.env 404/early.sh 404/late.sh \
      usr usr/lib usr/lib/finish-install.d usr/lib/finish-install.d/50404-reinstall-cleanup |
      cpio -o -H newc -R 0:0 --quiet | gzip -9 >"$overlay"
  )
  cat -- "$overlay" >>"$REINSTALL_BOOT_DIR/initrd.gz"
  rm -f -- "$overlay"
  rm -rf -- "$stage"
  REINSTALL_STAGE_DIR=''
  chmod 0600 -- "$REINSTALL_BOOT_DIR/linux" "$REINSTALL_BOOT_DIR/initrd.gz"
  log "已将追加包拼接到 $REINSTALL_BOOT_DIR/initrd.gz"
}

# ---- GRUB 一次性启动与重启 ---------------------------------------------------

# Back up an existing custom.cfg once, drop any older 404-reinstall block and append a new one.
# UEFI: load the video drivers first, so the installer has a console to draw on.
reinstall_write_custom_cfg() {
  local uuid=$1 rel=$2 fs_mod=$3 tmp video=''
  if [[ "$REINSTALL_FIRMWARE" == uefi ]]; then video=$'  insmod all_video\n'; fi
  if [[ -f "$REINSTALL_CUSTOM_CFG" ]]; then
    if [[ ! -f "$REINSTALL_CUSTOM_BAK" ]]; then
      cp -a -- "$REINSTALL_CUSTOM_CFG" "$REINSTALL_CUSTOM_BAK"
      log "已备份 $REINSTALL_CUSTOM_CFG 到 $REINSTALL_CUSTOM_BAK"
    fi
    tmp=$(mktemp "$REINSTALL_CUSTOM_CFG.404tmp.XXXXXX")
    reinstall_strip_mark_block "$REINSTALL_CUSTOM_CFG" >"$tmp"
    mv -f -- "$tmp" "$REINSTALL_CUSTOM_CFG"
  fi
  cat <<EOF >>"$REINSTALL_CUSTOM_CFG"
$REINSTALL_MARK_BEGIN
menuentry '404-reinstall Debian 13 installer' --id $REINSTALL_GRUB_ENTRY_ID {
${video}  insmod part_gpt; insmod part_msdos; insmod $fs_mod
  search --no-floppy --fs-uuid --set=root $uuid
  linux $rel/linux auto=true priority=critical lowmem/low=1 net.ifnames=0 biosdevname=0 language=en country=US locale=en_US.UTF-8 keymap=us
  initrd $rel/initrd.gz
}
$REINSTALL_MARK_END
EOF
  chmod 0644 -- "$REINSTALL_CUSTOM_CFG"
}

reinstall_configure_grub() {
  local uuid rel fs_mod=ext2
  CURRENT_STEP='配置 GRUB 一次性启动'
  log '配置 GRUB 一次性启动项...'
  uuid=$(grub-probe --target=fs_uuid "$REINSTALL_BOOT_DIR")
  rel=$(grub-mkrelpath "$REINSTALL_BOOT_DIR")
  [[ -n "$uuid" && -n "$rel" ]] || die "无法计算 $REINSTALL_BOOT_DIR 的文件系统 UUID 或 GRUB 相对路径。"
  if [[ "$REINSTALL_GRUB_FS" == xfs ]]; then fs_mod=xfs; fi
  reinstall_write_custom_cfg "$uuid" "$rel" "$fs_mod"
  grub-reboot "$REINSTALL_GRUB_ENTRY_ID"
  reinstall_next_entry_is_ours || die "grub-editenv 未确认 next_entry=$REINSTALL_GRUB_ENTRY_ID。"
  log "已设置 GRUB next_entry=$REINSTALL_GRUB_ENTRY_ID"
}

# Print the server port of the current SSH session (field 4 of SSH_CONNECTION) when it is an
# integer in 1-65535; print nothing otherwise.
reinstall_current_ssh_port() {
  local port=''
  IFS=' ' read -r _ _ _ port _ <<<"${SSH_CONNECTION:-}" || true
  if [[ "$port" =~ ^[1-9][0-9]{0,4}$ ]] && (( 10#$port <= 65535 )); then printf '%s\n' "$port"; fi
}

reinstall_print_ready() {
  local port
  port=$(reinstall_current_ssh_port)
  ui_use_target out
  printf '\n'
  ui_box_top '准备就绪'
  ui_box_line "重装完成后登录：ssh -p 22 root@$REINSTALL_V4_ADDR"
  ui_box_line_color "${C_BOLD}${C_YELLOW}" '请用私钥连接（如 Termius 需在主机设置里绑定私钥）；密码登录已关闭'
  ui_box_line "root 密码：$REINSTALL_ROOT_PASS" "root 密码：${C_BOLD}${C_YELLOW}${REINSTALL_ROOT_PASS}${C_RESET}"
  ui_box_line 'root 密码只在 VNC 控制台有效；商家面板显示的旧密码会失效'
  ui_box_line "清除旧主机指纹：ssh-keygen -R $REINSTALL_V4_ADDR"
  ui_box_line '下一步：用 README 的一键命令运行 [1] 快速初始化'
  ui_box_line '安装通常需要 2～10 分钟，期间 SSH 连不上属正常现象'
  ui_box_line '超过 30 分钟仍连不上，再用 VNC 查看'
  if [[ -n "$port" && "$port" != 22 ]]; then
    ui_box_line "若用旧端口 $port 又能连上：说明安装器自检未通过、已自动回到旧系统，磁盘未改动"
  else
    ui_box_line '若连上后发现仍是旧系统：说明安装器自检未通过、已自动回到旧系统，磁盘未改动'
  fi
  ui_box_bottom
}

reinstall_countdown_and_reboot() {
  local sec
  CURRENT_STEP='重启进入安装器'
  log '10 秒后重启进入安装器；按 Ctrl+C 可取消，取消后自动清理。'
  for (( sec = 10; sec >= 1; sec-- )); do
    printf '%s...\n' "$sec"
    sleep 1
  done
  trap '' HUP INT TERM
  REINSTALL_ARMED=false
  log '正在重启...'
  if ! reboot; then
    # Do not leave a one-shot entry that would wipe the disk on some later, unexpected reboot.
    reinstall_cleanup || true
    die 'reboot 执行失败，已清除启动项，系统未改变；可重新运行 [9]'
  fi
}

run_reinstall() {
  reinstall_confirm
  reinstall_install_gpgv
  REINSTALL_ARMED=true
  reinstall_download_and_verify
  reinstall_build_overlay
  if [[ "$REINSTALL_TEST_MODE" == dry-run ]]; then
    reinstall_cleanup
    REINSTALL_ARMED=false
    log 'dry-run 完成：已清理下载文件，未修改 GRUB，未重启。'
    return 0
  fi
  reinstall_configure_grub
  reinstall_print_ready
  if [[ "$REINSTALL_TEST_MODE" == no-reboot ]]; then
    REINSTALL_ARMED=false
    log 'no-reboot 测试模式：启动项已保留，未重启。下次重启会进入安装器；重新运行 [9] 可清除。'
    return 0
  fi
  reinstall_countdown_and_reboot
}

dispatch_install_mode() {
  if [[ "$INSTALL_MODE" == google-region ]]; then
    run_google_region_check
    return
  fi
  if [[ "$INSTALL_MODE" == reinstall ]]; then
    # Not preflight: that creates a backup directory. No ensure_system_dns either.
    reinstall_preflight
    acquire_lock
    run_reinstall
    return 0
  fi
  if [[ "$INSTALL_MODE" == audit ]]; then
    (( EUID == 0 )) || die '完整只读体检需要 root。'
    collect_security_audit
    print_security_audit full
    return 0
  fi
  if [[ "$INSTALL_MODE" == hardening ]]; then
    preflight
    acquire_lock
    run_security_hardening
    return 0
  fi
  if [[ "$INSTALL_MODE" == cleanup ]]; then
    cleanup_preflight
    run_system_cleanup
    return
  fi
  preflight
  acquire_lock
  # The DNS repair rewrites /etc/resolv.conf, so it only runs once the lock is held. Modes that
  # never touch the network skip it; Fail2ban-only checks lazily, when packages must be installed.
  case "$INSTALL_MODE" in
    fail2ban|qemu-agent-remove) ;;
    *) ensure_system_dns ;;
  esac
  case "$INSTALL_MODE" in
    smartdns) run_smartdns_only; return 0 ;;
    singbox) run_singbox_only; return 0 ;;
    fail2ban) run_fail2ban_only; return 0 ;;
    update) run_system_update_only; return 0 ;;
    qemu-agent-remove) remove_qemu_guest_agent; return 0 ;;
  esac
  collect_initialization_config
  install_early_dependencies
  if [[ "$BASE_ONLY" == false && "$PRESERVE_SSH" == false ]]; then
    install_authorized_key
  fi
  configure_swap
  update_system_and_tools
  configure_security_updates
  if [[ "$BASE_ONLY" == true ]]; then
    start_security_update_timers
    log '已按 --base-only 完成系统更新与基础工具安装。'
    return 0
  fi
  # Establish IPv4 connectivity before tuning or changing the kernel.
  CURRENT_STEP='检测网络栈'
  ipv4_https_works || die '未检测到可用 IPv4 HTTPS 出站。'
  configure_chrony
  configure_tcp_tuning
  install_sing_box
  backup_dns_state
  DNS_TX=true
  apply_network_stack
  cleanup_legacy_network_stack
  apply_ipv6_boot_policy
  detect_network_stack
  finalize_ipv6_stack
  install_and_configure_smartdns
  configure_system_dns
  configure_ssh
  configure_ufw
  configure_console_logging
  if [[ "$PRESERVE_SSH" == false ]]; then record_trusted_keys; fi
  configure_cf8443
  if [[ "$PRESERVE_SSH" == true ]]; then
    log '保留现有 Fail2ban 状态，避免重启时变更 SSH 封禁规则。'
  else
    configure_fail2ban
  fi
  remove_legacy_network_stack_state
  run_safe_cleanup
  start_security_update_timers
  check_boot_services
  print_report
}

main() {
  parse_args "$@"
  if [[ -n "$INSTALL_MODE" ]]; then
    CLI_DIRECT_MODE=true
  else
    CLI_DIRECT_MODE=false
  fi

  if [[ "$CLI_DIRECT_MODE" == true ]]; then
    if [[ "$INSTALL_MODE" == protocol-benchmark ]]; then
      local pb_rc=0 cli_pb_mode='' dep_rc=0
      if (( EUID == 0 )); then
        cli_pb_mode=$(pb_cli_dep_mode "${PROTOCOL_BENCHMARK_ARGS[@]}")
        if [[ "$cli_pb_mode" == server || "$cli_pb_mode" == client || "$cli_pb_mode" == history ]]; then
          ensure_protocol_benchmark_dependencies "$cli_pb_mode" || dep_rc=$?
          if (( dep_rc != 0 )); then
            trap - ERR
            return "$dep_rc"
          fi
        fi
      fi
      if run_embedded_protocol_benchmark "${PROTOCOL_BENCHMARK_ARGS[@]}"; then
        pb_rc=0
      else
        pb_rc=$?
      fi
      trap - ERR
      return "$pb_rc"
    fi
    if [[ "$INSTALL_MODE" == domain-check ]]; then
      local dc_rc=0
      if run_domain_check_cli "${DOMAIN_CHECK_ARGS[@]+"${DOMAIN_CHECK_ARGS[@]}"}"; then
        dc_rc=0
      else
        dc_rc=$?
      fi
      trap - ERR
      return "$dc_rc"
    fi
    dispatch_install_mode
    return $?
  fi

  while true; do
    INSTALL_MODE=''
    select_install_mode
    case "$INSTALL_MODE" in
      google-region)
        run_google_region_menu_flow || return 0
        ;;
      protocol-benchmark)
        run_protocol_benchmark_menu || return 0
        ;;
      domain-check)
        run_domain_check_menu || return 0
        ;;
      *)
        dispatch_install_mode
        return $?
        ;;
    esac
  done
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
fi
