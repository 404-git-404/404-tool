#!/usr/bin/env bash
# shellcheck disable=SC2016 # Code strings expand in the isolated Bash fixture.
# shellcheck disable=SC2329,SC2034 # Installer functions invoke these test doubles.
set -Eeuo pipefail
# shellcheck source=tests/process-helper.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/process-helper.sh"

REPO_ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
TEST_TMP=$(mktemp -d)
trap 'rm -rf -- "$TEST_TMP"' EXIT
export TEST_AUTHORIZED_KEYS="$TEST_TMP/root/.ssh/authorized_keys"
# shellcheck disable=SC2016 # Expand the test path when sourcing the fixture.
sed 's|^readonly AUTHORIZED_KEYS=.*|readonly AUTHORIZED_KEYS="$TEST_AUTHORIZED_KEYS"|' \
  "$REPO_ROOT/debian-init.sh" >"$TEST_TMP/installer.sh"
# shellcheck disable=SC1091
source "$TEST_TMP/installer.sh"
trap - ERR HUP INT TERM
trap 'rm -rf -- "$TEST_TMP"' EXIT

fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }

for type in ed25519 rsa ecdsa; do
  ssh-keygen -q -t "$type" -N '' -C fixture -f "$TEST_TMP/$type"
done
key=$(cat "$TEST_TMP/ed25519.pub")
rsa=$(cat "$TEST_TMP/rsa.pub")
ecdsa=$(cat "$TEST_TMP/ecdsa.pub")
directory=${AUTHORIZED_KEYS%/*}
mkdir -p "$directory"
TMP_DIR="$TEST_TMP/staging"
BACKUP_DIR="$TEST_TMP/backup"
mkdir -p "$TMP_DIR" "$BACKUP_DIR"
fingerprint=$(ssh_public_key_fingerprints <<<"$key")
restricted='restrict,command="echo \"two words\"",from="192.0.2.0/24"'

# Use real ssh-keygen and filesystem reads/writes with portable metadata mocks.
install() {
  if [[ "$1" == -o ]]; then
    [[ "$2 $3 $4 $5 $6 $7 $8" == 'root -g root -m 0600 -T --' ]] || fail 'unexpected replacement mode'
    command install -m 0600 -T -- "$9" "${10}"
    return
  fi
  [[ "$1" == -d ]] || fail 'unexpected install invocation'
  shift
  while [[ "$1" == -o || "$1" == -g || "$1" == -m ]]; do shift 2; done
  mkdir -p -- "$@"
}
chown() { :; }
stat() {
  if [[ "$2" == '%u:%g %a' ]]; then printf '0:0 700\n'; else printf '0 %s\n' "${test_mode:-700}"; fi
}
audit_session_key() { [[ -n "${session_key:-}" ]] && printf '%s\n' "$session_key"; }
make_mutable() { :; }
read_tty() {
  [[ "$prompt_index" -lt ${#replies[@]} ]] || fail "unexpected prompt: $1"
  printf '%s\n' "$1" >>"$TEST_TMP/prompts"
  printf -v "$2" '%s' "${replies[prompt_index]}"
  prompt_index=$((prompt_index + 1))
}

for scenario in reuse-many reuse-one decline first empty comments corrupt duplicate pasted pubkey file unsafe; do
  (
    INSTALL_MODE=quick
    prompt_index=0
    : >"$TEST_TMP/prompts"
    rm -f -- "$AUTHORIZED_KEYS" "$BACKUP_DIR/ssh/authorized_keys"
    case "$scenario" in
      reuse-many)
        INSTALL_MODE=custom
        printf '  # comment\n\n%s\n%s %s\n%s\nnot-a-real-option %s\nssh-rsa !!!\n' \
          "$key" "$restricted" "$rsa" "$ecdsa" "$key" >"$AUTHORIZED_KEYS"
        replies=('' '') ;;
      reuse-one|unsafe) printf '%s\n' "$key" >"$AUTHORIZED_KEYS"; replies=('' '');;
      decline) printf '%s' "$key" >"$AUTHORIZED_KEYS"; replies=('' n "$rsa") ;;
      first) replies=('' 'invalid' "$key") ;;
      empty) : >"$AUTHORIZED_KEYS"; replies=('' "$key") ;;
      comments) printf '# only a comment\n\n' >"$AUTHORIZED_KEYS"; replies=('' "$key") ;;
      corrupt)
        printf 'ssh-ed25519 AAAA\nunknown-option %s\ncommand="unterminated %s\n' "$key" "$rsa" >"$AUTHORIZED_KEYS"
        replies=('' "$key") ;;
      duplicate) printf '%s %s\n' "$restricted" "$key" >"$AUTHORIZED_KEYS"; replies=("${key% fixture} different-comment") ;;
      pasted) printf '%s\n' "$key" >"$AUTHORIZED_KEYS"; replies=("$rsa") ;;
      pubkey) parse_args --pubkey "$key"; replies=() ;;
      file) printf '# comment\n%s\r\n' "$rsa" >"$TEST_TMP/input.pub"; parse_args --pubkey-file "$TEST_TMP/input.pub"; replies=() ;;
    esac
    if [[ -f "$AUTHORIZED_KEYS" ]]; then cp -- "$AUTHORIZED_KEYS" "$TEST_TMP/before"; fi
    if [[ "$scenario" == unsafe ]]; then
      test_mode=777
      expect_bash_failure '不能允许组或其他用户写入' 'collect_public_key'
      cmp "$TEST_TMP/before" "$AUTHORIZED_KEYS"
      exit 0
    fi
    collect_public_key >"$TEST_TMP/output"
    install_authorized_key
    [[ "$prompt_index" == "${#replies[@]}" ]] || fail "$scenario: prompts did not match"
    case "$scenario" in
      reuse-one|reuse-many)
        [[ "$REUSE_PUBLIC_KEY" == true && -z "$PUBLIC_KEY" ]]
        cmp "$TEST_TMP/before" "$AUTHORIZED_KEYS"
        [[ ! -e "$BACKUP_DIR/ssh/authorized_keys" ]]
        grep -Fq "[1] $fingerprint" "$TEST_TMP/output"
        if [[ "$scenario" == reuse-many ]]; then
          grep -Fq '现有公钥（共 3 把）' "$TEST_TMP/output"
          [[ "$(grep -c 'SHA256:' "$TEST_TMP/output")" == 3 ]]
        else
          grep -Fq '现有公钥（共 1 把）' "$TEST_TMP/output"
          (
            prompt_index=0
            # Reach the actual quick-install dispatch and stop after the key step.
            preflight() { :; }
            ensure_system_dns() { :; }
            acquire_lock() { :; }
            install_early_dependencies() { :; }
            ensure_port_validation_dependency() { :; }
            confirm_ssh_listener_change() { :; }
            check_ssh_change_prerequisites() { :; }
            collect_swap_choice() {
              [[ "$REUSE_PUBLIC_KEY" == true && "$prompt_index" == 2 ]]
              exit 0
            }
            main --ssh-port 53651 --network-stack auto
          )
          cmp "$TEST_TMP/before" "$AUTHORIZED_KEYS"
        fi ;;
      duplicate) cmp "$TEST_TMP/before" "$AUTHORIZED_KEYS" ;;
      decline|pasted)
        cmp "$TEST_TMP/before" "$BACKUP_DIR/ssh/authorized_keys"
        grep -Fxq "$key" "$AUTHORIZED_KEYS"
        grep -Fxq "$rsa" "$AUTHORIZED_KEYS" ;;
      file) grep -Fxq "$rsa" "$AUTHORIZED_KEYS" ;;
      *) grep -Fxq "$key" "$AUTHORIZED_KEYS" ;;
    esac
  )
done

# Number distinct fingerprints in file order. A duplicate can carry different
# options and comments. The last retained line deliberately has no newline.
ssh-keygen -q -t ed25519 -N '' -C limited -f "$TEST_TMP/limited"
limited=$(cat "$TEST_TMP/limited.pub")
fp_b=$(ssh_public_key_fingerprints <<<"$rsa")
fp_c=$(ssh_public_key_fingerprints <<<"$ecdsa")
fp_d=$(ssh_public_key_fingerprints <<<"$limited")
printf '%s\n# keep\r\n\ninvalid\0line\nfrom="10.0.0.1" %s' "$key" "$limited" >"$TEST_TMP/kept"
printf '%s\n%s\n# keep\r\n%s\n\n%s\ninvalid\0line\nfrom="10.0.0.1" %s' \
  "$key" "$rsa" "${ecdsa% fixture}" "${rsa% fixture} duplicate" "$limited" >"$TEST_TMP/all"
for scenario in keep delete unknown restricted invalid-session dss mixed; do
  (
    UI_WIDTH=160
    prompt_index=0
    : >"$TEST_TMP/prompts"
    cp "$TEST_TMP/all" "$AUTHORIZED_KEYS"
    session_key=$fingerprint
    case "$scenario" in
      keep) replies=('' '  ') ;;
      delete) replies=('' 1 0 5 '2 02' '2 2' x 00002 '2 3') ;;
      unknown) session_key=''; replies=('' 2 '') ;;
      restricted) session_key=$fp_d; replies=('' 2 '') ;;
      invalid-session) session_key="$fingerprint extra"; replies=('' 2 '') ;;
      dss)
        # Exercise the real loginability check even on OpenSSH builds without DSA.
        # shellcheck disable=SC2317
        reinstall_key_type() { printf '%s\n' ssh-dss; }
        replies=('' 2 '') ;;
      mixed)
        printf 'restrict %s\n%s tab\tcomment\n%s\n' "$key" "${rsa% fixture}" "$key" >"$AUTHORIZED_KEYS"
        replies=('' $' \t0002\t ') ;;
    esac
    cp "$AUTHORIZED_KEYS" "$TEST_TMP/before"
    collect_public_key >"$TEST_TMP/box" 2>"$TEST_TMP/warnings"
    [[ "$prompt_index" == "${#replies[@]}" && "$REUSE_PUBLIC_KEY" == true ]]
    cmp "$TEST_TMP/before" "$AUTHORIZED_KEYS"
    print_initialization_summary >"$TEST_TMP/summary"
    case "$scenario" in
      delete)
        grep -Fq '现有公钥（共 4 把）' "$TEST_TMP/box"
        diff -u <(printf '%s\n' "[1] $fingerprint fixture（ED25519）（当前会话，不能删）" \
          "[2] $fp_b fixture（RSA）" "[3] $fp_c 无注释（ECDSA）" "[4] $fp_d limited（ED25519）（带限制选项）") \
          <(sed -n 's/^.*\(\[[0-9]\] SHA256:.*）\).*$/\1/p' "$TEST_TMP/box")
        grep -Fq '第 1 把是当前会话使用的钥匙，不能删。' "$TEST_TMP/warnings"
        [[ $(grep -Fc '请输入 1～4 之间的编号' "$TEST_TMP/warnings") == 6 ]]
        grep -Fq '将删除 2 把公钥，保留 2 把（最后确认后执行）' "$TEST_TMP/box"
        grep -Fq '公钥：复用已有公钥，删除 2 把（确认后执行）' "$TEST_TMP/summary"
        [[ $(grep -Fc '  删除：' "$TEST_TMP/summary") == 2 ]]
        grep -Fq "  删除：$fp_b fixture（RSA）" "$TEST_TMP/summary"
        grep -Fq "  删除：$fp_c 无注释（ECDSA）" "$TEST_TMP/summary"
        [[ "$REUSED_KEY_FINGERPRINTS" == "$(printf '%s\n' "$fingerprint" "$fp_d" | sort -u)" ]]
        printf '\n# changed\n' >>"$AUTHORIZED_KEYS"
        cp "$AUTHORIZED_KEYS" "$TEST_TMP/changed"
        expect_bash_failure '已确认复用的 SSH 公钥发生变化' 'install_authorized_key'
        cmp "$TEST_TMP/changed" "$AUTHORIZED_KEYS"
        cp "$TEST_TMP/all" "$AUTHORIZED_KEYS"
        expect_bash_failure '当前 SSH 会话发生变化' 'session_key=$fp_b; install_authorized_key'
        cmp "$TEST_TMP/all" "$AUTHORIZED_KEYS"
        key_tmp="$directory/.authorized_keys.404-tool.tmp"
        expect_bash_failure '替换 authorized_keys 失败' 'mv() { [[ -f "$key_tmp" ]] || fail "missing stage"; return 1; }; install_authorized_key'
        [[ ! -e "$key_tmp" ]] || fail 'temporary key file left after failed rename'
        cmp "$TEST_TMP/all" "$AUTHORIZED_KEYS"
        expect_bash_failure '后续步骤失败' 'install_authorized_key; touch "$key_tmp"; die "后续步骤失败"'
        [[ ! -e "$key_tmp" ]] || fail 'temporary key file left after rollback'
        cmp "$TEST_TMP/all" "$AUTHORIZED_KEYS"
        grep -F -e '现有公钥' -e 'SHA256:' "$TEST_TMP/box"
        grep -Fx '回车 = 全部保留；输入编号 = 删掉这几把（空格分隔）；输入 n = 改为粘贴新公钥: ' "$TEST_TMP/prompts" | tail -1
        grep -F '删除：' "$TEST_TMP/summary"
        install_authorized_key >"$TEST_TMP/installed"
        grep -F "已删除 2 把公钥：$fp_b $fp_c；保留 2 把" "$TEST_TMP/installed"
        cmp "$TEST_TMP/all" "$BACKUP_DIR/ssh/authorized_keys"
        cmp "$TEST_TMP/kept" "$AUTHORIZED_KEYS" ;;
      mixed)
        grep -Fq "[1] $fingerprint fixture（ED25519）（带限制选项）（当前会话，不能删）" "$TEST_TMP/box"
        grep -Fq "[2] $fp_b tab comment（RSA）" "$TEST_TMP/box"
        grep -Fq "  删除：$fp_b tab comment（RSA）" "$TEST_TMP/summary"
        if grep -Fq $'\t' "$TEST_TMP/box" "$TEST_TMP/summary"; then fail 'tab in displayed key comment'; fi
        while IFS= read -r row; do
          [[ $(ui_display_width "$row") == "$UI_WIDTH" ]] || fail "misaligned key row: $row"
        done < <(grep -F 'SHA256:' "$TEST_TMP/box")
        [[ "$DELETE_KEY_FINGERPRINTS" == "$fp_b" ]] ;;
      *)
        if [[ "$scenario" != keep ]]; then
          grep -Fq '无法确定当前会话使用的钥匙：不能删除公钥' "$TEST_TMP/box"
          grep -Fq '无法确定当前会话使用的钥匙，不能删除' "$TEST_TMP/warnings"
          grep -Fxq '回车 = 全部保留；输入 n = 改为粘贴新公钥: ' "$TEST_TMP/prompts"
          if grep -Fq '（当前会话，不能删）' "$TEST_TMP/box"; then fail 'unexpected session mark'; fi
        fi
        grep -Fq '公钥：复用已确认的公钥' "$TEST_TMP/summary"
        [[ -z "$DELETE_KEY_FINGERPRINTS" && "$REUSED_KEY_FINGERPRINTS" == "$(ssh_public_key_fingerprints "$AUTHORIZED_KEYS")" ]]
        install_authorized_key
        cmp "$TEST_TMP/before" "$AUTHORIZED_KEYS" ;;
    esac
  )
done

for scenario in single-keep single-paste multi-paste; do
  (
    UI_WIDTH=120
    prompt_index=0
    : >"$TEST_TMP/prompts"
    session_key=$fingerprint
    printf '%s\n' "$key" >"$AUTHORIZED_KEYS"
    if [[ "$scenario" == multi-paste ]]; then printf '%s\n' "$ecdsa" >>"$AUTHORIZED_KEYS"; fi
    cp "$AUTHORIZED_KEYS" "$TEST_TMP/before"
    if [[ "$scenario" == single-keep ]]; then replies=('' 1 ''); else replies=('' n "$rsa"); fi
    collect_public_key >"$TEST_TMP/box" 2>"$TEST_TMP/warnings"
    [[ "$prompt_index" == "${#replies[@]}" && -z "$DELETE_KEY_FINGERPRINTS" ]]
    cmp "$TEST_TMP/before" "$AUTHORIZED_KEYS"
    grep -Fq "[1] $fingerprint fixture（ED25519）（当前会话，不能删）" "$TEST_TMP/box"
    if [[ "$scenario" == multi-paste ]]; then
      grep -Fq '输入编号 = 删掉这几把' "$TEST_TMP/prompts"
    else
      grep -Fxq '回车 = 保留；输入 n = 改为粘贴新公钥: ' "$TEST_TMP/prompts"
    fi
    if [[ "$scenario" == single-keep ]]; then
      [[ "$REUSE_PUBLIC_KEY" == true && "$REUSED_KEY_FINGERPRINTS" == "$fingerprint" ]]
      [[ $(grep -Fxc '回车 = 保留；输入 n = 改为粘贴新公钥: ' "$TEST_TMP/prompts") == 2 ]]
      cat "$TEST_TMP/box"
      sed -n '2p' "$TEST_TMP/prompts"
      grep -F '只有当前会话这一把，不能删；回车 = 保留，输入 n = 改为粘贴新公钥。' "$TEST_TMP/warnings"
      sed -n '3p' "$TEST_TMP/prompts"
      install_authorized_key
      cmp "$TEST_TMP/before" "$AUTHORIZED_KEYS"
    else
      grep -Fxq '请输入新的 SSH 公钥: ' "$TEST_TMP/prompts"
      [[ "$REUSE_PUBLIC_KEY" == false && "$PUBLIC_KEY" == "$rsa" ]]
    fi
  )
done

for arg in --pubkey --pubkey-file; do
  expect_bash_failure '需要非空' 'parse_args "$arg"'
  expect_bash_failure '需要非空' 'parse_args "$arg" ""'
done
printf '%s\n' "$key" >"$AUTHORIZED_KEYS"
printf '# empty\n' >"$TEST_TMP/empty.pub"
printf 'not a key\n' >"$TEST_TMP/invalid.pub"
for value in ' ' invalid $'invalid\nsecond line'; do
  expect_bash_failure '显式提供的 SSH 公钥为空或无效' 'parse_args --pubkey "$value"; collect_public_key'
done
for file in empty.pub invalid.pub nonexistent.pub; do
  reason='显式提供的 SSH 公钥为空或无效'
  if [[ "$file" == nonexistent.pub ]]; then reason='无法读取公钥文件'; fi
  expect_bash_failure "$reason" 'parse_args --pubkey-file "$TEST_TMP/$file"; collect_public_key'
done
if [[ "$(uname -s)" == Linux ]]; then
  mv "$AUTHORIZED_KEYS" "$TEST_TMP/symlink-target"
  ln -s "$TEST_TMP/symlink-target" "$AUTHORIZED_KEYS"
  expect_bash_failure '不能是符号链接' 'parse_args --pubkey "$key"; collect_public_key'
fi
echo 'PASS: SSH public key reuse, validation, append and CLI inputs'
