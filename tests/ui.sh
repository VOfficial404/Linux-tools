#!/usr/bin/env bash
# 用固定主机状态渲染菜单。不执行任何菜单业务。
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
    MENU_SOURCE=整合版 MENU_HOST=demo MENU_OS='Debian 12'
    MENU_SUMMARY=' 内存 23%     磁盘 18%     负载 0.08'
    MENU_HEADER=(' 内存  1G/4G    磁盘  9G/50G' ' 内核  6.1.0  x86_64    运行 2 天' ' 整合版内置')
}
for name in kernel singbox q go docker motd; do eval "status_$name() { MENU_STATUS='off|未安装'; }"; done
status_swap() { MENU_STATUS="on|2.0G $G_DOT swappiness 10"; }
status_ssh_login() { MENU_STATUS='warn|键盘交互已开启'; }
fail() { printf 'FAIL 界面 · %s\n' "$*" >&2; exit 1; }

# 使用真实绘制函数，逐行验证输出。保留未知控制序列，防止把异常输出过滤掉。
render() {
    COLUMNS=$1 LINES=$2
    local pick=$3 line count=0 marker n
    menu_find "$pick" || fail "找不到编号 $pick"
    frame=$(menu_draw '' "$FOUND" '' '')
    frame=${frame#$'\033[H'}; frame=${frame%$'\033[J'}; frame=${frame//"$EL"/}
    [[ $frame != *$'\033'* ]] || fail '无色模式包含额外控制码'
    while IFS= read -r line; do
        text_width "$line"
        (( WIDTH < COLUMNS )) || fail "${COLUMNS} 列溢出（$WIDTH） $line"
        count=$((count + 1))
    done <<<"$frame"
    (( count <= LINES )) || fail "$count 行 > $LINES"
    printf -v marker '%s %2s ' "$G_SEL" "$pick"
    [[ $frame == *"$marker"* ]] || fail "${COLUMNS}×${LINES} 选中项 $pick 不可见"
    if (( LINES <= 16 )); then
        [[ ${frame%%$'\n'*} == *" $pick/16" ]] || fail "错误位置 $pick ${frame%%$'\n'*}"
    fi
    if (( pick == 15 )); then
        [[ $frame == *'上传 IP 和结果'* ]] || fail "${COLUMNS} 列丢失上传范围"
        n=${frame#*上传 IP 和结果}; [[ $n != *'上传 IP 和结果'* ]] || fail '重复上传警告'
    fi
    if (( COLUMNS == 80 && LINES == 24 )); then
        (( count == 24 )) || fail "标准窗口实际 $count 行"
        for n in "${!M_KIND[@]}"; do
            if [[ ${M_KIND[n]} == I ]]; then [[ $frame == *"${M_TITLE[n]}"* ]] || fail "漏显 ${M_TITLE[n]}"; fi
        done
        [[ $frame == *'0/q 退出'* && $frame != *'退出工具箱'* && $frame != *"$G_HR$G_HR$G_HR"* ]] || fail '退出键或分组格式异常'
    fi
    if (( COLUMNS <= 36 )); then
        [[ $frame != *"$G_MORE"* ]] || fail "${COLUMNS} 列第 $pick 项仍有截断 $frame"
    fi
    if [[ ${SHOW_MENU:-0} == 1 && $1:$2:$3 == 80:24:1 ]] || [[ ${SHOW_MENU:-0} == compact && $1:$2:$3 == 36:10:15 ]]; then
        printf '%s\n' "$frame"
    fi
}
COLUMNS=80 LINES=24
build_main_menu
[[ ${M_KEY[*]} == ' 1 2 3 4 5 6 7 8  9 10 11 12 13  14 15 16' && $MENU_COUNT == 16 ]] || fail '主菜单项目与顺序'
for size in 24:6 24:7 32:9 36:10 47:12 48:16 64:16 80:24 120:40; do
    for (( pick=1; pick<=16; pick++ )); do render "${size%:*}" "${size#*:}" "$pick"; done
done
printf 'PASS 16 项逐项渲染，9 种尺寸，144 帧，含位置、宽高、风险与底栏\n'
(
    COLUMNS=80 LINES=24
    MENU_PREVIEW=1 MENU_ALERT=" $G_WARN 容器内核和 Swap 受限"
    MENU_HOST='a-very-long-host-name-for-testing-that-does-not-fit-in-the-title.example.invalid'
    render 80 24 12
    [[ ${frame%%$'\n'*} == *只读预览* && $frame == *Swap\ 受限* ]] || fail '长主机名遮挡提示'
    MENU_HOST=demo MENU_ALERT=''
    render 24 7 15
    [[ $frame == *只读预览* ]] || fail '极窄屏预览标识丢失'
)
(
    # 用可见的边界验证反色只跨一整段，包含状态且没有提前重置。
    COLUMNS=80 LINES=24; term_size
    REV='<选择>'; CYAN=''; NC='</>'; BOLD=''; YELLOW='<警示>'
    menu_find 15; menu_line "$FOUND" 1
    [[ $LINE == '<选择>'*'</>' ]] || fail '反色边界不完整'
    body=${LINE#<选择>}; body=${body%</>}
    [[ $body != *'</>'* && $body != *'<警示>'* && $body == *"$G_WARN 上传 IP 和结果"* ]] || fail '反色中途切换或警示消失'
    text_width "$body"; (( WIDTH == 79 )) || fail "高亮宽度 $WIDTH"
)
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
menu_find 16; menu_move "$FOUND" 1; [[ ${M_KEY[MOVED]} == 1 ]] || fail '末项应回到第一项'
read_key() { KEY=r; }
COLUMNS=80 LINES=24 TUI=1
menu_run '' 0 12 >/dev/null
[[ $MENU_REFRESH == 1 && $MENU_CHOICE == 12 ]] || fail '刷新时丢失当前选择'
TUI=0
read_tty() { IFS= read -r READ_LINE; }
frame=$(menu_run '' 0 <<<$'?15\n?7\nq')
[[ $frame == *nodequality.com* && $frame == *CVE-2026-98432* && $frame != *$'\033'* ]] || fail '普通模式说明或控制字符'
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
printf 'PASS 高亮、分组、刷新、普通模式、上传确认及 Go 配置修复\n'
