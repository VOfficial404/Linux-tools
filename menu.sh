#!/usr/bin/env bash
# 由 build.sh 生成，请修改 src/menu.sh 和 lib/ 下的公共库。
#
# Linux-tools 总控菜单
#
# 用法：
#   在仓库目录里：         sudo bash menu.sh
#   只下载这一个文件：     curl -fsSL https://raw.githubusercontent.com/VOfficial404/Linux-tools/main/menu.sh -o menu.sh && sudo bash menu.sh
#
# 操作：↑↓（或 j / k）选择，回车执行；也可以直接输入编号再回车。q 退出，子菜单里 Esc 返回。
#
# 环境变量：
#   LT_REPO_RAW   在线下载子脚本的地址，可改成自己的 fork 或镜像
#   LT_ASCII=1    只用 ASCII 字符画线和图标（终端里的线条、圆点显示成方块或错位时用）
#   LT_PLAIN=1    不用方向键菜单，改为输入编号（终端不支持光标控制时用）
#
# 把仓库里的各个脚本集中到一个交互式菜单里。
# 子脚本仍然各自独立，也可以单独运行；本脚本只负责询问参数、调用和汇报结果。
#
# 整合版只用内置副本。menu.sh 优先用同目录的仓库文件，缺少时通过 HTTPS 下载。
# 在线入口与整合版由 build.sh 生成。请修改 src/menu.sh 后重新构建。

set -uo pipefail

# 通过管道或 bash -c 运行时没有脚本路径，此时不找本地仓库
BASE_DIR=''
if [[ -n ${BASH_SOURCE[0]:-} && -f ${BASH_SOURCE[0]} ]]; then
    BASE_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
fi

# 在线下载地址，可用环境变量改成自己的分支或镜像
REPO_RAW="${LT_REPO_RAW:-https://raw.githubusercontent.com/VOfficial404/Linux-tools/main}"

# 以下都是相对仓库根目录的路径
CLEAR="Debian/clear.sh"
XANMOD="Debian/xanmod-kernel.sh"
SINGBOX="Debian/singbox.sh"
Q_SH="Debian/q.sh"
GOLANG="Debian/golong.sh"
SWAP_SH="Debian/swap.sh"
SSH_KEYONLY="Debian/ssh-keyonly.sh"
HOSTNAME_SH="Debian/hostname.sh"
DOCKER_SH="Debian/docker.sh"
CVE_98432_SH="Debian/cve-2026-98432.sh"
CVE_99288_SH="Debian/cve-2026-99288.sh"
SSH_CHECK="ssh-check.sh"

# 第三方脚本：不在本仓库里，也不打包进整合版，每次都从上游原样下载最新版运行，不做任何修改
TCPQUALITY_URL="https://raw.githubusercontent.com/ibsgss/TcpQuality/main/runTcpQuality.sh"
NODEQUALITY_URL="https://run.NodeQuality.com"
REGIONCHECK_URL="https://raw.githubusercontent.com/1-stream/RegionRestrictionCheck/main/check.sh"

BUNDLED=0  # build.sh 在嵌入子脚本时置为 1
MOTD_FILE="/etc/motd"
MOTD_DIR="/etc/update-motd.d"
MOTD_BACKUP="/etc/motd.bak-linux-tools"

# 退出时删除临时目录，并恢复光标和终端设置（方向键菜单会隐藏光标）
TUI=0
STTY_SAVED=''
cleanup() {
    [[ -z $WORK_DIR ]] || rm -rf -- "$WORK_DIR"
    if (( TUI )); then
        { printf '\033[?25h' >/dev/tty; [[ -n $STTY_SAVED ]] && stty "$STTY_SAVED" </dev/tty; } 2>/dev/null
    fi
}

WORK_DIR=''
# Ctrl-C 时走正常退出流程，保证上面的清理会执行
trap 'printf "\n"; exit 130' INT

# GitHub 下载失败时，motd 文件再试一次这些短链接
declare -A MOTD_URL=(
    [20-DSH-32]="https://lnk.ixwx.de/dsh-32"
    [20-DSH-mono-32]="https://lnk.ixwx.de/dsh-mono-32"
    [25-sysinfo]="https://lnk.ixwx.de/sysinfo"
)

# -----------------------------------------------------------------------------
# 终端外观、提问、排版（公共代码，见 lib/ui.sh）
# -----------------------------------------------------------------------------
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

# 退出时要恢复的终端设置
(( TUI )) && { STTY_SAVED=$(stty -g </dev/tty 2>/dev/null) || STTY_SAVED=''; }

# bar <百分比> <格数>：彩色占用条放进 BAR（70% 以上变黄，90% 以上变红）
bar() {
    local pct=$1 n=$2 fill color=$GREEN f e
    (( pct > 100 )) && pct=100
    (( pct < 0 )) && pct=0
    fill=$(( (pct * n + 50) / 100 ))
    if (( pct >= 90 )); then color=$RED; elif (( pct >= 70 )); then color=$YELLOW; fi
    printf -v f '%*s' "$fill" ''
    printf -v e '%*s' "$(( n - fill ))" ''
    BAR="$color${f// /$G_BAR}$NC$DIM${e// /$G_BAR0}$NC"
}

# human_kb <KB>：放进 HUMAN，如 1.9G、512M
human_kb() {
    local kb=$1
    if (( kb >= 1048576 )); then
        printf -v HUMAN '%d.%dG' $(( kb / 1048576 )) $(( kb % 1048576 * 10 / 1048576 ))
    elif (( kb >= 1024 )); then
        HUMAN="$(( kb / 1024 ))M"
    else
        HUMAN="${kb}K"
    fi
}

# -----------------------------------------------------------------------------
# 菜单组件（公共代码，见 lib/menu.sh）
# -----------------------------------------------------------------------------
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

