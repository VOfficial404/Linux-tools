#!/usr/bin/env bash
# 由 build.sh 生成，请修改 src/swap.sh 和 lib/ 下的公共库。
#
# Swap 管理脚本（Debian 12 / 13）
#
# 参考 spiritLHLS/addswap 的功能编写：添加 / 调整 / 删除 swap 文件，设置 swappiness。
#
# 用法：
#   sudo bash swap.sh                  交互式菜单
#   sudo bash swap.sh --add 2G         添加 2G 的 /swapfile（已有时改为 2G），单位可用 M / G，不写单位按 MB
#   sudo bash swap.sh --remove         删除 /swapfile
#   sudo bash swap.sh --swappiness 10  设置 swappiness 并永久保存
#
# 与参考脚本的不同：
#   * 删除时只关闭 /swapfile，不用 swapoff -a，不会顺带关掉 swap 分区和 zram
#   * 修改 /etc/fstab 前先备份，只处理第一列正好是 /swapfile 的那一行
#   * 创建前检查磁盘剩余空间；btrfs 上按要求关闭写时复制；
#     预分配的文件无法启用时，自动改用 dd 真正写一遍再试
#   * swappiness 写到 /etc/sysctl.d/（Debian 13 已不再读取 /etc/sysctl.conf）
#   * 容器（OpenVZ / LXC / Docker）里不添加 swap：容器没有权限启用 swap。
#     参考脚本在 OpenVZ 上是改写 /proc/meminfo 显示的数字，并没有真正增加可用内存，这里不这样做

set -uo pipefail

SWAPFILE="/swapfile"
# 文件名带 zz：systemd 按文件名顺序应用 sysctl.d，排在其他 99-*.conf 之后才能最终生效
SYSCTL_FILE="/etc/sysctl.d/99-zz-swappiness.conf"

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

  （不带参数）          打开交互式菜单
  -a, --add <大小>      添加 /swapfile，已有时调整为该大小。例：2G、512M、1024（MB）
  -r, --remove          删除 /swapfile（不影响 swap 分区和 zram）
  -s, --swappiness <N>  设置 swappiness（0-100）并永久保存
  -h, --help            显示本帮助
EOF
}

# -----------------------------------------------------------------------------
# 工具函数
# -----------------------------------------------------------------------------
human_mb() { awk -v m="${1:-0}" 'BEGIN { if (m >= 1024) printf "%.1fG", m / 1024; else printf "%dM", m }'; }

# mem_mb <字段>：读取 /proc/meminfo 里的某一项，单位 MB
mem_mb() { awk -v k="$1:" '$1 == k && $2 ~ /^[0-9]+$/ && $3 == "kB" { printf "%.0f\n", int($2 / 1024); found=1; exit } END { if (!found) exit 1 }' /proc/meminfo; }

