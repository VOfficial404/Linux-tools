#!/usr/bin/env bash
# 只加载函数，清空命令搜索路径后再调用。模拟与执行分别记录和校验。
set -euo pipefail
cd -- "$(dirname -- "$0")/.."
fail() { printf 'FAIL %s\n' "$*" >&2; exit 1; }
code=$(awk '/^(run|in_list|add_item|kernel_abi|scan_kernels|kernel_removal_safe|step_kernels|scan_orphans|step_orphans)\(\) \{/ {show=1}
    show {print} /^}/ {show=0}' Debian/clear.sh)
[[ $code != *'main "$@"'* ]] || fail '提取范围'
eval "$code"
awk_bin=$(type -P awk)
awk() { "$awk_bin" "$@"; }
PATH=/nonexistent
DIM='' NC='' DRY_RUN=0 ASSUME_YES=1 STEP_SKIPPED=0 IS_CONTAINER=0
RUNNING_KERNEL=6.12.38+deb13-amd64
running=linux-image-$RUNNING_KERNEL
latest=linux-image-6.12.40+deb13-amd64
locked=linux-image-6.12.28+deb13-amd64
old=linux-image-6.12.30+deb13-amd64
header=linux-headers-6.12.40+deb13-common
ITEM_ID=() ITEM_TITLE=() ITEM_INFO=() ITEM_AVAIL=() ITEM_NOTE=() ITEM_ON=()
trace='' mock_plan='' fault='' asked=0
warn() { printf '%s\n' "$*" >&2; }
human_kb() { printf '%s KB' "$1"; }
pkgs_kb() { printf 42; }
ask_yn() { asked=1; return 0; }
dpkg-query() {
    printf '%s\n' "ii $running:amd64 2" "ii $latest 3" "hi $locked 1" "ii $old 1" "ii $header 3" 'ii linux-image-amd64 4'
    [[ $fault != query ]]
}
dpkg() { (( $2 > $4 )); }
apt-get() {
    [[ $LC_ALL == C && $1 == -s ]] || return 2
    case $2 in
        autoremove) [[ $# == 6 && $* == '-s autoremove --purge -y -o DPkg::Lock::Timeout=120' ]] || return 2 ;;
        purge) [[ $* == "-s purge -y $old -o DPkg::Lock::Timeout=120" ]] || return 2 ;;
        *) return 2 ;;
    esac
    printf '%s\n' "$mock_plan"
    [[ $fault != sim ]]
}
apt_get() { trace+="[$*]"; [[ $fault != exec && $DRY_RUN == 0 ]]; }
reject() {
    trace='' asked=0 STEP_SKIPPED=0
    if "$1" 2>/dev/null; then fail "$1 放行 $mock_plan ($fault)"; fi
    [[ -z $trace && $asked == 0 && $STEP_SKIPPED == 0 ]] || fail "拒绝路径 $trace"
}
scan_kernels
[[ ${KERNEL_KEEP[*]} == "$running:amd64 $latest $locked $header" && ${KERNEL_PURGE[*]} == "$old" ]] || fail '内核清单'
for ASSUME_YES in 0 1; do
    for p in "$running" "$locked" "$latest:amd64" "$header:i386" linux-image-amd64 linux-headers-cloud-amd64 linux-modules-unknown linux-image-6.1.0-21-amd64; do
        mock_plan=$'Purg libok\nRemv '"$p [1]"
        reject scan_orphans
        (( ${#ORPHANS[@]} == 0 )) || fail '扫描失败后保留了部分清单'
        mock_plan='Remv libok'
        scan_orphans
        mock_plan="Purg $p"
        reject step_orphans
        mock_plan="Purg $old"$'\n'"Remv $p"
        reject step_kernels
    done
    mock_plan='Purg libfoo:amd64'
    scan_orphans
    for p in libfoo:i386 libextra "$old"; do
        mock_plan=$'Remv libfoo:amd64\nPurg '"$p"
        reject step_orphans
    done
    fault=sim
    reject step_orphans
    reject scan_orphans
    fault=''
done
printf 'PASS 两种模式拒绝保留内核、元包、未知内核、范围扩大与模拟失败\n'

mock_plan=$'Remv libfoo:amd64 [1]\nPurg libfoo:i386 [1]\nPurg linux-libc-dev:amd64\nRemv '"$old"
scan_orphans
[[ ${#ORPHANS[@]} == 4 && ${ITEM_ON[-1]} == 1 ]] || fail '多架构清单'
(
    KERNEL_KEEP+=("$old:amd64")
    reject step_orphans
    mock_plan="Purg $old"
    reject step_kernels
)
(
    mock_plan="Purg $old"
    ASSUME_YES=0
    mock_plan+=$'\nRemv libextra'
    step_kernels 2>/dev/null
    [[ $asked == 1 && $trace == "[purge -y $old]" ]] || fail '交互确认普通连带删除'
)
(
    old_header=linux-headers-6.12.30+deb13-common:amd64
    KERNEL_PURGE+=("$old_header")
    mock_plan+=$'\nPurg '"$old_header"
    scan_orphans
    approved_plan=${ORPHANS[*]}
    [[ ${ITEM_INFO[-1]} == '普通依赖 3 个，'* && ${ITEM_NOTE[-1]} == *头文件则跳过* ]] || fail '普通依赖统计和提示'
    for mock_plan in "Remv $old" "Purg $old_header"$'\nRemv libfoo:i386'; do
        STEP_SKIPPED=0 trace=''
        step_orphans 2>/dev/null
        [[ $STEP_SKIPPED == 1 && -z $trace && ${ORPHANS[*]} == "$approved_plan" ]] || fail '依赖越权或改写确认范围'
    done
    mock_plan+=$'\nRemv libnew'
    reject step_orphans
    [[ ${ORPHANS[*]} == "$approved_plan" ]] || fail '新增包污染确认范围'
)
DRY_RUN=1
preview=$(step_orphans 2>&1)
[[ $preview == *"$old"*跳过* && $preview != *'apt_get autoremove'* ]] || fail "$preview"
mock_plan='Purg libfoo:i386'
preview=$(step_orphans)
[[ $preview == *'apt_get autoremove --purge -y'* ]] || fail '预演命令'
mock_plan='Purg libnew'
reject step_orphans
mock_plan="Purg $running"
reject step_orphans
DRY_RUN=0
mock_plan='Remv libfoo:i386'
step_orphans
[[ $trace == '[autoremove --purge -y]' ]] || fail '缩小范围'
fault=exec
if step_orphans 2>/dev/null; then fail '吞掉执行失败'; fi
fault='' trace='' mock_plan=''
step_orphans
[[ $STEP_SKIPPED == 1 && -z $trace ]] || fail '空清单'
scan_orphans
[[ ${ITEM_AVAIL[-1]} == 0 && ${#ORPHANS[@]} == 0 ]] || fail '无依赖'
STEP_SKIPPED=0 mock_plan="Purg $old"
step_kernels
[[ $trace == "[purge -y $old]" ]] || fail '旧内核清理'
printf 'PASS 多架构、预演、范围缩小、执行失败、空清单和旧内核清理\n'

for mode in container unknown query; do
    IS_CONTAINER=0 fault=''
    case $mode in
        container) IS_CONTAINER=1 ;;
        unknown) RUNNING_KERNEL=6.12.38+deb13-custom ;;
        query) fault=query ;;
    esac
    if [[ $mode == query ]]; then reject scan_kernels; else scan_kernels; fi
    [[ ${#KERNEL_KEEP[@]} == 0 && ${#KERNEL_PURGE[@]} == 0 ]] || fail "残留清单 $mode"
    mock_plan="Remv $old"
    reject scan_orphans
    mock_plan='Purg libok'
    scan_orphans
    step_orphans
    [[ $trace == '[autoremove --purge -y]' ]] || fail "$mode 普通依赖"
done
printf 'PASS 容器、未识别内核、查询失败时仅允许普通依赖\n'