# -----------------------------------------------------------------------------
# 取子脚本：整合版只用内置副本，独立菜单优先读本地文件
# -----------------------------------------------------------------------------
# 整合版里每个文件对应一个函数，如 Debian/clear.sh -> payload_Debian_clear_sh
payload_fn() { printf 'payload_%s' "${1//[^A-Za-z0-9]/_}"; }

# 当前用的是哪种来源（显示在菜单顶部）
script_source() {
    if (( BUNDLED )); then
        printf '整合版内置'
    elif [[ -n $BASE_DIR && -f $BASE_DIR/$CLEAR ]]; then
        printf '本地仓库 %s' "$BASE_DIR"
    else
        printf '在线下载 %s' "${REPO_RAW#https://}"
    fi
}

# download <网址> <输出文件>：确认拿到的是脚本（以 #! 开头）才算成功，
# 避免链接失效时把空文件或一张网页当脚本运行
download() {
    local url=$1 out=$2 part="$2.part"
    [[ $url == https://* ]] || { warn "仅支持 HTTPS 下载"; return 1; }
    rm -f -- "$part" || return 1
    if command -v curl >/dev/null 2>&1; then
        curl -q -fsSL --proto '=https' --proto-redir '=https' --max-time 60 -o "$part" -- "$url"
    elif command -v wget >/dev/null 2>&1; then
        # GNU Wget 的 --https-only 主要约束递归下载。回退时仅接受 HTTPS 直链。
        wget --no-config -q --max-redirect=0 -T 60 -t 2 -O "$part" -- "$url"
    else
        warn "没有 curl 也没有 wget，无法下载"
        return 1
    fi && [[ -s $part && $(head -c 2 "$part") == '#!' ]] &&
        bash -n -- "$part" && mv -f -- "$part" "$out" && return 0
    rm -f -- "$part"
    return 1
}

# fetch_script <相对路径>：把子脚本准备好，输出它的完整路径
fetch_script() {
    local rel=$1 out="$WORK_DIR/$1" fn name
    if (( BUNDLED )); then
        fn=$(payload_fn "$rel")
        declare -F "$fn" >/dev/null || { warn "整合版缺少 $rel，请重新构建"; return 1; }
        if [[ ! -s $out ]]; then
            mkdir -p -- "$(dirname "$out")" && "$fn" >"$out.part" &&
                [[ -s $out.part ]] && mv -f -- "$out.part" "$out" || {
                rm -f -- "$out.part"
                warn "无法写入内置脚本 $rel"
                return 1
            }
        fi
        printf '%s' "$out"
        return
    fi
    if [[ -n $BASE_DIR && -f $BASE_DIR/$rel ]]; then
        printf '%s' "$BASE_DIR/$rel"
        return
    fi
    [[ -s $out ]] && { printf '%s' "$out"; return; }   # 本次运行已经取过
    mkdir -p -- "$(dirname "$out")" || return 1

    printf ' %s下载 %s ...%s\n' "$DIM" "$rel" "$NC" >&2
    if download "$REPO_RAW/$rel" "$out"; then
        printf '%s' "$out"
        return
    fi
    name=${rel##*/}
    if [[ -n ${MOTD_URL[$name]:-} ]] && download "${MOTD_URL[$name]}" "$out"; then
        printf '%s' "$out"
        return
    fi
    rm -f -- "$out"
    warn "无法获取 $rel（本地没有，下载也失败）"
    return 1
}

# 子脚本输出前后的分隔线
run_banner() {
    local label=" $1 " w
    term_size
    text_width "$label"
    hr $(( UI_W - WIDTH - 3 ))
    printf '%s%s%s%s%s\n' "$DIM" "$G_HR$G_HR" "$label" "$NC" "$HR"
}

# run_script [变量=值 ...] <相对路径> [参数...]
# 子脚本在独立进程里运行；Ctrl-C 只会中断子脚本，然后回到菜单
run_script() {
    local envs=() path rel rc
    while [[ ${1:-} =~ ^[A-Z_][A-Z0-9_]*= ]]; do envs+=("$1"); shift; done
    rel=$1; shift
    path=$(fetch_script "$rel") || return 127

    run_banner "运行 $rel${1:+ $*}"
    printf '\n'
    trap ':' INT
    # LT_FROM_MENU=1：子脚本菜单里的「退出」显示成「返回主菜单」
    env LT_FROM_MENU=1 "${envs[@]}" bash "$path" "$@"
    rc=$?
    trap 'printf "\n"; exit 130' INT

    printf '\n'
    run_banner "结束"
    case $rc in
        0)   ok "$rel 执行完毕" ;;
        130) warn "$rel 已被中断（Ctrl-C）" ;;
        *)   warn "$rel 退出码 $rc，请查看上面的输出" ;;
    esac
    return $rc
}

# -----------------------------------------------------------------------------
# 系统信息与各项状态（状态格式见 badge）
# -----------------------------------------------------------------------------
detect_system() {
    OS_ID=''; OS_NAME='未知系统'
    if [[ -r /etc/os-release ]]; then
        # 用 "|" 分隔，避免空字段被吞掉
        IFS='|' read -r OS_ID OS_NAME < <(
            # shellcheck disable=SC1091
            . /etc/os-release
            printf '%s|%s\n' "${ID:-}" "${PRETTY_NAME:-未知系统}"
        )
    fi
    ARCH=$(uname -m)
    IS_CONTAINER=0
    if [[ -f /.dockerenv ]] || systemd-detect-virt --quiet --container 2>/dev/null; then
        IS_CONTAINER=1
    fi
    VIRT=$(systemd-detect-virt 2>/dev/null) || VIRT=''
    [[ $VIRT == none ]] && VIRT='物理机'
}

status_kernel() {
    if [[ $(uname -r) == *xanmod* ]]; then
        printf 'on|正在使用 XanMod'
    elif dpkg-query -W -f='${db:Status-Abbrev}\n' 'linux-xanmod*' 2>/dev/null | grep -q '^ii'; then
        printf 'warn|已安装 XanMod，重启后生效'
    else
        printf 'off|未安装'
    fi
}

