#!/usr/bin/env bash
# 只抽取待测函数。移除外部命令搜索路径，所有运维命令由函数模拟。
set -euo pipefail
cd -- "$(dirname -- "$0")/.."
fail() { printf 'FAIL %s\n' "$*" >&2; exit 1; }
source lib/log.sh
lt_log_write() { :; }
for fn in parse_args run in_list add_item scan_all scan_orphans kernel_abi scan_kernels kernel_removal_safe \
          scan_tmp step_tmp step_kernels step_orphans toggle step_usercache step_docker \
          step_journal count_on is_on show_plan run_step configure_selected main; do
    code=$(awk -v name="$fn" 'index($0, name "() {") == 1 {show=1} show {print} show && /^}/ {exit}' Debian/clear.sh)
    [[ -n $code && $code != *'main "$@"'* ]] || fail "$fn"
    eval "${code//\$EUID/0}"
done
awk_bin=$(type -P awk)
awk() { "$awk_bin" "$@"; }
PATH=/nonexistent
DIM='' NC='' BOLD='' CYAN='' G_SEL='' G_ARROW='' HR='' UI_W=80 HAVE_TTY=1
ASSUME_YES=0 DRY_RUN=0 TMP_IS_TMPFS=0 TMP_MAX_AGE_DAYS=7 JOURNAL_KEEP_DAYS=7 JOURNAL_MAX_SIZE=100M
KERNEL_KEEP=(running) KERNEL_PURGE=(old) CACHE_DIRS=('cache one' second)
ITEM_ID=() ITEM_ON=() ITEM_TITLE=() ITEM_AVAIL=() ITEM_NOTE=() ITEM_INFO=()
info() { printf '%s\n' "$*"; }
warn() { info "$*" >&2; }
ok() { info "OK $*"; }
for fn in term_size hr detect_system print_banner step choose_items section clear_screen page; do eval "$fn() { :; }"; done
disk_avail_kb() { info 42; }
human_kb() { info "$1 KB"; }
ask_yn() { return 1; }
ask_value() { return 2; }
tail() { while read -r line; do info "$line"; done; }
trace='' fault='' simulation='Purg old'
record() { trace+="[$*]"; [[ $1 != "$fault" ]]; }
journalctl() { record "$@"; }
apt-get() { [[ $1 == -s && $2 == purge && $fault != sim ]] || return 1; info "$simulation"; }
apt_get() { record "$@"; }
update-grub() { record grub; }
docker() { record docker "$@"; }
systemd-tmpfiles() { record policy "$@"; }
find() { record "$@"; }
expect_failure() {
    fault=$1 trace=''
    if "$2" 2>/dev/null; then fail "$2 吞掉 $fault 失败"; fi
    fault=''
}
expect_failure --rotate step_journal
[[ $trace == '[--rotate]' ]] || fail '轮转失败后仍执行 vacuum'
expect_failure --vacuum-time=7d step_journal
expect_failure sim step_kernels
expect_failure purge step_kernels
[[ $trace == '[purge -y old]' ]] || fail 'purge 失败仍执行 grub'
expect_failure grub step_kernels
simulation='Remv running'
expect_failure protected step_kernels
[[ -z $trace ]] || fail '删除运行中内核'
simulation='Purg old'
expect_failure 'cache one' step_usercache
[[ $trace == *'[second -xdev -mindepth 1 -delete]' ]] || fail '遗漏后续用户'
for DOCKER_LEVEL in 1 2 3; do
    expect_failure docker step_docker
    case $DOCKER_LEVEL in
        1) [[ $trace == '[docker system prune -f]' ]] ;;
        2) [[ $trace == '[docker system prune -a -f]' ]] ;;
        3) [[ $trace == '[docker system prune -a -f --volumes]' ]] ;;
    esac
