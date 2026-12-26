#!/usr/bin/env bash
# shellcheck disable=SC2329,SC2034,SC2016 # Mocks/state and literal APT placeholders.
set -Eeuo pipefail
# shellcheck source=tests/process-helper.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/process-helper.sh"
repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
work=$(mktemp -d)
root="$work/root"
mkdir -p "$root" "$work/tmp" "$work/backup"
if [[ ${1:-} == --exim4-package-manager ]]; then
  [[ -f /.dockerenv && $EUID == 0 ]] || { echo 'Exim package test requires a disposable root Docker container.' >&2; exit 1; }
  # shellcheck disable=SC1091
  source "$repo/debian-init.sh"
  trap - ERR HUP INT TERM
  trap 'rm -rf -- "$work"' EXIT
  TMP_DIR="$work/tmp" BACKUP_DIR="$work/backup"
  build_exim_fixture() (
    local name=$1 depends=${2:-}
    umask 022
    mkdir -p "$work/$name/DEBIAN"
    {
      printf 'Package: %s\nVersion: 1\nArchitecture: all\nMaintainer: Test\nDescription: Disposable Exim test fixture\n' "$name"
      if [[ -n "$depends" ]]; then printf 'Depends: %s\n' "$depends"; fi
    } >"$work/$name/DEBIAN/control"
    if [[ "$name" == exim4-base ]]; then
      mkdir -p "$work/$name/etc/exim4"
      echo 'local fixture configuration' >"$work/$name/etc/exim4/fixture.conf"
      echo /etc/exim4/fixture.conf >"$work/$name/DEBIAN/conffiles"
    fi
    dpkg-deb --build "$work/$name" "$work/$name.deb"
    dpkg --install "$work/$name.deb"
  )
  build_exim_fixture exim4-base
  build_exim_fixture exim4-config
  build_exim_fixture exim4 'exim4-base, exim4-config'
  build_exim_fixture mail-consumer-fixture exim4-base
  extra_confirmed=false
  ask_yes_no() {
    [[ "$2" == false ]]
    if [[ "$1" == '额外确认：'* ]]; then [[ "$extra_confirmed" == true ]]; else return 0; fi
  }
  hardening_purge_exim4
  [[ $(dpkg-query -W -f='${db:Status-Status}' mail-consumer-fixture) == installed ]]
  [[ $(dpkg-query -W -f='${db:Status-Status}' exim4-base) == installed ]]
  [[ ! -e "$BACKUP_DIR/exim4-purge-plan.txt" ]]
  extra_confirmed=true
  hardening_purge_exim4
  [[ $(dpkg-query -W -f='${db:Status-Status}' exim4-base 2>/dev/null || true) != installed ]]
  [[ $(dpkg-query -W -f='${db:Status-Status}' mail-consumer-fixture 2>/dev/null || true) != installed ]]
  grep -Fxq 'local fixture configuration' "$BACKUP_DIR/files/etc/exim4/fixture.conf"
  grep -Fq mail-consumer-fixture "$BACKUP_DIR/exim4-purge-plan.txt"
  echo 'PASS: real APT Exim wildcard, collateral dependency confirmation, purge and backup'
  exit 0
fi
sed -e "s|^readonly AUDIT_ROOT=.*|readonly AUDIT_ROOT='$root'|" \
  -e "s|^readonly TRUSTED_KEYS_STATE=.*|readonly TRUSTED_KEYS_STATE='$work/trusted/keys'|" \
  -e "s|^readonly LEGACY_TRUSTED_KEYS_STATE=.*|readonly LEGACY_TRUSTED_KEYS_STATE='$work/legacy/keys'|" \
  -e "s|^readonly AUTHORIZED_KEYS=.*|readonly AUTHORIZED_KEYS='$root/root/.ssh/authorized_keys'|" \
  -e "s|^readonly SECURITY_APT_CONF=.*|readonly SECURITY_APT_CONF='$root/etc/apt/apt.conf.d/zzzz-404-security'|" \
  -e "s|^readonly SINGBOX_DROPIN_DIR=.*|readonly SINGBOX_DROPIN_DIR='$root/etc/systemd/system/sing-box.service.d'|" \
  -e "s|^readonly SINGBOX_DROPIN=.*|readonly SINGBOX_DROPIN='$root/etc/systemd/system/sing-box.service.d/10-vps-init-config-gate.conf'|" \
  -e "s|^readonly SINGBOX_CONFIG=.*|readonly SINGBOX_CONFIG='$root/etc/sing-box/config.json'|" \
  -e "s|^readonly CF_TIMER=.*|readonly CF_TIMER='$root/etc/systemd/system/vps-init-cloudflare-8443.timer'|" \
  -e "s|^readonly BACKUP_ROOT=.*|readonly BACKUP_ROOT='$work/hardening-backups'|"   -e "s|^readonly CLOUD_DISABLED_FLAG=.*|readonly CLOUD_DISABLED_FLAG='$root/etc/cloud/cloud-init.disabled'|"   -e "s|/root/vps-hardening-|$work/vps-hardening-|" \
  -e "s|</dev/tty|<$work/tty-input|g" \
  -e "s|/dev/tty|$work/tty|g" "$repo/debian-init.sh" >"$work/installer"
# shellcheck disable=SC1091
source "$work/installer"
# Keep the installer's own IFS (newline and tab only): word-splitting bugs must show up
# here and not only on servers. Mocks that join "$@" set a local IFS themselves.
trap - ERR HUP INT TERM
trap 'rm -rf -- "$work"' EXIT
TMP_DIR="$work/tmp" BACKUP_DIR="$work/backup"
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
# The process helper must keep errexit even when invoked from a condition.
errexit_probe() { echo 'errexit probe'; false; echo 'unexpected continuation'; }
expect_bash_failure 'errexit probe' errexit_probe

# Preserve the real prompt renderer before the menu tests replace read_tty.
eval "render_$(declare -f read_tty)"
# Actual menu, including component submenu [6], invalid choice, and exit 0.
for mapping in 1:quick 2:custom 3:domain-check 4:google-region 5:protocol-benchmark 7:cleanup 8:hardening 9:reinstall; do
  INSTALL_MODE=''
  read_tty() { printf -v "$2" '%s' "${mapping%%:*}"; }
  select_install_mode
  [[ "$INSTALL_MODE" == "${mapping#*:}" ]] || fail "menu $mapping"
done
grep -Fq '0. 退出' "$work/tty"
grep -Fq '9. 重装为官方 Debian 13（会清空整机）' "$work/tty" || fail 'menu lacks option 9'
for mapping in 1:smartdns 2:singbox 3:fail2ban 4:update; do
  INSTALL_MODE='' replies=0
  read_tty() { replies=$((replies + 1)); if (( replies == 1 )); then printf -v "$2" 6; else printf -v "$2" '%s' "${mapping%%:*}"; fi; }
  select_install_mode
  [[ "$INSTALL_MODE" == "${mapping#*:}" && "$replies" == 2 ]] || fail "component submenu $mapping"
done
grep -Fq '0. 返回主菜单' "$work/tty" || fail 'component submenu lacks return item'
(
  INSTALL_MODE='' replies=0
  read_tty() {
    replies=$((replies + 1))
    case "$replies" in
      1) printf -v "$2" 10 ;;
      2) printf -v "$2" 6 ;;
      3) printf -v "$2" 0 ;;
      4) printf -v "$2" 6 ;;
      5) printf -v "$2" 1 ;;
    esac
  }
  select_install_mode
  [[ "$INSTALL_MODE" == smartdns && "$replies" == 5 ]]
)
(INSTALL_MODE=''; read_tty() { printf -v "$2" 0; }; select_install_mode; fail 'exit did not exit')

# Effective APT parsing with real apt-config and a deliberately unsafe earlier config.
mkdir -p "${SECURITY_APT_CONF%/*}"
cat >"${SECURITY_APT_CONF%/*}/50-old" <<'EOF'
Unattended-Upgrade::Allowed-Origins { "ThirdParty:stable"; };
Unattended-Upgrade::Origins-Pattern { "origin=Other"; };
Unattended-Upgrade::Package-Blacklist { "operator-held"; };
Unattended-Upgrade::Automatic-Reboot "true";
Unattended-Upgrade::Mail "operator@example.invalid";
EOF
printf 'Dir::Etc::Parts "%s";\nDir::Etc::main "-";\n' "${SECURITY_APT_CONF%/*}" >"$work/apt.conf"
export APT_CONFIG="$work/apt.conf"
trace="$work/trace"
: >"$trace"
apt_get() {
  local IFS=' '
  [[ "$*" == 'install -y unattended-upgrades' ]] || fail 'security APT command'
  grep -Fq '#clear Unattended-Upgrade::Allowed-Origins;' "$SECURITY_APT_CONF" || fail 'policy was not written before installation'
  echo install >>"$trace"
  if [[ "${mask_after_install:-false}" == true ]]; then update_state[apt-daily.service]=masked; fi
}
declare -A update_state=()
updates_enabled=false unmask_fails=false
double_mask='' runtime_stuck=false
# shellcheck disable=SC2317 # Called by the sourced security update functions.
systemctl() {
  local IFS=' ' unit state runtime=false
  printf '%s\n' "$*" >>"$trace"
  case "$1" in
    is-enabled)
      if [[ "$2" == --quiet ]]; then
        [[ "$updates_enabled" == true ]]
      else
        state=${update_state[$2]:-disabled}
        printf 'state %s %s\n' "$2" "$state" >>"$trace"
        printf '%s\n' "$state"
        [[ "$state" == enabled || "$state" == static ]]
      fi ;;
    unmask)
      [[ "$unmask_fails" == false ]] || return 1
      shift
      if [[ "$1" == --runtime ]]; then runtime=true; shift; fi
      [[ "$1" == -- ]] || fail 'unmask missing end-of-options marker'
      shift
      for unit; do
        if [[ "$unit" == "$double_mask" && ( "$runtime" == false || "$runtime_stuck" == true ) ]]; then
          update_state[$unit]='masked-runtime'
        elif [[ "$unit" == apt-daily.service || "$unit" == apt-daily-upgrade.service ]]; then
          update_state[$unit]=static
        else
          update_state[$unit]=disabled
        fi
      done ;;
    reset-failed) : ;;
    enable) updates_enabled=true ;;
    start) [[ "${timer_failure:-}" != start ]] ;;
    is-active) [[ "$2" == --quiet && "$3" != "${timer_failure:-}" ]] ;;
    *) fail "unexpected systemctl $*" ;;
  esac
}
timer_config_calls=(
  'enable apt-daily.timer apt-daily-upgrade.timer'
  'is-enabled --quiet apt-daily.timer'
  'is-enabled --quiet apt-daily-upgrade.timer'
)
configure_security_updates >"$work/security-unmasked" 2>&1
diff -u <(printf '%s\n' install "${timer_config_calls[@]}") \
  <(grep -E '^(install|reset-failed|enable|start|is-active|is-enabled --quiet)' "$trace")
if grep -Eq '^unmask|解除屏蔽' "$trace" "$work/security-unmasked"; then fail 'tried to unmask regular units'; fi
config=$(apt-config dump)
grep -Fq 'origin=Debian,codename=${distro_codename}-security,label=Debian-Security' <<<"$config"
if grep -Eq 'ThirdParty|origin=Other' <<<"$config"; then fail 'unsafe origins survived'; fi
grep -Fq 'operator-held' <<<"$config"
grep -Fq '^sing-box$' <<<"$config"
grep -Fq '^smartdns$' <<<"$config"
grep -Fxq 'Unattended-Upgrade::Mail "";' <<<"$config"
grep -Fxq 'Unattended-Upgrade::Automatic-Reboot "false";' <<<"$config"
grep -Fxq '// Managed by 404-tool. Preserve dpkg holds and exclude external packages.' "$SECURITY_APT_CONF"
cp "$SECURITY_APT_CONF" "$work/expected-policy"
sed 's|^// Managed by 404-tool\.|// Managed by 404-vps-tools.|' "$work/expected-policy" >"$SECURITY_APT_CONF"
cp "$SECURITY_APT_CONF" "$work/legacy-policy"
configure_security_updates
cmp "$SECURITY_APT_CONF" "$work/expected-policy"
cmp "$BACKUP_DIR/files$SECURITY_APT_CONF" "$work/legacy-policy"

(
  masked_units='unattended-upgrades.service apt-daily.service apt-daily-upgrade.service apt-daily.timer apt-daily-upgrade.timer'
  update_state=([unattended-upgrades.service]=masked [apt-daily.service]=masked [apt-daily-upgrade.service]=masked
                [apt-daily.timer]=masked [apt-daily-upgrade.timer]=masked)
  : >"$trace"
  configure_security_updates >"$work/security-masked" 2>&1
  grep -Fx "[WARN] 商家镜像屏蔽了自动更新服务，按你的选择解除屏蔽：$masked_units" "$work/security-masked"
  grep -Fx "[INFO] 已解除屏蔽：$masked_units（如需恢复：systemctl mask $masked_units）" "$work/security-masked"
  diff -u <(printf '%s\n' "unmask -- $masked_units" install "${timer_config_calls[@]}") \
    <(grep -E '^(unmask|install|reset-failed|enable|start|is-active|is-enabled --quiet)' "$trace")
)
(
  update_state=([apt-daily-upgrade.service]=masked)
  : >"$trace"
  configure_security_updates >"$work/security-service" 2>&1
  grep -Fxq 'unmask -- apt-daily-upgrade.service' "$trace"
  [[ "${update_state[apt-daily-upgrade.service]}" == static ]]
  security_updates_enabled || fail 'static update service rejected'
  update_state[apt-daily.service]=masked
  if security_updates_enabled; then fail 'masked apt-daily.service accepted'; fi
  update_state[apt-daily.service]=static
  update_state[apt-daily-upgrade.service]='masked-runtime'
  if security_updates_enabled; then fail 'runtime-masked apt-daily-upgrade.service accepted'; fi
)
expect_bash_failure '自动安全更新开机自启验证失败。' '
  mask_after_install=true
  configure_security_updates
