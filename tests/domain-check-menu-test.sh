#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2030,SC2031,SC2034,SC2317,SC2329 # Isolated subshell fixtures and mocks.

set -Eeuo pipefail

repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
work=$(mktemp -d)
server_pid=''

cleanup_test() {
  local rc=$?
  set +e
  if [[ -n "$server_pid" ]]; then
    kill "$server_pid" 2>/dev/null || true
    wait "$server_pid" 2>/dev/null || true
  fi
  rm -rf -- "$work"
  exit "$rc"
}
trap cleanup_test EXIT

fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }

# Prepare a testable copy of debian-init.sh whose /dev/tty redirects to a file in $work.
sed -e 's| >/dev/tty| >>/dev/tty|g' \
  -e "s|/dev/tty|$work/tty|g" \
  "$repo/debian-init.sh" >"$work/installer"

# Read SCRIPT_VERSION dynamically so the test stays valid across version bumps.
script_version=$(bash "$repo/debian-init.sh" --version)
script_version=${script_version#debian-init.sh }
[[ "$script_version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "unexpected --version output: $script_version"

arch=$(uname -m)
case "$arch" in
  x86_64) go_arch='amd64' ;;
  aarch64|arm64) go_arch='arm64' ;;
  *) fail "unsupported test arch: $arch" ;;
esac
asset="domain-check-linux-${go_arch}"

# Helper to build a mock domain-check executable that records its args, env, and stdin.
make_mock_bin() {
  local dest=$1 ver=$2 log_file=$3 exit_code=${4:-0}
  cat >"$dest" <<MOCK
#!/usr/bin/env bash
set -euo pipefail
if [[ "\${1:-}" == '--version' ]]; then
  printf 'domain-check Go %s (commit 0123456789abcdef, built 2026-08-14T00:00:00Z)\n' '$ver'
  exit 0
fi
if [[ "\${1:-}" == '--help' || "\${1:-}" == '-h' ]]; then
  printf 'Usage: domain-check [domains]\n'
  exit 0
fi
{
  printf 'ARGS:'
  printf ' [%s]' "\$@"
  printf '\n'
  printf 'ENV:C=%s R=%s\n' "\${DOMAIN_CHECK_CONCURRENCY:-}" "\${DOMAIN_CHECK_READY_CONCURRENCY:-}"
  if [[ "\${1:-}" == '--file' && "\${2:-}" == '-' ]]; then
    printf 'STDIN_BEGIN\n'
    cat
    printf 'STDIN_END\n'
  fi
} >>'$log_file'
rc=\${MOCK_DC_EXIT_CODE:-$exit_code}
printf 'MOCK_RESULT rc=%s\n' "\$rc"
exit "\$rc"
MOCK
  chmod 0755 "$dest"
}

# Build local HTTP server serving valid, tampered, missing-sum, duplicate-sum, and bad-version fixtures.
srv_root="$work/http"
mkdir -p "$srv_root/valid" "$srv_root/tampered" "$srv_root/missing-sum" "$srv_root/dup-sum" "$srv_root/bad-version"
valid_calls="$work/valid-bin.calls"
: >"$valid_calls"

make_mock_bin "$srv_root/valid/$asset" "v${script_version}" "$valid_calls" 0
valid_sha=$(sha256sum "$srv_root/valid/$asset" | awk '{print $1}')
printf '%s  %s\n%s  domain-check-linux-other\n' "$valid_sha" "$asset" "$valid_sha" >"$srv_root/valid/SHA256SUMS"

# Tampered binary: SHA256SUMS has valid hash, binary has extra byte.
cp "$srv_root/valid/$asset" "$srv_root/tampered/$asset"
printf '\n# tampered\n' >>"$srv_root/tampered/$asset"
cp "$srv_root/valid/SHA256SUMS" "$srv_root/tampered/SHA256SUMS"

# Missing SHA256SUMS line for this arch.
cp "$srv_root/valid/$asset" "$srv_root/missing-sum/$asset"
printf '%s  domain-check-linux-other\n' "$valid_sha" >"$srv_root/missing-sum/SHA256SUMS"

