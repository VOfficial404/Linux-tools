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
