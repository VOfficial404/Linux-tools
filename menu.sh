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
    BASE_DIR=${BASH_SOURCE[0]%/*}
    [[ $BASE_DIR != "${BASH_SOURCE[0]}" ]] || BASE_DIR=.
    BASE_DIR=$(cd -- "${BASE_DIR:-/}" && pwd) || BASE_DIR=''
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
MOTD_STATE=/var/lib/linux-tools-motd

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
    G_BAR='█'; G_BAR0='░'; G_DOT='·'; G_MORE='…'; G_UPDN='↑↓'; G_ARROW='›'
else
    G_HR='-'; G_SEL='>'; G_ON='*'; G_OFF='o'; G_WARN='!'; G_OK='+'; G_ERR='x'
    G_BAR='#'; G_BAR0='.'; G_DOT='|'; G_MORE='..'; G_UPDN='j/k'; G_ARROW='>'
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
    BADGE=''; BADGE_TEXT=''; BADGE_W=0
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
    BADGE_TEXT="$g $FIT"; BADGE_W=$(( WIDTH + 2 ))
    BADGE="$c$BADGE_TEXT$NC"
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
    # 在窄屏中优先容纳完整的短名称，余下空间只放能读完的状态。
    TITLE_W=26
    (( UI_W < 64 )) && TITLE_W=22
    (( UI_W < 47 )) && TITLE_W=17
    (( UI_W < 35 )) && TITLE_W=13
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

# 标题与右侧位置共用一行。宽度不足时保留当前位置或预览标志。
title_line() {
    local crumb=${1:-} room=${2:-${UI_W:-78}} label=Linux-tools prefix=''
    if [[ -n $crumb ]]; then
        label=$crumb
        text_width "$crumb"
        if (( WIDTH + 16 <= room )); then prefix="${DIM}Linux-tools $G_ARROW $NC"; fi
    else
        if (( ${MENU_PREVIEW:-0} )); then
            label=只读预览
            if (( room >= 23 )); then prefix="${BOLD}Linux-tools$NC   "; fi
        fi
        if [[ -n ${MENU_HOST:-} ]]; then
            if (( room >= 32 )); then label+="   $MENU_HOST"
            elif (( ! ${MENU_PREVIEW:-0} && room >= 21 )); then label=$MENU_HOST; fi
        fi
    fi
    fit_line " $prefix$BOLD$label$NC" "$room"
    TITLE=$FIT
}

# page <位置>：清屏，画出页面标题，用在每个功能开始时
page() {
    clear_screen
    term_size
    title_line "$1"
    printf '%s\n\n' "$TITLE"
}

# 分段靠留白和字重，避免每个操作都横穿整屏。
section() {
    term_size
    fit_line "$1" $(( UI_W - 1 ))
    printf '\n %s%s%s\n' "$BOLD" "$FIT" "$NC"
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
# >>> lib/log.sh >>>
# 仅在执行操作时记录。路径由脚本固定，不能用调用者的环境变量指定 root 写入位置。
LT_LOG_DIR=/var/log/linux-tools
LT_LOG_ACTION='' LT_LOG_RESULT='' LT_LOG_START=0 LT_LOG_WARNED=0

# 在私有目录内追加单行。不接管已有的不安全路径，不改变业务脚本的 umask。
lt_log_write() (
    local dir=$LT_LOG_DIR file=$LT_LOG_DIR/operations.log
    umask 077
    if [[ ! -e $dir && ! -L $dir ]]; then
        mkdir -m 700 -- "$dir" || [[ -d $dir ]] || return 1
    fi
    [[ -d $dir && ! -L $dir && -O $dir && $(stat -c %a -- "$dir") == 700 ]] || return 1
    if [[ ! -e $file && ! -L $file ]]; then
        ( set -C; : > "$file" ) || [[ -f $file ]] || return 1
    fi
    [[ -f $file && ! -L $file && -O $file && $(stat -c %a:%h -- "$file") == 600:1 ]] || return 1
    TZ=UTC0 printf '%(%Y-%m-%dT%H:%M:%SZ)T action=%s result=%s rc=%d elapsed_s=%d\n' \
        -1 "$1" "$2" "$3" "$4" >> "$file"
)

# 操作名只用源码中的常量。禁止传入用户参数、命令文本、输出或错误原文。
lt_log_begin() {
    LT_LOG_ACTION=$1 LT_LOG_START=$SECONDS LT_LOG_RESULT=''
}

# 供操作返回和 EXIT 清理共用。先消费当前操作，避免退出时重复记一笔。
lt_log_finish() {
    local rc=$1 action=$LT_LOG_ACTION result=$LT_LOG_RESULT elapsed=$(( SECONDS - LT_LOG_START ))
    LT_LOG_ACTION='' LT_LOG_RESULT=''
    [[ -n $action ]] || return 0
    case $rc in
        129|130|143) result=interrupted ;;
        *) case $result in
            cancelled|finished) ;;
            skipped|partial) if (( rc != 0 )); then result=failed; fi ;;
            *) if (( rc == 0 )); then result=success; else result=failed; fi ;;
        esac ;;
    esac
    if [[ ! $action =~ ^[a-z0-9][a-z0-9_.-]{0,63}$ ]] || ! lt_log_write "$action" "$result" "$rc" "$elapsed" 2>/dev/null; then
        if (( ! LT_LOG_WARNED )); then
            printf '操作日志写入失败，请检查 /var/log/linux-tools 的权限和磁盘空间。\n' >&2 || :
            LT_LOG_WARNED=1
        fi
    fi
    return 0
}

# 用于会返回菜单的操作。在 pause 或下一次按键覆盖退出码之前记录结果。
lt_run() {
    local lt_rc=0
    lt_log_begin "$1"
    shift
    "$@" || lt_rc=$?
    lt_log_finish "$lt_rc"
    return "$lt_rc"
}
# <<< lib/log.sh <<<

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
# 物理行负责滚动。M_POS 只给实际选项计数，跳过分组、留白和返回键。
menu_reset() {
    M_KIND=(); M_KEY=(); M_TITLE=(); M_STATUS=(); M_HELP=(); M_SHORT=(); M_BRIEF=(); M_POS=()
    M_LINE_CACHE=(); M_LINE_KEYS=(); MENU_LINE_STYLE=''
    MENU_HEADER=(); MENU_HINT=''; MENU_HINT_SHORT=''; MENU_HINT_TINY=''
    MENU_HOST=''; MENU_OS=''; MENU_SOURCE=''; MENU_SUMMARY=''; MENU_ALERT=''
    MENU_HAS_HELP=0; MENU_PREVIEW=0; MENU_TOP=0; MENU_COUNT=0; MENU_REFRESH=0
    term_size
}
menu_row() {
    M_KIND+=("$1"); M_KEY+=("$2"); M_TITLE+=("$3"); M_STATUS+=("${4:-}")
    M_HELP+=("${5:-}"); M_SHORT+=("${6:-$3}"); M_BRIEF+=("${7:-}"); M_POS+=("$MENU_COUNT")
}
menu_group() { menu_row H '' "$1" "${2:-}"; }
menu_blank() { menu_row B '' ''; }
# menu_item <键> <名称> [级别|状态] [说明] [短名称] [短说明]
menu_item() {
    if [[ $1 != 0 ]]; then MENU_COUNT=$(( MENU_COUNT + 1 )); fi
    if [[ -n ${4:-} || -n ${6:-} ]]; then MENU_HAS_HELP=1; fi
    menu_row I "$@"
}

# 单一反色区覆盖整行，选中时保留风险符号。普通文本和无色模式靠箭头定位。
menu_line() {
    local i=$1 sel=$2 num title width gap=2 mark=' ' color='' stat=${M_STATUS[$1]} w
    local detail='' name=${M_TITLE[$1]} side=''
    STATUS_HIDDEN=0
    case ${M_KIND[i]} in
        B) LINE=''; return ;;
        H)
            fit "$name" $(( UI_W - 1 )); LINE=" $BOLD$CYAN$FIT$NC"; w=$WIDTH
            if [[ -n $stat ]]; then
                text_width "$stat"
                if (( w + WIDTH + 4 <= UI_W )); then LINE+="   $DIM$stat$NC"; fi
            fi
            return ;;
    esac
    if (( UI_W < 47 )); then name=${M_SHORT[i]}; gap=1; fi
    printf -v num '%2s' "${M_KEY[i]}"
    if (( sel )); then mark=$G_SEL; elif [[ ${M_KEY[i]} == 0 ]]; then color=$DIM; fi
    fit "$name" $(( UI_W - 6 )); title=$FIT; width=$WIDTH
    w=$TITLE_W
    (( w < width )) && w=$width
    if [[ -n $stat ]]; then
        # 不把长版本号或一句风险提示截成几段。放不下的状态由说明区接管。
        badge "$stat"
        if (( 6 + w + gap + BADGE_W <= UI_W )); then
            pad $(( w - width + gap )); side=$PAD
            if (( sel )); then detail=$BADGE_TEXT; else detail=$BADGE; fi
            width=$(( w + gap + BADGE_W ))
        else
            STATUS_HIDDEN=1
            if [[ $stat == warn\|* || $stat == danger\|* ]] && (( 8 + width <= UI_W && (!sel || !MENU_HAS_HELP) )); then
                # 窄屏未选中行仍有警示。选中后由下方的完整警示接替。
                local edge=$(( UI_W - 7 ))
                if (( w + gap < edge )); then edge=$(( w + gap )); fi
                pad $(( edge - width )); side=$PAD; width=$(( edge + 1 )); detail=$G_WARN
                if (( ! sel )); then
                    if [[ $stat == danger\|* ]]; then detail="$RED$detail$NC"; else detail="$YELLOW$detail$NC"; fi
                fi
            fi
        fi
    fi
    LINE=" $mark $num $title$side$detail"
    if (( sel )) && [[ -n $REV ]]; then
        pad $(( UI_W - width - 6 )); LINE="$CYAN$REV$BOLD$LINE$PAD$NC"
    elif [[ -n $color ]]; then LINE="$color$LINE$NC"; fi
    return 0
}

MENU_MAX_DIGITS=12
menu_find() {
    (( ${#1} <= MENU_MAX_DIGITS )) || return 1
    local i key=${1,,}
    # 用字符串去掉前导零，避免八进制和超长整数回绕。
    if [[ $key =~ ^0+([1-9][0-9]*|0)$ ]]; then key=${BASH_REMATCH[1]}; fi
    for (( i = 0; i < ${#M_KIND[@]}; i++ )); do
        if [[ ${M_KIND[i]} == I && ${M_KEY[i]} == "$key" ]]; then FOUND=$i; return 0; fi
    done
    return 1
}

# 标题与当前位置。大屏保留系统与来源，只有滚动时才需要序号。
menu_heading() {
    local crumb=$1 pos=${2:-} right='' w=0
    if [[ -z $crumb ]] && (( UI_W >= 47 )); then
        right=$MENU_OS
        if (( UI_W >= 60 )) && [[ -n $MENU_SOURCE ]]; then right+="   $MENU_SOURCE"; fi
        fit "$right" $(( UI_W - 34 )); right=$FIT
    fi
    if [[ -n $pos ]]; then right="${right:+$right   }$pos"; fi
    if [[ -n $right ]]; then text_width "$right"; w=$((WIDTH + 1)); fi
    title_line "$crumb" $(( UI_W - w - 1 ))
    if [[ -n $right ]]; then
        pad $(( UI_W - WIDTH - w )); TITLE+="$PAD$DIM$right$NC"
    fi
}

# 完整说明始终可用，不会触发功能或第三方下载。
menu_details() {
    local i=$1
    printf ' %s%s%s  %s%s%s\n' "$CYAN" "${M_KEY[i]}" "$NC" "$BOLD" "${M_TITLE[i]}" "$NC"
    if [[ -n ${M_STATUS[i]} ]]; then
        badge "${M_STATUS[i]}" 4096
        printf ' %s\n' "$BADGE"
    fi
    if [[ -n ${M_HELP[i]} ]]; then printf ' %s\n' "${M_HELP[i]}"; fi
}

menu_help() {
    printf '\033[?25h'
    page '项目说明'
    menu_details "$1"
    pause
    printf '\033[?25l'
}

menu_note() {
    local i=$1 hidden=$2 stat=${M_STATUS[$1]} note=${M_HELP[$1]} prefix=$G_ARROW color=$CYAN
    local brief=${M_BRIEF[$1]} text=${stat#*|} max=$(( UI_W - 3 ))
    [[ -n $note ]] || note=${M_TITLE[i]}
    if [[ -n $brief ]]; then
        text_width "$note"
        if (( WIDTH > max )); then note=$brief; fi
    fi
    if (( hidden )) && [[ -n $text ]]; then
        if [[ $stat == warn\|* || $stat == danger\|* ]]; then
            color=$YELLOW; prefix=$G_WARN
            [[ $stat == danger\|* ]] && color=$RED
        fi
        # 清理复选框的短说明已包含风险或容量，其余优先保留隐藏的风险状态。
        if [[ $note != *"$text"* && -z $MENU_HINT ]]; then
            text_width "$text  $note"
            if (( WIDTH <= max )); then note="$text  $note"
            elif [[ $prefix == "$G_WARN" || -z $brief ]]; then note=$text
            fi
        fi
    fi
    fit "$note" "$max"
    NOTE=" $color$prefix$NC $FIT"
}

# 按整组按键缩减提示，避免把单个操作或快捷键截断。
menu_hint() {
    local crumb=$1 buf=$2 msg=$3 action=打开 hint short tiny max=$(( UI_W - 1 ))
    if [[ -n $msg ]]; then
        fit "$msg" $(( max - 2 )); HINT="$RED$G_ERR $FIT$NC"; return
    elif [[ $buf == overflow ]]; then
        HINT="$RED$G_ERR 编号过长，Esc 清除$NC"; return
    elif [[ $buf == invalid ]]; then
        HINT="$RED$G_ERR 编号无效，请重输$NC"; return
    elif [[ -n $buf ]]; then
        if [[ $buf =~ ^0+$ && -z $crumb ]]; then action=退出; else action=确认; fi
        hint="编号 $buf   Enter $action   Esc 清除"; short="$buf  回车$action  Esc 清除"; tiny="$buf 回车$action"
    elif [[ -n $MENU_HINT ]]; then
        hint=$MENU_HINT; short=${MENU_HINT_SHORT:-$hint}; tiny=${MENU_HINT_TINY:-$short}
    elif [[ -z $crumb ]]; then
        (( MENU_PREVIEW )) && action=说明
        hint="$G_UPDN 选择   Tab 换组   数字直达   Enter $action   ? 详情   r 刷新   0/q 退出"
        short="$G_UPDN 选  回车$action  ? 详情  0/q 退出"; tiny="回车$action  ? 详情 0/q退"
    else
        hint="$G_UPDN 选择   Enter 确认   ? 详情   Esc 返回"
        short="$G_UPDN 选  回车确认  ? 详情  Esc 返回"; tiny="回车确认  Esc 返回"
    fi
    text_width "$hint"; if (( WIDTH > max )); then hint=$short; fi
    text_width "$hint"; if (( WIDTH > max )); then hint=$tiny; fi
    fit "$hint" "$max"; HINT="$DIM$FIT$NC"
}

# 列表滚动不带走标题、选中项说明和按键。一次写出一帧，末列留空。
menu_draw() {
    local crumb=$1 sel=$2 buf=$3 msg=$4 n=${#M_KIND[@]} out='' i end h pos='' hidden=0
    local -a headers=("${MENU_HEADER[@]}")
    term_size
    local room=$(( TERM_ROWS - 2 - MENU_HAS_HELP ))
    if [[ -z $crumb ]]; then
        headers=()
        if (( UI_W >= 47 )) && [[ -n $MENU_SUMMARY ]]; then headers+=("$MENU_SUMMARY"); fi
        if [[ -n $MENU_ALERT ]]; then headers=("$MENU_ALERT" "${headers[@]}"); fi
        if (( UI_W >= 64 && room >= n + ${#headers[@]} + ${#MENU_HEADER[@]} + 1 )); then
            headers+=("${MENU_HEADER[@]}")
        fi
    fi
    local hdr=${#headers[@]}
    (( hdr > room - 2 )) && hdr=$(( room - 2 ))
    (( hdr < 0 )) && hdr=0
    h=$(( room - hdr )); (( h > n )) && h=$n; (( h < 1 )) && h=1
    if (( sel < MENU_TOP )); then MENU_TOP=$sel; fi
    # 换组或按编号跳转后为下一项留一行，避免选中项始终贴着说明区。
    if (( h > 2 && sel >= MENU_TOP + h - 1 )); then MENU_TOP=$(( sel - h + 2 ))
    elif (( sel >= MENU_TOP + h )); then MENU_TOP=$(( sel - h + 1 )); fi
    if (( MENU_TOP > 0 && sel - MENU_TOP + 1 < h )) && [[ ${M_KIND[MENU_TOP-1]} == H ]]; then
        MENU_TOP=$(( MENU_TOP - 1 ))
    fi
    (( MENU_TOP > n - h )) && MENU_TOP=$(( n - h ))
    (( MENU_TOP < 0 )) && MENU_TOP=0
    end=$(( MENU_TOP + h ))
    if (( h < n )) && [[ ${M_KEY[sel]} != 0 ]]; then pos="${M_POS[sel]}/$MENU_COUNT"; fi
    menu_heading "$crumb" "$pos"
    out=$'\033[H'"$TITLE$EL"$'\n'
    for (( i = 0; i < hdr; i++ )); do
        fit_line "${headers[i]}"; out+="$FIT$EL"$'\n'
    done
    # 只复用未选中行。选中行始终重算反色和说明区所需的隐藏状态。
    local style row_key
    printf -v style '%q ' "$UI_W" "$TITLE_W" "$BOLD" "$CYAN" "$DIM" "$NC" "$RED" "$YELLOW" "$GREEN" "$G_WARN" "$G_ON" "$G_OFF" "$G_MORE"
    if [[ $style != "$MENU_LINE_STYLE" ]]; then
        M_LINE_CACHE=(); M_LINE_KEYS=(); MENU_LINE_STYLE=$style
    fi
    for (( i = MENU_TOP; i < end; i++ )); do
        if (( i == sel )); then
            menu_line "$i" 1; hidden=$STATUS_HIDDEN
        else
            printf -v row_key '%q ' "${M_KIND[i]}" "${M_KEY[i]}" "${M_TITLE[i]}" "${M_SHORT[i]}" "${M_STATUS[i]}"
            if [[ ${M_LINE_KEYS[i]:-} != "$row_key" ]]; then
                menu_line "$i" 0
                M_LINE_KEYS[i]=$row_key; M_LINE_CACHE[i]=$LINE
            else
                LINE=${M_LINE_CACHE[i]}
            fi
        fi
        out+="$LINE$EL"$'\n'
    done
    if (( MENU_HAS_HELP )); then
        if (( room > hdr + h )); then out+="$EL"$'\n'; fi
        menu_note "$sel" "$hidden"
        out+="$NOTE$EL"$'\n'
    fi
    menu_hint "$crumb" "$buf" "$msg"
    printf '%s %s%s\033[J' "$out" "$HINT" "$EL"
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
        '?') KEY=help ;;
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
    local origin=-1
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
                [[ -n $buf ]] || origin=$sel
                # 超长后忽略余下数字，直到提交或明确清除，不能把尾号当成新编号。
                [[ $buf != overflow ]] || continue
                if [[ $buf == c || $buf == invalid ]]; then buf=''; fi
                if (( ${#buf} < MENU_MAX_DIGITS )); then buf+=$KEY; else buf=overflow; fi
                if menu_find "$buf"; then sel=$FOUND; else sel=$origin; fi ;;
            c)
                if menu_find c; then
                    [[ -n $buf ]] || origin=$sel
                    buf=c; sel=$FOUND
                fi ;;
            bs)
                [[ -n $buf ]] || continue
                if [[ $buf == invalid || $buf == overflow ]]; then buf=''; else buf=${buf%?}; fi
                if [[ -n $buf ]] && menu_find "$buf"; then sel=$FOUND; else sel=$origin; fi ;;
            enter|help)
                if [[ $buf == overflow && $KEY == help ]]; then continue; fi
                if [[ $KEY == enter && -z $crumb && $buf =~ ^0+$ ]]; then MENU_CHOICE=$back; break; fi
                if [[ -n $buf ]]; then
                    if ! menu_find "$buf"; then
                        # 不让非法多位编号的有效前缀成为下一次回车的默认动作。
                        msg='编号无效，请重新选择'; buf=invalid; sel=$origin; continue
                    fi
                    sel=$FOUND
                fi
                if [[ $KEY == help ]]; then menu_help "$sel"; buf=''; continue; fi
                MENU_CHOICE=${M_KEY[sel]}; break ;;
            q) MENU_CHOICE=$back; break ;;
            esc)
                if [[ -n $buf ]]; then buf=''; sel=$origin
                elif [[ -n $crumb ]]; then MENU_CHOICE=$back; break
                fi ;;
        esac
    done
    printf '\033[?25h'
    if [[ -n $old_int ]]; then eval "$old_int"; else trap - INT; fi
}

# 普通模式保留滚动记录。打印完整状态，?编号 在原地显示说明。
menu_plain() {
    local crumb=$1 back=$2 i reply prompt='输入编号，?编号 查看说明，q 返回'
    term_size
    [[ -n $crumb ]] || prompt='输入编号，?编号 查看说明，r 刷新，0/q 退出'
    menu_heading "$crumb"
    printf '%s\n' "$TITLE"
    if [[ -n $MENU_ALERT ]]; then printf '%s\n' "$MENU_ALERT"; fi
    if [[ -n $MENU_SUMMARY ]]; then printf '%s\n' "$MENU_SUMMARY"; fi
    if (( ${#MENU_HEADER[@]} )); then printf '%s\n' "${MENU_HEADER[@]}"; fi
    for (( i = 0; i < ${#M_KIND[@]}; i++ )); do
        if [[ ${M_KIND[i]} == H ]]; then printf '\n'; fi
        if (( UI_W < 47 )) && [[ ${M_KIND[i]} == I ]]; then
            printf ' %2s  %s\n' "${M_KEY[i]}" "${M_TITLE[i]}"
            [[ -z ${M_STATUS[i]} ]] || printf '     %s\n' "${M_STATUS[i]#*|}"
        else
            menu_line "$i" 0; printf '%s\n' "$LINE"
            if (( STATUS_HIDDEN )); then printf '      %s\n' "${M_STATUS[i]#*|}"; fi
        fi
        if [[ -n $crumb && -n ${M_HELP[i]:-} ]]; then printf '      %s%s%s\n' "$DIM" "${M_HELP[i]}" "$NC"; fi
    done
    while true; do
        read_tty " $prompt: " || { MENU_CHOICE=$back; return; }
        reply=$READ_LINE
        [[ -n $reply ]] || continue
        if [[ $reply == [qQ] || ( -z $crumb && ${#reply} -le MENU_MAX_DIGITS && $reply =~ ^0+$ ) ]]; then MENU_CHOICE=$back; return; fi
        if [[ -z $crumb && $reply == [rR] ]]; then MENU_REFRESH=1; return; fi
        if [[ $reply == \?* ]] && menu_find "${reply:1}"; then
            menu_details "$FOUND"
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
    printf ' %s%s%s\n' "$DIM" "$1" "$NC"
}

# run_script [变量=值 ...] <相对路径> [参数...]
# 子脚本在独立进程里运行；Ctrl-C 只会中断子脚本，然后回到菜单
run_script() {
    local envs=() path rel rc
    while [[ ${1:-} =~ ^[A-Z_][A-Z0-9_]*= ]]; do envs+=("$1"); shift; done
    rel=$1; shift
    if ! path=$(fetch_script "$rel"); then
        # 预演和只读检查不写日志。成功启动后，由子脚本按具体操作记录。
        if [[ $rel != "$SSH_CHECK" && ${1:-} != --dry-run ]]; then
            lt_log_begin "fetch.${rel##*/}"
            lt_log_finish 127
        fi
        return 127
    fi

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
    IFS= read -r MENU_KERNEL 2>/dev/null </proc/sys/kernel/osrelease || MENU_KERNEL=$(uname -r)
    IS_CONTAINER=0 VIRT=''
    [[ ! -f /.dockerenv ]] || IS_CONTAINER=1
    if command -v systemd-detect-virt >/dev/null; then
        if (( ! IS_CONTAINER )) && systemd-detect-virt --quiet --container 2>/dev/null; then IS_CONTAINER=1; fi
        VIRT=$(systemd-detect-virt 2>/dev/null) || VIRT=''
        if [[ $VIRT == none ]]; then VIRT='物理机'; fi
    fi
}