# Duplicate SHA256SUMS lines for this arch.
cp "$srv_root/valid/$asset" "$srv_root/dup-sum/$asset"
printf '%s  %s\n%s  %s\n' "$valid_sha" "$asset" "$valid_sha" "$asset" >"$srv_root/dup-sum/SHA256SUMS"

# Version mismatch binary (valid SHA-256, wrong --version).
make_mock_bin "$srv_root/bad-version/$asset" 'v0.0.1' "$valid_calls" 0
bad_ver_sha=$(sha256sum "$srv_root/bad-version/$asset" | awk '{print $1}')
printf '%s  %s\n' "$bad_ver_sha" "$asset" >"$srv_root/bad-version/SHA256SUMS"

port_file="$work/http.port"
python3 - "$srv_root" "$port_file" <<'PY' >/dev/null 2>&1 &
import functools, http.server, os, socketserver, sys
root, port_path = sys.argv[1], sys.argv[2]
handler = functools.partial(http.server.SimpleHTTPRequestHandler, directory=root)
class QuietServer(socketserver.TCPServer):
    allow_reuse_address = True
with QuietServer(("127.0.0.1", 0), handler) as httpd:
    with open(port_path + ".tmp", "w", encoding="utf-8") as f:
        f.write(str(httpd.server_address[1]))
    os.replace(port_path + ".tmp", port_path)
    httpd.serve_forever()
PY
server_pid=$!

for _ in {1..50}; do
  [[ -s "$port_file" ]] && break
  sleep 0.1
done
[[ -s "$port_file" ]] || fail 'local HTTP fixture server did not start'
srv_port=$(cat "$port_file")
srv_base="http://127.0.0.1:${srv_port}"

run_menu_scenario() {
  local name=$1 body=$2 rc=0
  : >"$work/tty"
  : >"$work/$name.prompts"
  : >"$work/$name.calls"
  (
    set -Eeuo pipefail
    # shellcheck disable=SC1091
    source "$work/installer"
    trap - EXIT ERR HUP INT TERM
    UI_WIDTH=72
    ui_init
    preflight() { echo 'unexpected preflight' >&2; exit 91; }
    acquire_lock() { echo 'unexpected lock' >&2; exit 92; }
    eval "$body"
  ) >"$work/$name.out" 2>"$work/$name.err" || rc=$?
  return "$rc"
}

# 1. Valid download + SHA256SUMS + --version check installs cleanly with mode 755 and cleans temp dirs.
test_bin="$work/install-ok/domain-check"
(
  # shellcheck disable=SC1091
  source "$work/installer"
  trap - EXIT ERR HUP INT TERM
  export DOMAIN_CHECK_BIN="$test_bin"
  export DOMAIN_CHECK_RELEASE_BASE="${srv_base}/valid"
  export TMPDIR="$work/tmp-ok"
  mkdir -p "$TMPDIR"
  dc_install_or_update
  [[ -x "$test_bin" && ! -L "$test_bin" ]] || fail 'installed binary missing or symlink'
  [[ "$(stat -c '%a' "$test_bin")" == '755' ]] || fail 'installed binary mode is not 755'
  if compgen -G "$TMPDIR/404-tool-dc.*" >/dev/null; then
    fail 'temp directory left behind after successful install'
  fi
) >"$work/inst-ok.out" 2>"$work/inst-ok.err" || { cat "$work/inst-ok.out" "$work/inst-ok.err" >&2; fail 'valid install failed'; }
grep -Fq "domain-check Go v${script_version} (" <<<"$("$test_bin" --version)" || fail 'installed binary --version mismatch'

# 2. Tampered binary, missing SHA256SUMS line, duplicate SHA256SUMS lines, version mismatch,
#    unsupported arch, non-loopback HTTP, and symlink target all fail with [WARN] and preserve old binary!
old_bin="$work/preserve/domain-check"
mkdir -p "$work/preserve"
make_mock_bin "$old_bin" 'v0.2.8' "$valid_calls" 0
cp "$old_bin" "$work/preserve/original.copy"

