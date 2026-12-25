#!/usr/bin/env bash
# 由 build.sh 生成，请修改 src/clear.sh 和 lib/ 下的公共库。
#
# Debian 12 (bookworm) / Debian 13 (trixie) 交互式系统清理脚本
#
# 运行后先扫描系统，列出每一项可清理的内容和预计释放的空间，
# 由你勾选、确认之后才会真正删除。
#
# 用法：
#   sudo bash clear.sh             交互式清理（推荐）
#   sudo bash clear.sh --dry-run   照常选择，但只显示将执行的命令，不做任何修改
#   sudo bash clear.sh --yes       不提问，按默认勾选清理，跳过临时文件、当前日志、用户缓存和 Docker
#
# 设计要点：
#   * 临时文件、截断当前日志、清空用户缓存、Docker 需要手动勾选。
#   * 旧内核：永远保留正在运行的内核和已安装的最新内核。删除前先让 apt 模拟一遍，
#     如果会连带删除别的软件包，会列出来再问一次。
#   * Debian 13 的内核版本号带 "+"（如 6.12.38+deb13-amd64），一律按字面量比较，
#     不拿版本号当正则用，否则 "+" 会被当成量词，导致误删正在运行的内核。
#   * Debian 13 已移除 deborphan，两个版本统一用 apt-get autoremove 清理孤立依赖。
#   * Debian 13 的 /tmp 默认是内存盘（tmpfs），清理它释放的是内存，不是磁盘。

set -uo pipefail
export DEBIAN_FRONTEND=noninteractive
export APT_LISTCHANGES_FRONTEND=none

DRY_RUN=0
ASSUME_YES=0

# 默认参数，交互时可修改
JOURNAL_KEEP_DAYS=7
JOURNAL_MAX_SIZE=500M
TMP_MAX_AGE_DAYS=7
DOCKER_LEVEL=1   # 1=停止的容器、悬空镜像、构建缓存  2=再加所有未使用的镜像  3=再加未使用的数据卷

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

usage() {
    cat <<EOF
用法: sudo bash ${0##*/} [选项]

  -n, --dry-run   照常选择，但只显示将执行的命令，不做任何修改
  -y, --yes       不提问，按默认勾选清理，跳过临时文件、当前日志、用户缓存和 Docker
  -h, --help      显示本帮助
EOF
}

parse_args() {
    while (( $# )); do
        case "$1" in
            -n|--dry-run) DRY_RUN=1 ;;
            -y|--yes)     ASSUME_YES=1 ;;
            -h|--help)    usage; exit 0 ;;
            *) usage >&2; die "未知参数：$1" ;;
        esac
        shift
    done
}

# -----------------------------------------------------------------------------
# 工具函数
# -----------------------------------------------------------------------------
# 新装的 VPS 上 unattended-upgrades 经常持有 dpkg 锁，最多等 120 秒而不是直接失败
apt_get() { apt-get -o DPkg::Lock::Timeout=120 "$@"; }

# 预演保留参数边界，尤其是含空格的目录和 find 的表达式。
run() {
    if (( DRY_RUN )); then
        printf '   %s$' "$DIM"
        printf ' %q' "$@"
        printf '%s\n' "$NC"
        return 0
    fi
    "$@" >/dev/null || { warn "命令执行失败：$*"; return 1; }
}

human_kb() {
    awk -v k="${1:-0}" 'BEGIN {
        split("KB MB GB TB", u, " "); i = 1
        while (k >= 1024 && i < 4) { k /= 1024; i++ }
        if (i == 1) printf "%d %s", k, u[i]; else printf "%.1f %s", k, u[i]
    }'
}

bytes_to_kb()   { awk '{ s += $1 } END { printf "%d", s / 1024 }'; }
disk_avail_kb() { df -Pk / 2>/dev/null | awk 'NR == 2 { print $4 + 0 }'; }

