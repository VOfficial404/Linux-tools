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
        ask_yn "仍要继续吗？" n || return 1
    fi

    # ---- 冲突的软件包 -------------------------------------------------------
    for p in "${CONFLICTS[@]}"; do
        pkg_installed "$p" && conflicts+=("$p")
    done
    if (( ${#conflicts[@]} )); then
        warn "以下软件包与 Docker 官方版冲突，需要先卸载：${conflicts[*]}"
        info " /var/lib/docker 里的镜像、容器和数据卷会保留，但用旧版跑着的容器会停止。"
        ask_yn "卸载这些软件包并继续吗？" n || { info " 已取消，没有做任何修改。"; return 1; }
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
        ask_yn "未检测到 Docker 软件包，逐项检查上次保留的文件吗？" n || return 0
        leftovers=1
    else
        ask_yn "卸载 Docker 和 Docker Compose 吗？" n || return 0
    fi
    for unit in "${units[@]}"; do
        if [[ $unit == docker.service ]]; then
            state=$(systemctl show -p ActiveState --value "$unit") || return 1
            case $state in
                active)
                    running=$(docker ps -q) || { warn "查询运行中的容器失败"; return 1; }
                    if [[ -n $running ]]; then
                        warn "当前有容器在运行，卸载会把它们停掉。"
                        ask_yn "仍要继续吗？" n || return 0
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
    if (( remove_shim )) && { (( ! leftovers )) || ask_yn "删除工具创建的 Compose 兼容命令吗？" n; }; then
        rm -f -- "$COMPOSE_SHIM" || return 1
    fi
    info " 保留可能共用的 containerd 服务、软件包和数据。"
    if ask_yn "永久删除 /var/lib/docker 下的镜像、容器和数据卷吗？" n; then
        rm -rf -- /var/lib/docker || return 1
        ok "已删除 /var/lib/docker"
    fi
    if ask_yn "删除 Docker 的配置（/etc/docker）和 apt 软件源吗？" n; then
        rm -rf -- /etc/docker || return 1
        rm -f -- "$SOURCE_LIST" "$KEYRING" || return 1
    fi
    if (( leftovers )); then ok "残留检查完成"; else ok "卸载完成"; fi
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
    MENU_HEADER=(" 从哪个软件源安装？已安装时会升级到最新版。")
    menu_item 1 "Docker 官方源" "info|download.docker.com"
    menu_item 2 "阿里云镜像"    "info|国内服务器推荐"
    menu_item 3 "清华大学镜像"  "info|mirrors.tuna.tsinghua.edu.cn"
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
    install_docker
}

menu() {
    local last=1
    while true; do
        menu_reset
        status_header
        if docker_installed; then
            menu_item 1 "升级 Docker" "info|安装最新版 Docker + Compose"
            menu_item 2 "卸载"        "warn|可选是否删除镜像和数据"
        else
            menu_item 1 "安装 Docker" "info|Docker + Compose 插件，可选国内镜像"
            menu_item 2 "检查卸载残留" "info|逐项确认，默认保留"
        fi
        menu_blank
        menu_item 0 "$BACK_LABEL"
        menu_run "Docker + Compose" 0 "$last"
        last=$MENU_CHOICE
        case $MENU_CHOICE in
            1) interactive_install; [[ $? == 2 ]] && continue ;;
            2) page "Docker $G_ARROW 卸载与残留检查"; uninstall_docker ;;
            *) clear_screen; return 0 ;;
        esac
        pause
    done
}

main() {
    local action=''
    case ${1:-} in
        --install)   action=install ;;
        --uninstall) action=uninstall ;;
        -h|--help)   usage; exit 0 ;;
        '') ;;
        *) usage >&2; die "未知参数：$1" ;;
    esac
    [[ $EUID -eq 0 ]] || die "请使用 root 权限运行：sudo bash $0"
    detect_os

    case $action in
        install)
            ASSUME_YES=1
            install_docker ;;
        uninstall)
            (( HAVE_TTY )) || die "卸载需要交互式终端确认。"
            uninstall_docker ;;
        '')
            (( HAVE_TTY )) || die "需要交互式终端。非交互安装请加 --install。"
            menu ;;
    esac
}

main "$@"