status_singbox() {
    local v
    if command -v sing-box >/dev/null 2>&1; then
        v=$(sing-box version 2>/dev/null | awk 'NR == 1 { print $NF }')
        if systemctl is-active --quiet sing-box 2>/dev/null; then
            printf 'on|%s 运行中' "$v"
        else
            printf 'warn|%s 未运行' "$v"
        fi
    else
        printf 'off|未安装'
    fi
}

status_q() {
    if command -v q >/dev/null 2>&1; then printf 'on|已安装'; else printf 'off|未安装'; fi
}

status_swap() {
    local mb
    mb=$(awk '/^SwapTotal:/ { print int($2 / 1024); exit }' /proc/meminfo)
    if (( ${mb:-0} > 0 )); then
        printf 'on|%s %s swappiness %s' \
            "$(awk -v m="$mb" 'BEGIN { if (m >= 1024) printf "%.1fG", m / 1024; else printf "%dM", m }')" \
            "$G_DOT" "$(cat /proc/sys/vm/swappiness 2>/dev/null)"
    else
        printf 'warn|未启用'
    fi
}

# 只显示默认配置。Match 条件和正在运行的进程都可能与磁盘配置不同。
ssh_config_status() {
    local name value rest pw='' kbd=''
    while read -r name value rest; do
        case ${name,,} in
            passwordauthentication) pw=$value ;;
            kbdinteractiveauthentication|challengeresponseauthentication) kbd=$value ;;
        esac
    done
    case $pw:$kbd in
        no:no) printf 'on|配置已禁用密码与键盘交互' ;;
        yes:*) printf 'warn|配置允许密码' ;;
        *:yes) printf 'warn|键盘交互已开启' ;;
        *) printf 'info|配置待确认' ;;
    esac
}

status_ssh_login() {
    local sshd config
    sshd=$(command -v sshd 2>/dev/null || echo /usr/sbin/sshd)
    [[ -x $sshd ]] || { printf 'off|未安装 sshd'; return; }
    config=$("$sshd" -T 2>/dev/null) || { printf 'warn|无法读取配置'; return; }
    if ! systemctl is-active --quiet ssh.service sshd.service ssh.socket sshd.socket 2>/dev/null; then
        printf 'warn|未确认服务运行'
        return
    fi
    ssh_config_status <<<"$config"
}

status_docker() {
    local v
    if command -v docker >/dev/null 2>&1; then
        v=$(docker --version 2>/dev/null | awk '{ gsub(",", "", $3); print $3 }')
        if systemctl is-active --quiet docker 2>/dev/null; then
            printf 'on|%s 运行中' "$v"
        else
            printf 'warn|%s 未运行' "$v"
        fi
    else
        printf 'off|未安装'
    fi
}

status_go() {
    if [[ -x /usr/local/go/bin/go ]]; then
        printf 'on|%s' "$(GOTOOLCHAIN=local /usr/local/go/bin/go version 2>/dev/null | awk '{ print $3 }')"
    else
        printf 'off|未安装'
    fi
}

# 当前安装的 logo 文件名（没有则为空）。
# 手动安装时常用小写的 20-dsh-32，所以大小写都要认
installed_logo() {
    local f
    for f in "$MOTD_DIR"/20-[Dd][Ss][Hh]{,-32,-mono,-mono-32}; do
        [[ -f $f ]] && { printf '%s' "${f##*/}"; return; }
    done
}

