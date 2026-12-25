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
