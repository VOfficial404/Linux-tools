#!/bin/bash
# 由 build.sh 生成，请修改 src/xanmod-kernel.sh 和 lib/ 下的公共库。

# XanMod 内核安装脚本
# 适用于 Debian 12+ (bookworm, trixie, sid)
#
# 先选好内核分支，再开始修改系统：没有 swap 时建 1G swap、可选升级系统、
# 导入 XanMod 密钥和软件源、按 CPU 微架构级别安装内核、写入网络优化参数。

# 启用严格错误检查
set -euo pipefail

# >>> lib/ui.sh >>>
# 终端外观与提问（由 build.sh 从 lib/ui.sh 同步到各脚本，要修改请改 lib/ui.sh 再运行 bash build.sh）。
# 每个脚本都要能单独下载运行，所以各自带一份。
if [[ -t 1 && ${TERM:-dumb} != dumb && -z ${NO_COLOR:-} && ${LT_PLAIN:-0} != 1 ]]; then
    BOLD=$'\033[1m'; DIM=$'\033[2m'; REV=$'\033[7m'; RED=$'\033[31m'; GREEN=$'\033[32m'
    YELLOW=$'\033[33m'; CYAN=$'\033[36m'; NC=$'\033[0m'
else
    BOLD=''; DIM=''; REV=''; RED=''; GREEN=''; YELLOW=''; CYAN=''; NC=''
fi
EL=$'\033[K'