status_motd() {
    local logo parts=()
    logo=$(installed_logo)
    [[ -n $logo ]] && parts+=("logo $logo")
    [[ -f $MOTD_DIR/25-sysinfo ]] && parts+=("系统信息面板")
    if (( ${#parts[@]} )); then
        printf 'on|%s' "${parts[*]}"
    else
        printf 'off|未安装'
    fi
}

# -----------------------------------------------------------------------------
# 主菜单
# -----------------------------------------------------------------------------
# cell <标签> <文字> <格宽>：固定宽度的一格（标签暗色），放进 CELL
cell() {
    fit "$2" $(( $3 - 7 ))
    pad $(( $3 - 7 - WIDTH ))
    CELL=" $DIM$1$NC  $FIT$PAD "
}

# usage_cell <标签> <百分比> <已用> <总量> <格宽> <条的格数>：带占用条的一格，放进 CELL
usage_cell() {
    local n=$6 text
    text="$2% $3/$4"
    bar "$2" "$n"
    fit "$text" $(( $5 - 8 - n ))
    pad $(( $5 - 8 - n - WIDTH ))
    CELL=" $DIM$1$NC  $BAR $FIT$PAD "
}

main_header() {
    local lw rw bn=10 mt=0 ma=0 dt=0 du=0 up=0 load ut a b c d e f hu ht
    lw=$(( UI_W * 55 / 100 ))
    rw=$(( UI_W - lw ))
    (( rw < 30 )) && { lw=$UI_W; rw=$UI_W; }
    (( rw < 34 )) && bn=6   # 两个占用条一样长

    read -r mt ma < <(awk '/^MemTotal:/ { t = $2 } /^MemAvailable:/ { a = $2 } END { print t + 0, a + 0 }' /proc/meminfo 2>/dev/null)
    read -r dt du < <(df -Pk / 2>/dev/null | awk 'NR == 2 { print $2 + 0, $3 + 0 }')
    up=$(awk '{ print int($1) }' /proc/uptime 2>/dev/null)
    load=$(awk '{ print $1 }' /proc/loadavg 2>/dev/null)
    up=${up:-0}
    if (( up >= 86400 )); then ut="$(( up / 86400 )) 天 $(( up % 86400 / 3600 )) 小时"
    elif (( up >= 3600 )); then ut="$(( up / 3600 )) 小时 $(( up % 3600 / 60 )) 分"
    else ut="$(( up / 60 )) 分钟"; fi

    cell 系统 "$OS_NAME" "$lw"; a=$CELL
    cell 主机 "$(hostname 2>/dev/null)${VIRT:+ $G_DOT $VIRT}" "$rw"; b=$CELL
    cell 内核 "$(uname -r) $G_DOT $ARCH" "$lw"; c=$CELL
    cell 运行 "$ut $G_DOT 负载 ${load:-?}" "$rw"; d=$CELL
    human_kb $(( ${mt:-0} - ${ma:-0} )); hu=$HUMAN; human_kb "${mt:-0}"; ht=$HUMAN
    usage_cell 内存 $(( ${mt:-0} ? (${mt:-0} - ${ma:-0}) * 100 / ${mt:-1} : 0 )) "$hu" "$ht" "$lw" "$bn"; e=$CELL
    human_kb "${du:-0}"; hu=$HUMAN; human_kb "${dt:-0}"; ht=$HUMAN
    usage_cell 磁盘 $(( ${dt:-0} ? ${du:-0} * 100 / ${dt:-1} : 0 )) "$hu" "$ht" "$rw" "$bn"; f=$CELL

    if (( lw == UI_W )); then
        MENU_HEADER=("$a" "$c" "$e" "$b" "$d" "$f")
    else
        MENU_HEADER=("$a$b" "$c$d" "$e$f")
    fi
    cell 脚本 "$(script_source)" "$UI_W"
    MENU_HEADER+=("$DIM${CELL//$NC/}$NC")
    local mode='在线版' mp='?' dp='?' host
    if (( BUNDLED )); then mode='整合版'; elif [[ -n $BASE_DIR && -f $BASE_DIR/$CLEAR ]]; then mode='本地版'; fi
    host=$(hostname 2>/dev/null) || host=''
    MENU_SOURCE="$mode${host:+  $G_DOT  $host}"
    (( ${mt:-0} > 0 )) && mp="$(( (mt-ma)*100/mt ))%"
    (( ${dt:-0} > 0 )) && dp="$(( du*100/dt ))%"
    MENU_SUMMARY=" 内存 $mp   磁盘 $dp   负载 ${load:-?}   $OS_NAME"
    if (( IS_CONTAINER )); then MENU_SUMMARY=" $YELLOW$G_WARN 容器$NC $MENU_SUMMARY"; fi
    if [[ $OS_ID != debian ]]; then MENU_SUMMARY=" $YELLOW$G_WARN 兼容性待确认$NC $MENU_SUMMARY"; fi
    (( IS_CONTAINER )) && MENU_HEADER+=(" $YELLOW$G_WARN 容器环境，内核和 Swap 操作受限$NC")
    [[ $OS_ID == debian ]] || MENU_HEADER+=(" $YELLOW$G_WARN 这些脚本为 Debian 12 / 13 编写，当前系统可能不完全兼容$NC")
    return 0
}

build_main_menu() {
    menu_reset
    main_header
    menu_group "系统维护" "1-8"
    menu_item 1  "系统清理"                "info|旧内核、日志、缓存、Docker" "先扫描每一项能释放多少空间，逐项勾选，确认后才删除；可以只预演"
    menu_item 2  "Swap 管理"               "$(status_swap)" "添加、调整、删除 /swapfile，设置 swappiness"
    menu_item 3  "XanMod 内核 + 网络优化"  "$(status_kernel)" "按 CPU 级别安装 XanMod 内核，开启 BBR 等网络参数，需要重启"
    menu_item 4  "SSH 漏洞检查"            "info|CVE-2024-6387 regreSSHion" "只读取 OpenSSH 版本判断是否受影响，不做任何修改"
    menu_item 5  "SSH 禁止密码登录"        "$(status_ssh_login)" "只允许密钥登录；应用前检查公钥，可以一键恢复"
    menu_item 6  "修改主机名"              "info|当前 $(hostname 2>/dev/null)" "同步 /etc/hosts，防止 cloud-init 重启后改回"
    menu_item 7  "CVE-2026-98432"          "info|9.8 分 $G_DOT 检测 / 修复 / 缓解" "TCP 握手 use-after-free：检测内核，升级修复，或先用 nftables 临时缓解"
    menu_item 8  "CVE-2026-99288"          "info|NoisyTCP $G_DOT 检测 / 修复 / 缓解" "远程让主机宕机的 TCP 竞态：检测内核和网卡，升级修复，或先临时缓解"
    menu_group "软件与界面" "9-13"
    menu_item 9  "sing-box 节点"           "$(status_singbox)" "官方 apt 源安装，配置 AnyTLS / AnyReality 节点并生成链接"
    menu_item 10 "q（DNS 查询工具）"       "$(status_q)" "添加官方 apt 源，安装或升级 q"
    menu_item 11 "Go 语言"                 "$(status_go)" "安装官方最新版或指定版本到 /usr/local/go，带 sha256 校验"
    menu_item 12 "Docker + Compose"        "$(status_docker)" "从 Docker 官方源（或国内镜像）安装、升级、卸载"
    menu_item 13 "SSH 登录面板（motd）"    "$(status_motd)" "SSH 登录时显示的 logo 和系统信息面板"
    menu_group "网络测试" "14-16   从第三方下载"
    menu_item 14 "TcpQuality 网络质量"     "info|ibsgss/TcpQuality" "TCP 网络质量测试，可选只测 IPv4、国际线路、全部测试"
    menu_item 15 "NodeQuality 综合测试"    "warn|会上传结果" "会将 IP 和测试结果上传至 nodequality.com，运行前再次确认"
    menu_item 16 "流媒体解锁检测"          "info|1-stream/RegionRestrictionCheck" "Netflix、Disney+、ChatGPT 等平台的地区解锁检测"
    menu_item 0  "退出工具箱" "info|q" "关闭菜单，保留终端会话"
}

# -----------------------------------------------------------------------------
# 各功能
# -----------------------------------------------------------------------------
do_clear() {
    menu_reset
    MENU_HEADER=(" ${DIM}先扫描并列出每一项能释放多少空间，逐项勾选，最后确认才删除。${NC}")
    menu_item 1 "开始清理" "info|扫描后逐项勾选"
    menu_item 2 "预演"     "info|同样选择，只显示将执行的命令，不做修改"
    menu_blank
    menu_item 0 "返回"
    menu_run "系统清理" 0
    case $MENU_CHOICE in
        1) page "系统清理"; run_script "$CLEAR" ;;
        2) page "系统清理 $G_ARROW 预演"; run_script "$CLEAR" --dry-run ;;
        *) return 0 ;;
    esac
    pause
}

