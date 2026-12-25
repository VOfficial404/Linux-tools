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
