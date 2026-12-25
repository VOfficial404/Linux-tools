#!/usr/bin/env bash
# Linux-tools 整合版，由 build.sh 生成。入口源码见 src/menu.sh。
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
BUNDLED=1
payload_Debian_clear_sh() {
cat <<'__LT_PAYLOAD_END__'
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
    [[ ${1%%:*} =~ ^([0-9]+\.[0-9]+(\.[0-9]+)?(-[0-9]+)?(\+[A-Za-z0-9.~]+)?)(-|$) ]] && printf '%s' "${BASH_REMATCH[1]}"
}

KERNEL_PURGE=(); KERNEL_KEEP=()
scan_kernels() {
    local title="旧内核"
    KERNEL_KEEP=(); KERNEL_PURGE=()
    if (( IS_CONTAINER )); then
        add_item kernels "$title" "容器内不涉及内核" 0 0 ""
        return
    fi

    local running_abi newest_pkg='' newest_ver='' newest_abi pkg ver status abi found=0 packages
    running_abi=$(kernel_abi "$RUNNING_KERNEL") || running_abi=''
    # 只查询一次，避免分别匹配时因未安装 headers 把查询错误与无结果混淆。
    packages=$(dpkg-query -W -f='${db:Status-Abbrev} ${binary:Package} ${Version}\n' |
        awk '$1 ~ /^(ii|hi|rc)$/ && $2 ~ /^linux-(image|headers)-[0-9]/ { print $1, $2, $3 }') || return 1

    while read -r status pkg ver; do
        [[ $status != rc && $pkg == linux-image-* ]] || continue
        [[ -n $running_abi && ${pkg%%:*} == "linux-image-$RUNNING_KERNEL" ]] && found=1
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
    newest_abi=$(kernel_abi "${newest_pkg#linux-image-}") || return 1

    # 同时处理只剩配置文件（rc 状态）的旧内核包
    while read -r status pkg ver; do
        abi=$(kernel_abi "${pkg#linux-*-}") || continue
        if [[ $status == hi || $abi == "$running_abi" || $abi == "$newest_abi" ]]; then
            KERNEL_KEEP+=("$pkg")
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

# 保留项按包名保护所有架构。只有明确列出的旧内核允许删除，不能靠去掉架构扩大范围。
kernel_removal_safe() {
    local p=$1 keep
    [[ $p =~ ^[a-z0-9][a-z0-9+.-]*(:[a-z0-9-]+)?$ ]] || return 1
    for keep in "${KERNEL_KEEP[@]}"; do
        [[ ${p%%:*} != "${keep%%:*}" ]] || return 1
    done
    case ${p%%:*} in
        linux-image-[0-9]*|linux-headers-[0-9]*)
            (( ! IS_CONTAINER && ${#KERNEL_KEEP[@]} )) && in_list "$p" "${KERNEL_PURGE[@]}" ;;
        linux-image*|linux-headers*|linux-modules*|linux-base|linux-signed-*|linux-kbuild-*|linux-xanmod*)
            return 1 ;;
        *) return 0 ;;
    esac
}

step_kernels() {
    local sim p extra=() removed=0
    local args=(purge -y "${KERNEL_PURGE[@]}")
    if (( ! ${#KERNEL_PURGE[@]} )); then STEP_SKIPPED=1; return 0; fi
    if ! sim=$(LC_ALL=C apt-get -s "${args[@]}" -o DPkg::Lock::Timeout=120 2>&1); then
        warn "apt 模拟删除失败，跳过内核清理："
        printf '%s\n' "$sim" | tail -n 3 >&2
        return 1
    fi
    local action rest
    while read -r action p rest; do
        [[ $action == Purg || $action == Remv ]] || continue
        if ! kernel_removal_safe "$p"; then
            warn "无法安全删除 $p，已放弃内核清理。"
            return 1
        fi
        if in_list "$p" "${KERNEL_PURGE[@]}"; then
            removed=1
        else
            extra+=("$p")
        fi
    done <<<"$sim"
    if (( ! removed )); then STEP_SKIPPED=1; return 0; fi

    if (( ${#extra[@]} )); then
        warn "apt 表示还会连带删除以下软件包："
        printf '      %s\n' "${extra[@]}" >&2
        if (( ASSUME_YES )); then
            warn "自动模式不允许连带删除，已跳过内核清理。"
            return 1
        fi
        ask_yn "仍然继续吗？" n || { STEP_SKIPPED=1; LT_LOG_RESULT=cancelled; return 0; }
    fi

    run apt_get "${args[@]}" || return 1
    if command -v update-grub >/dev/null 2>&1; then
        run update-grub || return 1
    fi
    return 0
}

# ---- 2. 不再需要的依赖包 -----------------------------------------------------
ORPHANS=()
scan_orphans() {
    local p simulation action rest plan=() deps=() kernel=''
    local -A approved=()
    if [[ ${1:-} == recheck ]]; then
        # 软件包多时也只遍历一次已确认清单，架构后缀属于完整包名。
        for p in "${ORPHANS[@]}"; do approved["$p"]=1; done
    else
        ORPHANS=()
    fi
    if ! simulation=$(LC_ALL=C apt-get -s autoremove --purge -y -o DPkg::Lock::Timeout=120); then
        warn "apt 模拟清理依赖失败。"
        return 1
    fi
    while read -r action p rest; do
        [[ $action == Purg || $action == Remv ]] || continue
        if ! kernel_removal_safe "$p"; then
            warn "无法安全删除 $p，已放弃依赖清理。"
            return 1
        fi
        if [[ ${1:-} == recheck && -z ${approved[$p]:-} ]]; then
            warn "apt 新增了未经确认的删除项 $p，请重新扫描。"
            return 1
        fi
        plan+=("$p")
        case $p in
            linux-image-*|linux-headers-*) kernel=$p ;;
            *) deps+=("$p") ;;
        esac
    done <<<"$simulation"

    if [[ ${1:-} == recheck ]]; then
        # 先查完整份清单，避免旧内核掩盖后面的新增项。只有内核步骤能删除旧内核。
        if [[ -n $kernel ]]; then
            warn "依赖清理仍会删除 $kernel，已跳过本次 autoremove。"
            STEP_SKIPPED=1
        elif (( ! ${#plan[@]} )); then
            STEP_SKIPPED=1
        fi
        return 0
    fi
    ORPHANS=("${plan[@]}")
    if (( ${#ORPHANS[@]} )); then
        local note='复核时含旧内核或头文件则跳过整次依赖清理。'
        [[ -z $kernel ]] || note+="扫描发现 $kernel。"
        add_item orphans "不再需要的依赖包" "普通依赖 ${#deps[@]} 个，约 $(human_kb "$(pkgs_kb "${deps[@]}")")" 1 1 "$note"
    else
        add_item orphans "不再需要的依赖包" "没有" 0 0 ""
    fi
}
step_orphans() {
    scan_orphans recheck || return 1
    if (( STEP_SKIPPED )); then return 0; fi
    run apt_get autoremove --purge -y
}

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
        add_item journal "systemd 日志" "当前占用 ${usage:-未知}" 1 1 "下一步设置 systemd 日志保留天数和大小上限"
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
ROTATED_FIND=(/var/log -xdev '(' -path /var/log/journal -o -path "$LT_LOG_DIR" ')' -prune -o -type f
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
ACTIVE_LOG_FIND=(/var/log -xdev '(' -path /var/log/journal -o -path "$LT_LOG_DIR" ')' -prune -o -type f -size +0
    '(' -name '*.log' -o -name syslog -o -name messages -o -name debug ')')
scan_truncate() {
    local kb
    kb=$(find "${ACTIVE_LOG_FIND[@]}" -printf '%s\n' | bytes_to_kb) || return 1
    if (( kb > 0 )); then
        add_item truncate "清空当前日志文件" "约 $(human_kb "$kb")" 0 1 \
            "清空后丢失排障记录。保留 *.log、syslog 等文件，默认不选"
    else
        add_item truncate "清空当前日志文件" "没有" 0 0 ""
    fi
}
step_truncate() { run find "${ACTIVE_LOG_FIND[@]}" -exec truncate -s 0 -- {} +; }

# ---- 7. 临时文件 -------------------------------------------------------------
scan_tmp() {
    local note="可能误删在用文件，建议服务空闲时执行。默认不选。"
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
            "缓存需重建，下次使用会变慢。包括 pip、npm、浏览器等缓存"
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
        add_item docker "Docker" "可回收：${df:-未知}" 0 1 "会删除已停止的容器。下一步选择清理范围"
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

# 状态栏较窄时先显示容量。极窄屏没有状态栏，详情行保留容量或主要风险。
check_build() {
    local i box level title detail note brief
    menu_reset
    for i in "${!ITEM_ID[@]}"; do
        title=${ITEM_TITLE[i]}
        detail=${ITEM_INFO[i]}
        note=${ITEM_NOTE[i]}
        case ${ITEM_ID[i]} in
            orphans)   title=闲置依赖 ;;
            aptcache)  title='APT 缓存' ;;
            journal)   title=系统日志 ;;
            rotated)   title=轮转日志 ;;
            truncate)  title=当前日志 ;;
            usercache) title=用户缓存 ;;
        esac
        if (( ! ITEM_AVAIL[i] )); then
            box='[-]'; level=off; note=$detail; brief=$detail
        else
            box='[ ]'; level=info
            if (( ITEM_ON[i] )); then box='[x]'; level=on; fi
            brief=$detail
            case ${ITEM_ID[i]} in
                kernels|orphans|usercache)
                    brief="约 ${detail##*约 }"
                    if (( UI_W < 48 )); then detail=$brief; else detail="$brief  ${detail%%，*}"; fi ;;
                journal) detail="占用${detail#当前占用}"; brief=$detail ;;
            esac
            case ${ITEM_ID[i]} in
                orphans)   level=warn; brief='含旧内核或头文件则跳过' ;;
                truncate) level=danger; brief="清零 ${brief#约 }" ;;
                tmp)       level=warn; brief='可能误删在用文件' ;;
                docker)    level=warn; brief='删除已停止的容器' ;;
                usercache) level=warn; brief="需重建 ${brief#约 }" ;;
            esac
        fi
        menu_item $(( i + 1 )) "$box ${ITEM_TITLE[i]}" "$level|$detail" "$note" "$box $title" "$brief"
    done
    MENU_HEADER=("${BANNER_ROWS[@]}")
    count_on
    MENU_HINT="已选 $COUNT 项  空格或编号切换  a 全选  n 全不选  ? 详情  回车下一步  q 退出"
    MENU_HINT_SHORT="已选$COUNT项  空格切换  回车下一步  q退"
    MENU_HINT_TINY="选$COUNT 空格选 回车进 q退"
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
            help) menu_help "$sel" ;;
            space) toggle "$sel" ;;
            [1-9])
                if (( KEY <= n )); then sel=$(( KEY - 1 )); toggle "$sel"; fi ;;
            a) set_all 1 ;;
            n) set_all 0 ;;
            enter)
                count_on
                (( COUNT )) && break
                MSG="请先按空格勾选" ;;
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
    local i mark indent
    count_on
    section "清理项目  已选 $COUNT 项"
    printf ' [x] 已选  [-] 不可选\n'
    indent='  '
    (( UI_W < 60 )) && indent=$'\n   '
    for i in "${!ITEM_ID[@]}"; do
        mark='[ ]'
        if (( ! ITEM_AVAIL[i] )); then
            mark="${DIM}[-]$NC"
        elif (( ITEM_ON[i] )); then
            mark="${GREEN}[x]$NC"
        fi
        printf ' %s%d%s %s %s%s%s%s%s\n' "$CYAN" "$((i + 1))" "$NC" "$mark" "${ITEM_TITLE[i]}" "$indent" "$DIM" "${ITEM_INFO[i]}" "$NC"
        [[ -z ${ITEM_NOTE[i]} ]] || printf '   %s\n' "${ITEM_NOTE[i]}"
    done
}

choose_items_plain() {
    local input tok i toks total=${#ITEM_ID[@]}
    while true; do
        show_menu
        printf '\n %s编号切换，可输入 5 8\n a 全选  n 全不选\n 回车下一步  q 退出%s\n' "$DIM" "$NC"
        read_tty ' > ' || READ_LINE=q
        input=$READ_LINE
        case "$input" in
            '')
                count_on
                (( COUNT )) && return
                warn "请先输入编号勾选" ;;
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
        printf '   0 表示该项不限\n   大小默认 M，可填 100m 或 1GB\n'
        JOURNAL_KEEP_DAYS=$(ask_cleanup_number "保留天数" "$JOURNAL_KEEP_DAYS" 213503982) || return 2
        JOURNAL_MAX_SIZE=$(ask_cleanup_number "总大小上限" "$JOURNAL_MAX_SIZE" size) || return 2
    fi
    if is_on tmp && [[ $TMP_POLICY == files ]]; then
        section "临时文件"
        printf '   访问、修改和状态变更\n   均须超过指定天数\n   填 0 仍需满一天\n'
        TMP_MAX_AGE_DAYS=$(ask_cleanup_number "超过几天" "$TMP_MAX_AGE_DAYS" 106751991167300) || return 2
    fi
    if is_on docker; then
        section "Docker 清理范围"
        printf '   %s1%s  停止的容器、闲置网络、\n      悬空镜像、构建缓存 %s（保留卷）%s\n' "$CYAN" "$NC" "$DIM" "$NC"
        printf '   %s2%s  另删所有未使用的镜像\n      %s之后需重新拉取%s\n' "$CYAN" "$NC" "$DIM" "$NC"
        printf '   %s3%s  另删未使用的匿名卷\n      %s数据会永久丢失%s\n' "$CYAN" "$NC" "$RED" "$NC"
        DOCKER_LEVEL=$(ask_value "选择 1/2/3" "$DOCKER_LEVEL" '^[123]$') || return 2
        if [[ $DOCKER_LEVEL == 3 ]] && ! ask_yn "未引用的匿名卷可能永久丢失。删除匿名卷吗？" n; then
            DOCKER_LEVEL=2
            info "   已改选 2，保留数据卷。"
        fi
    fi
    return 0
}

show_plan() {
    local i id extra
    if (( ${DRY_RUN:-0} )); then
        section "预演清单"
    else
        section "清理清单"
    fi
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
            truncate) extra='保留文件，清空后丢失排障记录' ;;
            usercache) extra='缓存需重建，下次使用会变慢' ;;
            orphans) extra=${ITEM_NOTE[i]} ;;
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
        printf ' %s%s%s %s\n' "$CYAN" "$G_SEL" "$NC" "${ITEM_TITLE[i]}"
        [[ -z ${ITEM_INFO[i]:-} ]] || printf '   %s%s%s\n' "$DIM" "${ITEM_INFO[i]}" "$NC"
        [[ -z $extra ]] || printf '   %s\n' "$extra"
    done
}

# -----------------------------------------------------------------------------
# 执行
# -----------------------------------------------------------------------------
run_step() {
    local title=$1 fn=$2
    STEP_SKIPPED=0
    printf '\n %s%s%s %s%s%s\n' "$CYAN" "$G_SEL" "$NC" "$BOLD" "$title" "$NC"
    local rc=0
    if (( ! DRY_RUN )); then lt_log_begin "clear.${fn#step_}"; fi
    "$fn" || rc=$?
    if (( ! DRY_RUN )); then
        if (( STEP_SKIPPED && ! rc )) && [[ -z $LT_LOG_RESULT ]]; then LT_LOG_RESULT=skipped; fi
        lt_log_finish "$rc"
    fi
    if (( rc )); then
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
        info "DRY-RUN 预演结束，未做修改。"
    else
        end_avail=$(disk_avail_kb) || end_avail=''
        if [[ $start_avail =~ ^[0-9]+$ && $end_avail =~ ^[0-9]+$ ]]; then
            info "根分区可用空间（含同期其他活动）"
            info "  清理前  $(human_kb "$start_avail")"
            info "  清理后  $(human_kb "$end_avail")"
        fi
    fi
    info "$label $passed 项，跳过 $skipped 项，失败 $failed 项。"
    if (( scan_failed )); then
        warn "另有项目扫描失败，未纳入执行统计。"
        return 1
    fi
    (( failed == 0 ))
}

trap 'lt_log_finish "$?"' EXIT
main "$@"
__LT_PAYLOAD_END__
}

payload_Debian_cve_2026_98432_sh() {
cat <<'__LT_PAYLOAD_END__'
#!/usr/bin/env bash
# 由 build.sh 生成，请修改 src/cve-2026-98432.sh 和 lib/ 下的公共库。
#
# CVE-2026-98432 检测与修复（Debian 12 / 13，也能判断 XanMod 等上游版本号的内核）
#
# 漏洞：Linux 内核 IPv4 TCP 握手时的 use-after-free（ipv4: free inet_opt and ireq_opt after
# an RCU grace period），CVSS 9.8。远程未认证的对端在 SYN 里带上 IP 选项（Record Route /
# Timestamp）就能触发，可能泄露内核内存、写坏内核内存或让内核崩溃。
# 影响 4.4 以来的内核，IPv6 不受第一种情况影响。
#
# 用法：
#   sudo bash cve-2026-98432.sh           交互式菜单
#   sudo bash cve-2026-98432.sh --check   只检测。返回码：0 不受影响  1 受影响
#                                          2 已装修复版，确认启动项后切换  3 无法判断
#   sudo bash cve-2026-98432.sh --fix     不提问，升级内核（不会自动重启）
#
# 修复：升级到修复版内核并重启。
# 不能马上重启时可以先用临时缓解：在 prerouting 丢弃带 IP 选项的 IPv4 TCP 包，
# 漏洞所需的选项就进不到 TCP 握手里。正常流量几乎不带 IP 选项，一般不影响业务。
#
# 修复版本来源：
#   https://www.cve.org/CVERecord?id=CVE-2026-98432
#   https://security-tracker.debian.org/tracker/CVE-2026-98432（DSA-6568-1、DLA-4841-1、DLA-4850-1）

set -uo pipefail
export DEBIAN_FRONTEND=noninteractive

CVE="CVE-2026-98432"
NFT_TABLE="lt_cve_2026_98432"
NFT_FILE="/etc/linux-tools/cve-2026-98432.nft"
UNIT_NAME="lt-cve-2026-98432.service"
UNIT_FILE="/etc/systemd/system/$UNIT_NAME"
SYSCTL_FILE="/etc/sysctl.d/99-linux-tools-cve-2026-98432.conf"

# 上游各稳定分支的修复版本（补丁号）；7.3 起主线已包含修复。表里没有的分支（已停止维护）不会再修
declare -A UPSTREAM_FIX=([5.10]=272 [5.15]=223 [6.1]=190 [6.6]=159 [6.12]=113 [6.18]=56 [7.2]=10)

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

usage() {
    cat <<EOF
用法: sudo bash ${0##*/} [选项]

  （不带参数）   打开交互式菜单
  --check        只检测。返回码 0 不受影响，1 受影响，2 已装修复版，确认启动项后切换，3 无法判断
  --fix          不提问，升级内核（不会自动重启）
  -h, --help     显示本帮助
EOF
}

# --fix 模式不提问，取默认值（ask_yn 会读这个变量）
ASSUME_YES=0

# 新装的 VPS 上 unattended-upgrades 经常持有 dpkg 锁，最多等 120 秒
apt_get() { apt-get -o DPkg::Lock::Timeout=120 "$@"; }

# -----------------------------------------------------------------------------
# 版本判断
# -----------------------------------------------------------------------------
# upstream_status <上游版本，如 6.12.50>：fixed / affected / nofix / unaffected / unknown
upstream_status() {
    local maj min pat fix
    [[ $1 =~ ^([0-9]+)\.([0-9]+)(\.([0-9]+))? ]] || { echo unknown; return; }
    maj=$((10#${BASH_REMATCH[1]})); min=$((10#${BASH_REMATCH[2]})); pat=$((10#${BASH_REMATCH[4]:-0}))
    if (( maj < 4 || (maj == 4 && min < 4) )); then echo unaffected; return; fi
    if (( maj > 7 || (maj == 7 && min >= 3) )); then echo fixed; return; fi
    fix=${UPSTREAM_FIX[$maj.$min]:-}
    [[ -n $fix ]] || { echo nofix; return; }
    if (( pat >= fix )); then echo fixed; else echo affected; fi
}

# debian_status <Debian 内核包版本，如 6.1.176-1>：按 Debian 安全公告的修复版本判断
debian_status() {
    local v=$1 fix=''
    case $v in
        6.1.*)         fix=6.1.190-1 ;;
        6.12.*~deb12*) fix=6.12.113-1~deb12u1 ;;   # bookworm 里的 linux-6.12
        6.12.*~bpo*)   ;;                         # backports 没有单独公告，按上游版本判断
        6.12.*)        fix=6.12.113-1 ;;
        7.2.*)         fix=7.2.10-1 ;;
    esac
    if [[ -n $fix ]]; then
        if dpkg --compare-versions "$v" ge "$fix"; then echo fixed; else echo affected; fi
        return
    fi
    upstream_status "$v"
}

# pkg_status <包名> <版本>：已安装的内核包
pkg_status() {
    local name=$1 ver=$2
    if [[ $name != *xanmod* && $ver =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?-[0-9] ]]; then
        debian_status "$ver"
    else
        # XanMod、自编译内核：包名里带的就是上游版本号
        upstream_status "${name#linux-image-}"
    fi
}

# status_badge <结论> [最大宽度]：彩色结论放进 BADGE
status_badge() {
    case $1 in
        fixed)      badge "on|已修复" "${2:-}" ;;
        unaffected) badge "on|不受影响" "${2:-}" ;;
        affected)   badge "danger|受影响" "${2:-}" ;;
        nofix)      badge "danger|受影响（该分支已停止维护，不会再修，需要换到有修复的分支）" "${2:-}" ;;
        *)          badge "warn|无法判断" "${2:-}" ;;
    esac
}

# -----------------------------------------------------------------------------
# 环境信息
# -----------------------------------------------------------------------------
detect_env() {
    OS_ID=''; OS_CODENAME=''
    if [[ -r /etc/os-release ]]; then
        IFS='|' read -r OS_ID OS_CODENAME < <(
            # shellcheck disable=SC1091
            . /etc/os-release
            printf '%s|%s\n' "${ID:-}" "${VERSION_CODENAME:-}"
        )
    fi
    CONTAINER=$(systemd-detect-virt --container 2>/dev/null) || CONTAINER=''
    [[ -z $CONTAINER && -f /proc/user_beancounters ]] && CONTAINER=openvz
    KREL=$(uname -r)
}

# 正在运行的内核：RUN_VER 是用来判断的版本号，RUN_STATUS 是结论
eval_running() {
    RUN_VER=''
    RUN_STATUS=unknown
    if [[ $OS_ID == ubuntu ]]; then
        return      # Ubuntu 会把补丁移植到旧版本号上，不能按上游版本判断
    fi
    if [[ $(uname -v) =~ Debian\ ([0-9][^[:space:]]*) ]]; then
        RUN_VER=${BASH_REMATCH[1]}
        RUN_STATUS=$(debian_status "$RUN_VER")
    elif [[ $KREL =~ ^[0-9]+\.[0-9]+\.0-[0-9]+- ]]; then
        return      # Debian 风格的 ABI 名（6.1.0-41-amd64）看不出真实版本
    else
        RUN_VER=$KREL
        RUN_STATUS=$(upstream_status "$RUN_VER")
    fi
}

# 已安装的内核包：KPKGS 里每项是 "包名<TAB>版本<TAB>结论"；FIXED_INSTALLED=1 表示装了修复版
eval_installed() {
    local name ver
    KPKGS=()
    FIXED_INSTALLED=0
    [[ -z $CONTAINER ]] || return 0  # 容器的软件包不能说明宿主机装了什么
    while IFS=$'\t' read -r name ver; do
        [[ -n $name ]] || continue
        local st
        st=$(pkg_status "$name" "$ver")
        KPKGS+=("$name"$'\t'"$ver"$'\t'"$st")
        [[ $st == fixed ]] && FIXED_INSTALLED=1
    done < <(dpkg-query -W -f='${db:Status-Abbrev}\t${Package}\t${Version}\n' 'linux-image-[0-9]*' 2>/dev/null |
             awk -F'\t' '$1 ~ /^ii/ && $2 !~ /-dbg$/ { print $2 "\t" $3 }')
}

mitigation_loaded() { command -v nft >/dev/null 2>&1 && nft list table ip "$NFT_TABLE" >/dev/null 2>&1; }

# -----------------------------------------------------------------------------
# 检测
# -----------------------------------------------------------------------------
# check_state：检测一遍，结果放进
#   CHECK_ROWS  状态行（运行内核、结论、临时缓解等）
#   CHECK_LEVEL / CHECK_MSG  最后的结论，级别是 on / warn / danger
#   CHECK_RC    --check 的返回码 0/1/2/3
check_state() {
    local migrate dropped
    eval_running
    eval_installed
    CHECK_ROWS=()
    KV_W=10
    term_size

    kv 运行内核 "$KREL${RUN_VER:+$DIM（版本 $RUN_VER）$NC}"; CHECK_ROWS+=("$KV")
    status_badge "$RUN_STATUS" $(( UI_W - 13 ))
    kv 检测结论 "$BADGE"; CHECK_ROWS+=("$KV")
    if [[ -n $CONTAINER ]]; then
        kv 环境 "$YELLOW容器（$CONTAINER）$NC ${DIM}共用宿主机内核，修复要在宿主机上做$NC"; CHECK_ROWS+=("$KV")
    fi
    if mitigation_loaded; then
        dropped=$(nft list table ip "$NFT_TABLE" 2>/dev/null | grep -o 'packets [0-9]*' | head -n 1)
        badge "on|已生效 $G_DOT 已拦截 ${dropped#packets } 个带 IP 选项的 TCP 包"
    elif [[ -f $NFT_FILE ]]; then
        badge "warn|已配置但没有生效（可能被 nftables 重载清掉了，可重新应用）"
    else
        badge "off|未应用"
    fi
    kv 临时缓解 "$BADGE"; CHECK_ROWS+=("$KV")
    migrate=$(sysctl -n net.ipv4.tcp_migrate_req 2>/dev/null || true)
    if [[ $migrate == 1 ]]; then
        badge "danger|1（开启了请求迁移，会多一条触发路径，建议改成 0）"
        kv 请求迁移 "$BADGE"; CHECK_ROWS+=("$KV")
    fi

    case $RUN_STATUS in
        fixed|unaffected)
            CHECK_LEVEL=on; CHECK_RC=0
            CHECK_MSG="当前运行的内核不受 $CVE 影响。" ;;
        affected|nofix)
            if (( FIXED_INSTALLED )); then
                CHECK_LEVEL=warn; CHECK_RC=2
                CHECK_MSG="当前运行的内核仍受影响。已安装修复版内核，请确认启动项后重启切换，再复查运行版本。"
            else
                CHECK_LEVEL=danger; CHECK_RC=1
                CHECK_MSG="当前内核受 $CVE 影响，请升级内核并重启；暂时不能重启可以先用临时缓解。"
            fi ;;
        *)
            CHECK_LEVEL=warn; CHECK_RC=3
            if [[ $OS_ID == ubuntu ]]; then
                CHECK_MSG="Ubuntu 会把补丁移植到旧版本号上，无法按版本号判断。请查看 https://ubuntu.com/security/$CVE ，或执行 pro fix $CVE。"
            else
                CHECK_MSG="无法从内核版本号判断（uname -v：$(uname -v)）。"
            fi ;;
    esac
}

# show_check：打印完整的检测结果，并按 --check 的约定返回 0/1/2/3
show_check() {
    local row name ver st mark c
    check_state
    title_line "$CVE 检测"
    term_size; hr "$UI_W"
    printf '%s\n%s\n' "$TITLE" "$HR"
    info " ${DIM}Linux 内核 IPv4 TCP 握手 use-after-free $G_DOT CVSS 9.8 $G_DOT 远程未认证可触发$NC"
    printf '\n'
    printf '%s\n' "${CHECK_ROWS[@]}"

    if (( ${#KPKGS[@]} )); then
        section "已安装的内核"
        for row in "${KPKGS[@]}"; do
            IFS=$'\t' read -r name ver st <<<"$row"
            mark=' '
            [[ $name == "linux-image-$KREL" || $name == "linux-image-$KREL-unsigned" ]] && mark="$CYAN$G_SEL$NC"
            status_badge "$st" 30
            printf ' %s %-36s %-22s %s\n' "$mark" "$name" "$ver" "$BADGE"
        done
        info "   ${DIM}$G_SEL 包名与 uname -r 匹配，不能据此确认运行构建$NC"
    fi

    hr "$UI_W"
    printf '\n%s\n' "$HR"
    case $CHECK_LEVEL in
        on)     c=$GREEN; mark=$G_OK ;;
        danger) c=$RED;   mark=$G_ERR ;;
        *)      c=$YELLOW; mark=$G_WARN ;;
    esac
    printf ' %s%s %s%s\n' "$c$BOLD" "$mark" "$CHECK_MSG" "$NC"
    return "$CHECK_RC"
}

# -----------------------------------------------------------------------------
# 升级内核
# -----------------------------------------------------------------------------
# 已安装的内核元包（linux-image-amd64、linux-image-cloud-amd64、linux-xanmod-lts-x64v3 等）
# >>> lib/kernel.sh >>>
# 两个内核维护入口共用的软件包检测及系统配置恢复。
kernel_metas() {
    dpkg-query -W -f='${db:Status-Abbrev}\t${Package}\n' 'linux-image-*' 'linux-xanmod*' 2>/dev/null |
        awk -F'\t' '$1 ~ /^ii/ && $2 !~ /^linux-image-[0-9]/ && $2 !~ /-dbg$/ { print $2 }'
}

has_security_source() {
    grep -rqsE 'security\.debian\.org|debian-security' /etc/apt/sources.list /etc/apt/sources.list.d/
}

save_config() {
    local tmp
    tmp=$(mktemp "$1.tmp.XXXXXXXX") || return 1
    if ! cat > "$tmp" || ! chmod "$2" "$tmp" || ! mv -fT -- "$tmp" "$1"; then
        rm -f -- "$tmp"
        warn "保存 $1 失败。"
        return 1
    fi
}

remove_unit() {
    local saved
    saved=$(mktemp "$UNIT_FILE.restore.XXXXXXXX") || return 1
    mv -fT -- "$UNIT_FILE" "$saved" || { rm -f -- "$saved"; return 1; }
    if ! systemctl daemon-reload; then
        warn "systemd 重载失败，请检查 $UNIT_NAME 后重试。"
        mv -fT -- "$saved" "$UNIT_FILE" || warn "请从 $saved 手动还原 $UNIT_FILE。"
        return 1
    fi
    rm -f -- "$saved"
}

# <<< lib/kernel.sh <<<

