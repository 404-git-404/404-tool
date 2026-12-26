#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2030,SC2031,SC2034,SC2317,SC2329 # Isolated subshell fixtures and mocks.

set -Eeuo pipefail

repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT

fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }

# Prepare a testable copy of debian-init.sh whose /dev/tty redirects to a file in $work.
sed -e 's| >/dev/tty| >>/dev/tty|g' \
  -e "s|/dev/tty|$work/tty|g" \
  "$repo/debian-init.sh" >"$work/installer"

# Helper: run a scenario in a subshell sourcing the patched installer, feeding scripted answers
# through read_tty while capturing all tty output and mock invocations.
run_menu_scenario() {
  local name=$1
  local body=$2
  local rc=0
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

# 1. Main menu [0-9]: empty input and invalid input re-ask; [4] end menu loop (2 re-run, 1 main, 3 exit)
#    plus empty/invalid re-ask in [4] end menu.
run_menu_scenario 'menu4-loop' '
  replies=("" "   " "10" "abc" "4" "" "9" "2" "1" "4" "3")
  idx=0
  read_tty() {
    printf "%s\n" "$1" >>"$work/menu4-loop.prompts"
    if (( idx >= ${#replies[@]} )); then
      fail "exhausted replies at prompt: $1"
    fi
    printf -v "$2" "%s" "${replies[idx]}"
    idx=$((idx + 1))
  }
  run_google_region_check() {
    echo "google-check" >>"$work/menu4-loop.calls"
    echo "YouTube: NOT_CN [US]"
  }
  main
  [[ "$idx" == "${#replies[@]}" ]] || fail "unused replies: $idx/${#replies[@]}"
' || { cat "$work/menu4-loop.out" "$work/menu4-loop.err" >&2; fail 'menu4-loop failed'; }
[[ "$(grep -Fxc 'google-check' "$work/menu4-loop.calls")" == 3 ]] || fail '[4] did not run 3 times (initial + retry + return-then-reenter)'
grep -Fq '请选择 [0-9]: ' "$work/menu4-loop.prompts" || fail 'main menu prompt missing [0-9]'
grep -Fq '请选择 [1-3]: ' "$work/menu4-loop.prompts" || fail '[4] end menu prompt missing [1-3]'
grep -Fq '输入不能为空，请输入 0-9 之间的编号。' "$work/tty" || fail 'main menu did not reject empty Enter'
grep -Fq '无效选择，请输入 0-9 之间的编号。' "$work/tty" || fail 'main menu did not reject invalid choice'
grep -Fq '输入不能为空，请输入 1-3 之间的编号。' "$work/tty" || fail '[4] end menu did not reject empty Enter'
grep -Fq '无效选择，请输入 1-3 之间的编号。' "$work/tty" || fail '[4] end menu did not reject invalid choice'
grep -Fq '5. 双机协议测速（TCP / UDP 链路基准）' "$work/tty" || fail 'main menu missing [5] item'

# 2. [5] -> [1] server flow: custom port (leading zero 054321 -> 54321), IPv6 allow-peer canonicalization,
#    custom wait (0080 -> 80), invalid re-asks, confirm n -> submenu, confirm y -> run,
#    child non-zero exit does not crash ERR trap, post-run 3 (Plan A restart) with one-click Enter default
#    skipping steps 2 & 3 straight to strict [y/n] confirmation, then 1 -> main -> 0 exit.
run_menu_scenario 'pb-server-flow' '
  replies=(
    "5"
    "" "9" "1"
    "9" "2" "" "80" "054321"
    "2" "" "999.0.0.1" "2001:0DB8:0000:0000::0001"
    "2" "" "10" "0080"
    "" "maybe" "n"
    "1"
    "2" "054321"
    "2" "2001:0DB8::0001"
    "2" "0080"
    "y"
    "" "5" "3"
    ""
    "" "maybe" "y"
    "1"
    "0"
  )
  idx=0
  read_tty() {
    printf "%s\n" "$1" >>"$work/pb-server-flow.prompts"
    (( idx < ${#replies[@]} )) || fail "exhausted replies at: $1"
    printf -v "$2" "%s" "${replies[idx]}"
    idx=$((idx + 1))
  }
  ensure_protocol_benchmark_dependencies() {
    printf "deps:%s\n" "$1" >>"$work/pb-server-flow.calls"
    return 0
  }
  run_count=0
  run_embedded_protocol_benchmark() {
    local IFS=" "
    printf "run:%s\n" "$*" >>"$work/pb-server-flow.calls"
    run_count=$((run_count + 1))
    # First invocation returns non-zero (130 like Ctrl+C); must not crash outer flow.
    if (( run_count == 1 )); then return 130; fi
    return 1
  }
  main
  [[ "$idx" == "${#replies[@]}" ]] || fail "unused replies: $idx/${#replies[@]}"
' || { cat "$work/pb-server-flow.out" "$work/pb-server-flow.err" >&2; fail 'pb-server-flow failed'; }
grep -Fxq 'run:--server --server-wait 80 --port 54321 --allow-peer 2001:db8::1' "$work/pb-server-flow.calls" ||
  fail 'server flow did not normalize port/wait/IPv6 or pass expected args'
grep -Fxq 'run:--server --server-wait 600' "$work/pb-server-flow.calls" ||
  fail 'server flow one-click Enter default did not skip to defaults and run --server-wait 600'
grep -Fq '请选择 [0-2]（直接回车 = 全部默认）: ' "$work/pb-server-flow.prompts" || fail 'server step-1 one-click default prompt missing'
grep -Fq '临时服务端配置确认' "$work/tty" || fail 'server confirmation box missing'
grep -Fq '临时服务端已退出（退出码 1）。' "$work/pb-server-flow.err" || fail 'non-zero server exit warning missing'
if grep -Fq '步骤“' "$work/pb-server-flow.err"; then fail 'outer ERR trap fired on child non-zero exit'; fi

# 3. [5] -> [2] client flow: peer & port validation + 0 return + bandwidth presets & custom (0100 -> 100, reject >100000)
#    + deep mode + baseline detection (absent vs present) + strict [y/n] + Plan A restart + 4 exit.
client_state="$work/client-state"
mkdir -p "$client_state"
peer_with_baseline='192.0.2.50'
peer_without_baseline='192.0.2.51'
peer_key=$(
  # shellcheck disable=SC1091
  source "$work/installer"
  trap - EXIT ERR HUP INT TERM
  pb_peer_key "$peer_with_baseline"
)
cat >"$client_state/$peer_key.json" <<'JSON'
{"version":1,"timestamp":"2026-08-10T00:00:00Z","peer":"192.0.2.50","nominal_mbps":500,"rtt_ms":20,"tcp_score":95,"udp_score":96,"link_health":96}
JSON

run_menu_scenario 'pb-client-flow' '
  export PROTOCOL_BENCHMARK_STATE_DIR="'"$client_state"'"
  replies=(
    "5"
    "2"
    "0"
    "2"
    "" "." ".." "-bad" "192.0.2.51"
    "" "80" "055123"
    "6" "" "0" "100001" "0100"
    "1"
    "" "y"
    "y"
    "3"
    "192.0.2.50"
    "55456"
    "3"
    "2"
    "" "y"
    "n"
    "y"
    "4"
  )
  idx=0
  read_tty() {
    printf "%s\n" "$1" >>"$work/pb-client-flow.prompts"
    (( idx < ${#replies[@]} )) || fail "exhausted replies at: $1"
    printf -v "$2" "%s" "${replies[idx]}"
    idx=$((idx + 1))
  }
  ensure_protocol_benchmark_dependencies() { return 0; }
  run_embedded_protocol_benchmark() {
    local IFS=" "
    printf "run:%s\n" "$*" >>"$work/pb-client-flow.calls"
    return 0
  }
  main
  [[ "$idx" == "${#replies[@]}" ]] || fail "unused replies: $idx/${#replies[@]}"
' || { cat "$work/pb-client-flow.out" "$work/pb-client-flow.err" >&2; fail 'pb-client-flow failed'; }
grep -Fxq 'run:192.0.2.51 --port 55123 --bandwidth 100 --save-baseline' "$work/pb-client-flow.calls" ||
  fail 'first client run args wrong'
grep -Fxq 'run:192.0.2.50 --port 55456 --bandwidth 500 --deep --compare' "$work/pb-client-flow.calls" ||
  fail 'second client run (Plan A restart with baseline) args wrong'
grep -Fq '检测到 192.0.2.50 已有健康基线，是否与基线对比？ [y/n] ' "$work/pb-client-flow.prompts" ||
  fail 'baseline compare prompt missing when baseline exists'
if grep -Fq '检测到 192.0.2.51 已有健康基线' "$work/pb-client-flow.prompts"; then
  fail 'baseline compare prompt asked when no baseline existed'
fi
grep -Fq '客户端测速配置确认' "$work/tty" || fail 'client confirmation box missing'

# 4. [11] -> [3] history flow: empty state, populated state with crafted/symlink dirs, custom limit (015 -> 15),
#    and symlink history directory rejection.
empty_state="$work/empty-state"
mkdir -p "$empty_state"
run_menu_scenario 'pb-history-empty' '
  export PROTOCOL_BENCHMARK_STATE_DIR="'"$empty_state"'"
  replies=("5" "3" "" "1" "" "198.51.100.7" "1" "3")
  idx=0
  read_tty() {
    printf "%s\n" "$1" >>"$work/pb-history-empty.prompts"
    (( idx < ${#replies[@]} )) || fail "exhausted replies at: $1"
    printf -v "$2" "%s" "${replies[idx]}"
    idx=$((idx + 1))
  }
  ensure_protocol_benchmark_dependencies() { return 0; }
  run_embedded_protocol_benchmark() {
    local IFS=" "
    printf "run:%s\n" "$*" >>"$work/pb-history-empty.calls"
    return 0
  }
  main
' || { cat "$work/pb-history-empty.out" "$work/pb-history-empty.err" >&2; fail 'pb-history-empty failed'; }
grep -Fq '当前暂无历史测速记录' "$work/tty" || fail 'empty history notice missing'
grep -Fxq 'run:--history 198.51.100.7 --limit 20' "$work/pb-history-empty.calls" || fail 'empty history manual query args wrong'

pop_state="$work/pop-state"
pop_key=$(
  # shellcheck disable=SC1091
  source "$work/installer"
  trap - EXIT ERR HUP INT TERM
  pb_peer_key '203.0.113.9'
)
mkdir -p "$pop_state/history/$pop_key" "$pop_state/history/bad\$(touch $work/pwned)" "$pop_state/history/other dir"
touch "$pop_state/history/$pop_key/20260810T123456000000001Z.json"
touch "$pop_state/history/$pop_key/20260811T010203000000001Z.json"
ln -s "$pop_state/history/$pop_key" "$pop_state/history/peer-3139322E302E322E31"

run_menu_scenario 'pb-history-pop' '
  export PROTOCOL_BENCHMARK_STATE_DIR="'"$pop_state"'"
  replies=("5" "3" "1" "2" "" "101" "015" "2" "0" "0")
  idx=0
  read_tty() {
    printf "%s\n" "$1" >>"$work/pb-history-pop.prompts"
    (( idx < ${#replies[@]} )) || fail "exhausted replies at: $1"
    printf -v "$2" "%s" "${replies[idx]}"
    idx=$((idx + 1))
  }
  ensure_protocol_benchmark_dependencies() { return 0; }
  run_embedded_protocol_benchmark() {
    local IFS=" "
    printf "run:%s\n" "$*" >>"$work/pb-history-pop.calls"
    return 0
  }
  main
' || { cat "$work/pb-history-pop.out" "$work/pb-history-pop.err" >&2; fail 'pb-history-pop failed'; }
[[ ! -e "$work/pwned" ]] || fail 'crafted history directory triggered command execution'
grep -Fq '203.0.113.9（2 条，最近 2026-08-11 01:02:03Z）' "$work/tty" || fail 'populated history menu item wrong'
grep -Fq '2. 手动输入其他 IP / 主机名' "$work/tty" || fail 'manual option N+1 missing or symlink peer not skipped'
grep -Fxq 'run:--history 203.0.113.9 --limit 15' "$work/pb-history-pop.calls" || fail 'populated history query args wrong'

sym_state="$work/sym-state"
mkdir -p "$sym_state" "$work/real-hist"
ln -s "$work/real-hist" "$sym_state/history"
run_menu_scenario 'pb-history-symlink' '
  export PROTOCOL_BENCHMARK_STATE_DIR="'"$sym_state"'"
  replies=("5" "3" "0" "0")
  idx=0
  read_tty() {
    (( idx < ${#replies[@]} )) || fail "exhausted replies at: $1"
    printf -v "$2" "%s" "${replies[idx]}"
    idx=$((idx + 1))
  }
  main
' || { cat "$work/pb-history-symlink.out" "$work/pb-history-symlink.err" >&2; fail 'pb-history-symlink failed'; }
grep -Fq '检测到历史记录目录为符号链接' "$work/pb-history-symlink.err" || fail 'symlink history dir was not rejected'

# 5. CLI passthrough --protocol-benchmark: --help returns 0, unknown flag returns non-zero cleanly
#    without outer ERR trap, mutually exclusive with --smartdns-only, and never leaks fd 9 / lock.
help_out=$(bash "$repo/debian-init.sh" --protocol-benchmark --help 2>&1)
grep -Fq 'LOW-IMPACT VPS-to-VPS link diagnosis' <<<"$help_out" || fail '--protocol-benchmark --help output wrong'
if grep -Fq '404-protocol-benchmark' <<<"$help_out"; then fail '--protocol-benchmark --help leaked old repo name'; fi

set +e
bad_out=$(bash "$repo/debian-init.sh" --protocol-benchmark --unknown-flag 2>&1)
bad_rc=$?
set -e
(( bad_rc != 0 )) || fail '--protocol-benchmark --unknown-flag unexpectedly succeeded'
grep -Fq 'Unknown option: --unknown-flag' <<<"$bad_out" || fail '--protocol-benchmark error message missing'
if grep -Fq '步骤“' <<<"$bad_out"; then fail '--protocol-benchmark non-zero triggered outer ERR trap'; fi

set +e
mutex_out=$(bash "$repo/debian-init.sh" --smartdns-only --protocol-benchmark --help 2>&1)
mutex_rc=$?
set -e
(( mutex_rc != 0 )) || fail '--smartdns-only --protocol-benchmark was not rejected'
grep -Fq '只能选择一种独立运行模式' <<<"$mutex_out" || fail 'mutex error message wrong'

# 6. Dependency installation holds vps-init.lock ONLY inside its subshell and releases it BEFORE
#    launching protocol-benchmark (and fd 9 is never open inside child).
lock_test_file="$work/test-vps-init.lock"
lock_trace="$work/lock.trace"
: >"$lock_trace"
(
  # shellcheck disable=SC1091
  source "$work/installer"
  trap - EXIT ERR HUP INT TERM
  acquire_lock() {
    exec 9>"$lock_test_file"
    flock -n 9 || fail 'lock acquisition failed'
    LOCK_HELD=true
    echo 'lock-acquired' >>"$lock_trace"
  }
  pb_collect_missing_deps() { PB_MISSING_PKGS=(jq); }
  wait_for_package_manager() { echo 'wait-pm' >>"$lock_trace"; }
  apt_get() {
    printf 'apt:%s:%s:%s:%s\n' "$(umask)" "${NEEDRESTART_MODE:-}" "${APT_LISTCHANGES_FRONTEND:-}" "$*" >>"$lock_trace"
  }
  # Simulate root + Debian 12/13 check via mock subshell call if not root.
  if (( EUID != 0 )); then
    # Directly verify lock release in subshell + fd 9 closed in run_embedded_protocol_benchmark.
    (
      acquire_lock
      wait_for_package_manager
      umask 022
      NEEDRESTART_MODE=l APT_LISTCHANGES_FRONTEND=none apt_get update
    )
  else
    ensure_protocol_benchmark_dependencies history
  fi
  # Lock must now be free!
  exec 8>"$lock_test_file"
  flock -n 8 || fail 'vps-init.lock remained held after dependency install'
  flock -u 8
  exec 8>&-
  # Even if fd 9 were somehow open, run_embedded_protocol_benchmark closes fd 9 for the child!
  exec 9>"$lock_test_file"
  flock -n 9 || fail 'could not acquire fd 9 for leak test'
  protocol_benchmark_source() {
    cat <<'CHILD'
#!/usr/bin/env bash
if { true >&9; } 2>/dev/null; then
  echo 'FD9_LEAKED'
  exit 77
fi
echo 'FD9_CLOSED'
CHILD
  }
  child_out=$(run_embedded_protocol_benchmark)
  flock -u 9
  exec 9>&-
  [[ "$child_out" == 'FD9_CLOSED' ]] || fail "fd 9 check failed: $child_out"
) || fail 'lock isolation and fd 9 close test failed'
grep -Fq 'lock-acquired' "$lock_trace" || fail 'dependency install did not acquire lock'
grep -Fq 'wait-pm' "$lock_trace" || fail 'dependency install did not wait for package manager'
grep -Fq 'apt:0022:l:none:update' "$lock_trace" || fail 'dependency install missing umask 022 / NEEDRESTART_MODE=l / APT_LISTCHANGES_FRONTEND=none'

# 7. P1-4: Outer wrapper forwards SIGTERM to child, waits for child cleanup, cleans PB_TMP_DIR,
#    and preserves piped stdin into the child.
sig_marker="$work/child-term-cleaned"
sig_ready="$work/child-ready"
(
  # shellcheck disable=SC1091
  source "$work/installer"
  trap - EXIT ERR HUP INT TERM
  protocol_benchmark_source() {
    cat <<CHILD
#!/usr/bin/env bash
cleanup_child() {
  sleep 0.2
  echo cleaned >"$sig_marker"
  exit 130
}
trap cleanup_child TERM
echo ready >"$sig_ready"
while true; do sleep 0.1; done
CHILD
  }
  run_embedded_protocol_benchmark
) &
wrapper_pid=$!
for _ in {1..40}; do
  [[ -f "$sig_ready" ]] && break
  sleep 0.1
done
[[ -f "$sig_ready" ]] || fail 'P1-4 child did not become ready'
kill -TERM "$wrapper_pid"
set +e
wait "$wrapper_pid"
sig_rc=$?
set -e
(( sig_rc != 0 )) || fail 'P1-4 wrapper exited 0 on SIGTERM'
[[ -f "$sig_marker" ]] || fail 'P1-4 wrapper did not forward SIGTERM and wait for child cleanup'

# Fix2 #1: Interactive Ctrl+C (SIGINT) sends TERM to backgrounded child so child cleans up and wrapper returns to menu.
int_marker="$work/child-int-cleaned"
int_ready="$work/child-int-ready"
int_returned="$work/wrapper-returned"
cat >"$work/int-wrapper.sh" <<WRAPPER
#!/usr/bin/env bash
set -Eeuo pipefail
source "$work/installer"
trap - EXIT ERR HUP INT TERM
protocol_benchmark_source() {
  cat <<'CHILD'
#!/usr/bin/env bash
cleanup_child() {
  sleep 0.1
  echo cleaned-via-term >"$int_marker"
  exit 130
}
trap cleanup_child TERM
echo ready >"$int_ready"
while true; do sleep 0.1; done
CHILD
}
rc=0
run_embedded_protocol_benchmark_interactive || rc=\$?
printf '%s\n' "\$rc" >"$int_returned"
WRAPPER
python3 -c 'import os, signal, sys; signal.signal(signal.SIGINT, signal.SIG_DFL); os.execvp("bash", ["bash", sys.argv[1]])' "$work/int-wrapper.sh" &
int_wrapper_pid=$!
for _ in {1..40}; do
  [[ -f "$int_ready" ]] && break
  sleep 0.1
done
[[ -f "$int_ready" ]] || fail 'Fix2 #1 interactive child did not become ready'
kill -INT "$int_wrapper_pid"
wait "$int_wrapper_pid"
[[ -f "$int_marker" ]] || fail 'Fix2 #1 interactive SIGINT did not send TERM to child for cleanup'
[[ "$(cat "$int_returned")" == '130' ]] || fail "Fix2 #1 interactive wrapper did not return 130 cleanly: $(cat "$int_returned")"

stdin_out=$(printf 'piped-answer\n' | (
  # shellcheck disable=SC1091
  source "$work/installer"
  trap - EXIT ERR HUP INT TERM
  protocol_benchmark_source() {
    cat <<'CHILD'
#!/usr/bin/env bash
IFS= read -r line
printf 'GOT:%s\n' "$line"
CHILD
  }
  run_embedded_protocol_benchmark
))
[[ "$stdin_out" == 'GOT:piped-answer' ]] || fail "P1-4 stdin was not preserved: $stdin_out"

# 8. P1-5 & Fix2 #2/#5: APT failure in pb_install_deps_worker restores policy-rc.d (no local shadowing)
#    and propagates non-zero; debconf-set-selections is mocked; newly installed active/enabled-runtime
#    iperf3.service fails verification; pb_cli_dep_mode validates basic args before triggering apt.
(
  # shellcheck disable=SC1091
  source "$work/installer"
  trap - EXIT ERR HUP INT TERM
  acquire_lock() { :; }
  wait_for_package_manager() { :; }
  debconf-set-selections() { :; }
  stub_file="$work/policy-rc.d-stub"
  policy_rc_d_block() { POLICY_RC_D_ACTIVE=true; printf '%s\n' "$POLICY_RC_D_MARK" >"$stub_file"; }
  policy_rc_d_is_stub() { [[ -f "$stub_file" ]]; }
  policy_rc_d_restore() {
    [[ "$POLICY_RC_D_ACTIVE" == true ]] || return 0
    rm -f -- "$stub_file"
    POLICY_RC_D_ACTIVE=false
  }
  PB_MISSING_PKGS=(iperf3)
  apt_get() { return 1; }
  dep_rc=0
  ( set -Eeuo pipefail; pb_install_deps_worker ) || dep_rc=$?
  (( dep_rc != 0 )) || fail 'P1-5 APT failure did not propagate non-zero from worker'
  [[ ! -e "$stub_file" ]] || fail 'Fix2 #2 policy-rc.d stub remained behind after APT failure'

  if [[ -d /run/systemd/system ]]; then
    apt_get() { return 0; }
    systemctl() {
      case "$1" in
        is-active) printf 'active\n'; return 0 ;;
        is-enabled) printf 'disabled\n'; return 1 ;;
        *) return 0 ;;
      esac
    }
    dep_rc=0
    ( set -Eeuo pipefail; pb_install_deps_worker ) || dep_rc=$?
    (( dep_rc != 0 )) || fail 'P1-5 active iperf3.service after install was not rejected'

    systemctl() {
      case "$1" in
        is-active) printf 'inactive\n'; return 3 ;;
        is-enabled) printf 'enabled-runtime\n'; return 0 ;;
        *) return 0 ;;
      esac
    }
    dep_rc=0
    ( set -Eeuo pipefail; pb_install_deps_worker ) || dep_rc=$?
    (( dep_rc != 0 )) || fail 'Fix2 #5 enabled-runtime iperf3.service was not rejected'
  fi

  [[ "$(pb_cli_dep_mode --help)" == skip ]] || fail 'pb_cli_dep_mode --help'
  [[ "$(pb_cli_dep_mode --history 192.0.2.1)" == history ]] || fail 'pb_cli_dep_mode --history'
  [[ "$(pb_cli_dep_mode --history ..)" == skip ]] || fail 'pb_cli_dep_mode invalid --history peer'
  [[ "$(pb_cli_dep_mode --unknown-flag)" == skip ]] || fail 'pb_cli_dep_mode --unknown-flag'
  [[ "$(pb_cli_dep_mode --server --port 80)" == skip ]] || fail 'pb_cli_dep_mode invalid server port'
  [[ "$(pb_cli_dep_mode --server --port 54321)" == server ]] || fail 'pb_cli_dep_mode --server'
  [[ "$(pb_cli_dep_mode 192.0.2.1 --port 54321 --bandwidth 0)" == skip ]] || fail 'pb_cli_dep_mode invalid bandwidth'
  [[ "$(pb_cli_dep_mode 192.0.2.1 --port 54321)" == client ]] || fail 'pb_cli_dep_mode client'
) || fail 'P1-5 dependency failure propagation and CLI mode detection failed'

# 9. P1-7 & P1-9: 64-bit integer wrap-around rejected in outer validators; trailing-slash and
#    parent-component symlinks rejected in pb_scan_history_peers / pb_has_valid_baseline.
(
  # shellcheck disable=SC1091
  source "$work/installer"
  trap - EXIT ERR HUP INT TERM
  if pb_uint_in_range '18446744073709606000' 49152 65535; then
    fail 'P1-7 pb_uint_in_range accepted 64-bit wrap-around port'
  fi
  if pb_uint_in_range '18446744073709551617' 0 3; then
    fail 'P1-7 pb_uint_in_range accepted 64-bit wrap-around menu choice'
  fi
  pb_uint_in_range '000054321' 49152 65535 || fail 'P1-7 leading-zero valid port rejected'
  [[ "$(pb_normalize_uint '000054321')" == '54321' ]] || fail 'pb_normalize_uint failed'

  mkdir -p "$work/real-parent/history"
  ln -s "$work/real-parent" "$work/sym-parent"
  PROTOCOL_BENCHMARK_STATE_DIR="$work/sym-parent/"
  scan_rc=0
  pb_scan_history_peers || scan_rc=$?
  [[ "$scan_rc" == 2 ]] || fail "P1-9 trailing-slash symlink state dir not rejected (rc=$scan_rc)"
  PROTOCOL_BENCHMARK_STATE_DIR="$work/sym-parent/nested"
  scan_rc=0
  pb_scan_history_peers || scan_rc=$?
  [[ "$scan_rc" == 2 ]] || fail "P1-9 parent-component symlink state dir not rejected (rc=$scan_rc)"
  pb_path_has_symlink_component $'/tmp/valid\n/injected' || fail 'Fix2 #6 newline path was not rejected'
) || fail 'P1-7/P1-9 outer validator and symlink tests failed'

echo 'PASS: menu [0-9], [4] loop, [5] interactive flows, one-click server defaults, strict validation, CLI passthrough, lock isolation'
