#!/usr/bin/env bash
exit 2 # @template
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

# @include lib/ui.sh
# @include lib/input.sh
# @include lib/log.sh

# @include lib/menu.sh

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

# @include lib/swap.sh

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