for bad_case in tampered missing-sum dup-sum bad-version; do
  (
    # shellcheck disable=SC1091
    source "$work/installer"
    trap - EXIT ERR HUP INT TERM
    export DOMAIN_CHECK_BIN="$old_bin"
    export DOMAIN_CHECK_RELEASE_BASE="${srv_base}/${bad_case}"
    export TMPDIR="$work/tmp-bad"
    mkdir -p "$TMPDIR"
    if dc_install_or_update; then
      fail "$bad_case unexpectedly succeeded"
    fi
    if compgen -G "$TMPDIR/404-tool-dc.*" >/dev/null; then
      fail "$bad_case left temp directory behind"
    fi
  ) >"$work/bad-${bad_case}.out" 2>"$work/bad-${bad_case}.err" || fail "failure check crashed on $bad_case"
  cmp "$old_bin" "$work/preserve/original.copy" || fail "$bad_case modified existing binary"
  grep -Fq '[WARN]' "$work/bad-${bad_case}.err" || fail "$bad_case did not emit [WARN]"
done

# Reject non-loopback HTTP, unsupported arch, and symlink target.
(
  # shellcheck disable=SC1091
  source "$work/installer"
  trap - EXIT ERR HUP INT TERM
  export DOMAIN_CHECK_BIN="$old_bin"
  export DOMAIN_CHECK_RELEASE_BASE='http://downloads.example.invalid/v0.2.9'
  if dc_install_or_update 2>"$work/non-https.err"; then fail 'non-loopback HTTP was accepted'; fi
  grep -Fq '[WARN]' "$work/non-https.err" || fail 'non-loopback HTTP missing [WARN]'

  export DOMAIN_CHECK_RELEASE_BASE="${srv_base}/valid"
  uname() { echo 'riscv64'; }
  if dc_install_or_update 2>"$work/bad-arch.err"; then fail 'unsupported arch was accepted'; fi
  grep -Fq '不支持的系统架构' "$work/bad-arch.err" || fail 'bad arch warning missing'
  unset -f uname

  ln -s "$old_bin" "$work/preserve/sym-bin"
  export DOMAIN_CHECK_BIN="$work/preserve/sym-bin"
  if dc_install_or_update 2>"$work/sym-bin.err"; then fail 'symlink target was accepted'; fi
  grep -Fq '符号链接' "$work/sym-bin.err" || fail 'symlink warning missing'
) || fail 'security guards in installer failed'
cmp "$old_bin" "$work/preserve/original.copy" || fail 'security guard checks modified existing binary'

# 3. Domain cleaning, deduplication, validDomain parity, and safe escaping/truncation of invalid tokens.
(
  # shellcheck disable=SC1091
  source "$work/installer"
  trap - EXIT ERR HUP INT TERM
  dc_parse_domains 'HTTPS://Alpha.Example/path/to/page?q=1#top, http://beta.example/foo，alpha.example gamma.example/delta.example / Beta.Example?x=2#y'
  expected=$'alpha.example\nbeta.example\ngamma.example\ndelta.example'
  actual=$(printf '%s\n' "${DC_PARSED_DOMAINS[@]}")
  [[ "$actual" == "$expected" ]] || fail "domain cleaning mismatch: got [$actual]"

  # Valid edge domains (matching Go validDomain).
  dc_valid_domain 'a.b' || fail 'validDomain rejected a.b'
  dc_valid_domain '123.example' || fail 'validDomain rejected 123.example'
  dc_valid_domain 'a-1.b-2.example' || fail 'validDomain rejected hyphenated labels'

  # Invalid domains (matching Go validDomain).
  long_label=$(printf 'a%.0s' {1..64})
  for bad_dom in '192.0.2.1' '.a.example' 'a.example.' 'a..example' '-a.example' 'a-.example' \
                 "${long_label}.example" 'localhost' 'bad_host.example' 'a.example:443' 'http://'; do
    if dc_parse_domains "$bad_dom"; then
      fail "dc_parse_domains accepted invalid domain: $bad_dom"
    fi
  done

  # Control characters and >80 char tokens are safely escaped and truncated.
  ctrl_tok=$'bad\033[31m\x07.example'
  if dc_parse_domains "$ctrl_tok"; then fail 'control-char token accepted'; fi
  if LC_ALL=C grep -q $'\033' <<<"$DC_PARSE_ERROR"; then fail 'raw ESC leaked in DC_PARSE_ERROR'; fi
  grep -Fq '\x1b[31m\x07' <<<"$DC_PARSE_ERROR" || fail "control chars not escaped: $DC_PARSE_ERROR"

  huge_tok="$(printf 'x%.0s' {1..120}).invalid"
  if dc_parse_domains "$huge_tok"; then fail 'overlong token accepted'; fi
  grep -Fq '...' <<<"$DC_PARSE_ERROR" || fail 'overlong invalid token not truncated'
) || fail 'domain cleaning/validation test failed'