do_xanmod() {
    page "XanMod 内核 + 网络优化"
    if [[ $ARCH != x86_64 ]]; then
        warn "XanMod 只提供 x86_64 内核，当前架构是 $ARCH。"
        pause; return
    fi
    if (( IS_CONTAINER )); then
        warn "当前在容器里，安装的内核不会被使用（容器共用宿主机内核）。"
        pause; return
    fi
    info " 该脚本会："
    info "   $G_DOT 添加 XanMod 软件源。菜单安装不会执行全系统升级。"
    info "   $G_DOT 按 CPU 级别安装 XanMod 内核（会让你选择 LTS / MAIN / RT）"
    info "   $G_DOT 检查交换空间，保护已有 /swapfile"
    info "   $G_DOT 写入网络优化参数 /etc/sysctl.d/99-xanmod-optimizations.conf（BBR 等）"
    info "   $G_DOT 最后询问是否重启"
    printf '\n'
    ask_yn "确定继续吗？" n || return 0
    run_script "$XANMOD"
    pause
}

do_ssh_check() {
    local rc
    page "SSH 漏洞检查（CVE-2024-6387）"
    run_script "$SSH_CHECK"
    rc=$?
    printf '\n'
    case $rc in
        0) ok "结论：不受 regreSSHion 影响。" ;;
        1) printf '%s%s 结论：受影响，请尽快升级 openssh-server：apt update && apt install openssh-server%s\n' "$RED" "$G_ERR" "$NC" ;;
        2) warn "未找到 sshd，无法判断服务端状态。" ;;
        3) warn "无法确认服务端版本，请检查 openssh-server 软件包和 sshd -V 输出。" ;;
    esac
    pause
}

# 自带菜单的子脚本：退出它就回到这里，只有出错时才停下来让你看输出
run_own_menu() {
    page "$1"
    run_script "$2" || pause
}

# 简单的软件源安装类：q
do_apt_install() {
    local name=$1 script=$2
    page "安装 $name"
    badge "$3" 40
    info " 当前：$BADGE"
    printf '\n'
    info " 会添加 $name 官方 apt 软件源和签名密钥，然后用 apt 安装；已安装时会升级到最新版。"
    printf '\n'
    ask_yn "确定继续吗？" y || return 0
    run_script "$script"
    pause
}

do_go() {
    local ver
    page "安装 Go 语言"
    badge "$(status_go)" 40
    info " 当前：$BADGE"
    info " 安装到 /usr/local/go，PATH 写入 /etc/profile.d/go.sh。"
    printf '\n'
    ver=$(ask_value "版本号（latest = 官方最新稳定版，如 1.23.4）" latest '^([Ll][Aa][Tt][Ee][Ss][Tt]|([Gg][Oo])?[0-9]+\.[0-9]+(\.[0-9]+)?)$') || return 0
    if [[ ${ver,,} == latest ]]; then ver=''; else ver=${ver#[Gg][Oo]}; fi
    run_script "GO_VERSION=$ver" "$GOLANG"
    pause
}

# ---- 登录面板 motd -----------------------------------------------------------
# 只处理工具支持的四种文件名，保留自定义面板和备份。
remove_logos() {
    local file keep=${1:-}
    for file in "$MOTD_DIR"/20-[Dd][Ss][Hh]{,-32,-mono,-mono-32}; do
        [[ $file == "$keep" || ( -n $keep && $file -ef $keep ) ]] && continue
        rm -f -- "$file" || { warn "删除 $file 失败"; return 1; }
    done
    return 0
}

# 先在同一文件系统写完，再替换，避免安装失败时丢失原面板。
motd_install_file() {
    local src=$1 dest=$2 tmp
    mkdir -p -- "$MOTD_DIR" && tmp=$(mktemp "$MOTD_DIR/.linux-tools.XXXXXX") || {
        warn "无法在 $MOTD_DIR 创建临时文件"; return 1
    }
    if ! install -m 0755 -- "$src" "$tmp" || ! mv -fT -- "$tmp" "$dest"; then
        rm -f -- "$tmp"
        warn "安装 $dest 失败"
        return 1
    fi
}

motd_install_logo() {
    local logos=(20-DSH 20-DSH-32 20-DSH-mono 20-DSH-mono-32) f src
    menu_reset
    MENU_HEADER=(" ${DIM}彩色版需要终端支持 256 色。只保留一个 logo，换新的时旧的会被删除。${NC}")
    menu_item 1 "20-DSH"         "info|彩色 40×20"
    menu_item 2 "20-DSH-32"      "info|彩色 32×16（窄屏）"
    menu_item 3 "20-DSH-mono"    "info|黑白 40×20（任何终端都能显示）"
    menu_item 4 "20-DSH-mono-32" "info|黑白 32×16"
    menu_item 5 "不要 logo"      "info|删除已安装的"
    menu_blank
    menu_item 0 "返回"
    menu_run "登录面板 $G_ARROW logo" 0
    case $MENU_CHOICE in
        [1-4]) f=${logos[MENU_CHOICE - 1]} ;;
        5)
            page "登录面板 $G_ARROW logo"
            remove_logos && ok "已删除 logo"
            pause; return ;;
        *) return ;;
    esac

    page "登录面板 $G_ARROW logo $G_ARROW $f"
    src=$(fetch_script "update-motd/$f") || { pause; return; }
    info " ${DIM}预览：${NC}"
    printf '\n'
    sh "$src"
    printf '\n'
    if ask_yn "安装这个 logo 吗？" y; then
        motd_install_file "$src" "$MOTD_DIR/$f" && remove_logos "$MOTD_DIR/$f" && ok "已安装 $MOTD_DIR/$f"
        pause
    fi
}