fix_kernel() {
    local metas=() m meta arch
    if [[ -n $CONTAINER ]]; then
        warn "当前在容器（$CONTAINER）里，容器用的是宿主机内核，请在宿主机上升级内核。"
        return 1
    fi
    if [[ $OS_ID == ubuntu ]]; then
        info " Ubuntu 请执行：apt update && apt full-upgrade，然后重启。"
        return 1
    fi

    while read -r m; do [[ -n $m ]] && metas+=("$m"); done < <(kernel_metas)

    step "更新软件包列表 ..."
    apt_get -o APT::Update::Error-Mode=any update -qq || { warn "apt update 失败，请检查网络和软件源"; return 1; }

    if (( ${#metas[@]} )); then
        step "升级内核元包：${metas[*]}"
        apt_get install -y --only-upgrade "${metas[@]}" || { warn "升级内核失败"; return 1; }
    else
        arch=$(dpkg --print-architecture)
        meta="linux-image-$arch"
        [[ $KREL == *-cloud-* ]] && meta="linux-image-cloud-$arch"
        warn "没有安装内核元包，内核不会随 apt upgrade 自动更新。"
        ask_yn "安装 $meta（以后内核会跟着系统更新）吗？" y || { LT_LOG_RESULT=cancelled; return 1; }
        apt_get install -y "$meta" || { warn "安装 $meta 失败"; return 1; }
    fi

    eval_running
    eval_installed
    if [[ $RUN_STATUS == fixed || $RUN_STATUS == unaffected ]]; then
        ok "当前运行的内核已经不受影响。"
        return 0
    fi
    if (( FIXED_INSTALLED )); then
        ok "修复版内核已安装，请确认启动项后重启切换并复查。"
        if ask_yn "现在重启吗？" n; then
            step "系统将在 5 秒后重启 ..."
            sleep 5
            systemctl reboot || { warn "重启请求失败，请手动检查。"; return 1; }
        fi
        return 0
    fi

    warn "软件源里还没有修复版内核。"
    if [[ $OS_ID == debian ]] && ! has_security_source; then
        warn "没有配置 Debian 安全更新源，修复版内核只在安全源里。在 /etc/apt/sources.list 里加上这一行后重试："
        info "   deb http://security.debian.org/debian-security ${OS_CODENAME:-<代号>}-security main"
    fi
    if [[ $KREL == *xanmod* ]]; then
        info " XanMod：请换到 LTS 分支，或等 XanMod 发布修复版（需要上游 6.12.113 / 6.18.56 / 7.2.10 及以上）。"
    fi
    info " 在此之前可以先用临时缓解（菜单 3）。"
    return 1
}

# -----------------------------------------------------------------------------
# 临时缓解
# -----------------------------------------------------------------------------
apply_mitigation() {
    local nft migrate
    if ! command -v nft >/dev/null 2>&1; then
        ask_yn "临时缓解需要 nftables，现在安装吗？" y || { LT_LOG_RESULT=cancelled; return 1; }
        { apt_get -o APT::Update::Error-Mode=any update -qq && apt_get install -y nftables; } || { warn "安装 nftables 失败"; return 1; }
    fi
    nft=$(command -v nft)

    install -d -m 755 "$(dirname "$NFT_FILE")" || return 1
    # 先建空表再删掉，保证重复加载时不会叠加规则
    save_config "$NFT_FILE" 644 <<EOF || return 1
# 由 Linux-tools cve-2026-98432.sh 生成：$CVE 临时缓解
# 丢弃带 IP 选项（IP 头长度不是 20 字节）的 IPv4 TCP 包。在 prerouting 最早阶段执行，
# 早于内核解析 IP 选项。升级到修复版内核并重启后，可以在菜单里移除。
table ip $NFT_TABLE
delete table ip $NFT_TABLE
table ip $NFT_TABLE {
    chain prerouting {
        type filter hook prerouting priority -300; policy accept;
        ip protocol tcp ip hdrlength != 5 counter drop comment "$CVE"
    }
}
EOF
    if ! "$nft" -f "$NFT_FILE"; then
        warn "加载 nftables 规则失败（容器里通常没有权限）。"
        return 1
    fi

    # 开机自动加载；排在 nftables.service 之后，免得被它的 flush ruleset 清掉
    save_config "$UNIT_FILE" 644 <<EOF || return 1
[Unit]
Description=Linux-tools: $CVE mitigation (drop IPv4 TCP packets carrying IP options)
After=nftables.service firewalld.service
Wants=network-pre.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=$nft -f $NFT_FILE
ExecStop=-$nft delete table ip $NFT_TABLE

[Install]
WantedBy=multi-user.target
EOF
    if ! systemctl daemon-reload || ! systemctl enable "$UNIT_NAME"; then
        warn "规则已加载，无法确认 $UNIT_NAME 开机启用，请重新应用。"
        return 1
    fi
    info " 规则已加载，已启用开机服务 $UNIT_NAME。"
    info "   ${DIM}注意：执行 systemctl reload nftables 或 nft flush ruleset 会把它清掉，之后用菜单 3 重新应用即可。$NC"

    migrate=$(sysctl -n net.ipv4.tcp_migrate_req 2>/dev/null || true)
    if [[ $migrate == 1 ]] && ask_yn "net.ipv4.tcp_migrate_req 是 1，会多一条触发路径。改成 0 吗？" y; then
        if [[ -e $SYSCTL_FILE ]]; then
            migrate_record_valid || return 1
        else
            save_config "$SYSCTL_FILE" 644 <<EOF || return 1
# 由 Linux-tools cve-2026-98432.sh 生成
# 原值: 1
net.ipv4.tcp_migrate_req = 0
EOF
        fi
        if ! sysctl -q -w net.ipv4.tcp_migrate_req=0; then
            warn "请求迁移设置失败，$SYSCTL_FILE 已保存，重启可能生效，可通过移除操作恢复。"
            return 1
        fi
        ok "已设为 0，并保存到 $SYSCTL_FILE"
    fi
    info "   ${DIM}临时缓解只是挡住远程触发的条件，彻底修复仍需升级内核并重启。$NC"
}

# 旧版仅在原值为 1 时生成此文件，兼容其没有原值注释的完整格式。
migrate_record_valid() {
    local record header='# 由 Linux-tools cve-2026-98432.sh 生成' setting='net.ipv4.tcp_migrate_req = 0'
    record=$(cat "$SYSCTL_FILE") || return 1
    [[ $record == "$header"$'\n'"$setting" || $record == "$header"$'\n# 原值: 1\n'"$setting" ]] || {
        warn "无法确认请求迁移原值，保留 $SYSCTL_FILE。"
        return 1
    }
}

remove_mitigation() {
    local tables restore=0 removed=0
    if [[ -f $SYSCTL_FILE ]] && ask_yn "恢复 tcp_migrate_req 为原值并删除 $SYSCTL_FILE 吗？" n; then
        migrate_record_valid || return 1
        sysctl -q -w net.ipv4.tcp_migrate_req=1 || { warn "请求迁移恢复失败，保留配置。"; return 1; }
        restore=1
    fi
    if [[ -f $UNIT_FILE ]]; then
        systemctl disable --now "$UNIT_NAME" || { warn "停用 $UNIT_NAME 失败，保留配置。"; return 1; }
    fi
    # ExecStop 可能已经删表。查询失败不能当作表不存在。
    if [[ -f $UNIT_FILE || -f $NFT_FILE ]] || command -v nft >/dev/null 2>&1; then
        tables=$(nft list tables ip) || { warn "无法核对 nftables，保留配置。"; return 1; }
        if grep -Fxq "table ip $NFT_TABLE" <<<"$tables"; then
            nft delete table ip "$NFT_TABLE" || { warn "删除规则失败，保留配置。"; return 1; }
            removed=1
        fi
    fi
    if [[ -f $UNIT_FILE || -f $NFT_FILE ]]; then
        if [[ -f $UNIT_FILE ]]; then remove_unit || return 1; fi
        rm -f -- "$NFT_FILE" || return 1
        rmdir --ignore-fail-on-non-empty "$(dirname "$NFT_FILE")" 2>/dev/null || true
        removed=1
    fi
    if (( restore )); then
        rm -f -- "$SYSCTL_FILE" || return 1
        ok "已恢复 tcp_migrate_req = 1。"
    elif [[ -f $SYSCTL_FILE ]]; then
        if (( removed )); then LT_LOG_RESULT=partial; else LT_LOG_RESULT=cancelled; fi
        info " 保留请求迁移设置 $SYSCTL_FILE。"
    elif (( ! removed )); then
        LT_LOG_RESULT=skipped
        info " 没有可移除的临时缓解。"
    fi
    if (( removed )); then ok "已完成 nftables 临时缓解清理。"; fi
    return 0
}

# -----------------------------------------------------------------------------
# 菜单
# -----------------------------------------------------------------------------
menu() {
    local last='' c mark crumb="内核漏洞 $CVE"
    while true; do
        menu_reset
        check_state
        MENU_HEADER=("${CHECK_ROWS[@]}")
        case $CHECK_LEVEL in
            on)     c=$GREEN; mark=$G_OK ;;
            danger) c=$RED;   mark=$G_ERR ;;
            *)      c=$YELLOW; mark=$G_WARN ;;
        esac
        fit "$CHECK_MSG" $(( UI_W - 4 ))
        MENU_HEADER+=(" $c$mark $FIT$NC")
        # 默认选中最该做的一项
        if [[ -z $last ]]; then
            case $CHECK_RC in 1) last=2 ;; *) last=1 ;; esac
        fi

        menu_item 1 "检测详情" "info|逐个内核" "查看每个已安装内核的检测结果。" "检测详情" "逐个查看内核结果"
        case $CHECK_RC in
            0) menu_item 2 "升级内核修复" "off|不受影响" "当前运行的内核不受此漏洞影响。" "升级内核修复" "当前内核不受影响" ;;
            2) menu_item 2 "升级内核修复" "warn|待重启" "当前内核仍受影响。已安装修复版，请确认启动项后重启切换。" "升级内核修复" "确认启动项后重启" ;;
            3) menu_item 2 "升级内核修复" "warn|尚未判定" "无法判断是否受影响，请先核实运行内核和补丁。" "升级内核修复" "先核实内核和补丁" ;;
            *) menu_item 2 "升级内核修复" "danger|需重启" "需重启才能切换到修复版。升级内核元包后请确认启动项。" "升级内核修复" "升级后需重启切换" ;;
        esac
        if mitigation_loaded; then
            menu_item 3 "临时缓解" "on|已生效" "会丢弃带 IP 选项的 IPv4 TCP 包。可重新应用，无需重启。" "临时缓解" "丢弃带选项的 TCP 包"
        else
            menu_item 3 "临时缓解" "info|丢弃特定包" "丢弃带 IP 选项的 IPv4 TCP 包，无需重启。" "临时缓解" "丢弃带选项的 TCP 包"
        fi
        if [[ -f $UNIT_FILE || -f $NFT_FILE || -f $SYSCTL_FILE ]] || mitigation_loaded; then
            menu_item 4 "移除临时缓解" "warn|谨慎操作" "内核尚未修复时不建议移除，请先确认运行版本。" "移除临时缓解" "未修复时勿移除"
        else
            menu_item 4 "移除临时缓解" "off|无记录" "未发现本脚本的临时缓解记录。" "移除临时缓解" "无缓解记录"
        fi
        menu_blank
        menu_item 0 "$BACK_LABEL"
        menu_run "$crumb" 0 "$last"
        last=$MENU_CHOICE
        case $MENU_CHOICE in
            1) clear_screen; show_check ;;
            2) page "$crumb $G_ARROW 升级内核"; lt_run cve98432.upgrade fix_kernel ;;
            3) page "$crumb $G_ARROW 临时缓解"; lt_run cve98432.mitigate apply_mitigation ;;
            4)
                page "$crumb $G_ARROW 移除临时缓解"
                ask_yn "移除临时缓解吗？（内核还没修复时不建议）" n && { printf '\n'; lt_run cve98432.restore remove_mitigation; } ;;
            *) clear_screen; return 0 ;;
        esac
        pause
    done
}

main() {
    local action=''
    (( $# <= 1 )) || die "不接受附加参数，请使用 --help 查看用法。"
    case ${1:-} in
        --check) action=check ;;
        --fix)   action=fix ;;
        -h|--help) usage; exit 0 ;;
        '') (( $# == 0 )) || die "参数不能为空。" ;;
        *) usage >&2; die "未知参数：$1" ;;
    esac
    detect_env
    command -v dpkg >/dev/null 2>&1 || die "本脚本只支持 Debian / Ubuntu。"

    case $action in
        check)
            show_check
            exit $? ;;
        fix)
            [[ $EUID -eq 0 ]] || die "请使用 root 权限运行：sudo bash $0"
            ASSUME_YES=1
            lt_run cve98432.upgrade fix_kernel
            exit $? ;;
        '')
            [[ $EUID -eq 0 ]] || die "请使用 root 权限运行：sudo bash $0"
            (( HAVE_TTY )) || die "需要交互式终端。非交互使用请加 --check 或 --fix。"
            menu ;;
    esac
}

trap 'lt_log_finish "$?"' EXIT
main "$@"
__LT_PAYLOAD_END__
}

payload_Debian_cve_2026_99288_sh() {
cat <<'__LT_PAYLOAD_END__'
#!/usr/bin/env bash
# 由 build.sh 生成，请修改 src/cve-2026-99288.sh 和 lib/ 下的公共库。
#
# CVE-2026-99288（NoisyTCP）检测与修复（Debian 12 / 13，也能判断 XanMod 等上游版本号的内核）
#
# 漏洞：Linux 内核 TCP established 无锁查找的竞态（inet: reject unhashed sockets during established
# lookups）。查找拿到旧 socket 的地址后，另一个 CPU 释放它，又在同一地址分配出同元组的 SYN cookie
# request；旧查找拿到新对象的引用并通过复查，随后解引用 NULL listener，内核 panic。
# 远程未认证可触发：只要在监听 TCP 端口（Nginx、Apache、SSH 默认配置都算），并且网卡有多个接收队列
# 或开启了 RPS。已证实的后果是整台主机宕机（容器共用内核，一起宕）。影响 4.4 以来的内核。
#
# 用法：
#   sudo bash cve-2026-99288.sh           交互式菜单
#   sudo bash cve-2026-99288.sh --check   只检测。返回码：0 不受影响  1 受影响
#                                          2 已装修复版，确认启动项后切换  3 无法判断
#   sudo bash cve-2026-99288.sh --fix     不提问，升级内核（不会自动重启）
#
# 修复：升级到修复版内核并重启。
# 不能马上重启时，可以先用漏洞公告给出的两种临时缓解之一：
#   关闭 SYN cookie   挡住已公开的触发路径，SYN flood 防护会变弱；按网络命名空间生效
#   单接收队列        网卡只留 1 个接收队列并关掉 RPS / RFS，竞态无从发生；流量大的机器会损失吞吐
#
# 修复版本来源：
#   https://www.cve.org/CVERecord?id=CVE-2026-99288
#   https://security-tracker.debian.org/tracker/CVE-2026-99288（DSA-6628-1、DLA-4906-1）
#   https://github.com/V4bel/NoisyTCP

set -uo pipefail
export DEBIAN_FRONTEND=noninteractive

CVE="CVE-2026-99288"
# 修复补丁的标题。Debian 内核的 changelog 里会写 CVE 编号或这个标题
FIX_SUBJECT="reject unhashed sockets during established lookups"
STATE_DIR="/etc/linux-tools"
SYSCTL_FILE="/etc/sysctl.d/99-linux-tools-cve-2026-99288.conf"
RXQ_STATE="$STATE_DIR/cve-2026-99288-rxq.state"
RXQ_SCRIPT="$STATE_DIR/cve-2026-99288-rxq.sh"
UNIT_NAME="lt-cve-2026-99288-rxq.service"
UNIT_FILE="/etc/systemd/system/$UNIT_NAME"

# 上游各稳定分支的修复版本（补丁号）；7.4 起主线已包含修复。表里没有的分支（5.10 ~ 6.6、7.2 等）上游还没有修复版
declare -A UPSTREAM_FIX=([6.12]=117 [6.18]=63 [7.3]=4)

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

usage() {
    cat <<EOF
用法: sudo bash ${0##*/} [选项]

  （不带参数）   打开交互式菜单
  --check        只检测。返回码 0 不受影响，1 受影响，2 已装修复版，确认启动项后切换，3 无法判断
  --fix          不提问，升级内核（不会自动重启）
  -h, --help     显示本帮助
EOF
}

# --fix 模式不提问，取默认值（ask_yn 会读这个变量）
ASSUME_YES=0

# 新装的 VPS 上 unattended-upgrades 经常持有 dpkg 锁，最多等 120 秒
apt_get() { apt-get -o DPkg::Lock::Timeout=120 "$@"; }

# -----------------------------------------------------------------------------
# 版本判断
# -----------------------------------------------------------------------------
# upstream_status <上游版本，如 6.12.50>：fixed / affected / nofix / unaffected / unknown
upstream_status() {
    local maj min pat fix
    [[ $1 =~ ^([0-9]+)\.([0-9]+)(\.([0-9]+))? ]] || { echo unknown; return; }
    maj=$((10#${BASH_REMATCH[1]})); min=$((10#${BASH_REMATCH[2]})); pat=$((10#${BASH_REMATCH[4]:-0}))
    if (( maj < 4 || (maj == 4 && min < 4) )); then echo unaffected; return; fi
    if (( maj > 7 || (maj == 7 && min >= 4) )); then echo fixed; return; fi
    fix=${UPSTREAM_FIX[$maj.$min]:-}
    [[ -n $fix ]] || { echo nofix; return; }
    if (( pat >= fix )); then echo fixed; else echo affected; fi
}

# debian_status <Debian 内核包版本，如 6.1.176-1>：按 Debian 安全公告的修复版本判断
debian_status() {
    local v=$1 fix=''
    case $v in
        6.1.*)                     fix=6.1.192-1 ;;    # Debian 自己移植的补丁，上游 6.1 分支还没有
        6.12.*~deb12*|6.12.*~bpo*) ;;                  # bookworm 的 linux-6.12、backports 没有单独公告，按上游版本判断
        6.12.*)                    fix=6.12.117-1 ;;
        7.3.*)                     fix=7.3.4-1 ;;
    esac
    if [[ -n $fix ]]; then
        if dpkg --compare-versions "$v" ge "$fix"; then echo fixed; else echo affected; fi
        return
    fi
    upstream_status "$v"
}

# changelog_fixed <包名>：包的 changelog 里写了这个修复就返回 0。
# 只用来确认「已修复」：没写不代表没修，还要按版本号判断
changelog_fixed() {
    local f
    for f in "/usr/share/doc/$1/changelog.gz" "/usr/share/doc/$1/changelog.Debian.gz"; do
        [[ -r $f ]] || continue
        zgrep -qF -e "$CVE" -e "$FIX_SUBJECT" "$f" 2>/dev/null && return 0
    done
    return 1
}

# pkg_status <包名> <版本>：已安装的内核包
pkg_status() {
    local name=$1 ver=$2
    changelog_fixed "$name" && { echo fixed; return; }
    # Ubuntu 会把补丁移植到旧版本号上，不能按版本号判断
    [[ $OS_ID == ubuntu ]] && { echo unknown; return; }
    if [[ $name != *xanmod* && $ver =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?-[0-9] ]]; then
        debian_status "$ver"
    else
        # XanMod、自编译内核：包名里带的就是上游版本号
        upstream_status "${name#linux-image-}"
    fi
}

# status_badge <结论> [最大宽度]：彩色结论放进 BADGE
status_badge() {
    case $1 in
        fixed)
            if [[ $ARCH == x86_64 || $ARCH == i?86 ]]; then
                badge "on|已修复" "${2:-}"
            else
                badge "warn|额外补丁待确认" "${2:-}"
            fi ;;
        unaffected) badge "on|不受影响" "${2:-}" ;;
        affected)   badge "danger|受影响" "${2:-}" ;;
        nofix)      badge "danger|受影响（上游这个分支还没有修复版，需要 6.12 / 6.18 / 7.3 及以上）" "${2:-}" ;;
        *)          badge "warn|无法判断" "${2:-}" ;;
    esac
}

# -----------------------------------------------------------------------------
# 环境信息
# -----------------------------------------------------------------------------
detect_env() {
    OS_ID=''; OS_CODENAME=''
    if [[ -r /etc/os-release ]]; then
        IFS='|' read -r OS_ID OS_CODENAME < <(
            # shellcheck disable=SC1091
            . /etc/os-release
            printf '%s|%s\n' "${ID:-}" "${VERSION_CODENAME:-}"
        )
    fi
    CONTAINER=$(systemd-detect-virt --container 2>/dev/null) || CONTAINER=''
    [[ -z $CONTAINER && -f /proc/user_beancounters ]] && CONTAINER=openvz
    KREL=$(uname -r)
    ARCH=$(uname -m)
}

# 正在运行的内核：RUN_VER 是用来判断的版本号，RUN_STATUS 是结论，RUN_BY_LOG=1 表示由 changelog 确认
eval_running() {
    RUN_VER=''
    RUN_STATUS=unknown
    RUN_BY_LOG=0
    local pkg
    if [[ $OS_ID == ubuntu ]]; then
        return      # Ubuntu 会把补丁移植到旧版本号上，不能按上游版本判断
    fi
    if [[ $(uname -v) =~ Debian\ ([0-9][^[:space:]]*) ]]; then
        RUN_VER=${BASH_REMATCH[1]}
        # 同一 ABI 可对应多个构建，只有包版本与运行构建完全匹配才采信日志。
        if [[ -z $CONTAINER && $OS_ID == debian ]] &&
           pkg=$(dpkg-query -W -f='${Status}\t${Version}' "linux-image-$KREL" 2>/dev/null) &&
           [[ $pkg == *' ok installed'$'\t'"$RUN_VER" ]] && changelog_fixed "linux-image-$KREL"; then
            RUN_STATUS=fixed; RUN_BY_LOG=1
        else
            RUN_STATUS=$(debian_status "$RUN_VER")
        fi
    elif [[ $KREL =~ ^[0-9]+\.[0-9]+\.0-[0-9]+- ]]; then
        return      # Debian 风格的 ABI 名（6.1.0-41-amd64）看不出真实版本
    else
        RUN_VER=$KREL
        RUN_STATUS=$(upstream_status "$RUN_VER")
    fi
}

# 已安装的内核包：KPKGS 里每项是 "包名<TAB>版本<TAB>结论"；FIXED_INSTALLED=1 表示装了修复版
eval_installed() {
    local name ver st
    KPKGS=()
    FIXED_INSTALLED=0
    [[ -z $CONTAINER ]] || return 0  # 容器的软件包不能说明宿主机装了什么
    while IFS=$'\t' read -r name ver; do
        [[ -n $name ]] || continue
        st=$(pkg_status "$name" "$ver")
        KPKGS+=("$name"$'\t'"$ver"$'\t'"$st")
        [[ $st == fixed ]] && FIXED_INSTALLED=1
    done < <(dpkg-query -W -f='${db:Status-Abbrev}\t${Package}\t${Version}\n' 'linux-image-[0-9]*' 2>/dev/null |
             awk -F'\t' '$1 ~ /^ii/ && $2 !~ /-dbg$/ { print $2 "\t" $3 }')
}

# 真实网卡（含虚拟机的 virtio 等），跳过 lo、网桥、veth、隧道这些没有底层设备的接口
nic_list() {
    local d
    for d in /sys/class/net/*; do
        [[ -e $d/device ]] && printf '%s\n' "${d##*/}"
    done
}

# rx_count <网卡>：当前的接收队列数放进 RXN；rps_on <网卡>：有队列开启了 RPS 时返回 0
rx_count() {
    local q
    RXN=0
    for q in /sys/class/net/"$1"/queues/rx-*; do
        [[ -d $q ]] && (( RXN++ ))
    done
    return 0
}
rps_on() {
    local f
    for f in /sys/class/net/"$1"/queues/rx-*/rps_cpus; do
        [[ -r $f && $(<"$f") == *[1-9a-fA-F]* ]] && return 0
    done
    return 1
}

# 触发条件：要有两个 CPU 同时处理收包。EXPOSE 是 yes / no / unknown，EXPOSE_WHY 是原因
eval_exposure() {
    local nic hits=() nics=() s
    EXPOSE=unknown; EXPOSE_WHY=''
    if (( $(nproc 2>/dev/null || echo 1) < 2 )); then
        EXPOSE=no; EXPOSE_WHY="只有 1 个 CPU"
        return
    fi
    while read -r nic; do [[ -n $nic ]] && nics+=("$nic"); done < <(nic_list)
    if (( ! ${#nics[@]} )); then
        EXPOSE_WHY="看不到底层网卡（容器、OpenVZ 里无法判断，要在宿主机上看）"
        return
    fi
    for nic in "${nics[@]}"; do
        rx_count "$nic"
        if (( RXN > 1 )); then hits+=("$nic $RXN 个接收队列")
        elif rps_on "$nic"; then hits+=("$nic 开启了 RPS")
        fi
    done
    if (( ${#hits[@]} )); then
        printf -v s '%s、' "${hits[@]}"
        EXPOSE=yes; EXPOSE_WHY=${s%、}
    else
        EXPOSE=no; EXPOSE_WHY="网卡都是单接收队列，没开 RPS"
    fi
}

syncookies_value() { cat /proc/sys/net/ipv4/tcp_syncookies 2>/dev/null; }

# -----------------------------------------------------------------------------
# 检测
# -----------------------------------------------------------------------------
# check_state：检测一遍，结果放进
#   CHECK_ROWS  状态行（运行内核、结论、触发条件、临时缓解等）
#   CHECK_LEVEL / CHECK_MSG  最后的结论，级别是 on / warn / danger
#   CHECK_RC    --check 的返回码 0/1/2/3
check_state() {
    local sc note=''
    eval_running
    eval_installed
    eval_exposure
    CHECK_ROWS=()
    KV_W=10
    term_size

    kv 运行内核 "$KREL${RUN_VER:+$DIM（版本 $RUN_VER）$NC}"; CHECK_ROWS+=("$KV")
    (( RUN_BY_LOG )) && note="$DIM（内核 changelog 里有这个修复）$NC"
    status_badge "$RUN_STATUS" $(( UI_W - 13 ))
    kv 检测结论 "$BADGE$note"; CHECK_ROWS+=("$KV")
    if [[ -n $CONTAINER ]]; then
        kv 环境 "$YELLOW容器（$CONTAINER）$NC ${DIM}共用宿主机内核，修复要在宿主机上做$NC"; CHECK_ROWS+=("$KV")
    fi
    case $EXPOSE in
        yes) badge "danger|满足：$EXPOSE_WHY" ;;
        no)  badge "on|不满足：$EXPOSE_WHY" ;;
        *)   badge "warn|$EXPOSE_WHY" ;;
    esac
    kv 触发条件 "$BADGE"; CHECK_ROWS+=("$KV")
    sc=$(syncookies_value)
    if [[ $sc == 0 ]]; then
        if [[ -f $SYSCTL_FILE ]]; then badge "on|已关闭（临时缓解）"; else badge "on|已关闭"; fi
    else
        badge "off|开启（${sc:-?}，系统默认）"
    fi
    kv "SYN cookie" "$BADGE"; CHECK_ROWS+=("$KV")
    if [[ -f $RXQ_STATE ]]; then
        badge "info|有恢复记录，当前效果见触发条件"
        kv 单接收队列 "$BADGE"; CHECK_ROWS+=("$KV")
    fi
    if [[ $ARCH != x86_64 && $ARCH != i?86 && $RUN_STATUS != unaffected ]]; then
        badge "warn|$ARCH 需另行确认额外补丁 5b5d8f351dd9"
        kv 架构 "$BADGE"; CHECK_ROWS+=("$KV")
        if [[ $RUN_STATUS == fixed ]]; then
            CHECK_LEVEL=warn; CHECK_RC=3
            CHECK_MSG="已检测到主补丁，但无法确认 $ARCH 的额外补丁 5b5d8f351dd9，请核对发行版公告。"
            return
        fi
    fi

    case $RUN_STATUS in
        fixed|unaffected)
            CHECK_LEVEL=on; CHECK_RC=0
            CHECK_MSG="当前运行的内核不受 $CVE 影响。" ;;
        affected|nofix)
            if (( FIXED_INSTALLED )) && [[ $ARCH == x86_64 || $ARCH == i?86 ]]; then
                CHECK_LEVEL=warn; CHECK_RC=2
                CHECK_MSG="当前运行的内核仍受影响。已安装修复版内核，请确认启动项后重启切换，再复查运行版本。"
            elif [[ $EXPOSE == no ]]; then
                CHECK_LEVEL=warn; CHECK_RC=1
                CHECK_MSG="当前内核受 $CVE 影响，但本机现在不满足触发条件。网卡设置可能变化，仍建议升级内核并重启。"
            else
                CHECK_LEVEL=danger; CHECK_RC=1
                CHECK_MSG="当前内核受 $CVE 影响，请升级内核并重启；暂时不能重启可以先用临时缓解。"
            fi ;;
        *)
            CHECK_LEVEL=warn; CHECK_RC=3
            if [[ $OS_ID == ubuntu ]]; then
                CHECK_MSG="Ubuntu 会把补丁移植到旧版本号上，无法按版本号判断。请查看 https://ubuntu.com/security/$CVE ，或执行 pro fix $CVE。"
            else
                CHECK_MSG="无法从内核版本号判断（uname -v：$(uname -v)）。"
            fi ;;
    esac
}

# show_check：打印完整的检测结果，并按 --check 的约定返回 0/1/2/3
show_check() {
    local row name ver st mark c
    check_state
    title_line "$CVE 检测"
    term_size; hr "$UI_W"
    printf '%s\n%s\n' "$TITLE" "$HR"
    info " ${DIM}NoisyTCP $G_DOT Linux 内核 TCP 查找竞态 $G_DOT 远程未认证可让整台主机宕机$NC"
    printf '\n'
    printf '%s\n' "${CHECK_ROWS[@]}"

    if (( ${#KPKGS[@]} )); then
        section "已安装的内核"
        for row in "${KPKGS[@]}"; do
            IFS=$'\t' read -r name ver st <<<"$row"
            mark=' '
            [[ $name == "linux-image-$KREL" || $name == "linux-image-$KREL-unsigned" ]] && mark="$CYAN$G_SEL$NC"
            status_badge "$st" 30
            printf ' %s %-36s %-22s %s\n' "$mark" "$name" "$ver" "$BADGE"
        done
        info "   ${DIM}$G_SEL 包名与 uname -r 匹配，不能据此确认运行构建$NC"
    fi

    hr "$UI_W"
    printf '\n%s\n' "$HR"
    case $CHECK_LEVEL in
        on)     c=$GREEN; mark=$G_OK ;;
        danger) c=$RED;   mark=$G_ERR ;;
        *)      c=$YELLOW; mark=$G_WARN ;;
    esac
    printf ' %s%s %s%s\n' "$c$BOLD" "$mark" "$CHECK_MSG" "$NC"
    return "$CHECK_RC"
}

# -----------------------------------------------------------------------------
# 升级内核
# -----------------------------------------------------------------------------
# 已安装的内核元包（linux-image-amd64、linux-image-cloud-amd64、linux-xanmod-lts-x64v3 等）
# >>> lib/kernel.sh >>>
# 两个内核维护入口共用的软件包检测及系统配置恢复。
kernel_metas() {
    dpkg-query -W -f='${db:Status-Abbrev}\t${Package}\n' 'linux-image-*' 'linux-xanmod*' 2>/dev/null |
        awk -F'\t' '$1 ~ /^ii/ && $2 !~ /^linux-image-[0-9]/ && $2 !~ /-dbg$/ { print $2 }'
}

has_security_source() {
    grep -rqsE 'security\.debian\.org|debian-security' /etc/apt/sources.list /etc/apt/sources.list.d/
}

save_config() {
    local tmp
    tmp=$(mktemp "$1.tmp.XXXXXXXX") || return 1
    if ! cat > "$tmp" || ! chmod "$2" "$tmp" || ! mv -fT -- "$tmp" "$1"; then
        rm -f -- "$tmp"
        warn "保存 $1 失败。"
        return 1
    fi
}

remove_unit() {
    local saved
    saved=$(mktemp "$UNIT_FILE.restore.XXXXXXXX") || return 1
    mv -fT -- "$UNIT_FILE" "$saved" || { rm -f -- "$saved"; return 1; }
    if ! systemctl daemon-reload; then
        warn "systemd 重载失败，请检查 $UNIT_NAME 后重试。"
        mv -fT -- "$saved" "$UNIT_FILE" || warn "请从 $saved 手动还原 $UNIT_FILE。"
        return 1
    fi
    rm -f -- "$saved"
}

# <<< lib/kernel.sh <<<