# 只限制菜单状态探测，不干预实际操作。Debian 的 coreutils 提供 timeout。
menu_probe() {
    if command -v timeout >/dev/null; then timeout -k 1 2 "$@"; else "$@"; fi
}

# 状态直接写入 MENU_STATUS，避免每个菜单项都启动子 shell。
status_kernel() {
    local packages=''
    if [[ $MENU_KERNEL == *xanmod* ]]; then
        MENU_STATUS='on|正在使用 XanMod'
        return
    fi
    if command -v dpkg-query >/dev/null; then
        packages=$(menu_probe dpkg-query -W -f='${db:Status-Abbrev}\n' 'linux-xanmod*' 2>/dev/null) || {
            if (( $? != 1 )); then MENU_STATUS='info|状态待确认'; return; fi
        }
    fi
    if [[ $packages == ii* || $packages == *$'\nii'* ]]; then MENU_STATUS='warn|已安装 XanMod，重启后生效'
    else MENU_STATUS='off|未安装'; fi
}

service_status() {
    local service=$1 version=$2
    if menu_probe systemctl is-active --quiet "$service" 2>/dev/null; then
        MENU_STATUS="on|$version 运行中"
    elif (( $? == 3 )); then
        MENU_STATUS="warn|$version 未运行"
    else
        MENU_STATUS="warn|$version 状态待确认"
    fi
}

