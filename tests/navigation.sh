#!/usr/bin/env bash
# 直接测试两种菜单的选择结果，不启动功能或访问实际终端。
set -euo pipefail
cd -- "$(dirname -- "$0")/.."
export NO_COLOR=1
source lib/ui.sh
source lib/menu.sh
HAVE_TTY=0 COLUMNS=80 LINES=24
clear_screen() { :; }
menu_draw() { :; }
warn() { :; }
sleep() { :; }
menu_reset
for id in 1 8 9 10 16 c 0; do menu_item "$id" "item $id"; done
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
    [[ $MENU_CHOICE == "$expected" ]] || {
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
# 非法前缀和详情页面都不能在连续回车后偷偷返回第一位的操作。
menu_reset
for id in 1 2 3 4 5 0; do menu_item "$id" "item $id"; done
help_seen=0
menu_help() { help_seen=$(( help_seen + 1 )); }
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
printf 'PASS 菜单前导零、超长编号、无效输入防误选、详情、退出和退格\n'