fix_kernel() {
    local metas=() m meta arch row
    if [[ -n $CONTAINER ]]; then
        warn "当前在容器（$CONTAINER）里，容器用的是宿主机内核，请在宿主机上升级内核。"
        return 1
    fi
    if [[ $OS_ID == ubuntu ]]; then
        info " Ubuntu 请执行：apt update && apt full-upgrade，然后重启。"
        return 1
    fi

    while read -r m; do [[ -n $m ]] && metas+=("$m"); done < <(kernel_metas)

    step "更新软件包列表 ..."
    apt_get -o APT::Update::Error-Mode=any update -qq || { warn "apt update 失败，请检查网络和软件源"; return 1; }

    if (( ${#metas[@]} )); then
        step "升级内核元包：${metas[*]}"
        apt_get install -y --only-upgrade "${metas[@]}" || { warn "升级内核失败"; return 1; }
    else
        arch=$(dpkg --print-architecture)
        meta="linux-image-$arch"
        [[ $KREL == *-cloud-* ]] && meta="linux-image-cloud-$arch"
        warn "没有安装内核元包，内核不会随 apt upgrade 自动更新。"
        ask_yn "安装 $meta（以后内核会跟着系统更新）吗？" y || { LT_LOG_RESULT=cancelled; return 1; }
        apt_get install -y "$meta" || { warn "安装 $meta 失败"; return 1; }
    fi

    eval_running
    eval_installed
    if [[ $RUN_STATUS == fixed || $RUN_STATUS == unaffected ]]; then
        if [[ $RUN_STATUS == fixed && $ARCH != x86_64 && $ARCH != i?86 ]]; then
            warn "当前运行的内核已含主补丁，仍需确认 $ARCH 的额外补丁 5b5d8f351dd9。"
        else
            ok "当前运行的内核已经不受影响。"
        fi
        return 0
    fi
    if (( FIXED_INSTALLED )); then
        if [[ $ARCH != x86_64 && $ARCH != i?86 ]]; then
            warn "已安装含主补丁的内核，请确认额外补丁 5b5d8f351dd9 和启动项后再切换。"
        else
            ok "修复版内核已安装，请确认启动项后重启切换并复查。"
        fi
        if ask_yn "现在重启吗？" n; then
            step "系统将在 5 秒后重启 ..."
            sleep 5
            systemctl reboot || { warn "重启请求失败，请手动检查。"; return 1; }
        fi
        return 0
    fi

    warn "软件源里还没有修复版内核。"
    if [[ $OS_ID == debian ]] && ! has_security_source; then
        warn "没有配置 Debian 安全更新源，修复版内核只在安全源里。在 /etc/apt/sources.list 里加上这一行后重试："
        info "   deb http://security.debian.org/debian-security ${OS_CODENAME:-<代号>}-security main"
    fi
    for row in "${KPKGS[@]}"; do
        if [[ $row == *~bpo* ]]; then
            info " 你装的是 backports 内核，backports 目前没有修复版。可以改用安全源里的内核（Debian 12 是 6.1.192-1 及以上，Debian 13 是 6.12.117-1 及以上）。"
            break
        fi
    done
    if [[ $KREL == *xanmod* ]]; then
        info " XanMod：请换到带修复的分支，或等 XanMod 发布修复版（需要上游 6.12.117 / 6.18.63 / 7.3.4 及以上）。"
    fi
    info " 在此之前可以先用临时缓解（菜单 3 或 4）。"
    return 1
}

# -----------------------------------------------------------------------------
# 临时缓解一：关闭 SYN cookie
# -----------------------------------------------------------------------------
# 本机之外的网络命名空间（Docker、LXC 容器等）各取一个进程号，放进 NS_PIDS
other_netns() {
    local host pid
    NS_PIDS=()
    command -v lsns >/dev/null 2>&1 || return 0
    host=$(readlink /proc/1/ns/net)
    while read -r pid; do
        [[ $pid =~ ^[0-9]+$ ]] || continue
        [[ $(readlink "/proc/$pid/ns/net" 2>/dev/null) != "$host" ]] && NS_PIDS+=("$pid")
    done < <(lsns -t net -n -o PID 2>/dev/null)
}

apply_syncookies() {
    local orig f others=() pid n=0
    warn "关闭后，遇到 SYN flood 时内核不再用 SYN cookie 兜底，半连接队列满了就直接丢弃新连接。"
    info "   ${DIM}它只挡住已公开的触发路径（用 SYN cookie 重建 request socket），漏洞本身还在。$NC"
    printf '\n'
    ask_yn "关闭 SYN cookie（net.ipv4.tcp_syncookies = 0）吗？" y || { LT_LOG_RESULT=cancelled; return 1; }

    # 原值记在文件里，移除时恢复；重复应用时沿用第一次记下的
    if [[ -e $SYSCTL_FILE ]]; then
        orig=$(sed -n 's/^# 原值: *//p' "$SYSCTL_FILE") || return 1
    else
        orig=$(syncookies_value) || return 1
    fi
    [[ $orig =~ ^[012]$ ]] || { warn "无法确认 tcp_syncookies 原值，已取消。"; return 1; }
    save_config "$SYSCTL_FILE" 644 <<EOF || return 1
# 由 Linux-tools cve-2026-99288.sh 生成：$CVE 临时缓解，升级内核并重启后可以在菜单里移除
# 原值: $orig
net.ipv4.tcp_syncookies = 0
EOF
    if ! sysctl -q -w net.ipv4.tcp_syncookies=0; then
        warn "运行时设置失败，$SYSCTL_FILE 已保存，重启可能生效，可通过移除操作恢复。"
        return 1
    fi
    ok "已关闭 SYN cookie，并保存到 $SYSCTL_FILE。"

    for f in /etc/sysctl.conf /etc/sysctl.d/*.conf /run/sysctl.d/*.conf /usr/lib/sysctl.d/*.conf; do
        [[ -f $f && $f != "$SYSCTL_FILE" ]] || continue
        grep -qE '^[[:space:]]*net\.ipv4\.tcp_syncookies[[:space:]]*=[[:space:]]*[1-9]' "$f" && others+=("$f")
    done
    if (( ${#others[@]} )); then
        warn "这些文件也设置了 tcp_syncookies，开机时可能把它改回去，请检查：${others[*]}"
    fi

    other_netns
    if (( ${#NS_PIDS[@]} )); then
        printf '\n'
        warn "这个设置按网络命名空间生效。本机还有 ${#NS_PIDS[@]} 个其他网络命名空间（Docker、LXC 容器等），它们仍然开着。"
        if command -v nsenter >/dev/null 2>&1 && ask_yn "现在把它们也设为 0 吗？（容器重启后会恢复）" y; then
            for pid in "${NS_PIDS[@]}"; do
                nsenter -t "$pid" -n sysctl -q -w net.ipv4.tcp_syncookies=0 2>/dev/null && n=$(( n + 1 ))
            done
            ok "已设置 $n / ${#NS_PIDS[@]} 个命名空间。"
        fi
        info "   ${DIM}要一直生效，请写进容器配置，例如 docker run --sysctl net.ipv4.tcp_syncookies=0。$NC"
    fi
    info "   ${DIM}临时缓解只是挡住远程触发的条件，彻底修复仍需升级内核并重启。$NC"
}

remove_syncookies() {
    local orig
    if ! orig=$(sed -n 's/^# 原值: *//p' "$SYSCTL_FILE") || [[ ! $orig =~ ^[012]$ ]]; then
        warn "无法确认 tcp_syncookies 原值，保留 $SYSCTL_FILE。"
        return 1
    fi
    if ! sysctl -q -w net.ipv4.tcp_syncookies="$orig" || ! rm -f -- "$SYSCTL_FILE"; then
        warn "恢复未完成，请检查 $SYSCTL_FILE 后重试。"
        return 1
    fi
    ok "已恢复 net.ipv4.tcp_syncookies = $orig，并删除 $SYSCTL_FILE"
    info "   ${DIM}容器里改过的值不会自动恢复，重启容器即可。$NC"
}

# -----------------------------------------------------------------------------
# 临时缓解二：单接收队列，关闭 RPS / RFS
# -----------------------------------------------------------------------------
# channels <网卡>：ethtool -l 里当前的 RX、Combined 放进 CH_RX、CH_COMBINED（不支持或 n/a 时为空）
channels() {
    local out
    CH_RX=''; CH_COMBINED=''
    out=$(ethtool -l "$1" 2>/dev/null) || return 1
    read -r CH_RX CH_COMBINED < <(awk '
        /^Current hardware settings/ { cur = 1 }
        cur && /^RX:/       { rx = $2 }
        cur && /^Combined:/ { co = $2 }
        END { print (rx ~ /^[0-9]+$/ ? rx : "-"), (co ~ /^[0-9]+$/ ? co : "-") }' <<<"$out")
    [[ $CH_RX == - ]] && CH_RX=''
    [[ $CH_COMBINED == - ]] && CH_COMBINED=''
    return 0
}

apply_rxq() {
    local nic q v ethtool_bin state=() plan=() script
    if [[ -n $CONTAINER ]]; then
        warn "当前在容器（$CONTAINER）里，网卡队列要在宿主机上改。"
        return 1
    fi
    if [[ -f $RXQ_STATE ]]; then
        step "已经应用过，重新执行一次 ..."
        run_rxq
        return
    fi
    if ! command -v ethtool >/dev/null 2>&1; then
        ask_yn "修改接收队列需要 ethtool，现在安装吗？" y || { LT_LOG_RESULT=cancelled; return 1; }
        { apt_get -o APT::Update::Error-Mode=any update -qq && apt_get install -y ethtool; } || { warn "安装 ethtool 失败"; return 1; }
    fi
    ethtool_bin=$(command -v ethtool)

    # 记下原始设置（移除时恢复），同时生成要执行的命令
    script="#!/bin/sh
set -e
# 由 Linux-tools cve-2026-99288.sh 生成：$CVE 临时缓解。网卡只留 1 个接收队列并关闭 RPS / RFS，
# 让收包只在一个 CPU 上处理。升级到修复版内核并重启后，可以在菜单里移除（会恢复原来的设置）。
"
    while read -r nic; do
        [[ -n $nic ]] || continue
        [[ $nic =~ ^[[:alnum:]_.:-]+$ ]] || { warn "无法安全保存网卡名 $nic"; return 1; }
        rx_count "$nic"
        if (( RXN > 1 )); then
            channels "$nic"
            if [[ $CH_COMBINED =~ ^[0-9]+$ ]] && (( CH_COMBINED > 1 )); then
                state+=("ch $nic combined $CH_COMBINED"); plan+=("$nic：$CH_COMBINED 个 combined 队列 $G_ARROW 1")
                script+="$ethtool_bin -L $nic combined 1"$'\n'
            elif [[ $CH_RX =~ ^[0-9]+$ ]] && (( CH_RX > 1 )); then
                state+=("ch $nic rx $CH_RX"); plan+=("$nic：$CH_RX 个 RX 队列 $G_ARROW 1")
                script+="$ethtool_bin -L $nic rx 1"$'\n'
            else
                warn "$nic 有 $RXN 个接收队列，但驱动不支持用 ethtool 修改，跳过。"
            fi
        fi
        for q in /sys/class/net/"$nic"/queues/rx-*; do
            [[ -d $q ]] || continue
            v=$(<"$q/rps_cpus") || return 1
            [[ $v =~ ^[[:xdigit:],]+$ ]] || return 1
            [[ $v == *[1-9a-fA-F]* ]] && state+=("rps $nic ${q##*/} $v") && plan+=("$nic ${q##*/}：关闭 RPS")
            v=$(cat "$q/rps_flow_cnt") || return 1
            [[ $v =~ ^[0-9]+$ ]] || return 1
            [[ -n $v && $v != 0 ]] && state+=("flow $nic ${q##*/} $v") && plan+=("$nic ${q##*/}：关闭 RFS")
        done
        script+="for f in /sys/class/net/$nic/queues/rx-*/rps_cpus; do echo 0 > \"\$f\"; done"$'\n'
        script+="for f in /sys/class/net/$nic/queues/rx-*/rps_flow_cnt; do echo 0 > \"\$f\"; done"$'\n'
    done < <(nic_list)
    v=$(cat /proc/sys/net/core/rps_sock_flow_entries) || return 1
    [[ $v =~ ^[0-9]+$ ]] || return 1
    if [[ -n $v && $v != 0 ]]; then
        state+=("sock - - $v"); plan+=("关闭 RFS（rps_sock_flow_entries $v $G_ARROW 0）")
    fi
    script+="echo 0 > /proc/sys/net/core/rps_sock_flow_entries"$'\n'

    if (( ! ${#plan[@]} )); then
        LT_LOG_RESULT=skipped
        info " 没有可执行的队列调整，已跳过。"
        return 0
    fi
    info " 将要修改："
    for v in "${plan[@]}"; do info "   $G_DOT $v"; done
    printf '\n'
    warn "修改队列数时，部分网卡驱动会重置网卡，SSH 可能断开几秒。物理机请先确认有控制台可用。"
    warn "所有收包都由一个 CPU 处理，流量大的机器会损失吞吐。"
    ask_yn "继续吗？" n || { LT_LOG_RESULT=cancelled; return 1; }

    install -d -m 755 "$STATE_DIR" || return 1
    save_config "$RXQ_SCRIPT" 755 <<<"$script" || return 1
    printf '%s\n' "${state[@]}" | save_config "$RXQ_STATE" 600 || return 1
    run_rxq
}

run_rxq() {
    if [[ ! -s $RXQ_STATE || ! -s $RXQ_SCRIPT ]] || ! /bin/sh -e "$RXQ_SCRIPT"; then
        warn "队列设置未完成，请检查 $RXQ_STATE 和 $RXQ_SCRIPT。"
        return 1
    fi

    # 开机重新应用：ethtool 和 /sys 里的设置重启后都会丢
    save_config "$UNIT_FILE" 644 <<EOF || return 1
[Unit]
Description=Linux-tools: $CVE mitigation (single RX queue, RPS/RFS off)
After=network.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/bin/sh -e $RXQ_SCRIPT

[Install]
WantedBy=multi-user.target
EOF
    if ! systemctl daemon-reload || ! systemctl enable "$UNIT_NAME"; then
        warn "无法确认 $UNIT_NAME 开机启用，保留恢复记录，可重新应用。"
        return 1
    fi
    eval_exposure
    if [[ $EXPOSE == no ]]; then
        ok "队列设置已执行，已启用开机服务 $UNIT_NAME。"
    else
        warn "无法确认队列缓解生效：$EXPOSE_WHY"
        return 1
    fi
    info "   ${DIM}临时缓解只是挡住远程触发的条件，彻底修复仍需升级内核并重启。$NC"
}

remove_rxq() {
    local kind nic q v records
    records=$(cat "$RXQ_STATE") && [[ -n $records ]] || { warn "无法读取队列恢复记录。"; return 1; }
    # 按保存顺序先恢复网卡队列数，再写回该网卡各队列的设置。
    while read -r kind nic q v; do
        [[ $nic =~ ^[[:alnum:]_.:-]+$ && $nic != . && $nic != .. ]] || return 1
        case $kind in
            ch)   [[ $q =~ ^(rx|combined)$ && $v =~ ^[1-9][0-9]*$ ]] && ethtool -L "$nic" "$q" "$v" ;;
            rps)  [[ $q =~ ^rx-[0-9]+$ && $v =~ ^[[:xdigit:],]+$ ]] && echo "$v" > "/sys/class/net/$nic/queues/$q/rps_cpus" ;;
            flow) [[ $q =~ ^rx-[0-9]+$ && $v =~ ^[0-9]+$ ]] && echo "$v" > "/sys/class/net/$nic/queues/$q/rps_flow_cnt" ;;
            sock) [[ $nic == - && $q == - && $v =~ ^[0-9]+$ ]] && echo "$v" > /proc/sys/net/core/rps_sock_flow_entries ;;
            *) false ;;
        esac || { warn "恢复 $kind $nic $q 失败，保留 $RXQ_STATE。"; return 1; }
    done <<<"$records"
    if [[ -f $UNIT_FILE ]]; then
        systemctl disable "$UNIT_NAME" || return 1
        remove_unit || return 1
    fi
    rm -f -- "$RXQ_SCRIPT" && rm -f -- "$RXQ_STATE" || return 1
    rmdir --ignore-fail-on-non-empty "$STATE_DIR" 2>/dev/null
    ok "已恢复原来的接收队列和 RPS / RFS 设置。"
}

remove_mitigation() {
    local restored=0 declined=0
    if [[ -f $SYSCTL_FILE ]]; then
        if ask_yn "恢复 SYN cookie 吗？" y; then
            remove_syncookies || return 1
            restored=1
        else
            declined=1
        fi
    fi
    if [[ -f $RXQ_STATE ]]; then
        if ask_yn "恢复原来的接收队列和 RPS / RFS 设置吗？" y; then
            remove_rxq || return 1
            restored=1
        else
            declined=1
        fi
    fi
    # 先处理实际失败，再区分没有记录、全部拒绝和仅恢复部分设置。
    if (( ! restored && ! declined )); then
        LT_LOG_RESULT=skipped
        info " 没有应用过临时缓解。"
    elif (( ! restored )); then
        LT_LOG_RESULT=cancelled
        info " 已取消恢复，保留所有设置。"
    elif (( declined )); then
        LT_LOG_RESULT=partial
        info " 只恢复了确认的设置，其余记录保留。"
    fi
    return 0
}

# -----------------------------------------------------------------------------
# 菜单
# -----------------------------------------------------------------------------
menu() {
    local last='' c mark crumb="内核漏洞 $CVE"
    while true; do
        menu_reset
        check_state
        MENU_HEADER=("${CHECK_ROWS[@]}")
        case $CHECK_LEVEL in
            on)     c=$GREEN; mark=$G_OK ;;
            danger) c=$RED;   mark=$G_ERR ;;
            *)      c=$YELLOW; mark=$G_WARN ;;
        esac
        fit "$CHECK_MSG" $(( UI_W - 4 ))
        MENU_HEADER+=(" $c$mark $FIT$NC")
        # 默认选中最该做的一项
        if [[ -z $last ]]; then
            case $CHECK_RC in 1) last=2 ;; *) last=1 ;; esac
        fi

        menu_item 1 "检测详情" "info|逐个内核" "查看每个已安装内核的检测结果。" "检测详情" "逐个查看内核结果"
        case $CHECK_RC in
            0) menu_item 2 "升级内核修复" "off|不受影响" "当前运行的内核不受此漏洞影响。" "升级内核修复" "当前内核不受影响" ;;
            2) menu_item 2 "升级内核修复" "warn|待重启" "当前内核仍受影响。已安装修复版，请确认启动项后重启切换。" "升级内核修复" "确认启动项后重启" ;;
            3) menu_item 2 "升级内核修复" "warn|尚未判定" "无法判断是否受影响，请先核实运行内核和补丁。" "升级内核修复" "先核实内核和补丁" ;;
            *) menu_item 2 "升级内核修复" "danger|需重启" "需重启才能切换到修复版。升级内核元包后请确认启动项。" "升级内核修复" "升级后需重启切换" ;;
        esac
        if [[ $(syncookies_value) == 0 ]]; then
            menu_item 3 "关闭 SYN cookie" "on|已关闭" "SYN flood 防护减弱。此临时缓解可阻断已公开的触发路径。" "关闭 SYN cookie" "SYN flood 防护减弱"
        else
            menu_item 3 "关闭 SYN cookie" "info|防护减弱" "SYN flood 防护会减弱。此临时缓解可阻断已公开的触发路径。" "关闭 SYN cookie" "SYN flood 防护减弱"
        fi
        if [[ -f $RXQ_STATE ]]; then
            menu_item 4 "单接收队列" "info|有恢复记录" "大流量时吞吐量会下降。已有恢复记录，可重新应用临时缓解。" "单接收队列" "大流量时吞吐量下降"
        elif [[ $EXPOSE == no ]]; then
            menu_item 4 "单接收队列" "off|无需应用" "当前无需此项临时缓解。$EXPOSE_WHY" "单接收队列" "当前无需应用"
        else
            menu_item 4 "单接收队列" "info|吞吐量下降" "大流量时吞吐量会下降。临时改用单接收队列可避免此竞态。" "单接收队列" "大流量时吞吐量下降"
        fi
        if [[ -f $SYSCTL_FILE || -f $RXQ_STATE ]]; then
            menu_item 5 "移除临时缓解" "warn|谨慎操作" "内核尚未修复时不建议移除，请先确认运行版本。" "移除临时缓解" "未修复时勿移除"
        else
            menu_item 5 "移除临时缓解" "off|无记录" "未发现本脚本的临时缓解记录。" "移除临时缓解" "无缓解记录"
        fi
        menu_blank
        menu_item 0 "$BACK_LABEL"
        menu_run "$crumb" 0 "$last"
        last=$MENU_CHOICE
        case $MENU_CHOICE in
            1) clear_screen; show_check ;;
            2) page "$crumb $G_ARROW 升级内核"; lt_run cve99288.upgrade fix_kernel ;;
            3) page "$crumb $G_ARROW 关闭 SYN cookie"; lt_run cve99288.syncookies apply_syncookies ;;
            4) page "$crumb $G_ARROW 单接收队列"; lt_run cve99288.rxq apply_rxq ;;
            5) page "$crumb $G_ARROW 移除临时缓解"; lt_run cve99288.restore remove_mitigation ;;
            *) clear_screen; return 0 ;;
        esac
        pause
    done
}

main() {
    local action=''
    (( $# <= 1 )) || die "不接受附加参数，请使用 --help 查看用法。"
    case ${1:-} in
        --check) action=check ;;
        --fix)   action=fix ;;
        -h|--help) usage; exit 0 ;;
        '') (( $# == 0 )) || die "参数不能为空。" ;;
        *) usage >&2; die "未知参数：$1" ;;
    esac
    detect_env
    command -v dpkg >/dev/null 2>&1 || die "本脚本只支持 Debian / Ubuntu。"

    case $action in
        check)
            show_check
            exit $? ;;
        fix)
            [[ $EUID -eq 0 ]] || die "请使用 root 权限运行：sudo bash $0"
            ASSUME_YES=1
            lt_run cve99288.upgrade fix_kernel
            exit $? ;;
        '')
            [[ $EUID -eq 0 ]] || die "请使用 root 权限运行：sudo bash $0"
            (( HAVE_TTY )) || die "需要交互式终端。非交互使用请加 --check 或 --fix。"
            menu ;;
    esac
}

trap 'lt_log_finish "$?"' EXIT
main "$@"
__LT_PAYLOAD_END__
}

payload_Debian_docker_sh() {
cat <<'__LT_PAYLOAD_END__'
#!/usr/bin/env bash
# 由 build.sh 生成，请修改 src/docker.sh 和 lib/ 下的公共库。
#
# Docker + Docker Compose 一键安装（Debian 12 / 13，也支持 Ubuntu）
#
# 用法：
#   sudo bash docker.sh                                  交互式菜单
#   sudo bash docker.sh --install                        按默认选项直接安装 / 升级（官方源）
#   sudo DOCKER_MIRROR=aliyun bash docker.sh --install   用阿里云镜像安装（也可以是 tuna）
#   sudo bash docker.sh --uninstall                      卸载
#
# 做法与 Docker 官方文档一致：添加 Docker 的 apt 源，安装
#   docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
# Docker Compose 是 v2 插件，命令是 docker compose（中间是空格）。
# 可以顺带装一个 docker-compose 兼容命令，转调 docker compose，方便还在用旧命令的脚本。
#
# 与 get.docker.com 一键脚本的不同：
#   * 安装前列出与 Docker 冲突的系统包（docker.io、podman-docker 等），确认后才卸载
#   * 先确认 Docker 软件源里有当前系统代号；没有时（比如很新的 Debian）询问是否改用 bookworm 的包
#   * 可选国内镜像源（阿里云、清华）
#   * 可选配置容器日志轮转：默认的 json-file 日志不限大小，跑久了会把磁盘写满
#   * 把用户加入 docker 组之前提醒：docker 组等同于 root 权限

set -uo pipefail
export DEBIAN_FRONTEND=noninteractive

KEYRING="/etc/apt/keyrings/docker.asc"
SOURCE_LIST="/etc/apt/sources.list.d/docker.list"
DAEMON_JSON="/etc/docker/daemon.json"
COMPOSE_SHIM="/usr/local/bin/docker-compose"
SHIM_MARK="由 Linux-tools docker.sh 生成"
PACKAGES=(docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin)
EXTRA_PACKAGES=(docker-ce-rootless-extras)
# Docker 官方文档要求先卸载的发行版自带包
CONFLICTS=(docker.io docker-doc docker-compose docker-compose-v2 podman-docker containerd runc)

MIRROR=${DOCKER_MIRROR:-official}
ASSUME_YES=0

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

usage() {
    cat <<EOF
用法: sudo bash ${0##*/} [选项]

  （不带参数）   打开交互式菜单
  --install      按默认选项直接安装 / 升级 Docker 和 Docker Compose
  --uninstall    卸载
  -h, --help     显示本帮助

环境变量 DOCKER_MIRROR：official（默认）、aliyun、tuna
EOF
}

# -----------------------------------------------------------------------------
# 工具函数
# -----------------------------------------------------------------------------
# 新装的 VPS 上 unattended-upgrades 经常持有 dpkg 锁，最多等 120 秒
apt_get() { apt-get -o DPkg::Lock::Timeout=120 "$@"; }

pkg_installed() { dpkg-query -W -f='${db:Status-Abbrev}' "$1" 2>/dev/null | grep -q '^ii'; }

mirror_base() {
    case $1 in
        aliyun) echo "https://mirrors.aliyun.com/docker-ce/linux" ;;
        tuna)   echo "https://mirrors.tuna.tsinghua.edu.cn/docker-ce/linux" ;;
        *)      echo "https://download.docker.com/linux" ;;
    esac
}

mirror_name() {
    case $1 in
        aliyun) echo "阿里云镜像" ;;
        tuna)   echo "清华大学镜像" ;;
        *)      echo "Docker 官方源" ;;
    esac
}

docker_version()  { docker --version 2>/dev/null | awk '{ gsub(",", "", $3); print $3 }'; }
compose_version() { docker compose version --short 2>/dev/null; }

detect_os() {
    [[ -r /etc/os-release ]] || die "找不到 /etc/os-release，无法识别系统"
    IFS='|' read -r OS_ID OS_CODENAME OS_NAME < <(
        # shellcheck disable=SC1091
        . /etc/os-release
        printf '%s|%s|%s\n' "${ID:-}" "${VERSION_CODENAME:-}" "${PRETTY_NAME:-未知系统}"
    )
    case $OS_ID in
        debian|ubuntu) ;;
        *) die "本脚本只支持 Debian / Ubuntu，当前系统是 $OS_NAME" ;;
    esac
    [[ -n $OS_CODENAME ]] || die "无法识别系统代号（/etc/os-release 里没有 VERSION_CODENAME）"
}

