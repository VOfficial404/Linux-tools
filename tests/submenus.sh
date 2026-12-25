#!/usr/bin/env bash
# 从发布入口提取菜单函数。只渲染、检查并返回，绝不调用运维分支。
set -euo pipefail
cd -- "$(dirname -- "$0")/.."
export NO_COLOR=1
source lib/ui.sh
source lib/input.sh
source lib/menu.sh
HAVE_TTY=0 TUI=0 COLUMNS=80 LINES=24
fail() { printf 'FAIL 子菜单 · %s\n' "$*" >&2; exit 1; }
check_frame() {
    local crumb=$1 index=$2 line count=0 marker
    frame=$(menu_draw "$crumb" "$index" '' '')
    frame=${frame#$'\033[H'}; frame=${frame%$'\033[J'}; frame=${frame//"$EL"/}
    printf -v marker '%s %2s ' "$G_SEL" "${M_KEY[index]}"
    [[ $frame == *"$marker"* && $frame != *$'\033'* ]] || fail "$crumb 无色模式或光标"
    while IFS= read -r line; do
        text_width "$line"
        (( WIDTH < COLUMNS )) || fail "$crumb ${COLUMNS} 列溢出 $line"
        count=$((count + 1))
    done <<<"$frame"
    (( count <= LINES )) || fail "$crumb ${LINES} 行溢出"
}
menu_run() {
    local i size COLUMNS LINES
    for size in 80:24 36:10 24:7; do
        COLUMNS=${size%:*} LINES=${size#*:}
        for i in "${!M_KEY[@]}"; do
            [[ ${M_KIND[i]} == I ]] || continue
            if [[ ${M_KEY[i]} != 0 ]]; then
                [[ -n ${M_HELP[i]} ]] || fail "$1 第 ${M_KEY[i]} 项缺少说明"
            fi
            check_frame "$1" "$i"
        done
    done
    MENU_CHOICE=0
}
status_header() { MENU_HEADER=(' 状态  测试数据'); }
status_rows() { STATUS_ROWS=(' 状态  测试数据'); }
clear_screen() { :; }
(
    source <(sed -n '/^menu() {/,/^}/p' Debian/swap.sh)
    SWAPFILE="$PWD/.missing-swap-test-file"
    recommend_mb() { printf '512'; }
    human_mb() { printf '%sM' "$1"; }
    cat() { [[ $# == 1 && $1 == /proc/sys/vm/swappiness && -n $value ]] || return 1; printf '%s' "$value"; }
    PATH=/nonexistent
    for value in 10 0 ''; do
        menu
        menu_find 3
        [[ ${M_STATUS[FOUND]} == "info|当前 ${value:-未知}" ]] || fail 'swappiness 值或读取失败回退'
    done
)
(
    source <(sed -n '/^menu() {/,/^}/p' Debian/docker.sh)
    docker_installed() { (( installed )); }
    PATH=/nonexistent
    for installed in 0 1; do
        menu
        menu_find 2
        [[ ${M_HELP[FOUND]} == *默认保留* ]] || fail 'Docker 数据保留'
    done
)
(
    source <(sed -n '/^menu() {/,/^}/p' Debian/singbox.sh)
    sb_installed() { (( installed )); }
    sb_version() { printf '1.0.0'; }
    node_summary() { if (( installed )); then printf 'demo'; fi; }
    PATH=/nonexistent
    for installed in 0 1; do
        menu
        menu_find 6
        [[ ${M_HELP[FOUND]} == *默认保留* ]] || fail 'sing-box 数据保留'
    done
)
(
    source <(sed -n '/^menu() {/,/^}/p' Debian/ssh-keyonly.sh)
    PATH=/nonexistent
    for CONF in "$PWD/.missing-ssh-test-file" "$PWD/tests/submenus.sh"; do
        menu
        menu_find 1
        [[ ${M_HELP[FOUND]} == *保留当前连接* ]] || fail 'SSH 会话提示'
    done
)
(
    source <(sed -n '/^choose_branch() {/,/^}/p' Debian/xanmod-kernel.sh)
    uname() { printf '6.1.0'; }
    PATH=/nonexistent TUI=1 PRETTY_NAME='Debian 12' CPU_LEVEL=x64v2
    choose_branch
    [[ $KERNEL_CHOICE == 0 && ${M_HELP[1]} == *重启* ]] || fail '内核分支选择'
)
for CVE in 2026-98432 2026-99288; do
    (
        source <(sed -n '/^menu() {/,/^}/p' "Debian/cve-$CVE.sh")
        check_state() { CHECK_ROWS=(' 演示'); CHECK_LEVEL=warn CHECK_MSG=待核实; }
        mitigation_loaded() { return 1; }
        syncookies_value() { printf 1; }
        PATH=/nonexistent EXPOSE=unknown EXPOSE_WHY=待核实
        UNIT_FILE='' NFT_FILE='' SYSCTL_FILE='' RXQ_STATE=''
        for CHECK_RC in 0 1 2 3; do
            menu
            menu_find 2
            [[ $CHECK_RC != 1 || ${M_STATUS[FOUND]} == danger\|* ]] || fail '缺少内核升级风险'
        done
    )
done
printf 'PASS 七个独立工具的子菜单、权限提示、卸载保留与 swappiness 回退\n'
(
    source <(sed -n '/^check_build() {/,/^}/p; /^count_on() {/,/^}/p' Debian/clear.sh)
    PATH=/nonexistent
    BANNER_ROWS=(' 演示')
    ITEM_ID=(orphans tmp docker) ITEM_ON=(1 0 0) ITEM_AVAIL=(1 1 0)
    ITEM_TITLE=('不再需要的依赖包' '临时文件' Docker)
    ITEM_INFO=('普通依赖 4 个，约 120M' 50M 未安装)
    ITEM_NOTE=('复核时含旧内核或头文件则跳过整次依赖清理。' '可能误删在用文件，建议服务空闲时执行。默认不选。' '')
    for COLUMNS in 24 36 40 80; do
        LINES=10
        check_build 0
        check_frame 系统清理 0
        [[ $frame == *'[x]'* && $frame == *'[-]'* && $frame == *旧内核* && $frame == *空格* && $frame == *回车* ]] || fail "$frame"
        check_frame 系统清理 1
        [[ $frame == *误删在用文件* ]] || fail '临时文件风险'
    done
)
(
    source <(sed -n '/^motd_cancel() /p; /^motd_install_logo() {/,/^}/p; /^do_motd() {/,/^}/p' menu.sh)
    source <(sed -n '/^do_clear() {/,/^}/p; /^preset_menu() {/,/^}/p; /^do_\(tcpquality\|nodequality\|regioncheck\)() {/,/^}/p' menu.sh)
    lt_run() { [[ $1 == motd.remove-logo ]] || fail '日志操作名错误'; shift; "$@"; }
    status_motd() { MENU_STATUS='off|未安装'; }
    fetch_remote() { fail '触发第三方下载'; }
    run_remote() { fail '执行第三方脚本'; }
    pause() { fail '意外执行功能'; }
    MOTD_DIR=/nonexistent PATH=/nonexistent
    do_clear; do_motd; motd_install_logo
    do_tcpquality; do_nodequality; do_regioncheck
    menu_run() { MENU_CHOICE=5; }
    page() { :; }
    remove_logos() { fail '未确认就删除登录标志'; }
    asked=0
    ask_yn() { [[ $2 == n ]] || fail '删除标志默认应取消'; asked=1; return 1; }
    motd_install_logo
    (( asked == 1 )) || fail '未询问删除标志'
    [[ $LT_LOG_RESULT == cancelled ]] || fail '未记录取消删除标志'
)
printf 'PASS 复选框、窄屏风险、登录标志取消和第三方菜单安全返回\n'