'
(
  double_mask=apt-daily-upgrade.service
  update_state=([$double_mask]=masked)
  : >"$trace"
  configure_security_updates >"$work/security-double" 2>&1
  grep -E "^(state $double_mask |unmask |install$)" "$trace" >"$work/double-trace"
  diff -u <(printf '%s\n' "state $double_mask masked" "unmask -- $double_mask" \
    "state $double_mask masked-runtime" "unmask --runtime -- $double_mask" \
    "state $double_mask static" install "state $double_mask static") "$work/double-trace"
  cat "$work/double-trace"
  [[ $(grep -Fxc "[INFO] 已解除屏蔽：$double_mask（如需恢复：systemctl mask $double_mask）" "$work/security-double") == 1 ]]
)
: >"$trace"
expect_bash_failure '解除自动更新服务的屏蔽失败，请检查 systemctl 输出。' '
  double_mask=apt-daily-upgrade.service
  update_state=([$double_mask]=masked)
  runtime_stuck=true
  configure_security_updates
'
grep -Fxq 'unmask --runtime -- apt-daily-upgrade.service' "$trace"
[[ $(grep -Fxc 'state apt-daily-upgrade.service masked-runtime' "$trace") == 2 ]]
if grep -Fxq install "$trace"; then fail 'installed with a remaining runtime mask'; fi
(
  update_state=([apt-daily-upgrade.timer]=masked-runtime)
  : >"$trace"
  configure_security_updates >"$work/security-runtime" 2>&1
  diff -u <(printf '%s\n' 'unmask --runtime -- apt-daily-upgrade.timer' install "${timer_config_calls[@]}") \
    <(grep -E '^(unmask|install|reset-failed|enable|start|is-active|is-enabled --quiet)' "$trace")
)
: >"$trace"
expect_bash_failure '步骤“配置自动安全更新”：解除自动更新服务的屏蔽失败，请检查 systemctl 输出。' '
  update_state=([unattended-upgrades.service]=masked)
  unmask_fails=true
  configure_security_updates
'
grep -Fxq 'unmask -- unattended-upgrades.service' "$trace"
if grep -Fxq install "$trace"; then fail 'installed after unmask failure'; fi
(
  : >"$trace"
  start_security_update_timers >"$work/timers-started" 2>&1
  [[ "$CURRENT_STEP" == '启动自动安全更新定时器' ]]
  diff -u <(printf '%s\n' 'reset-failed apt-daily.timer apt-daily-upgrade.timer' \
    'start apt-daily.timer apt-daily-upgrade.timer' 'is-active --quiet apt-daily.timer' \
    'is-active --quiet apt-daily-upgrade.timer') "$trace"
  cat "$trace"
  grep -Fx '[INFO] 已启动自动安全更新定时器（apt-daily.timer、apt-daily-upgrade.timer）。' "$work/timers-started"

  for timer_failure in start apt-daily.timer apt-daily-upgrade.timer; do
    : >"$trace"
    start_security_update_timers >"$work/timers-failed" 2>&1
    grep -Fxq 'start apt-daily.timer apt-daily-upgrade.timer' "$trace"
    printf 'Failure fixture: %s\n' "$timer_failure"
    grep -Fx '[WARN] 自动安全更新定时器未能立即启动，重启后会自动启动；也可手动运行 systemctl start apt-daily.timer apt-daily-upgrade.timer' "$work/timers-failed"
  done
)
update_state=([apt-daily.timer]=masked [apt-daily-upgrade.timer]=masked-runtime)
AUTO_SECURITY=false
: >"$trace"
configure_security_updates
start_security_update_timers
[[ ! -s "$trace" ]] || fail 'opt out changed configuration'
AUTO_SECURITY=true
unset APT_CONFIG
unset update_state

# Real keys exist only in a temporary fixture; no credentials are committed.
other_comment='fixture  operator；rotation'
ssh-keygen -q -t ed25519 -N '' -C '' -f "$work/current"
ssh-keygen -q -t ed25519 -N '' -C "$other_comment" -f "$work/other"
ssh-keygen -q -t ed25519 -N '' -C last -f "$work/last"
current=$(cat "$work/current.pub") other=$(cat "$work/other.pub") last=$(cat "$work/last.pub")
current_fp=$(ssh_public_key_fingerprints <<<"$current")
other_fp=$(ssh_public_key_fingerprints <<<"$other")
last_fp=$(ssh_public_key_fingerprints <<<"$last")
mkdir -p "${AUTHORIZED_KEYS%/*}" "$root/home/person/.ssh"
file="$AUTHORIZED_KEYS"
printf '%s\n%s\n' "$current" "$other" >"$file"
chmod 600 "$file"

# Exercise journal correlation before replacing the function with a fixture.
SSH_CONNECTION='192.0.2.10 1234 192.0.2.20 22'
ps() {
  local IFS=' '
  case "$*" in
    '-o comm='*) echo sshd ;;
    '-o lstart='*) echo 'Wed Nov 25 01:00:00 2026' ;;
    '-o ppid='*) echo 1 ;;
    *) fail 'unexpected ps' ;;
  esac
}
journalctl() {
  local IFS=' '
  [[ "$*" == *'--since 2026-11-25 01:00:00'* && "$*" == *'_PID='* ]] || fail 'unbound journal query'
  printf 'Accepted publickey for root from 192.0.2.10 port 1234 ssh2: ED25519 %s\n' "$current_fp"
  printf 'Accepted publickey for root from 192.0.2.99 port 1234 ssh2: ED25519 %s\n' "$other_fp"
  printf 'Accepted publickey for root from 192.0.2.10 port 7777 ssh2: ED25519 %s\n' "$other_fp"
}
[[ $(audit_session_key) == "$current_fp" ]] || fail 'session correlation'
journalctl() { local IFS=' '; printf 'Accepted password for root from 192.0.2.10 port 1234 ssh2\n'; }
if run_in_bash audit_session_key >/dev/null 2>&1; then fail 'password session treated as publickey'; fi
journalctl() { local IFS=' '; printf 'Accepted publickey for root from 192.0.2.10 port 1234 ssh2: ED25519 %s\n' "$current_fp" "$other_fp"; }
if run_in_bash audit_session_key >/dev/null 2>&1; then fail 'ambiguous session allowed'; fi
unset -f ps journalctl
audit_session_key() { [[ -n "${session_key:-}" ]] && printf '%s\n' "$session_key"; }
session_key=$current_fp