# parse_size <输入>：2G / 512M / 1024 / 2GB -> MB；格式不对时返回 1
parse_size() {
    local factor=1
    # 在 Bash 整数运算前限制有效位数，连同 G 到 M 的换算也不会溢出。
    [[ $1 =~ ^0*([0-9]{1,15})([[:blank:]]*([MmGg])[Bb]?)?$ ]] || return 1
    [[ ${BASH_REMATCH[3]} == [Gg] ]] && factor=1024
    echo $(( 10#${BASH_REMATCH[1]} * factor ))
}

# 建议大小：内存 ≤2G 取 2 倍，≤8G 取 1 倍，更大取 4G；按 256M 取整
# （参考脚本一律取 2 倍，大内存机器上会白白占掉很多磁盘）
recommend_mb() {
    local ram mb
    ram=$(mem_mb MemTotal) && [[ $ram =~ ^[1-9][0-9]{0,14}$ ]] || return 1
    if (( ram <= 2048 )); then
        mb=$(( ram * 2 ))
    elif (( ram <= 8192 )); then
        mb=$ram
    else
        mb=4096
    fi
    echo $(( (mb + 255) / 256 * 256 ))
}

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

# -----------------------------------------------------------------------------
# 状态
# -----------------------------------------------------------------------------
# status_header：当前内存和 swap 情况放进 MENU_HEADER（菜单标题下方）
status_header() {
    local total avail st sf name type size used
    if ! total=$(mem_mb MemTotal) || ! avail=$(mem_mb MemAvailable) ||
       ! st=$(mem_mb SwapTotal) || ! sf=$(mem_mb SwapFree); then
        MENU_HEADER+=(" $YELLOW$G_WARN 读取内存或 swap 状态失败。$NC")
        return 0
    fi
    KV_W=10
    kv 内存 "共 $(human_mb "$total") $DIM$G_DOT$NC 可用 $(human_mb "$avail")"; MENU_HEADER+=("$KV")
    if (( st > 0 )); then
        badge "on|共 $(human_mb "$st") $G_DOT 已用 $(human_mb $(( st - sf )))"
    else
        badge "warn|未启用"
    fi
    kv Swap "$BADGE"; MENU_HEADER+=("$KV")
    kv swappiness "$(cat /proc/sys/vm/swappiness 2>/dev/null || echo 未知) ${DIM}（越小越晚用 swap）$NC"; MENU_HEADER+=("$KV")
    # 每个 swap 设备一行：文件、分区、zram
    while read -r name type size used; do
        [[ -n $name ]] || continue
        kv "" "$name $DIM$G_DOT $type $G_DOT $size，已用 $used$NC"; MENU_HEADER+=("$KV")
    done < <(swapon --noheadings --show=NAME,TYPE,SIZE,USED 2>/dev/null)
    [[ -n $CONTAINER ]] && MENU_HEADER+=(" $YELLOW$G_WARN 当前在容器（$CONTAINER）里，无法添加 swap$NC")
    return 0
}

# -----------------------------------------------------------------------------
# 添加 / 删除
# -----------------------------------------------------------------------------
# 探测失败与未启用必须分开处理。仅允许操作已启用或签名明确的普通文件。
inspect_swapfile() {
    local status=0 detected_type
    if [[ -L $SWAPFILE || ( -e $SWAPFILE && ! -f $SWAPFILE ) ]]; then
        warn "$SWAPFILE 不是普通文件。"
        return 1
    fi
    swapfile_active || status=$?
    case $status in
        0) [[ -f $SWAPFILE ]] || return 1; was_active=1 ;;
        1)
            if [[ -f $SWAPFILE ]]; then
                detected_type=$(blkid -p -s TYPE -o value "$SWAPFILE" 2>/dev/null) &&
                    [[ $detected_type == swap ]] || { warn "无法确认 $SWAPFILE 是 swap 文件。"; return 1; }
            fi ;;
        *) warn "查询 swap 状态失败。"; return 1 ;;
    esac
}