du_kb() {
    (( $# )) || { echo 0; return; }
    du -sxk "$@" 2>/dev/null | awk '{ s += $1 } END { print s + 0 }'
}

# 软件包安装后的大小（KB）
pkgs_kb() {
    (( $# )) || { echo 0; return; }
    dpkg-query -W -f='${Installed-Size}\n' "$@" 2>/dev/null | awk '{ s += $1 } END { print s + 0 }'
}

in_list() {
    local needle=$1 x; shift
    for x in "$@"; do [[ $x == "$needle" ]] && return 0; done
    return 1
}

# -----------------------------------------------------------------------------
# 系统识别
# -----------------------------------------------------------------------------
detect_system() {
    [[ -r /etc/os-release ]] || die "找不到 /etc/os-release，无法识别系统"
    local id ver name
    # 用 "|" 分隔：testing/sid 没有 VERSION_ID，用空格或制表符分隔时空字段会被吞掉、字段错位
    IFS='|' read -r id ver name < <(
        # shellcheck disable=SC1091
        . /etc/os-release
        printf '%s|%s|%s\n' "${ID:-}" "${VERSION_ID:-}" "${PRETTY_NAME:-未知系统}"
    )
    OS_NAME=$name

    case "$id:${ver%%.*}" in
        debian:12|debian:13) ;;
        debian:*)
            warn "检测到 $OS_NAME，本脚本只在 Debian 12/13 上设计和检查过。"
            ask_yn "仍要继续吗？" n || exit 1 ;;
        *)
            warn "当前系统不是 Debian（$OS_NAME），本脚本只为 Debian 12/13 设计。"
            ask_yn "仍要继续吗？" n || exit 1 ;;
    esac

    IS_CONTAINER=0
    if [[ -f /.dockerenv ]] || systemd-detect-virt --quiet --container 2>/dev/null; then
        IS_CONTAINER=1
    fi
    RUNNING_KERNEL=$(uname -r)
    TMP_IS_TMPFS=0
    [[ $(findmnt -no FSTYPE --target /tmp 2>/dev/null) == tmpfs ]] && TMP_IS_TMPFS=1
    return 0
}

root_usage() { df -Ph / | awk 'NR == 2 { printf "已用 %s / 共 %s（%s）", $3, $2, $5 }'; }

# 系统概况的几行，放进 BANNER_ROWS（勾选列表的顶部也用它）
banner_rows() {
    BANNER_ROWS=()
    kv 系统 "$OS_NAME"; BANNER_ROWS+=("$KV")
    kv 运行内核 "$RUNNING_KERNEL"; BANNER_ROWS+=("$KV")
    (( IS_CONTAINER )) && { kv 环境 "${YELLOW}容器$NC"; BANNER_ROWS+=("$KV"); }
    kv 根分区 "$(root_usage)"; BANNER_ROWS+=("$KV")
    if (( DRY_RUN )); then
        kv 模式 "${YELLOW}DRY-RUN$NC ${DIM}只显示将执行的命令，不做任何修改$NC"; BANNER_ROWS+=("$KV")
    fi
    return 0
}

print_banner() {
    banner_rows
    term_size
    title_line "系统清理"
    hr "$UI_W"
    printf '%s\n%s\n' "$TITLE" "$HR"
    printf '%s\n' "${BANNER_ROWS[@]}"
    printf '%s\n' "$HR"
}

# -----------------------------------------------------------------------------
# 清理项目表：编号即数组下标 + 1
# -----------------------------------------------------------------------------
ITEM_ID=(); ITEM_TITLE=(); ITEM_INFO=(); ITEM_ON=(); ITEM_AVAIL=(); ITEM_NOTE=()

# add_item <id> <标题> <概况> <默认勾选 0|1> <可用 0|1> <说明>
add_item() {
    ITEM_ID+=("$1"); ITEM_TITLE+=("$2"); ITEM_INFO+=("$3")
    ITEM_AVAIL+=("$5"); ITEM_NOTE+=("$6")
    if (( $5 )); then ITEM_ON+=("$4"); else ITEM_ON+=(0); fi
}

is_on() {
    local i
    for i in "${!ITEM_ID[@]}"; do
        [[ ${ITEM_ID[i]} == "$1" ]] && { (( ITEM_ON[i] )); return; }
    done
    return 1
}

# ---- 1. 旧内核 ---------------------------------------------------------------
# 从内核版本串里取出"上游版本 + Debian ABI"：
#   6.1.0-21-amd64 / 6.1.0-21-cloud-amd64 -> 6.1.0-21      （Debian 12）
#   6.12.38+deb13-amd64                   -> 6.12.38+deb13 （Debian 13）
kernel_abi() {
    [[ $1 =~ ^([0-9]+\.[0-9]+(\.[0-9]+)?(-[0-9]+)?(\+[A-Za-z0-9.~]+)?) ]] && printf '%s' "${BASH_REMATCH[1]}"
}

KERNEL_PURGE=(); KERNEL_KEEP=()
scan_kernels() {
    local title="旧内核"
    if (( IS_CONTAINER )); then
        add_item kernels "$title" "容器内不涉及内核" 0 0 ""
        return
    fi

    local running_abi newest_pkg='' newest_ver='' newest_abi pkg ver status abi found=0 packages
    running_abi=$(kernel_abi "$RUNNING_KERNEL") || running_abi=''
    # 只查询一次，避免分别匹配时因未安装 headers 把查询错误与无结果混淆。
    packages=$(dpkg-query -W -f='${db:Status-Abbrev} ${binary:Package} ${Version}\n' |
        awk '$1 ~ /^(ii|rc)$/ && $2 ~ /^linux-(image|headers)-[0-9]/ { print $1, $2, $3 }') || return 1

    while read -r status pkg ver; do
        [[ $status == ii && $pkg == linux-image-* ]] || continue
        [[ -n $running_abi && $(kernel_abi "${pkg#linux-image-}") == "$running_abi" ]] && found=1
        if [[ -z $newest_ver ]] || dpkg --compare-versions "$ver" gt "$newest_ver"; then
            newest_pkg=$pkg; newest_ver=$ver
        elif (( $? != 1 )); then
            return 1
        fi
    done <<<"$packages"

    # 正在运行的内核不是 apt 装的（自编译、OpenVZ 等）时，无法判断该保留哪个，直接跳过
    if (( ! found )); then
        add_item kernels "$title" "运行中的内核不是通过 apt 安装的，为安全起见跳过" 0 0 ""
        return
    fi
    newest_abi=$(kernel_abi "${newest_pkg#linux-image-}")

    # 同时处理只剩配置文件（rc 状态）的旧内核包
    while read -r status pkg ver; do
        abi=$(kernel_abi "${pkg#linux-*-}")
        [[ -n $abi ]] || continue        # linux-image-amd64 等元包不带版本号，永远不动
        if [[ $abi == "$running_abi" || $abi == "$newest_abi" ]]; then
            [[ $status == ii ]] && KERNEL_KEEP+=("$pkg")
        else
            KERNEL_PURGE+=("$pkg")
        fi
    done <<<"$packages"

    local keep="保留运行中的 $running_abi"
    [[ $newest_abi != "$running_abi" ]] && keep+=" 和最新的 $newest_abi（重启后生效）"
    if (( ${#KERNEL_PURGE[@]} )); then
        add_item kernels "$title" "${#KERNEL_PURGE[@]} 个软件包，约 $(human_kb "$(pkgs_kb "${KERNEL_PURGE[@]}")")" 1 1 "$keep"
    else
        add_item kernels "$title" "没有需要删除的" 0 0 ""
    fi
}

step_kernels() {
    local sim p extra=()
    if ! sim=$(LC_ALL=C apt-get -s purge "${KERNEL_PURGE[@]}" 2>&1); then
        warn "apt 模拟删除失败，跳过内核清理："
        printf '%s\n' "$sim" | tail -n 3 >&2
        return 1
    fi
    local action rest
    while read -r action p rest; do
        [[ $action == Purg || $action == Remv ]] || continue
        in_list "$p" "${KERNEL_PURGE[@]}" || extra+=("$p")
    done <<<"$sim"

    if (( ${#extra[@]} )); then
        for p in "${extra[@]}"; do
            if in_list "$p" "${KERNEL_KEEP[@]}"; then
                warn "apt 会连带删除需要保留的 $p，已放弃内核清理。"
                return 1
            fi
        done
        warn "apt 表示还会连带删除以下软件包："
        printf '      %s\n' "${extra[@]}" >&2
        if (( ASSUME_YES )); then
            warn "自动模式不允许连带删除，已跳过内核清理。"
            return 1
        fi
        ask_yn "仍然继续吗？" n || { STEP_SKIPPED=1; return 0; }
    fi

    run apt_get purge -y "${KERNEL_PURGE[@]}" || return 1
    if command -v update-grub >/dev/null 2>&1; then
        run update-grub || return 1
    fi
    return 0
}

# ---- 2. 不再需要的依赖包 -----------------------------------------------------
ORPHANS=()
scan_orphans() {
    local p simulation action rest
    simulation=$(LC_ALL=C apt-get -s autoremove --purge) || return 1
    while read -r action p rest; do
        [[ $action == Purg || $action == Remv ]] && ORPHANS+=("$p")
    done <<<"$simulation"
    if (( ${#ORPHANS[@]} )); then
        add_item orphans "不再需要的依赖包" "${#ORPHANS[@]} 个，约 $(human_kb "$(pkgs_kb "${ORPHANS[@]}")")" 1 1 \
            "apt-get autoremove --purge（apt 自身也可能顺带清理部分旧内核）"
    else
        add_item orphans "不再需要的依赖包" "没有" 0 0 ""
    fi
}
step_orphans() { run apt_get autoremove --purge -y; }

# ---- 3. APT 下载缓存 ---------------------------------------------------------
scan_aptcache() {
    local kb path paths=()
    for path in /var/cache/apt/archives /var/cache/apt/*.bin; do
        [[ -e $path ]] && paths+=("$path")
    done
    kb=$(du_kb "${paths[@]}") || return 1
    if (( kb > 64 )); then
        add_item aptcache "APT 下载缓存" "约 $(human_kb "$kb")" 1 1 "apt-get clean，已下载的 .deb 安装包"
    else
        add_item aptcache "APT 下载缓存" "已经是空的" 0 0 ""
    fi
}
step_aptcache() { run apt_get clean; }

# ---- 4. systemd journal ------------------------------------------------------
scan_journal() {
    if command -v journalctl >/dev/null 2>&1 && [[ -d /run/systemd/system ]]; then
        local usage
        usage=$(LC_ALL=C journalctl --disk-usage 2>/dev/null | sed -n 's/.*take up \([^ ]*\) .*/\1/p')
        add_item journal "systemd 日志" "当前占用 ${usage:-未知}" 1 1 "按保留天数和总大小收缩，下一步可修改"
    else
        add_item journal "systemd 日志" "系统未以 systemd 运行" 0 0 ""
    fi
}
step_journal() {
    # 两项都为 0 时无清理目标，也不必轮转日志。
    if [[ $JOURNAL_KEEP_DAYS == 0 && $JOURNAL_MAX_SIZE == 0[KMG] ]]; then STEP_SKIPPED=1; return 0; fi
    # 先 rotate，否则正在写入的日志文件无法被 vacuum 回收
    run journalctl --rotate || return 1
    run journalctl --vacuum-time="${JOURNAL_KEEP_DAYS}d" --vacuum-size="$JOURNAL_MAX_SIZE"
}

# ---- 5. 已轮转的旧日志 -------------------------------------------------------
# syslog.1、*.log.2.gz 之类 logrotate 留下的历史文件；不碰 /var/log/journal
ROTATED_FIND=(/var/log -xdev -path /var/log/journal -prune -o -type f
    '(' -name '*.gz' -o -name '*.xz' -o -name '*.zst' -o -name '*.old' -o -regex '.*\.[0-9]+' ')')
scan_rotated() {
    local kb
    kb=$(find "${ROTATED_FIND[@]}" -printf '%s\n' | bytes_to_kb) || return 1
    if (( kb > 0 )); then
        add_item rotated "已轮转的旧日志" "约 $(human_kb "$kb")" 1 1 "/var/log 下的 *.gz、*.1 等历史日志，当前日志不受影响"
    else
        add_item rotated "已轮转的旧日志" "没有" 0 0 ""
    fi
}
step_rotated() { run find "${ROTATED_FIND[@]}" -exec rm -f -- {} +; }

# ---- 6. 截断当前日志 ---------------------------------------------------------
ACTIVE_LOG_FIND=(/var/log -xdev -path /var/log/journal -prune -o -type f -size +0
    '(' -name '*.log' -o -name syslog -o -name messages -o -name debug ')')
scan_truncate() {
    local kb
    kb=$(find "${ACTIVE_LOG_FIND[@]}" -printf '%s\n' | bytes_to_kb) || return 1
    if (( kb > 0 )); then
        add_item truncate "清空当前日志文件" "约 $(human_kb "$kb")" 0 1 \
            "把 *.log、syslog 等清零（文件保留）。排查问题要用的记录会一起没掉，默认不选"
    else
        add_item truncate "清空当前日志文件" "没有" 0 0 ""
    fi
}
step_truncate() { run find "${ACTIVE_LOG_FIND[@]}" -exec truncate -s 0 -- {} +; }

# ---- 7. 临时文件 -------------------------------------------------------------
scan_tmp() {
    local note="默认不选。无法识别所有在用文件，建议在服务空闲时执行。"
    (( TMP_IS_TMPFS )) && note+=" /tmp 是内存盘。"
    if command -v systemd-tmpfiles >/dev/null 2>&1; then
        TMP_POLICY=system
        add_item tmp "临时文件" "按系统规则，回收量未知" 0 1 "$note"
    elif command -v fuser >/dev/null 2>&1; then
        TMP_POLICY=files
        add_item tmp "临时文件" "仅检查顶层旧文件" 0 1 "$note"
    else
        add_item tmp "临时文件" "缺少 systemd-tmpfiles 和 fuser，已禁用" 0 0 ""
    fi
}

# 没有系统策略工具时，只考虑顶层、单链接、非隐藏的普通文件。
# find -exec ... + 会把任意批次失败传回。先验证 fuser 能看到自身打开的文件。
step_tmp() {
    if (( ASSUME_YES )); then STEP_SKIPPED=1; return 0; fi
    if [[ $TMP_POLICY == system ]]; then
        run systemd-tmpfiles --clean --prefix=/tmp --prefix=/var/tmp
        return $?
    fi
    [[ $TMP_POLICY == files ]] || return 1
    run find /tmp /var/tmp -xdev -mindepth 1 -maxdepth 1 -type f -links 1 \
        ! -name '.*' ! -name 'systemd-private-*' ! -name 'tmux-*' \
        -atime +"$TMP_MAX_AGE_DAYS" -mtime +"$TMP_MAX_AGE_DAYS" -ctime +"$TMP_MAX_AGE_DAYS" \
        -exec bash -c '
            fuser -s /proc/$$/exe || { echo "无法验证 fuser，取消删除" >&2; exit 1; }
            failed=0
            for file do
                if error=$(fuser "$file" 2>&1); then continue; else rc=$?; fi
                if [[ $rc != 1 || -n $error ]]; then
                    printf "无法检查占用，跳过 %q %s\n" "$file" "$error" >&2
                    failed=1
                    continue
                fi
                rm -f -- "$file" || failed=1
            done
            exit "$failed"
        ' bash {} +
}

# ---- 8. 用户缓存 -------------------------------------------------------------
CACHE_DIRS=()
scan_usercache() {
    local h kb
    for h in /root /home/*; do
        [[ -d $h && ! -L $h && -d $h/.cache && ! -L $h/.cache ]] && CACHE_DIRS+=("$h/.cache")
    done
    kb=$(du_kb "${CACHE_DIRS[@]}") || return 1
    if (( kb > 0 )); then
        add_item usercache "用户缓存 ~/.cache" "${#CACHE_DIRS[@]} 个用户，约 $(human_kb "$kb")" 0 1 \
            "pip、npm、浏览器等缓存，可重新生成，但下次使用会变慢"
    else
        add_item usercache "用户缓存 ~/.cache" "没有" 0 0 ""
    fi
}
step_usercache() {
    local d failed=0
    for d in "${CACHE_DIRS[@]}"; do
        # 让 find 自己删除，避免递归 rm 进入缓存中的其他文件系统。
        run find "$d" -xdev -mindepth 1 -delete || failed=1
    done
    return "$failed"
}

# ---- 9. Docker ---------------------------------------------------------------
scan_docker() {
    if ! command -v docker >/dev/null 2>&1; then
        add_item docker "Docker" "未安装" 0 0 ""
    elif ! docker info >/dev/null 2>&1; then
        add_item docker "Docker" "守护进程未运行" 0 0 ""
    else
        local df
        df=$(docker system df --format '{{.Type}} {{.Reclaimable}}' 2>/dev/null |
             awk 'BEGIN { ORS = "" } { print (NR > 1 ? "；" : "") $0 }')
        add_item docker "Docker" "可回收：${df:-未知}" 0 1 "下一步选择清理程度"
    fi
}
step_docker() {
    case "$DOCKER_LEVEL" in
        1) run docker system prune -f ;;
        2) run docker system prune -a -f ;;
        3) run docker system prune -a -f --volumes ;;
        *) warn "无效的 Docker 清理程度"; return 1 ;;
    esac
}

scan_all() {
    local id i=0 failed=0
    local titles=(旧内核 不再需要的依赖包 'APT 下载缓存' 'systemd 日志' 已轮转的旧日志 清空当前日志文件 临时文件 用户缓存 Docker)
    for id in kernels orphans aptcache journal rotated truncate tmp usercache docker; do
        if ! "scan_$id"; then
            warn "${titles[i]}扫描失败，已禁用该项。"
            add_item "$id" "${titles[i]}" "扫描失败" 0 0 ""
            failed=1
        fi
        i=$((i + 1))
    done
    return "$failed"
}

# -----------------------------------------------------------------------------
# 菜单
# -----------------------------------------------------------------------------
count_on() {
    local i
    COUNT=0
    for i in "${!ITEM_ID[@]}"; do (( ITEM_ON[i] )) && COUNT=$(( COUNT + 1 )); done
    return 0
}

set_all() {
    local i
    for i in "${!ITEM_ID[@]}"; do
        if (( $1 && ITEM_AVAIL[i] )); then ITEM_ON[i]=1; else ITEM_ON[i]=0; fi
    done
}

# toggle <索引>：切换一项；没有可清理内容时提示放进 MSG
toggle() {
    if (( ITEM_AVAIL[$1] )); then
        ITEM_ON[$1]=$(( 1 - ITEM_ON[$1] ))
    else
        MSG="${ITEM_TITLE[$1]}：${ITEM_INFO[$1]}"
    fi
}

# check_build <选中索引>：把清理项目放进菜单，顶部是系统概况和选中项的说明
check_build() {
    local i sel=$1 box note
    menu_reset
    box=x; (( UNICODE )) && box=$G_OK
    for i in "${!ITEM_ID[@]}"; do
        if (( ! ITEM_AVAIL[i] )); then
            menu_item $(( i + 1 )) "[-] ${ITEM_TITLE[i]}" "off|${ITEM_INFO[i]}"
        elif (( ITEM_ON[i] )); then
            menu_item $(( i + 1 )) "[$box] ${ITEM_TITLE[i]}" "on|${ITEM_INFO[i]}"
        else
            menu_item $(( i + 1 )) "[ ] ${ITEM_TITLE[i]}" "info|${ITEM_INFO[i]}"
        fi
    done
    MENU_HEADER=("${BANNER_ROWS[@]}")
    note=${ITEM_NOTE[sel]}
    (( ITEM_AVAIL[sel] )) || note=${ITEM_INFO[sel]}
    [[ -n $note ]] || note=${ITEM_TITLE[sel]}
    # 说明与当前选择关联，缩小时优先保留在列表下方。
    M_HELP[sel]=$note
    MENU_HAS_HELP=1
    count_on
    MENU_HINT="已选 $COUNT 项 $G_DOT Space 勾选 $G_DOT a 全选 $G_DOT n 全不选 $G_DOT Enter 下一步 $G_DOT q 退出"
}

# 勾选列表：方向键移动，空格或编号勾选，a 全选，n 全不选，Enter 下一步，q / Esc 退出
choose_items() {
    (( ASSUME_YES )) && return
    term_size
    (( TUI && TERM_COLS >= 24 && TERM_ROWS >= 6 )) || { choose_items_plain; return; }
    local sel=0 n=${#ITEM_ID[@]} old_int quit=0
    MSG=''
    old_int=$(trap -p INT)
    trap 'printf "\033[?25h\n"; exit 130' INT
    MENU_TOP=0
    clear_screen
    printf '\033[?25l'
    while true; do
        check_build "$sel"
        menu_draw "系统清理" "$sel" '' "$MSG"
        MSG=''
        read_key || { quit=1; break; }
        case $KEY in
            up)    sel=$(( (sel + n - 1) % n )) ;;
            down)  sel=$(( (sel + 1) % n )) ;;
            home|pgup) sel=0 ;;
            end|pgdn)  sel=$(( n - 1 )) ;;
            space) toggle "$sel" ;;
            [1-9])
                if (( KEY <= n )); then sel=$(( KEY - 1 )); toggle "$sel"; fi ;;
            a) set_all 1 ;;
            n) set_all 0 ;;
            enter)
                count_on
                (( COUNT )) && break
                MSG="还没有勾选任何项目（Space 勾选，q 退出）" ;;
            q|esc) quit=1; break ;;
        esac
    done
    printf '\033[?25h'
    if [[ -n $old_int ]]; then eval "$old_int"; else trap - INT; fi
    if (( quit )); then
        clear_screen
        info " 已退出，没有做任何修改。"
        exit 0
    fi
}

# 没有方向键时（LT_PLAIN=1 或终端不支持）：输入编号切换
show_menu() {
    local i mark
    section "可清理的项目"
    for i in "${!ITEM_ID[@]}"; do
        if (( ! ITEM_AVAIL[i] )); then
            printf '  %s[-] %d  %s  %s%s\n' "$DIM" "$((i + 1))" "${ITEM_TITLE[i]}" "${ITEM_INFO[i]}" "$NC"
            continue
        fi
        mark=' '
        (( ITEM_ON[i] )) && mark="$GREEN$G_OK$NC"
        printf '  [%s] %s%d%s  %s  %s%s%s\n' "$mark" "$CYAN" "$((i + 1))" "$NC" "${ITEM_TITLE[i]}" "$DIM" "${ITEM_INFO[i]}" "$NC"
        [[ -n ${ITEM_NOTE[i]} ]] && printf '         %s%s%s\n' "$DIM" "${ITEM_NOTE[i]}" "$NC"
    done
}

choose_items_plain() {
    local input tok i toks total=${#ITEM_ID[@]}
    while true; do
        show_menu
        printf '\n %s输入编号切换选中（可输入多个，如 "5 8"），a 全选，n 全不选，回车下一步，q 退出%s\n' "$DIM" "$NC"
        read_tty ' > ' || READ_LINE=q
        input=$READ_LINE
        case "$input" in
            '')
                count_on
                (( COUNT )) && return
                warn "还没有勾选任何项目" ;;
            q|Q)  info " 已退出，没有做任何修改。"; exit 0 ;;
            a|A)  set_all 1 ;;
            n|N)  set_all 0 ;;
            *)
                read -ra toks <<<"${input//,/ }"
                for tok in "${toks[@]}"; do
                    # 先去掉前导零并限制有效位数，再按十进制计算。
                    if [[ $tok =~ ^0*([1-9][0-9]*)$ ]] &&
                       (( ${#BASH_REMATCH[1]} <= ${#total} && 10#${BASH_REMATCH[1]} <= total )); then
                        i=$((10#${BASH_REMATCH[1]} - 1))
                        if (( ITEM_AVAIL[i] )); then
                            ITEM_ON[i]=$((1 - ITEM_ON[i]))
                        else
                            warn "${ITEM_TITLE[i]}：${ITEM_INFO[i]}"
                        fi
                    else
                        warn "无效输入：$tok"
                    fi
                done
                ;;
        esac
    done
}

# systemd 用无符号 64 位表示字节和微秒，find 的时间按有符号 64 位秒计。
ask_cleanup_number() {
    local prompt=$1 def=$2 limit=$3 value unit='' re='^0*([0-9]+)$'
    [[ $3 == size ]] && re='^0*([0-9]+)([[:blank:]]*([KkMmGg])[Bb]?)?$'
    while true; do
        read_tty " $YELLOW?$NC $prompt ${DIM}[$def]$NC: " || return 2
        value=${READ_LINE:-$def}
        if [[ $value =~ $re ]]; then
            value=${BASH_REMATCH[1]}
            if [[ $3 == size ]]; then
                unit=${BASH_REMATCH[3]:-M}
                unit=${unit^^}
                case $unit in
                    K) limit=18014398509481983 ;;
                    M) limit=17592186044415 ;;
                    G) limit=17179869183 ;;
                esac
            fi
            # 先比较位数，避免超长输入在算术比较时回绕。
            if (( ${#value} <= ${#limit} && 10#$value <= limit )); then
                printf '%s%s' "$value" "$unit"
                return
            fi
        fi
        warn '格式无效或数值过大，请重新输入。'
    done
}

# 选中项目的细节设置
configure_selected() {
    (( ASSUME_YES )) && return
    local p
    if is_on kernels; then
        section "旧内核"
        for p in "${KERNEL_PURGE[@]}"; do printf '   %s%s%s 删除  %s\n' "$RED" "$G_ERR" "$NC" "$p"; done
        for p in "${KERNEL_KEEP[@]}"; do printf '   %s%s%s 保留  %s\n' "$GREEN" "$G_OK" "$NC" "$p"; done
    fi
    if is_on journal; then
        section "systemd 日志"
        JOURNAL_KEEP_DAYS=$(ask_cleanup_number "保留最近几天（0 不限天数）" "$JOURNAL_KEEP_DAYS" 213503982) || return 2
        JOURNAL_MAX_SIZE=$(ask_cleanup_number "总大小上限（100、100m、1GB，默认 M，0 不限）" "$JOURNAL_MAX_SIZE" size) || return 2
    fi
    if is_on tmp && [[ $TMP_POLICY == files ]]; then
        section "临时文件"
        TMP_MAX_AGE_DAYS=$(ask_cleanup_number "访问、修改和状态变更均超过几天（0 仍需满一天）" "$TMP_MAX_AGE_DAYS" 106751991167300) || return 2
    fi
    if is_on docker; then
        section "Docker 清理程度"
        printf '   %s1%s  停止的容器、未使用的网络、悬空镜像、构建缓存 %s（保留卷）%s\n' "$CYAN" "$NC" "$DIM" "$NC"
        printf '   %s2%s  再加上所有没被容器使用的镜像 %s（之后需要重新拉取）%s\n' "$CYAN" "$NC" "$DIM" "$NC"
        printf '   %s3%s  再加上未使用的匿名卷 %s（数据会永久丢失）%s\n' "$CYAN" "$NC" "$RED" "$NC"
        DOCKER_LEVEL=$(ask_value "请选择 1、2 或 3" "$DOCKER_LEVEL" '^[123]$') || return 2
        if [[ $DOCKER_LEVEL == 3 ]] && ! ask_yn "清理后未被引用的匿名卷可能永久丢失，确定吗？" n; then
            DOCKER_LEVEL=2
            info "   已改为程度 2，保留数据卷。"
        fi
    fi
    return 0
}

show_plan() {
    local i id extra
    section "即将执行"
    for i in "${!ITEM_ID[@]}"; do
        (( ITEM_ON[i] )) || continue
        id=${ITEM_ID[i]}; extra=''
        case "$id" in
            journal)
                if [[ $JOURNAL_KEEP_DAYS == 0 ]]; then extra='不限天数'; else extra="保留 $JOURNAL_KEEP_DAYS 天"; fi
                if [[ $JOURNAL_MAX_SIZE == 0[KMG] ]]; then
                    if [[ $JOURNAL_KEEP_DAYS == 0 ]]; then extra='跳过日志清理'; else extra+='，不限大小'; fi
                else
                    extra+="，上限 $JOURNAL_MAX_SIZE"
                fi ;;
            tmp)
                extra='/tmp、/var/tmp，无法识别所有在用文件。'
                if [[ $TMP_POLICY == system ]]; then
                    extra+='按本机 tmpfiles 规则执行，可能没有匹配项'
                else
                    extra+="仅顶层普通文件，跳过 fuser 检出的占用，三个时间均超过 ${TMP_MAX_AGE_DAYS} 天"
                fi ;;
            docker)
                extra='停止的容器、闲置网络、构建缓存'
                if [[ $DOCKER_LEVEL == 1 ]]; then extra+='、悬空镜像'; else extra+='、所有闲置镜像'; fi
                if [[ $DOCKER_LEVEL == 3 ]]; then extra+='、闲置匿名卷（不可恢复）'; fi ;;
        esac
        printf ' %s%s%s %s%s\n' "$CYAN" "$G_SEL" "$NC" "${ITEM_TITLE[i]}" "${extra:+  $DIM$extra$NC}"
    done
}

# -----------------------------------------------------------------------------
# 执行
# -----------------------------------------------------------------------------
run_step() {
    local title=$1 fn=$2
    STEP_SKIPPED=0
    printf '\n %s%s%s %s%s%s\n' "$CYAN" "$G_SEL" "$NC" "$BOLD" "$title" "$NC"
    if ! "$fn"; then
        warn "「$title」失败，请检查上方错误。"
        return 1
    fi
    if (( STEP_SKIPPED )); then
        info "   已跳过。"
    elif (( ! DRY_RUN )); then
        ok "命令执行成功。"
    fi
}

main() {
    parse_args "$@"
    [[ $EUID -eq 0 ]] || die "请使用 root 权限运行：sudo bash $0"
    (( ASSUME_YES || HAVE_TTY )) || die "没有可交互的终端。非交互运行请加 --yes（按默认勾选清理）。"

    detect_system
    (( ASSUME_YES )) || clear_screen
    print_banner
    step "正在扫描系统，请稍候 ..."
    local scan_failed=0
    scan_all || scan_failed=1

    choose_items
    count_on
    if (( COUNT == 0 )); then
        info " 没有选中任何项目，已退出。"
        return "$scan_failed"
    fi

    (( ASSUME_YES )) || page "系统清理 $G_ARROW 确认"
    configure_selected || { info " 已取消，没有做任何修改。"; return 0; }
    show_plan
    if (( ! ASSUME_YES )) && (( ! DRY_RUN )); then
        printf '\n'
        ask_yn "确认开始清理？" n || { info " 已取消，没有做任何修改。"; exit 0; }
    fi

    local i start_avail end_avail failed=0 skipped=0 passed=0 label=执行成功
    start_avail=$(disk_avail_kb) || start_avail=''
    for i in "${!ITEM_ID[@]}"; do
        (( ITEM_ON[i] )) || continue
        if ! run_step "${ITEM_TITLE[i]}" "step_${ITEM_ID[i]}"; then
            failed=$((failed + 1))
        elif (( STEP_SKIPPED )); then
            skipped=$((skipped + 1))
        else
            passed=$((passed + 1))
        fi
    done

    term_size; hr "$UI_W"
    printf '\n%s\n' "$HR"
    if (( DRY_RUN )); then
        label=已预演
        info "DRY-RUN 结束，没有做任何修改。"
    else
        end_avail=$(disk_avail_kb) || end_avail=''
        if [[ $start_avail =~ ^[0-9]+$ && $end_avail =~ ^[0-9]+$ ]]; then
            info "根分区可用空间（含同期其他活动）：$(human_kb "$start_avail") → $(human_kb "$end_avail")"
        fi
    fi
    info "$label $passed 项，跳过 $skipped 项，失败 $failed 项。"
    if (( scan_failed )); then
        warn "另有项目扫描失败，未纳入执行统计。"
        return 1
    fi
    (( failed == 0 ))
}

main "$@"