# 按 UTF-8 计算中文的显示宽度。当前 locale 不是 UTF-8 时，只给本脚本自己换成 C.UTF-8
# （不导出，调用的其他程序不受影响）；还不行就退回 ASCII 字符。LT_ASCII=1 强制用 ASCII
_probe='中'
if (( ${#_probe} != 1 )) && [[ -z ${LC_ALL:-} ]]; then
    { LC_ALL=C.UTF-8; } 2>/dev/null
    export -n LC_ALL
fi
UNICODE=0; UTF8=0
(( ${#_probe} == 1 )) && UTF8=1
(( UTF8 )) && [[ ${LT_ASCII:-0} != 1 ]] && UNICODE=1
unset _probe

if (( UNICODE )); then
    G_HR='─'; G_SEL='▸'; G_ON='●'; G_OFF='○'; G_WARN='▲'; G_OK='✓'; G_ERR='✗'
    G_BAR='█'; G_BAR0='░'; G_DOT='·'; G_MORE='…'; G_UPDN='↑↓'; G_UP='↑'; G_DOWN='↓'; G_LOGO='◆'; G_ARROW='›'
else
    G_HR='-'; G_SEL='>'; G_ON='*'; G_OFF='o'; G_WARN='!'; G_OK='+'; G_ERR='x'
    G_BAR='#'; G_BAR0='.'; G_DOT='|'; G_MORE='..'; G_UPDN='Up/Down'; G_UP='^'; G_DOWN='v'; G_LOGO='#'; G_ARROW='>'
fi

info() { printf '%s\n' "$*"; }
ok()   { printf ' %s%s%s %s\n' "$GREEN" "$G_OK" "$NC" "$*"; }
warn() { printf ' %s%s %s%s\n' "$YELLOW" "$G_WARN" "$*" "$NC" >&2; }
die()  { printf ' %s%s %s%s\n' "$RED" "$G_ERR" "$*" "$NC" >&2; exit 1; }
# step <文字>：一个处理步骤开始，如「正在下载 ...」
step() { printf ' %s%s%s %s\n' "$CYAN" "$G_SEL" "$NC" "$*"; }

clear_screen() { (( ${TUI:-0} )) && printf '\033[H\033[2J'; return 0; }

# ---- 排版：中文按 2 列计算宽度，结果放进全局变量，避免反复开子进程 ----
# text_width <文本>：显示宽度放进 WIDTH。文本里不能带颜色代码
text_width() {
    local s=$1 i cp
    WIDTH=${#s}
    (( UTF8 )) || return 0
    [[ $s == *[![:ascii:]]* ]] || return 0
    for (( i = 0; i < ${#s}; i++ )); do
        printf -v cp '%d' "'${s:i:1}"
        if (( (cp >= 0x1100 && cp <= 0x115f) || (cp >= 0x2e80 && cp <= 0xa4cf && cp != 0x303f) ||
              (cp >= 0xac00 && cp <= 0xd7a3) || (cp >= 0xf900 && cp <= 0xfaff) ||
              (cp >= 0xfe30 && cp <= 0xfe4f) || (cp >= 0xff00 && cp <= 0xff60) ||
              (cp >= 0xffe0 && cp <= 0xffe6) || (cp >= 0x1f300 && cp <= 0x1faff) ||
              (cp >= 0x20000 && cp <= 0x3fffd) )); then
            WIDTH=$(( WIDTH + 1 ))
        fi
    done
}

# fit <文本> <最大宽度>：超出时截断并加省略号，结果放进 FIT，宽度放进 WIDTH
fit() {
    local s=$1 max=$2 i c out='' w=0 mw=${#G_MORE}
    text_width "$s"
    (( WIDTH <= max )) && { FIT=$s; return; }
    if (( max <= mw )); then FIT=''; WIDTH=0; return; fi
    for (( i = 0; i < ${#s}; i++ )); do
        c=${s:i:1}
        text_width "$c"
        (( w + WIDTH + mw > max )) && break
        out+=$c
        (( w += WIDTH ))
    done
    FIT=$out$G_MORE
    WIDTH=$(( w + mw ))
}

# pad <宽度>：空格放进 PAD
pad() { local n=$1; (( n < 0 )) && n=0; printf -v PAD '%*s' "$n" ''; }

# hr <宽度>：一条暗色横线放进 HR
hr() { local n=$1; (( n < 0 )) && n=0; printf -v HR '%*s' "$n" ''; HR="$DIM${HR// /$G_HR}$NC"; }

# 状态统一写成 "级别|文字"。级别：on 正常、warn 注意、danger 危险、off 未安装、info 说明
# badge <状态> [最大宽度]：彩色状态放进 BADGE
badge() {
    local level text max=${2:-200} g c
    BADGE=''
    [[ -n $1 ]] || return 0
    if [[ $1 == *'|'* ]]; then level=${1%%|*}; text=${1#*|}; else level=info; text=$1; fi
    case $level in
        on)     g=$G_ON;   c=$GREEN ;;
        warn)   g=$G_WARN; c=$YELLOW ;;
        danger) g=$G_WARN; c=$RED ;;
        off)    g=$G_OFF;  c=$DIM ;;
        *)      g=' ';     c=$DIM ;;
    esac
    (( max > 2 )) || return 0
    fit "$text" $(( max - 2 ))
    BADGE="$c$g $FIT$NC"
}

# 窄窗口也按实际列数裁剪，末列留空，避免 SSH 终端自动换行。
term_size() {
    local r='' c=''
    if (( ${HAVE_TTY:-0} )); then
        read -r r c < <(stty size 2>/dev/null </dev/tty) || :
    fi
    [[ $r =~ ^[1-9][0-9]{0,3}$ ]] || r=${LINES:-24}
    [[ $c =~ ^[1-9][0-9]{0,3}$ ]] || c=${COLUMNS:-80}
    [[ $r =~ ^[1-9][0-9]{0,3}$ ]] || r=24
    [[ $c =~ ^[1-9][0-9]{0,3}$ ]] || c=80
    TERM_ROWS=$r; TERM_COLS=$c
    UI_W=$(( c - 1 )); (( UI_W > 96 )) && UI_W=96
    TITLE_W=$(( UI_W * 2 / 5 )); (( TITLE_W > 28 )) && TITLE_W=28
    return 0
}

# 传入已经上色的说明行时，优先保留原样。只有溢出时才去掉颜色后截断。
fit_line() {
    local text=$1 plain=$1 re=$'\033''\[[0-9;]*m' max=${2:-$UI_W}
    while [[ $plain =~ $re ]]; do plain=${plain/"${BASH_REMATCH[0]}"/}; done
    fit "$plain" "$max"
    if [[ $plain == "$FIT" ]]; then FIT=$text; fi
    return 0
}

title_line() {
    local label=${1:-${MENU_SOURCE:-系统工具}}
    fit_line "$label" $(( ${UI_W:-78} - 18 ))
    TITLE=" $CYAN$G_LOGO$NC ${BOLD}Linux-tools$NC"
    [[ -z $FIT ]] || TITLE+=" $DIM$G_ARROW$NC $BOLD$FIT$NC"
    return 0
}

# page <位置>：清屏，画出页面标题，用在每个功能开始时
page() {
    clear_screen
    term_size
    title_line "$1"
    hr "$UI_W"
    printf '%s\n%s\n\n' "$TITLE" "$HR"
}

# section <标题>：页面里的小标题，后面跟一条横线
section() {
    term_size
    text_width "$1"
    hr $(( UI_W - WIDTH - 2 ))
    printf '\n %s%s%s %s\n' "$BOLD" "$1" "$NC" "$HR"
}

# kv <标签> <内容> [标签宽度]：一行 " 标签  内容"，标签暗色、按宽度对齐（内容可以带颜色），
# 结果放进 KV；标签宽度默认 KV_W（8 列，即 4 个汉字）
kv() {
    text_width "$1"
    pad $(( ${3:-${KV_W:-8}} - WIDTH ))
    KV=" $DIM$1$NC$PAD  $2"
}
# <<< lib/ui.sh <<<
# >>> lib/input.sh >>>
# 提问使用控制终端，保留标准输入给脚本和管道。空行和 EOF 是两种操作。
HAVE_TTY=0
{ : </dev/tty; } 2>/dev/null && HAVE_TTY=1
TUI=0
if (( HAVE_TTY )) && [[ -t 1 && ${TERM:-dumb} != dumb && ${LT_PLAIN:-0} != 1 ]]; then
    TUI=1
fi
BACK_LABEL='退出'
[[ ${LT_FROM_MENU:-0} == 1 ]] && BACK_LABEL='返回主菜单'

read_tty() {
    local p=$1 e=()
    READ_LINE=''
    (( HAVE_TTY )) || return 1
    if [[ ${2:-} == hidden ]]; then
        local rc=0
        IFS= read -rs -p "$p" READ_LINE </dev/tty || rc=$?
        printf '\n' >&2
        return "$rc"
    fi
    if [[ ${TERM:-dumb} != dumb && ${LT_PLAIN:-0} != 1 ]]; then
        e=(-e)
        # 让 readline 正确计算带颜色的提示宽度。
        [[ $p != *$'\033'* ]] || p=$(printf '%s' "$p" | sed $'s/\033\\[[0-9;]*m/\001&\002/g')
    fi
    read -r "${e[@]}" -p "$p" READ_LINE </dev/tty
}

# 明确指定自动模式时才使用默认答案。交互读取中断不等同于按回车。
ask_yn() {
    local prompt=$1 def=$2 hint='y/N' reply
    [[ $def == y ]] && hint='Y/n'
    if (( ${ASSUME_YES:-0} )); then
        [[ $def == y ]]
        return
    fi
    while true; do
        read_tty " $YELLOW?$NC $prompt ${DIM}[$hint]$NC " || return 1
        reply=${READ_LINE:-$def}
        case ${reply,,} in
            y|yes|是) return 0 ;;
            n|no|否) return 1 ;;
        esac
        printf '   %s请输入 y 或 n，回车选择 %s。%s\n' "$YELLOW" "$def" "$NC" >&2
    done
}

# ask_value <提示> <默认值> <正则> [格式说明]：成功只输出值，中断返回 2。
ask_value() {
    local prompt=$1 def=$2 re=$3 reply shown='' mode=${5:-}
    [[ -z $def || $mode == hidden ]] || shown=" ${DIM}[$def]$NC"
    while true; do
        read_tty " $YELLOW?$NC $prompt$shown: " "$mode" || return 2
        reply=${READ_LINE:-$def}
        if [[ $reply =~ $re ]]; then
            printf '%s' "$reply"
            return 0
        fi
        printf '   %s%s%s\n' "$YELLOW" "${4:-输入无效，请检查格式后重试。}" "$NC" >&2
    done
}

pause() { printf '\n'; read_tty " ${DIM}按回车返回${NC} " || true; }
# <<< lib/input.sh <<<

# >>> lib/menu.sh >>>
# menu_reset → menu_group / menu_item → menu_run <位置> <返回键> [默认编号]。
# 列表位置与实际编号分开，分组、分隔行不会改变快捷键。
menu_reset() {
    M_KIND=(); M_KEY=(); M_TITLE=(); M_STATUS=(); M_HELP=()
    MENU_HEADER=(); MENU_HINT=''; MENU_HAS_HELP=0; MENU_TOP=0
    MENU_SOURCE=''; MENU_SUMMARY=''; MENU_REFRESH=0
    term_size
}
menu_group() {
    M_KIND+=(H); M_KEY+=(''); M_TITLE+=("$1"); M_STATUS+=("${2:-}"); M_HELP+=('')
}
menu_blank() { M_KIND+=(B); M_KEY+=(''); M_TITLE+=(''); M_STATUS+=(''); M_HELP+=(''); }
menu_item() {
    M_KIND+=(I); M_KEY+=("$1"); M_TITLE+=("$2"); M_STATUS+=("${3:-}"); M_HELP+=("${4:-}")
    [[ -z ${4:-} ]] || MENU_HAS_HELP=1
}

# 紧凑布局中把位置留给功能名称。状态图标和选中箭头在关闭颜色后依然有效。
menu_line() {
    local i=$1 sel=$2 num title w=$TITLE_W detail gap=2 marker=' ' style=''
    case ${M_KIND[i]} in
        B) LINE=''; return ;;
        H)
            fit "${M_TITLE[i]}" $(( UI_W - 3 )); w=$(( WIDTH + 2 ))
            LINE=" $CYAN$BOLD$FIT$NC "
            if [[ -n ${M_STATUS[i]} ]] && (( UI_W - w > 14 )); then
                fit "${M_STATUS[i]}" $(( UI_W - w - 3 ))
                LINE+="$DIM$FIT$NC "; w=$(( w + WIDTH + 1 ))
            fi
            hr $(( UI_W - w )); LINE+=$HR
            return ;;
    esac
    (( UI_W < 48 )) && gap=1
    if [[ -z ${M_STATUS[i]} ]] || (( UI_W < 30 )); then w=$(( UI_W - 6 - gap )); fi
    fit "${M_TITLE[i]}" "$w"; title=$FIT
    pad $(( w - WIDTH )); title+=$PAD
    printf -v num '%2s' "${M_KEY[i]}"
    badge "${M_STATUS[i]}" $(( UI_W - w - 6 - gap ))
    detail=$BADGE
    if (( sel )); then marker=$G_SEL; style=$REV$BOLD; fi
    pad "$gap"
    LINE=" $CYAN$marker $style$num$NC $style$title$NC$PAD$detail"
}

menu_find() {
    local i key=${1,,}
    # 用字符串去掉前导零，避免八进制和超长整数回绕。
    if [[ $key =~ ^0+([1-9][0-9]*|0)$ ]]; then key=${BASH_REMATCH[1]}; fi
    for (( i = 0; i < ${#M_KIND[@]}; i++ )); do
        if [[ ${M_KIND[i]} == I && ${M_KEY[i]} == "$key" ]]; then FOUND=$i; return 0; fi
    done
    return 1
}

# 将所有动态行限制在一行内，避免窄窗口换行把操作栏挤出屏幕。
menu_draw() {
    local crumb=$1 sel=$2 buf=$3 msg=$4 n=${#M_KIND[@]} out='' i end h caption='' hint lead
    local -a headers=("${MENU_HEADER[@]}")
    term_size
    local room=$(( TERM_ROWS - 2 - MENU_HAS_HELP ))
    if [[ -z $crumb && -n $MENU_SUMMARY ]] && (( room < n + ${#headers[@]} )); then
        headers=("$MENU_SUMMARY")
    fi
    local hdr=${#headers[@]}
    (( hdr > room - 3 )) && hdr=$(( room - 3 ))
    (( hdr < 0 )) && hdr=0
    h=$(( room - hdr )); (( h > n )) && h=$n; (( h < 1 )) && h=1
    # 选中首项时尽量保留它上面的组名。滚回较大的窗口时消除底部空白。
    (( sel < MENU_TOP )) && MENU_TOP=$sel
    if (( MENU_TOP > 0 && sel - MENU_TOP + 1 < h )) && [[ ${M_KIND[MENU_TOP-1]} == H ]]; then
        MENU_TOP=$(( MENU_TOP - 1 ))
    fi
    (( sel >= MENU_TOP + h )) && MENU_TOP=$(( sel - h + 1 ))
    (( MENU_TOP > n - h )) && MENU_TOP=$(( n - h ))
    (( MENU_TOP < 0 )) && MENU_TOP=0
    end=$(( MENU_TOP + h ))
    if (( h < n )); then
        (( MENU_TOP > 0 )) && caption+="$G_UP "
        caption+="$(( MENU_TOP + 1 ))-$end/$n"
        (( end < n )) && caption+=" $G_DOWN"
    elif [[ -z $crumb && $UI_W -gt 50 ]]; then
        caption='Tab 切换分组'
    fi
    title_line "$crumb"
    text_width "$caption"; local cw=$WIDTH
    fit_line "$TITLE" $(( UI_W - cw - 1 ))
    lead=$FIT; pad $(( UI_W - WIDTH - cw - 1 ))
    out=$'\033[H'"$lead$PAD$DIM$caption$NC$EL"$'\n'
    for (( i = 0; i < hdr; i++ )); do
        fit_line "${headers[i]}"; out+="$FIT$EL"$'\n'
    done
    for (( i = MENU_TOP; i < end; i++ )); do
        menu_line "$i" $(( i == sel )); out+="$LINE$EL"$'\n'
    done
    if (( MENU_HAS_HELP )); then
        local note=${M_HELP[sel]:-${M_TITLE[sel]}}
        if (( UI_W < 48 )) && [[ ${M_STATUS[sel]} == warn\|* || ${M_STATUS[sel]} == danger\|* ]]; then
            note="$G_WARN ${M_STATUS[sel]#*|}  $note"
        fi
        fit_line "$note" $(( UI_W - 3 ))
        out+=" $CYAN$G_ARROW$NC $FIT$EL"$'\n'
    fi
    if [[ -n $msg ]]; then
        hint="$RED$G_ERR $msg$NC"
    elif [[ -n $buf ]]; then
        hint="编号 $BOLD$CYAN$buf$NC  Enter 确认  Esc 清除"
    elif [[ -n $MENU_HINT ]]; then
        hint=$MENU_HINT
        if [[ $crumb == 系统清理 && $UI_W -lt 60 ]]; then hint="${MENU_HINT%% 项*} 项  空格选  回车确认  q 退出"; fi
    elif [[ -z $crumb ]]; then
        hint="$G_UPDN 选择   编号直达   Enter 打开   r 刷新   q 退出"
        (( UI_W < 55 )) && hint='回车打开  q 退出  r 刷新  Tab 换组'
    else
        hint="$G_UPDN 选择   Enter 确认   Esc 返回"
        (( UI_W < 40 )) && hint='回车确认  Esc 返回'
    fi
    fit_line "$hint" $(( UI_W - 1 ))
    printf '%s %s%s%s%s\033[J' "$out" "$DIM" "$FIT" "$NC" "$EL"
}

read_key() {
    local k='' c='' seq=''
    IFS= read -rsn1 k </dev/tty || return 1
    case $k in
        $'\e')
            if ! IFS= read -rsn1 -t 0.05 c </dev/tty; then KEY=esc; return 0; fi
            if [[ $c == '[' || $c == O ]]; then
                while IFS= read -rsn1 -t 0.05 c </dev/tty; do
                    seq+=$c
                    [[ $c == [A-Za-z~] ]] && break
                done
            fi
            case $seq in
                A) KEY=up ;; B) KEY=down ;; D) KEY=esc ;; Z) KEY=backtab ;;
                H|1~|7~) KEY=home ;; F|4~|8~) KEY=end ;;
                5~) KEY=pgup ;; 6~) KEY=pgdn ;; *) KEY=none ;;
            esac ;;
        '') KEY=enter ;;
        $'\t') KEY=tab ;;
        ' ') KEY=space ;;
        $'\x7f'|$'\b') KEY=bs ;;
        k|K) KEY=up ;; j|J) KEY=down ;; q|Q) KEY=q ;;
        [a-zA-Z0-9]) KEY=${k,} ;; *) KEY=none ;;
    esac
}

