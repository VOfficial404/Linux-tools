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