# 4. Exit codes 0, 1, 2 never trigger outer ERR trap; stdin payload via --file - is exact.
err_trap_log="$work/err-trap.log"
: >"$err_trap_log"
(
  # shellcheck disable=SC1091
  source "$work/installer"
  trap - EXIT HUP INT TERM
  trap 'printf "ERR:%s\n" "$LINENO" >>"'"$err_trap_log"'"' ERR
  set -E
  export DOMAIN_CHECK_BIN="$test_bin"
  dc_parse_domains 'one.example/two.example'
  for code in 0 1 2; do
    MOCK_DC_EXIT_CODE=$code dc_exec_stdin_domains '' '' >"$work/rc-$code.out" 2>"$work/rc-$code.err"
  done
) || fail 'exit code handling subshell crashed'
[[ ! -s "$err_trap_log" ]] || fail "outer ERR trap fired: $(cat "$err_trap_log")"
grep -Fq '域名检测已完成' "$work/rc-0.out" || fail 'rc=0 completion log missing'
grep -Fq '部分域名未通过' "$work/rc-1.out" || fail 'rc=1 completion log missing'
grep -Fq '[WARN]' "$work/rc-2.err" || fail 'rc=2 warning missing'
grep -Fq 'ARGS: [--file] [-]' "$valid_calls" || fail 'did not invoke binary with --file -'
grep -Fq $'STDIN_BEGIN\none.example\ntwo.example\nSTDIN_END' "$valid_calls" || fail 'stdin payload mismatch'

