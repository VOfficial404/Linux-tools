#!/usr/bin/env bash
# 只加载输入、展示和日志步骤函数，不运行扫描或清理入口。
set -euo pipefail
cd -- "$(dirname -- "$0")/.."
load_fn() {
    local code
    code=$(awk -v name="$1" 'index($0, name "() {") == 1 {show=1} show {print} show && /^}/ {exit}' Debian/clear.sh)
    [[ -n $code && $code != *'main "$@"'* ]] || exit 1
    eval "$code"
}
for fn in ask_cleanup_number configure_selected is_on show_plan step_journal choose_items_plain count_on; do
    load_fn "$fn"
done
fail() { printf 'FAIL %s\n' "$*" >&2; exit 1; }
section() { :; }
show_menu() { :; }
warn() { :; }
read_tty() { IFS= read -r READ_LINE || fail '输入耗尽'; }
journalctl() { fail '禁止直接执行 journalctl'; }
run() { args+=("$@"); }
DIM='' NC='' YELLOW='' CYAN='' G_SEL='' ASSUME_YES=0
TMP_POLICY=files
ITEM_ID=(journal tmp) ITEM_TITLE=(日志 临时文件) ITEM_ON=(1 1)

check_config() {
    local days=$1 size=$2 tmp=$3 plan
    local JOURNAL_KEEP_DAYS=7 JOURNAL_MAX_SIZE=500M TMP_MAX_AGE_DAYS=7
    local -a args=()
    shift 3
    configure_selected < <(printf '%s\n' "$@")
    plan=$(show_plan)
    step_journal
    [[ $plan == *"三个时间均超过 $tmp 天" && $plan == *fuser* ]] || fail "$plan"
    if [[ $days == 0 && $size == 0[KMG] ]]; then
        [[ $plan == *跳过日志清理* && ${#args[@]} == 0 ]] || fail "$plan"
        printf 'PASS 日志天数和大小均为 0 时不轮转也不清理\n'
        return
    fi
    local expected="保留 $days 天，上限 $size"
    if [[ $days == 0 ]]; then expected="不限天数，上限 $size"; fi
    if [[ $size == 0[KMG] ]]; then expected="保留 $days 天，不限大小"; fi
    [[ $plan == *"$expected"$'\n'* ]] || fail "$plan"
    [[ ${#args[@]} == 5 && ${args[0]} == journalctl && ${args[1]} == --rotate &&
       ${args[2]} == journalctl && ${args[3]} == "--vacuum-time=${days}d" &&
       ${args[4]} == "--vacuum-size=$size" ]] || fail "${args[*]}"
    printf 'PASS %s 天 %s 临时文件 %s 天\n' "$days" "$size" "$tmp"
}
check_config 7 500M 7 '' '' ''
for input in 100mb 100MB 100M 100m 100 '00100 mB' $'100\tM'; do
    check_config 8 100M 9 08 "$input" 09
done
check_config 7 1G 7 '' 1GB ''
check_config 7 2G 7 '' 002g ''
check_config 7 8K 7 '' '0008 kb' ''
check_config 7 512K 7 '' 512K ''
check_config 0 0M 0 00 000 0
check_config 0 100M 7 0 100m ''
check_config 7 0G 7 '' 0gb ''
check_config 7 17179869183G 7 '' 17179869183G ''
check_config 8 9K 10 -1 213503983 08 100B -1M 1.5G '1;exit' '$(exit)' 1T 17179869184G \
    17592186044416M 18014398509481984K 18446744073709551617 09k 18446744073709551617 010

ITEM_ID=(a b c d e f g h i j)
ITEM_AVAIL=(1 1 1 1 1 1 1 1 1 1)
ITEM_ON=(0 0 0 0 0 0 0 0 0 0)
choose_items_plain <<'INPUT' >/dev/null
08,09 010 0 11 18446744073709551617 1+2

INPUT
[[ ${ITEM_ON[*]} == '0 0 0 0 0 0 0 1 1 1' ]] || fail "编号 ${ITEM_ON[*]}"
printf 'PASS 普通模式十进制编号及越界拒绝\n'

read_tty() { return 1; }
ask_value() { return 2; }
JOURNAL_KEEP_DAYS=7 TMP_MAX_AGE_DAYS=7 DOCKER_LEVEL=1 RED=''
ITEM_ON=(1)
for id in journal tmp docker; do
    ITEM_ID=("$id")
    rc=0
    configure_selected >/dev/null || rc=$?
    (( rc == 2 )) || fail "$id 输入中断未取消"
done
printf 'PASS 参数读取中断取消清理\n'