motd_install_sysinfo() {
    local src
    src=$(fetch_script update-motd/25-sysinfo) || return
    motd_install_file "$src" "$MOTD_DIR/25-sysinfo" || return 1
    ok "已安装 $MOTD_DIR/25-sysinfo"
    if ! command -v last >/dev/null 2>&1; then
        warn "没有 last 命令，面板里的登录记录会显示为空。Debian 13 可执行：apt install wtmpdb libpam-wtmpdb"
    fi
}

# Debian 默认会在登录时打印 uname 一行（10-uname）和 /etc/motd 里的免责声明
motd_hide_default() {
    local done=0 tmp
    if [[ -L $MOTD_FILE || -L $MOTD_BACKUP ]]; then
        warn "登录信息或备份为符号链接，请手动处理。"; return 1
    fi
    if [[ -s $MOTD_FILE ]]; then
        [[ -f $MOTD_FILE ]] || { warn "$MOTD_FILE 不是普通文件"; return 1; }
        if [[ ! -e $MOTD_BACKUP ]]; then
            tmp=$(mktemp "$MOTD_BACKUP.XXXXXX") || return 1
            if ! cp -a -- "$MOTD_FILE" "$tmp" || ! mv -nT -- "$tmp" "$MOTD_BACKUP"; then
                rm -f -- "$tmp"
                warn "备份失败，已保留 $MOTD_FILE"; return 1
            fi
            rm -f -- "$tmp"
        fi
        if [[ ! -f $MOTD_BACKUP || $MOTD_FILE -ef $MOTD_BACKUP ]] || ! cmp -s -- "$MOTD_FILE" "$MOTD_BACKUP"; then
            warn "备份与当前内容不一致或不是独立文件，已保留 $MOTD_FILE"; return 1
        fi
        : > "$MOTD_FILE" || { warn "清空 $MOTD_FILE 失败"; return 1; }
        ok "已清空 $MOTD_FILE（原内容备份在 $MOTD_BACKUP）"
        done=1
    fi
    if [[ -f $MOTD_DIR/10-uname && -x $MOTD_DIR/10-uname ]]; then
        chmod -x "$MOTD_DIR/10-uname" || { warn "停用 10-uname 失败"; return 1; }
        ok "已停用 $MOTD_DIR/10-uname"
        done=1
    fi
    (( done )) || info " 默认内容已经是隐藏状态，不需要修改。"
}

motd_preview() {
    run_banner "登录时将显示"
    if command -v run-parts >/dev/null 2>&1 && [[ -d $MOTD_DIR ]]; then
        run-parts "$MOTD_DIR"
    fi
    [[ -s $MOTD_FILE ]] && cat "$MOTD_FILE"
    run_banner "结束"
}

motd_uninstall() {
    ask_yn "删除本工具安装的 logo 和系统信息面板，并恢复 Debian 默认内容？" n || return
    if [[ -e $MOTD_BACKUP || -L $MOTD_BACKUP ]]; then
        if [[ ! -f $MOTD_BACKUP || -L $MOTD_BACKUP || -L $MOTD_FILE || -s $MOTD_FILE ]]; then
            warn "备份异常或登录信息已更改，请手动检查 $MOTD_FILE 和 $MOTD_BACKUP，已取消卸载。"
            return 1
        fi
        mv -fT -- "$MOTD_BACKUP" "$MOTD_FILE" || { warn "恢复登录信息失败"; return 1; }
    fi
    remove_logos || return 1
    rm -f -- "$MOTD_DIR/25-sysinfo" || return 1
    if [[ -f $MOTD_DIR/10-uname ]]; then chmod +x "$MOTD_DIR/10-uname" || return 1; fi
    ok "已卸载登录面板"
}

do_motd() {
    local last=1
    while true; do
        menu_reset
        badge "$(status_motd)" $(( UI_W - 8 ))
        MENU_HEADER=(" ${DIM}当前${NC}  $BADGE"
                     " ${DIM}SSH 登录时显示的 logo 和系统信息面板，文件放在 $MOTD_DIR${NC}")
        menu_item 1 "安装 / 更换 logo"     "info|4 种可选，彩色或黑白"
        menu_item 2 "安装系统信息面板"     "info|负载、内存、磁盘、连接、流量、最近登录"
        menu_item 3 "隐藏 Debian 默认内容" "info|内核版本行和 /etc/motd 免责声明"
        menu_item 4 "预览登录面板"
        menu_item 5 "卸载，恢复默认"
        menu_blank
        menu_item 0 "返回主菜单"
        menu_run "SSH 登录面板" 0 "$last"
        last=$MENU_CHOICE
        case $MENU_CHOICE in
            1) motd_install_logo ;;
            2) page "登录面板 $G_ARROW 系统信息面板"; motd_install_sysinfo; pause ;;
            3) page "登录面板 $G_ARROW 隐藏默认内容"; motd_hide_default; pause ;;
            4) page "登录面板 $G_ARROW 预览"; motd_preview; pause ;;
            5) page "登录面板 $G_ARROW 卸载"; motd_uninstall; pause ;;
            *) return ;;
        esac
    done
}

# ---- 第三方网络测试 ---------------------------------------------------------
# 这里只负责下载、询问参数、调用和解释结果，脚本本身原样运行。

