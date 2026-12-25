#!/usr/bin/env bash
# 直接测试两种菜单的选择结果，不启动功能或访问实际终端。
set -euo pipefail
cd -- "$(dirname -- "$0")/.."
export NO_COLOR=1
source lib/ui.sh
source lib/menu.sh
HAVE_TTY=0 COLUMNS=80 LINES=24
clear_screen() { :; }
# 在同一进程中预热缓存，对比移动、改状态和缩放后的完整帧。
(
    menu_reset
    menu_item 1 第一项
    menu_item 2 第二项 'warn|上传 IP 和结果到外部网站' 说明
    menu_item 3 第三项 'off|未安装'
    REV='<选中>'; NC='</>'
    check_frame() {
        local warm cold
        warm=$(menu_draw test "$1" '' '')
        cold=$(M_LINE_KEYS=(); menu_draw test "$1" '' '')
        [[ $warm == "$cold" && $warm == *"$REV $G_SEL  $(( $1 + 1 )) "* && $warm == *"$G_WARN"* ]]
        [[ $warm == *"$2"* ]]
        menu_draw test "$1" '' '' >/dev/null
    }
    menu_draw test 0 '' '' >/dev/null
    check_frame 1 未安装
    M_STATUS[2]='on|已安装'; M_TITLE[2]=新名称
    check_frame 0 已安装
    COLUMNS=24
    check_frame 0 第三项
    check_frame 1 '上传 IP 和结果'
    M_SHORT[2]=短名
    check_frame 0 短名
    COLUMNS=80
    check_frame 1 新名称
    menu_reset
    [[ ${#M_LINE_CACHE[@]} == 0 ]]
)
menu_draw() { :; }
warn() { :; }
sleep() { :; }
menu_reset
for id in {1..16} c 0; do menu_item "$id" "item $id"; done
help_seen=0
menu_details() { help_seen=$(( help_seen + 1 )); }
menu_help() { menu_details "$1"; }
read_key() {
    (( pos < ${#keys[@]} )) || return 1
    KEY=${keys[pos++]}
}
read_tty() {
    (( pos < ${#keys[@]} )) || return 1
    READ_LINE=${keys[pos++]}
}
expect_choice() {
    local TUI=$1 expected=$2 pos=0
    shift 2
    local keys=("$@")
    menu_run test 0 >/dev/null
    [[ $MENU_CHOICE == "$expected" && $pos == "${#keys[@]}" ]] || {
        printf 'FAIL TUI=%s %s 得到 %s，预期 %s\n' "$TUI" "$*" "$MENU_CHOICE" "$expected" >&2
        return 1
    }
}
expect_choice 0 8 08
expect_choice 0 9 009
expect_choice 0 10 010
expect_choice 0 c C
expect_choice 0 16 18446744073709551617 16
expect_choice 1 8 0 8 enter
expect_choice 1 10 0 1 0 enter
expect_choice 1 c c enter
expect_choice 1 16 1 0 1 enter 1 6 enter
expect_choice 1 10 1 0 1 bs enter
expect_choice 1 0 q
# 尾号 15、9 和去掉前导零后的编号都存在，必须等到重新输入才可执行。
for number in 123456789012315 12345678901239 0000000000008 0000000000000; do
    digits=()
    for (( i=0; i<${#number}; i++ )); do digits+=("${number:i:1}"); done
    expect_choice 0 16 "$number" '' "?$number" '?' 16
    expect_choice 1 16 "${digits[@]}" enter enter help enter 1 6 enter
    expect_choice 1 8 "${digits[@]}" help esc 0 8 enter
done
[[ $help_seen == 0 ]]
expect_choice 0 8 000000000008
expect_choice 1 8 0 0 0 0 0 0 0 0 0 0 0 8 enter
# 非法前缀和详情页面都不能在连续回车后偷偷返回第一位的操作。
menu_reset
for id in 1 2 3 4 5 0; do menu_item "$id" "item $id"; done
expect_choice 1 0 5 9 help enter q
expect_choice 1 0 5 9 enter enter q
expect_choice 1 3 5 9 enter 3 enter
expect_choice 1 1 5 9 esc enter
[[ $help_seen == 0 ]]
expect_choice 1 0 5 help esc
[[ $help_seen == 1 ]]
# 0 在主菜单只放在底栏，仍接受数字、回车与前导零。
menu_reset
for id in 1 9 12 16; do menu_item "$id" "item $id"; done
root_choice() {
    local TUI=$1 expected=$2 pos=0
    shift 2
    local keys=("$@")
    menu_run '' 0 >/dev/null
    [[ $MENU_CHOICE == "$expected" && $pos == "${#keys[@]}" ]]
}
root_choice 1 0 0 enter
root_choice 1 0 0 0 enter
root_choice 1 9 0 9 enter
root_choice 1 0 1 7 enter enter q
root_choice 1 16 end enter
root_choice 1 1 end down enter
root_choice 0 0 00
root_choice 0 0 17 18 0
root_choice 0 9 0000000000000 09
root_choice 1 9 0 0 0 0 0 0 0 0 0 0 0 0 0 enter 0 9 enter
root_choice 1 9 1 2 3 4 5 6 7 8 9 0 1 2 3 down enter
printf 'PASS 连续绘制、动态状态、窄屏风险和选中样式\n'
printf 'PASS 菜单前导零、超长编号、无效输入防误选、详情、退出和退格\n'