menu_move() {
    local i=$1 step=$2 n=${#M_KIND[@]} dir=1 k
    (( step < 0 )) && { dir=-1; step=$(( -step )); }
    for (( k = 0; k < step; k++ )); do
        i=$(( (i + dir + n) % n ))
        while [[ ${M_KIND[i]} != I ]]; do i=$(( (i + dir + n) % n )); done
    done
    MOVED=$i
}

# 正反向跳到相邻分组的第一个可选项，子菜单没有组标题时保持原位。
menu_jump() {
    local sel=$1 dir=$2 n=${#M_KIND[@]} i owner=-1 k
    MOVED=$sel
    for (( i=sel; i>=0; i-- )); do
        if [[ ${M_KIND[i]} == H ]]; then owner=$i; break; fi
    done
    for (( k=1; k<=n; k++ )); do
        i=$(( (owner + dir*k + 2*n) % n ))
        if [[ ${M_KIND[i]} == H ]]; then menu_move "$i" 1; return; fi
    done
    return 0
}

menu_run() {
    local crumb=$1 back=$2 def=${3:-} sel=-1 i buf='' msg='' n=${#M_KIND[@]} old_int
    MENU_CHOICE=$back
    for (( i = 0; i < n; i++ )); do
        [[ ${M_KIND[i]} == I ]] || continue
        (( sel < 0 )) && sel=$i
        [[ -n $def && ${M_KEY[i]} == "$def" ]] && { sel=$i; break; }
    done
    (( sel >= 0 )) || return 0
    if (( ! TUI || ${TERM_COLS:-80} < 24 || ${TERM_ROWS:-24} < 6 )); then
        menu_plain "$crumb" "$back"; return
    fi
    old_int=$(trap -p INT)
    trap 'printf "\033[?25h\n"; exit 130' INT
    MENU_TOP=0
    clear_screen
    printf '\033[?25l'
    while true; do
        menu_draw "$crumb" "$sel" "$buf" "$msg"
        msg=''
        read_key || break
        case $KEY in
            up)   menu_move "$sel" -1; sel=$MOVED; buf='' ;;
            down) menu_move "$sel" 1; sel=$MOVED; buf='' ;;
            pgup) menu_move "$sel" -5; sel=$MOVED; buf='' ;;
            pgdn) menu_move "$sel" 5; sel=$MOVED; buf='' ;;
            tab) menu_jump "$sel" 1; sel=$MOVED; buf='' ;;
            backtab) menu_jump "$sel" -1; sel=$MOVED; buf='' ;;
            home) menu_move $(( n - 1 )) 1; sel=$MOVED; buf='' ;;
            end)  menu_move 0 -1; sel=$MOVED; buf='' ;;
            r) if [[ -z $crumb ]]; then MENU_REFRESH=1; MENU_CHOICE=${M_KEY[sel]}; break; fi ;;
            [0-9])
                [[ $buf != 0 && $buf != c ]] || buf=''
                if (( ${#buf} < 12 )); then buf+=$KEY; else buf=invalid; fi
                menu_find "$buf" && sel=$FOUND ;;
            c) if menu_find c; then buf=c; sel=$FOUND; fi ;;
            bs)
                buf=${buf%?}
                [[ -n $buf ]] && menu_find "$buf" && sel=$FOUND ;;
            enter)
                if [[ -n $buf ]]; then
                    if ! menu_find "$buf"; then msg='编号无效，请重新选择'; buf=''; continue; fi
                    sel=$FOUND
                fi
                MENU_CHOICE=${M_KEY[sel]}; break ;;
            q) MENU_CHOICE=$back; break ;;
            esc)
                if [[ -n $buf ]]; then buf=''
                elif [[ -n $crumb ]]; then MENU_CHOICE=$back; break
                fi ;;
        esac
    done
    printf '\033[?25h'
    if [[ -n $old_int ]]; then eval "$old_int"; else trap - INT; fi
}