# fetch_remote <文件名> <网址> [备用网址...]：每次重新下载到临时目录，输出路径。
fetch_remote() {
    local name=$1 out="$WORK_DIR/thirdparty/$1" url
    shift
    mkdir -p -- "$WORK_DIR/thirdparty" || return 1
    for url in "$@"; do
        printf ' %s下载 %s ...%s\n' "$DIM" "$url" "$NC" >&2
        download "$url" "$out" && { printf '%s' "$out"; return; }
    done
    rm -f -- "$out"
    warn "下载 $name 失败，请检查网络"
    return 1
}

# run_remote <脚本路径> [参数...]：原样运行，返回它的退出码。
# 标准输入接到终端：这些脚本用普通的 read 提问，而用 curl ... | bash 打开菜单时 stdin 是管道。
run_remote() {
    local path=$1 rc
    shift
    printf '\n'
    run_banner "第三方脚本 ${path##*/}"
    printf '\n'
    trap ':' INT
    bash "$path" "$@" </dev/tty
    rc=$?
    trap 'printf "\n"; exit 130' INT
    printf '\n'
    run_banner "结束"
    return $rc
}

# read_args <提示>：读一行参数，按空格拆分放进 ARGS（不支持引号）
read_args() {
    ARGS=()
    read_tty " $YELLOW?$NC $1" || return 2
    read -r -a ARGS <<<"$READ_LINE"
}

has_arg() {
    local want=$1 a
    shift
    for a in "$@"; do [[ $a == "$want" ]] && return 0; done
    return 1
}

# preset_menu <位置> <自定义时的说明>：先用 menu_item 列好各个选项，各项的参数放在关联数组
# PRESET 里（以编号为键）；这里补上「自定义参数」和「返回」，选中的参数放进 ARGS。返回时返回 1
preset_menu() {
    menu_blank
    menu_item c "自定义参数" "info|自己输入，原样传给脚本"
    menu_item 0 "返回"
    menu_run "$1" 0
    case $MENU_CHOICE in
        0) return 1 ;;
        c) page "$1"; info " ${DIM}$2$NC"; printf '\n'; read_args "参数: " || return 1 ;;
        *) read -r -a ARGS <<<"${PRESET[$MENU_CHOICE]}" ;;
    esac
    page "$1"
}

do_tcpquality() {
    local path rc crumb="TcpQuality 网络质量"
    menu_reset
    MENU_HEADER=(" ${DIM}第三方脚本 github.com/ibsgss/TcpQuality，从上游下载，原样运行。$NC"
                 " ${DIM}默认在临时 Debian 根文件系统里测试，不往本机装软件，结束后自动删除。$NC")
    declare -A PRESET=([1]='' [2]='-v4' [3]='--intl' [4]='--all' [5]='--no-rootfs')
    menu_item 1 "默认测试"     "info|不加参数"
    menu_item 2 "只测 IPv4"    "info|-v4"
    menu_item 3 "国际线路"     "info|--intl"
    menu_item 4 "全部测试"     "info|--all，耗时最长"
    menu_item 5 "在本机运行"   "warn|--no-rootfs" "不用临时系统，直接在本机测试，可能往本机装依赖"
    preset_menu "$crumb" "常用参数：-v4、--intl、--all、--no-rootfs、--help（查看全部）" || return 0
    path=$(fetch_remote runTcpQuality.sh "$TCPQUALITY_URL") || { pause; return; }
    run_remote "$path" "${ARGS[@]}"
    rc=$?
    case $rc in
        0)   ok "TcpQuality 执行完毕" ;;
        130) warn "已中断（Ctrl-C）" ;;
        *)   warn "TcpQuality 退出码 $rc，请查看上面的输出" ;;
    esac
    pause
}

do_nodequality() {
    local path rc crumb="NodeQuality 综合测试"
    menu_reset
    MENU_HEADER=(" $YELLOW$G_WARN 测试结果会上传到 nodequality.com 生成分享链接，包括本机 IP 和 IP 质量检测结果。$NC"
                 " ${DIM}开始后会问要做哪些测试（硬件、IP 质量、网络、回程路由，直接回车 = 都做）。$NC"
                 " ${DIM}临时测试系统放在 /root/.nodequality<时间>，chroot 进去测试，结束后删除。$NC")
    declare -A PRESET=([1]='' [2]='-4' [3]='-6' [4]='-E')
    menu_item 1 "开始测试"     "info|IPv4 和 IPv6 都测"
    menu_item 2 "只测 IPv4"    "info|-4"
    menu_item 3 "只测 IPv6"    "info|-6"
    menu_item 4 "英文输出"     "info|-E"
    preset_menu "$crumb" "可选参数：-4、-6、-E（英文输出）。工作目录固定为 /root，不要传 -d。" || return 0
    if has_arg -d "${ARGS[@]}" || has_arg -D "${ARGS[@]}"; then
        warn "工作目录固定为 /root，不能再传 -d，请去掉后重试。"
        pause; return
    fi
    ask_yn "允许将本机 IP 和测试结果上传到 nodequality.com 吗？" n || return 0
    path=$(fetch_remote NodeQuality.sh "$NODEQUALITY_URL") || { pause; return; }
    # -d：工作目录放在 /root，而不是打开菜单时所在的目录
    run_remote "$path" -d /root "${ARGS[@]}"
    rc=$?
    # NodeQuality 的清理函数最后写死了 exit 1，成功也返回 1，不能按退出码判断
    info " NodeQuality 已结束（它无论成功与否都返回退出码 $rc）。结果链接在上面的输出里。"
    if compgen -G '/root/.nodequality*' >/dev/null; then
        warn "/root 下留有 .nodequality* 目录，说明清理没有完成。请先重启，再删除这个目录（不要在挂载未卸载时删除）。"
    fi
    pause
}