stop_swapfile() {
    local used avail
    used=$(swapon --noheadings --raw --bytes --show=NAME,USED 2>/dev/null |
        awk -v f="$SWAPFILE" 'index($0, f " ") == 1 { print substr($0, length(f) + 2) }') &&
        [[ $used =~ ^[0-9]{1,18}$ ]] || { warn "查询 $SWAPFILE 用量失败。"; return 1; }
    avail=$(mem_mb MemAvailable) && [[ $avail =~ ^[0-9]{1,15}$ ]] || { warn "查询可用内存失败。"; return 1; }
    used=$(( (10#$used + 1048575) / 1048576 ))
    if (( used > 10#$avail )); then
        warn "$SWAPFILE 里有约 $(human_mb "$used") 数据，可用内存只有 $(human_mb "$avail")，关闭可能导致进程被系统杀掉。"
        ask_yn "仍要关闭吗？" n || return 1
    fi
    step "正在关闭 $SWAPFILE（里面的数据会移回内存，可能需要一点时间）..."
    swapoff "$SWAPFILE" || { warn "swapoff 失败。"; return 1; }
}

resume_swapfile() {
    swapon "$SWAPFILE" || warn "重新启用 $SWAPFILE 失败，请手动检查。"
}

remove_swapfile() {
    local was_active=0 entry_status=0
    inspect_swapfile || return 1
    fstab_has_swapfile || entry_status=$?
    (( entry_status < 2 )) || { warn "无法读取 /etc/fstab。"; return 1; }
    if [[ ! -e $SWAPFILE && $entry_status == 1 ]]; then
        info " 没有 $SWAPFILE，无需删除。其他 swap 未改动。"
        return 0
    fi
    if (( was_active )); then stop_swapfile || return 1; fi
    if ! fstab_remove_swapfile; then
        warn "更新 /etc/fstab 失败，保留 $SWAPFILE。"
        if (( was_active )); then resume_swapfile; fi
        return 1
    fi
    if ! rm -f -- "$SWAPFILE"; then
        if (( was_active )); then resume_swapfile; fi
        if (( entry_status == 0 )); then fstab_add_swapfile || warn "恢复挂载表失败。"; fi
        return 1
    fi
    ok "已删除 $SWAPFILE"
}

replace_swapfile() {
    local dir=$1 mb=$2 was_active=0 rc=0 identity
    identity=$(stat -c '%d:%i' -- "$dir/new") || return 1
    inspect_swapfile || return 1
    if (( was_active )); then stop_swapfile || return 1; fi
    if [[ -f $SWAPFILE ]] && ! mv -T -- "$SWAPFILE" "$dir/old"; then
        if (( was_active )); then resume_swapfile; fi
        return 1
    fi
    activate_swap "$dir/new" "$mb" || rc=$?
    if (( rc == 0 )); then
        rm -f -- "$dir/old" || return 1
        return 0
    fi
    if (( rc == 3 )); then
        # 首次添加时保留运行中的 Swap。调整大小时先核对身份和内存，再切回旧文件。
        [[ -f $dir/old ]] || { warn "新文件仍在使用，请修复挂载表。"; return 1; }
        if [[ -L $SWAPFILE || $(stat -c '%d:%i' -- "$SWAPFILE") != "$identity" ]] ||
           ! stop_swapfile; then
            warn "不能安全切回旧文件，已保留 $dir/old，请核对当前 Swap。"
            return 1
        fi
        if [[ -L $SWAPFILE || $(stat -c '%d:%i' -- "$SWAPFILE") != "$identity" ]] ||
           ! mv -T -- "$SWAPFILE" "$dir/new"; then
            warn "无法移开新文件，已保留 $dir/old，请手动核对并启用 Swap。"
            return 1
        fi
    fi
    if [[ -f $dir/old ]]; then
        if swap_publish "$dir/old"; then
            if (( was_active )); then resume_swapfile; fi
        else
            warn "保留原文件 $dir/old，请检查当前 swap 状态。"
        fi
    fi
    return 1
}

add_swap() {
    local mb=$1 dir fstype entry_status=0 was_active=0
    [[ -z $CONTAINER ]] || { warn "当前在容器（$CONTAINER）里，请在宿主机上调整 swap。"; return 1; }
    (( mb >= 64 )) || { warn "swap 至少要 64M。"; return 1; }
    inspect_swapfile || return 1
    fstab_has_swapfile || entry_status=$?
    (( entry_status < 2 )) || { warn "无法读取 /etc/fstab。"; return 1; }
    fstype=$(swap_filesystem "$mb") || { warn "检查文件系统或剩余空间失败。"; return 1; }
    dir=$(mktemp -d "$SWAPFILE.tmp.XXXXXXXX") || return 1
    step "正在创建 $(human_mb "$mb") 的 $SWAPFILE ..."
    if ! prepare_swap "$dir" "$mb" "$fstype" || ! replace_swapfile "$dir" "$mb"; then
        cleanup_swap "$dir"
        warn "创建或调整 $SWAPFILE 失败。"
        return 1
    fi
    cleanup_swap "$dir"
    ok "已启用 $(human_mb "$mb") 的 $SWAPFILE，并写入 /etc/fstab，重启后自动生效。"
    swapon --show | sed "s/^/   /"
}

# -----------------------------------------------------------------------------
# swappiness
# -----------------------------------------------------------------------------
set_swappiness() {
    local v=${1:-} others
    if [[ ! $v =~ ^0*[0-9]{1,3}$ ]] || (( 10#$v > 100 )); then
        warn "swappiness 必须是 0 到 100 之间的整数：$v"
        return 1
    fi
    v=$(( 10#$v ))
    local tmp
    if [[ -L $SYSCTL_FILE || ( -e $SYSCTL_FILE && ! -f $SYSCTL_FILE ) ]]; then
        warn "拒绝写入非普通文件 $SYSCTL_FILE。"
        return 1
    fi
    tmp=$(mktemp "$SYSCTL_FILE.tmp.XXXXXXXX") || { warn "无法创建 $SYSCTL_FILE 临时文件。"; return 1; }
    if ! printf '# 由 Linux-tools swap.sh 生成\nvm.swappiness = %s\n' "$v" > "$tmp" || ! chmod 644 "$tmp"; then
        rm -f -- "$tmp"
        warn "写入 $SYSCTL_FILE 临时文件失败。"
        return 1
    fi
    if ! sysctl -q -w vm.swappiness="$v"; then
        rm -f -- "$tmp"
        warn "设置失败（容器里通常无权修改）。"
        return 1
    fi
    if ! mv -fT -- "$tmp" "$SYSCTL_FILE"; then
        rm -f -- "$tmp"
        warn "swappiness 已临时设为 $v，但保存到 $SYSCTL_FILE 失败，重启后可能失效。"
        return 1
    fi
    ok "swappiness 已设为 $v，并保存到 $SYSCTL_FILE"

    others=$(grep -lsE '^[[:space:]]*vm\.swappiness[[:space:]]*=' \
        /etc/sysctl.conf /etc/sysctl.d/*.conf /run/sysctl.d/*.conf /usr/lib/sysctl.d/*.conf 2>/dev/null |
        grep -vxF "$SYSCTL_FILE" || true)
    if [[ -n $others ]]; then
        warn "以下文件也设置了 vm.swappiness。开机时按文件名排序，排在最后的生效，$SYSCTL_FILE 一般排在最后："
        printf '      %s\n' $others >&2
    fi
}

# -----------------------------------------------------------------------------
# 交互式菜单
# -----------------------------------------------------------------------------
interactive_add() {
    local rec input mb
    rec=$(recommend_mb) || { warn "查询总内存失败。"; return 1; }
    page "Swap 管理 $G_ARROW 添加 / 调整"
    kv 建议大小 "$BOLD$(human_mb "$rec")$NC ${DIM}（内存 ≤2G 取 2 倍，≤8G 取 1 倍，更大取 4G）$NC"; info "$KV"
    printf '\n'
    while true; do
        input=$(ask_value "swap 大小（如 1G、512M，纯数字按 MB）" "${rec}M" '.*') || return 2
        mb=$(parse_size "$input") && break
        warn "大小格式不对：$input"
    done
    if [[ -e $SWAPFILE ]]; then
        ask_yn "已有 $SWAPFILE，将改为 $(human_mb "$mb")（先准备新文件再切换），继续吗？" y || return 0
    else
        ask_yn "创建 $(human_mb "$mb") 的 $SWAPFILE 吗？" y || return 0
    fi
    printf '\n'
    add_swap "$mb"
}

interactive_remove() {
    page "Swap 管理 $G_ARROW 删除"
    if [[ -e $SWAPFILE ]] || fstab_has_swapfile; then
        ask_yn "删除 $SWAPFILE 吗？（swap 分区和 zram 不受影响）" n || return 0
        printf '\n'
    fi
    remove_swapfile
}

interactive_swappiness() {
    local v
    page "Swap 管理 $G_ARROW swappiness"
    info " 范围 0-100，数值越小，系统越晚开始使用 swap。"
    info " ${DIM}Debian 默认 60，小内存 VPS 常用 10。$NC"
    printf '\n'
    v=$(ask_value "swappiness" "$(cat /proc/sys/vm/swappiness 2>/dev/null || echo 60)" '^[0-9]+$') || return 2
    printf '\n'
    set_swappiness "$v"
}

menu() {
    local last=1 rec
    while true; do
        menu_reset
        status_header
        if [[ -e $SWAPFILE ]]; then
            menu_item 1 "调整 swap 大小" "info|重新创建 $SWAPFILE"
            menu_item 2 "删除 swap"      "info|只删 $SWAPFILE，分区和 zram 不动"
        else
            if rec=$(recommend_mb); then
                menu_item 1 "添加 swap" "info|建议 $(human_mb "$rec")"
            else
                menu_item 1 "添加 swap" "warn|无法读取内存大小"
            fi
            menu_item 2 "删除 swap"      "off|没有 $SWAPFILE"
        fi
        menu_item 3 "设置 swappiness" "info|当前 $(cat /proc/sys/vm/swappiness 2>/dev/null || echo 未知)"
        menu_blank
        menu_item 0 "$BACK_LABEL"
        menu_run "Swap 管理" 0 "$last"
        last=$MENU_CHOICE
        case $MENU_CHOICE in
            1) interactive_add ;;
            2) interactive_remove ;;
            3) interactive_swappiness ;;
            *) clear_screen; return 0 ;;
        esac
        pause
    done
}

main() {
    local action='' arg='' mb
    case ${1:-} in
        -a|--add)        action=add; shift; arg="$*" ;;
        -r|--remove)     (( $# == 1 )) || die "删除操作不接受附加参数。"; action=remove ;;
        -s|--swappiness) (( $# == 2 )) || die "请指定一个 swappiness 值。"; action=swappiness; arg=$2 ;;
        -h|--help)       usage; exit 0 ;;
        '') ;;
        *) usage >&2; die "未知参数：$1" ;;
    esac
    [[ $EUID -eq 0 ]] || die "请使用 root 权限运行：sudo bash $0"
    detect_container

    case $action in
        add)
            mb=$(parse_size "$arg") || die "大小格式不对：${arg:-（空）}，例：2G、512M、1024"
            add_swap "$mb" ;;
        remove)     remove_swapfile ;;
        swappiness) set_swappiness "$arg" ;;
        '')
            (( HAVE_TTY )) || die "需要交互式终端。非交互使用请加 --add / --remove / --swappiness。"
            menu ;;
    esac
}

main "$@"