# -----------------------------------------------------------------------------
# 安装
# -----------------------------------------------------------------------------
install_docker() {
    local arch ctr codename base tmp p f u
    local conflicts=() missing=() others=()

    arch=$(dpkg --print-architecture)
    case $arch in
        amd64|arm64|armhf|ppc64el|s390x) ;;
        *) warn "Docker 软件源不提供 $arch 架构的包。"; return 1 ;;
    esac

    ctr=$(systemd-detect-virt --container 2>/dev/null) || ctr=''
    [[ -z $ctr && -f /proc/user_beancounters ]] && ctr=openvz
    if [[ -n $ctr ]]; then
        warn "当前在容器（$ctr）里。LXC 需要在宿主机上开启 nesting 才能运行 Docker，OpenVZ 通常无法运行。"
        ask_yn "仍要继续吗？" n || { LT_LOG_RESULT=cancelled; return 1; }
    fi

    # ---- 冲突的软件包 -------------------------------------------------------
    for p in "${CONFLICTS[@]}"; do
        pkg_installed "$p" && conflicts+=("$p")
    done
    if (( ${#conflicts[@]} )); then
        warn "以下软件包与 Docker 官方版冲突，需要先卸载：${conflicts[*]}"
        info " /var/lib/docker 里的镜像、容器和数据卷会保留，但用旧版跑着的容器会停止。"
        ask_yn "卸载这些软件包并继续吗？" n || { LT_LOG_RESULT=cancelled; info " 已取消，没有做任何修改。"; return 1; }
    fi

    # ---- 依赖 ---------------------------------------------------------------
    command -v curl >/dev/null 2>&1 || missing+=(curl)
    command -v gpg  >/dev/null 2>&1 || missing+=(gpg)
    [[ -f /etc/ssl/certs/ca-certificates.crt ]] || missing+=(ca-certificates)
    if (( ${#missing[@]} )); then
        step "安装依赖：${missing[*]} ..."
        { apt_get -o APT::Update::Error-Mode=any update -qq && apt_get install -y -qq "${missing[@]}"; } || { warn "依赖安装失败"; return 1; }
    fi

    # ---- 软件源 -------------------------------------------------------------
    base="$(mirror_base "$MIRROR")/$OS_ID"
    codename=$OS_CODENAME
    step "使用 $(mirror_name "$MIRROR")：$base"
    if ! curl -fsI --max-time 15 "$base/dists/$codename/Release" >/dev/null 2>&1; then
        warn "Docker 软件源里没有 $codename（也可能是网络不通）。"
        if [[ $OS_ID == debian && $codename != bookworm ]] &&
           ask_yn "改用 bookworm（Debian 12）的软件包吗？一般可以正常使用" n; then
            codename=bookworm
        else
            return 1
        fi
    fi

    install -d -m 755 /etc/apt/keyrings || return 1
    tmp=$(mktemp "$KEYRING.XXXXXXXX") || return 1
    if ! curl -fsSL --max-time 30 "$base/gpg" -o "$tmp" || ! gpg --show-keys "$tmp" >/dev/null 2>&1; then
        rm -f -- "$tmp"
        warn "下载或校验签名密钥失败：$base/gpg"
        return 1
    fi
    if ! chmod 644 "$tmp" || ! mv -fT -- "$tmp" "$KEYRING"; then
        rm -f -- "$tmp"
        warn "安装签名密钥失败：$KEYRING"
        return 1
    fi

    # 以前按别的教程加过的 Docker 源（signed-by 不同）会让 apt update 报冲突，先停用
    while IFS= read -r f; do others+=("$f"); done < <(
        grep -lsE 'docker-ce|download\.docker\.com' /etc/apt/sources.list.d/*.list /etc/apt/sources.list.d/*.sources 2>/dev/null |
        grep -vxF "$SOURCE_LIST")
    if (( ${#others[@]} )); then
        for f in "${others[@]}"; do
            if [[ -e $f.linux-tools.bak || -L $f.linux-tools.bak ]] ||
               ! mv -T -- "$f" "$f.linux-tools.bak"; then
                warn "无法安全备份 $f，请检查已有备份和软件源。"
                return 1
            fi
            info " 已停用以前的 Docker 软件源：$f（改名为 $f.linux-tools.bak）"
        done
    fi

    tmp=$(mktemp "$SOURCE_LIST.XXXXXXXX") || return 1
    if ! printf 'deb [arch=%s signed-by=%s] %s %s stable\n' "$arch" "$KEYRING" "$base" "$codename" > "$tmp" ||
       ! chmod 644 "$tmp" || ! mv -fT -- "$tmp" "$SOURCE_LIST"; then
        rm -f -- "$tmp"
        warn "写入软件源失败：$SOURCE_LIST"
        return 1
    fi

    # ---- 安装 ---------------------------------------------------------------
    step "安装 Docker 和 Docker Compose（已安装时会升级到最新版）..."
    apt_get -o APT::Update::Error-Mode=any update -qq || { warn "apt update 失败，请检查网络和 $SOURCE_LIST"; return 1; }
    if (( ${#conflicts[@]} )); then
        apt_get remove -y "${conflicts[@]}" || { warn "卸载冲突的软件包失败"; return 1; }
    fi
    apt_get install -y "${PACKAGES[@]}" || { warn "Docker 安装失败"; return 1; }
    hash -r

    systemctl enable --now containerd docker || { warn "启用 Docker 或 containerd 失败"; return 1; }
    if ! systemctl is-active --quiet docker; then
        warn "docker 服务没有启动，最近的日志："
        journalctl -u docker -n 20 --no-pager >&2
        return 1
    fi

    # ---- 可选设置 -----------------------------------------------------------
    if [[ ! -e $DAEMON_JSON && ! -L $DAEMON_JSON ]]; then
        if ask_yn "配置容器日志轮转（每个容器最多保留 3 个 10M 的日志文件）吗？" y; then
            install -d -m 755 /etc/docker || return 1
            cat > "$DAEMON_JSON" <<'EOF' || return 1
{
  "log-driver": "json-file",
  "log-opts": {
    "max-size": "10m",
    "max-file": "3"
  }
}
EOF
            systemctl restart docker || { warn "Docker 重启失败，请检查 $DAEMON_JSON"; return 1; }
            ok "已写入 $DAEMON_JSON（只对之后新建的容器生效）"
        fi
    else
        info " 已存在 $DAEMON_JSON，没有修改。"
    fi

    if ! command -v docker-compose >/dev/null 2>&1 &&
       ask_yn "安装 docker-compose 兼容命令（转调 docker compose，方便旧脚本）吗？" y; then
        tmp=$(mktemp "$COMPOSE_SHIM.XXXXXXXX") || return 1
        if ! printf '#!/bin/sh\n# %s：兼容旧的 docker-compose 命令\nexec docker compose "$@"\n' "$SHIM_MARK" > "$tmp" ||
           ! chmod 755 "$tmp" || ! ln -T -- "$tmp" "$COMPOSE_SHIM"; then
            rm -f -- "$tmp"
            warn "安装兼容命令失败，请检查 $COMPOSE_SHIM"
            return 1
        fi
        rm -f -- "$tmp" || return 1
        ok "已安装 $COMPOSE_SHIM"
    fi

    u=${SUDO_USER:-}
    if [[ -n $u && $u != root ]] && ! id -nG "$u" 2>/dev/null | grep -qw docker; then
        warn "docker 组的成员不用输密码就能控制 Docker，相当于拥有 root 权限。"
        if ask_yn "把用户 $u 加入 docker 组（以后不用 sudo 就能运行 docker）吗？" n; then
            usermod -aG docker "$u" && ok "已把 $u 加入 docker 组，重新登录后生效"
        fi
    fi

    printf '\n'
    ok "Docker $(docker_version)，Docker Compose $(compose_version)"
    info " 注意：docker run -p 发布的端口会绕过 ufw 直接对外开放。只想本机访问时写成 -p 127.0.0.1:8080:80。"
}

# -----------------------------------------------------------------------------
# 卸载
# -----------------------------------------------------------------------------
# >>> lib/service.sh >>>
# 只匹配调用方指定的软件包。查询全表才能区分「没有安装」和「查询失败」。
# 调用方声明 local installed=() 保存结果，避免经管道丢失状态。
removal_packages() {
    local rows name status wanted
    installed=()
    rows=$(dpkg-query -W -f='${Package} ${db:Status-Status}\n') && [[ -n $rows ]] || return 1
    while read -r name status; do
        [[ -n $name && -n $status ]] || return 1
        [[ $name != containerd.io ]] || continue
        for wanted in "$@"; do
            [[ $name == "$wanted" ]] || continue
            case $status in
                installed) installed+=("$name") ;;
                config-files|not-installed) ;;
                *) return 1 ;;
            esac
        done
    done <<<"$rows"
    return 0
}

# 调用方用 local units=() 接收需要停用的单元，所有检查完成前不操作服务。
removal_units() {
    local unit load
    units=()
    for unit in "$@"; do
        load=$(systemctl show -p LoadState --value "$unit") || { warn "查询 $unit 失败"; return 1; }
        case $load in
            not-found) ;;
            loaded) units+=("$unit") ;;
            *) warn "$unit 加载状态异常，已停止操作"; return 1 ;;
        esac
    done
}

stop_and_remove() {
    local unit state
    (( ${#installed[@]} )) || return 1
    for unit in "${units[@]}"; do
        systemctl disable --now "$unit" || { warn "停止或禁用 $unit 失败"; return 1; }
        state=$(systemctl show -p ActiveState --value "$unit") || return 1
        [[ $state == inactive ]] || { warn "无法确认 $unit 已停止"; return 1; }
    done
    # 不使用 purge，保证清理配置前还可以选择保留。
    apt_get remove -y "${installed[@]}" || { warn "卸载软件包失败，请核对已停用的服务。"; return 1; }
    removal_packages "$@" && (( ! ${#installed[@]} )) || { warn "无法确认软件包已卸载"; return 1; }
    systemctl daemon-reload || { warn "重新加载服务失败"; return 1; }
}

# 软件包已移除后再次清理，不接管第三方安装或仍由其他服务使用的数据。
check_leftovers() {
    local bin
    if (( ${#units[@]} )); then
        warn "仍有服务单元 ${units[*]}，保留已有文件。"
        return 1
    fi
    for bin in "$@"; do
        if command -v "$bin" >/dev/null 2>&1; then
            warn "仍能找到 $bin，请先确认其他安装来源，暂不清理。"
            return 1
        fi
    done
}
# <<< lib/service.sh <<<

uninstall_docker() {
    local installed=() units=() leftovers=0 unit state running remove_shim=0
    local candidates=("${PACKAGES[@]}" "${EXTRA_PACKAGES[@]}")
    removal_packages "${candidates[@]}" || { warn "查询软件包状态失败"; return 1; }
    removal_units docker.socket docker.service || return 1
    if (( ! ${#installed[@]} )); then
        check_leftovers docker dockerd || return 1
        ask_yn "未检测到 Docker 软件包，逐项检查上次保留的文件吗？" n || { LT_LOG_RESULT=cancelled; return 0; }
        leftovers=1
    else
        ask_yn "卸载 Docker 和 Docker Compose 吗？" n || { LT_LOG_RESULT=cancelled; return 0; }
    fi
    for unit in "${units[@]}"; do
        if [[ $unit == docker.service ]]; then
            state=$(systemctl show -p ActiveState --value "$unit") || return 1
            case $state in
                active)
                    running=$(docker ps -q) || { warn "查询运行中的容器失败"; return 1; }
                    if [[ -n $running ]]; then
                        warn "当前有容器在运行，卸载会把它们停掉。"
                        ask_yn "仍要继续吗？" n || { LT_LOG_RESULT=cancelled; return 0; }
                    fi ;;
                inactive|failed) ;;
                *) warn "Docker 状态不稳定，请稍后重试"; return 1 ;;
            esac
        fi
    done
    if [[ -f $COMPOSE_SHIM && ! -L $COMPOSE_SHIM ]]; then
        if grep -F "$SHIM_MARK" "$COMPOSE_SHIM" >/dev/null; then
            remove_shim=1
        elif [[ $? != 1 ]]; then
            warn "检查兼容命令失败"
            return 1
        fi
    fi
    if (( ! leftovers )); then stop_and_remove "${candidates[@]}" || return 1; fi
    local cleaned=0
    if (( remove_shim )) && { (( ! leftovers )) || ask_yn "删除工具创建的 Compose 兼容命令吗？" n; }; then
        rm -f -- "$COMPOSE_SHIM" || return 1
        cleaned=1
    fi
    info " 保留可能共用的 containerd 服务、软件包和数据。"
    if ask_yn "永久删除 /var/lib/docker 下的镜像、容器和数据卷吗？" n; then
        rm -rf -- /var/lib/docker || return 1
        cleaned=1
        ok "已删除 /var/lib/docker"
    fi
    if ask_yn "删除 Docker 的配置（/etc/docker）和 apt 软件源吗？" n; then
        rm -rf -- /etc/docker || return 1
        rm -f -- "$SOURCE_LIST" "$KEYRING" || return 1
        cleaned=1
    fi
    if (( leftovers && ! cleaned )); then LT_LOG_RESULT=cancelled; info " 已保留全部残留文件。"
    elif (( leftovers )); then ok "残留检查完成"; else ok "卸载完成"; fi
}

# -----------------------------------------------------------------------------
# 菜单
# -----------------------------------------------------------------------------
docker_installed() { command -v docker >/dev/null 2>&1; }

# status_header：Docker 当前状态放进 MENU_HEADER
status_header() {
    local v src='未配置' n
    if docker_installed; then
        v=$(docker_version)
        if systemctl is-active --quiet docker 2>/dev/null; then
            if n=$(docker ps -q 2>/dev/null | wc -l); then
                badge "on|$v 运行中 $G_DOT $n 个容器"
            else
                badge "warn|$v 运行中，容器查询失败"
            fi
        else
            badge "warn|$v 未运行"
        fi
        kv Docker "$BADGE"; MENU_HEADER+=("$KV")
        v=$(compose_version)
        if [[ -n $v ]]; then badge "on|$v"; else badge "off|未安装"; fi
        kv Compose "$BADGE"; MENU_HEADER+=("$KV")
    else
        badge "off|未安装"
        kv Docker "$BADGE"; MENU_HEADER+=("$KV")
    fi
    [[ -f $SOURCE_LIST ]] && src=$(awk '{ print $(NF - 2) }' "$SOURCE_LIST" | head -n 1)
    kv 软件源 "$src"; MENU_HEADER+=("$KV")
}

# 返回 2 表示选了「返回」，不用停下来
interactive_install() {
    local crumb="Docker $G_ARROW 安装 / 升级"
    menu_reset
    MENU_HEADER=(" 已安装时会升级到最新版。请选择软件源。")
    menu_item 1 "Docker 官方源" "info|直接下载" "从 download.docker.com 安装 Docker 和 Compose。" "Docker 官方源" "download.docker.com"
    menu_item 2 "阿里云镜像" "info|国内推荐" "从 mirrors.aliyun.com 安装，推荐国内服务器使用。" "阿里云镜像" "mirrors.aliyun.com"
    menu_item 3 "清华大学镜像" "info|国内镜像" "从 mirrors.tuna.tsinghua.edu.cn 安装 Docker 和 Compose。" "清华大学镜像" "使用清华镜像源"
    menu_blank
    menu_item 0 "返回"
    menu_run "$crumb" 0 1
    case $MENU_CHOICE in
        1) MIRROR=official ;;
        2) MIRROR=aliyun ;;
        3) MIRROR=tuna ;;
        *) return 2 ;;
    esac
    page "$crumb"
    lt_run docker.install install_docker
}

menu() {
    local last=1
    while true; do
        menu_reset
        status_header
        if docker_installed; then
            menu_item 1 "升级 Docker" "info|最新版" "选择软件源，将 Docker 和 Compose 插件升级到最新版。" "升级 Docker" "同时升级 Compose"
            menu_item 2 "卸载 Docker" "warn|容器会停止" "容器会停止。可选永久删除镜像、容器和数据卷，默认保留。" "卸载 Docker" "容器停机，数据可删"
        else
            menu_item 1 "安装 Docker" "info|含 Compose" "安装 Docker 和 Compose 插件，可选国内镜像源。" "安装 Docker" "可选国内镜像源"
            menu_item 2 "检查卸载残留" "info|默认保留" "逐项确认是否删除残留数据、配置和软件源，默认保留。" "检查卸载残留" "逐项确认，默认保留"
        fi
        menu_blank
        menu_item 0 "$BACK_LABEL"
        menu_run "Docker + Compose" 0 "$last"
        last=$MENU_CHOICE
        case $MENU_CHOICE in
            1) interactive_install; [[ $? == 2 ]] && continue ;;
            2) page "Docker $G_ARROW 卸载与残留检查"; lt_run docker.uninstall uninstall_docker ;;
            *) clear_screen; return 0 ;;
        esac
        pause
    done
}

main() {
    local action=''
    (( $# <= 1 )) || die "不接受附加参数，请使用 --help 查看用法。"
    case ${1:-} in
        --install)   action=install ;;
        --uninstall) action=uninstall ;;
        -h|--help)   usage; exit 0 ;;
        '') (( $# == 0 )) || die "参数不能为空。" ;;
        *) usage >&2; die "未知参数：$1" ;;
    esac
    [[ $EUID -eq 0 ]] || die "请使用 root 权限运行：sudo bash $0"
    detect_os

    case $action in
        install)
            ASSUME_YES=1
            lt_run docker.install install_docker ;;
        uninstall)
            (( HAVE_TTY )) || die "卸载需要交互式终端确认。"
            lt_run docker.uninstall uninstall_docker ;;
        '')
            (( HAVE_TTY )) || die "需要交互式终端。非交互安装请加 --install。"
            menu ;;
    esac
}

trap 'lt_log_finish "$?"' EXIT
main "$@"
__LT_PAYLOAD_END__
}

payload_Debian_golong_sh() {
cat <<'__LT_PAYLOAD_END__'
#!/bin/bash
# 由 build.sh 生成，请修改 src/golong.sh 和 lib/ 下的公共库。
#
# Go 语言安装 / 升级脚本（Debian / Ubuntu）
#
# 用法：
#   sudo bash golong.sh              # 安装官方最新稳定版
#   sudo GO_VERSION=1.23.4 bash golong.sh   # 安装指定版本
#
# 安装到 /usr/local/go，PATH 写入 /etc/profile.d/go.sh（对所有用户生效）。
# GOPATH 使用 Go 默认值 $HOME/go，无需额外配置。

set -euo pipefail

INSTALL_DIR="/usr/local"
PROFILE_SNIPPET="/etc/profile.d/go.sh"
GO_VERSION="${GO_VERSION:-}"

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

(( $# <= 1 )) || die '不接受附加参数，请使用 --help 查看用法。'
case ${1:-} in
  -h|--help) printf '用法：sudo bash Debian/golong.sh\n可设置 GO_VERSION=1.23.4 指定版本，默认使用最新稳定版。\n'; exit 0 ;;
esac
(( $# == 0 )) || die '未知参数，请使用 --help 查看用法。'
[ "$(id -u)" -eq 0 ] || die "请使用 sudo 或 root 权限运行此脚本"

# 同版本重试时也检查 PATH。先准备完整文件，用硬链接发布，避免覆盖已有配置。
ensure_go_profile() {
  local tmp
  if [[ -e $PROFILE_SNIPPET || -L $PROFILE_SNIPPET ]]; then
    [[ -f $PROFILE_SNIPPET && -s $PROFILE_SNIPPET ]] || { warn "$PROFILE_SNIPPET 异常，已保留，请手动检查。"; return 1; }
    info "   已保留 $PROFILE_SNIPPET，请确认 PATH 包含 $INSTALL_DIR/go/bin。"
    return 0
  fi
  tmp=$(mktemp "$PROFILE_SNIPPET.XXXXXXXX") || return 1
  if ! printf '%s\n' '# Go 环境变量（由 golong.sh 生成）' 'export PATH="$PATH:/usr/local/go/bin:$HOME/go/bin"' > "$tmp" ||
     ! chmod 644 "$tmp" || ! ln -T -- "$tmp" "$PROFILE_SNIPPET"; then
    rm -f -- "$tmp"
    warn "无法写入 $PROFILE_SNIPPET，修复后重新运行即可。"
    return 1
  fi
  rm -f -- "$tmp"
}

lt_log_begin go.install
trap 'lt_log_finish "$?"' EXIT
page "安装 Go 语言"

for cmd in curl tar sha256sum; do
  command -v "$cmd" >/dev/null 2>&1 || die "缺少命令：$cmd"
done

# 架构检测
case "$(uname -m)" in
  x86_64)        ARCH="linux-amd64" ;;
  aarch64|arm64) ARCH="linux-arm64" ;;
  armv6l|armv7l) ARCH="linux-armv6l" ;;
  i386|i686)     ARCH="linux-386" ;;
  *) die "不支持的架构：$(uname -m)" ;;
esac

resolve_go_version() {
  if [[ -z $GO_VERSION || ${GO_VERSION,,} == latest ]]; then
    GO_VERSION=$(curl -fsSL "https://go.dev/VERSION?m=text" | head -n 1) \
      || die "无法获取最新版本号，请用 GO_VERSION=x.y.z 指定"
  fi
  GO_VERSION=${GO_VERSION#[Gg][Oo]}
  [[ $GO_VERSION =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]] || die "版本号格式不对：$GO_VERSION"
}
resolve_go_version

# 已安装版本检查（直接用绝对路径，不依赖当前 PATH）
GO_BIN="$INSTALL_DIR/go/bin/go"
if [ -x "$GO_BIN" ]; then
  current=$("$GO_BIN" version | awk '{print $3}')
  if [ "$current" = "go$GO_VERSION" ]; then
    # PATH 文件缺失时仍需补建，只有配置也已就绪才记作跳过。
    if [[ -s $PROFILE_SNIPPET ]]; then LT_LOG_RESULT=skipped; fi
    ensure_go_profile
    ok "已经是 $current，无需安装。"
    exit 0
  fi
  kv 已安装 "$current"; info "$KV"
  kv 目标版本 "go$GO_VERSION"; info "$KV"
  printf '\n'
  ask_yn "是否替换为 go$GO_VERSION？" n || { LT_LOG_RESULT=cancelled; info " 保留现有安装，没有做任何修改。"; exit 0; }
fi

temp_dir=$(mktemp -d "$INSTALL_DIR/.go-install.XXXXXXXX")
cleanup_go() {
  if [[ -e $temp_dir/previous || -L $temp_dir/previous ]]; then
    warn "旧安装保留在 $temp_dir/previous，请检查后手动恢复。"
  else
    rm -rf -- "$temp_dir"
  fi
}
trap 'lt_log_finish "$?"; cleanup_go' EXIT

package="go$GO_VERSION.$ARCH.tar.gz"
url="https://dl.google.com/go/$package"

step "正在下载 $package ..."
curl -fL --progress-bar -o "$temp_dir/$package" "$url" || die "下载失败：$url"

# 官方 .sha256 文件里只有哈希值，没有文件名，需要拼成 "哈希  文件名" 再校验
step "验证文件完整性 ..."
expected=$(curl -fsSL "$url.sha256") || die "无法下载校验文件"
[[ $expected =~ ^[[:xdigit:]]{64}$ ]] || die "校验文件格式无效"
(cd "$temp_dir" && printf '%s  %s\n' "$expected" "$package" | sha256sum -c --quiet -) \
  || die "校验和不匹配！文件可能损坏或被篡改"

# 在同一文件系统的空目录中解压并验证，失败时不动旧安装。
step "验证新版本 ..."
tar -C "$temp_dir" -xzf "$temp_dir/$package"
staged_go="$temp_dir/go/bin/go"
version=$(GOROOT="$temp_dir/go" GOTOOLCHAIN=local "$staged_go" version)
[[ $version == "go version go$GO_VERSION "* ]] || die "解压后的 Go 版本不匹配"
info "   $version"

# 用 go run 跑一个单文件程序，模块模式下不需要 go.mod
cat > "$temp_dir/hello.go" <<'EOF'
package main

import "fmt"

func main() {
	fmt.Println("Go 安装成功！")
}
EOF
GOROOT="$temp_dir/go" GOTOOLCHAIN=local GOCACHE="$temp_dir/cache" GOPATH="$temp_dir/gopath" \
  "$staged_go" run "$temp_dir/hello.go" | sed 's/^/   /'

step "正在安装到 $INSTALL_DIR/go ..."
if [[ -e $INSTALL_DIR/go || -L $INSTALL_DIR/go ]]; then
  [[ -x $GO_BIN ]] || die "目标路径已有非标准安装，请先检查 $INSTALL_DIR/go"
  mv -T -- "$INSTALL_DIR/go" "$temp_dir/previous"
fi
if ! mv -T -- "$temp_dir/go" "$INSTALL_DIR/go"; then
  if [[ -e $temp_dir/previous || -L $temp_dir/previous ]]; then
    mv -T -- "$temp_dir/previous" "$INSTALL_DIR/go" || die "恢复旧安装失败"
  fi
  die "安装新版本失败"
fi
rm -rf -- "$temp_dir/previous"

ensure_go_profile

printf '\n'
ok "安装完成！"
info "   重新登录或执行 ${CYAN}source $PROFILE_SNIPPET$NC 后即可直接使用 go 命令。"
__LT_PAYLOAD_END__
}

payload_Debian_hostname_sh() {
cat <<'__LT_PAYLOAD_END__'
#!/usr/bin/env bash
# 由 build.sh 生成，请修改 src/hostname.sh 和 lib/ 下的公共库。
#
# 修改主机名（Debian 12 / 13）
#
# 用法：
#   sudo bash hostname.sh            交互式输入新主机名
#   sudo bash hostname.sh <新主机名>  直接修改，如 web01 或 web01.example.com
#
# 除了 hostnamectl set-hostname，还会：
#   * 同步 /etc/hosts 里的 127.0.1.1 一行（Debian 的约定）。不改的话 sudo 每次都会提示
#     "unable to resolve host <新主机名>"
#   * 云服务器上 cloud-init 默认会在重启时把主机名改回去，检测到时询问是否让它保留新主机名
#   * 没有 systemd 的环境（部分容器）里改用 /etc/hostname + hostname 命令

set -uo pipefail

HOSTS="/etc/hosts"
CLOUD_CFG_DIR="/etc/cloud/cloud.cfg.d"
CLOUD_KEEP="$CLOUD_CFG_DIR/99-linux-tools-hostname.cfg"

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

# Linux 内核主机名最多 64 字节；分段读取前先检查整个参数，避免漏掉换行后的内容。
valid_hostname() {
    local LC_ALL=C h=$1 label labels=()
    [[ ${#h} -le 64 && $h =~ ^[a-z0-9.-]+$ && $h != *. && $h != .* ]] || return 1
    IFS='.' read -ra labels <<<"$h"
    for label in "${labels[@]}"; do
        [[ $label =~ ^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$ ]] || return 1
    done
}

current_hostname() { hostnamectl --static 2>/dev/null || cat /etc/hostname 2>/dev/null || hostname; }

set_hostname() {
    local new=$1
    if command -v hostnamectl >/dev/null 2>&1 && hostnamectl set-hostname "$new" 2>/dev/null; then
        return 0
    fi
    # 没有 systemd（或 hostnamectl 不可用）时的做法
    printf '%s\n' "$new" > /etc/hostname && hostname "$new"
}

# 把 /etc/hosts 的 127.0.1.1 一行改成新主机名，没有就加一行
update_hosts() {
    local new=$1 old=$2 short=${1%%.*} entry tmp b
    if [[ -L $HOSTS || ! -f $HOSTS ]]; then
        warn "拒绝更新 $HOSTS：文件不存在、不是普通文件或是符号链接。"
        return 1
    fi
    if [[ $new == *.* ]]; then entry="127.0.1.1	$new $short"; else entry="127.0.1.1	$new"; fi

    # 同名重试时忽略空白、额外别名和注释，映射已正确就不备份或重写。
    if awk -v name="$new" -v short="$short" '
        $1 == "127.0.1.1" {
            sub(/#.*/, "")
            for (i = 2; i <= NF; i++) if ($i == short) found = 1
            matched = ($2 == name && found)
            exit
        }
        END { exit !matched }
    ' "$HOSTS"; then
        info "   $HOSTS 已包含目标映射，保留原文件。"
        return 0
    fi

    b=$(mktemp -- "$HOSTS.bak.XXXXXXXX") || return 1
    if ! cp -a -- "$HOSTS" "$b"; then
        rm -f -- "$b"
        warn "备份 $HOSTS 失败。"
        return 1
    fi
    tmp=$(mktemp -- "$HOSTS.tmp.XXXXXXXX") || return 1
    # 从备份生成新内容。awk 的 print 会补齐末行换行，pipefail 捕获读取失败。
    if ! cat -- "$b" | awk -v e="$entry" -v name="$new" -v short="$short" '
        $1 == "127.0.1.1" && !done {
            pos = index($0, "#")
            if (pos) { comment = substr($0, pos); $0 = substr($0, 1, pos - 1) }
            split($2, prior, /[.]/)
            for (i = 3; i <= NF; i++) {
                if ($i != name && $i != short && $i != prior[1]) e = e " " $i
            }
            print e (pos ? " " comment : "")
            done = 1; next
        }
        { print }
        END { if (!done) print e }
    ' > "$tmp" ||
       ! chown --reference="$b" -- "$tmp" ||
       ! chmod --reference="$b" -- "$tmp" ||
       [[ -L $HOSTS ]] || ! mv -fT -- "$tmp" "$HOSTS"; then
        # 容器中的 hosts 可能是挂载点，不能原子替换时也不能直接覆盖。
        rm -f -- "$tmp"
        warn "更新 $HOSTS 失败，原文件备份在 $b。"
        return 1
    fi
    ok "已更新 $HOSTS：$entry"
    info "   ${DIM}原文件备份在 $b$NC"

    # 其他行里还出现旧主机名时只提醒，不擅自修改
    if [[ -n $old && $old != "$new" ]] &&
       grep -vE '^[[:space:]]*(#|127\.0\.1\.1[[:space:]])' "$HOSTS" | grep -qwF -- "$old"; then
        warn "$HOSTS 的其他行里还有旧主机名 $old，请自行检查："
        grep -nwF -- "$old" "$HOSTS" | grep -v '127\.0\.1\.1' | sed 's/^/     /' >&2
    fi
}

# cloud-init 的 preserve_hostname 默认是 false，重启时会把主机名改回服务商设置的值
keep_with_cloud_init() {
    local tmp
    [[ -d /etc/cloud ]] || return 0
    command -v cloud-init >/dev/null 2>&1 || return 0
    if [[ -L $CLOUD_CFG_DIR || -L $CLOUD_KEEP ]]; then
        warn "拒绝通过符号链接写入 $CLOUD_KEEP。"
        return 1
    fi
    if grep -rqsE '^[[:space:]]*preserve_hostname:[[:space:]]*true' /etc/cloud/cloud.cfg "$CLOUD_CFG_DIR"; then
        return 0
    fi
    if [[ -e $CLOUD_KEEP ]]; then
        warn "$CLOUD_KEEP 已存在，保留原配置，请手动检查 preserve_hostname。"
        return 0
    fi
    warn "检测到 cloud-init，它默认会在重启时把主机名改回服务商面板里的名字。"
    if ask_yn "让 cloud-init 保留新主机名吗？（写入 $CLOUD_KEEP）" y; then
        mkdir -p -- "$CLOUD_CFG_DIR" || return 1
        tmp=$(mktemp -- "$CLOUD_KEEP.tmp.XXXXXXXX") || return 1
        # 只在目标仍不存在时发布完整文件，避免覆盖同时创建的手工配置。
        if ! printf '# 由 Linux-tools hostname.sh 生成：重启时不要改回主机名\npreserve_hostname: true\n' > "$tmp" ||
           ! ln -T -- "$tmp" "$CLOUD_KEEP"; then
            rm -f -- "$tmp"
            return 1
        fi
        rm -f -- "$tmp" || return 1
        ok "已写入 $CLOUD_KEEP"
    else
        info " 没有修改 cloud-init，重启后主机名可能会被改回去。"
    fi
}

main() {
    local old new input
    (( $# <= 1 )) || die "不接受附加参数，请使用 --help 查看用法。"
    case ${1:-} in
        -h|--help) info "用法: sudo bash ${0##*/} [新主机名]"; exit 0 ;;
        *) (( $# == 0 )) || valid_hostname "${1,,}" || die "主机名不合法。" ;;
    esac
    [[ $EUID -eq 0 ]] || die "请使用 root 权限运行：sudo bash $0"

    old=$(current_hostname)
    page "修改主机名"
    kv 当前主机名 "$BOLD$old$NC" 10; info "$KV"

    input=${1:-}
    if [[ -z $input ]]; then
        (( HAVE_TTY )) || die "需要交互式终端，或者直接把新主机名写在参数里。"
        info "   ${DIM}只能用字母、数字、- 和 .，例如 web01 或 web01.example.com$NC"
        printf '\n'
        read_tty " $YELLOW?$NC 新主机名 ${DIM}（直接回车取消）$NC: " || READ_LINE=''
        input=$READ_LINE
        [[ -n $input ]] || { info " 已取消，没有做任何修改。"; exit 0; }
    fi

    new=${input,,}
    [[ $new != "$input" ]] && info "   ${DIM}主机名不区分大小写，统一用小写：$new$NC"
    valid_hostname "$new" || die "主机名不合法：$input（总长最多 64 字节，每段 1-63 个字母、数字或 -，不能以 - 开头或结尾）"
    local status="主机名已改为 $new" prompt="把主机名从 $old 改成 $BOLD$new$NC 吗？"
    if [[ $new == "$old" ]]; then
        status="主机名已经是 $new"
        prompt="主机名相同，继续检查并同步 hosts 和 cloud-init 吗？"
    fi
    if [[ -z ${1:-} ]] && ! ask_yn "$prompt" y; then
        info " 已取消，没有做任何修改。"
        exit 0
    fi

    lt_log_begin hostname.sync
    if [[ $new != "$old" ]]; then
        set_hostname "$new" || die "修改主机名失败。"
    fi
    ok "$status"
    update_hosts "$new" "$old" || die "$status，但更新 $HOSTS 失败。请手动检查 127.0.1.1 的映射。"
    keep_with_cloud_init || die "$status，但配置 cloud-init 失败，重启后主机名可能会被改回去。"
    [[ $new != "$old" ]] || return 0
    info "   ${DIM}当前 shell 的提示符要重新登录后才会显示新主机名。$NC"
}

trap 'lt_log_finish "$?"' EXIT
main "$@"
__LT_PAYLOAD_END__
}

payload_Debian_q_sh() {
cat <<'__LT_PAYLOAD_END__'
#!/bin/bash
# 由 build.sh 生成，请修改 src/q.sh 和 lib/ 下的公共库。
#
# 安装 q（命令行 DNS 查询工具，https://github.com/natesales/q）
# 添加 natesales 的 APT 软件源并安装 q 软件包。

# 启用严格错误检查模式
set -euo pipefail

# 定义常量
KEYRINGS_DIR="/etc/apt/keyrings"
REPO_NAME="natesales"
GPG_KEY_URL="https://repo.natesales.net/apt/gpg.key"
GPG_KEY_PATH="$KEYRINGS_DIR/$REPO_NAME.gpg"
SOURCE_LIST_PATH="/etc/apt/sources.list.d/$REPO_NAME.list"
REPO_ENTRY="deb [signed-by=$GPG_KEY_PATH] https://repo.natesales.net/apt * *"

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

(( $# <= 1 )) || die '不接受附加参数，请使用 --help 查看用法。'
case ${1:-} in
  -h|--help) printf '用法：sudo bash Debian/q.sh\n添加官方软件源，安装或升级 q（DNS 查询工具）。\n'; exit 0 ;;
esac
(( $# == 0 )) || die '未知参数，请使用 --help 查看用法。'

# 检查依赖项
check_deps() {
  local missing=()
  command -v curl &> /dev/null || missing+=(curl)
  command -v gpg  &> /dev/null || missing+=(gpg)
  if (( ${#missing[@]} )); then
    step "正在安装依赖项: ${missing[*]} ..."
    apt-get -o APT::Update::Error-Mode=any update -qq
    apt-get install -y -qq "${missing[@]}"
  fi
}

# 检查 root 权限
check_root() {
  if [ "$(id -u)" -ne 0 ]; then
    die "请使用 root 权限运行此脚本：sudo bash $0"
  fi
}

# 创建密钥目录
create_keyring_dir() {
  if [ ! -d "$KEYRINGS_DIR" ]; then
    step "创建密钥目录: $KEYRINGS_DIR"
    mkdir -p "$KEYRINGS_DIR"
    chmod 755 "$KEYRINGS_DIR"
  fi
}

# 导入 GPG 密钥
import_gpg_key() {
  step "下载并验证 GPG 密钥 ..."
  # 由 main 的 EXIT 处理器统一清理临时文件并记录退出码。
  temp_key=$(mktemp)

  # 下载密钥并验证状态码
  if ! curl -fsSL "$GPG_KEY_URL" -o "$temp_key"; then
    die "无法下载 GPG 密钥"
  fi

  # 验证密钥格式（--show-keys 只解析，不写入 root 的密钥环）
  if ! gpg --show-keys "$temp_key" &> /dev/null; then
    die "无效的 GPG 密钥格式"
  fi

  # 转换并安装密钥
  temp_ring=$(mktemp "$GPG_KEY_PATH.XXXXXXXX")
  gpg --dearmor --yes -o "$temp_ring" "$temp_key"
  gpg --show-keys "$temp_ring" >/dev/null 2>&1 || die "转换后的密钥无效"
  chmod 644 "$temp_ring"
  mv -fT -- "$temp_ring" "$GPG_KEY_PATH"
}

# 添加软件源
add_repository() {
  step "添加软件源 ..."
  temp_list=$(mktemp "$SOURCE_LIST_PATH.XXXXXXXX")
  printf '%s\n' "$REPO_ENTRY" > "$temp_list"
  chmod 644 "$temp_list"
  mv -fT -- "$temp_list" "$SOURCE_LIST_PATH"
  info "   ${DIM}$REPO_ENTRY$NC"
}

# 安装软件包
install_package() {
  step "更新软件包列表 ..."
  apt-get -o APT::Update::Error-Mode=any update -qq

  step "安装 q ..."
  if ! apt-get install -y -qq q; then
    warn "软件包安装失败，建议："
    info "   1. 检查仓库配置: $SOURCE_LIST_PATH"
    info "   2. 确认网络连接正常"
    exit 1
  fi

  if ! command -v q &> /dev/null; then
    die "软件包安装后未找到可执行文件"
  fi

  section "安装版本"
  q -V | sed 's/^/   /'
}

# 主流程
main() {
  check_root
  temp_key='' temp_ring='' temp_list=''
  lt_log_begin q.install
  trap 'lt_log_finish "$?"; rm -f -- "$temp_key" "$temp_ring" "$temp_list"' EXIT
  page "安装 q（DNS 查询工具）"
  check_deps
  create_keyring_dir
  import_gpg_key
  add_repository
  install_package
  printf '\n'
  ok "安装完成。用法示例：${CYAN}q example.com$NC"
}

# 执行主函数
main
__LT_PAYLOAD_END__
}

payload_Debian_singbox_sh() {
cat <<'__LT_PAYLOAD_END__'
#!/usr/bin/env bash
# 由 build.sh 生成，请修改 src/singbox.sh 和 lib/ 下的公共库。
#
# sing-box 安装与 AnyTLS / AnyReality 节点配置（Debian 12 / 13）
#
# 在 fixed_script.sh（Manus AI 生成的 AnyTLS/AnyReality 配置脚本）的基础上优化，
# 同时保留原 singbox.sh 的功能：从 sing-box 官方 apt 源安装 / 升级程序。
#
# 用法：
#   sudo bash singbox.sh             交互式菜单
#   sudo bash singbox.sh --install   只安装 / 升级 sing-box 程序
#   sudo bash singbox.sh --link      显示节点链接
#
# 与 fixed_script.sh 的不同：
#   * 从官方 apt 源安装稳定版并校验签名密钥；原脚本用 curl | sh 安装测试版（--beta）
#   * 选错配置模式时直接返回；原脚本会写出一个没有任何入站的配置并重启服务
#   * 暂存并检查配置和证书，备份后再替换；重启验证失败时回滚文件并尝试恢复服务
#   * 端口检查改用系统自带的 ss，不再安装 net-tools；重新配置时 sing-box 自己占着的端口不算冲突
#   * 取公网 IP 的函数不再叫 ip（原脚本把系统的 ip 命令覆盖了），并有多个备用地址；
#     IPv6 地址在链接里加方括号，密码做 URL 编码
#   * 配置、私钥、节点信息（含密码）只有 root 和 sing-box 服务用户能读
#   * 卸载用 apt 删除软件包，删除配置和软件源前分别确认
#   * 所有提问从 /dev/tty 读，用 bash <(curl ...) 或从主菜单调用时都能正常交互

set -uo pipefail
export DEBIAN_FRONTEND=noninteractive

SB_DIR="/etc/sing-box"
CONFIG_FILE="$SB_DIR/config.json"
TLS_DIR="$SB_DIR/anytls/tls"
INFO_FILE="/root/.sb_info.json"
SERVICE="sing-box"

KEYRING="/etc/apt/keyrings/sagernet.asc"
SOURCE_LIST="/etc/apt/sources.list.d/sagernet.list"
GPG_KEY_URL="https://sing-box.app/gpg.key"

DEFAULT_SNI="genshin.hoyoverse.com"
MIN_VERSION="1.12.0"   # AnyTLS 入站从 1.12.0 开始支持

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

usage() {
    cat <<EOF
用法: sudo bash ${0##*/} [选项]

  （不带参数）   打开交互式菜单
  --install      只安装 / 升级 sing-box 程序（官方 apt 源）
  --link         显示节点链接
  -h, --help     显示本帮助
EOF
}

# -----------------------------------------------------------------------------
# 工具函数
# -----------------------------------------------------------------------------
# 新装的 VPS 上 unattended-upgrades 经常持有 dpkg 锁，最多等 120 秒
apt_get() { apt-get -o DPkg::Lock::Timeout=120 "$@"; }

sb_installed() { command -v sing-box >/dev/null 2>&1; }
sb_version()   { sing-box version 2>/dev/null | awk 'NR == 1 { print $NF }'; }

# 端口被其他程序占用时返回 0；sing-box 自己占着的不算，重新配置后会重启它
port_busy() {
    local out
    out=$(ss -Htulnp "sport = :$1" 2>/dev/null) || return 1
    [[ -n $out ]] && grep -qv '"sing-box"' <<<"$out"
}

# 公网 IP，IPv6 带方括号；多个地址依次尝试
SERVER_HOST=''
public_host() {
    [[ -n $SERVER_HOST ]] && { printf '%s' "$SERVER_HOST"; return; }
    local u a
    for u in https://api.ipify.org https://ifconfig.me https://ipv4.icanhazip.com; do
        a=$(curl -fs4 --max-time 5 "$u" 2>/dev/null | tr -d '[:space:]')
        [[ $a =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]] && { SERVER_HOST=$a; printf '%s' "$a"; return; }
    done
    for u in https://api64.ipify.org https://ifconfig.me https://ipv6.icanhazip.com; do
        a=$(curl -fs6 --max-time 5 "$u" 2>/dev/null | tr -d '[:space:]')
        [[ $a =~ ^[0-9A-Fa-f:]+$ && $a == *:* ]] && { SERVER_HOST="[$a]"; printf '%s' "$SERVER_HOST"; return; }
    done
    return 1
}

# 含私钥和密码的文件：只给 root 和 sing-box 服务用户读
protect() {
    local user group
    user=$(systemctl show -p User --value "$SERVICE" 2>/dev/null) || return 1
    if [[ -n $user && $user != root ]]; then
        group=$(id -gn "$user") || return 1
        chown root:"$group" "$@" && chmod 640 "$@"
    else
        chown root:root "$@" && chmod 600 "$@"
    fi
}

# -----------------------------------------------------------------------------
# 安装 sing-box（官方 apt 源）
# -----------------------------------------------------------------------------
install_singbox() {
    local missing=() tmp
    command -v curl    >/dev/null 2>&1 || missing+=(curl)
    command -v gpg     >/dev/null 2>&1 || missing+=(gpg)
    command -v jq      >/dev/null 2>&1 || missing+=(jq)
    command -v openssl >/dev/null 2>&1 || missing+=(openssl)
    if (( ${#missing[@]} )); then
        step "安装依赖：${missing[*]} ..."
        { apt_get -o APT::Update::Error-Mode=any update -qq && apt_get install -y -qq "${missing[@]}"; } || { warn "依赖安装失败"; return 1; }
    fi

    step "配置 sing-box 官方软件源..."
    install -d -m 755 /etc/apt/keyrings || return 1
    tmp=$(mktemp "$KEYRING.XXXXXXXX") || return 1
    if ! curl -fsSL "$GPG_KEY_URL" -o "$tmp" || ! gpg --show-keys "$tmp" >/dev/null 2>&1; then
        rm -f -- "$tmp"
        warn "下载或校验签名密钥失败：$GPG_KEY_URL"
        return 1
    fi
    if ! chmod 644 "$tmp" || ! mv -fT -- "$tmp" "$KEYRING"; then
        rm -f -- "$tmp"
        warn "安装签名密钥失败：$KEYRING"
        return 1
    fi
    tmp=$(mktemp "$SOURCE_LIST.XXXXXXXX") || return 1
    if ! printf 'deb [arch=%s signed-by=%s] https://deb.sagernet.org/ * *\n' \
        "$(dpkg --print-architecture)" "$KEYRING" > "$tmp" ||
       ! chmod 644 "$tmp" || ! mv -fT -- "$tmp" "$SOURCE_LIST"; then
        rm -f -- "$tmp"
        warn "写入软件源失败：$SOURCE_LIST"
        return 1
    fi

    step "安装 sing-box..."
    apt_get -o APT::Update::Error-Mode=any update -qq || { warn "apt update 失败，请检查网络和 $SOURCE_LIST"; return 1; }
    apt_get install -y sing-box || { warn "sing-box 安装失败"; return 1; }
    hash -r
    sb_installed || { warn "安装后找不到 sing-box 命令"; return 1; }
    ok "sing-box $(sb_version) 已安装"
}

# -----------------------------------------------------------------------------
# 配置节点
# -----------------------------------------------------------------------------
# ask_port <名称> <默认端口> [不能相同的端口]
ask_port() {
    local label=$1 def=$2 other=${3:-} p
    while true; do
        p=$(ask_value "$label 端口" "$def" '^[0-9]{1,5}$') || return 2
        p=$((10#$p))
        if (( p < 1 || p > 65535 )); then warn "端口必须在 1-65535 之间"; continue; fi
        if [[ $p == "$other" ]]; then warn "两个协议不能用同一个端口"; continue; fi
        if port_busy "$p"; then
            warn "端口 $p 已被其他程序占用："
            ss -Htulnp "sport = :$p" >&2
            continue
        fi
        printf '%s' "$p"
        return
    done
}

ask_password() {
    local pw
    pw=$(ask_value "$1 密码（不回显，回车随机生成）" "" '^[^[:space:]]{0,128}$' '最多 128 个字符，不能包含空白。' hidden) || return 2
    [[ -n $pw ]] || pw=$(openssl rand -hex 16) || return 1
    printf '%s' "$pw"
}

gen_cert() {
    local dir=$2
    openssl req -x509 -nodes -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 \
        -keyout "$dir/server.key" -out "$dir/server.crt" \
        -subj "/CN=$1" -addext "subjectAltName=DNS:$1" -days 3650 >/dev/null 2>&1 || return 1
    protect "$dir/server.key" && chmod 644 "$dir/server.crt"
}

# 防火墙：ufw 开着时询问是否放行（AnyTLS 只用 TCP）
open_firewall() {
    local p
    command -v ufw >/dev/null 2>&1 || return 0
    ufw status 2>/dev/null | grep -q '^Status: active' || return 0
    if ask_yn "检测到 ufw 防火墙已开启，放行端口 $* (TCP) 吗？" y; then
        for p in "$@"; do ufw allow "$p/tcp" >/dev/null && info "   已放行 $p/tcp"; done
    fi
}

# 在目标目录内原子替换，节点信息与配置可能分属不同文件系统。
replace_file() {
    local tmp
    tmp=$(mktemp "$2.XXXXXXXX") || return 1
    if ! cp -aT -- "$1" "$tmp" || ! mv -fT -- "$tmp" "$2"; then
        rm -f -- "$tmp"
        return 1
    fi
}

backup_file() {
    local src=$1 dest=$2
    [[ -f $src && ! -L $src ]] && cp -aT -- "$src" "$dest"
}

# 仅由 apply_config 的 EXIT trap 调用，使用其局部变量。备份始终保留。
finish_config() {
    local i failed=0 restored_state
    trap '' HUP INT TERM
    if (( ! committed && touched )); then
        for (( i=touched-1; i>=0; i-- )); do
            if (( existed[i] )); then
                [[ -f $backup/${names[i]} ]] && replace_file "$backup/${names[i]}" "${targets[i]}" || failed=1
            else
                rm -f -- "${targets[i]}" || failed=1
            fi
        done
        if (( failed )); then
            warn "文件回滚不完整，请立即检查 $backup 和服务状态。"
        fi
        if (( enabling )); then
            systemctl disable "$SERVICE" || warn "无法恢复原来的开机启动设置"
        fi
        if (( restarting )); then
            if [[ $active == active ]]; then
                if (( failed )) || ! systemctl restart "$SERVICE" || ! sleep 1 ||
                   ! systemctl is-active --quiet "$SERVICE"; then
                    warn "无法确认旧服务已恢复，请检查 $backup 和服务日志。"
                fi
            elif ! systemctl stop "$SERVICE" ||
                 ! restored_state=$(systemctl show -p ActiveState --value "$SERVICE") ||
                 [[ $restored_state != inactive ]]; then
                warn "无法确认服务已恢复停止状态，请手动检查。"
            fi
        fi
    fi
    rm -rf -- "$stage" || warn "清理暂存目录失败，请检查 $stage"
}

apply_config() (
    local ib=$1 ci=$2 sni=$3 stage backup active enabled file i
    local committed=0 touched=0 enabling=0 restarting=0
    local existed=() names=(config.json info) targets=("$CONFIG_FILE" "$INFO_FILE")
    [[ ! -L $SB_DIR ]] || return 1
    [[ -d $SB_DIR ]] || mkdir -m 755 -- "$SB_DIR" || return 1
    if [[ -n $sni ]]; then
        [[ ! -L ${TLS_DIR%/*} && ! -L $TLS_DIR ]] || return 1
        names+=(server.key server.crt)
        targets+=("$TLS_DIR/server.key" "$TLS_DIR/server.crt")
    fi
    stage=$(mktemp -d "$SB_DIR/.stage.XXXXXXXX") || return 1
    trap finish_config EXIT
    trap 'exit 1' HUP INT TERM
    mkdir "$stage/check" || return 1
    if [[ -n $sni ]]; then
        gen_cert "$sni" "$stage" || { warn "生成证书失败"; return 1; }
    fi
    printf '%s\n' "$ci" > "$stage/info" && chmod 600 "$stage/info" || return 1
    jq -n --argjson ib "$ib" '{log: {level: "info", timestamp: true}, inbounds: $ib}' > "$stage/config.json" || return 1
    protect "$stage/config.json" || return 1
    # 官方服务合并同目录的 JSON。检查副本引用新证书，正式配置仍使用固定路径。
    shopt -s nullglob dotglob
    for file in "$SB_DIR"/*.json; do
        [[ $file == "$CONFIG_FILE" ]] && continue
        [[ -f $file ]] && cp -L -- "$file" "$stage/check/" || return 1
    done
    jq --arg dir "$stage" '(.inbounds[] | select(.tag == "anytls-in") | .tls) |=
        (.certificate_path = ($dir + "/server.crt") | .key_path = ($dir + "/server.key"))' \
        "$stage/config.json" > "$stage/check/config.json" || return 1
    sing-box check -C "$stage/check" >/dev/null 2>&1 || { warn "暂存配置检查失败"; return 1; }

    active=$(systemctl show -p ActiveState --value "$SERVICE") || return 1
    enabled=$(systemctl show -p UnitFileState --value "$SERVICE") || return 1
    [[ $active == active || $active == inactive || $active == failed ]] || return 1
    [[ $enabled == enabled || $enabled == disabled ]] || return 1
    backup=$(mktemp -d "$CONFIG_FILE.bak.XXXXXXXX") || return 1
    for i in "${!targets[@]}"; do
        [[ ! -L ${targets[i]} ]] || { warn "拒绝替换符号链接"; return 1; }
        existed[i]=0
        [[ -e ${targets[i]} ]] || continue
        existed[i]=1
        backup_file "${targets[i]}" "$backup/${names[i]}" || { warn "备份失败，未替换配置"; return 1; }
    done
    info " 旧文件备份目录：$backup"
    if [[ -n $sni ]]; then
        mkdir -p -- "$TLS_DIR" || return 1
    fi
    for i in "${!targets[@]}"; do
        touched=$((i+1))
        replace_file "$stage/${names[i]}" "${targets[i]}" || return 1
    done
    sing-box check -C "$SB_DIR" >/dev/null 2>&1 || return 1
    if [[ $enabled == disabled ]]; then
        enabling=1
        systemctl enable "$SERVICE" || return 1
    fi
    restarting=1
    systemctl restart "$SERVICE" && sleep 1 && systemctl is-active --quiet "$SERVICE" || return 1
    committed=1
)

configure() {
    local mode rp='' rpw rsni kp priv pub sid ap='' apw asni=''
    local ib='[]' ci='{}' c

    if ! sb_installed; then
        lt_run singbox.install install_singbox || return 1
    fi
    if ! dpkg --compare-versions "$(sb_version)" ge "$MIN_VERSION" 2>/dev/null; then
        warn "当前 sing-box 版本 $(sb_version) 不支持 AnyTLS（需要 $MIN_VERSION 以上），请先用菜单升级。"
        return 1
    fi
    for c in jq openssl; do
        command -v "$c" >/dev/null 2>&1 || { warn "缺少 $c，请先用菜单「安装 / 升级 sing-box」"; return 1; }
    done

    menu_reset
    MENU_HEADER=(" 重新配置会覆盖现有节点，原配置会先备份。")
    menu_item 1 "仅 AnyReality" "on|推荐" "借用目标网站的证书，无需自备域名。" "仅 AnyReality" "无需自备域名"
    menu_item 2 "仅 AnyTLS" "info|自签证书" "客户端需跳过证书验证，节点使用自签证书。" "仅 AnyTLS" "需跳过证书验证"
    menu_item 3 "双协议" "info|两个端口" "AnyTLS 需跳过证书验证。AnyReality 和 AnyTLS 各用一个端口。" "双协议" "AnyTLS 跳过证书验证"
    menu_blank
    menu_item 0 "返回"
    menu_run "sing-box $G_ARROW 配置节点" 0 1
    mode=$MENU_CHOICE
    [[ $mode == 0 ]] && return 2
    page "sing-box $G_ARROW 配置节点"

    if [[ $mode == 1 || $mode == 3 ]]; then
        section AnyReality
        rp=$(ask_port AnyReality 1443) || return $?
        rpw=$(ask_password AnyReality) || return $?
        rsni=$(ask_value "Reality 目标网站（需支持 TLS 1.3）" "$DEFAULT_SNI" '^[A-Za-z0-9.-]+$') || return 2
        kp=$(sing-box generate reality-keypair 2>/dev/null) || return 1
        priv=$(awk '/^PrivateKey/ { print $2 }' <<<"$kp")
        pub=$(awk '/^PublicKey/ { print $2 }' <<<"$kp")
        [[ -n $priv && -n $pub ]] || { warn "生成 Reality 密钥失败"; return 1; }
        sid=$(openssl rand -hex 8) || return 1

        ib=$(jq --arg p "$rp" --arg w "$rpw" --arg s "$rsni" --arg k "$priv" --arg id "$sid" '. + [{
            type: "anytls",
            tag: "anyreality-in",
            listen: "::",
            listen_port: ($p | tonumber),
            users: [{name: "user", password: $w}],
            padding_scheme: ["stop=8","0=30-30","1=100-400","2=400-500,c,500-1000,c,500-1000,c,500-1000,c,500-1000","3=9-9,500-1000","4=500-1000","5=500-1000","6=500-1000","7=500-1000"],
            tls: {
                enabled: true,
                server_name: $s,
                reality: {
                    enabled: true,
                    handshake: {server: $s, server_port: 443},
                    private_key: $k,
                    short_id: [$id]
                }
            }
        }]' <<<"$ib") || return 1
        ci=$(jq --arg p "$rp" --arg w "$rpw" --arg s "$rsni" --arg pk "$pub" --arg id "$sid" \
            '. + {reality: {port: $p, pwd: $w, sni: $s, pk: $pk, id: $id}}' <<<"$ci") || return 1
    fi

    if [[ $mode == 2 || $mode == 3 ]]; then
        section AnyTLS
        ap=$(ask_port AnyTLS 2026 "$rp") || return $?
        apw=$(ask_password AnyTLS) || return $?
        asni=$(ask_value "证书域名（自签证书，随便填）" "$DEFAULT_SNI" '^[A-Za-z0-9.-]+$') || return 2

        ib=$(jq --arg p "$ap" --arg w "$apw" --arg cert "$TLS_DIR/server.crt" --arg key "$TLS_DIR/server.key" '. + [{
            type: "anytls",
            tag: "anytls-in",
            listen: "::",
            listen_port: ($p | tonumber),
            users: [{password: $w}],
            padding_scheme: ["stop=6","0=23-23","1=50-200","2=330-400,c,500-600,c,700-750,c,780-790,c,800-1200","3=1-1,2800-998","4=670-1800","5=340-600"],
            tls: {
                enabled: true,
                certificate_path: $cert,
                key_path: $key
            }
        }]' <<<"$ib") || return 1
        ci=$(jq --arg p "$ap" --arg w "$apw" --arg s "$asni" \
            '. + {anytls: {port: $p, pwd: $w, sni: $s}}' <<<"$ci") || return 1
    fi

    step "暂存并检查配置..."
    lt_run singbox.configure apply_config "$ib" "$ci" "$asni" || { warn "更新失败，请检查配置和服务状态。"; return 1; }
    ok "sing-box 已按新配置启动"
    open_firewall $rp $ap      # 故意不加引号：没配置的协议端口为空，不传
    show_links
}

# -----------------------------------------------------------------------------
# 节点链接
# -----------------------------------------------------------------------------
show_links() {
    local host name p w s k d
    [[ -f $INFO_FILE ]] || { warn "还没有配置过节点（找不到 $INFO_FILE）"; return 1; }
    command -v jq >/dev/null 2>&1 || { warn "缺少 jq，请先用菜单「安装 / 升级 sing-box」"; return 1; }
    host=$(public_host) || { warn "获取公网 IP 失败，链接里用 <服务器IP> 代替"; host='<服务器IP>'; }
    name=${host//[\[\]]/}

    # 链接单独占一行、不加缩进和颜色，方便整行复制
    if jq -e .reality "$INFO_FILE" >/dev/null 2>&1; then
        read -r p w s k d < <(jq -r '.reality | [.port, (.pwd | @uri), .sni, .pk, .id] | @tsv' "$INFO_FILE")
        section "AnyReality $G_DOT 端口 $p"
        printf 'anytls://%s@%s:%s/?sni=%s&fp=chrome&pbk=%s&sid=%s#AnyReality_%s\n' "$w" "$host" "$p" "$s" "$k" "$d" "$name"
    fi
    if jq -e .anytls "$INFO_FILE" >/dev/null 2>&1; then
        read -r p w s < <(jq -r '.anytls | [.port, (.pwd | @uri), .sni] | @tsv' "$INFO_FILE")
        section "AnyTLS $G_DOT 端口 $p"
        printf 'anytls://%s@%s:%s/?sni=%s&insecure=1#AnyTLS_%s\n' "$w" "$host" "$p" "$s" "$name"
    fi
    printf '\n %s把整行链接导入支持 AnyTLS 的客户端（sing-box 1.12+、mihomo 等）。%s\n' "$DIM" "$NC"
}

# -----------------------------------------------------------------------------
# 服务管理 / 卸载
# -----------------------------------------------------------------------------
# 返回 2 表示选了「返回」，不用停下来
manage_service() {
    local crumb="sing-box $G_ARROW 服务" def=1
    menu_reset
    status_header
    if systemctl is-active --quiet "$SERVICE" 2>/dev/null; then
        def=3
        menu_item 1 "启动服务" "off|运行中" "服务已在运行，选择后会启用开机自启。" "启动服务" "启用开机自启"
        menu_item 2 "停止服务" "warn|会断开" "现有节点连接会断开，开机自启设置不变。" "停止服务" "节点连接会断开"
    else
        menu_item 1 "启动服务" "info|开机自启" "立即启动 sing-box，并设为开机自启。" "启动服务" "启动并设为自启"
        menu_item 2 "停止服务" "off|未运行" "服务当前未运行，无需停止。" "停止服务" "当前无需停止"
    fi
    menu_item 3 "重启服务" "info|短暂中断" "连接可能短暂中断，服务将重新加载配置。" "重启服务" "会断开并重载配置"
    menu_blank
    menu_item 0 "返回"
    menu_run "$crumb" 0 "$def"
    case $MENU_CHOICE in
        1) page "$crumb"; lt_run singbox.start systemctl enable --now "$SERVICE" && ok "已启动" ;;
        2) page "$crumb"; lt_run singbox.stop systemctl stop "$SERVICE" && ok "已停止" ;;
        3) page "$crumb"; lt_run singbox.restart systemctl restart "$SERVICE" && ok "已重启" ;;
        *) return 2 ;;
    esac
}

show_logs() {
    section "服务状态"
    systemctl status "$SERVICE" --no-pager 2>&1 | head -n 12
    section "最近 50 行日志"
    journalctl -u "$SERVICE" -n 50 --no-pager
}

# >>> lib/service.sh >>>
# 只匹配调用方指定的软件包。查询全表才能区分「没有安装」和「查询失败」。
# 调用方声明 local installed=() 保存结果，避免经管道丢失状态。
removal_packages() {
    local rows name status wanted
    installed=()
    rows=$(dpkg-query -W -f='${Package} ${db:Status-Status}\n') && [[ -n $rows ]] || return 1
    while read -r name status; do
        [[ -n $name && -n $status ]] || return 1
        [[ $name != containerd.io ]] || continue
        for wanted in "$@"; do
            [[ $name == "$wanted" ]] || continue
            case $status in
                installed) installed+=("$name") ;;
                config-files|not-installed) ;;
                *) return 1 ;;
            esac
        done
    done <<<"$rows"
    return 0
}

# 调用方用 local units=() 接收需要停用的单元，所有检查完成前不操作服务。
removal_units() {
    local unit load
    units=()
    for unit in "$@"; do
        load=$(systemctl show -p LoadState --value "$unit") || { warn "查询 $unit 失败"; return 1; }
        case $load in
            not-found) ;;
            loaded) units+=("$unit") ;;
            *) warn "$unit 加载状态异常，已停止操作"; return 1 ;;
        esac
    done
}

stop_and_remove() {
    local unit state
    (( ${#installed[@]} )) || return 1
    for unit in "${units[@]}"; do
        systemctl disable --now "$unit" || { warn "停止或禁用 $unit 失败"; return 1; }
        state=$(systemctl show -p ActiveState --value "$unit") || return 1
        [[ $state == inactive ]] || { warn "无法确认 $unit 已停止"; return 1; }
    done
    # 不使用 purge，保证清理配置前还可以选择保留。
    apt_get remove -y "${installed[@]}" || { warn "卸载软件包失败，请核对已停用的服务。"; return 1; }
    removal_packages "$@" && (( ! ${#installed[@]} )) || { warn "无法确认软件包已卸载"; return 1; }
    systemctl daemon-reload || { warn "重新加载服务失败"; return 1; }
}

# 软件包已移除后再次清理，不接管第三方安装或仍由其他服务使用的数据。
check_leftovers() {
    local bin
    if (( ${#units[@]} )); then
        warn "仍有服务单元 ${units[*]}，保留已有文件。"
        return 1
    fi
    for bin in "$@"; do
        if command -v "$bin" >/dev/null 2>&1; then
            warn "仍能找到 $bin，请先确认其他安装来源，暂不清理。"
            return 1
        fi
    done
}
# <<< lib/service.sh <<<

uninstall() {
    local installed=() units=() leftovers=0
    local candidates=(sing-box sing-box-beta)
    removal_packages "${candidates[@]}" || { warn "查询软件包状态失败"; return 1; }
    removal_units "$SERVICE" || return 1
    if (( ! ${#installed[@]} )); then
        check_leftovers sing-box || return 1
        ask_yn "未检测到 sing-box 软件包，逐项检查上次保留的文件吗？" n || { LT_LOG_RESULT=cancelled; return 0; }
        leftovers=1
    else
        ask_yn "卸载 sing-box 吗？" n || { LT_LOG_RESULT=cancelled; return 0; }
        stop_and_remove "${candidates[@]}" || return 1
    fi
    local cleaned=0
    if ask_yn "同时删除配置、证书和节点信息（$SB_DIR、$INFO_FILE）吗？" n; then
        rm -rf -- "$SB_DIR" || return 1
        rm -f -- "$INFO_FILE" || return 1
        cleaned=1
    fi
    if ask_yn "同时删除 sing-box 的 apt 软件源吗？" n; then
        rm -f -- "$SOURCE_LIST" "$KEYRING" || return 1
        cleaned=1
    fi
    if (( leftovers && ! cleaned )); then LT_LOG_RESULT=cancelled; info " 已保留全部残留文件。"
    elif (( leftovers )); then ok "残留检查完成"; else ok "卸载完成"; fi
}

# -----------------------------------------------------------------------------
# 菜单
# -----------------------------------------------------------------------------
# 已配置的节点，如「AnyReality 端口 1443，AnyTLS 端口 2026」，没有时为空
node_summary() {
    [[ -f $INFO_FILE ]] && command -v jq >/dev/null 2>&1 || return 0
    jq -r '[(if .reality then "AnyReality 端口 \(.reality.port)" else empty end),
            (if .anytls then "AnyTLS 端口 \(.anytls.port)" else empty end)] | join("，")' "$INFO_FILE" 2>/dev/null
}

# status_header：程序和节点状态放进 MENU_HEADER
status_header() {
    local v nodes
    if sb_installed; then
        v=$(sb_version)
        if systemctl is-active --quiet "$SERVICE" 2>/dev/null; then badge "on|$v 运行中"; else badge "warn|$v 未运行"; fi
    else
        badge "off|未安装"
    fi
    kv sing-box "$BADGE"; MENU_HEADER+=("$KV")
    nodes=$(node_summary)
    if [[ -n $nodes ]]; then badge "on|$nodes"; else badge "off|未配置"; fi
    kv 节点 "$BADGE"; MENU_HEADER+=("$KV")
}

menu() {
    local last=1 installed=0 nodes
    while true; do
        menu_reset
        status_header
        sb_installed && installed=1 || installed=0
        nodes=$(node_summary)
        menu_group "节点"
        if [[ -n $nodes ]]; then
            menu_item 1 "重新配置节点" "info|会覆盖" "会覆盖现有节点，原配置会先备份。可选 AnyReality 或 AnyTLS。" "重新配置节点" "先备份再覆盖节点"
            menu_item 2 "显示节点链接" "info|含密码" "链接含密码，请妥善保管。复制整行导入客户端。" "显示节点链接" "含密码，请勿外泄"
        else
            menu_item 1 "安装并配置节点" "info|选择协议" "未安装时先安装 sing-box，再配置 AnyReality 或 AnyTLS。" "安装并配置节点" "先安装再选择协议"
            menu_item 2 "显示节点链接" "off|未配置" "请先配置节点，再查看客户端导入链接。" "显示节点链接" "请先配置节点"
        fi
        menu_group "服务"
        if (( installed )); then
            menu_item 3 "服务管理" "" "启动、停止或重启 sing-box。停止或重启会中断连接。" "服务管理" "停止或重启会断线"
            menu_item 4 "状态和日志" "info|最近 50 行" "查看服务状态和最近 50 行日志。" "状态和日志" "查看最近 50 行日志"
            menu_item 5 "升级 sing-box" "info|当前 $(sb_version)" "通过官方 apt 源升级 sing-box。" "升级 sing-box" "使用官方 apt 源"
            menu_item 6 "卸载 sing-box" "warn|节点会断开" "节点会断开。可选删除配置、证书和节点信息，默认保留。" "卸载 sing-box" "会断线，配置可保留"
        else
            menu_item 3 "服务管理" "off|未安装" "安装 sing-box 后可启动、停止或重启服务。" "服务管理" "请先安装 sing-box"
            menu_item 4 "状态和日志" "off|未安装" "安装 sing-box 后可查看服务状态和最近 50 行日志。" "状态和日志" "请先安装 sing-box"
            menu_item 5 "只安装 sing-box" "info|官方 apt 源" "从官方 apt 源安装 sing-box，不配置节点。" "只安装 sing-box" "不配置节点"
            menu_item 6 "检查卸载残留" "info|默认保留" "逐项确认是否删除配置、证书、节点信息和软件源，默认保留。" "检查卸载残留" "逐项确认，默认保留"
        fi
        menu_blank
        menu_item 0 "$BACK_LABEL"
        menu_run "sing-box 节点" 0 "$last"
        last=$MENU_CHOICE
        case $MENU_CHOICE in
            1) page "sing-box $G_ARROW 配置节点"; configure; [[ $? == 2 ]] && continue ;;
            2) page "sing-box $G_ARROW 节点链接"; show_links ;;
            3) manage_service; [[ $? == 2 ]] && continue ;;
            4) page "sing-box $G_ARROW 状态和日志"; show_logs ;;
            5) page "sing-box $G_ARROW 安装 / 升级"; lt_run singbox.install install_singbox ;;
            6) page "sing-box $G_ARROW 卸载与残留检查"; lt_run singbox.uninstall uninstall ;;
            *) clear_screen; return 0 ;;
        esac
        pause
    done
}

main() {
    local action=''
    (( $# <= 1 )) || die "不接受附加参数，请使用 --help 查看用法。"
    case ${1:-} in
        --install) action=install ;;
        --link)    action=link ;;
        -h|--help) usage; exit 0 ;;
        '') (( $# == 0 )) || die "参数不能为空。" ;;
        *) usage >&2; die "未知参数：$1" ;;
    esac
    [[ $EUID -eq 0 ]] || die "请使用 root 权限运行：sudo bash $0"

    case $action in
        install) lt_run singbox.install install_singbox ;;
        link)    show_links ;;
        '')
            (( HAVE_TTY )) || die "需要交互式终端。"
            menu ;;
    esac
}

trap 'lt_log_finish "$?"' EXIT
main "$@"
__LT_PAYLOAD_END__
}

payload_Debian_ssh_keyonly_sh() {
cat <<'__LT_PAYLOAD_END__'
#!/usr/bin/env bash
# 由 build.sh 生成，请修改 src/ssh-keyonly.sh 和 lib/ 下的公共库。
#
# SSH 禁止密码登录，只允许密钥登录（Debian 12 / 13）
#
# 用法：
#   sudo bash ssh-keyonly.sh            交互式菜单
#   sudo bash ssh-keyonly.sh --status   只查看当前实际生效的登录设置
#   sudo bash ssh-keyonly.sh --restore  删除本脚本的配置，恢复原来的登录方式
#
# 做法：不改 /etc/ssh/sshd_config 本身，只写一个单独的文件
# /etc/ssh/sshd_config.d/00-linux-tools-keyonly.conf，恢复时删掉它即可。
#   * sshd 对同一个选项只认第一次出现的值。Debian 的 sshd_config 开头就 Include 了 sshd_config.d/*.conf，
#     文件名用 00 开头，能排在 cloud-init 写的 50-cloud-init.conf（常见内容 PasswordAuthentication yes）前面
#
# 与常见教程的不同：
#   * 不设 UsePAM no。Debian 上关掉 PAM 后，登录面板（pam_motd）、资源限制（pam_limits）、
#     systemd 登录会话都会失效。关掉 KbdInteractiveAuthentication 后，PAM 就不会再询问密码
#   * ChallengeResponseAuthentication 从 OpenSSH 8.7 起改名为 KbdInteractiveAuthentication，这里用新名字
#   * 应用前检查各用户有没有可用的公钥，一把都没有就拒绝，避免把自己锁在外面
#   * 写入后先用 sshd -t 检查语法、用 sshd -T 确认真的生效，不对就自动撤销；最后 reload 而不是 restart，
#     已经连着的会话不受影响。Debian 的服务名是 ssh，sshd 只是别名

set -uo pipefail

CONF_DIR="/etc/ssh/sshd_config.d"
CONF="$CONF_DIR/00-linux-tools-keyonly.conf"
MAIN_CONF="/etc/ssh/sshd_config"
SSHD=$(command -v sshd 2>/dev/null || echo /usr/sbin/sshd)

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

usage() {
    cat <<EOF
用法: sudo bash ${0##*/} [选项]

  （不带参数）   打开交互式菜单
  --status       查看 sshd -T 解析的 SSH 登录设置
  --restore      删除本脚本的配置，恢复原来的登录方式
  -h, --help     显示本帮助
EOF
}

# -----------------------------------------------------------------------------
# 读取 sshd 实际生效的配置
# -----------------------------------------------------------------------------
# sshd -t / -T 需要这个目录；sshd 没在运行时可能不存在
prep_sshd() { [[ -d /run/sshd ]] || mkdir -p -m 0755 /run/sshd; }

SSHD_T=''
load_effective() { prep_sshd; SSHD_T=$("$SSHD" -T 2>/dev/null) || SSHD_T=''; }

# eff <选项名，小写>：取 sshd -T 输出里的值
eff() { awk -v k="$1" '$1 == k { $1 = ""; sub(/^ /, ""); print; exit }' <<<"$SSHD_T"; }

yn_text() {
    case $1 in
        yes) printf '允许' ;;
        no)  printf '禁止' ;;
        *)   printf '%s' "${1:-未知}" ;;
    esac
}

# 当前是哪个用户在操作（通过 sudo 时取原用户）
current_user() { printf '%s' "${SUDO_USER:-root}"; }

# 可以登录的用户：root，以及 UID ≥ 1000、shell 不是 nologin/false 的普通用户
login_users() {
    getent passwd | awk -F: '$1 == "root" || ($3 >= 1000 && $3 < 65534 && $7 !~ /(nologin|false)$/) { print $1 }'
}

# keys_of <用户>：该用户 authorized_keys 里有效公钥的数量（按 sshd 的 AuthorizedKeysFile 设置查找）
keys_of() {
    local user=$1 home files f n=0
    home=$(getent passwd "$user" | cut -d: -f6)
    [[ -n $home ]] || { echo 0; return; }
    files=$(eff authorizedkeysfile)
    [[ -n $files ]] || files=".ssh/authorized_keys .ssh/authorized_keys2"
    # OpenSSH 的 none 关闭公钥文件查找，不能误把家目录里的同名文件当作登录凭据。
    [[ $files != none ]] || { echo 0; return; }
    for f in $files; do      # 这里需要按空格拆分，故意不加引号
        f=${f//"%h"/$home}
        f=${f//"%u"/$user}
        [[ $f == /* ]] || f="$home/$f"
        [[ -f $f ]] || continue
        n=$(( n + $(ssh-keygen -lf "$f" 2>/dev/null | wc -l) ))
    done
    echo "$n"
}

# yn_badge <yes|no> <yes 时的级别> <no 时的级别>：允许 / 禁止，带颜色，放进 BADGE
yn_badge() {
    case $1 in
        yes) badge "$2|允许" ;;
        no)  badge "$3|禁止" ;;
        *)   badge "info|$(yn_text "$1")" ;;
    esac
}

# status_rows：当前实际生效的登录设置，每行放进 STATUS_ROWS；读不到 sshd 配置时返回 1
status_rows() {
    STATUS_ROWS=()
    load_effective
    if [[ -z $SSHD_T ]]; then
        STATUS_ROWS=(" $RED$G_ERR 无法读取 sshd 配置（sshd -T 失败），配置文件可能有错误$NC")
        return 1
    fi
    KV_W=12
    yn_badge "$(eff passwordauthentication)" warn on;        kv 密码登录 "$BADGE";     STATUS_ROWS+=("$KV")
    yn_badge "$(eff kbdinteractiveauthentication)" warn on;  kv 键盘交互登录 "$BADGE ${DIM}（PAM 通过它询问密码）$NC"; STATUS_ROWS+=("$KV")
    yn_badge "$(eff pubkeyauthentication)" on danger;        kv 密钥登录 "$BADGE";     STATUS_ROWS+=("$KV")
    yn_badge "$(eff permitemptypasswords)" danger on;        kv 空密码登录 "$BADGE";   STATUS_ROWS+=("$KV")
    kv "root 登录" "$(eff permitrootlogin)";                                         STATUS_ROWS+=("$KV")
    if [[ -f $CONF ]]; then
        if [[ $(eff passwordauthentication) != no || $(eff kbdinteractiveauthentication) != no || $(eff pubkeyauthentication) != yes ]]; then
            badge "warn|配置存在，但未确认仅允许密钥登录"
        elif systemctl is-active --quiet ssh.service sshd.service ssh.socket 2>/dev/null; then
            badge "on|配置符合预期 $G_DOT $CONF"
        else
            badge "warn|配置符合预期，未检测到活动 SSH 服务或套接字"
        fi
    else
        badge "off|未应用"
    fi
    kv 本脚本配置 "$BADGE"; STATUS_ROWS+=("$KV")
}

# show_status：直接打印（--status 用）
show_status() {
    local rc=0
    status_rows || rc=1
    title_line "SSH 登录方式"
    term_size; hr "$UI_W"
    printf '%s %s（sshd -T 解析的配置）%s\n%s\n' "$TITLE" "$DIM" "$NC" "$HR"
    printf '%s\n' "${STATUS_ROWS[@]}"
    printf '%s\n' "$HR"
    return $rc
}

# -----------------------------------------------------------------------------
# 应用 / 恢复
# -----------------------------------------------------------------------------
reload_ssh() {
    local unit
    for unit in ssh sshd; do
        if systemctl is-active --quiet "$unit.service" 2>/dev/null; then
            systemctl reload "$unit.service" && return 0
            warn "systemctl reload $unit 失败"
            return 1
        fi
    done
    if systemctl is-active --quiet ssh.socket 2>/dev/null; then
        info " ssh 由 ssh.socket 按需启动，新连接会自动使用新配置。"
        return 0
    fi
    warn "没有找到活动的 SSH 服务或套接字，无法确认重载。"
    return 1
}

enable_keyonly() {
    local actual
    if [[ -n $2 ]]; then
        if [[ -s $MAIN_CONF ]]; then
            sed -i '1i Include /etc/ssh/sshd_config.d/*.conf' "$MAIN_CONF" || return 1
        else
            printf '%s\n' 'Include /etc/ssh/sshd_config.d/*.conf' > "$MAIN_CONF" || return 1
        fi
    fi
    "$SSHD" -t || return 1
    load_effective
    actual=$(eff permitrootlogin)
    [[ -n $SSHD_T && $(eff passwordauthentication) == no &&
       $(eff kbdinteractiveauthentication) == no && $(eff pubkeyauthentication) == yes &&
       ${actual/without-password/prohibit-password} == "$1" ]]
}

# apply_keyonly <root 登录方式：prohibit-password | no | keep>
apply_keyonly() {
    local root_mode=$1 me u n total=0 saved='' backup='' tmp need_admin=0 admin=''
    me=$(current_user)
    load_effective
    [[ -n $SSHD_T ]] || { warn "无法读取 sshd 配置（sshd -T 失败），请先修好现有配置。"; return 1; }

    # keep 也要保留旧 drop-in 本身提供的 root 设置。
    if [[ $root_mode == keep ]]; then
        root_mode=$(eff permitrootlogin)
        root_mode=${root_mode/without-password/prohibit-password}
    fi
    case $root_mode in
        no|forced-commands-only) need_admin=1 ;;
        yes|prohibit-password) ;;
        *) warn "无法确定 root 登录方式，已取消。"; return 1 ;;
    esac

    # ---- 防止把自己锁在外面 -------------------------------------------------
    section "各用户已配置的公钥"
    while read -r u; do
        n=$(keys_of "$u")
        if [[ $u == root && $need_admin == 1 ]]; then
            badge "off|$n 把（root 不能登录交互式终端）"
            kv "$u" "$BADGE" 16; info "$KV"
            continue
        fi
        total=$(( total + n ))
        if (( n )); then
            # -l 指定命令只查询该命令的授权，不启动 shell，也不接受仅有其他命令权限的用户。
            if (( need_admin )) && [[ -z $admin ]] && command -v sudo >/dev/null &&
               sudo -n -l -U "$u" -u root /bin/sh >/dev/null 2>&1; then
                admin=$u
            fi
            badge "on|$n 把"
        else
            badge "warn|没有公钥，禁止密码后将无法登录"
        fi
        kv "$u" "$BADGE" 16; info "$KV"
    done < <(login_users)
    printf '\n'

    if (( total == 0 )); then
        warn "没有任何可登录的用户配置了公钥，现在禁止密码登录会把所有人锁在外面，已取消。"
        warn "请先用菜单里的「添加公钥」，并确认用密钥能登录。"
        return 1
    fi
    if (( need_admin )); then
        if [[ -z $admin ]]; then
            warn "root 将无法交互登录，未能确认有同一普通用户既有公钥又能通过 sudo 以 root 运行 /bin/sh，已取消。"
            warn "请检查 sudo 是否可用及其授权，保留当前连接，另开 SSH 会话验证密钥登录和管理权限。"
            return 1
        fi
        warn "请保留当前连接，先另开 SSH 会话用 $admin 验证密钥登录和 sudo 管理权限，确认可用后再继续。"
    fi
    if [[ ! ($me == root && $root_mode == no) ]] && (( $(keys_of "$me") == 0 )); then
        warn "你当前使用的用户 $me 没有公钥，禁止密码登录后 $me 将无法登录。"
        ask_yn "仍要继续吗？" n || { LT_LOG_RESULT=cancelled; info " 已取消，没有做任何修改。"; return 1; }
    fi
    if grep -qsiE '^[[:space:]]*Match[[:space:]]' "$MAIN_CONF" "$CONF_DIR"/*.conf; then
        warn "sshd 配置里有 Match 段，它可能为部分用户或来源重新打开密码登录，请自行检查。"
    fi

    printf '\n'
    ask_yn "确认禁止 SSH 密码登录吗？" n || { LT_LOG_RESULT=cancelled; info " 已取消，没有做任何修改。"; return 1; }

    # 暂存文件不匹配 *.conf，写完并设置权限后再替换。
    mkdir -p -- "$CONF_DIR" || return 1
    tmp=$(mktemp "$CONF.new.XXXXXXXX") || return 1
    if ! printf '%s\n' '# 由 Linux-tools ssh-keyonly.sh 生成。' \
        'PubkeyAuthentication yes' 'PasswordAuthentication no' \
        'KbdInteractiveAuthentication no' 'PermitEmptyPasswords no' \
        "PermitRootLogin $root_mode" > "$tmp" || ! chmod 644 "$tmp"; then
        rm -f -- "$tmp"
        return 1
    fi
    grep -qiE '^[[:space:]]*Include[[:space:]]+/etc/ssh/sshd_config\.d/\*\.conf([[:space:]]|$)' "$MAIN_CONF" || {
        if [[ $? != 1 ]] || ! backup=$(mktemp "$MAIN_CONF.bak.XXXXXXXX") ||
           ! cp -a -- "$MAIN_CONF" "$backup"; then
            rm -f -- "$tmp" "$backup"
            return 1
        fi
    }
    if [[ -e $CONF || -L $CONF ]]; then
        if ! saved=$(mktemp "$CONF.save.XXXXXXXX") || ! mv -fT -- "$CONF" "$saved"; then
            rm -f -- "$tmp" "$saved" "$backup"
            return 1
        fi
    fi
    if mv -fT -- "$tmp" "$CONF" && enable_keyonly "$root_mode" "$backup" && reload_ssh; then
        [[ -z $saved ]] || rm -f -- "$saved"
        [[ -z $backup ]] || info " 已添加 Include，主配置备份在 $backup"
    else
        warn "写入、校验或重载 SSH 配置失败，正在撤销修改，请保留当前会话。"
        if [[ -n $saved ]]; then
            mv -fT -- "$saved" "$CONF" || warn "请从 $saved 手动还原 $CONF。"
        else
            rm -f -- "$CONF" || warn "请手动删除 $CONF。"
        fi
        if [[ -n $backup ]]; then
            mv -fT -- "$backup" "$MAIN_CONF" || warn "请从 $backup 手动还原 $MAIN_CONF。"
        fi
        rm -f -- "$tmp"
        return 1
    fi
    ok "已禁止 SSH 密码登录，现在只能用密钥登录。"
    printf '\n %s%s 不要关闭当前这个 SSH 窗口！%s先另开一个终端测试：\n\n' "$RED$BOLD" "$G_WARN" "$NC"
    info "   1. 用密钥能登录"
    info "      $CYAN ssh ${admin:-$me}@<服务器IP>$NC"
    info "   2. 密码会被拒绝，应该提示 Permission denied (publickey)"
    info "      $CYAN ssh -o PubkeyAuthentication=no -o PreferredAuthentications=password ${admin:-$me}@<服务器IP>$NC"
    printf '\n'
    info " 如果登不上，在当前窗口（或服务商的 VNC / 控制台）执行下面这行即可恢复："
    info "   $CYAN rm -f $CONF && systemctl reload ssh$NC"
}

restore_login() {
    if [[ ! -f $CONF ]]; then
        LT_LOG_RESULT=skipped
        info " 没有应用过本脚本的配置，无需恢复。"
        return 0
    fi
    # 同目录暂存，避开 *.conf，失败时原样移回。
    local saved
    prep_sshd || return 1
    saved=$(mktemp "$CONF.restore.XXXXXXXX") || return 1
    mv -fT -- "$CONF" "$saved" || { rm -f -- "$saved"; return 1; }
    if ! "$SSHD" -t || ! reload_ssh; then
        if mv -fT -- "$saved" "$CONF"; then
            warn "恢复登录设置失败，已放回 $CONF，请核对服务状态。"
        else
            warn "恢复登录设置失败，请从 $saved 手动还原 $CONF。"
        fi
        return 1
    fi
    rm -f -- "$saved" || return 1
    ok "已删除 $CONF，恢复为系统原来的登录设置。"
    load_effective
    if [[ $(eff passwordauthentication) == no && $(eff kbdinteractiveauthentication) == no ]]; then
        info " 注意：系统的其他配置本身就禁止了密码登录，所以现在仍然是禁止的。"
    fi
}

# -----------------------------------------------------------------------------
# 添加公钥
# -----------------------------------------------------------------------------
# 仅在目标用户身份下执行。锁定目录，在同一文件系统暂存并保留原文件用于回滚。
write_authorized_key() (
    local home=$1 uid=$2 gid=$3 key work last digest result=added file=authorized_keys
    umask 077
    IFS= read -r key || return 1
    [[ $EUID == "$uid" && $home == /* && ! -L $home ]] || return 1
    cd -P -- "$home" || return 1
    [[ $PWD == "${home%/}" && $(stat -c %u:%a .) =~ ^$uid:[0-7]?[0-7][0145][0145]$ ]] || return 1
    [[ ! -L .ssh ]] || return 1
    if [[ ! -e .ssh ]]; then
        mkdir -m 700 -- .ssh || return 1
    fi
    [[ -d .ssh && ! -L .ssh ]] && cd -P -- .ssh || return 1
    [[ $(stat -c %u .) == "$uid" ]] || return 1
    exec 9<. || return 1
    flock -xn 9 || return 1
    chown "$uid:$gid" . && chmod 700 . || return 1
    [[ $(stat -c %u:%g:%a .) == "$uid:$gid:700" ]] || return 1

    work=$(mktemp -d .keys.XXXXXXXX) || return 1
    trap 'rm -f -- "$work/new" "$work/old"; rmdir -- "$work"' EXIT
    [[ ! -L $file ]] || return 1
    if [[ -e $file ]]; then
        [[ -f $file && $(stat -c %u:%h "$file") == "$uid:1" ]] || return 1
        cat -- "$file" > "$work/new" || return 1
        if grep -Fx -f - -- "$work/new" <<<"$key" >/dev/null; then
            result=duplicate
        elif [[ $? != 1 ]]; then
            return 1
        fi
        if [[ $result == added && -s $work/new ]]; then
            last=$(tail -c 1 -- "$work/new") || return 1
            if [[ -n $last ]]; then
                printf '\n' >> "$work/new" || return 1
            fi
        fi
        ln -T -- "$file" "$work/old" || return 1
    fi
    if [[ $result == added ]]; then
        printf '%s\n' "$key" >> "$work/new" || return 1
    fi
    chown "$uid:$gid" "$work/new" && chmod 600 "$work/new" || return 1
    [[ $(stat -c %u:%g:%a:%h "$work/new") == "$uid:$gid:600:1" ]] || return 1
    grep -Fx -f - -- "$work/new" <<<"$key" >/dev/null || return 1
    digest=$(sha256sum < "$work/new") || return 1
    mv -fT -- "$work/new" "$file" || return 1
    if [[ -f $file && ! -L $file && ! -L $home/.ssh && $home/.ssh -ef . &&
          $(stat -c %u:%g:%a .) == "$uid:$gid:700" &&
          $(stat -c %u:%g:%a:%h "$file") == "$uid:$gid:600:1" ]] &&
       sha256sum -c --status <<<"${digest%% *}  $file" &&
       grep -Fx -f - -- "$file" <<<"$key" >/dev/null && ssh-keygen -lf "$file" >/dev/null 2>&1; then
        printf '%s\n' "$result"
        return 0
    fi
    if [[ -e $work/old ]]; then
        mv -fT -- "$work/old" "$file" || {
            trap - EXIT
            printf '恢复失败，请检查 %s/.ssh/%s/old。\n' "$home" "$work" >&2
        }
    else
        rm -f -- "$file"
    fi
    return 1
)

add_key() {
    local user home uid gid key entry result
    page "SSH 禁止密码登录 $G_ARROW 添加公钥"
    info " 在你自己的电脑上执行 ${CYAN}ssh-keygen -t ed25519$NC 生成密钥，"
    info " 然后把 .pub 文件里的那一行粘贴到这里。"
    printf '\n'
    user=$(ask_value "给哪个用户添加" "$(current_user)" '^[a-z_][a-z0-9_.-]*$' '用户名应以小写字母或下划线开头。') || { LT_LOG_RESULT=cancelled; return 2; }
    entry=$(getent passwd "$user") || { warn "无法读取用户信息。"; return 1; }
    IFS=: read -r _ _ uid gid _ home _ <<<"$entry"
    [[ $uid =~ ^[0-9]+$ && $gid =~ ^[0-9]+$ && $home == /* ]] || {
        warn "用户 $user 的属主、组或家目录无效。"; return 1;
    }

    read_tty " $YELLOW?$NC 公钥（以 ssh-ed25519、ssh-rsa 等开头）: " || { LT_LOG_RESULT=cancelled; return 1; }
    key=$READ_LINE
    printf '\n'
    if [[ $key == -----* ]]; then
        warn "这是私钥！私钥不要发给任何服务器，请粘贴 .pub 文件里的公钥。"
        return 1
    fi
    if [[ -z $key || $key == *$'\n'* ]] || ! ssh-keygen -lf - <<<"$key" >/dev/null 2>&1; then
        warn "这不是有效的公钥，没有添加。"
        return 1
    fi

    # 不让 root 在普通用户可替换的路径上打开文件或修改权限。公钥只通过标准输入传递。
    if ! result=$(setpriv --reuid="$uid" --regid="$gid" --clear-groups --no-new-privs \
        env -i PATH=/usr/bin:/bin /bin/bash -uo pipefail -c \
        "$(declare -f write_authorized_key)"$'\nwrite_authorized_key "$@"' bash "$home" "$uid" "$gid" <<<"$key"); then
        warn "写入或校验公钥失败，请检查家目录、文件类型、属主和权限。"
        return 1
    fi
    case $result in
        added) ok "已添加到 $home/.ssh/authorized_keys" ;;
        duplicate) LT_LOG_RESULT=skipped; info " 这把公钥已经在 $home/.ssh/authorized_keys 里了。" ;;
        *) warn "无法确认公钥写入结果。"; return 1 ;;
    esac
}

# -----------------------------------------------------------------------------
# 交互式菜单
# -----------------------------------------------------------------------------
interactive_apply() {
    local mode crumb="SSH 禁止密码登录 $G_ARROW 禁止密码"
    menu_reset
    MENU_HEADER=(" 禁用密码登录后，请保留当前连接并验证新登录方式。")
    menu_item 1 "root 仅限密钥" "on|推荐" "root 将无法用密码登录，请先验证密钥可用。设置为 prohibit-password。" "root 仅限密钥" "先验证 root 密钥"
    menu_item 2 "禁止 root 登录" "warn|需 sudo 用户" "root 将无法通过 SSH 登录。请先确保另有能用 sudo 的普通用户。设置为 no。" "禁止 root 登录" "须另有 sudo 用户"
    menu_item 3 "保留 root 设置" "info|全局禁密码" "保持原有的 PermitRootLogin 设置，仍会全局禁用密码登录。" "保留 root 设置" "仍会禁用密码登录"
    menu_blank
    menu_item 0 "返回"
    menu_run "$crumb" 0 1
    case $MENU_CHOICE in
        1) mode=prohibit-password ;;
        2) mode=no ;;
        3) mode=keep ;;
        *) return 2 ;;   # 返回上一层，不用停下来
    esac
    page "$crumb"
    if [[ $mode == no && $(current_user) == root ]]; then
        warn "你现在是用 root 登录的，完全禁止 root 后将不能再用 root 登录。"
        ask_yn "仍要继续吗？" n || return 0
    fi
    lt_run ssh.keyonly apply_keyonly "$mode"
}

menu() {
    local last=1
    while true; do
        menu_reset
        status_rows
        MENU_HEADER=("${STATUS_ROWS[@]}")
        if [[ -f $CONF ]]; then
            menu_item 1 "重新应用" "info|先查公钥" "密码登录将被禁用。重新检查公钥并写入配置，请保留当前连接。" "重新应用" "保留连接，先查公钥"
        else
            menu_item 1 "禁止密码登录" "info|仅限密钥" "仅允许密钥登录，应用前会检查公钥。请保留当前连接并另开窗口验证。" "禁止密码登录" "保留连接，验证密钥"
        fi
        menu_item 2 "添加公钥" "info|追加写入" "将公钥写入目标用户的 ~/.ssh/authorized_keys。" "添加公钥" "写入用户公钥文件"
        if [[ -f $CONF ]]; then
            menu_item 3 "恢复登录方式" "info|移除配置" "可能重新允许密码登录。删除本脚本的配置，恢复原来的登录方式。" "恢复登录方式" "可能恢复密码登录"
        else
            menu_item 3 "恢复登录方式" "off|未应用" "未找到本脚本的配置，无需恢复。" "恢复登录方式" "无配置可移除"
        fi
        menu_blank
        menu_item 0 "$BACK_LABEL"
        menu_run "SSH 登录方式" 0 "$last"
        last=$MENU_CHOICE
        case $MENU_CHOICE in
            1) interactive_apply; [[ $? == 2 ]] && continue ;;
            2) lt_run ssh.add-key add_key ;;
            3)
                page "SSH 登录方式 $G_ARROW 恢复"
                ask_yn "删除本脚本的配置，恢复原来的登录方式吗？" n && { printf '\n'; lt_run ssh.restore restore_login; } ;;
            *) clear_screen; return 0 ;;
        esac
        pause
    done
}

main() {
    local action=''
    (( $# <= 1 )) || die "不接受附加参数，请使用 --help 查看用法。"
    case ${1:-} in
        --status)  action=status ;;
        --restore) action=restore ;;
        -h|--help) usage; exit 0 ;;
        '') (( $# == 0 )) || die "参数不能为空。" ;;
        *) usage >&2; die "未知参数：$1" ;;
    esac
    [[ $EUID -eq 0 ]] || die "请使用 root 权限运行：sudo bash $0"
    [[ -x $SSHD ]] || die "没有找到 sshd，请先安装 openssh-server。"

    case $action in
        status)  show_status ;;
        restore) lt_run ssh.restore restore_login ;;
        '')
            (( HAVE_TTY )) || die "需要交互式终端。"
            menu ;;
    esac
}

trap 'lt_log_finish "$?"' EXIT
main "$@"
__LT_PAYLOAD_END__
}

payload_Debian_swap_sh() {
cat <<'__LT_PAYLOAD_END__'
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
        ask_yn "仍要关闭吗？" n || { LT_LOG_RESULT=cancelled; return 1; }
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
        LT_LOG_RESULT=skipped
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
    lt_run swap.add add_swap "$mb"
}

interactive_remove() {
    page "Swap 管理 $G_ARROW 删除"
    if [[ -e $SWAPFILE ]] || fstab_has_swapfile; then
        ask_yn "删除 $SWAPFILE 吗？（swap 分区和 zram 不受影响）" n || return 0
        printf '\n'
    fi
    lt_run swap.remove remove_swapfile
}

interactive_swappiness() {
    local v
    page "Swap 管理 $G_ARROW swappiness"
    info " 范围 0-100，数值越小，系统越晚开始使用 swap。"
    info " ${DIM}Debian 默认 60，小内存 VPS 常用 10。$NC"
    printf '\n'
    v=$(ask_value "swappiness" "$(cat /proc/sys/vm/swappiness 2>/dev/null || echo 60)" '^[0-9]+$') || return 2
    printf '\n'
    lt_run swap.swappiness set_swappiness "$v"
}

menu() {
    local last=1 rec
    while true; do
        menu_reset
        status_header
        if [[ -e $SWAPFILE ]]; then
            menu_item 1 "调整 swap 大小" "info|重建文件" "将重建 $SWAPFILE，先准备新文件再切换。" "调整 swap 大小" "重建 $SWAPFILE"
            menu_item 2 "删除 swap" "info|仅文件" "只删除 $SWAPFILE，不影响 swap 分区和 zram。" "删除 swap" "仅删 $SWAPFILE"
        else
            if rec=$(recommend_mb); then
                menu_item 1 "添加 swap" "info|建议 $(human_mb "$rec")" "创建并启用 $SWAPFILE，写入 /etc/fstab 以便开机启用。" "添加 swap" "创建并设为开机启用"
            else
                menu_item 1 "添加 swap" "warn|内存未知" "无法读取内存大小，暂时无法计算建议容量。" "添加 swap" "无法读取内存大小"
            fi
            menu_item 2 "删除 swap" "off|文件不存在" "未找到 $SWAPFILE，仍可检查开机挂载记录。" "删除 swap" "可检查挂载记录"
        fi
        menu_item 3 "设置 swappiness" "info|当前 $(cat /proc/sys/vm/swappiness 2>/dev/null || echo 未知)" "调整系统使用交换空间的倾向，范围 0 到 100。" "" "范围 0 到 100"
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
        -a|--add)
            (( $# == 2 || $# == 3 )) || die "请指定一个大小，可另写单位。"
            arg=$2
            if (( $# == 3 )); then
                [[ $3 =~ ^[MmGg][Bb]?$ ]] || die "大小单位不合法。"
                arg+=" $3"
            fi
            mb=$(parse_size "$arg") || die "大小格式不对，例：2G、512M、1024"
            (( mb >= 64 )) || die "swap 至少要 64M。"
            action=add ;;
        -r|--remove)     (( $# == 1 )) || die "删除操作不接受附加参数。"; action=remove ;;
        -s|--swappiness)
            (( $# == 2 )) && [[ $2 =~ ^0*[0-9]{1,3}$ ]] && (( 10#$2 <= 100 )) ||
                die "请指定一个 0 到 100 之间的 swappiness 值。"
            action=swappiness; arg=$2 ;;
        -h|--help) (( $# == 1 )) || die "帮助不接受附加参数。"; usage; exit 0 ;;
        '') (( $# == 0 )) || die "参数不能为空。" ;;
        *) usage >&2; die "未知参数：$1" ;;
    esac
    [[ $EUID -eq 0 ]] || die "请使用 root 权限运行：sudo bash $0"
    detect_container

    case $action in
        add)        lt_run swap.add add_swap "$mb" ;;
        remove)     lt_run swap.remove remove_swapfile ;;
        swappiness) lt_run swap.swappiness set_swappiness "$arg" ;;
        '')
            (( HAVE_TTY )) || die "需要交互式终端。非交互使用请加 --add / --remove / --swappiness。"
            menu ;;
    esac
}

trap 'lt_log_finish "$?"' EXIT
main "$@"
__LT_PAYLOAD_END__
}

payload_Debian_xanmod_kernel_sh() {
cat <<'__LT_PAYLOAD_END__'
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
    menu_item 1 "LTS 长期支持" "on|推荐" "需重启才能启用新内核。生产环境推荐此分支。" "LTS 长期支持" "需重启，生产推荐"
    menu_item 2 "MAIN 主线" "info|最新特性" "需重启才能启用新内核。适合需要最新特性的系统。" "MAIN 主线" "需重启，提供新特性"
    menu_item 3 "RT 实时内核" "info|低延迟" "需重启才能启用新内核。适合对延迟敏感的应用。" "RT 实时内核" "需重启，适合低延迟"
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

lt_log_begin xanmod.install
trap 'lt_log_finish "$?"' EXIT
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
trap 'lt_log_finish "$?"; cleanup' EXIT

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
__LT_PAYLOAD_END__
}

payload_ssh_check_sh() {
cat <<'__LT_PAYLOAD_END__'
#!/bin/bash
# 由 build.sh 生成，请修改 src/ssh-check.sh 和 lib/ 下的公共库。
#
# 检查 sshd 是否受 regreSSHion（CVE-2024-6387）影响
#
# 受影响的上游版本：< 4.4p1，以及 8.5p1 <= 版本 < 9.8p1
# Debian / Ubuntu 会把补丁移植回旧版本号，所以先按发行版的软件包版本判断。
#
# 返回码（与旧版保持一致）：
#   0 = 不受影响   1 = 受影响   2 = 未找到 sshd   3 = 无法判断版本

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

# result <级别> <文字>：输出到终端时带颜色和符号；被其他程序读取时只输出原样的一行文字
result() {
  if [[ -t 1 ]]; then badge "$1|$2"; printf ' %s
' "$BADGE"; else printf '%s
' "$2"; fi
}

# 各发行版里修复该漏洞的 openssh-server 版本
declare -A FIXED_PKG=(
  [debian:bookworm]="1:9.2p1-2+deb12u3"
  [ubuntu:jammy]="1:8.9p1-3ubuntu0.10"
  [ubuntu:noble]="1:9.6p1-3ubuntu13.3"
)

find_sshd() {
  command -v sshd 2>/dev/null || { [[ -x /usr/sbin/sshd ]] && echo /usr/sbin/sshd; }
}

check_sshd() {
  local distro=$1 fixed pkg pkg_ver sshd_bin version_str major minor v
  fixed=${FIXED_PKG[$distro]:-}
  if [[ -n $fixed ]] && pkg=$(dpkg-query -W -f='${Status}\t${Version}' openssh-server 2>/dev/null) &&
     [[ $pkg == *' ok installed'$'\t'?* ]]; then
    pkg_ver=${pkg#*$'\t'}
    if dpkg --compare-versions "$pkg_ver" ge "$fixed"; then
      result on "不受影响：已安装 openssh-server $pkg_ver（$distro 已包含修复）"
      return 0
    elif [[ $? == 1 ]]; then
      result danger "受影响：openssh-server $pkg_ver（$distro 的修复版本为 $fixed），请执行 apt update && apt install openssh-server"
      return 1
    fi
    result warn "无法比较 openssh-server 版本：$pkg_ver"
    return 3
  fi

  if ! sshd_bin=$(find_sshd) || [[ -z $sshd_bin ]]; then
    result warn "未找到 sshd，无法用 SSH 客户端版本判断服务端"
    return 2
  fi
  # 旧版 sshd 不认识 -V，但会在用法说明的第一行打印版本号
  version_str=$("$sshd_bin" -V 2>&1) || true
  if [[ ! $version_str =~ OpenSSH_([0-9]+)\.([0-9]+) ]]; then
    result warn "无法解析版本号：$version_str"
    return 3
  fi
  major=${BASH_REMATCH[1]}
  minor=${BASH_REMATCH[2]}
  v=$(( major * 100 + minor ))

  if (( v < 404 || (v >= 805 && v < 908) )); then
    result danger "受影响：OpenSSH $major.$minor（若发行版已移植补丁，这可能是误报）"
    return 1
  fi
  result on "不受影响：OpenSSH $major.$minor"
  return 0
}

(( $# <= 1 )) || die '不接受附加参数，请使用 --help 查看用法。'
case ${1:-} in
  -h|--help) printf '用法：bash ssh-check.sh\n读取本机 OpenSSH 服务端版本。退出码 0 不受影响，1 受影响，2 未找到，3 无法确认。\n'; exit 0 ;;
esac
(( $# == 0 )) || die '未知参数，请使用 --help 查看用法。'

distro=:
if [[ -r /etc/os-release ]]; then
  distro=$( . /etc/os-release; echo "${ID:-}:${VERSION_CODENAME:-}" )
fi
check_sshd "$distro"
__LT_PAYLOAD_END__
}

payload_update_motd_20_DSH() {
cat <<'__LT_PAYLOAD_END__'
#!/bin/sh
# /etc/update-motd.d/20-DSH
# Prints the ASCII logo.  Install:
#   install -m 0755 20-DSH /etc/update-motd.d/20-DSH
#   run-parts /etc/update-motd.d          # preview
# 256-colour half-block art, 40x20
cat <<'DSH_LOGO'
           [38;5;24m▄[38;5;24m▄[38;5;25m▄[38;5;61m▄[38;5;24m▄[38;5;24m▄[0m                       
        [38;5;24m▄[38;5;24m▀[38;5;24m▀[38;5;24m▀[38;5;24m▀[38;5;24m▀[38;5;24m▀[38;5;61m[48;5;18m▀[38;5;61m[48;5;24m▀[38;5;24m[48;5;61m▀[0m                      
       [38;5;23m▀[0m   [38;5;252m▄[38;5;231m▄[38;5;188m[48;5;231m▀[38;5;255m[48;5;231m▀[38;5;254m[48;5;231m▀[38;5;60m[48;5;252m▀[38;5;25m[48;5;61m▀[38;5;109m[48;5;251m▀[38;5;255m[48;5;231m▀[38;5;254m[48;5;255m▀[38;5;254m[48;5;231m▀[38;5;251m[48;5;231m▀[0m[38;5;250m▄[0m                
       [38;5;253m▄[38;5;252m[48;5;231m▀[38;5;254m[48;5;231m▀[38;5;251m[48;5;231m▀[38;5;254m[48;5;252m▀[38;5;231m[48;5;251m▀[38;5;231m[48;5;103m▀[38;5;255m[48;5;61m▀[38;5;254m[48;5;61m▀[38;5;188m[48;5;61m▀[38;5;146m[48;5;103m▀[0m[38;5;254m█[38;5;255m█[38;5;255m█[48;5;231m▀[38;5;255m[48;5;253m▀[0m[38;5;254m█[38;5;252m[48;5;255m▀[38;5;251m[48;5;231m▀[38;5;254m[48;5;231m▀[0m[38;5;231m▄[38;5;251m▄[0m           
     [38;5;253m▄[38;5;250m[48;5;251m▀[38;5;231m[48;5;253m▀[38;5;255m[48;5;146m▀[38;5;188m[48;5;61m▀[38;5;110m[48;5;24m▀[38;5;61m[48;5;25m▀[38;5;24m[48;5;61m▀[38;5;25m[48;5;24m▀[38;5;24m[48;5;17m▀[0m[38;5;18m█[38;5;17m[48;5;24m▀[38;5;18m[48;5;24m▀[38;5;60m[48;5;24m▀[38;5;61m[48;5;24m▀[38;5;67m[48;5;24m▀[38;5;104m[48;5;24m▀[38;5;252m[48;5;24m▀[38;5;254m[48;5;61m▀[38;5;254m[48;5;251m▀[0m[38;5;255m█[38;5;255m█[38;5;255m█[38;5;231m[48;5;255m▀[0m           
   [38;5;254m▄[38;5;255m[48;5;231m▀[38;5;231m[48;5;110m▀[38;5;251m[48;5;61m▀[38;5;61m[48;5;25m▀[38;5;24m[48;5;61m▀[0m[38;5;25m█[38;5;61m█[38;5;61m[48;5;24m▀[0m[38;5;24m█[38;5;18m[48;5;25m▀[38;5;24m[48;5;61m▀[0m[38;5;25m█[38;5;61m█[38;5;61m█[38;5;61m██[38;5;61m█[38;5;24m[48;5;61m▀[38;5;17m[48;5;25m▀[0m[38;5;18m█[38;5;24m[48;5;24m▀[38;5;103m[48;5;24m▀[38;5;255m[48;5;67m▀[0m[38;5;255m█[38;5;253m█[38;5;145m[48;5;254m▀[0m[38;5;231m▄[38;5;252m▄[0m        
 [38;5;17m▄[38;5;237m[48;5;238m▀[38;5;251m[48;5;61m▀[38;5;103m[48;5;24m▀[38;5;24m[48;5;24m▀[38;5;61m[48;5;61m▀[0m[38;5;61m█[38;5;61m█[38;5;25m█[38;5;24m█[38;5;24m[48;5;25m▀[0m[38;5;25m█[38;5;61m█[38;5;25m[48;5;61m▀[38;5;61m[48;5;62m▀[38;5;25m[48;5;61m▀[0m[38;5;61m████[38;5;25m█[38;5;61m█[38;5;24m█[38;5;24m[48;5;24m▀[38;5;60m[48;5;24m▀[38;5;24m[48;5;61m▀[38;5;67m[48;5;24m▀[38;5;255m[48;5;110m▀[38;5;255m[48;5;231m▀[0m[38;5;255m█[38;5;231m█[38;5;253m▄[0m       
[38;5;17m[48;5;17m▀[38;5;17m[48;5;24m▀[38;5;24m[48;5;61m▀[38;5;25m[48;5;18m▀[38;5;24m[48;5;61m▀[38;5;61m[48;5;61m▀[38;5;61m[48;5;61m▀[0m[38;5;25m█[38;5;25m█[38;5;24m█[38;5;24m█[38;5;61m█[38;5;61m[48;5;24m▀[0m[38;5;24m█[38;5;61m█[38;5;62m█[38;5;61m█[38;5;61m[48;5;62m▀[38;5;25m[48;5;61m▀[38;5;25m[48;5;61m▀[0m[38;5;25m█[38;5;25m█[38;5;25m█[38;5;25m█[38;5;61m█[38;5;24m[48;5;24m▀[0m[38;5;24m█[38;5;25m█[38;5;61m[48;5;24m▀[38;5;253m[48;5;103m▀[38;5;255m[48;5;254m▀[38;5;255m[48;5;252m▀[38;5;103m[48;5;103m▀[0m       
[38;5;17m[48;5;24m▀[0m[38;5;24m█[38;5;24m[48;5;17m▀[38;5;24m[48;5;25m▀[0m[38;5;61m█[38;5;61m█[38;5;61m█[38;5;61m█[38;5;24m█[38;5;25m█[38;5;61m[48;5;24m▀[38;5;24m[48;5;102m▀[38;5;60m[48;5;139m▀[38;5;61m[48;5;25m▀[38;5;61m[48;5;61m▀[38;5;61m[48;5;61m▀[0m[38;5;61m█[38;5;61m█[38;5;61m█[38;5;68m[48;5;61m▀[0m[38;5;61m█[38;5;24m█[38;5;24m█[38;5;25m█[38;5;61m█[38;5;25m█[38;5;24m█[38;5;25m█[38;5;24m█[38;5;61m[48;5;24m▀[38;5;253m[48;5;146m▀[38;5;254m[48;5;231m▀[0m[38;5;231m█[38;5;102m[48;5;103m▀[0m      
[38;5;24m[48;5;61m▀[0m[38;5;24m█[38;5;24m[48;5;25m▀[0m[38;5;61m█[38;5;61m[48;5;61m▀[0m[38;5;61m█[38;5;25m█[38;5;24m█[38;5;60m█[38;5;25m[48;5;61m▀[38;5;61m[48;5;223m▀[38;5;223m[48;5;224m▀[38;5;139m[48;5;145m▀[0m[38;5;25m█[38;5;61m█[38;5;61m█[38;5;61m█[38;5;61m█[38;5;61m█[38;5;61m█[38;5;61m[48;5;25m▀[38;5;61m[48;5;61m▀[38;5;60m[48;5;103m▀[0m[38;5;25m█[38;5;25m█[38;5;25m█[38;5;24m█[38;5;24m█[38;5;61m█[38;5;24m█[38;5;103m[48;5;61m▀[38;5;255m[48;5;146m▀[38;5;255m[48;5;146m▀[38;5;61m[48;5;24m▀[38;5;17m[48;5;17m▀[0m     
[38;5;103m[48;5;61m▀[38;5;24m[48;5;61m▀[0m[38;5;61m█[38;5;61m█[38;5;25m█[38;5;61m█[38;5;24m█[38;5;24m[48;5;96m▀[38;5;61m[48;5;248m▀[38;5;251m[48;5;224m▀[38;5;224m[48;5;224m▀[38;5;230m[48;5;224m▀[38;5;146m[48;5;251m▀[38;5;25m[48;5;61m▀[38;5;61m[48;5;67m▀[0m[38;5;61m█[48;5;61m▀[0m[38;5;61m█[38;5;61m[48;5;61m▀[0m[38;5;61m█[38;5;25m[48;5;61m▀[38;5;103m[48;5;252m▀[38;5;181m[48;5;224m▀[38;5;25m[48;5;61m▀[0m[38;5;61m█[38;5;61m█[38;5;24m█[38;5;24m█[38;5;25m█[38;5;25m█[38;5;24m█[38;5;68m[48;5;61m▀[38;5;68m[48;5;68m▀[38;5;24m[48;5;68m▀[38;5;61m[48;5;68m▀[38;5;67m[48;5;75m▀[0m    
[38;5;17m[48;5;24m▀[0m[38;5;25m█[38;5;61m█[38;5;61m█[38;5;61m█[38;5;25m█[38;5;61m[48;5;145m▀[38;5;223m[48;5;224m▀[38;5;253m[48;5;224m▀[38;5;255m[48;5;224m▀[0m[38;5;181m▀[0m [38;5;251m[48;5;224m▀[38;5;67m[48;5;146m▀[38;5;103m[48;5;250m▀[38;5;61m[48;5;67m▀[0m[38;5;61m█[38;5;61m█[38;5;61m[48;5;61m▀[38;5;61m[48;5;103m▀[38;5;103m[48;5;188m▀[0m[38;5;224m█[38;5;224m█[38;5;248m[48;5;188m▀[38;5;25m[48;5;61m▀[0m[38;5;61m█[38;5;25m█[38;5;24m█[38;5;61m██[38;5;24m█[38;5;61m█[38;5;68m[48;5;67m▀[38;5;61m[48;5;17m▀[38;5;68m[48;5;61m▀[38;5;68m[48;5;68m▀[0m    
[38;5;24m[48;5;18m▀[38;5;61m[48;5;24m▀[38;5;61m[48;5;24m▀[0m[38;5;61m█[38;5;61m█[38;5;61m█[38;5;146m[48;5;146m▀[0m[38;5;224m█[38;5;255m█[38;5;252m[48;5;181m▀[0m [38;5;181m▄[38;5;224m[48;5;255m▀[38;5;224m[48;5;224m▀[38;5;253m[48;5;224m▀[38;5;103m[48;5;252m▀[38;5;61m[48;5;252m▀[38;5;61m[48;5;103m▀[38;5;250m[48;5;252m▀[38;5;188m[48;5;224m▀[0m[38;5;224m█[38;5;224m[48;5;181m▀[0m[38;5;224m▀[38;5;224m█[38;5;103m[48;5;253m▀[38;5;25m[48;5;61m▀[38;5;60m[48;5;24m▀[0m[38;5;24m█[38;5;61m█[38;5;61m██[38;5;24m[48;5;17m▀[0m[38;5;17m█[38;5;17m[48;5;17m▀[0m[38;5;17m█[38;5;24m[48;5;17m▀[0m    
[38;5;18m[48;5;24m▀[38;5;18m[48;5;24m▀[38;5;24m[48;5;24m▀[38;5;61m[48;5;61m▀[38;5;68m[48;5;61m▀[38;5;61m[48;5;68m▀[38;5;68m[48;5;139m▀[38;5;224m[48;5;181m▀[38;5;224m[48;5;217m▀[38;5;252m[48;5;224m▀[0m[38;5;224m▄[38;5;224m[48;5;224m▀[0m[38;5;224m█[38;5;224m█[38;5;224m█[38;5;224m█[38;5;224m█[38;5;224m█[38;5;224m[48;5;224m▀[0m[38;5;224m█[38;5;224m[48;5;187m▀[0m  [38;5;224m[48;5;255m▀[0m[38;5;230m█[38;5;145m[48;5;181m▀[38;5;24m[48;5;24m▀[0m[38;5;61m█[38;5;61m[48;5;61m▀[0m[38;5;61m█[38;5;61m[48;5;25m▀[38;5;24m[48;5;60m▀[38;5;17m[48;5;67m▀[38;5;17m[48;5;238m▀[38;5;17m[48;5;17m▀[0m[38;5;17m█[38;5;17m[48;5;17m▀[0m   
[38;5;61m█[38;5;24m[48;5;61m▀[38;5;61m[48;5;67m▀[0m[38;5;61m█[38;5;24m[48;5;25m▀[38;5;103m[48;5;60m▀[38;5;224m[48;5;224m▀[38;5;217m[48;5;224m▀[38;5;217m[48;5;224m▀[38;5;223m[48;5;224m▀[0m[38;5;224m█[38;5;224m███████[38;5;224m█[38;5;255m█[38;5;181m▄[0m [38;5;181m[48;5;224m▀[38;5;255m[48;5;224m▀[0m[38;5;224m█[38;5;251m[48;5;103m▀[38;5;25m[48;5;61m▀[38;5;61m[48;5;68m▀[0m[38;5;61m█[38;5;61m█[38;5;24m[48;5;24m▀[38;5;61m[48;5;60m▀[38;5;146m[48;5;146m▀[38;5;146m[48;5;252m▀[38;5;60m[48;5;146m▀[38;5;17m[48;5;103m▀[38;5;17m[48;5;60m▀[38;5;17m[48;5;17m▀[0m[38;5;17m▄[0m 
[38;5;61m█[38;5;24m█[38;5;61m[48;5;24m▀[0m[38;5;68m█[38;5;61m[48;5;68m▀[38;5;24m[48;5;61m▀[38;5;103m[48;5;24m▀[38;5;230m[48;5;145m▀[0m[38;5;224m█[38;5;224m█[38;5;224m█████████[38;5;224m█[38;5;224m[48;5;217m▀[38;5;224m[48;5;217m▀[38;5;224m[48;5;217m▀[38;5;224m[48;5;250m▀[38;5;251m[48;5;68m▀[0m[38;5;67m█[38;5;68m█[38;5;68m█[38;5;61m█[38;5;61m[48;5;24m▀[38;5;24m[48;5;24m▀[38;5;24m[48;5;24m▀[0m[38;5;17m█[38;5;103m[48;5;17m▀[0m[38;5;252m▀[38;5;146m▀[38;5;146m▀[38;5;60m▀[38;5;17m▀[0m 
[38;5;61m[48;5;61m▀[38;5;24m[48;5;68m▀[38;5;17m[48;5;61m▀[38;5;61m[48;5;68m▀[0m[38;5;68m█[38;5;68m[48;5;68m▀[38;5;103m[48;5;110m▀[38;5;252m[48;5;253m▀[38;5;188m[48;5;252m▀[38;5;188m[48;5;103m▀[38;5;224m[48;5;249m▀[38;5;224m[48;5;224m▀[0m[38;5;224m█[38;5;224m██████[38;5;224m█[38;5;223m[48;5;224m▀[38;5;217m[48;5;224m▀[38;5;181m[48;5;224m▀[38;5;68m[48;5;146m▀[0m[38;5;68m█[38;5;68m[48;5;61m▀[38;5;68m[48;5;24m▀[38;5;61m[48;5;24m▀[38;5;25m[48;5;24m▀[38;5;24m[48;5;61m▀[0m[38;5;61m█[38;5;24m[48;5;25m▀[38;5;24m[48;5;61m▀[38;5;24m[48;5;25m▀[38;5;17m[48;5;24m▀[0m     
[38;5;24m[48;5;17m▀[38;5;67m[48;5;24m▀[0m[38;5;68m█[38;5;68m█[38;5;68m█[38;5;68m█[38;5;110m[48;5;110m▀[0m[38;5;255m█[38;5;146m[48;5;103m▀[38;5;60m[48;5;17m▀[38;5;103m[48;5;17m▀[38;5;217m[48;5;102m▀[38;5;223m[48;5;216m▀[38;5;224m[48;5;217m▀[38;5;224m[48;5;181m▀[38;5;224m[48;5;248m▀[38;5;224m[48;5;103m▀[38;5;224m[48;5;145m▀[38;5;224m[48;5;248m▀[38;5;224m[48;5;60m▀[38;5;224m[48;5;238m▀[38;5;145m[48;5;24m▀[38;5;60m[48;5;25m▀[38;5;24m[48;5;61m▀[38;5;25m[48;5;68m▀[0m[38;5;24m█[38;5;24m[48;5;24m▀[38;5;24m[48;5;61m▀[0m[38;5;24m█[38;5;61m█[38;5;61m█[38;5;61m█[38;5;25m█[38;5;61m[48;5;24m▀[38;5;61m[48;5;24m▀[38;5;24m[48;5;61m▀[0m[38;5;24m▄[0m   
[38;5;24m[48;5;24m▀[0m[38;5;68m█[38;5;68m█[38;5;68m[48;5;61m▀[38;5;68m[48;5;110m▀[38;5;68m[48;5;146m▀[38;5;188m[48;5;253m▀[38;5;255m[48;5;231m▀[0m[38;5;249m█[38;5;17m[48;5;17m▀[38;5;17m[48;5;17m▀[38;5;60m[48;5;60m▀[38;5;109m[48;5;60m▀[38;5;59m[48;5;17m▀[38;5;60m[48;5;17m▀[38;5;60m[48;5;17m▀[38;5;103m[48;5;248m▀[38;5;146m[48;5;254m▀[38;5;146m[48;5;251m▀[38;5;24m[48;5;68m▀[38;5;25m[48;5;68m▀[0m[38;5;68m█[38;5;68m█[38;5;68m[48;5;68m▀[38;5;61m[48;5;24m▀[38;5;24m[48;5;61m▀[38;5;61m[48;5;61m▀[38;5;61m[48;5;24m▀[0m[38;5;24m█[38;5;61m[48;5;62m▀[38;5;61m[48;5;61m▀[0m[38;5;61m█[38;5;61m█[38;5;24m[48;5;61m▀[0m [38;5;24m▀[38;5;61m[48;5;61m▀[38;5;24m[48;5;61m▀[0m  
[38;5;18m█[38;5;68m[48;5;24m▀[38;5;67m[48;5;61m▀[38;5;17m[48;5;17m▀[38;5;145m[48;5;60m▀[0m[38;5;254m█[38;5;255m[48;5;231m▀[38;5;248m[48;5;60m▀[38;5;238m[48;5;17m▀[38;5;17m[48;5;239m▀[38;5;238m[48;5;252m▀[38;5;251m[48;5;231m▀[38;5;239m[48;5;60m▀[0m[38;5;17m█[38;5;17m[48;5;60m▀[38;5;103m[48;5;255m▀[0m[38;5;254m█[38;5;255m[48;5;253m▀[38;5;110m[48;5;67m▀[0m[38;5;68m█[38;5;68m█[38;5;68m█[38;5;68m█[38;5;68m[48;5;68m▀[38;5;61m[48;5;68m▀[38;5;61m[48;5;67m▀[38;5;61m[48;5;24m▀[0m[38;5;24m█[38;5;24m█[38;5;61m█[38;5;61m█[38;5;61m█[38;5;61m[48;5;68m▀[38;5;61m[48;5;61m▀[38;5;24m[48;5;61m▀[38;5;17m[48;5;24m▀[0m[38;5;24m█[38;5;61m[48;5;24m▀[0m  
DSH_LOGO
__LT_PAYLOAD_END__
}

payload_update_motd_20_DSH_32() {
cat <<'__LT_PAYLOAD_END__'
#!/bin/sh
# /etc/update-motd.d/20-DSH-32
# Prints the ASCII logo.  Install:
#   install -m 0755 20-DSH-32 /etc/update-motd.d/20-DSH-32
#   run-parts /etc/update-motd.d          # preview
# 256-colour half-block art, compact 32x16
cat <<'DSH_LOGO'
        [38;5;24m▄[38;5;24m▄[38;5;61m▄[38;5;61m▄[38;5;61m▄[38;5;24m▄[0m                  
      [38;5;24m█[38;5;24m▀[0m  [38;5;254m▄[38;5;255m▄[38;5;24m[48;5;250m▀[38;5;61m[48;5;24m▀[38;5;24m[48;5;61m▀[0m[38;5;254m▄[38;5;254m▄[38;5;253m▄[0m              
      [38;5;188m▄[38;5;255m▄[38;5;253m▄[38;5;253m[48;5;255m▀[38;5;231m[48;5;254m▀[48;5;252m▀[38;5;231m[48;5;146m▀[38;5;140m[48;5;146m▀[38;5;104m[48;5;253m▀[0m[38;5;231m█[38;5;255m█[38;5;231m[48;5;255m▀[38;5;253m[48;5;254m▀[0m[38;5;188m▄[38;5;253m▄[38;5;255m▄[0m          
    [38;5;188m▄[38;5;252m[48;5;188m▀[38;5;231m[48;5;252m▀[38;5;255m[48;5;61m▀[38;5;251m[48;5;25m▀[38;5;67m[48;5;25m▀[38;5;61m[48;5;24m▀[38;5;24m[48;5;24m▀[38;5;24m[48;5;24m▀[0m[38;5;24m█[38;5;61m[48;5;24m▀[38;5;110m[48;5;24m▀[38;5;146m[48;5;24m▀[38;5;188m[48;5;24m▀[38;5;254m[48;5;61m▀[38;5;255m[48;5;146m▀[0m[38;5;255m█[38;5;231m█[38;5;255m█[38;5;251m▄[0m        
  [38;5;251m▄[38;5;255m[48;5;255m▀[38;5;231m[48;5;61m▀[38;5;103m[48;5;24m▀[38;5;25m[48;5;61m▀[38;5;25m[48;5;61m▀[0m[38;5;61m█[38;5;24m[48;5;24m▀[38;5;24m[48;5;24m▀[38;5;24m[48;5;61m▀[0m[38;5;25m█[38;5;61m█[38;5;61m█[38;5;61m█[38;5;61m█[38;5;24m[48;5;61m▀[38;5;17m[48;5;24m▀[38;5;24m[48;5;24m▀[38;5;103m[48;5;24m▀[38;5;255m[48;5;67m▀[0m[38;5;254m█[38;5;146m[48;5;255m▀[0m[38;5;231m▄[38;5;252m▄[0m      
[38;5;17m▄[38;5;17m[48;5;17m▀[38;5;61m[48;5;24m▀[38;5;61m[48;5;24m▀[38;5;24m[48;5;61m▀[0m[38;5;61m█[38;5;61m█[38;5;25m█[38;5;24m█[38;5;25m█[38;5;61m█[38;5;61m[48;5;61m▀[0m[38;5;61m█[38;5;25m[48;5;61m▀[0m[38;5;25m█[38;5;61m█[38;5;25m█[38;5;25m█[38;5;61m█[38;5;24m[48;5;25m▀[0m[38;5;24m█[38;5;24m[48;5;61m▀[38;5;103m[48;5;24m▀[38;5;231m[48;5;252m▀[0m[38;5;255m█[38;5;255m[48;5;252m▀[0m      
[38;5;17m[48;5;24m▀[0m[38;5;24m█[38;5;24m[48;5;24m▀[38;5;24m[48;5;61m▀[38;5;61m[48;5;61m▀[0m[38;5;61m█[38;5;25m█[38;5;24m█[38;5;61m[48;5;25m▀[38;5;24m[48;5;60m▀[38;5;24m[48;5;61m▀[38;5;61m[48;5;61m▀[38;5;62m[48;5;61m▀[0m[38;5;61m█[38;5;61m█[38;5;61m[48;5;62m▀[38;5;61m[48;5;61m▀[0m[38;5;25m█[38;5;25m█[38;5;61m█[38;5;24m█[38;5;24m█[38;5;24m█[38;5;67m[48;5;61m▀[38;5;254m[48;5;188m▀[38;5;182m[48;5;231m▀[38;5;60m[48;5;251m▀[0m     
[38;5;24m[48;5;61m▀[0m[38;5;24m█[38;5;24m[48;5;61m▀[38;5;61m[48;5;61m▀[0m[38;5;61m█[38;5;24m█[38;5;24m█[38;5;25m[48;5;61m▀[38;5;60m[48;5;223m▀[38;5;217m[48;5;224m▀[38;5;61m[48;5;61m▀[0m[38;5;25m█[38;5;61m█[38;5;61m█[38;5;61m[48;5;61m▀[0m[38;5;61m█[38;5;61m[48;5;25m▀[38;5;24m[48;5;61m▀[38;5;24m[48;5;60m▀[0m[38;5;61m█[38;5;25m█[38;5;24m█[38;5;61m█[38;5;24m█[38;5;146m[48;5;61m▀[38;5;231m[48;5;252m▀[38;5;146m[48;5;61m▀[0m[38;5;17m█[0m    
[38;5;103m[48;5;60m▀[38;5;24m[48;5;61m▀[0m[38;5;61m█[38;5;61m█[38;5;61m█[38;5;24m[48;5;60m▀[38;5;61m[48;5;250m▀[38;5;250m[48;5;255m▀[38;5;230m[48;5;188m▀[38;5;224m[48;5;224m▀[38;5;61m[48;5;104m▀[38;5;61m[48;5;67m▀[38;5;61m[48;5;61m▀[38;5;61m[48;5;61m▀[38;5;61m[48;5;61m▀[0m[38;5;61m█[38;5;25m[48;5;67m▀[38;5;181m[48;5;230m▀[38;5;103m[48;5;249m▀[0m[38;5;25m█[38;5;61m█[38;5;24m█[38;5;24m█[38;5;61m█[38;5;25m█[38;5;68m[48;5;67m▀[38;5;61m[48;5;68m▀[38;5;61m[48;5;68m▀[38;5;67m[48;5;68m▀[0m   
[38;5;24m[48;5;24m▀[0m[38;5;61m█[38;5;61m█[38;5;61m█[38;5;61m[48;5;61m▀[38;5;181m[48;5;253m▀[0m[38;5;224m█[38;5;224m[48;5;224m▀[0m [38;5;252m▄[38;5;146m[48;5;255m▀[38;5;103m[48;5;252m▀[38;5;67m[48;5;103m▀[38;5;67m[48;5;61m▀[38;5;61m[48;5;103m▀[38;5;61m[48;5;252m▀[38;5;251m[48;5;224m▀[0m[38;5;224m█[38;5;224m[48;5;230m▀[38;5;61m[48;5;103m▀[38;5;61m[48;5;25m▀[0m[38;5;24m█[38;5;24m█[38;5;61m█[38;5;24m█[38;5;67m[48;5;24m▀[38;5;25m[48;5;17m▀[38;5;61m[48;5;24m▀[38;5;68m[48;5;24m▀[0m   
[38;5;24m█[38;5;24m█[38;5;61m[48;5;24m▀[38;5;61m[48;5;68m▀[38;5;61m[48;5;68m▀[38;5;252m[48;5;248m▀[38;5;231m[48;5;224m▀[38;5;252m[48;5;224m▀[0m[38;5;252m▄[38;5;224m[48;5;224m▀[38;5;255m[48;5;224m▀[0m[38;5;224m█[38;5;188m[48;5;224m▀[38;5;146m[48;5;224m▀[38;5;146m[48;5;224m▀[0m[38;5;224m█[38;5;224m[48;5;252m▀[0m [38;5;224m[48;5;252m▀[38;5;255m[48;5;231m▀[38;5;61m[48;5;248m▀[0m[38;5;24m█[38;5;61m█[38;5;61m█[38;5;61m█[38;5;17m[48;5;60m▀[0m[38;5;17m█[38;5;237m█[38;5;17m[48;5;238m▀[0m   
[38;5;24m█[38;5;24m[48;5;61m▀[38;5;61m[48;5;61m▀[0m[38;5;25m█[38;5;110m[48;5;103m▀[38;5;217m[48;5;224m▀[38;5;217m[48;5;224m▀[38;5;223m[48;5;224m▀[38;5;255m[48;5;224m▀[0m[38;5;224m███[38;5;224m█[38;5;224m█[38;5;224m█[38;5;255m█[0m [38;5;181m▄[38;5;224m[48;5;255m▀[0m[38;5;230m█[38;5;249m[48;5;103m▀[38;5;25m[48;5;61m▀[0m[38;5;61m█[38;5;61m█[38;5;24m[48;5;24m▀[38;5;103m[48;5;103m▀[38;5;103m[48;5;252m▀[38;5;238m[48;5;146m▀[38;5;17m[48;5;103m▀[38;5;17m[48;5;239m▀[0m[38;5;17m▄[0m 
[38;5;61m█[38;5;24m[48;5;17m▀[38;5;68m[48;5;24m▀[38;5;61m[48;5;68m▀[38;5;24m[48;5;61m▀[38;5;248m[48;5;60m▀[38;5;224m[48;5;253m▀[0m[38;5;224m█[38;5;224m█[38;5;224m██████[38;5;224m█[38;5;224m[48;5;217m▀[38;5;224m[48;5;217m▀[38;5;224m[48;5;146m▀[38;5;251m[48;5;68m▀[38;5;68m[48;5;68m▀[0m[38;5;68m█[38;5;61m█[38;5;61m[48;5;24m▀[38;5;24m[48;5;24m▀[38;5;17m[48;5;24m▀[38;5;60m[48;5;18m▀[38;5;146m[48;5;17m▀[0m[38;5;251m▀[38;5;103m▀[38;5;17m▀[0m 
[38;5;67m[48;5;24m▀[38;5;24m[48;5;68m▀[38;5;61m[48;5;68m▀[0m[38;5;68m█[38;5;68m█[38;5;146m[48;5;146m▀[0m[38;5;188m█[38;5;250m[48;5;61m▀[38;5;252m[48;5;103m▀[38;5;224m[48;5;217m▀[38;5;224m[48;5;224m▀[0m[38;5;224m██[38;5;224m█[38;5;224m█[38;5;224m█[38;5;224m[48;5;224m▀[38;5;224m[48;5;247m▀[38;5;251m[48;5;60m▀[38;5;68m[48;5;25m▀[38;5;68m[48;5;24m▀[38;5;61m[48;5;24m▀[0m[38;5;24m█[38;5;61m█[38;5;61m█[38;5;24m█[38;5;60m█[38;5;17m[48;5;61m▀[0m[38;5;24m▄[0m   
[38;5;17m[48;5;61m▀[38;5;61m[48;5;68m▀[0m[38;5;68m█[38;5;68m[48;5;68m▀[38;5;68m[48;5;110m▀[38;5;188m[48;5;255m▀[38;5;251m[48;5;255m▀[38;5;17m[48;5;237m▀[38;5;237m[48;5;17m▀[38;5;138m[48;5;66m▀[38;5;181m[48;5;60m▀[38;5;181m[48;5;237m▀[38;5;248m[48;5;60m▀[38;5;103m[48;5;146m▀[38;5;249m[48;5;252m▀[38;5;60m[48;5;61m▀[38;5;24m[48;5;68m▀[38;5;24m[48;5;68m▀[38;5;61m[48;5;68m▀[38;5;67m[48;5;61m▀[0m[38;5;24m█[38;5;24m[48;5;61m▀[0m[38;5;25m█[38;5;61m[48;5;61m▀[0m[38;5;61m█[38;5;61m█[38;5;24m[48;5;61m▀[0m[38;5;24m▀[38;5;61m[48;5;24m▀[38;5;24m[48;5;61m▀[0m  
[38;5;24m[48;5;18m▀[38;5;68m[48;5;61m▀[38;5;24m[48;5;24m▀[38;5;103m[48;5;60m▀[38;5;254m[48;5;255m▀[38;5;254m[48;5;252m▀[38;5;103m[48;5;17m▀[38;5;17m[48;5;17m▀[38;5;238m[48;5;252m▀[38;5;245m[48;5;251m▀[38;5;17m[48;5;17m▀[38;5;17m[48;5;60m▀[38;5;60m[48;5;255m▀[0m[38;5;254m█[38;5;253m[48;5;146m▀[38;5;68m[48;5;68m▀[0m[38;5;68m█[38;5;68m█[38;5;68m█[38;5;61m[48;5;68m▀[0m[38;5;61m█[38;5;61m[48;5;24m▀[0m[38;5;24m█[38;5;61m█[38;5;61m█[38;5;61m[48;5;67m▀[38;5;61m[48;5;61m▀[38;5;24m[48;5;61m▀[0m[38;5;24m▄[38;5;61m[48;5;61m▀[0m[38;5;24m▀[0m 
DSH_LOGO
__LT_PAYLOAD_END__
}

payload_update_motd_20_DSH_mono() {
cat <<'__LT_PAYLOAD_END__'
#!/bin/sh
# /etc/update-motd.d/20-DSH-mono
# Prints the ASCII logo.  Install:
#   install -m 0755 20-DSH-mono /etc/update-motd.d/20-DSH-mono
#   run-parts /etc/update-motd.d          # preview
# colour-free grey-block art, 40x20 (works anywhere)
cat <<'DSH_LOGO'
           ░░░░░░
        ░░░░░░░░░░
       ░   █████▒░▓████▓
       ██████▓▓▓▓▓██████████▓
     █▓██▒▒░░░░░░░░░░▒▒▓█████
   ███▒░░░░░░░░░░░░░░░░░░▒▓██▓█▓
  ░▒▒░░░░░░░░░░▒░░░░░░░░░░░░▓████
 ░░░░░░░░░░░░░░▒▒░░░░░░░░░░░░▓██▒
░░░░░░░░░░░░▒░░░▒▒▒▒░░░░░░░░░░▓██▒
░░░░░░░░░░▓█▓░░░░░░░░░▒░░░░░░░▒█▓░
▒░░░░░░░▒███▓░▒░▒░░░░▓█░░░░░░░░▒▒░▒▒
░░░░░░▒███▓ █▒▓▒▒▒▒▒▓██▓░░░░░░░░▒░▒▒
░░░░░░▓██▓ ▓███▓▓▒▓█████▓░░░░░░░  ░░
░░░░▒▒▒██████████████  ██▓░░░░░░░░ ░
░░▒░░▒██████████████▓ ███▓░▒░░░▒▓▓▒░░
░░░▒▒░░▓████████████████▓▒▒▒░░░░ ░▓▓▓░
░░░▒▒▒▒█▓▓▓████████████▓▒▒░░░░░░░░
░░▒▒▒▒▓█▓░░▓▓██▓▓▓▓▓▒▒░░░░░░░░░░░░░░░
░▒▒▒▒▓██▓  ░▒░░░▓▓▓░▒▒▒▒░░░░░▒░░░░ ░░░
░░▒ ▒██▒  ▒█░ ░▓██▒▒▒▒▒▒▒▒░░░▒▒▒▒░░ ░░
DSH_LOGO
__LT_PAYLOAD_END__
}

payload_update_motd_20_DSH_mono_32() {
cat <<'__LT_PAYLOAD_END__'
#!/bin/sh
# /etc/update-motd.d/20-DSH-mono-32
# Prints the ASCII logo.  Install:
#   install -m 0755 20-DSH-mono-32 /etc/update-motd.d/20-DSH-mono-32
#   run-parts /etc/update-motd.d          # preview
# colour-free grey-block art, compact 32x16
cat <<'DSH_LOGO'
        ░░░░░░
      ░░  ██▒░░███
      ███████▓▓███████
    ███▓▒░░░░░░▒▒▒▓████▓
  ▓█▓▒░░░░░░░░░░░░░░▒▓███▓
  ░░░░░░░░░░▒░░░░░░░░░▒███
░░░░░░░░░░░░▒▒▒▒░░░░░░░▒██▒
░░░░░░░░▓█▒░░░░░░░░░░░░░▒█▒
▒░░░░░▒███▒▒▒▒▒░▒█▒░░░░░░▒▒▒▒
░░░░░▓██ ██▓▒▒▒▓███▒░░░░░░░░░
░░░▒▒▓███████████ ██▒░░░░░
░░░░▒███████████ ▓██▓░▒░░▒▓▒░░
░░░▒░▒████████████▓▓▒▒▒░░░░▒▓▓
░▒▒▒▒▓█▒▓████████▓▒▒░░░░░░░░░
░▒▒▒▒██  ▒▒▒▒▓▓▒░▒▒▒░░░░░░░░░░
░▒░▒██░ ▒▓ ░▓█▓▒▒▒▒▒░░░▒▒▒░░░░░
DSH_LOGO
__LT_PAYLOAD_END__
}

payload_update_motd_25_sysinfo() {
cat <<'__LT_PAYLOAD_END__'
#!/bin/sh
#
# /etc/update-motd.d/25-sysinfo
#
# 登录面板：系统概况 + 负载/内存/磁盘占用条 + 连接构成 + 流量 + 最近登录
#
# 安装：
#   install -m 0755 25-sysinfo /etc/update-motd.d/25-sysinfo
#   run-parts /etc/update-motd.d
#
# 设计约定（改样式时请一并遵守，否则很容易"看着怪"）：
#   * 标签一律 2 个汉字 = 显示宽度 4 列，所有行从同一列开始。
#   * 只用单宽度字符：条用 █ ░，箭头用 ↓ ↑。不用 emoji，不用 ─ │ ┌ 这类
#     "宽度歧义"字符——部分终端按 2 列渲染它们，会把整行挤到折行。
#   * 条只表达「占用率」（0–100% 有意义）：负载 / 内存 / 磁盘 / 交换。
#     连接数、构成比例没有"满格=危险"的含义，用对齐的彩色文字表达，
#     免得把"18/142 是活跃连接"误读成"健康度只有 13%"。
#   * 百分比右对齐到固定列，数值才能竖向扫读。
#   * 颜色码由 printf '\033' 运行时生成，本文件不含任何控制字节。
#   * 数据全部取自 /proc 与 /sys，不依赖 ss/netstat/ifconfig。

USE_COLOR=1      # 1 = 彩色，0 = 纯文本
USE_BOLD=1       # 1 = 标签加粗
LOGINS=5         # 登录记录条数
BAR_WIDTH=12     # 占用条宽度（字符数）
WARN=60          # 黄条阈值（百分比）
CRIT=85          # 红条阈值（百分比）
SHOW_CONN=1      # 1 = 显示 连接 / 方向 / 累计
SHOW_TRAFFIC=1   # 1 = 显示 流量
NET_BARS=0       # 0 = 连接类用彩色文字（推荐）；1 = 改用构成条
LOGIN_HEADER=1   # 1 = 登录表显示列标题
HIDE_CURRENT=0   # 1 = 登录记录里隐藏本次会话，会连别人的在线会话一起隐藏
NET_IFACE=''     # 流量统计的网卡，留空自动取默认路由网卡

BAR_FULL='█'     # 占用条：已完成
BAR_EMPTY='░'    # 占用条：空槽
SEG_1='█'        # 构成条：第一段（配合 NET_BARS=1）
SEG_2='▒'        # 构成条：第二段
SEG_3='░'        # 构成条：其余

# 登录表列标题：与下面的 %-14s %-8s %-16s %s 逐列对齐
# （"开始"占 4 列 + 11 空格 = 14；"用户" 4 + 5 = 8；"来源" 4 + 13 = 16）
LOGIN_HDR='开始           用户     来源             时长'

esc=$(printf '\033')
if [ "$USE_COLOR" = 1 ] && [ ${#esc} -eq 1 ]; then
	if [ "$USE_BOLD" = 1 ]; then
		C="${esc}[1;36m"    # 粗体青：标签
	else
		C="${esc}[36m"
	fi
	D="${esc}[90m"          # 灰：次要信息 / 空槽 / 表头
	G="${esc}[32m"          # 绿：正常 / 第一组数值
	Y="${esc}[33m"          # 黄：偏高
	R="${esc}[31m"          # 红：吃紧
	K="${esc}[36m"          # 青：第二组数值
	Z="${esc}[0m"           # 复位
	COLOR=1
else
	C=''; D=''; G=''; Y=''; R=''; K=''; Z=''
	COLOR=0
fi

# ------------------------------------------------------------------ 绘制
# 占用条：bar <百分比整数>
bar() {
	_p=$1
	case "$_p" in ''|*[!0-9]*) _p=0 ;; esac
	[ "$_p" -gt 100 ] && _p=100
	_n=$(( (_p * BAR_WIDTH + 50) / 100 ))
	_f=''
	_e=''
	_i=0
	while [ "$_i" -lt "$_n" ]; do
		_f="$_f$BAR_FULL"
		_i=$(( _i + 1 ))
	done
	_i=0
	while [ "$_i" -lt "$(( BAR_WIDTH - _n ))" ]; do
		_e="$_e$BAR_EMPTY"
		_i=$(( _i + 1 ))
	done
	if [ "$COLOR" = 1 ]; then
		if [ "$_p" -ge "$CRIT" ]; then
			_c=$R
		elif [ "$_p" -ge "$WARN" ]; then
			_c=$Y
		else
			_c=$G
		fi
		printf '%s%s%s%s%s' "$_c" "$_f" "$D" "$_e" "$Z"
	else
		printf '%s%s' "$_f" "$_e"
	fi
}

# 构成条：sbar <值1> <值2> [值3] -> 输出 "<彩条> <值1占比>"
sbar() {
	awk -v a="${1:-0}" -v b="${2:-0}" -v c="${3:-0}" -v w="$BAR_WIDTH" \
	    -v e="$esc" -v s1="$SEG_1" -v s2="$SEG_2" -v s3="$SEG_3" '
		function rep(ch, n,   i, s) {
			s = ""
			for (i = 0; i < n; i++) s = s ch
			return s
		}
		function cl(k) { return (e == "") ? "" : e "[" k "m" }
		BEGIN {
			v[1] = a + 0
			v[2] = b + 0
			v[3] = c + 0
			t = v[1] + v[2] + v[3]
			n[1] = 0; n[2] = 0; n[3] = 0
			if (t <= 0) {
				printf "%s%s %d\n", cl(90), rep(s3, w), 0
				exit
			}
			# 非零项先各占 1 格，剩余格按比例分，最后修正累计误差
			left = w
			for (i = 1; i <= 3; i++) {
				if (v[i] > 0) { n[i] = 1; left-- }
			}
			if (left > 0) {
				got = 0
				for (i = 1; i <= 3; i++) {
					if (v[i] > 0) {
						k = int(v[i] * left / t + 0.5)
						n[i] += k
						got += k
					}
				}
				d = left - got
				if (d != 0) {
					j = 1
					for (i = 2; i <= 3; i++) if (v[i] > v[j]) j = i
					n[j] += d
				}
			}
			if (n[1] + n[2] + n[3] != w) {
				j = 1
				for (i = 2; i <= 3; i++) if (v[i] > v[j]) j = i
				n[j] += w - n[1] - n[2] - n[3]
			}
			printf "%s%s%s%s%s%s%s %d\n", cl(32), rep(s1, n[1]), \
				cl(36), rep(s2, n[2]), cl(90), rep(s3, n[3]), cl(0), \
				int(v[1] * 100 / t + 0.5)
		}'
}

# 带占用条的一行：rowbar <标签> <百分比> <事实>
rowbar() { printf ' %s%s%s  %s  %s%3s%%%s  %s\n' "$C" "$1" "$Z" "$(bar "$2")" "$D" "$2" "$Z" "$3"; }

# 磁盘行：把挂载点放到最后一列（仿 df -h 的列序），避免"挂载点 / 已用 / 总量"三个斜杠连在一起
# "已用 / 总量"是纯 ASCII，可以用 %-14s 按字节补齐对齐
diskrow() { printf ' %s%s%s  %s  %s%3s%%%s  %-14s %s\n' "$C" "$1" "$Z" "$(bar "$2")" "$D" "$2" "$Z" "$3" "$4"; }

# 带构成条的一行：srow <标签> <值1> <值2> [值3] <事实>
srow() {
	read -r _bar _pct <<EOF
$(sbar "$2" "$3" "${4:-0}")
EOF
	printf ' %s%s%s  %s  %s%3s%%%s  %s\n' "$C" "$1" "$Z" "$_bar" "$D" "$_pct" "$Z" "$5"
}

# 纯文字一行：crow <标签> <内容>（内容里可带颜色）
crow() { printf ' %s%s%s  %s\n' "$C" "$1" "$Z" "$2"; }

# 连接/流量行：NET_BARS=1 时改用构成条
netrow() {
	if [ "$NET_BARS" = 1 ]; then
		srow "$1" "$2" "$3" "${4:-0}" "$5"
	else
		crow "$1" "$5"
	fi
}

# 无条的信息行
row() { printf ' %s%s%s  %s\n' "$C" "$1" "$Z" "$2"; }

# ------------------------------------------------------------------ 系统
os=$( . /etc/os-release 2>/dev/null; printf '%s' "${PRETTY_NAME:-Linux}" )
kern=$(uname -r)
arch=$(uname -m)
host=$(uname -n)
# "up 12 weeks, 3 days, 15 hours, 51 minutes" -> "12 weeks, 3 days"
up=$(uptime -p 2>/dev/null | sed 's/^up //')
up=$(printf '%s' "$up" | awk -F', ' '{ if (NF > 2) printf "%s, %s", $1, $2; else printf "%s", $0 }')

# 容器（LXC/OpenVZ/部分 Docker）里 /proc/meminfo、/proc/cpuinfo、/proc/loadavg 报的都是
# 宿主机的数字，真实配额在 cgroup 里。cgroup v2 看 /sys/fs/cgroup/memory.max，
# v1 看 /sys/fs/cgroup/memory/ 目录下那几个文件。
cgver=''; cg_mem_limit=''; cg_mem_used=''; cg_swap_limit=''; cg_swap_used=''
cg_quota=''; cg_period=''
if [ -r /sys/fs/cgroup/memory.max ]; then
	cgver=2
	cg_mem_limit=$(cat /sys/fs/cgroup/memory.max 2>/dev/null)
	cg_mem_used=$(cat /sys/fs/cgroup/memory.current 2>/dev/null)
	cg_swap_limit=$(cat /sys/fs/cgroup/memory.swap.max 2>/dev/null)
	cg_swap_used=$(cat /sys/fs/cgroup/memory.swap.current 2>/dev/null)
	cg_quota=$(awk '{print $1}' /sys/fs/cgroup/cpu.max 2>/dev/null)
	cg_period=$(awk '{print $2}' /sys/fs/cgroup/cpu.max 2>/dev/null)
elif [ -r /sys/fs/cgroup/memory/memory.limit_in_bytes ]; then
	cgver=1
	cg_mem_limit=$(cat /sys/fs/cgroup/memory/memory.limit_in_bytes 2>/dev/null)
	cg_mem_used=$(cat /sys/fs/cgroup/memory/memory.usage_in_bytes 2>/dev/null)
	cg_swap_limit=$(cat /sys/fs/cgroup/memory/memory.memsw.limit_in_bytes 2>/dev/null)
	cg_swap_used=$(cat /sys/fs/cgroup/memory/memory.memsw.usage_in_bytes 2>/dev/null)
	cg_quota=$(cat /sys/fs/cgroup/cpu/cpu.cfs_quota_us 2>/dev/null)
	cg_period=$(cat /sys/fs/cgroup/cpu/cpu.cfs_period_us 2>/dev/null)
fi
# v1 的 memsw 同时包含内存和交换。两次读取有时间差，负差值按 0 显示。
memsw_delta() {
	case "$1" in ''|*[!0-9]*) return 0 ;; esac
	case "$2" in ''|*[!0-9]*) return 0 ;; esac
	if [ "$1" -gt "$2" ]; then printf '%s' "$(( $1 - $2 ))"; else printf '0'; fi
}
if [ "$cgver" = 1 ]; then
	# 内核用接近 LONG_MAX 的页对齐值表示无限制，不能将两个无限额相减为 0。
	case "$cg_swap_limit" in
		9223372036854??????) cg_swap_limit='' ;;
		*) cg_swap_limit=$(memsw_delta "$cg_swap_limit" "$cg_mem_limit") ;;
	esac
	cg_swap_used=$(memsw_delta "$cg_swap_used" "$cg_mem_used")
fi

cores=$(nproc 2>/dev/null)
[ -n "$cores" ] || cores=$(getconf _NPROCESSORS_ONLN 2>/dev/null)
[ -n "$cores" ] || cores=$(grep -c '^processor' /proc/cpuinfo 2>/dev/null)
[ -n "$cores" ] || cores=1
# cgroup 的 CPU 配额（"200000 100000" = 2 核）可能小于 nproc，取较小值
case "$cg_quota" in
	''|max|*[!0-9]*) ;;
	*) if [ "$cg_quota" -gt 0 ] && [ "${cg_period:-0}" -gt 0 ]; then
		qc=$(( (cg_quota + cg_period - 1) / cg_period ))
		[ "$qc" -gt 0 ] && [ "$qc" -lt "$cores" ] && cores=$qc
	fi ;;
esac

loads=$(awk '{printf "%s %s %s", $1, $2, $3}' /proc/loadavg 2>/dev/null)
l1=$(awk '{print $1}' /proc/loadavg 2>/dev/null)
# 负载条 = load1 / 核数：100% 表示每核一个可运行任务
lp=$(awk -v l="${l1:-0}" -v c="$cores" 'BEGIN{ p = (c > 0) ? l * 100 / c : 0; if (p > 999) p = 999; printf "%d", p }')

# 内存：cgroup 限额有效就用它（容器），否则退回 /proc/meminfo（物理机）
mem=$(awk -v lim="$cg_mem_limit" -v used="$cg_mem_used" '
	function h(b) {
		if (b <= 0)          return "0"
		if (b >= 1073741824) return sprintf("%.1fG", b / 1073741824)
		if (b >= 1048576)    return sprintf("%dM", b / 1048576)
		return sprintf("%dK", b / 1024)
	}
	function n(x) { return (x ~ /^[0-9]+$/) ? x + 0 : -1 }
	/^MemTotal:/     { t = $2 }
	/^MemAvailable:/ { a = $2 }
	/^MemFree:/      { f = $2 }
	END {
		if (!t) exit
		if (!a) a = f
		host = t * 1024
		L = n(lim)
		if (L > 0 && L < host) {          # 有效限额；v1 的"无限制"是个远大于宿主的数
			U = n(used)
			if (U < 0 || U > L) U = L - (t - a) * 1024
			if (U < 0) U = 0
			printf "%d %s %s", U * 100 / L, h(U), h(L)
		} else {
			U = (t - a) * 1024
			printf "%d %s %s", U * 100 / host, h(U), h(host)
		}
	}' /proc/meminfo)
mp=''; mu=''; mt=''
if [ -n "$mem" ]; then
	read -r mp mu mt <<EOF
$mem
EOF
fi

# 交换：同样以 cgroup 为准；v2 的 swap.max=0 或 v1 的 memsw==memory 都表示没有交换
swapinfo=$(awk -v lim="$cg_swap_limit" -v used="$cg_swap_used" '
	function h(b) {
		if (b <= 0)          return "0"
		if (b >= 1073741824) return sprintf("%.1fG", b / 1073741824)
		if (b >= 1048576)    return sprintf("%dM", b / 1048576)
		return sprintf("%dK", b / 1024)
	}
	function n(x) { return (x ~ /^[0-9]+$/) ? x + 0 : -1 }
	/^SwapTotal:/ { t = $2 }
	/^SwapFree:/  { f = $2 }
	END {
		host = t * 1024
		L = n(lim)
		if (L == 0) exit
		if (L > 0 && L <= host) {
			tot = L
			U = n(used)
			if (U < 0) exit
		} else {
			tot = host
			U = (t - f) * 1024
		}
		if (tot <= 0) exit
		printf "%d %s %s", U * 100 / tot, h(U), h(tot)
	}' /proc/meminfo)
sp=''; su=''; st=''
if [ -n "$swapinfo" ]; then
	read -r sp su st <<EOF
$swapinfo
EOF
fi

# 真实挂载点，每个一行：mount 百分比 已用 总量
disks=$(df -h --output=target,pcent,used,size -x tmpfs -x devtmpfs -x vfat -x squashfs 2>/dev/null \
	| awk 'NR > 1 { sub(/%$/, "", $2); print $1, $2, $3, $4 }' | head -n 3)
[ -n "$disks" ] || disks=$(df -h / 2>/dev/null | awk 'NR == 2 { sub(/%$/, "", $5); print $6, $5, $3, $2 }')

users=$(who 2>/dev/null | wc -l | tr -d ' ')
procs=$(ls -d /proc/[0-9]* 2>/dev/null | wc -l | tr -d ' ')

# ------------------------------------------------------------------ 连接
# /proc/net/tcp{,6} 的 st 列是十六进制状态：01=ESTABLISHED  0A=LISTEN
# 方向判定：本地端口落在 LISTEN 集合里 = 入站（被连）；否则 = 出站（本机主动发起）
conn=$(awk '
	FNR > 1 && NF >= 4 {
		total++
		st = $4
		split($2, a, ":")
		if (st == "0A") {
			ln++
			listen[a[2]] = 1
		} else if (st == "01") {
			est++
			eport[a[2]]++
		}
	}
	END {
		inb = 0
		outb = 0
		for (p in eport) {
			if (p in listen) inb += eport[p]
			else outb += eport[p]
		}
		printf "%d %d %d %d %d", total + 0, est + 0, outb, inb, ln + 0
	}' /proc/net/tcp /proc/net/tcp6 2>/dev/null)

# 累计建连：/proc/net/snmp 的 Tcp: 行按列名定位 ActiveOpens / PassiveOpens
# 输出 原值+显示值：原值给条算比例，显示值给人看
opens=$(awk '
	function hn(x) {
		if (x >= 1000000) return sprintf("%.1fM", x / 1000000)
		if (x >= 10000)   return sprintf("%.1fk", x / 1000)
		return sprintf("%d", x)
	}
	/^Tcp:/ {
		if (!got) {
			for (i = 2; i <= NF; i++) {
				if ($i == "ActiveOpens")  ai = i
				if ($i == "PassiveOpens") pi = i
			}
			got = 1
			next
		}
		if (ai && pi) printf "%d %d %s %s", $ai + 0, $pi + 0, hn($ai + 0), hn($pi + 0)
	}' /proc/net/snmp 2>/dev/null)

# ------------------------------------------------------------------ 流量
iface=$NET_IFACE
[ -n "$iface" ] || iface=$(awk '$2 == "00000000" { print $1; exit }' /proc/net/route 2>/dev/null)
[ -n "$iface" ] || iface=$(ls /sys/class/net 2>/dev/null | grep -v '^lo$' | head -n 1)

# 输出 原值+显示值+均速
traffic=''
[ -n "$iface" ] && traffic=$(awk -v n="$iface" '
	function h(k) {
		if (k >= 1073741824) return sprintf("%.1fG", k / 1073741824)
		if (k >= 1048576)    return sprintf("%.1fM", k / 1048576)
		if (k >= 1024)       return sprintf("%.1fK", k / 1024)
		return sprintf("%dB", k)
	}
	BEGIN {
		rf = "/sys/class/net/" n "/statistics/rx_bytes"
		tf = "/sys/class/net/" n "/statistics/tx_bytes"
		if ((getline rv < rf) <= 0) exit
		if ((getline tv < tf) <= 0) exit
		rv += 0
		tv += 0
		up = 1
		if ((getline u < "/proc/uptime") > 0) up = (u + 0 > 0) ? u + 0 : 1
		printf "%d %d %s %s %s %s", rv, tv, h(rv), h(tv), h(rv / up), h(tv / up)
	}' 2>/dev/null)

ctotal=''; cest=''; cout=''; cin=''; clisten=''
if [ -n "$conn" ]; then
	read -r ctotal cest cout cin clisten <<EOF
$conn
EOF
fi
oar=''; opr=''; oa=''; op=''
if [ -n "$opens" ]; then
	read -r oar opr oa op <<EOF
$opens
EOF
fi
rxr=''; txr=''; rxv=''; txv=''; rrate=''; trate=''
if [ -n "$traffic" ]; then
	read -r rxr txr rxv txv rrate trate <<EOF
$traffic
EOF
fi

if [ "$HIDE_CURRENT" = 1 ]; then
	drop='still logged in'
else
	drop='@@never-matches@@'
fi

# 登录记录：重排成对齐表格（last 原始输出的宽间距很难看）
# LC_ALL=C 保证月份是英文 Jan..Dec，字段位置固定
logins=$(LC_ALL=C last -i -n 100 2>/dev/null | awk -v n="$LOGINS" -v drop="$drop" -v e="$esc" '
	BEGIN {
		split("Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec", mn, " ")
		for (i = 1; i <= 12; i++) mon[mn[i]] = i
	}
	$2 ~ /^pts\// {
		if (index($0, drop) > 0) next
		if (++shown > n) exit
		start = sprintf("%02d-%02d %s", mon[$5] + 0, $6 + 0, $7)
		if (index($0, "still logged in") > 0) {
			dur = (e == "") ? "在线" : e "[32m在线" e "[0m"
		} else if ($NF ~ /^\([0-9]/) {
			d = $NF
			gsub(/[()]/, "", d)
			dur = d
		} else {
			dur = "-"
		}
		printf "   %-14s %-8s %-16s %s\n", start, $1, $3, dur
	}')

# ------------------------------------------------------------------ 输出
# 前面 20-logo 已经输出过空行，这里不再补
row "系统" "$os · $kern · $arch"
row "主机" "$host${up:+ · $up}${users:+ · 在线 $users 人}${procs:+ · 进程 $procs}"

# 占用率一组
printf '\n'
[ -n "$lp" ] && rowbar "负载" "$lp" "${loads:-n/a} · ${cores} 核"
[ -n "$mem" ] && rowbar "内存" "$mp" "$mu / $mt"
[ -n "$sp" ] && rowbar "交换" "$sp" "$su / $st"
if [ -n "$disks" ]; then
	_first=1
	while read -r _mnt _pct _used _size; do
		[ -n "$_mnt" ] || continue
		if [ "$_first" = 1 ]; then _lbl='磁盘'; _first=0; else _lbl='    '; fi
		diskrow "$_lbl" "$_pct" "$_used / $_size" "$_mnt"
	done <<EOF
$disks
EOF
fi

# 连接与流量一组
if { [ "$SHOW_CONN" = 1 ] && [ -n "$ctotal" ]; } || { [ "$SHOW_TRAFFIC" = 1 ] && [ -n "$rxr" ]; }; then
	printf '\n'
fi
if [ "$SHOW_CONN" = 1 ] && [ -n "$ctotal" ]; then
	cother=$(( ctotal - cest - clisten ))
	[ "$cother" -lt 0 ] && cother=0
	netrow "连接" "$cest" "$clisten" "$cother" \
		"${ctotal} 个 · ${G}建立 ${cest}${Z} · ${K}监听 ${clisten}${Z} · ${D}其他 ${cother}${Z}"
	netrow "方向" "$cout" "$cin" 0 \
		"${G}出站 ${cout}${Z} · ${K}入站 ${cin}${Z}"
	[ -n "$oar" ] && netrow "累计" "$oar" "$opr" 0 \
		"${G}主动建连 ${oa}${Z} · ${K}被动建连 ${op}${Z} · ${D}开机以来${Z}"
fi
[ "$SHOW_TRAFFIC" = 1 ] && [ -n "$rxr" ] && netrow "流量" "$rxr" "$txr" 0 \
	"${iface} ${G}↓ ${rxv}${Z} ${K}↑ ${txv}${Z} · ${D}均速${Z} ${G}↓ ${rrate}/s${Z} ${K}↑ ${trate}/s${Z}"

# 登录记录
printf '\n %s%s%s\n' "$C" "最近 $LOGINS 次 SSH 登录" "$Z"
if [ -n "$logins" ]; then
	[ "$LOGIN_HEADER" = 1 ] && printf '   %s%s%s\n' "$D" "$LOGIN_HDR" "$Z"
	printf '%s\n' "$logins"
elif ! command -v last >/dev/null 2>&1; then
	# Debian 13 的 util-linux 不再提供 last，需安装 wtmpdb（它提供兼容的 last 命令）
	printf '   %s没有 last 命令（Debian 13 请安装 wtmpdb 与 libpam-wtmpdb）%s\n' "$D" "$Z"
else
	printf '   %s读不到登录记录（登录数据库为空或不可读）%s\n' "$D" "$Z"
fi
__LT_PAYLOAD_END__
}

# @@LT_PAYLOADS_END@@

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
