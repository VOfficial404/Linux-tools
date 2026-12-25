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
