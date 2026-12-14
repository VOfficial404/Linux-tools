#!/usr/bin/env bash
# 直接测试两种菜单的选择结果，不启动功能或访问实际终端。
set -euo pipefail
cd -- "$(dirname -- "$0")/.."
source lib/menu.sh
term_size() { UI_W=80; }
clear_screen() { :; }
title_line() { TITLE=menu; }
hr() { HR=''; }
menu_line() { LINE=''; }
menu_draw() { :; }
warn() { :; }
sleep() { :; }
menu_reset
for id in 1 8 9 10 18 c 0; do menu_item "$id" "item $id"; done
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
expect_choice 0 18 18446744073709551617 18
expect_choice 1 8 0 8 enter
expect_choice 1 10 0 1 0 enter
expect_choice 1 c c enter
expect_choice 1 18 1 0 1 enter 1 8 enter
expect_choice 1 10 1 0 1 bs enter
expect_choice 1 0 q
printf 'PASS 菜单前导零、超长编号、自定义快捷键和退格\n'