# 5. [12] -> [1] auto-install when missing + domain cleaning + invalid re-ask + post-run direct domain continue
#    + empty re-ask + return to submenu + return to main + exit.
auto_bin="$work/dc"
: >"$valid_calls"
run_menu_scenario 'dc-quick-flow' '
  export DOMAIN_CHECK_BIN="'"$auto_bin"'"
  export DOMAIN_CHECK_RELEASE_BASE="'"${srv_base}/valid"'"
  replies=(
    "3"
    "" "9" "1"
    "" "bad_dom" "https://First.Example/p?a=1#b，second.example"
    "" "bad_again" "third.example/first.example"
    "2"
    "1"
    "0"
    "0"
    "0"
  )
  idx=0
  read_tty() {
    printf "%s\n" "$1" >>"$work/dc-quick-flow.prompts"
    (( idx < ${#replies[@]} )) || fail "exhausted replies at: $1"
    printf -v "$2" "%s" "${replies[idx]}"
    idx=$((idx + 1))
  }
  main
  [[ "$idx" == "${#replies[@]}" ]] || fail "unused replies: $idx/${#replies[@]}"
' || { cat "$work/dc-quick-flow.out" "$work/dc-quick-flow.err" >&2; fail 'dc-quick-flow failed'; }
[[ -x "$auto_bin" ]] || fail 'auto-install did not install binary'
grep -Fq '当前状态 : 未安装（开始检测时自动下载校验 v'"$script_version"'）' "$work/tty" || fail 'missing-state status line wrong'
grep -Fq '当前状态 : 已安装 v'"$script_version"'（'"$auto_bin"'）' "$work/tty" || fail 'installed-state status line wrong after return to submenu'
grep -Fq '请选择 [1-3] 或直接输入域名继续检测: ' "$work/dc-quick-flow.prompts" || fail 'quick post-run prompt missing'
[[ "$(grep -Fxc 'ARGS: [--file] [-]' "$valid_calls")" == 2 ]] || fail 'quick flow did not run initial + direct-continue checks'
grep -Fq $'STDIN_BEGIN\nthird.example\nfirst.example\nSTDIN_END' "$valid_calls" || fail 'post-run direct domain continue did not run new domains'

# 6. Outdated binary update prompt: strict y/n, n keeps old binary, y with failed update warns and keeps old binary.
outdated_bin="$work/outdated/domain-check"
mkdir -p "$work/outdated"
outdated_calls="$work/outdated.calls"
: >"$outdated_calls"
make_mock_bin "$outdated_bin" 'v0.2.8' "$outdated_calls" 0
cp "$outdated_bin" "$work/outdated/orig.copy"
run_menu_scenario 'dc-outdated-flow' '
  export DOMAIN_CHECK_BIN="'"$outdated_bin"'"
  export DOMAIN_CHECK_RELEASE_BASE="'"${srv_base}/tampered"'"
  replies=(
    "3"
    "1"
    "" "maybe" "n"
    "keep.example"
    "2"
    "1"
    "y"
    "still-works.example"
    "3"
  )
  idx=0
  read_tty() {
    printf "%s\n" "$1" >>"$work/dc-outdated-flow.prompts"
    (( idx < ${#replies[@]} )) || fail "exhausted replies at: $1"
    printf -v "$2" "%s" "${replies[idx]}"
    idx=$((idx + 1))
  }
  main
  [[ "$idx" == "${#replies[@]}" ]] || fail "unused replies: $idx/${#replies[@]}"
' || { cat "$work/dc-outdated-flow.out" "$work/dc-outdated-flow.err" >&2; fail 'dc-outdated-flow failed'; }
cmp "$outdated_bin" "$work/outdated/orig.copy" || fail 'failed update overwrote outdated binary'
grep -Fq '当前状态 : 已安装 v0.2.8（可更新至 v'"$script_version"'）' "$work/tty" || fail 'outdated status line wrong'
grep -Fq '检测到当前版本为 v0.2.8，是否更新到 v'"$script_version"'？ [y/n] ' "$work/dc-outdated-flow.prompts" || fail 'outdated update prompt wrong'
grep -Fq '更新失败，将继续使用当前版本（v0.2.8）。' "$work/dc-outdated-flow.err" || fail 'failed update fallback warning missing'
[[ "$(grep -Fxc 'ARGS: [--file] [-]' "$outdated_calls")" == 2 ]] || fail 'outdated flow did not execute both runs'

# 7. [12] -> [2] Advanced flow:
#    (a) Manual source with custom concurrency (leading zero 0032 -> 32, overflow rejected) & READY (008 -> 8) + direct continue reusing env.
#    (b) File source with directory/missing/- rejection, valid file, post-run new file path continue reusing env.
: >"$valid_calls"
list1="$work/domains-1.txt"
list2="$work/domains-2.txt"
printf '# comment\nfile-one.example\n' >"$list1"
printf 'file-two.example\n' >"$list2"
mkdir -p "$work/not-a-file-dir"

run_menu_scenario 'dc-adv-flow' '
  export DOMAIN_CHECK_BIN="'"$test_bin"'"
  replies=(
    "3"
    "2" "0"
    "2" "1"
    "2" "" "0" "257" "18446744073709551617" "0032"
    "2" "" "0" "999" "008"
    "adv-a.example/adv-b.example"
    "adv-c.example"
    "2"
    "2" "2"
    "1"
    "1"
    "" "'"$work/not-a-file-dir"'" "'"$work/missing.txt"'" "-" "'"$list1"'"
    "" "'"$work/not-a-file-dir"'" "'"$work/missing.txt"'" "'"$list2"'"
    "3"
  )
  idx=0
  read_tty() {
    printf "%s\n" "$1" >>"$work/dc-adv-flow.prompts"
    (( idx < ${#replies[@]} )) || fail "exhausted replies at: $1"
    printf -v "$2" "%s" "${replies[idx]}"
    idx=$((idx + 1))
  }
  main
  [[ "$idx" == "${#replies[@]}" ]] || fail "unused replies: $idx/${#replies[@]}"
' || { cat "$work/dc-adv-flow.out" "$work/dc-adv-flow.err" >&2; fail 'dc-adv-flow failed'; }
[[ "$(grep -Fxc 'ENV:C=32 R=8' "$valid_calls")" == 2 ]] || fail 'advanced manual flow did not reuse custom concurrency 32/8'
grep -Fq "ARGS: [--file] [$list1]" "$valid_calls" || fail 'advanced file flow first file missing'
grep -Fq "ARGS: [--file] [$list2]" "$valid_calls" || fail 'advanced file flow direct-continue second file missing'
[[ "$(grep -Fxc 'ENV:C=24 R=4' "$valid_calls")" == 2 ]] || fail 'advanced file flow did not reuse default concurrency 24/4'
grep -Fq '请选择 [1-3] 或直接输入新的域名文件路径继续检测: ' "$work/dc-adv-flow.prompts" || fail 'file post-run prompt missing'

# 8. [12] -> [3] Recent HTML reports: missing dir, populated dir (>10 files + symlink skipped + reverse mtime order),
#    and symlinked report dir rejected.
rep_home_missing="$work/home-missing"
mkdir -p "$rep_home_missing"
run_menu_scenario 'dc-reports-missing' '
  export HOME="'"$rep_home_missing"'"
  export DOMAIN_CHECK_BIN="'"$test_bin"'"
  replies=("3" "3" "" "9" "3")
  idx=0
  read_tty() {
    (( idx < ${#replies[@]} )) || fail "exhausted replies at: $1"
    printf -v "$2" "%s" "${replies[idx]}"
    idx=$((idx + 1))
  }
  main
' || { cat "$work/dc-reports-missing.out" "$work/dc-reports-missing.err" >&2; fail 'dc-reports-missing failed'; }
grep -Fq '当前暂无 HTML 检测报告' "$work/tty" || fail 'missing reports notice missing'

rep_home_pop="$work/home-pop"
mkdir -p "$rep_home_pop/domain-check-logs"
for i in $(seq -w 1 12); do
  f="$rep_home_pop/domain-check-logs/domain-check-202608${i}-000000.html"
  printf 'report %s payload\n' "$i" >"$f"
  touch -d "2026-08-${i} 00:00:00 UTC" "$f"
done
ln -s "$rep_home_pop/domain-check-logs/domain-check-20260812-000000.html" \
  "$rep_home_pop/domain-check-logs/domain-check-99999999-999999.html"

run_menu_scenario 'dc-reports-pop' '
  export HOME="'"$rep_home_pop"'"
  export DOMAIN_CHECK_BIN="'"$test_bin"'"
  replies=("3" "3" "3")
  idx=0
  read_tty() {
    (( idx < ${#replies[@]} )) || fail "exhausted replies at: $1"
    printf -v "$2" "%s" "${replies[idx]}"
    idx=$((idx + 1))
  }
  main
' || { cat "$work/dc-reports-pop.out" "$work/dc-reports-pop.err" >&2; fail 'dc-reports-pop failed'; }
grep -Fq '1. domain-check-20260812-000000.html' "$work/tty" || fail 'newest report is not first'
grep -Fq '10. domain-check-20260803-000000.html' "$work/tty" || fail '10th newest report missing'
if grep -Fq 'domain-check-20260802-000000.html' "$work/tty"; then fail '11th oldest report should not be listed'; fi
if grep -Fq 'domain-check-99999999-999999.html' "$work/tty"; then fail 'symlink report file was not skipped'; fi

rep_home_sym="$work/home-sym"
mkdir -p "$rep_home_sym" "$work/real-logs"
ln -s "$work/real-logs" "$rep_home_sym/domain-check-logs"
run_menu_scenario 'dc-reports-sym' '
  export HOME="'"$rep_home_sym"'"
  export DOMAIN_CHECK_BIN="'"$test_bin"'"
  replies=("3" "3" "3")
  idx=0
  read_tty() {
    (( idx < ${#replies[@]} )) || fail "exhausted replies at: $1"
    printf -v "$2" "%s" "${replies[idx]}"
    idx=$((idx + 1))
  }
  main
' || { cat "$work/dc-reports-sym.out" "$work/dc-reports-sym.err" >&2; fail 'dc-reports-sym failed'; }
grep -Fq '符号链接' "$work/dc-reports-sym.err" || fail 'symlink reports dir was not rejected'

# 9. [12] -> [4] Manage (install / uninstall with strict y/n, preserves HTML logs, refuses symlink).
mgmt_bin="$work/mgmt/domain-check"
mgmt_home="$work/mgmt-home"
mkdir -p "$mgmt_home/domain-check-logs"
echo 'keep-report' >"$mgmt_home/domain-check-logs/domain-check-20260814-120000.html"

run_menu_scenario 'dc-manage-flow' '
  export HOME="'"$mgmt_home"'"
  export DOMAIN_CHECK_BIN="'"$mgmt_bin"'"
  export DOMAIN_CHECK_RELEASE_BASE="'"${srv_base}/valid"'"
  replies=(
    "3"
    "4" "0"
    "4" "1" "2"
    "4" "2" "" "maybe" "n" "2"
    "4" "2" "y" "3"
  )
  idx=0
  read_tty() {
    (( idx < ${#replies[@]} )) || fail "exhausted replies at: $1"
    printf -v "$2" "%s" "${replies[idx]}"
    idx=$((idx + 1))
  }
  main
  [[ "$idx" == "${#replies[@]}" ]] || fail "unused replies: $idx/${#replies[@]}"
' || { cat "$work/dc-manage-flow.out" "$work/dc-manage-flow.err" >&2; fail 'dc-manage-flow failed'; }
[[ ! -e "$mgmt_bin" ]] || fail 'uninstall did not remove binary'
grep -Fxq 'keep-report' "$mgmt_home/domain-check-logs/domain-check-20260814-120000.html" || fail 'uninstall deleted HTML report'

# Refuse symlink deletion in uninstall.
ln -s "$test_bin" "$work/mgmt/sym-uninstall"
run_menu_scenario 'dc-manage-sym' '
  export DOMAIN_CHECK_BIN="'"$work/mgmt/sym-uninstall"'"
  replies=("3" "4" "2" "3")
  idx=0
  read_tty() {
    (( idx < ${#replies[@]} )) || fail "exhausted replies at: $1"
    printf -v "$2" "%s" "${replies[idx]}"
    idx=$((idx + 1))
  }
  main
' || { cat "$work/dc-manage-sym.out" "$work/dc-manage-sym.err" >&2; fail 'dc-manage-sym failed'; }
[[ -L "$work/mgmt/sym-uninstall" ]] || fail 'uninstall deleted symlink'
grep -Fq '符号链接' "$work/dc-manage-sym.err" || fail 'symlink uninstall warning missing'

# 10. --domain-check CLI passthrough: auto-installs when missing, passes args & stdin, returns exact 0/1/2
#     without ERR trap or interactive menu, mutually exclusive with other modes.
cli_bin="$work/cli-bin/domain-check"
: >"$valid_calls"
cli_help=$(DOMAIN_CHECK_BIN="$cli_bin" DOMAIN_CHECK_RELEASE_BASE="${srv_base}/valid" \
  bash "$repo/debian-init.sh" --domain-check --help 2>&1)
grep -Fq 'Usage: domain-check' <<<"$cli_help" || fail '--domain-check --help failed'
[[ -x "$cli_bin" ]] || fail '--domain-check did not auto-install missing binary'

cli_ver=$(DOMAIN_CHECK_BIN="$cli_bin" bash "$repo/debian-init.sh" --domain-check --version)
grep -Fq "domain-check Go v${script_version} (" <<<"$cli_ver" || fail '--domain-check --version failed'

for code in 0 1 2; do
  set +e
  cli_out=$(DOMAIN_CHECK_BIN="$cli_bin" MOCK_DC_EXIT_CODE=$code \
    bash "$repo/debian-init.sh" --domain-check alpha.example/beta.example 2>&1)
  cli_rc=$?
  set -e
  [[ "$cli_rc" == "$code" ]] || fail "--domain-check exit code mismatch: expected $code, got $cli_rc ($cli_out)"
  if grep -Fq '步骤“' <<<"$cli_out"; then fail "--domain-check rc=$code triggered outer ERR trap"; fi
  if grep -Fq '回到主菜单' <<<"$cli_out"; then fail "--domain-check rc=$code printed interactive menu"; fi
done
grep -Fq 'ARGS: [alpha.example/beta.example]' "$valid_calls" || fail '--domain-check did not forward positional arg'

# Mutual exclusion with --smartdns-only and --protocol-benchmark.
for other_flag in --smartdns-only --protocol-benchmark; do
  set +e
  mutex_out=$(bash "$repo/debian-init.sh" "$other_flag" --domain-check --version 2>&1)
  mutex_rc=$?
  set -e
  (( mutex_rc != 0 )) || fail "$other_flag --domain-check was not rejected"
  if [[ "$other_flag" == '--smartdns-only' ]]; then
    grep -Fq '只能选择一种独立运行模式' <<<"$mutex_out" || fail 'mutex message missing for --smartdns-only'
  fi
done

# Verify --domain-check passes arbitrary trailing flags straight through to domain-check.
cli_pass=$(DOMAIN_CHECK_BIN="$cli_bin" bash "$repo/debian-init.sh" --domain-check --custom-arg 2>&1)
grep -Fq 'MOCK_RESULT rc=0' <<<"$cli_pass" || fail '--domain-check --custom-arg output missing'
grep -Fq 'ARGS: [--custom-arg]' "$valid_calls" || fail '--domain-check did not pass through unknown flag'

# Reject symlinked DOMAIN_CHECK_BIN in CLI mode.
ln -s "$cli_bin" "$work/cli-bin/sym-cli"
set +e
cli_sym_out=$(DOMAIN_CHECK_BIN="$work/cli-bin/sym-cli" bash "$repo/debian-init.sh" --domain-check --version 2>&1)
cli_sym_rc=$?
set -e
(( cli_sym_rc != 0 )) || fail '--domain-check executed symlink binary'
grep -Fq '符号链接' <<<"$cli_sym_out" || fail '--domain-check symlink warning missing'

# 11. Regression checks: query-string slash not split into extra domain, 4095-byte paste guard,
#     and staging in target bin directory independent of TMPDIR.
(
  # shellcheck disable=SC1091
  source "$repo/debian-init.sh"
  trap - EXIT ERR HUP INT TERM
  dc_parse_domains 'alpha.example?next=/beta.example' || fail 'bare query URL failed to parse'
  [[ "${#DC_PARSED_DOMAINS[@]}" -eq 1 && "${DC_PARSED_DOMAINS[0]}" == 'alpha.example' ]] ||
    fail "query-string slash leaked extra domain: ${DC_PARSED_DOMAINS[*]}"
  dc_parse_domains 'https://port443.example:443/path http://port80.example:80/ https://trailing.example.:443/p' || fail 'standard URL port or trailing dot failed to parse'
  [[ "${#DC_PARSED_DOMAINS[@]}" -eq 3 && "${DC_PARSED_DOMAINS[0]}" == 'port443.example' && "${DC_PARSED_DOMAINS[1]}" == 'port80.example' && "${DC_PARSED_DOMAINS[2]}" == 'trailing.example' ]] || fail 'URL port/trailing dot normalization mismatch'
  if dc_parse_domains 'https://nonstd.example:8443/path'; then fail 'non-standard URL port :8443 was not rejected'; fi
  dc_parse_domains 'alpha.example#frag/beta.example' || fail 'bare fragment URL failed to parse'
  [[ "${#DC_PARSED_DOMAINS[@]}" -eq 1 && "${DC_PARSED_DOMAINS[0]}" == 'alpha.example' ]] ||
    fail "fragment slash leaked extra domain: ${DC_PARSED_DOMAINS[*]}"
  long_paste=$(printf '%*s' 4095 '' | tr ' ' 'a')
  dc_manual_input_truncated "$long_paste" || fail '4095-byte input was not detected as truncated'
  short_paste=$(printf '%*s' 4094 '' | tr ' ' 'a')
  if dc_manual_input_truncated "$short_paste"; then fail '4094-byte input falsely marked truncated'; fi
  no_tmp_bin="$work/no-tmp-stage/domain-check"
  TMPDIR="$work/nonexistent-tmpdir" DOMAIN_CHECK_BIN="$no_tmp_bin" DOMAIN_CHECK_RELEASE_BASE="${srv_base}/valid" \
    dc_install_or_update >/dev/null 2>&1 || fail 'install depended on TMPDIR instead of target dir'
  [[ -x "$no_tmp_bin" ]] || fail 'staged install did not place binary'
)

# Help text includes 3 and --domain-check.
help_txt=$(bash "$repo/debian-init.sh" --help)
grep -Fq '3 域名检测' <<<"$help_txt" || fail '--help missing 3 域名检测'
grep -Fq -- '--domain-check' <<<"$help_txt" || fail '--help missing --domain-check'

echo 'PASS: [3] domain-check menu, verified installer, cleaning/validation, reports, manage, and --domain-check CLI'