status_singbox() {
    local v
    if command -v sing-box >/dev/null 2>&1; then
        v=$(menu_probe sing-box version 2>/dev/null) || v=''
        v=${v%%$'\n'*}; v=${v##* }
        service_status sing-box "${v:-版本未知}"
    else
        MENU_STATUS='off|未安装'
    fi
}

status_q() {
    if command -v q >/dev/null 2>&1; then MENU_STATUS='on|已安装'; else MENU_STATUS='off|未安装'; fi
}

status_swap() {
    local mb=${MENU_SWAP_MB:-} sw='' size tenth
    if [[ -z $mb ]]; then MENU_STATUS='info|容量未知'; return; fi
    if (( mb > 0 )); then
        read -r sw 2>/dev/null </proc/sys/vm/swappiness || sw=''
        size="${mb}M"
        if (( mb >= 1024 )); then
            tenth=$(( (mb * 10 + 512) / 1024 ))
            size="$(( tenth/10 )).$(( tenth%10 ))G"
        fi
        MENU_STATUS="on|$size${sw:+ $G_DOT swappiness $sw}"
    else
        MENU_STATUS='warn|未启用'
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
    local sshd=sshd config
    if ! command -v sshd >/dev/null; then
        sshd=/usr/sbin/sshd
        [[ -x $sshd ]] || { MENU_STATUS='off|未安装 sshd'; return; }
    fi
    config=$(menu_probe "$sshd" -T 2>/dev/null) || { MENU_STATUS='warn|无法读取配置'; return; }
    if ! menu_probe systemctl is-active --quiet ssh.service sshd.service ssh.socket sshd.socket 2>/dev/null; then
        MENU_STATUS='warn|未确认服务运行'
        return
    fi
    MENU_STATUS=$(ssh_config_status <<<"$config")
}

status_docker() {
    local output v
    if command -v docker >/dev/null 2>&1; then
        output=$(menu_probe docker --version 2>/dev/null) || output=''
        read -r _ _ v _ <<<"$output"
        v=${v%,}
        service_status docker "${v:-版本未知}"
    else
        MENU_STATUS='off|未安装'
    fi
}

status_go() {
    local output v
    if [[ -x /usr/local/go/bin/go ]]; then
        output=$(GOTOOLCHAIN=local menu_probe /usr/local/go/bin/go version 2>/dev/null) || output=''
        read -r _ _ v _ <<<"$output"
        MENU_STATUS="on|${v:-版本未知}"
    else
        MENU_STATUS='off|未安装'
    fi
}

status_motd() {
    local f parts=()
    for f in "$MOTD_DIR"/20-[Dd][Ss][Hh]{,-32,-mono,-mono-32}; do
        if [[ -f $f ]]; then parts+=("logo ${f##*/}"); break; fi
    done
    [[ -f $MOTD_DIR/25-sysinfo ]] && parts+=("系统信息面板")
    if (( ${#parts[@]} )); then MENU_STATUS="on|${parts[*]}"
    else MENU_STATUS='off|未安装'; fi
}

# -----------------------------------------------------------------------------
# 主菜单
# -----------------------------------------------------------------------------
# 同一轮刷新只读一次内存统计，缺少字段时不沿用上次的读数。
menu_memory() {
    local field value unit
    MENU_MEM_TOTAL=0 MENU_MEM_AVAILABLE=-1 MENU_SWAP_MB=''
    while read -r field value unit; do
        [[ $unit == kB && $value =~ ^[0-9]{1,16}$ ]] || continue
        case $field in
            MemTotal:) MENU_MEM_TOTAL=$((10#$value)) ;;
            MemAvailable:) MENU_MEM_AVAILABLE=$((10#$value)) ;;
            SwapTotal:) MENU_SWAP_MB=$((10#$value / 1024)) ;;
            *) continue ;;
        esac
        if (( MENU_MEM_TOTAL && MENU_MEM_AVAILABLE >= 0 )) && [[ -n $MENU_SWAP_MB ]]; then break; fi
    done
    return 0
}

main_header() {
    local mt ma dt=0 du=0 up=0 load ut hu ht mem disk mp='?' dp='?' stats
    menu_memory 2>/dev/null </proc/meminfo || menu_memory </dev/null
    mt=$MENU_MEM_TOTAL ma=$MENU_MEM_AVAILABLE
    if stats=$(LC_ALL=C df -k --output=size,used / 2>/dev/null); then
        read -r dt du <<<"${stats##*$'\n'}"
        if [[ ! $dt =~ ^[1-9][0-9]{0,15}$ || ! $du =~ ^(0|[1-9][0-9]{0,15})$ ]]; then dt=0; fi
    fi
    read -r up _ 2>/dev/null </proc/uptime || up=0
    up=${up%%.*}
    [[ $up =~ ^[0-9]{1,12}$ ]] || up=0
    read -r load _ 2>/dev/null </proc/loadavg || load='?'
    if (( up >= 86400 )); then ut="$(( up / 86400 )) 天 $(( up % 86400 / 3600 )) 小时"
    elif (( up >= 3600 )); then ut="$(( up / 3600 )) 小时 $(( up % 3600 / 60 )) 分"
    else ut="$(( up / 60 )) 分钟"; fi

    MENU_SOURCE=在线版
    if (( BUNDLED )); then MENU_SOURCE=整合版
    elif [[ -n $BASE_DIR && -f $BASE_DIR/$CLEAR ]]; then MENU_SOURCE=本地版; fi
    IFS= read -r MENU_HOST 2>/dev/null </proc/sys/kernel/hostname || MENU_HOST=$(hostname 2>/dev/null) || MENU_HOST=''
    MENU_OS=$OS_NAME
    if [[ $OS_ID == debian && $OS_NAME =~ ^Debian[[:space:]]GNU/Linux[[:space:]]([0-9]+) ]]; then
        MENU_OS="Debian ${BASH_REMATCH[1]}"
    fi
    if (( ${mt:-0} > 0 && ma >= 0 && ma <= mt )); then mp="$(( (mt-ma)*100/mt ))%"; fi
    if (( ${dt:-0} > 0 )); then dp="$(( du*100/dt ))%"; fi
    MENU_SUMMARY=" ${DIM}内存$NC $mp     ${DIM}磁盘$NC $dp     ${DIM}负载$NC ${load:-?}"
    if (( IS_CONTAINER )); then MENU_ALERT='容器内核和 Swap 受限'; fi
    if [[ $OS_ID != debian ]]; then MENU_ALERT="${MENU_ALERT:+$MENU_ALERT  }兼容性待确认"; fi
    if [[ -n $MENU_ALERT ]]; then MENU_ALERT=" $YELLOW$G_WARN $MENU_ALERT$NC"; fi

    # 保存数值，缩放只改变排版，不重复探测服务。较高窗口才展开详情。
    mem=未知; disk=未知
    if [[ $mp != '?' ]]; then
        human_kb $(( mt-ma )); hu=$HUMAN; human_kb "$mt"; ht=$HUMAN
        bar "${mp%?}" 8; mem="$BAR $hu/$ht"
    fi
    if [[ $dp != '?' ]]; then
        human_kb "$du"; hu=$HUMAN; human_kb "$dt"; ht=$HUMAN
        bar "${dp%?}" 8; disk="$BAR $hu/$ht"
    fi
    MENU_HEADER=(" ${DIM}内存$NC  $mem    ${DIM}磁盘$NC  $disk"
                 " ${DIM}内核$NC $MENU_KERNEL  $ARCH${VIRT:+  $VIRT}    ${DIM}运行$NC $ut"
                 " $DIM$(script_source)$NC")
}

build_main_menu() {
    menu_reset
    main_header
    menu_group '系统维护'
    menu_item 1 '系统清理' '' '先扫描空间，再勾选清理项。可预演，确认后才删除。' '' '可先预演，确认后删'
    status_swap
    menu_item 2 'Swap 管理' "$MENU_STATUS" '添加、调整或删除 /swapfile，也可设置 swappiness。' '' '调整容量和使用策略'
    status_kernel
    menu_item 3 'XanMod 内核与网络优化' "$MENU_STATUS" '选择内核分支并配置 BBR 等网络参数，启用新内核需要重启。' 'XanMod 内核' '切换内核需重启'
    menu_item 4 'OpenSSH 安全检查' 'info|只读' '检查 OpenSSH 版本是否受 CVE-2024-6387（regreSSHion）影响。' 'SSH 安全检查' 'CVE-2024-6387'
    status_ssh_login
    menu_item 5 'SSH 登录方式' "$MENU_STATUS" '添加公钥、禁用密码或恢复登录方式。修改前请保留当前连接。' '' '保留连接，验证密钥'
    menu_item 6 '修改主机名' '' '同步更新 /etc/hosts 和 cloud-init 设置，避免重启后还原。' '' '同步 hosts 配置'
    menu_item 7 'TCP 握手安全检查' '' 'CVE-2026-98432  检查内核，可选择升级或临时缓解。' 'TCP 握手检查' 'CVE-2026-98432'
    menu_item 8 'NoisyTCP 安全检查' '' 'CVE-2026-99288  检查内核和网卡，可选择升级或临时缓解。' 'NoisyTCP 检查' 'CVE-2026-99288'
    menu_group '软件与工具'
    status_singbox
    menu_item 9 'sing-box 节点' "$MENU_STATUS" '安装或管理服务，配置 AnyTLS、AnyReality 节点并生成导入链接。' '' '管理节点与服务'
    status_q
    menu_item 10 'DNS 查询工具 q' "$MENU_STATUS" '添加官方软件源，安装或升级 DNS 查询工具 q。' '' '安装或升级 q'
    status_go
    menu_item 11 'Go 语言环境' "$MENU_STATUS" '安装最新或指定版本到 /usr/local/go，校验 SHA-256。' '' '安装最新或指定版本'
    status_docker
    menu_item 12 'Docker + Compose' "$MENU_STATUS" '安装、升级或卸载 Docker 和 Compose，卸载时默认保留数据。' '' '卸载默认保留数据'
    status_motd
    menu_item 13 'SSH 登录面板' "$MENU_STATUS" '预览或设置登录时显示的标志与系统信息，也可恢复默认内容。' '' '预览、安装或还原'
    menu_group '网络测试' '第三方脚本'
    menu_item 14 'TCP 线路测试' '' '从 ibsgss/TcpQuality 下载脚本，可选择 IPv4、国际线路或全部测试。' '' '下载 TcpQuality'
    menu_item 15 '节点综合测试' 'warn|上传 IP 和结果' 'NodeQuality 将信息发送至 nodequality.com，确认时默认取消。' '' '默认取消'
    menu_item 16 '流媒体解锁检测' 'warn|可能安装依赖' '从 1-stream/RegionRestrictionCheck 下载脚本，缺少依赖时会安装。' '流媒体解锁' '检测流媒体地区限制'
}

# -----------------------------------------------------------------------------
# 各功能
# -----------------------------------------------------------------------------
do_clear() {
    menu_reset
    menu_item 1 '扫描与清理' 'info|逐项勾选' '查看可释放空间，勾选后再确认删除。' '' '确认后才会删除'
    menu_item 2 '预演清理' 'info|不删除' '按同样的步骤选择项目，只显示计划执行的命令。' '' '只显示清理命令'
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
    page "XanMod 内核与网络优化"
    if [[ $ARCH != x86_64 ]]; then
        warn "XanMod 只提供 x86_64 内核，当前架构是 $ARCH。"
        pause; return
    fi
    if (( IS_CONTAINER )); then
        warn "当前在容器里，安装的内核不会被使用（容器共用宿主机内核）。"
        pause; return
    fi
    info " 安装前请核对变更范围"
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
    page "OpenSSH 安全检查（CVE-2024-6387）"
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
    info " 添加 $name 官方软件源和签名密钥。已安装时会升级到最新版。"
    printf '\n'
    ask_yn "确定继续吗？" y || return 0
    run_script "$script"
    pause
}

do_go() {
    local ver
    page "安装 Go 语言环境"
    status_go
    badge "$MENU_STATUS" 40
    info " 当前：$BADGE"
    info " 安装到 /usr/local/go，PATH 写入 /etc/profile.d/go.sh。"
    printf '\n'
    ver=$(ask_value "版本号（latest = 官方最新稳定版，如 1.23.4）" latest '^([Ll][Aa][Tt][Ee][Ss][Tt]|([Gg][Oo])?[0-9]+\.[0-9]+(\.[0-9]+)?)$') || return 0
    if [[ ${ver,,} == latest ]]; then ver=''; else ver=${ver#[Gg][Oo]}; fi
    run_script "GO_VERSION=$ver" "$GOLANG"
    pause
}

# ---- 登录面板 motd -----------------------------------------------------------
# 只信任私有目录里的单链接数据文件。菜单入口已检查 root 身份。
motd_state_ready() {
    local dir=$MOTD_STATE
    if [[ ! -e $dir && ! -L $dir ]]; then
        mkdir -m 700 -- "$dir" || return 1
    fi
    [[ ! -L $MOTD_DIR && ( ! -e $MOTD_DIR || -d $MOTD_DIR ) &&
        ! -L $dir && -d $dir && -O $dir && $(stat -c %a -- "$dir") == 700 ]] || {
        warn "面板或记录目录不安全，请检查 $MOTD_DIR 和 $dir"; return 1
    }
}

motd_regular() {
    [[ ! -L $1 && -f $1 && $(stat -c %h -- "$1") == 1 ]]
}

motd_record_valid() {
    motd_regular "$1" && [[ -O $1 && $(stat -c %a -- "$1") == 600 ]]
}

# 同内容的替换文件也不接管。10-uname 另记停用前的权限。
motd_signature() {
    local meta sum
    motd_regular "$1" && meta=$(stat -c '%d:%i:%u:%g:%a' -- "$1") && sum=$(sha256sum < "$1") || return 1
    printf '%s %s\n' "${sum%% *}" "$meta"
}

motd_save() {
    local tmp
    tmp=$(mktemp "$MOTD_STATE/.new.XXXXXX") || return 1
    if ! printf '%s\n' "$2" > "$tmp" || ! motd_record_valid "$tmp" || ! mv -fT -- "$tmp" "$1"; then
        rm -f -- "$tmp"; return 1
    fi
}

motd_preserve() {
    warn "没有可靠记录或文件已更改，已保留 $1，请手动检查。"
    LT_LOG_RESULT=skipped
}

# 外层操作共享本次是否有实际变更。保留冲突文件不算执行失败。
motd_finish() {
    if (( ! motd_changed )); then
        [[ $LT_LOG_RESULT == skipped ]] || info ' 没有需要修改的登录信息。'
        LT_LOG_RESULT=skipped
    elif [[ $LT_LOG_RESULT == skipped ]]; then
        LT_LOG_RESULT=partial
    elif [[ -n $1 ]]; then
        ok "$1"
    fi
}

motd_matches() {
    motd_record_valid "$1" && printf '%s\n' "$2" | cmp -s -- - "$1"
}

# 继续处理其他独立文件，任何实际删除失败都优先于跳过。
motd_remove_files() {
    local keep=$1 file record sig
    shift
    for file in "$@"; do
        [[ $file == "$keep" || ( -n $keep && ! -L $file && $file -ef $keep ) ]] && continue
        record=$MOTD_STATE/${file##*/}
        if [[ -e $file || -L $file ]]; then
            if ! sig=$(motd_signature "$file") || ! motd_matches "$record" "$sig"; then
                motd_preserve "$file"
                continue
            fi
            rm -- "$file" || { warn "删除 $file 失败"; return 1; }
            motd_changed=1
        elif [[ ! -e $record && ! -L $record ]]; then
            continue
        elif ! motd_record_valid "$record"; then
            motd_preserve "$record"; continue
        fi
        rm -- "$record" || { warn "清理 $record 失败"; return 1; }
    done
}

remove_logos() {
    local motd_changed=0
    LT_LOG_RESULT=''
    motd_state_ready || return 1
    motd_remove_files '' "$MOTD_DIR"/20-[Dd][Ss][Hh]{,-32,-mono,-mono-32} || return 1
    motd_finish '已删除登录标志'
}

# 先写记录再发布同一文件系统上的临时文件，发布失败时恢复旧记录。
motd_install_file() {
    local src=$1 dest=$2 tmp record=$MOTD_STATE/${2##*/} old='' sig
    LT_LOG_RESULT=''
    motd_state_ready && mkdir -p -- "$MOTD_DIR" || return 1
    if [[ -e $dest || -L $dest ]]; then
        if ! old=$(motd_signature "$dest") || ! motd_matches "$record" "$old"; then
            motd_preserve "$dest"; return 0
        fi
    elif [[ -e $record || -L $record ]] && ! motd_record_valid "$record"; then
        motd_preserve "$record"; return 0
    fi
    tmp=$(mktemp "$MOTD_DIR/.linux-tools.XXXXXX") || return 1
    if install -m 0755 -- "$src" "$tmp" && sig=$(motd_signature "$tmp") && motd_save "$record" "$sig"; then
        if [[ -n $old ]]; then
            if [[ $(motd_signature "$dest") == "$old" ]] && mv -fT -- "$tmp" "$dest"; then return 0; fi
            motd_save "$record" "$old" || warn "恢复记录失败，请检查 $record"
        else
            if mv -nT -- "$tmp" "$dest" && [[ ! -e $tmp ]]; then return 0; fi
            rm -f -- "$record" || warn "清理记录失败，请检查 $record"
        fi
    fi
    rm -f -- "$tmp"
    warn "安装 $dest 失败"
    return 1
}

motd_replace_logo() {
    local motd_changed=1
    motd_install_file "$1" "$2" || return 1
    [[ $LT_LOG_RESULT != skipped ]] || return 0
    ok "已安装 $2"
    motd_remove_files "$2" "$MOTD_DIR"/20-[Dd][Ss][Hh]{,-32,-mono,-mono-32} || return 1
    motd_finish ''
}

motd_cancel() { LT_LOG_RESULT=cancelled; }

motd_install_logo() {
    local logos=(20-DSH 20-DSH-32 20-DSH-mono 20-DSH-mono-32) f src
    menu_reset
    MENU_HEADER=(" 新标志会替换旧标志。彩色版需终端支持 256 色。")
    menu_item 1 '彩色标志' 'info|40 x 20' '预览 20-DSH，确认后替换旧标志。' '' '预览后确认替换'
    menu_item 2 '彩色小标志' 'info|32 x 16' '预览 20-DSH-32，适合窄屏。确认后替换旧标志。' '' '窄屏，预览后替换'
    menu_item 3 '单色标志' 'info|40 x 20' '预览 20-DSH-mono，确认后替换旧标志。' '' '预览后确认替换'
    menu_item 4 '单色小标志' 'info|32 x 16' '预览 20-DSH-mono-32，确认后替换旧标志。' '' '窄屏，预览后替换'
    menu_item 5 '移除登录标志' 'danger|默认取消' '确认后删除本工具支持的标志文件，保留系统信息面板。' '' '仅删除登录标志'
    menu_blank
    menu_item 0 "返回"
    menu_run "登录面板 $G_ARROW logo" 0
    case $MENU_CHOICE in
        [1-4]) f=${logos[MENU_CHOICE - 1]} ;;
        5)
            page "登录面板 $G_ARROW logo"
            ask_yn '删除本工具安装且未改动的登录标志吗？系统信息面板会保留。' n || {
                lt_run motd.remove-logo motd_cancel; return
            }
            lt_run motd.remove-logo remove_logos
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
        lt_run motd.install-logo motd_replace_logo "$src" "$MOTD_DIR/$f"
        pause
    else
        lt_run motd.install-logo motd_cancel
    fi
}

motd_install_sysinfo() {
    local src
    src=$(fetch_script update-motd/25-sysinfo) || return
    motd_install_file "$src" "$MOTD_DIR/25-sysinfo" || return 1
    [[ $LT_LOG_RESULT != skipped ]] || return 0
    ok "已安装 $MOTD_DIR/25-sysinfo"
    if ! command -v last >/dev/null 2>&1; then
        warn "没有 last 命令，面板里的登录记录会显示为空。Debian 13 可执行：apt install wtmpdb libpam-wtmpdb"
    fi
}

# 只撤销本工具清除的执行位。权限来自校验过的八进制字段，不执行记录内容。
motd_uname() {
    local file=$MOTD_DIR/10-uname record=$MOTD_STATE/10-uname sig mode original disabled
    if [[ ! -e $file && ! -L $file && ! -e $record && ! -L $record ]]; then return 0; fi
    sig=$(motd_signature "$file") || { motd_preserve "$file"; return 0; }
    mode=${sig##*:}
    if [[ -e $record || -L $record ]]; then
        if ! motd_record_valid "$record" || ! read -r original _ < "$record" ||
            [[ ! $original =~ ^[0-7]{1,3}$ ]] || (( !(8#$original & 0111) )); then
            motd_preserve "$file"; return 0
        fi
        printf -v disabled '%o' "$((8#$original & 0666))"
        if [[ $mode != "$disabled" ]] || ! motd_matches "$record" "$original $sig"; then
            motd_preserve "$file"; return 0
        fi
        [[ $1 == restore ]] || return 0
        chmod "$original" -- "$file" || { warn '恢复 10-uname 失败'; return 1; }
        motd_changed=1
        rm -- "$record" || { warn "请检查残留记录 $record"; return 1; }
    elif [[ $1 == hide ]]; then
        [[ $mode =~ ^[0-7]{1,3}$ ]] || { motd_preserve "$file"; return 0; }
        (( 8#$mode & 0111 )) || return 0
        printf -v disabled '%o' "$((8#$mode & 0666))"
        motd_save "$record" "$mode ${sig%:*}:$disabled" || { warn '记录 10-uname 权限失败'; return 1; }
        if ! chmod "$disabled" -- "$file"; then
            rm -f -- "$record"
            warn '停用 10-uname 失败'; return 1
        fi
        motd_changed=1
        ok "已停用 $file"
    else
        info " 没有停用记录，已保留 $file 的权限。"
    fi
}

# Debian 默认会在登录时打印 uname 一行（10-uname）和 /etc/motd 里的免责声明
motd_hide_default() {
    local tmp motd_changed=0
    LT_LOG_RESULT=''
    motd_state_ready || return 1
    if [[ -L $MOTD_FILE || -L $MOTD_BACKUP ]] ||
        { [[ -e $MOTD_FILE ]] && ! motd_regular "$MOTD_FILE"; } ||
        { [[ -e $MOTD_BACKUP ]] && ! motd_regular "$MOTD_BACKUP"; }; then
        warn "登录信息或备份不是独立普通文件，请手动处理。"; return 1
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
        motd_changed=1
    fi
    motd_uname hide || return 1
    motd_finish ''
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
    local motd_changed=0
    LT_LOG_RESULT=''
    ask_yn "删除本工具安装的 logo 和系统信息面板，并恢复 Debian 默认内容？" n || { LT_LOG_RESULT=cancelled; return 1; }
    motd_state_ready || return 1
    if [[ -e $MOTD_BACKUP || -L $MOTD_BACKUP ]]; then
        if ! motd_regular "$MOTD_BACKUP" || [[ -L $MOTD_FILE || -s $MOTD_FILE ]] ||
            { [[ -e $MOTD_FILE ]] && ! motd_regular "$MOTD_FILE"; }; then
            warn "备份异常或登录信息已更改，请手动检查 $MOTD_FILE 和 $MOTD_BACKUP，已取消卸载。"
            return 1
        fi
        mv -fT -- "$MOTD_BACKUP" "$MOTD_FILE" || { warn "恢复登录信息失败"; return 1; }
        motd_changed=1
    fi
    motd_uname restore || return 1
    motd_remove_files '' "$MOTD_DIR"/20-[Dd][Ss][Hh]{,-32,-mono,-mono-32} "$MOTD_DIR/25-sysinfo" || return 1
    motd_finish '已卸载登录面板'
}

do_motd() {
    local last=1
    while true; do
        menu_reset
        status_motd
        badge "$MENU_STATUS" $(( UI_W - 8 ))
        MENU_HEADER=(" ${DIM}当前$NC  $BADGE" " ${DIM}目录$NC  $MOTD_DIR")
        menu_item 1 '更换登录标志' 'info|4 种样式' '选择彩色或单色标志，可预览后再安装。' '' '可先预览'
        menu_item 2 '安装系统信息面板' '' '显示负载、内存、磁盘、连接、流量和最近登录。' '安装信息面板' '显示资源和登录信息'
        menu_item 3 '隐藏默认登录信息' 'warn|修改登录提示' '隐藏内核版本行，备份并清空 /etc/motd 内的默认内容。' '隐藏默认信息' '备份并清空 motd'
        menu_item 4 '预览登录面板' '' '运行当前登录脚本，查看实际显示内容。' '' '运行现有登录脚本'
        menu_item 5 '卸载并恢复默认' 'warn|移除面板' '确认后移除标志和面板，恢复 Debian 默认登录信息。' '' '恢复默认登录信息'
        menu_blank
        menu_item 0 "返回主菜单"
        menu_run "SSH 登录面板" 0 "$last"
        last=$MENU_CHOICE
        case $MENU_CHOICE in
            1) motd_install_logo ;;
            2) page "登录面板 $G_ARROW 系统信息面板"; lt_run motd.sysinfo motd_install_sysinfo; pause ;;
            3) page "登录面板 $G_ARROW 隐藏默认内容"; lt_run motd.hide motd_hide_default; pause ;;
            4) page "登录面板 $G_ARROW 预览"; motd_preview; pause ;;
            5) page "登录面板 $G_ARROW 卸载"; lt_run motd.uninstall motd_uninstall; pause ;;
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
    menu_item c '自定义参数' '' '用空格分隔参数，将直接传给第三方脚本。' '' '空格分隔参数'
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
    MENU_HEADER=(" 第三方脚本  ibsgss/TcpQuality"
                 " 默认使用临时 Debian 系统，结束后由上游脚本清理。")
    declare -A PRESET=([1]='' [2]='-v4' [3]='--intl' [4]='--all' [5]='--no-rootfs')
    menu_item 1 '默认测试' '' '按 TcpQuality 默认设置测试线路。' '' '使用临时系统'
    menu_item 2 '只测 IPv4' '' '仅检查 IPv4 线路，参数 -v4。' '' '参数 -v4'
    menu_item 3 '国际线路' '' '测试国际线路，参数 --intl。' '' '参数 --intl'
    menu_item 4 '全部测试' 'info|耗时较长' '运行所有测试，参数 --all。' '' '参数 --all'
    menu_item 5 '在本机运行' 'warn|可能安装依赖' '跳过临时系统，直接在本机测试，参数 --no-rootfs。' '' '直接在本机测试'
    preset_menu "$crumb" "常用参数：-v4、--intl、--all、--no-rootfs、--help（查看全部）" || return 0
    lt_log_begin network.tcpquality
    path=$(fetch_remote runTcpQuality.sh "$TCPQUALITY_URL") || { lt_log_finish "$?"; pause; return; }
    run_remote "$path" "${ARGS[@]}"
    rc=$?
    lt_log_finish "$rc"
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
    MENU_HEADER=(" $YELLOW$G_WARN 上传 IP 和结果至 nodequality.com，默认取消。$NC"
                 " 确认后可选硬件、IP、网络和回程路由测试，默认全选。"
                 " 临时系统位于 /root/.nodequality<时间>，由第三方脚本清理。")
    declare -A PRESET=([1]='' [2]='-4' [3]='-6' [4]='-E')
    menu_item 1 '综合测试' 'info|双栈' '同时检测 IPv4 和 IPv6，确认上传后才开始。' '' '同时测 IPv4 和 IPv6'
    menu_item 2 '只测 IPv4' '' '仅测试 IPv4，参数 -4。' '' '参数 -4'
    menu_item 3 '只测 IPv6' '' '仅测试 IPv6，参数 -6。' '' '参数 -6'
    menu_item 4 '英文输出' '' '以英文显示结果，参数 -E。' '' '参数 -E'
    preset_menu "$crumb" "可选参数：-4、-6、-E（英文输出）。工作目录固定为 /root，不要传 -d。" || return 0
    if has_arg -d "${ARGS[@]}" || has_arg -D "${ARGS[@]}"; then
        warn "工作目录固定为 /root，不能再传 -d，请去掉后重试。"
        pause; return
    fi
    ask_yn "允许将本机 IP 和测试结果上传到 nodequality.com 吗？" n || return 0
    lt_log_begin network.nodequality
    path=$(fetch_remote NodeQuality.sh "$NODEQUALITY_URL") || { lt_log_finish "$?"; pause; return; }
    # -d：工作目录放在 /root，而不是打开菜单时所在的目录
    run_remote "$path" -d /root "${ARGS[@]}"
    rc=$?
    LT_LOG_RESULT=finished
    lt_log_finish "$rc"
    # NodeQuality 的清理函数最后写死了 exit 1，成功也返回 1，不能按退出码判断
    info " NodeQuality 已结束，退出码 $rc。请查看上方输出确认是否生成结果链接。"
    if compgen -G '/root/.nodequality*' >/dev/null; then
        warn "/root 下留有 .nodequality* 目录，说明清理没有完成。请先重启，再删除这个目录（不要在挂载未卸载时删除）。"
    fi
    pause
}

do_regioncheck() {
    local path rc crumb="流媒体解锁检测"
    menu_reset
    MENU_HEADER=(" $YELLOW$G_WARN 可能自动安装 python3 和 jq。$NC"
                 " 第三方脚本  1-stream/RegionRestrictionCheck"
                 " 检查 Netflix、Disney+、YouTube Premium、ChatGPT 等服务。")
    declare -A PRESET=([1]='' [2]='-M 4' [3]='-M 6' [4]='-E')
    menu_item 1 '选择检测地区' 'info|双栈' '同时检查 IPv4 和 IPv6，地区选择默认全部。' '' '默认检测全部地区'
    menu_item 2 '只测 IPv4' '' '只通过 IPv4 检查服务，参数 -M 4。' '' '参数 -M 4'
    menu_item 3 '只测 IPv6' '' '只通过 IPv6 检查服务，参数 -M 6。' '' '参数 -M 6'
    menu_item 4 '英文输出' '' '以英文显示结果，参数 -E。' '' '参数 -E'
    preset_menu "$crumb" "常用参数：-M 4、-M 6、-E（英文）、-I <网卡>、-P <代理地址>" || return 0
    lt_log_begin network.regioncheck
    path=$(fetch_remote RegionRestrictionCheck.sh "$REGIONCHECK_URL") || { lt_log_finish "$?"; pause; return; }
    run_remote "$path" "${ARGS[@]}"
    rc=$?
    lt_log_finish "$rc"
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

方向键或 j / k 选择，Tab 换组，输入编号再按 Enter 打开。
按 ? 查看完整说明，普通模式输入 ?编号。主菜单按 r 刷新，0 加回车或 q 退出。
子菜单按 Esc 返回。只读预览下按 Enter 只查看说明。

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
    build_main_menu
    while true; do
        if (( preview )); then
            MENU_PREVIEW=1
            if (( ! HAVE_TTY )); then menu_plain '' 0; return; fi
        fi
        menu_run '' 0 "$last"
        if (( MENU_REFRESH )); then
            (( TUI )) && last=$MENU_CHOICE
            detect_system
            build_main_menu
            continue
        fi
        last=$MENU_CHOICE
        [[ $MENU_CHOICE == 0 ]] && { clear_screen; info "再见。"; exit 0; }
        if (( preview )); then
            if menu_find "$last"; then
                page '只读预览'
                menu_details "$FOUND"
                pause
            fi
            continue
        fi
        # 每个功能独立运行，中途按 Ctrl-C 只结束当前功能。
        trap ':' INT
        (
            trap 'printf "\033[?25h\n"; exit 130' INT
            trap 'lt_log_finish "$?"' EXIT
            run_feature "$MENU_CHOICE"
        )
        (( $? == 130 )) && stty sane </dev/tty 2>/dev/null
        trap 'printf "\n"; exit 130' INT
        build_main_menu
    done
}

run_feature() {
    case $1 in
        1)  do_clear ;;
        2)  run_own_menu "Swap 管理" "$SWAP_SH" ;;
        3)  do_xanmod ;;
        4)  do_ssh_check ;;
        5)  run_own_menu "SSH 登录方式" "$SSH_KEYONLY" ;;
        6)  page "修改主机名"; run_script "$HOSTNAME_SH"; pause ;;
        7)  run_own_menu "内核漏洞 CVE-2026-98432" "$CVE_98432_SH" ;;
        8)  run_own_menu "内核漏洞 CVE-2026-99288" "$CVE_99288_SH" ;;
        9)  run_own_menu "sing-box 节点" "$SINGBOX" ;;
        10) status_q; do_apt_install "q" "$Q_SH" "$MENU_STATUS" ;;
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