do_regioncheck() {
    local path rc crumb="流媒体解锁检测"
    menu_reset
    MENU_HEADER=(" ${DIM}第三方脚本 github.com/1-stream/RegionRestrictionCheck，从上游下载，原样运行。$NC"
                 " ${DIM}检测 Netflix、Disney+、YouTube Premium、ChatGPT 等平台能否使用，结果不上传。$NC"
                 " ${DIM}开始后会让你选检测地区，直接回车 = 全部。没有 python3、jq 时它会自动安装。$NC")
    declare -A PRESET=([1]='' [2]='-M 4' [3]='-M 6' [4]='-E')
    menu_item 1 "开始检测"     "info|IPv4 和 IPv6 都测"
    menu_item 2 "只测 IPv4"    "info|-M 4"
    menu_item 3 "只测 IPv6"    "info|-M 6"
    menu_item 4 "英文输出"     "info|-E"
    preset_menu "$crumb" "常用参数：-M 4、-M 6、-E（英文）、-I <网卡>、-P <代理地址>" || return 0
    path=$(fetch_remote RegionRestrictionCheck.sh "$REGIONCHECK_URL") || { pause; return; }
    run_remote "$path" "${ARGS[@]}"
    rc=$?
    case $rc in
        0)   ok "流媒体解锁检测执行完毕" ;;
        130) warn "已中断（Ctrl-C）" ;;
        *)   warn "RegionRestrictionCheck 退出码 $rc，请查看上面的输出" ;;
    esac
    pause
}

# build.sh 在生成整合版时，会把所有子脚本的内容插到下面这一行（在线版里这一行什么都不做）
# @@LT_PAYLOADS@@

# -----------------------------------------------------------------------------
# 进程替换的路径只在当前进程中有效，不能用于提权后重新启动。
launch_hint() {
    if [[ -p $0 || $0 == /dev/fd/* || $0 == /dev/stdin ]]; then
        local entry=menu.sh
        if (( BUNDLED )); then entry=linux-tools.sh; fi
        printf '在 root 的 Bash 中运行 bash <(curl -fsSL https://raw.githubusercontent.com/VOfficial404/Linux-tools/main/%s)' "$entry"
    else
        printf 'sudo bash %q' "$0"
    fi
}

usage() {
    cat <<EOF
用法: $(launch_hint)    打开交互式菜单

  --preview            只读预览，无需 root。回车仅查看说明，输出重定向时打印列表。

方向键或 j / k 选择，Tab 切分组，输入编号再按 Enter 打开。
主菜单按 r 刷新，q 退出。子菜单按 Esc 返回。普通模式输入 ?编号 查看说明。

环境变量:
  LT_REPO_RAW=<地址>   在线下载子脚本的地址（自己的 fork 或镜像）
  LT_ASCII=1           只用 ASCII 字符（终端里线条、圆点显示不正常时用）
  LT_PLAIN=1           不清屏，输入编号选择
  NO_COLOR=1           关闭颜色，保留方向键
EOF
}

main() {
    local last=1 preview=0
    (( $# <= 1 )) || die '参数过多，请使用 --help 查看用法。'
    case ${1:-} in
        -h|--help) usage; exit 0 ;;
        --preview) preview=1 ;;
        '') (( $# == 0 )) || die '参数不能为空。' ;;
        *) usage >&2; die "未知参数，请使用 --help 查看用法。" ;;
    esac
    if (( preview )); then
        # 输出重定向时不等待键盘，方便直接查看和保存状态快照。
        [[ -t 1 ]] || HAVE_TTY=0
    else
        [[ $EUID -eq 0 ]] || die "需要 root 权限。$(launch_hint)"
        (( HAVE_TTY )) || die "需要在交互式终端里运行。"
        WORK_DIR=$(mktemp -d /tmp/linux-tools.XXXXXX) || die "无法创建临时目录"
    fi
    trap cleanup EXIT
    detect_system
    while true; do
        build_main_menu
        if (( preview )); then
            MENU_SOURCE="只读预览  $G_DOT  $MENU_SOURCE"
            MENU_HINT='只读预览  q 退出  Enter 查看说明  Tab 换组  r 刷新'
            if (( ! HAVE_TTY )); then menu_plain '' 0; return; fi
        fi
        menu_run '' 0 "$last"
        if (( MENU_REFRESH )); then
            (( TUI )) && last=$MENU_CHOICE
            detect_system
            continue
        fi
        last=$MENU_CHOICE
        [[ $MENU_CHOICE == 0 ]] && { clear_screen; info "再见。"; exit 0; }
        if (( preview )); then
            if menu_find "$last"; then
                page '只读预览'
                info " $CYAN$last$NC  $BOLD${M_TITLE[FOUND]}$NC"
                info " ${M_STATUS[FOUND]#*|}"
                info " ${M_HELP[FOUND]}"
                pause
            fi
            continue
        fi
        # 每个功能独立运行，中途按 Ctrl-C 只结束当前功能。
        trap ':' INT
        ( trap 'printf "\033[?25h\n"; exit 130' INT; run_feature "$MENU_CHOICE" )
        (( $? == 130 )) && stty sane </dev/tty 2>/dev/null
        trap 'printf "\n"; exit 130' INT
    done
}

run_feature() {
    case $1 in
        1)  do_clear ;;
        2)  run_own_menu "Swap 管理" "$SWAP_SH" ;;
        3)  do_xanmod ;;
        4)  do_ssh_check ;;
        5)  run_own_menu "SSH 禁止密码登录" "$SSH_KEYONLY" ;;
        6)  page "修改主机名"; run_script "$HOSTNAME_SH"; pause ;;
        7)  run_own_menu "内核漏洞 CVE-2026-98432" "$CVE_98432_SH" ;;
        8)  run_own_menu "内核漏洞 CVE-2026-99288" "$CVE_99288_SH" ;;
        9)  run_own_menu "sing-box 节点" "$SINGBOX" ;;
        10) do_apt_install "q" "$Q_SH" "$(status_q)" ;;
        11) do_go ;;
        12) run_own_menu "Docker + Compose" "$DOCKER_SH" ;;
        13) do_motd ;;
        14) do_tcpquality ;;
        15) do_nodequality ;;
        16) do_regioncheck ;;
        *) return 2 ;;
    esac
}

main "$@"
