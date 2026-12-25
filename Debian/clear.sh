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