done
info 'PASS 日志、内核、多个缓存目录及 Docker 三档失败传播'
scan_tmp
[[ ${ITEM_ON[0]} == 0 && $TMP_POLICY == system && ${ITEM_AVAIL[0]} == 1 ]]
ITEM_ON=(1)
plan=$(show_plan)
[[ $plan == *tmpfiles* && $plan == *无法识别所有在用文件* && $plan != *天* ]]
expect_failure policy step_tmp
[[ $trace == '[policy --clean --prefix=/tmp --prefix=/var/tmp]' ]] || fail '系统策略范围或失败后降级'
trace='' ASSUME_YES=1
step_tmp
[[ -z $trace ]] || fail '--yes 执行临时清理'
ASSUME_YES=0 DRY_RUN=1
preview=$(step_tmp)
[[ $preview == *'systemd-tmpfiles --clean --prefix=/tmp --prefix=/var/tmp'* ]]
DRY_RUN=0
(
    unset -f systemd-tmpfiles
    scan_tmp
    [[ ${ITEM_AVAIL[1]} == 0 ]]
    fuser() {
        case ${!#} in
            /proc/*/exe|busy) return 0 ;;
            unknown) info denied >&2; return 1 ;;
            *) return 1 ;;
        esac
    }
    scan_tmp
    [[ $TMP_POLICY == files && ${ITEM_ON[2]} == 0 ]]
    expect_failure /tmp step_tmp
    [[ $trace == *'-maxdepth 1 -type f -links 1'* && $trace == *'-ctime +7'* ]]
    # 模拟 find 的批处理环境，连 rm 也只能调用桩。
    rm() { info "delete $3" >&2; [[ $3 != broken ]]; }
    find() (
        while [[ $1 != -c ]]; do shift; done
        script=$2
        set -- busy unknown broken free
        eval "$script"
    )
    rc=0
    output=$(step_tmp 2>&1) || rc=$?
    [[ $rc != 0 && $output == *'delete broken'* && $output == *'delete free'* &&
       $output != *'delete busy'* && $output != *'delete unknown'* ]] || fail "$output"
)
info 'PASS 临时文件默认关闭、预演、系统策略、占用及无法判定时跳过'
(
    IS_CONTAINER=0 RUNNING_KERNEL=6.12.38+deb13-amd64
    KERNEL_KEEP=() KERNEL_PURGE=() ORPHANS=()
    dpkg-query() {
        info 'ii linux-image-6.12.38+deb13-amd64 2'
        info 'ii linux-image-6.12.40+deb13-amd64 3'
        info 'ii linux-image-6.12.30+deb13-amd64 1'
        info 'rc linux-headers-6.12.30+deb13-common 1'
        info 'ii linux-image-amd64 4'
        [[ $fault != query ]]
    }
    dpkg() { (( $2 > $4 )); }
    pkgs_kb() { info 17; }
    scan_kernels
    [[ ${#KERNEL_KEEP[@]} == 2 && ${KERNEL_PURGE[*]} == 'linux-image-6.12.30+deb13-amd64 linux-headers-6.12.30+deb13-common' ]]
    ITEM_ID=() ITEM_ON=() ITEM_TITLE=() ITEM_AVAIL=() ITEM_NOTE=() ITEM_INFO=()
    for fn in aptcache journal rotated truncate usercache docker; do
        eval "scan_$fn() { add_item $fn $fn none 0 0 ''; }"
    done
    fault=query
    if output=$(main --yes 2>&1); then fail '扫描失败且未选项目时返回成功'; fi
    [[ $output == *旧内核扫描失败* && $output == *依赖包扫描失败* ]]

    scan_tmp() { add_item tmp tmp none 0 0 ''; }
    RED='' GREEN='' G_ERR='' G_OK='' trace=''
    old=linux-image-6.12.30+deb13-amd64
    header=linux-headers-6.12.30+deb13-common
    choose_items() {
        if [[ $scenario == off ]]; then toggle 0; fi
    }
    ask_yn() {
        if [[ $1 == 仍然继续* ]]; then trace+='[拒绝]'; return 1; fi
        [[ $1 == 确认开始清理* ]]
    }
    apt-get() {
        [[ $1 == -s ]] || return 1
        case $2 in
            purge)
                info "Purg $old"
                if [[ $scenario == refuse ]]; then info 'Remv extra'; fi ;;
            autoremove)
                info 'Remv libok'
                if [[ $trace != *'[grub]'* || $scenario == still ]]; then info "Purg $header"; fi ;;
            *) return 1 ;;
        esac
    }
    check_cleanup() {
        local scenario=$1 expected=$2 summary=$3 status=$4 fault='' output rc=0
        shift 4
        if [[ $scenario == failed ]]; then fault=purge; fi
        output=$(main "$@" 2>&1 || rc=$?; printf 'trace=%s rc=%s' "$trace" "$rc")
        [[ $output == *"$summary"*"trace=$expected rc=$status" && $output == *普通依赖\ 1\ 个*头文件则跳过* ]] || fail "$scenario $output"
        if [[ $scenario != normal ]]; then
            [[ $output == *"仍会删除 $header"*跳过* && $output != *'apt_get autoremove'* ]] || fail "$scenario $output"
        fi
    }
    purge="[purge -y $old $header]"
    check_cleanup off '' '执行成功 0 项，跳过 1 项，失败 0 项' 0
    check_cleanup off '' '已预演 0 项，跳过 1 项，失败 0 项' 0 --dry-run
    check_cleanup refuse '[拒绝]' '执行成功 0 项，跳过 2 项，失败 0 项' 0
    check_cleanup failed "$purge" '执行成功 0 项，跳过 1 项，失败 1 项' 1 --yes
    check_cleanup still "${purge}[grub]" '执行成功 1 项，跳过 1 项，失败 0 项' 0 --yes
    check_cleanup still '' '已预演 1 项，跳过 1 项，失败 0 项' 0 --yes --dry-run
    check_cleanup normal "${purge}[grub][autoremove --purge -y]" '执行成功 2 项，跳过 0 项，失败 0 项' 0 --yes
    info 'PASS 取消勾选、拒绝、失败、预演和成功后的依赖复核、统计与执行次数'
)
info 'PASS 保留运行中和最新内核，查询及依赖模拟失败返回非零'
scan_all() {
    ITEM_ID=(kernels journal tmp) ITEM_TITLE=(内核 日志 临时文件) ITEM_ON=(1 1 0)
}
fault=purge
rc=0
output=$(main --yes 2>&1) || rc=$?
[[ $rc != 0 && $output == *'执行成功 1 项，跳过 0 项，失败 1 项'* && $output != *重启* &&
   $output != *清理完成* && $output != *共释放* ]] || fail "$output"
fault=sim
if output=$(main --yes --dry-run 2>&1); then fail '预演吞掉模拟失败'; fi
[[ $output == *'已预演 1 项'* && $output == *'失败 1 项'* && $output != *重启* ]]
fault=''
JOURNAL_KEEP_DAYS=0 JOURNAL_MAX_SIZE=0M
output=$(main --yes)
[[ $output == *'执行成功 1 项，跳过 1 项，失败 0 项'* ]]
scan_all() { ITEM_ID=(docker) ITEM_TITLE=(Docker) ITEM_ON=(1); }
RED=''
output=$(main)
[[ $output == *已取消* && $output != *执行成功* ]]
info 'PASS --yes 与预演失败汇总、零值跳过及取消'