# 普通模式保留终端滚动记录，输错编号时只重试提问。?编号 查看完整说明。
menu_plain() {
    local crumb=$1 back=$2 i reply prompt='输入编号或 q 返回' small=0
    term_size
    [[ -n $crumb ]] || prompt='输入编号，?编号 查看说明，r 刷新，q 退出'
    (( UI_W < 30 )) && small=1
    title_line "$crumb"; hr "$UI_W"
    printf '%s\n%s\n' "$TITLE" "$HR"
    if (( ${#MENU_HEADER[@]} )); then printf '%s\n' "${MENU_HEADER[@]}"; fi
    for (( i = 0; i < ${#M_KIND[@]}; i++ )); do
        if (( small )) && [[ ${M_KIND[i]} == I ]]; then
            printf ' %2s  %s\n' "${M_KEY[i]}" "${M_TITLE[i]}"
            [[ -z ${M_STATUS[i]} ]] || printf '     %s\n' "${M_STATUS[i]#*|}"
        else
            menu_line "$i" 0; printf '%s\n' "$LINE"
        fi
        if [[ -n $crumb && -n ${M_HELP[i]:-} ]]; then printf '      %s%s%s\n' "$DIM" "${M_HELP[i]}" "$NC"; fi
    done
    while true; do
        read_tty " $prompt: " || { MENU_CHOICE=$back; return; }
        reply=$READ_LINE
        [[ -n $reply ]] || continue
        [[ $reply == [qQ] ]] && { MENU_CHOICE=$back; return; }
        if [[ -z $crumb && $reply == [rR] ]]; then MENU_REFRESH=1; return; fi
        if [[ $reply == \?* ]] && menu_find "${reply:1}"; then
            printf ' %s  %s\n' "${M_TITLE[FOUND]}" "${M_HELP[FOUND]:-${M_STATUS[FOUND]#*|}}"
        elif menu_find "$reply"; then
            MENU_CHOICE=${M_KEY[FOUND]}; return
        else
            warn '编号无效，请按列表中的编号选择。'
        fi
    done
}
# <<< lib/menu.sh <<<

log_info()  { step "$1"; }
log_ok()    { ok "$1"; }
log_warn()  { warn "$1"; }
log_error() { printf ' %s%s %s%s\n' "$RED" "$G_ERR" "$1" "$NC" >&2; }

# >>> lib/swap.sh >>>
# 两个独立脚本共用。调用者指定 SWAPFILE，仅 swap 管理器允许调整已有文件。
detect_container() {
    CONTAINER=$(systemd-detect-virt --container 2>/dev/null) || CONTAINER=''
    if [[ -z $CONTAINER ]]; then
        [[ -f /proc/user_beancounters ]] && CONTAINER=openvz
        [[ -f /.dockerenv ]] && CONTAINER=docker
    fi
    return 0
}

# 0 已启用，1 未启用，2 无法确认。先取完整结果，避免丢失 swapon 的退出状态。
swapfile_active() {
    local names name
    names=$(swapon --noheadings --raw --show=NAME 2>/dev/null) || return 2
    while IFS= read -r name; do
        [[ $name != "$SWAPFILE" ]] || return 0
    done <<< "$names"
    return 1
}

# ---- /etc/fstab --------------------------------------------------------------
# 0 表示已有条目，1 表示没有，2 表示无法读取。
fstab_has_swapfile() {
    local found
    [[ ! -L /etc/fstab && -f /etc/fstab ]] || return 2
    found=$(awk -v f="$SWAPFILE" '$1 == f && $3 == "swap" { print 1; exit }' /etc/fstab) || return 2
    [[ $found == 1 ]]
}

backup_fstab() {
    local b
    [[ ! -L /etc/fstab && -f /etc/fstab ]] || return 1
    b=$(mktemp /etc/fstab.bak."$(date +%Y%m%d_%H%M%S)".XXXXXXXX) || return 1
    if ! cp -a /etc/fstab "$b"; then
        rm -f -- "$b"
        return 1
    fi
    info " 已备份 /etc/fstab -> $b"
}

fstab_add_swapfile() {
    fstab_has_swapfile && return 0
    (( $? == 1 )) || return 1
    rewrite_fstab add
}

fstab_remove_swapfile() {
    fstab_has_swapfile || { [[ $? == 1 ]] && return 0; return 1; }
    rewrite_fstab remove
}

rewrite_fstab() {
    local tmp
    backup_fstab || return 1
    tmp=$(mktemp /etc/fstab.tmp.XXXXXXXX) || return 1
    # 同目录保留原权限，逐行输出也会补齐缺失的末尾换行。
    if ! cp -a /etc/fstab "$tmp" ||
       ! awk -v f="$SWAPFILE" -v action="$1" '
           action == "add" || $1 != f || $3 != "swap"
           END { if (action == "add") print f " none swap sw 0 0" }
       ' /etc/fstab > "$tmp" ||
       ! mv -fT -- "$tmp" /etc/fstab; then
        rm -f -- "$tmp"
        return 1
    fi
}

swap_filesystem() {
    local dir fstype avail_mb
    dir=$(dirname -- "$SWAPFILE") || return 1
    fstype=$(findmnt -no FSTYPE --target "$dir" 2>/dev/null) || return 1
    case $fstype in
        ''|*[[:space:]]*|zfs|tmpfs|overlay|nfs*|cifs|fuse*)
            warn "$dir 所在的文件系统不支持 swap 文件或无法识别。"
            return 1 ;;
    esac
    # 保留旧文件直至新文件启用成功，不能预支旧文件占用的空间。
    avail_mb=$(df -Pm "$dir" | awk 'NR == 2 { print $4 }') || return 1
    [[ $avail_mb =~ ^[0-9]{1,18}$ ]] || return 1
    if (( $1 + 1024 > 10#$avail_mb )); then
        warn "$dir 空间不足，创建新文件后需至少剩余 1G。"
        return 1
    fi
    printf '%s\n' "$fstype"
}

dd_file() { dd if=/dev/zero of="$1" bs=1M count="$2" status=progress; }

# 仅在同文件系统的私有临时目录准备新文件。
make_file() {
    local file=$1 mb=$2 fstype=$3
    if [[ $fstype == btrfs ]]; then
        if command -v btrfs >/dev/null 2>&1 &&
           btrfs filesystem mkswapfile --size "${mb}m" "$file" >/dev/null 2>&1; then
            return 0
        fi
        rm -f -- "$file" && touch "$file" && chattr +C "$file" || return 1
    fi
    fallocate -l "${mb}M" "$file" 2>/dev/null && return 0
    step "fallocate 不可用，改用 dd 写入（较慢，请稍候）..."
    dd_file "$file" "$mb"
}

# mv -n 跳过已有目标时也可能返回成功，必须检查源文件已移走。
swap_publish() {
    [[ ! -e $SWAPFILE && ! -L $SWAPFILE ]] &&
        mv -nT -- "$1" "$SWAPFILE" && [[ ! -e $1 ]]
}

# 新文件已格式化，目标必须为空。失败时仅清理本次发布的文件。
activate_swap() {
    local file=$1 mb=$2 status identity attempt
    identity=$(stat -c '%d:%i' -- "$file") || return 1
    for attempt in 1 2; do
        swap_publish "$file" || return 1
        if swapon "$SWAPFILE"; then break; fi
        status=0
        swapfile_active || status=$?
        if (( status != 1 )) || [[ -L $SWAPFILE || $(stat -c '%d:%i' -- "$SWAPFILE") != "$identity" ]]; then
            warn "无法确认 $SWAPFILE 仍是本次创建的未启用文件，保留现场。"
            return 1
        fi
        mv -T -- "$SWAPFILE" "$file" || return 1
        (( attempt == 1 )) || return 1
        warn "启用失败，改用 dd 重新写入后再试..."
        dd_file "$file" "$mb" && chmod 600 "$file" && mkswap "$file" >/dev/null || return 1
    done
    if ! fstab_add_swapfile; then
        # 3 表示已切换运行时状态。不能把活动文件当作未启用的临时文件清理。
        warn "$SWAPFILE 已启用，但写入 /etc/fstab 失败，重启后可能失效。"
        return 3
    fi
}

# prepare_swap <目录> <MB> <文件系统>
prepare_swap() {
    local file=$1/new
    make_file "$file" "$2" "$3" && [[ -f $file && ! -L $file ]] &&
        chmod 600 "$file" && mkswap "$file" >/dev/null
}

cleanup_swap() {
    rm -f -- "$1/new" && rmdir -- "$1" || warn "请检查保留的临时目录 $1。"
}
# <<< lib/swap.sh <<<

SWAPFILE=/swapfile
DIST_UPGRADE=0
(( $# <= 1 )) || die "未知参数：$*，请使用 --help 查看用法。"
case "${1:-}" in
  -h|--help)
    printf '用法: sudo bash %s [--dist-upgrade]\n交互选择 XanMod 内核，默认不升级整个系统。--dist-upgrade 明确同意同时升级整个系统。\n' "${0##*/}"
    exit 0 ;;
  --dist-upgrade) DIST_UPGRADE=1 ;;
  '') (( $# == 0 )) || die "参数不能为空。" ;;
  *) die "未知参数：$*，请使用 --help 查看用法。" ;;
esac
(( HAVE_TTY )) || die "需要交互式终端选择内核，已取消安装。"

# apt 全程非交互；配置文件冲突时保留本地版本
export DEBIAN_FRONTEND=noninteractive
APT_OPTS=(-o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold)

# 检查是否以root用户运行
if [ "$(id -u)" -ne 0 ]; then
  log_error "请使用root权限运行此脚本：sudo bash $0"
  exit 1
fi

# 检测 Debian 版本
if [ ! -f /etc/os-release ]; then
  log_error "无法检测系统版本"
  exit 1
fi

source /etc/os-release

if [ "$ID" != "debian" ]; then
  log_error "此脚本仅支持 Debian 系统，当前系统: $ID"
  exit 1
fi

# 获取发行版代号：优先用 os-release，没有时再退回 lsb_release
DEBIAN_CODENAME="${VERSION_CODENAME:-}"
if [ -z "$DEBIAN_CODENAME" ]; then
  command -v lsb_release >/dev/null 2>&1 || die "无法确定 Debian 发行版代号，请先安装 lsb-release。"
  DEBIAN_CODENAME=$(lsb_release -sc)
fi

# 检查是否支持的版本
case "$DEBIAN_CODENAME" in
  bookworm|trixie|forky|sid) ;;
  *)
    log_warn "检测到 $PRETTY_NAME（$DEBIAN_CODENAME），可能不被 XanMod 官方支持"
    ask_yn "是否继续？" n || exit 1
    ;;
esac

# 按 x86-64 psABI 的定义检查整组指令集，只看到 avx2 / avx512 字样并不够
# （部分虚拟机会暴露 avx2 却缺 bmi2/fma，装 v3 内核后无法启动）
detect_cpu_level() {
  local flags
  flags=" $(grep -m1 '^flags' /proc/cpuinfo | cut -d: -f2) "
  has() {
    local f
    for f in "$@"; do [[ $flags == *" $f "* ]] || return 1; done
  }
  if ! has cx16 lahf_lm popcnt sse4_1 sse4_2 ssse3; then
    echo "x64v1"
  elif ! has avx avx2 bmi1 bmi2 f16c fma abm movbe xsave; then
    echo "x64v2"
  elif ! has avx512f avx512bw avx512cd avx512dq avx512vl; then
    echo "x64v3"
  else
    echo "x64v4"
  fi
}

CPU_LEVEL=$(detect_cpu_level)

# 让用户选择内核分支，结果放进 KERNEL_CHOICE（0 = 取消）
choose_branch() {
  local cur
  cur=$(uname -r)
  if (( TUI )); then
    menu_reset
    kv 系统 "$PRETTY_NAME"; MENU_HEADER+=("$KV")
    kv CPU级别 "$CPU_LEVEL ${DIM}（自动检测，决定安装哪个构建）$NC"; MENU_HEADER+=("$KV")
    kv 运行内核 "$cur"; MENU_HEADER+=("$KV")
    menu_group "选择内核分支"
    menu_item 1 "LTS" "on|长期支持，推荐用于生产环境"
    menu_item 2 "MAIN" "info|主线，最新特性"
    menu_item 3 "RT" "info|实时内核，用于低延迟场景"
    menu_blank
    menu_item 0 "$BACK_LABEL"
    menu_run "安装 XanMod 内核" 0 1
    KERNEL_CHOICE=$MENU_CHOICE
  elif (( HAVE_TTY )); then
    printf '\n %s选择内核分支%s %s(CPU 级别 %s)%s\n' "$BOLD" "$NC" "$DIM" "$CPU_LEVEL" "$NC"
    printf '   %s1%s  LTS   %s长期支持，推荐用于生产环境%s\n' "$CYAN" "$NC" "$DIM" "$NC"
    printf '   %s2%s  MAIN  %s主线，最新特性%s\n' "$CYAN" "$NC" "$DIM" "$NC"
    printf '   %s3%s  RT    %s实时内核，用于低延迟场景%s\n' "$CYAN" "$NC" "$DIM" "$NC"
    printf '   %s0%s  取消\n' "$CYAN" "$NC"
    while true; do
      read_tty " 请选择 [1]: " || return 2
      KERNEL_CHOICE=${READ_LINE:-1}
      [[ $KERNEL_CHOICE =~ ^[0-3]$ ]] && break
      warn "请输入 0 到 3。"
    done
  else
    return 2
  fi
}

choose_branch || KERNEL_CHOICE=0

case "$KERNEL_CHOICE" in
  1) BRANCH="lts" ;;
  2) BRANCH="main" ;;
  3) BRANCH="rt" ;;
  *) clear_screen; info " 已取消，没有做任何修改。"; exit 0 ;;
esac

page "安装 XanMod 内核 $G_ARROW ${BRANCH^^}"
kv 系统 "$PRETTY_NAME（$DEBIAN_CODENAME）"; info "$KV"
kv CPU级别 "$CPU_LEVEL"; info "$KV"
kv 内核分支 "${BRANCH^^}"; info "$KV"
printf '\n'

# 只补充缺失的 swap，绝不调整已有文件。
create_swap() {
  local dir fstype entry_status=0
  [[ ! -e $SWAPFILE && ! -L $SWAPFILE ]] || die "$SWAPFILE 已存在，已保留，请先检查。"
  detect_container
  [[ -z $CONTAINER ]] || die "容器中无法创建 swap。"
  fstab_has_swapfile || entry_status=$?
  (( entry_status < 2 )) || die "无法读取 /etc/fstab。"
  fstype=$(swap_filesystem 1024) || die "检查文件系统或剩余空间失败。"
  log_info "未检测到 SWAP，正在创建 1G 的交换空间..."
  dir=$(mktemp -d "$SWAPFILE.tmp.XXXXXXXX") || return 1
  local rc=0
  prepare_swap "$dir" 1024 "$fstype" && activate_swap "$dir/new" 1024 || rc=$?
  if (( rc )); then
    cleanup_swap "$dir"
    if (( rc == 3 )); then
      log_error "新 SWAP 仍在使用，请核对 /etc/fstab。已停止内核安装。"
    else
      log_error "创建 SWAP 失败，停止安装。"
    fi
    return 1
  fi
  cleanup_swap "$dir"
  log_ok "SWAP 创建成功"
}

swap_names=$(swapon --noheadings --raw --show=NAME 2>/dev/null) || die "查询 SWAP 失败，停止安装。"
if [[ -z $swap_names ]]; then
  create_swap
else
  log_ok "已存在 SWAP 空间"
fi
swapon --show | sed 's/^/   /'

# 更新系统并安装依赖
log_info "更新软件包列表..."
apt-get -o APT::Update::Error-Mode=any update -y

log_info "安装必要依赖..."
apt-get install -y --no-install-recommends \
  curl \
  wget \
  gpg \
  lsb-release \
  apt-transport-https \
  ca-certificates

if (( DIST_UPGRADE )); then
  log_info "升级系统软件包..."
  apt-get "${APT_OPTS[@]}" dist-upgrade -y
fi

# 处理 XanMod GPG 密钥
keyring_path="/etc/apt/keyrings/xanmod-archive-keyring.gpg"
temp_key=$(mktemp)

cleanup() {
  rm -f "$temp_key"
}
trap cleanup EXIT

# 创建 keyrings 目录
mkdir -p /etc/apt/keyrings

log_info "正在下载 XanMod 官方 GPG 密钥..."
# mktemp 已经创建了文件，必须加 --yes，否则 gpg 会停下来询问是否覆盖
if ! wget -qO - https://dl.xanmod.org/archive.key | gpg --dearmor --yes -o "$temp_key"; then
  log_error "密钥下载或转换失败"
  exit 1
fi

# 验证密钥有效性
if ! gpg --show-keys --with-colons "$temp_key" 2>/dev/null | grep '^pub:' >/dev/null; then
  log_error "无效的 GPG 密钥格式"
  exit 1
fi

# 安装已验证的密钥
mv -f "$temp_key" "$keyring_path"
chmod 644 "$keyring_path"
log_ok "GPG 密钥安装成功"

# 添加软件源
sources_list="/etc/apt/sources.list.d/xanmod-release.list"
log_info "配置 XanMod 软件源..."
echo "deb [signed-by=$keyring_path] http://deb.xanmod.org $DEBIAN_CODENAME main" > "$sources_list"
info "   ${DIM}$(cat "$sources_list")$NC"

log_info "更新软件包列表..."
apt-get -o APT::Update::Error-Mode=any update

# 并非每个分支都提供所有级别（例如 x64v4 已停止单独构建），
# 依次尝试 本级别 -> 更低级别 -> LTS，选第一个软件源里真实存在的包
pkg_name() {
  if [ "$1" = "main" ]; then echo "linux-xanmod-$2"; else echo "linux-xanmod-$1-$2"; fi
}
levels=()
for lv in x64v4 x64v3 x64v2 x64v1; do
  [[ ${#levels[@]} -gt 0 || $lv == "$CPU_LEVEL" ]] && levels+=("$lv")
done

KERNEL_PACKAGE=''
for br in "$BRANCH" lts; do
  for lv in "${levels[@]}"; do
    candidate=$(pkg_name "$br" "$lv")
    if apt-cache show "$candidate" >/dev/null 2>&1; then
      KERNEL_PACKAGE=$candidate
      break 2
    fi
  done
done

if [ -z "$KERNEL_PACKAGE" ]; then
  log_error "软件源里找不到适合 $CPU_LEVEL 的 XanMod 内核包"
  log_error "请检查 $sources_list 以及 $DEBIAN_CODENAME 是否受 XanMod 支持"
  exit 1
fi
[ "$KERNEL_PACKAGE" = "$(pkg_name "$BRANCH" "$CPU_LEVEL")" ] \
  || log_warn "软件源中没有 $(pkg_name "$BRANCH" "$CPU_LEVEL")，改用 $KERNEL_PACKAGE"

log_info "正在安装 XanMod 内核：$KERNEL_PACKAGE"
if apt-get "${APT_OPTS[@]}" install -y "$KERNEL_PACKAGE"; then
  log_ok "XanMod 内核安装成功"
else
  log_error "内核安装失败，请检查上面的错误信息并重试"
  exit 1
fi

# 应用网络优化配置
log_info "正在应用网络优化配置..."

sysctl_conf="/etc/sysctl.d/99-xanmod-optimizations.conf"

if [[ -e $sysctl_conf || -L $sysctl_conf ]]; then
  log_warn "已保留现有配置 $sysctl_conf，跳过写入和加载。"
else
  cat > "$sysctl_conf" <<'EOF'
# XanMod 网络优化配置

# TCP BBR 拥塞控制算法
net.ipv4.tcp_congestion_control = bbr
net.core.default_qdisc = fq_pie

# 网络缓冲区大小
net.core.rmem_max = 67108864
net.core.wmem_max = 67108864
net.core.rmem_default = 1048576
net.core.wmem_default = 1048576
net.core.optmem_max = 65536

# TCP 缓冲区调优
net.ipv4.tcp_rmem = 4096 1048576 67108864
net.ipv4.tcp_wmem = 4096 1048576 67108864

# 连接队列
net.core.somaxconn = 16384
net.core.netdev_max_backlog = 16384
net.ipv4.tcp_max_syn_backlog = 8192

# TCP 优化
net.ipv4.tcp_adv_win_scale = -2
net.ipv4.tcp_sack = 1
net.ipv4.tcp_timestamps = 1
net.ipv4.tcp_tw_reuse = 1
net.ipv4.tcp_fin_timeout = 30
net.ipv4.tcp_ecn = 1
net.ipv4.tcp_max_tw_buckets = 16384
net.ipv4.tcp_max_orphans = 16384
net.ipv4.tcp_syncookies = 1
net.ipv4.tcp_syn_retries = 3
net.ipv4.tcp_synack_retries = 3
net.ipv4.tcp_slow_start_after_idle = 0
net.ipv4.tcp_fastopen = 3

# 路由优化
net.ipv4.route.gc_timeout = 100

# 文件系统
fs.file-max = 1000000
fs.inotify.max_user_instances = 256
fs.inotify.max_user_watches = 524288

# 虚拟内存
vm.swappiness = 60
vm.vfs_cache_pressure = 50
EOF

  # 应用配置。当前还在旧内核上，个别参数可能暂不支持，失败不应中断脚本，重启后会自动生效
  if sysctl -p "$sysctl_conf" >/dev/null; then
    log_ok "网络优化配置已应用"
  else
    log_warn "部分参数在当前内核上未能应用，重启进入 XanMod 内核后会自动生效"
  fi
fi

# 显示已安装的内核
section "已安装的内核"
dpkg -l | awk '$1 == "ii" && $2 ~ /^linux-(image|xanmod)/ { printf "   %-44s %s\n", $2, $3 }' || true

# 完成提示
term_size; hr "$UI_W"
printf '\n%s\n' "$HR"
log_ok "XanMod 内核安装完成！"
kv 内核包 "$KERNEL_PACKAGE"; info "$KV"
kv 优化配置 "$sysctl_conf"; info "$KV"
kv 运行内核 "$(uname -r) ${DIM}（重启后才会换成 XanMod）$NC"; info "$KV"
printf '\n'
log_warn "需要重启系统才能使用新内核"

# 重启提示
if ask_yn "是否现在重启系统？" n; then
  log_info "系统将在 5 秒后重启..."
  sleep 5
  reboot
else
  info " 请稍后手动重启系统。重启后用 ${CYAN}uname -r$NC 确认内核版本。"
fi