check_duplicate_keys() {
  local AUDIT_SESSION_KEY=$current_fp other_file="$root/home/person/.ssh/authorized_keys"
  local -a AUDIT_FINDINGS=()
  printf '%s\nrestrict %s duplicate\n%s\n' "$other" "$other" "$last" >"$file"
  audit_keys
  [[ ${#AUDIT_FINDINGS[@]} == 2 ]] || fail 'duplicate A key finding'
  [[ "${AUDIT_FINDINGS[0]}" == $'A\tkey\t'"$file"$'\t'"$other_fp；没有归属记录，请选择保留哪些；$other_comment（ED25519）；共 2 把；当前会话=未匹配" ]] ||
    fail 'did not use first key comment'
  [[ "${AUDIT_FINDINGS[1]}" == $'A\tkey\t'"$file"$'\t'"$last_fp；"* ]] || fail 'lost next key'
  UI_WIDTH=256 print_security_audit full >"$work/duplicate-audit"
  grep -F -e 'A 建议删除' -e "$other_fp" -e "$last_fp" "$work/duplicate-audit"

  printf '%s\n' "$other" >"$other_file"
  AUDIT_FINDINGS=()
  audit_keys
  [[ ${#AUDIT_FINDINGS[@]} == 3 && "${AUDIT_FINDINGS[2]}" == $'A\tkey\t'"$other_file"$'\t'"$other_fp；"* ]] ||
    fail 'same fingerprint in another account was suppressed'
  AUDIT_SESSION_KEY=''
  AUDIT_FINDINGS=()
  audit_keys
  [[ ${#AUDIT_FINDINGS[@]} == 3 && "${AUDIT_FINDINGS[0]}" == $'B\tkeys\t'"$file"$'\t'"$other_fp；没有归属记录；$other_comment（ED25519）；共 2 把；"* ]] ||
    fail 'duplicate B key finding or wrong first comment'
  rm -- "$other_file"
  printf '%s\n%s\n' "$current" "$other" >"$file"
}
check_duplicate_keys

check_missing_key() {
  local before HARDENING_KEY_DELETED=true BACKUP_DIR="$work/missing-key-backup"
  before=$(sha256sum "$file")
  hardening_delete_key "$file" "$last_fp" 2>"$work/missing-key.warn"
  grep -Fq '这把公钥已不在文件里，跳过。' "$work/missing-key.warn"
  [[ "$HARDENING_KEY_DELETED" == false && $(sha256sum "$file") == "$before" && ! -e "$BACKUP_DIR" ]] ||
    fail 'missing key was treated as deleted'
}
check_missing_key
before=$(sha256sum "$file")
hardening_delete_key "$file" "$current_fp"
[[ $(sha256sum "$file") == "$before" ]] || fail 'deleted current key'
session_key=''
hardening_delete_key "$file" "$other_fp"
[[ $(sha256sum "$file") == "$before" ]] || fail 'unknown session deleted key'
session_key=$current_fp
printf '%s\n' "$other" >"$file"
check_missing_key  # Missing-key warning takes precedence over the last-key guard.
printf '%s\n' "$last" >"$file"
before=$(sha256sum "$file")
hardening_delete_key "$file" "$last_fp"
[[ $(sha256sum "$file") == "$before" ]] || fail 'deleted last key'
printf '%s\nrestrict %s\n%s\n# keep comment\n' "$current" "$other" "$other" >"$file"
cp "$file" "$work/keys-before"
hardening_delete_key "$file" "$other_fp"
[[ $(ssh_public_key_fingerprints "$file") == "$current_fp" ]] || fail 'key deletion failed'
grep -Fxq '# keep comment' "$file"
cmp "$BACKUP_DIR/files$file" "$work/keys-before"
[[ $(stat -c %a "$file") == 600 ]] || fail 'key permissions changed'
ln -s "$file" "$root/home/person/.ssh/authorized_keys"
if run_in_bash "audit_regular_key_path '$root/home/person/.ssh/authorized_keys'" >/dev/null 2>&1; then fail 'symlink accepted'; fi
rm "$root/home/person/.ssh/authorized_keys"
printf '%s\n' "$other" >"$root/home/person/.ssh/authorized_keys"

# Provenance: only confirmed keys are recorded, other accounts retained.
PUBLIC_KEY=$current REUSE_PUBLIC_KEY=false
record_trusted_keys
grep -Fxq "$file"$'\t'"$current_fp" "$TRUSTED_KEYS_STATE"
if grep -Fq "$other_fp" "$TRUSTED_KEYS_STATE"; then fail 'unprovided key trusted'; fi
REUSE_PUBLIC_KEY=true REUSED_KEY_FINGERPRINTS="$current_fp"$'\n'"$other_fp"
record_trusted_keys
grep -Fxq "$file"$'\t'"$other_fp" "$TRUSTED_KEYS_STATE"
REUSE_PUBLIC_KEY=false

# Audit trusts the new state when available. Migration retains unrelated accounts and backs up the old file.
cp "$file" "$work/keys-after-delete"
cp "$TRUSTED_KEYS_STATE" "$work/state-before-migration"
check_trusted_keys_migration() {
  local -a AUDIT_FINDINGS=()
  local AUDIT_SESSION_KEY=$current_fp foreign_key other_account
  printf '%s\n%s\n' "$current" "$other" >"$file"
  foreign_key=$file$'\t'$other_fp
  other_account="$root/home/person/.ssh/authorized_keys"

  printf '%s\t%s\n' "$file" "$current_fp" >"$TRUSTED_KEYS_STATE"
  AUDIT_FINDINGS=()
  audit_keys
  grep -Fq "$foreign_key" <<<"${AUDIT_FINDINGS[*]}" || fail 'audit did not read new ownership records'

  mkdir -p "${LEGACY_TRUSTED_KEYS_STATE%/*}"
  printf '%s\t%s\n' "$file" "$other_fp" "$other_account" "$last_fp" >"$LEGACY_TRUSTED_KEYS_STATE"
  chmod 0600 "$LEGACY_TRUSTED_KEYS_STATE"
  AUDIT_FINDINGS=()
  audit_keys
  grep -Fq "$foreign_key" <<<"${AUDIT_FINDINGS[*]}" || fail 'old state overrode the new ownership records'

  rm -- "$TRUSTED_KEYS_STATE"
  AUDIT_FINDINGS=()
  audit_keys
  if grep -Fq "$foreign_key" <<<"${AUDIT_FINDINGS[*]}"; then fail 'audit did not use old ownership records'; fi
  record_trusted_keys
  grep -Fxq "$file"$'\t'"$current_fp" "$TRUSTED_KEYS_STATE"
  grep -Fxq "$other_account"$'\t'"$last_fp" "$TRUSTED_KEYS_STATE"
  grep -Fxq "$file"$'\t'"$other_fp" "$BACKUP_DIR/files$LEGACY_TRUSTED_KEYS_STATE"
  [[ ! -e "${LEGACY_TRUSTED_KEYS_STATE%/*}" ]] || fail 'empty legacy state directory was not removed'

  mkdir -p "${LEGACY_TRUSTED_KEYS_STATE%/*}"
  touch "${LEGACY_TRUSTED_KEYS_STATE%/*}/keep"
  printf '%s\t%s\n' "$other_account" "$other_fp" >"$LEGACY_TRUSTED_KEYS_STATE"
  record_trusted_keys
  grep -Fxq "$other_account"$'\t'"$last_fp" "$TRUSTED_KEYS_STATE"
  [[ ! -e "$LEGACY_TRUSTED_KEYS_STATE" && -f "${LEGACY_TRUSTED_KEYS_STATE%/*}/keep" ]] ||
    fail 'migration did not remove only the legacy file from the nonempty directory'
}
check_trusted_keys_migration
check_marked_keys() {
  local BACKUP_DIR="$work/mark-backup" AUDIT_SESSION_KEY=$current_fp session_key other_account
  local -a AUDIT_FINDINGS=() HARDENING_ACTIONS=()
  printf '%s\n%s\n%s\n' "$current" "$other" "$last" >"$file"
  other_account="$root/home/person/.ssh/authorized_keys"
  printf '%s\t%s\n' "$other_account" "$last_fp" >"$TRUSTED_KEYS_STATE"
  cp "$TRUSTED_KEYS_STATE" "$work/unrelated"
  session_key=$last_fp
  hardening_trust_key "$file" "$other_fp" 2>"$work/session-changed"
  grep -Fq '当前会话发生变化，跳过。' "$work/session-changed"
  session_key=$current_fp
  hardening_trust_key "$other_account" "$last_fp" 2>"$work/key-gone"
  grep -Fq '这把公钥已不在文件里，跳过。' "$work/key-gone"
  cmp "$work/unrelated" "$TRUSTED_KEYS_STATE"
  [[ ! -e "$BACKUP_DIR" && ${#HARDENING_ACTIONS[@]} == 0 ]]
  hardening_trust_key "$file" "$other_fp"
  cmp "$work/unrelated" "$BACKUP_DIR/files$TRUSTED_KEYS_STATE"
  { cat "$work/unrelated"; printf '%s\t%s\n' "$file" "$current_fp" "$file" "$other_fp"; } >"$work/expected-state"
  cmp "$work/expected-state" "$TRUSTED_KEYS_STATE"
  [[ $(stat -c '%u:%g %a' "$TRUSTED_KEYS_STATE") == '0:0 600' ]]
  AUDIT_FINDINGS=()
  audit_keys
  if grep -Fq "$file"$'\t'"$other_fp" <<<"${AUDIT_FINDINGS[*]}"; then fail 'marked key reported again'; fi
  grep -Fq "$file"$'\t'"$last_fp" <<<"${AUDIT_FINDINGS[*]}"

  # A pre-existing record does not implicitly trust a different session key.
  printf '%s\t%s\n' "$file" "$other_fp" >"$TRUSTED_KEYS_STATE"
  hardening_trust_key "$file" "$last_fp"
  hardening_trust_key "$file" "$last_fp"
  diff -u <(printf '%s\t%s\n' "$file" "$other_fp" "$file" "$last_fp") "$TRUSTED_KEYS_STATE"
  mkdir -p "${LEGACY_TRUSTED_KEYS_STATE%/*}"
  mv "$work/unrelated" "$LEGACY_TRUSTED_KEYS_STATE"
  rm -- "$TRUSTED_KEYS_STATE"
  hardening_trust_key "$file" "$other_fp"
  [[ ! -e "$LEGACY_TRUSTED_KEYS_STATE" ]]
  cmp "$work/expected-state" "$TRUSTED_KEYS_STATE"
  diff -u <(printf '%s\t%s\n' "$other_account" "$last_fp") "$BACKUP_DIR/files$LEGACY_TRUSTED_KEYS_STATE"

  # Never seed a different account with a session key absent from its file.
  : >"$TRUSTED_KEYS_STATE"
  hardening_trust_key "$other_account" "$other_fp"
  diff -u <(printf '%s\t%s\n' "$other_account" "$other_fp") "$TRUSTED_KEYS_STATE"
  printf '%s\n' "$last" >>"$other_account"
  hardening_trust_key "$other_account" "$last_fp"
  diff -u <(printf '%s\t%s\n' "$other_account" "$other_fp" "$other_account" "$last_fp") "$TRUSTED_KEYS_STATE"
  printf '%s\n' "$other" >"$other_account"
}
check_marked_keys
cp "$work/keys-after-delete" "$file"
cp "$work/state-before-migration" "$TRUSTED_KEYS_STATE"

# R4 cloud-init network classification: regular files under /etc decide; DHCP, SLAAC and
# static addresses all pass; /run-only configs and per-boot regeneration are skipped.
mkdir -p "$root/etc/network/interfaces.d" "$root/etc/systemd/network" "$root/etc/cloud/cloud.cfg.d" "$root/etc/netplan" "$root/run/systemd/network"
net_reset() {
  rm -rf "$root/etc/network/interfaces" "$root/etc/cloud/cloud.cfg" "$root/run/systemd/network/"*
  rm -f "$root"/etc/network/interfaces.d/* "$root"/etc/netplan/* "$root"/etc/systemd/network/* "$root"/etc/cloud/cloud.cfg.d/*
}
# Classification runs in its own Bash process (fresh errexit, as in production) and reports
# its globals through an EXIT trap.
net_probe() {
  trap 'printf "RESULT|%s|%s|%s\n" "$CLOUD_NET_KIND" "$CLOUD_NET_STATIC" "$CLOUD_NET_REASON"' EXIT
  audit_cloud_network_classify
}
expect_net() { # expect_net pass|skip static|dynamic label
  local want=$1 static=$2 label=$3 rc=0 out
  out=$(run_in_bash net_probe 2>&1) || rc=$?
  IFS='|' read -r _ CLOUD_NET_KIND CLOUD_NET_STATIC CLOUD_NET_REASON <<<"$(grep '^RESULT|' <<<"$out")"
  if [[ "$want" == pass ]]; then
    (( rc == 0 )) || fail "$label refused: $CLOUD_NET_REASON"
    [[ "$CLOUD_NET_STATIC" == "$static" ]] || fail "$label static flag=$CLOUD_NET_STATIC"
  else
    (( rc != 0 )) || fail "$label allowed"
    [[ -n "$CLOUD_NET_REASON" ]] || fail "$label has no reason"
  fi
}
net_reset
printf 'auto eth0\niface eth0 inet dhcp\n' >"$root/etc/network/interfaces"
expect_net pass false 'ifupdown DHCP'
printf 'auto lo\niface lo inet loopback\nauto eth0\niface eth0 inet6 auto\n' >"$root/etc/network/interfaces"
expect_net pass false 'ifupdown IPv6 SLAAC'
# Real shape of a vendor image: generated header, static IPv4 + static IPv6, included file.
net_reset
printf 'source /etc/network/interfaces.d/*\n' >"$root/etc/network/interfaces"
cat >"$root/etc/network/interfaces.d/50-cloud-init" <<'NETEOF'
# This file is generated from information provided by the datasource.  Changes
# to it will not persist across an instance reboot.
auto lo
iface lo inet loopback
    dns-nameservers 192.0.2.53

auto eth0
iface eth0 inet static
    address 192.0.2.20/32
    gateway 192.0.2.1

auto eth1
iface eth1 inet6 static
    address 2001:db8::a/64
    gateway 2001:db8::1
NETEOF
expect_net pass true 'generated static ifupdown'
[[ "$CLOUD_NET_KIND" == ifupdown ]] || fail 'ifupdown kind'
# An interfaces.d file nobody sources is not proof; loopback only is not proof either.
printf 'auto lo\niface lo inet loopback\n' >"$root/etc/network/interfaces"
expect_net skip false 'unsourced interfaces.d'
grep -Fq '/run' <<<"$CLOUD_NET_REASON" || fail 'skip reason does not mention /run'
net_reset
printf 'auto lo\niface lo inet loopback\n' >"$root/etc/network/interfaces"
expect_net skip false 'loopback only'
# Netplan: DHCP, DNS-only addresses are dynamic, interface addresses are static.
net_reset
printf 'network:\n  version: 2\n  ethernets:\n    eth0:\n      dhcp4: true\n      nameservers:\n        addresses: [192.0.2.53]\n' >"$root/etc/netplan/50-cloud-init.yaml"
expect_net pass false 'netplan DHCP with DNS addresses'
printf 'network:\n  version: 2\n  ethernets:\n    eth0:\n      addresses:\n        - 192.0.2.20/24\n      routes:\n        - to: default\n          via: 192.0.2.1\n' >"$root/etc/netplan/50-cloud-init.yaml"
expect_net pass true 'netplan static'
[[ "$CLOUD_NET_KIND" == netplan ]] || fail 'netplan kind'
# systemd-networkd.
net_reset
printf '[Match]\nName=eth0\n[Network]\nDHCP=yes\n' >"$root/etc/systemd/network/10-wan.network"
expect_net pass false 'networkd DHCP'
printf '[Match]\nName=eth0\n[Network]\nAddress=192.0.2.20/24\nGateway=192.0.2.1\n' >"$root/etc/systemd/network/10-wan.network"
expect_net pass true 'networkd static'
printf '[Match]\nName=eth0\n[Network]\nIPv6AcceptRA=yes\n' >"$root/etc/systemd/network/10-wan.network"
expect_net pass false 'networkd SLAAC'
# Only in /run, or a symlink into /run: skip.
net_reset
printf '[Match]\nName=eth0\n[Network]\nDHCP=yes\n' >"$root/run/systemd/network/10-netplan-eth0.network"
expect_net skip false '/run only'
ln -s "$root/run/systemd/network/10-netplan-eth0.network" "$root/etc/systemd/network/10-link.network"
expect_net skip false 'symlink into /run'
# Per-boot regeneration: block list, inline list, flow mapping skip; boot-new-instance does not.
net_reset
printf 'auto eth0\niface eth0 inet dhcp\n' >"$root/etc/network/interfaces"
for variant in block inline flow other-key; do
  case "$variant" in
    block) printf 'updates:\n  network:\n    when:\n      - boot-new-instance\n      - boot\n' ;;
    inline) printf 'updates:\n  network:\n    when: [boot-new-instance, "boot"]\n' ;;
    flow) printf 'updates: {network: {when: [boot]}}\n' ;;
    other-key) printf 'updates:\n  network:\n    when: [boot-legacy]\nother:\n  when: [boot]\n' ;;
  esac >"$root/etc/cloud/cloud.cfg.d/90-updates.cfg"
  if [[ "$variant" == other-key ]]; then expect_net pass false "boot only elsewhere ($variant)"
  else expect_net skip false "per-boot regeneration ($variant)"; fi
  grep -Fq 'boot' <<<"$CLOUD_NET_REASON" || [[ "$variant" == other-key ]] || fail 'regeneration reason'
done
printf 'updates:\n  network:\n    when: [boot-new-instance]\n' >"$root/etc/cloud/cloud.cfg.d/90-updates.cfg"
expect_net pass false 'boot-new-instance only'
printf 'updates:\n  network:\n    when: [boot]\n' >"$root/etc/cloud/cloud.cfg"
rm "$root/etc/cloud/cloud.cfg.d/90-updates.cfg"
expect_net skip false 'regeneration in cloud.cfg'
# An IPv6 SSH session no longer blocks the decision (SLAAC/static IPv6 is fine).
rm "$root/etc/cloud/cloud.cfg"
SSH_CONNECTION='2001:db8::1 1234 2001:db8::2 22'
expect_net pass false 'IPv6 session'
SSH_CONNECTION='192.0.2.10 1234 192.0.2.20 22'

# Full audit positive and negative fixtures, including each A/B/C detector.
audit_mode=positive
mkdir -p "$root/etc/cron.d" "$root/etc/sudoers.d" "$root/proc/321" "$root/usr/local/aegis" "$root/usr/lib/systemd/system"
touch "$root/usr/lib/systemd/system/getty@.service"
printf 'root:x:0:0::/root:/bin/bash\nextra:x:0:0::/home/extra:/bin/bash\n' >"$root/etc/passwd"
echo preload >"$root/etc/ld.so.preload"
echo cron >"$root/etc/cron.d/unowned"
echo sudo >"$root/etc/sudoers.d/extra"
ln -s /opt/agent "$root/proc/321/exe"
qemu_guest_agent_status() { if [[ "$audit_mode" == positive ]]; then echo installed; else echo not-installed; fi; }
dpkg-query() {
  local IFS=' '
  case "$1" in
    -S)
      case "$*" in
        *barad_agent.service*) echo 'vendor-barad: /etc/systemd/system/barad_agent.service' ;;
        *walinuxagent.service*) echo 'walinuxagent: /lib/systemd/system/walinuxagent.service' ;;
        # Debian 12 dpkg: only the registered spelling of a merged-/usr path is found.
        *'/usr/lib/systemd/system/aliased.service') echo 'pkg-aliased: /usr/lib/systemd/system/aliased.service' ;;
        *'-S -- /lib/systemd/system/aliased.service'*) return 1 ;;
        *'/system/sing-box.service') echo 'sing-box: /usr/lib/systemd/system/sing-box.service' ;;
        *getty@.service*) echo 'systemd: /usr/lib/systemd/system/getty@.service' ;;
        *'/usr/local/lib/smartdns/smartdns') echo 'smartdns: /usr/local/lib/smartdns/smartdns' ;;
        *'/usr/bin/sing-box') echo 'sing-box: /usr/bin/sing-box' ;;
        *'/usr/lib/libmulti-fixture') echo 'libmulti: /usr/lib/libmulti-fixture' ;;
        *) if [[ "$audit_mode" == negative || "$*" == *'/usr/bin/official'* ]]; then echo 'official: /usr/bin/official'; else return 1; fi ;;
      esac ;;
    -W)
      if [[ "$*" == *'${binary:Package}'* ]]; then
        printf 'official\tinstalled\t1.0\n'
        [[ "$audit_mode" != positive ]] || printf '%s\tinstalled\t1.0\n' external exim4-base walinuxagent vendor-barad
      elif [[ "$*" == *'${Version}'* ]]; then echo 1.0
      else return 1; fi ;;
    *) return 1 ;;
  esac
}
check_audit_apt_cache_args() {
  [[ "$1" == -o && "$2" == Dir::Cache::pkgcache= && "$3" == -o &&
     "$4" == Dir::Cache::srcpkgcache= && "$5" == policy ]] || {
    echo 'audit apt-cache must disable both disk caches' >>"$work/unexpected-apt-cache"
    return 1
  }
}
apt-cache() {
  local package
  check_audit_apt_cache_args "$@" || return 1
  if (( $# == 5 )); then
    printf '1001 https://deb.debian.org/debian trixie/main amd64 Packages\n     release o=Debian,a=stable,n=trixie\n'
    return
  fi
  [[ "$6" == -- ]] || fail 'apt-cache package arguments need --'
  shift 6
  for package; do
    printf '%s:\n' "${package%:amd64}"
    case "$package" in
      libmulti:i386)
        printf '  Version table:\n *** 2.0 100\n        100 /var/lib/dpkg/status\n' ;;
      external|vendor-barad|smartdns)
        printf '  Version table:\n *** 1.0 100\n        500 https://vendor.invalid stable/main amd64 Packages\n        100 /var/lib/dpkg/status\n     0.9 1001 (phased 50%%)\n       1001 https://deb.debian.org/debian trixie/main amd64 Packages\n' ;;
      *)
        printf '  Version table:\n *** 1.0 1001 (phased 50%%)\n       1001 https://deb.debian.org/debian trixie/main amd64 Packages\n        100 /var/lib/dpkg/status\n' ;;
    esac
  done
}
dpkg() { [[ "$*" == --print-architecture ]] && echo amd64; }
systemctl() {
  local IFS=' '
  case "$*" in
    'list-unit-files --state=enabled'*) [[ "$audit_mode" != positive ]] || printf 'custom.service enabled\naliased.service enabled\ngetty@.service enabled\nsing-box.service enabled\n' ;;
    'list-unit-files --type=service'*) [[ "$audit_mode" != positive ]] || printf 'autovt@.service enabled\nbarad_agent.service enabled\nwalinuxagent.service enabled\nnothing.service enabled\n' ;;
    'show -p Id,FragmentPath,ExecStart'*)
      [[ "$audit_mode" == positive ]] || return 0
      # Real systemctl refuses template units and then prints nothing at all.
      if [[ "$*" == *'@.'* ]]; then echo 'Failed to get properties: Unit name is not valid.' >&2; return 1; fi
      printf 'ExecStart={ path=/usr/local/qcloud/monitor/barad/admin/barad_agent ; argv[]=x ; ignore_errors=no }\nId=barad_agent.service\nFragmentPath=/etc/systemd/system/barad_agent.service\n\n'
      printf 'ExecStart={ path=/usr/sbin/waagent ; argv[]=/usr/sbin/waagent }\nId=walinuxagent.service\nFragmentPath=/lib/systemd/system/walinuxagent.service\n\n'
      printf 'ExecStart={ path=/bin/true ; argv[]=true }\nId=nothing.service\nFragmentPath=/lib/systemd/system/nothing.service\n' ;; # real systemd prints ExecStart before Id
    'show -p FragmentPath'*)
      case "$*" in
        *aliased.service*) echo /lib/systemd/system/aliased.service ;;
        *getty@.service*) return 1 ;; # systemd cannot show template units
        *sing-box.service*) echo /usr/lib/systemd/system/sing-box.service ;;
        *) echo /etc/systemd/system/custom.service ;;
      esac ;;
    'show -p DropInPaths'*)
      case "$*" in
        *getty@.service*) return 1 ;;
        *sing-box.service*) echo "$SINGBOX_DROPIN" ;;
      esac ;;
    'is-enabled --quiet networking.service') return 0 ;;
    *) return 1 ;;
  esac
}
ps() {
  local IFS=' '
  [[ "$*" == '-eo pid=,comm=' ]] || fail "unexpected ps $*"
  if [[ "$audit_mode" == positive ]]; then printf '%7s %s\n' 1 systemd 321 AliYunDun; fi # real ps right-aligns the pid
}
ss() { if [[ "$audit_mode" == positive ]]; then echo 'tcp LISTEN 0 128 0.0.0.0:9999 0.0.0.0:* users:(("agent",pid=321,fd=3))'; fi; }
sshd() {
  if [[ "$audit_mode" == positive ]]; then printf 'authorizedkeyscommand /opt/keys\nauthorizedkeysfile /opt/keys-file\n'
  else printf 'authorizedkeyscommand none\nauthorizedkeysfile .ssh/authorized_keys .ssh/authorized_keys2\n'; fi
}
net_reset
printf 'auto eth0\niface eth0 inet dhcp\n' >"$root/etc/network/interfaces"
echo '# cloud.cfg' >"$root/etc/cloud/cloud.cfg"
printf '%s\n%s\n' "$current" "$other" >"$file"
rm "$TRUSTED_KEYS_STATE"
(
  AUDIT_APT_SOURCES=$(audit_apt_policy)
  audit_debian_package official || fail 'standalone audit rejected official Debian origin at priority 1001'
  if audit_debian_package external; then fail 'standalone audit accepted non-official origin'; fi
)
collect_security_audit
print_security_audit full >"$work/positive"
(
  audit_preload_apt_policies() { return 1; }
  collect_security_audit
  printf '%s\n' "${AUDIT_FINDINGS[@]}"
) >"$work/per-package-findings"
diff -u "$work/per-package-findings" <(printf '%s\n' "${AUDIT_FINDINGS[@]}")
for detector in key cloud qga agent mail package service cron sudo port preload uid ssh; do
  printf '%s\n' "${AUDIT_FINDINGS[@]}" | grep -q $'\t'"$detector"$'\t' || fail "missing positive $detector"
done
grep -Fq '没有归属记录' "$work/positive"
has_finding() { printf '%s\n' "${AUDIT_FINDINGS[@]}" | grep -Eq "$1"; }
# Services: the unowned custom unit is B; merged-/usr aliases, template units and the
# installer's own sing-box start condition are not; no ERR trap noise from template units.
has_finding $'^B\tservice\tcustom.service\t' || fail 'unowned service not B'
for ok_unit in aliased.service getty@.service sing-box.service; do
  if has_finding $'^B\tservice\t'"$ok_unit"$'\t'; then fail "$ok_unit wrongly reported as unowned"; fi
done
: >"$work/err-trap"
(trap 'echo "ERR line $LINENO" >>"$work/err-trap"' ERR; set -E; collect_security_audit)
[[ ! -s "$work/err-trap" ]] || fail "audit raised an ERR trap: $(cat "$work/err-trap")"
# R5: a non-official package that owns a vendor service is A; same-name Debian packages are
# excluded; unowned processes and install paths are B with a manual-removal hint.
has_finding $'^A\tagent\tvendor-barad\t' || fail 'vendor package not A'
if has_finding $'^[AB]\tagent\twalinuxagent\t'; then fail 'official Debian agent listed'; fi
has_finding $'^B\tagent\tAliYunDun\t' || fail 'unowned process not B'
has_finding $'^B\tagent\taegis\t' || fail 'unowned install path not B'
if has_finding $'^A\tagent\t(AliYunDun|aegis)\t'; then fail 'unowned agent offered for purge'; fi
grep -Fq '手动卸载' "$work/positive"
has_finding $'^A\tcloud\tcloud-init\t' || fail 'cloud-init not offered'
if has_finding "$CLOUD_STATIC_HINT"; then fail 'DHCP got the static hint'; fi
# Plain-language help is printed for every category that has findings.
for label in 登录公钥 cloud-init 'QEMU Guest Agent' '商家 agent' '邮件服务' '非软件包服务'; do
  grep -Fq "▸ $label" "$work/positive" || fail "no help for $label"
done
# Static address: the hint is attached to the cloud-init finding.
printf 'auto eth0\niface eth0 inet static\n    address 192.0.2.20/24\n    gateway 192.0.2.1\n' >"$root/etc/network/interfaces"
collect_security_audit
has_finding "$CLOUD_STATIC_HINT" || fail 'static hint missing'
# Unprovable network: only the cloud-init item is skipped (reported as B), nothing else changes.
printf 'auto lo\niface lo inet loopback\n' >"$root/etc/network/interfaces"
collect_security_audit
has_finding $'^B\tcloud-skip\tcloud-init\t' || fail 'unprovable network not reported'
if has_finding $'^A\tcloud\t'; then fail 'cloud-init offered with unprovable network'; fi
has_finding $'^A\tqga\t' || fail 'skip suppressed other items'
printf 'auto eth0\niface eth0 inet dhcp\n' >"$root/etc/network/interfaces"
PUBLIC_KEY=$current REUSE_PUBLIC_KEY=false
record_trusted_keys
# Root ownership check is mocked only for this fixture on non-root CI runners.
stat() { local IFS=' '; if [[ "$*" == "-c %u $TRUSTED_KEYS_STATE" ]]; then echo 0; else command stat "$@"; fi; }
collect_security_audit
print_security_audit full >"$work/recorded"
grep -Fq '不是你提供的' "$work/recorded"
# sshd AuthorizedKeysFile: both Debian defaults and the installer's own pin are normal.
for keysfile in '.ssh/authorized_keys' '.ssh/authorized_keys .ssh/authorized_keys2'; do
  sshd() { printf 'authorizedkeyscommand none\nauthorizedkeysfile %s\n' "$keysfile"; }
  collect_security_audit
  if has_finding $'^C\tssh\t'; then fail "normal AuthorizedKeysFile '$keysfile' is critical"; fi
done
for keysfile in '.ssh/authorized_keys /opt/keys' '/opt/keys' '.ssh/other'; do
  sshd() { printf 'authorizedkeyscommand none\nauthorizedkeysfile %s\n' "$keysfile"; }
  collect_security_audit
  has_finding $'^C\tssh\tAuthorizedKeysFile\t' || fail "odd AuthorizedKeysFile '$keysfile' not critical"
done
sshd() {
  if [[ "$audit_mode" == positive ]]; then printf 'authorizedkeyscommand /opt/keys\nauthorizedkeysfile /opt/keys-file\n'
  else printf 'authorizedkeyscommand none\nauthorizedkeysfile .ssh/authorized_keys .ssh/authorized_keys2\n'; fi
}
audit_mode=negative
printf 'root:x:0:0::/root:/bin/bash\nregular:x:1000:1000::/home/regular:/bin/bash\n' >"$root/etc/passwd"
: >"$root/etc/ld.so.preload"
rm "$root/etc/sudoers.d/extra" "$file" "$root/home/person/.ssh/authorized_keys"
touch "$root/etc/cloud/cloud-init.disabled"
rm -r "$root/usr/local/aegis"
collect_security_audit
[[ ${#AUDIT_FINDINGS[@]} == 0 ]] || { print_security_audit full; fail 'negative fixture has findings'; }
audit_debian_package official || fail 'seven-space Debian origin at priority 1001 was rejected'

(
  sudoers="$root/etc/sudoers.d"
  cat >"$sudoers/cloud-init" <<'EOF'
# Created by cloud-init v. 25.1.4 on fixture

# User rules for root
root ALL=(ALL) NOPASSWD:ALL
EOF
  printf 'root ALL=(ALL:ALL) ALL\n' >"$sudoers/root-only"
  printf '  # root defaults are unchanged\n# 1000 ALL=(ALL) NOPASSWD:ALL\n' >"$sudoers/comments-only"
  collect_security_audit
  [[ ${#AUDIT_FINDINGS[@]} == 0 ]] || fail 'reported a root-only sudoers file'
  printf 'debian ALL=(ALL) NOPASSWD:ALL\n' >>"$sudoers/cloud-init"
  printf '  #includedir /etc/sudoers.d.extra\n' >"$sudoers/hash-dir"
  printf '#include /etc/sudoers.extra\n' >"$sudoers/hash-include"
  printf '@include /etc/sudoers.extra\n' >"$sudoers/at-include"
  printf 'Defaults !requiretty\n' >"$sudoers/defaults"
  printf '#1000 ALL=(ALL) NOPASSWD:ALL\n' >"$sudoers/uid"
  printf 'root ALL=(ALL) \\\nALL\n' >"$sudoers/continuation"
  collect_security_audit
  [[ ${#AUDIT_FINDINGS[@]} == 7 ]] || fail 'unexpected number of sudoers findings'
  for name in cloud-init hash-dir hash-include at-include defaults continuation uid; do
    printf '%s\n' "${AUDIT_FINDINGS[@]}" | grep -Fq $'B\tsudo\t'"$sudoers/$name"$'\t' ||
      fail "missed sudoers finding for $name"
  done
  cat "$sudoers/uid"
  printf '%s\n' "${AUDIT_FINDINGS[@]}" | grep -F $'B\tsudo\t'"$sudoers/uid"$'\t'
  rm -- "$sudoers"/{cloud-init,root-only,comments-only,hash-dir,hash-include,at-include,defaults,continuation,uid}
)

(
  rm "$TRUSTED_KEYS_STATE"
  printf '%s\n' "$current" >"$file"
  # shellcheck disable=SC2317 # Called indirectly by run_security_hardening.
  ask_yes_no() { fail 'prompted when only the current session key is present'; }
  run_security_hardening >"$work/current-key-only"
  [[ ${#AUDIT_FINDINGS[@]} == 0 ]] || fail 'reported the current session key as a finding'
  [[ ! -e "$BACKUP_ROOT" ]] || fail 'created a backup without actions'
  grep -Fq "当前会话公钥：$current_fp" "$work/current-key-only"
  grep -Fq '没有 A 级建议项' "$work/current-key-only"
  if grep -Fq "$HARDENING_RISK_NOTICE" "$work/current-key-only"; then fail 'printed the risk notice'; fi
  tail -n 3 "$work/current-key-only"

  printf '%s\n%s\n' "$current" "$other" >"$file"
  collect_security_audit
  [[ ${#AUDIT_FINDINGS[@]} == 1 && "${AUDIT_FINDINGS[0]}" == A$'\tkey\t'"$file"$'\t'"$other_fp；"* ]] ||
    fail 'expected just the other key in A'
  detail="$other_fp；没有归属记录，请选择保留哪些；$other_comment（ED25519）；共 2 把；当前会话=未匹配"
  [[ "${AUDIT_FINDINGS[0]}" == A$'\tkey\t'"$file"$'\t'"$detail" ]] || fail 'incorrect A key details'
  UI_WIDTH=256 print_security_audit full >"$work/key-audit"
  grep -F "$detail" "$work/key-audit"
  [[ $(grep -oF "$other_fp" "$work/key-audit" | wc -l) == 1 ]] || fail 'repeated fingerprint in report'
  session_key=''
  collect_security_audit
  [[ ${#AUDIT_FINDINGS[@]} == 3 ]]
  for fingerprint in "$current_fp" "$other_fp"; do
    comment=$other_comment
    if [[ "$fingerprint" == "$current_fp" ]]; then comment='无注释'; fi
    detail="$fingerprint；没有归属记录；$comment（ED25519）；共 2 把；当前会话=无法确定，只报告"
    printf '%s\n' "${AUDIT_FINDINGS[@]}" | grep -Fxq $'B\tkeys\t'"$file"$'\t'"$detail" ||
      fail 'incorrect B key details'
  done
  has_finding $'^B\tkeys\tsession\t' || fail 'unknown session notice missing'
  rm "$file"
)

(
  eval "fixture_$(declare -f apt-cache)"
  eval "fixture_$(declare -f dpkg-query)"
  # shellcheck disable=SC2317 # Called indirectly by collect_security_audit.
  uname() { [[ "$1" == -r ]]; printf '%s\n' "$fixture_release"; }
  # shellcheck disable=SC2317
  dpkg-query() {
    if [[ "$1" == -W && "$2" == '-f=${binary:Package}\t${db:Status-Status}\t${Version}\n' ]]; then
      printf '%s\tinstalled\t1.0\n' "linux-image-$fixture_release:amd64" removed-no-candidate outdated vendor-only pinned-at-installed mixed-sources
      printf '%s\tinstalled\t3.11.2-6+deb12u9\n' removed-from-sources:amd64 removed-manual:i386
      printf '%s\t%s\t1.0\n' "$fixture_meta" "$fixture_meta_status"
    else
      fixture_dpkg-query "$@"
    fi
  }
  # shellcheck disable=SC2317
  apt-cache() {
    local package installed_version
    if (( $# == 5 )); then fixture_apt-cache "$@"; return; fi
    check_audit_apt_cache_args "$@" || return 1
    [[ "$6" == -- ]]
    shift 6
    for package; do
      installed_version=1.0
      case "$package" in
        removed-from-sources:amd64|removed-manual:i386) installed_version=3.11.2-6+deb12u9 ;;
      esac
      printf '%s:\n  Installed: %s\n' "${package%:amd64}" "$installed_version"
      case "$package" in
        removed-from-sources:amd64|removed-manual:i386)
          printf '  Candidate: %s\n  Version table:\n *** %s 100\n        100 /var/lib/dpkg/status\n' "$installed_version" "$installed_version" ;;
        removed-no-candidate|linux-image-"$fixture_release:amd64") printf '  Candidate: (none)\n' ;;
        outdated) printf '  Candidate: 2.0\n  Version table:\n     2.0 1001\n       1001 https://deb.debian.org/debian trixie/main amd64 Packages\n *** 1.0 100\n        100 /var/lib/dpkg/status\n' ;;
        vendor-only) printf '  Candidate: 2.0\n  Version table:\n     2.0 500\n        500 https://vendor.invalid stable/main amd64 Packages\n' ;;
        pinned-at-installed) printf '  Candidate: 1.0\n  Version table:\n     2.0 -1\n        500 https://vendor.invalid stable/main amd64 Packages\n *** 1.0 100\n        100 /var/lib/dpkg/status\n' ;;
        mixed-sources) printf '  Candidate: 1.0\n  Version table:\n *** 1.0 500\n        500 https://vendor.invalid stable/main amd64 Packages\n        100 /var/lib/dpkg/status\n' ;;
        "$fixture_meta")
          case "$fixture_meta_policy" in
            available) printf '  Candidate: 1.0\n  Version table:\n *** 1.0 1001\n       1001 https://deb.debian.org/debian trixie/main amd64 Packages\n' ;;
            none) printf '  Candidate: (none)\n' ;;
            empty) : ;;
            failure) return 1 ;;
          esac ;;
        *) fail "unexpected policy query for $package" ;;
      esac
    done
  }
  # shellcheck disable=SC2317 # Called indirectly by collect_security_audit.
  apt-mark() {
    [[ $# == 1 && "$1" == showauto ]] || fail 'unexpected apt-mark call during audit'
    printf 'showauto\n' >>"$work/showauto-calls"
    printf '%s\n' removed-from-sources removed-manual removed-no-candidate
    [[ "$fixture_showauto" != failure ]]
  }
  collect_package_hints() {
    : >"$work/showauto-calls"
    collect_security_audit
    [[ $(cat "$work/showauto-calls") == showauto ]] || fail 'showauto must be called once per audit'
    printf '%s\n' "${AUDIT_FINDINGS[@]}"
  }
  fixture_release=6.1.0-44-cloud-amd64 fixture_meta=linux-image-cloud-amd64 fixture_meta_status=config-files
  fixture_meta_policy=available fixture_showauto=success
  collect_package_hints >"$work/package-hints"
  grep -Fx $'B\tpackage\t'"linux-image-$fixture_release:amd64"$'\t'"当前正在运行的内核，不能删除；系统里没有内核元包 $fixture_meta，大版本升级后内核拿不到更新：请运行 apt-get install $fixture_meta 后重启" "$work/package-hints"
  grep -Fx $'B\tpackage\tremoved-from-sources:amd64\t当前软件源里已没有这个包（多为系统大版本升级后遗留的旧包），不需要可用 [7] 系统清理' "$work/package-hints" ||
    fail 'status-only automatic package was not classified as removed from sources'
  grep -Fx $'B\tpackage\tremoved-manual:i386\t当前软件源里已没有这个包（多为系统大版本升级后遗留的旧包）；它是手动安装的，[7] 不会删，不需要可运行 apt-get remove removed-manual:i386' "$work/package-hints"
  grep -Fx $'B\tpackage\tremoved-no-candidate\t当前软件源里已没有这个包（多为系统大版本升级后遗留的旧包），不需要可用 [7] 系统清理' "$work/package-hints"
  grep -Fx $'B\tpackage\toutdated\t已安装版本不在当前软件源里，源里有 2.0：先运行 [6] 更新系统再看' "$work/package-hints"
  for package in vendor-only pinned-at-installed mixed-sources; do
    grep -Fx $'B\tpackage\t'"$package"$'\t本地缓存不能证明已安装版本来自 Debian 官方源（包括缓存缺失或旧版本），请核实' "$work/package-hints"
  done
  (
    # shellcheck disable=SC2317 # Called indirectly by collect_security_audit.
    audit_preload_apt_policies() { return 1; }
    collect_package_hints
  ) >"$work/per-package-hints"
  diff -u "$work/package-hints" "$work/per-package-hints"

  fixture_showauto=failure
  fixture_release=6.8.0-custom fixture_meta=linux-image-custom fixture_meta_status=config-files
  for fixture_meta_policy in none empty failure; do
    collect_package_hints >"$work/package-hints"
    grep -Fx $'B\tpackage\t'"linux-image-$fixture_release:amd64"$'\t'"当前正在运行的内核，不能删除；系统里没有内核元包 $fixture_meta，当前软件源里也找不到它，请确认内核来源" "$work/package-hints"
    grep -Fx $'B\tpackage\tremoved-manual:i386\t当前软件源里已没有这个包（多为系统大版本升级后遗留的旧包），不需要可用 [7] 系统清理' "$work/package-hints"
    (
      # shellcheck disable=SC2317 # Called indirectly by collect_security_audit.
      audit_preload_apt_policies() { return 1; }
      collect_package_hints
    ) >"$work/per-package-hints"
    diff -u "$work/package-hints" "$work/per-package-hints"
  done

  fixture_release=6.12.118+deb13-amd64 fixture_meta=linux-image-amd64 fixture_meta_status=installed
  fixture_meta_policy=available
  collect_security_audit
  printf '%s\n' "${AUDIT_FINDINGS[@]}" | grep -Fx $'B\tpackage\t'"linux-image-$fixture_release:amd64"$'\t当前正在运行的内核，不能删除'
)

(
  eval "fixture_$(declare -f dpkg-query)"
  eval "fixture_$(declare -f apt-cache)"
  dpkg-query() {
    local IFS=' '
    printf '%s\n' "$*" >>"$work/dpkg-query-count"
    if [[ "$1" == -W && "$2" == '-f=${binary:Package}\t${db:Status-Status}\t${Version}\n' ]]; then
      printf 'pkg-%d\tinstalled\t1.0\n' {1..298}
      printf 'libmulti:amd64\tinstalled\t1.0\nlibmulti:i386\tinstalled\t2.0\nremoved\tconfig-files\t1.0\n'
      if [[ "$batch_failure" != none ]]; then printf 'extra-%d\tinstalled\t1.0\n' {301..502}; fi
    else
      fixture_dpkg-query "$@"
    fi
  }
  apt-cache() {
    local IFS=' '
    printf '%s\n' "${*:6}" >>"$work/apt-call-count"
    if (( $# == 8 )) && [[ "$7" == extra-501 && "$8" == extra-502 ]]; then
      case "$batch_failure" in
        exit) fixture_apt-cache "$@"; return 1 ;;
        unparseable) printf 'Unexpected policy output\n'; return 0 ;;
      esac
    fi
    if (( $# == 306 )); then
      fixture_apt-cache "$@" | awk '{print} /^  Version table:$/ {printf "%180s\n", ""}' | tee "$work/large-policy"
    else
      fixture_apt-cache "$@"
    fi
  }
  read() {
    # Bash may fall back to /tmp even when TMPDIR is unavailable.
    if [[ "${FUNCNAME[1]:-}" == audit_preload_apt_policies && ! -e "$work/batch-policy-input" ]]; then
      command readlink "/proc/$BASHPID/fd/0" >"$work/batch-policy-input"
    fi
    builtin read -r "$@"
  }
  readlink() {
    if [[ "$2" == "$root/proc/324/exe" ]]; then echo /usr/lib/libmulti-fixture; else command readlink "$@"; fi
  }
  ss() {
    printf 'tcp LISTEN 0 128 0.0.0.0:9999 0.0.0.0:* users:(("fixture",pid=321,fd=3))\n'
    printf 'tcp LISTEN 0 128 0.0.0.0:9998 0.0.0.0:* users:(("fixture",pid=321,fd=4))\n'
    printf 'tcp LISTEN 0 128 0.0.0.0:9997 0.0.0.0:* users:(("fixture",pid=324,fd=5))\n'
  }
  # The existing owner stub returns 'official', which is absent from this installed list.
  : >"$work/apt-call-count"
  : >"$work/dpkg-query-count"
  batch_failure=none
  TMPDIR="$work/missing-audit-tmp" collect_security_audit 2>"$work/large-audit.err"
  (( $(wc -c <"$work/large-policy") > 65536 )) || fail 'batch policy fixture must exceed 64 KiB'
  if grep -Fq 'cannot create temp file' "$work/large-audit.err"; then fail 'large batch tried to create a temporary file'; fi
  [[ "$(<"$work/batch-policy-input")" == pipe:\[*\] ]] || fail 'large batch policy was not read from a pipe'
  apt_calls=$(wc -l <"$work/apt-call-count")
  version_queries=$(grep -c '^-W ' "$work/dpkg-query-count")
  [[ "$apt_calls" == 3 ]] || fail "300 packages plus a cache miss made $apt_calls apt-cache calls, expected 3"
  # One inventory, one cloud-init status check and one listener version lookup.
  [[ "$version_queries" == 3 ]] || fail "300 packages plus a cache miss made $version_queries dpkg-query -W calls, expected 3"
  grep -Fxq -- '-W -f=${Version} -- official' "$work/dpkg-query-count" || fail 'uncached owner version was not queried separately'
  grep -Fxq -- '-- official' "$work/apt-call-count" || fail 'uncached listener owner was not queried separately'
  if has_finding $'^B\tport\t'; then fail 'official owner found via fallback was reported'; fi
  [[ "${#AUDIT_FINDINGS[@]}" == 1 ]] || fail 'multiarch fixture produced unexpected findings'
  has_finding $'^B\tpackage\tlibmulti:i386\t' || fail 'native and foreign apt-cache headings were not kept distinct'
  expected_findings=$(printf '%s\n' "${AUDIT_FINDINGS[@]}")
  for batch_failure in exit unparseable; do
    : >"$work/apt-call-count"
    collect_security_audit
    [[ "$(printf '%s\n' "${AUDIT_FINDINGS[@]}")" == "$expected_findings" ]] || fail "changed findings after $batch_failure batch"
    grep -Fxq -- '-- pkg-1' "$work/apt-call-count" || fail "partial cache retained after $batch_failure batch"
  done
)

# --audit dispatch has no writes, even to lock/backup/DNS; compare content + metadata
# across the entire fixture, including hidden files and symlinks. Audit emits to stdout.
snapshot() { find "$root" -printf '%P %y %m %U %G %s %T@ %l\n'; find "$root" -type f -exec sha256sum {} +; }
(
  eval "fixture_$(declare -f dpkg-query)"
  eval "fixture_$(declare -f apt-cache)"
  dpkg-query() {
    if [[ "$1" == -W && "$2" == '-f=${binary:Package}\t${db:Status-Status}\t${Version}\n' ]]; then
      printf '%s\tinstalled\t1.0\n' sing-box external
    else
      fixture_dpkg-query "$@"
    fi
  }
  apt-cache() {
    if (( $# == 5 )); then fixture_apt-cache "$@"; return; fi
    check_audit_apt_cache_args "$@" || return 1
    shift 6
    local package
    for package; do
      if [[ "$package" == sing-box ]]; then
        printf 'sing-box:\n  Version table:\n *** 1.0 100\n        100 /var/lib/dpkg/status\n'
        if [[ -n "$installed_origin" ]]; then printf '       1001 %s * Packages\n' "$installed_origin"; fi
        printf '     1e0 500 (phased 50%%)\n        500 https://deb.sagernet.org/ * Packages\n'
      else
        fixture_apt-cache -o Dir::Cache::pkgcache= -o Dir::Cache::srcpkgcache= policy -- "$package"
      fi
    done
  }
  readlink() {
    if [[ "$2" == "$root/proc/322/exe" ]]; then echo /usr/bin/sing-box; else command readlink "$@"; fi
  }
  ss() {
    echo 'tcp LISTEN 0 128 0.0.0.0:8443 0.0.0.0:* users:(("sing-box",pid=322,fd=3))'
  }
  curl() { fail 'audit attempted a download'; }
  gpg() { fail 'audit invoked gpg'; }
  mktemp() { fail 'audit created a temporary file'; }
  source_path="$root/etc/apt/sources.list.d/sagernet.sources"
  key_path="$root/etc/apt/keyrings/sagernet.gpg"
  mkdir -p "${source_path%/*}" "${key_path%/*}"
  sagernet_repo_source >"$source_path"
  printf 'key fixture\n' >"$key_path"
  generic='本地缓存不能证明已安装版本来自 Debian 官方源'
  foreign='sing-box 来自 deb.sagernet.org，但源配置或密钥文件不是本工具写入的版本，请核实'
  package_finding() { has_finding $'^B\tpackage\t'"$1"$'\t'"$2"; }

  # Exercise an unmarked version too. An unrelated line terminates its source rows.
  apt_policy_fixture=$'        500 before-table\n  Version table:\n     1.0 1001 (phased 50%)\n       1001 https://deb.debian.org/debian trixie/main amd64 Packages\n        500 repo-one\n       -100 repo-two\n       unexpected text\n        100 after-unknown-line\n'
  [[ "$(audit_apt_version_sources 1.0 "$apt_policy_fixture")" == \
    $'       1001 https://deb.debian.org/debian trixie/main amd64 Packages\n        500 repo-one\n       -100 repo-two' ]]

  snapshot >"$work/sager-before"
  for installed_origin in 'https://deb.sagernet.org' 'https://deb.sagernet.org/'; do
    audit_singbox_sagernet_origin || fail 'seven-space SagerNet origin at priority 1001 was rejected'
    collect_security_audit
    if package_finding sing-box ''; then fail 'managed sing-box was reported'; fi
    if has_finding $'^B\tport\t322\t'; then fail 'managed sing-box port was reported'; fi
    package_finding external "$generic" || fail 'other third-party package was omitted'
  done
  snapshot >"$work/sager-after"
  cmp "$work/sager-before" "$work/sager-after"

  for installed_origin in '' 'https://deb.sagernet.org.example.invalid' 'https://deb.sagernet.org/other'; do
    collect_security_audit
    package_finding sing-box "$generic" || fail 'unverified installed origin did not get the ordinary warning'
    has_finding $'^B\tport\t322\t' || fail 'sing-box port with unverified origin was omitted'
  done

  installed_origin='https://deb.sagernet.org/'
  for extra_source in "$root/etc/apt/sources.list" "$root/etc/apt/sources.list.d/vendor.list" \
    "$root/etc/apt/sources.list.d/vendor.sources"; do
    printf 'deb https://DeB.SaGeRnEt.OrG/ stable main\n' >"$extra_source"
    collect_security_audit
    package_finding sing-box "$foreign" || fail "duplicate SagerNet reference was accepted: $extra_source"
    has_finding $'^B\tport\t322\t' || fail 'sing-box port with unmanaged repo was omitted'
    rm "$extra_source"
  done

  printf '\n' >>"$source_path"
  collect_security_audit
  package_finding sing-box "$foreign" || fail 'source with extra trailing newline was accepted'
  sagernet_repo_source >"$source_path"
  mv "$source_path" "$source_path.real"
  ln -s "$source_path.real" "$source_path"
  collect_security_audit
  package_finding sing-box "$foreign" || fail 'symlinked sources file was accepted'
  rm "$source_path"
  mv "$source_path.real" "$source_path"
  : >"$key_path"
  collect_security_audit
  package_finding sing-box "$foreign" || fail 'empty key was accepted'
  printf 'key fixture\n' >"$key_path"
  mv "$key_path" "$key_path.real"
  ln -s "$key_path.real" "$key_path"
  collect_security_audit
  package_finding sing-box "$foreign" || fail 'symlinked key was accepted'
)
(
  eval "fixture_$(declare -f dpkg-query)"
  eval "fixture_$(declare -f dpkg)"
  dpkg-query() {
    case "$2" in
      '-f=${binary:Package}\t${db:Status-Status}\t${Version}\n') printf 'smartdns\tinstalled\t%s\n' "$smartdns_version" ;;
      '-f=${db:Status-Status}\t${Version}') printf '%s\t%s' "$smartdns_status" "$smartdns_version" ;;
      *) fixture_dpkg-query "$@" ;;
    esac
  }
  dpkg() {
    if [[ "$1" == --verify && "$2" == smartdns ]]; then
      printf '%s' "$smartdns_verification"
      return "$smartdns_verify_rc"
    fi
    fixture_dpkg "$@"
  }
  # shellcheck disable=SC2317 # Called by the sourced audit.
  readlink() {
    if [[ "$2" == "$root/proc/323/exe" ]]; then echo /usr/local/lib/smartdns/smartdns; else command readlink "$@"; fi
  }
  # shellcheck disable=SC2317 # Called by the sourced audit.
  ss() {
    local IFS=' ' peer='0.0.0.0:*'
    [[ "$*" == '-H -lntup' ]] || fail "unexpected ss arguments: $*"
    if [[ "$smartdns_address" == '['* ]]; then peer='[::]:*'; fi
    printf 'udp   UNCONN 0      0      %-17s %-12s users:(("smartdns",pid=323,fd=3))\n' "$smartdns_address" "$peer"
    printf 'tcp   LISTEN 0      128    %-17s %-12s users:(("smartdns",pid=323,fd=4))\n' "$smartdns_address" "$peer"
  }
  pin="$root$SMARTDNS_APT_PIN"
  mkdir -p "${pin%/*}"
  touch "$pin"
  smartdns_status=installed smartdns_version=$SMARTDNS_DEB_VERSION smartdns_verify_rc=0
  smartdns_address=127.0.0.1:53
  smartdns_verification=$'??5?????? c /etc/smartdns/smartdns.conf\n??5?????? c /etc/default/smartdns'
  collect_security_audit
  [[ ${#AUDIT_FINDINGS[@]} == 0 ]] || fail 'managed IPv4 loopback SmartDNS was reported'
  smartdns_address='[::1]:53'
  collect_security_audit
  [[ ${#AUDIT_FINDINGS[@]} == 0 ]] || fail 'managed IPv6 loopback SmartDNS was reported'

  for smartdns_address in 0.0.0.0:53 '[::]:53' 127.0.0.1:5353; do
    collect_security_audit
    [[ ${#AUDIT_FINDINGS[@]} == 2 ]] || fail "unexpected findings for SmartDNS on $smartdns_address"
    has_finding $'^B\tport\t323\tudp[[:space:]]+UNCONN' || fail "missing UDP finding for SmartDNS on $smartdns_address"
    has_finding $'^B\tport\t323\ttcp[[:space:]]+LISTEN' || fail "missing TCP finding for SmartDNS on $smartdns_address"
    printf '%s\n' "${AUDIT_FINDINGS[@]}" | grep -Fq '程序=/usr/local/lib/smartdns/smartdns；来源=smartdns' ||
      fail 'SmartDNS executable or package was not reported'
  done
  smartdns_address=127.0.0.1:53

  for problem in version status missing-pin symlink-pin binary verify-error; do
    (
      case "$problem" in
        version) smartdns_version=1.0 ;;
        status) smartdns_status='config-files' ;;
        missing-pin) rm "$pin" ;;
        symlink-pin) mv "$pin" "$pin.real"; ln -s "$pin.real" "$pin" ;;
        binary) smartdns_verification+=$'\n??5??????   /usr/local/lib/smartdns/smartdns' ;;
        verify-error) smartdns_verify_rc=1 ;;
      esac
      collect_security_audit
      has_finding $'^B\tpackage\tsmartdns\t本地缓存不能证明已安装版本来自 Debian 官方源' || fail "SmartDNS package warning missing for $problem"
      has_finding $'^B\tport\t323\t' || fail "SmartDNS port warning missing for $problem"
    )
    rm -f "$pin"
    touch "$pin"
  done
)
snapshot >"$work/before"
(
  preflight() { fail 'audit preflight wrote state'; }
  acquire_lock() { fail 'audit created lock'; }
  ensure_system_dns() { fail 'audit repaired DNS'; }
  install() { fail 'audit installed or created files'; }
  # root permission is checked by production main; run the dispatch in root CI below.
  if (( EUID == 0 )); then INSTALL_MODE=''; main --audit; else collect_security_audit; print_security_audit full; fi
) >"$work/audit-output"
snapshot >"$work/after"
cmp "$work/before" "$work/after"
[[ ! -e "$work/unexpected-apt-cache" ]] || fail 'audit called apt-cache without disabling both disk caches'

# [8] flow. Declining every action removes the unused backup directory.
# A cloud-init skip never stops the remaining items.
await_text() { local i; for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do grep -Fq -- "$2" "$1" 2>/dev/null && return 0; sleep 0.1; done; return 1; }
(
  collect_security_audit() { AUDIT_FINDINGS=(); audit_add B cloud-skip cloud-init 'reason'; }
  ask_yes_no() { fail 'prompt without actionable items'; }
  hardening_backup() { fail 'backup without actionable items'; }
  run_security_hardening >"$work/flow-none"
  [[ ! -e "$BACKUP_ROOT" ]] || fail 'backup root created without actions'
  grep -Fq '没有 A 级建议项' "$work/flow-none"
)
for reply in skip d m count; do
  (
    printf 'Testing key prompt: %s\n' "$reply"
    UI_WIDTH=256
    rm -f "$TRUSTED_KEYS_STATE"
    printf '%s\n%s\n' "$current" "$other" >"$file"
    chmod 600 "$file"
    if [[ "$reply" == count ]]; then printf 'restrict %s duplicate\n%s\n' "$other" "$last" >>"$file"; fi
    cp "$file" "$work/key-before"
    session_key=$current_fp
    key_choices='d = 删除，m = 标记为我的钥匙（以后体检不再列出），直接回车 = 跳过: '
    expected_question="这把公钥 $other_fp $other_comment（ED25519）：$key_choices"
    invalid='请输入 d 或 m，或直接回车跳过（Ctrl+C 退出）'
    replies=0
    : >"$work/tty"
    C_TTY_BOLD=$'\033[1m' C_TTY_YELLOW=$'\033[33m' C_TTY_RESET=$'\033[0m'
    # Use separate input and output files so read_tty can render and read normally.
    # shellcheck disable=SC2317
    read_tty() {
      local question=$expected_question input
      if [[ "$reply:$replies" == d:1 ]]; then grep -Fxq "$invalid" "$work/tty"; fi
      replies=$((replies + 1))
      if [[ "$reply:$replies" == count:2 ]]; then question="这把公钥 $last_fp last（ED25519）：$key_choices"; fi
      case "$reply:$replies" in
        skip:1|count:2) input='' ;;
        d:1) input=y ;;
        d:2|count:1) input=' d ' ;;
        m:1) input=$' \tM ' ;;
        *) fail 'extra key prompt' ;;
      esac
      printf '%s\n' "$input" >"$work/tty-input"
      render_read_tty "$@"
      [[ $(<"$work/tty") == "${C_TTY_BOLD}${C_TTY_YELLOW}${question}${C_TTY_RESET}" ]] || fail "unexpected prompt: $(<"$work/tty")"
      printf '%s\n' "$question"
    }
    output="$work/key-flow-$reply"
    run_security_hardening >"$output"
    grep -Fxq "$file：没有归属记录，请选择保留哪些；共 2 把" "$output"
    if grep -Eq '已了解上述风险|保留 .*？|确认删除|关闭 cloud-init 和 Guest Agent 后' "$output"; then fail 'unexpected notice or confirmation'; fi
    if [[ "$reply" == skip ]]; then
      [[ "$replies" == 1 ]] || fail 'expected one prompt'
      grep -Fq '已跳过，下次体检仍会列出。' "$output"
      cmp "$file" "$work/key-before"
      [[ -z "$BACKUP_DIR" && -z $(find "$BACKUP_ROOT" -mindepth 1 -print -quit) ]] || fail 'unused backup directory kept'
    elif [[ "$reply" == m ]]; then
      cmp "$file" "$work/key-before"
      grep -Fx "$expected_question" "$output"
      grep -F "已标记为你的钥匙，以后体检不再列出：$other_fp" "$output"
      grep -Fq "已把 $file 中的 $other_fp 标记为你的钥匙；恢复：从 $TRUSTED_KEYS_STATE 删掉这一行" "$BACKUP_DIR/actions.txt"
      diff -u <(printf '%s\t%s\n' "$file" "$current_fp" "$file" "$other_fp") "$TRUSTED_KEYS_STATE"
      grep -Fq "$other_fp" "$BACKUP_DIR/audit-before.txt"
      if grep -Fq "$other_fp" "$BACKUP_DIR/audit-after.txt"; then fail 'key reported after marking'; fi
    elif [[ "$reply" == count ]]; then
      [[ "$replies" == 2 && $(grep -Fxc "$expected_question" "$output") == 1 ]] || fail 'duplicate key prompted twice'
      diff -u <(printf '%s：没有归属记录，请选择保留哪些；共 %s 把\n' "$file" 3 "$file" 2) \
        <(grep -F "$file：没有归属记录，请选择保留哪些；共 " "$output")
      grep -F "$file：没有归属记录，请选择保留哪些；共 " "$output"
      diff -u <(printf '%s\n' "$current" "$last") "$file"
    else
      [[ "$replies" == 2 ]] || fail 'invalid input did not prompt again'
      [[ $(ssh_public_key_fingerprints "$file") == "$current_fp" ]] || fail 'confirmed key was not deleted'
      cmp "$BACKUP_DIR/files$file" "$work/key-before"
    fi
  )
  rm -rf -- "$BACKUP_ROOT"
done
rm -- "$file"

# Change the target after the real key audit but before the live count and d/m recheck.
check_changed_key_target() (
  local change=$1 choice=$2 expected output="$work/key-changed-$1-$2"
  local AUDIT_SESSION_KEY=$current_fp session_key=$current_fp
  local -a AUDIT_FINDINGS=()
  printf '%s\n%s\n' "$current" "$other" >"$file"
  collect_security_audit() {
    AUDIT_FINDINGS=()
    audit_keys
    [[ ${#AUDIT_FINDINGS[@]} == 1 ]] || fail 'expected one key before target change'
    case "$change" in
      empty) : >"$file" ;;
      removed) rm -- "$file" ;;
      symlink)
        mv "$file" "$output.original"
        ln -s "$output.original" "$file"
        # shellcheck disable=SC2317 # Called only if a path guard regresses.
        ssh_public_key_fingerprints() { touch "$output.read"; return 1; } ;;
    esac
  }
  # shellcheck disable=SC2317 # Called by run_security_hardening.
  read_tty() { printf -v "$2" '%s' "$choice"; }
  run_security_hardening >"$output" 2>&1
  grep -Fxq "$file：没有归属记录，请选择保留哪些；共 0 把" "$output"
  case "$change:$choice" in
    empty:d) expected='无法完整解析公钥，跳过。' ;;
    empty:m) expected='这把公钥已不在文件里，跳过。' ;;
    *) expected='公钥路径不安全，跳过。' ;;
  esac
  grep -Fq "$expected" "$output"
  grep -Fq '没有执行任何修改，已删除未使用的备份目录。' "$output"
  [[ ! -e "$output.read" && ! -e "$TRUSTED_KEYS_STATE" && -z "$BACKUP_DIR" ]]
  rm -f -- "$file"
  rmdir -- "$BACKUP_ROOT"
)
for change in empty removed symlink; do
  check_changed_key_target "$change" d
  check_changed_key_target "$change" m
done

(
  # shellcheck disable=SC2317 # Called by run_security_hardening.
  collect_security_audit() {
    AUDIT_FINDINGS=()
    audit_add A cloud cloud-init 'cloud fixture'
    audit_add A qga qemu-guest-agent 'qga fixture'
  }
  # shellcheck disable=SC2317 # Called by the real ask_yes_no.
  read_tty() { printf '%s\n' "$1"; printf -v "$2" n; }
  run_security_hardening >"$work/risk-flow"
  [[ -z "$BACKUP_DIR" && -z $(find "$BACKUP_ROOT" -mindepth 1 -print -quit) ]] || fail 'unused backup directory kept'
  diff -u <(printf '%s\n' 'cloud-init：cloud fixture' "$HARDENING_RISK_NOTICE" '关闭 cloud-init？ [y/n] ' \
    'qemu-guest-agent：qga fixture' '卸载 QEMU Guest Agent？ [y/n] ') \
    <(grep -Fx -e 'cloud-init：cloud fixture' -e "$HARDENING_RISK_NOTICE" -e '关闭 cloud-init？ [y/n] ' \
      -e 'qemu-guest-agent：qga fixture' -e '卸载 QEMU Guest Agent？ [y/n] ' "$work/risk-flow")
  grep -Fx -e 'cloud-init：cloud fixture' -e "$HARDENING_RISK_NOTICE" -e '关闭 cloud-init？ [y/n] ' "$work/risk-flow"
  rmdir -- "$BACKUP_ROOT"
)
(
  # shellcheck disable=SC2317 # Called by run_security_hardening.
  collect_security_audit() { AUDIT_FINDINGS=(); audit_add A agent fixture-agent x; }
  # shellcheck disable=SC2317 # Called by the real ask_yes_no.
  read_tty() { printf '%s\n' "$1"; printf -v "$2" n; }
  run_security_hardening >"$work/agent-only"
  grep -Fxq '卸载商家 agent 软件包 fixture-agent？ [y/n] ' "$work/agent-only"
  if grep -Fq "$HARDENING_RISK_NOTICE" "$work/agent-only"; then fail 'agent triggered risk notice'; fi
  [[ -z "$BACKUP_DIR" ]] || fail 'unused agent backup directory kept'
  rmdir -- "$BACKUP_ROOT"
)
# Real cloud-init detection (mocks from the audit fixture are still active, no other findings).
audit_mode=negative
rm -f "$CLOUD_DISABLED_FLAG"
echo '# cloud.cfg' >"$root/etc/cloud/cloud.cfg"
printf 'auto eth0\niface eth0 inet static\n    address 192.0.2.20/24\n    gateway 192.0.2.1\n' >"$root/etc/network/interfaces"
: >"$work/backups-trace"
hardening_backup() { printf '%s\n' "$1" >>"$work/backups-trace"; }
(
  ask_yes_no() { printf '%s\n' "$1" >>"$work/flow-asks"; return 0; }
  : >"$work/flow-asks"
  run_security_hardening >"$work/flow-cloud" 2>&1
)
[[ -f "$CLOUD_DISABLED_FLAG" ]] || fail 'cloud-init not disabled after confirmation'
grep -Fxq "$root/etc/cloud" "$work/backups-trace" || fail 'cloud-init disabled without a backup'
await_text "$work/flow-cloud" '加固报告' || fail 'no final report'
grep -Fq "$CLOUD_STATIC_HINT" "$work/flow-cloud" || fail 'static hint not shown'
grep -Fq "恢复：删除 $CLOUD_DISABLED_FLAG" "$work/flow-cloud" || fail 'restore instruction missing'
grep -Fq '关闭 cloud-init？' "$work/flow-asks"
backup_count=$(find "$BACKUP_ROOT" -mindepth 1 -maxdepth 1 -type d | wc -l)
[[ "$backup_count" == 1 ]] || fail "expected one backup directory, got $backup_count"
backup_dir=$(find "$BACKUP_ROOT" -mindepth 1 -maxdepth 1 -type d)
[[ -s "$backup_dir/audit-before.txt" && -s "$backup_dir/audit-after.txt" ]] || fail 'audit reports missing'
if grep -Fq 'A	cloud' "$backup_dir/audit-after.txt"; then fail 'processed item still listed'; fi
# actions.txt is written after the loop from the executed actions, "- " per line, mode 600; the
# same lines appear in the final report (the loop output itself is no longer piped through tee).
[[ -f "$backup_dir/actions.txt" ]] || fail 'actions.txt missing after an executed action'
[[ "$(stat -c %a "$backup_dir/actions.txt")" == 600 ]] || fail 'actions.txt is not mode 600'
[[ "$(cat "$backup_dir/actions.txt")" == "- 已关闭 cloud-init（创建 /etc/cloud/cloud-init.disabled）；恢复：删除这个文件即可重新启用" ]] || fail 'actions.txt content differs from HARDENING_ACTIONS'
grep -Fxq "  $(cat "$backup_dir/actions.txt")" "$work/flow-cloud" || fail 'actions.txt line missing from the final report'
# Second run: the processed item is gone, no prompt, no second backup directory.
(
  ask_yes_no() { fail 'prompt on a clean second run'; }
  run_security_hardening >"$work/flow-second" 2>&1
)
grep -Fq '没有 A 级建议项' "$work/flow-second"
[[ $(find "$BACKUP_ROOT" -mindepth 1 -maxdepth 1 -type d | wc -l) == 1 ]] || fail 'second run created a backup'
# Network proof lost between the audit and the action: skip only cloud-init, still run the rest.
rm -f "$CLOUD_DISABLED_FLAG"
rm -rf "$BACKUP_ROOT"
printf 'auto eth0\niface eth0 inet dhcp\n' >"$root/etc/network/interfaces"
eval "real_$(declare -f collect_security_audit)"
(
  collect_security_audit() { real_collect_security_audit; audit_add A mail exim4 'x'; }
  ask_yes_no() {
    if [[ "$1" == '关闭 cloud-init？' ]]; then printf 'auto lo\niface lo inet loopback\n' >"$root/etc/network/interfaces"; fi
    return 0
  }
  hardening_purge_exim4() { echo mail-ran >>"$work/flow-mail"; HARDENING_MAIL_PURGED=true; }
  : >"$work/flow-mail"
  run_security_hardening >"$work/flow-skip" 2>&1
)
[[ ! -e "$CLOUD_DISABLED_FLAG" ]] || fail 'cloud-init disabled although network proof was lost'
await_text "$work/flow-skip" '加固报告' || fail 'no final report after skip'
grep -Fq '跳过 cloud-init' "$work/flow-skip" || fail 'skip not reported'
grep -Fxq mail-ran "$work/flow-mail" || fail 'cloud-init skip stopped the remaining items'
grep -Fq '已 purge exim4' "$work/flow-skip" || fail 'executed mail purge not in the report'
# A declined / failed purge is not reported as done and leaves no backup directory behind.
rm -rf "$BACKUP_ROOT"
(
  collect_security_audit() { AUDIT_FINDINGS=(); audit_add A mail exim4 'x'; }
  ask_yes_no() { return 0; }
  hardening_purge_exim4() { echo mail-declined >>"$work/flow-mail"; return 0; }
  run_security_hardening >"$work/flow-nothing" 2>&1
)
await_text "$work/flow-nothing" '没有执行任何修改' || fail 'declined purge treated as an action'
if grep -Fq '已 purge exim4' "$work/flow-nothing"; then fail 'declined purge reported as done'; fi
[[ $(find "$BACKUP_ROOT" -mindepth 1 -maxdepth 1 2>/dev/null | wc -l) == 0 ]] || fail 'unused backup directory kept'
unset -f real_collect_security_audit
printf 'auto eth0\niface eth0 inet dhcp\n' >"$root/etc/network/interfaces"
unset -f hardening_backup
eval "$(sed -n '/^hardening_backup() {/,/^}/p' "$work/installer")"

# Exim purge: default N, independent collateral confirmation, fixed list, changes,
# unsafe simulations and failures. The real confirmation parser is used throughout.
for scenario in family multiarch collateral collateral-cancel cancel absent malformed simulation-failure resim-failure changed version-change only-extra ssh-package purge-failure verification-failure query-failure; do
  exim_dir="$work/exim-$scenario"
  mkdir -p "$exim_dir/backup"
  echo 0 >"$exim_dir/count"
  : >"$exim_dir/trace"
  set +e
  (
    set -Ee
    BACKUP_DIR="$exim_dir/backup"
    wait_for_package_manager() { :; }
    read_tty() {
      [[ "$1" == *'[y/n] '* ]] || fail 'Exim confirmation has a default'
      printf '%s\n' "$1" >>"$exim_dir/trace"
      # A cancelling user first presses Enter (asked again, no default), then answers n.
      if [[ "$scenario" == cancel || ( "$scenario" == collateral-cancel && "$1" == '额外确认：'* ) ]]; then
        if [[ "$(grep -Fxc -- "$1" "$exim_dir/trace")" == 1 ]]; then printf -v "$2" ''; else printf -v "$2" n; fi
      else printf -v "$2" y; fi
    }
    apt_get() {
      local IFS=' '
      local IFS=' ' calls
      [[ "$*" == '-s -o APT::Get::AutomaticRemove=false purge -- exim4*' ]] || fail 'Exim wildcard not passed literally to APT'
      calls=$(cat "$exim_dir/count"); calls=$((calls + 1)); echo "$calls" >"$exim_dir/count"
      echo simulate >>"$exim_dir/trace"
      [[ "$scenario" != simulation-failure ]] || return 100
      if [[ "$scenario" == resim-failure && "$calls" == 2 ]]; then return 100; fi
      case "$scenario" in
        absent) echo '0 upgraded, 0 newly installed, 0 to remove and 0 not upgraded.' ;;
        only-extra) printf '0 upgraded, 0 newly installed, 1 to remove and 0 not upgraded.\nPurg mail-consumer [1]\n' ;;
        malformed) printf '1 upgraded, 0 newly installed, 1 to remove and 0 not upgraded.\nInst unrelated [1]\nPurg exim4 [1]\n' ;;
        multiarch) printf '0 upgraded, 0 newly installed, 2 to remove and 0 not upgraded.\nPurg exim4:amd64 [1]\nPurg exim4-base:amd64 [1]\n' ;;
        collateral|collateral-cancel) printf '0 upgraded, 0 newly installed, 3 to remove and 0 not upgraded.\nPurg exim4 [1]\nPurg exim4-base [1]\nRemv mail-consumer [1]\n' ;;
        ssh-package) printf '0 upgraded, 0 newly installed, 2 to remove and 0 not upgraded.\nPurg exim4 [1]\nPurg openssh-server [1]\n' ;;
        changed)
          if (( calls == 2 )); then printf '0 upgraded, 0 newly installed, 3 to remove and 0 not upgraded.\nPurg exim4 [1]\nPurg exim4-base [1]\nPurg unexpected-package [1]\n'
          else printf '0 upgraded, 0 newly installed, 2 to remove and 0 not upgraded.\nPurg exim4 [1]\nPurg exim4-base [1]\n'; fi ;;
        *) printf '0 upgraded, 0 newly installed, 2 to remove and 0 not upgraded.\nPurg exim4 [1]\nPurg exim4-base [1]\n' ;;
      esac
    }
    dpkg-query() {
      local IFS=' '
      local IFS=' '
      if [[ "$*" == *'${db:Status-Status}'* ]]; then
        [[ -f "$exim_dir/purged" ]] || fail 'unexpected verification before purge'
        case "$scenario" in
          verification-failure) echo config-files ;;
          query-failure) return 2 ;;
          *) return 1 ;;
        esac
      elif [[ "$1" == -W ]]; then
        if [[ "$scenario" == version-change && $(cat "$exim_dir/count") == 2 ]]; then echo 'exim4 2'; else echo 'exim4 1'; fi
      elif [[ "$1" == -L ]]; then echo /etc/exim4/fixture.conf
      else fail 'unexpected Exim dpkg-query'; fi
    }
    hardening_backup() { [[ "$1" == /etc/exim4 ]]; echo backup >>"$exim_dir/trace"; touch "$exim_dir/config-backup"; }
    dpkg() {
      local IFS=' ' expected
      [[ "${*:1:3}" == '--no-force-depends,depends-version --purge --' ]] || fail 'unsafe Exim dpkg flags'
      expected=$'exim4\nexim4-base'
      case "$scenario" in multiarch) expected=$'exim4-base:amd64\nexim4:amd64';; collateral) expected+=$'\nmail-consumer';; esac
      [[ $(printf '%s\n' "${@:4}" | sort) == "$expected" ]] || fail 'unapproved Exim purge list'
      [[ -f "$exim_dir/config-backup" && -s "$BACKUP_DIR/exim4-purge-plan.txt" && -s "$BACKUP_DIR/exim4-purge-versions.txt" ]] || fail 'Exim purge preceded backups'
      echo purge >>"$exim_dir/trace"
      [[ "$scenario" != purge-failure ]] || return 1
      touch "$exim_dir/purged"
    }
    hardening_purge_exim4
  ) >"$exim_dir/output" 2>&1
  result=$?
  set -e
  case "$scenario" in
    malformed|simulation-failure|resim-failure|changed|version-change|only-extra|ssh-package|purge-failure|verification-failure|query-failure)
      (( result != 0 )) || fail "Exim $scenario accepted" ;;
    *) (( result == 0 )) || { cat "$exim_dir/output"; fail "Exim $scenario failed"; } ;;
  esac
  case "$scenario" in
    family|multiarch|collateral|purge-failure|verification-failure|query-failure) grep -Fxq purge "$exim_dir/trace" ;;
    *) if grep -Fxq purge "$exim_dir/trace"; then fail "Exim $scenario purged packages"; fi ;;
  esac
  case "$scenario" in
    collateral|collateral-cancel)
      grep -Fxq '  mail-consumer' "$exim_dir/output"
      grep -Fq '额外确认：也删除' "$exim_dir/trace" ;;
    *) if grep -Fq '额外确认：' "$exim_dir/trace"; then fail 'unexpected collateral confirmation'; fi ;;
  esac
  case "$scenario" in
    absent|malformed|simulation-failure|only-extra|ssh-package) ;;
    *) grep -Fq 'cron 任务的输出邮件将无法投递' "$exim_dir/output" ;;
  esac
done

# Boot checks enable only, preserve SSH, report UFW active and waiting config.
trace="$work/boot-trace" enabled_file="$work/enabled"
: >"$trace"; : >"$enabled_file"
mkdir -p "${CF_TIMER%/*}"
touch "$CF_TIMER"
make_mutable() { :; }
systemctl() {
  local IFS=' '
  printf '%s\n' "$*" >>"$trace"
  case "$1" in
    is-enabled)
      if [[ "$*" == *ssh.socket* ]]; then return 1; fi
      # shellcheck disable=SC2317 # Reached through check_boot_services.
      if [[ "${mask_timers:-false}" == true ]]; then
        case "$2" in
          apt-daily.timer) echo masked; return 1 ;;
          apt-daily-upgrade.timer) echo masked-runtime; return 1 ;;
        esac
      fi
      if grep -Fxq "${@: -1}" "$enabled_file"; then [[ "$*" == *--quiet* ]] || echo enabled
      else [[ "$*" == *--quiet* ]] || echo disabled; return 1; fi ;;
    enable)
      [[ "$2" != sing-box.service ]] || grep -Fxq 'ConditionPathExistsGlob=/etc/sing-box/*.json' "$SINGBOX_DROPIN" || fail 'enable before gate'
      printf '%s\n' "${@:2}" >>"$enabled_file" ;;
    is-active) echo inactive; return 3 ;;
    daemon-reload) : ;;
    *) fail "unexpected systemctl $*" ;;
  esac
}
ufw() { echo 'Status: active'; }
PRESERVE_SSH=false
check_boot_services
for unit in ssh.service ufw.service smartdns.service fail2ban.service chrony.service cron.service vnstat.service sing-box.service vps-init-cloudflare-8443.timer apt-daily.timer apt-daily-upgrade.timer; do
  grep -Fxq "$unit" "$enabled_file" || fail "missing boot enable $unit"
done
grep -Fq '已启用，等待配置' <<<"$BOOT_REPORT"
grep -Fq 'Status: active' <<<"$BOOT_REPORT"
if grep -Eq '^(start|restart|enable --now)' "$trace"; then fail 'boot check started service'; fi
: >"$trace"; : >"$enabled_file"
PRESERVE_SSH=true
check_boot_services
if grep -Eq '^enable (ssh|ufw|fail2ban)\.service' "$trace"; then fail 'preserve mode changed boot access'; fi
grep -Fq '保留 SSH：只报告' <<<"$BOOT_REPORT"
# R7: apt-daily timers are always checked (even when automatic security updates are off),
# and an inactive UFW is flagged but never enabled here.
: >"$trace"; : >"$enabled_file"
PRESERVE_SSH=false AUTO_SECURITY=false
ufw() { echo 'Status: inactive'; }
check_boot_services
grep -Fxq apt-daily.timer "$enabled_file" || fail 'apt-daily.timer skipped when security updates are off'
grep -Fxq apt-daily-upgrade.timer "$enabled_file" || fail 'apt-daily-upgrade.timer skipped when security updates are off'
grep -Fq 'ufw 状态不是 active' <<<"$BOOT_REPORT" || fail 'inactive UFW not flagged'
if grep -Eq '^(start|restart|enable --now)|ufw enable' "$trace"; then fail 'inactive UFW was started'; fi
PRESERVE_SSH=true
check_boot_services
if grep -Fq 'ufw 状态不是 active' <<<"$BOOT_REPORT"; then fail 'preserve mode flagged UFW as a failure'; fi
(
  : >"$trace"
  mask_timers=true
  BACKUP_DIR="$work/backup"
  : >"$BACKUP_DIR/boot-before.tsv"
  check_boot_services
  if grep -q '^apt-daily' "$BACKUP_DIR/boot-before.tsv"; then fail 'recorded opted-out masked timers'; fi
  if grep -Eq '^enable apt-daily(-upgrade)?\.timer$' "$trace"; then fail 'tried to enable opted-out masked timers'; fi
  grep -Fxq 'apt-daily.timer: masked / inactive 已被屏蔽（未选自动安全更新，保留现状）' <<<"$BOOT_REPORT"
  grep -Fxq 'apt-daily-upgrade.timer: masked-runtime / inactive 已被屏蔽（未选自动安全更新，保留现状）' <<<"$BOOT_REPORT"

  AUTO_SECURITY=true
  : >"$trace"
  check_boot_services
  for unit in apt-daily.timer apt-daily-upgrade.timer; do
    grep -Fxq "enable $unit" "$trace"
    grep -Fq '未获得持久自启状态' <<<"$(grep -F "$unit:" <<<"$BOOT_REPORT")"
  done
  if grep -Fq '已被屏蔽（未选自动安全更新' <<<"$BOOT_REPORT"; then fail 'selected timers treated as opted out'; fi
)
PRESERVE_SSH=false AUTO_SECURITY=true
ufw() { echo 'Status: active'; }

# Fresh sing-box install state restoration sets the gate before enable, never starts.
: >"$trace"; : >"$enabled_file"
SINGBOX_WAS_INSTALLED=false
systemctl_base=$(declare -f systemctl)
eval "${systemctl_base/systemctl ()/boot_systemctl ()}"
systemctl() { local IFS=' '; if [[ "$1" == stop ]]; then echo "$*" >>"$trace"; else boot_systemctl "$@"; fi; }
restore_singbox_state
grep -Fxq 'enable sing-box.service' "$trace"
if grep -Eq '^(start|restart)' "$trace"; then fail 'sing-box was started'; fi
[[ ! -e "$SINGBOX_CONFIG" ]] || fail 'business config written'
echo 'PASS: hardening menu, security updates, A/B/C, key guards, network, boot and read-only audit'
