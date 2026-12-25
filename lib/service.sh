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
