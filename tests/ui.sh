#!/usr/bin/env bash
# 离线渲染真实主菜单，固定机器状态。既不请求 root，也不执行菜单动作。
set -euo pipefail
cd -- "$(dirname -- "$0")/.."
export NO_COLOR=1
source lib/ui.sh
source lib/input.sh
source lib/menu.sh
source <(sed -n '/^build_main_menu() {/,/^}/p; /^run_feature() {/,/^}/p; /^do_nodequality() {/,/^}/p; /^has_arg() {/,/^}/p' menu.sh)
declare -F has_arg >/dev/null || exit 1
has_arg -d -4 -d sample || exit 1
HAVE_TTY=0
main_header() {
    MENU_SOURCE='整合版  ·  demo'
    MENU_SUMMARY=' 内存 23%   磁盘 18%   负载 0.08   Debian GNU/Linux 12'
    MENU_HEADER=(' Debian GNU/Linux 12' ' 运行 2 天' ' 内存 23%   磁盘 18%' ' 整合版内置')
}
for name in swap kernel ssh_login singbox q go docker motd; do eval "status_$name() { printf 'off|未安装'; }"; done
status_swap() { printf 'on|2.0G · swappiness 10'; }
status_ssh_login() { printf 'warn|键盘交互已开启'; }
hostname() { printf demo; }
fail() { printf 'FAIL 界面 · %s\n' "$*" >&2; exit 1; }
render() {
    COLUMNS=$1 LINES=$2
    build_main_menu
    menu_find "$3" || fail "找不到编号 $3"
    local frame line count=0
    frame=$(menu_draw '' "$FOUND" '' '' | sed -E $'s/\033\\[[0-9;?]*[a-zA-Z]//g')
    while IFS= read -r line; do
        text_width "$line"
        (( WIDTH < COLUMNS )) || fail "${COLUMNS} 列溢出（$WIDTH） $line"
        count=$((count + 1))
    done <<<"$frame"
    (( count <= LINES )) || fail "$count 行 > $LINES"
    [[ $frame == *"$G_SEL $(printf '%2s' "$3") "* ]] || fail '选中项不可见'
    if (( COLUMNS == 24 )); then [[ $frame == *会上传结果* ]] || fail '窄屏丢失上传警告'; fi
    if (( COLUMNS == 80 && LINES == 24 )); then
        [[ $frame == *系统清理* && $frame == *流媒体解锁检测* && $frame == *会上传结果* && $frame == *退出工具箱* ]] || fail '标准窗口没有显示所有项目'
    fi
    if [[ ${1:-} == 80 && ${SHOW_MENU:-0} == 1 ]]; then printf '%s\n' "$frame"; fi
}
render 80 24 1
render 36 10 16
render 24 7 15
render 64 16 9
render 120 40 2
(
    COLUMNS=80 LINES=24
    menu_reset
    menu_item 0 '返回主菜单'
    menu_line 0 1
    text_width "$LINE"
    (( WIDTH < COLUMNS )) || fail '无状态的子菜单项会折行'
)
[[ ${M_KEY[*]} == ' 1 2 3 4 5 6 7 8  9 10 11 12 13  14 15 16 0' ]] || fail '主菜单项目与顺序'
for id in 17 18; do
    if menu_find "$id"; then fail "多出编号 $id"; fi
    rc=0; run_feature "$id" || rc=$?
    [[ $rc == 2 ]] || fail "移除的编号 $id 仍可调用"
done
for script in menu.sh linux-tools.sh; do
    if grep -Eqi 'do_(installnet|reinstall)|installnet[.]sh|reinstall[.]sh|dd_(confirm|ready)|setdisk|target-disk|netboot[.]xyz|重装系统' "$script"; then fail "$script 仍有旧入口"; fi
done
menu_find 1; menu_jump "$FOUND" 1; [[ ${M_KEY[MOVED]} == 9 ]] || fail '下一组'
menu_find 1; menu_jump "$FOUND" -1; [[ ${M_KEY[MOVED]} == 14 ]] || fail '上一组'
read_key() { KEY=r; }
TUI=1
menu_run '' 0 12 >/dev/null
[[ $MENU_REFRESH == 1 && $MENU_CHOICE == 12 ]] || fail '刷新时丢失当前选择'
TUI=0
read_tty() { IFS= read -r READ_LINE; }
frame=$(menu_run '' 0 <<<$'?15\nq')
[[ $frame == *nodequality.com* && $frame != *$'\033'* ]] || fail '普通模式说明或控制字符'
(
    preset_menu() { ARGS=(); }
    ask_yn() { [[ $2 == n ]] || exit 41; return 1; }
    fetch_remote() { printf 'unexpected download\n' >&2; return 1; }
    pause() { exit 42; }
    do_nodequality
)
# Go 同版本重试时修复缺失路径文件，并保留已有自定义内容。
(
    source <(sed -n '/^ensure_go_profile() {/,/^}/p' Debian/golong.sh)
    sandbox=$(mktemp -d "$PWD/.profile-check.XXXXXXXX")
    trap 'rm -rf -- "$sandbox"' EXIT
    INSTALL_DIR=$sandbox PROFILE_SNIPPET=$sandbox/go.sh
    ensure_go_profile
    grep -qF '/usr/local/go/bin' "$PROFILE_SNIPPET"
    printf 'custom\n' > "$PROFILE_SNIPPET"
    ensure_go_profile >/dev/null
    [[ $(cat "$PROFILE_SNIPPET") == custom ]]
)
printf 'PASS 主菜单编号、窄屏、分组、刷新、普通模式、上传确认及 Go 配置修复\n'
