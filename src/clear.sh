#!/usr/bin/env bash
exit 2 # @template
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

# @include lib/ui.sh
# @include lib/input.sh
# @include lib/log.sh

# @include lib/menu.sh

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
