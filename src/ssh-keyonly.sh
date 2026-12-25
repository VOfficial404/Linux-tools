#!/usr/bin/env bash
exit 2 # @template
#
# SSH 禁止密码登录，只允许密钥登录（Debian 12 / 13）
#
# 用法：
#   sudo bash ssh-keyonly.sh            交互式菜单
#   sudo bash ssh-keyonly.sh --status   只查看当前实际生效的登录设置
#   sudo bash ssh-keyonly.sh --restore  删除本脚本的配置，恢复原来的登录方式
#
# 做法：不改 /etc/ssh/sshd_config 本身，只写一个单独的文件
# /etc/ssh/sshd_config.d/00-linux-tools-keyonly.conf，恢复时删掉它即可。
#   * sshd 对同一个选项只认第一次出现的值。Debian 的 sshd_config 开头就 Include 了 sshd_config.d/*.conf，
#     文件名用 00 开头，能排在 cloud-init 写的 50-cloud-init.conf（常见内容 PasswordAuthentication yes）前面
#
# 与常见教程的不同：
#   * 不设 UsePAM no。Debian 上关掉 PAM 后，登录面板（pam_motd）、资源限制（pam_limits）、
#     systemd 登录会话都会失效。关掉 KbdInteractiveAuthentication 后，PAM 就不会再询问密码
#   * ChallengeResponseAuthentication 从 OpenSSH 8.7 起改名为 KbdInteractiveAuthentication，这里用新名字
#   * 应用前检查各用户有没有可用的公钥，一把都没有就拒绝，避免把自己锁在外面
#   * 写入后先用 sshd -t 检查语法、用 sshd -T 确认真的生效，不对就自动撤销；最后 reload 而不是 restart，
#     已经连着的会话不受影响。Debian 的服务名是 ssh，sshd 只是别名

set -uo pipefail

CONF_DIR="/etc/ssh/sshd_config.d"
CONF="$CONF_DIR/00-linux-tools-keyonly.conf"
MAIN_CONF="/etc/ssh/sshd_config"
SSHD=$(command -v sshd 2>/dev/null || echo /usr/sbin/sshd)

# @include lib/ui.sh
# @include lib/input.sh
# @include lib/log.sh

# @include lib/menu.sh

usage() {
    cat <<EOF
用法: sudo bash ${0##*/} [选项]

  （不带参数）   打开交互式菜单
  --status       查看 sshd -T 解析的 SSH 登录设置
  --restore      删除本脚本的配置，恢复原来的登录方式
  -h, --help     显示本帮助
EOF
}

# -----------------------------------------------------------------------------
# 读取 sshd 实际生效的配置
# -----------------------------------------------------------------------------
# sshd -t / -T 需要这个目录；sshd 没在运行时可能不存在
prep_sshd() { [[ -d /run/sshd ]] || mkdir -p -m 0755 /run/sshd; }

SSHD_T=''
load_effective() { prep_sshd; SSHD_T=$("$SSHD" -T 2>/dev/null) || SSHD_T=''; }

# eff <选项名，小写>：取 sshd -T 输出里的值
eff() { awk -v k="$1" '$1 == k { $1 = ""; sub(/^ /, ""); print; exit }' <<<"$SSHD_T"; }

yn_text() {
    case $1 in
        yes) printf '允许' ;;
        no)  printf '禁止' ;;
        *)   printf '%s' "${1:-未知}" ;;
    esac
}

# 当前是哪个用户在操作（通过 sudo 时取原用户）
current_user() { printf '%s' "${SUDO_USER:-root}"; }

# 可以登录的用户：root，以及 UID ≥ 1000、shell 不是 nologin/false 的普通用户
login_users() {
    getent passwd | awk -F: '$1 == "root" || ($3 >= 1000 && $3 < 65534 && $7 !~ /(nologin|false)$/) { print $1 }'
}

# keys_of <用户>：该用户 authorized_keys 里有效公钥的数量（按 sshd 的 AuthorizedKeysFile 设置查找）
keys_of() {
    local user=$1 home files f n=0
    home=$(getent passwd "$user" | cut -d: -f6)
    [[ -n $home ]] || { echo 0; return; }
    files=$(eff authorizedkeysfile)
    [[ -n $files ]] || files=".ssh/authorized_keys .ssh/authorized_keys2"
    # OpenSSH 的 none 关闭公钥文件查找，不能误把家目录里的同名文件当作登录凭据。
    [[ $files != none ]] || { echo 0; return; }
    for f in $files; do      # 这里需要按空格拆分，故意不加引号
        f=${f//"%h"/$home}
        f=${f//"%u"/$user}
        [[ $f == /* ]] || f="$home/$f"
        [[ -f $f ]] || continue
        n=$(( n + $(ssh-keygen -lf "$f" 2>/dev/null | wc -l) ))
    done
    echo "$n"
}

# yn_badge <yes|no> <yes 时的级别> <no 时的级别>：允许 / 禁止，带颜色，放进 BADGE
yn_badge() {
    case $1 in
        yes) badge "$2|允许" ;;
        no)  badge "$3|禁止" ;;
        *)   badge "info|$(yn_text "$1")" ;;
    esac
}

# status_rows：当前实际生效的登录设置，每行放进 STATUS_ROWS；读不到 sshd 配置时返回 1
status_rows() {
    STATUS_ROWS=()
    load_effective
    if [[ -z $SSHD_T ]]; then
        STATUS_ROWS=(" $RED$G_ERR 无法读取 sshd 配置（sshd -T 失败），配置文件可能有错误$NC")
        return 1
    fi
    KV_W=12
    yn_badge "$(eff passwordauthentication)" warn on;        kv 密码登录 "$BADGE";     STATUS_ROWS+=("$KV")
    yn_badge "$(eff kbdinteractiveauthentication)" warn on;  kv 键盘交互登录 "$BADGE ${DIM}（PAM 通过它询问密码）$NC"; STATUS_ROWS+=("$KV")
    yn_badge "$(eff pubkeyauthentication)" on danger;        kv 密钥登录 "$BADGE";     STATUS_ROWS+=("$KV")
    yn_badge "$(eff permitemptypasswords)" danger on;        kv 空密码登录 "$BADGE";   STATUS_ROWS+=("$KV")
    kv "root 登录" "$(eff permitrootlogin)";                                         STATUS_ROWS+=("$KV")
    if [[ -f $CONF ]]; then
        if [[ $(eff passwordauthentication) != no || $(eff kbdinteractiveauthentication) != no || $(eff pubkeyauthentication) != yes ]]; then
            badge "warn|配置存在，但未确认仅允许密钥登录"
        elif systemctl is-active --quiet ssh.service sshd.service ssh.socket 2>/dev/null; then
            badge "on|配置符合预期 $G_DOT $CONF"
        else
            badge "warn|配置符合预期，未检测到活动 SSH 服务或套接字"
        fi
    else
        badge "off|未应用"
    fi
    kv 本脚本配置 "$BADGE"; STATUS_ROWS+=("$KV")
}

# show_status：直接打印（--status 用）
show_status() {
    local rc=0
    status_rows || rc=1
    title_line "SSH 登录方式"
    term_size; hr "$UI_W"
    printf '%s %s（sshd -T 解析的配置）%s\n%s\n' "$TITLE" "$DIM" "$NC" "$HR"
    printf '%s\n' "${STATUS_ROWS[@]}"
    printf '%s\n' "$HR"
    return $rc
}

# -----------------------------------------------------------------------------
# 应用 / 恢复
# -----------------------------------------------------------------------------
reload_ssh() {
    local unit
    for unit in ssh sshd; do
        if systemctl is-active --quiet "$unit.service" 2>/dev/null; then
            systemctl reload "$unit.service" && return 0
            warn "systemctl reload $unit 失败"
            return 1
        fi
    done
    if systemctl is-active --quiet ssh.socket 2>/dev/null; then
        info " ssh 由 ssh.socket 按需启动，新连接会自动使用新配置。"
        return 0
    fi
    warn "没有找到活动的 SSH 服务或套接字，无法确认重载。"
    return 1
}

enable_keyonly() {
    local actual
    if [[ -n $2 ]]; then
        if [[ -s $MAIN_CONF ]]; then
            sed -i '1i Include /etc/ssh/sshd_config.d/*.conf' "$MAIN_CONF" || return 1
        else
            printf '%s\n' 'Include /etc/ssh/sshd_config.d/*.conf' > "$MAIN_CONF" || return 1
        fi
    fi
    "$SSHD" -t || return 1
    load_effective
    actual=$(eff permitrootlogin)
    [[ -n $SSHD_T && $(eff passwordauthentication) == no &&
       $(eff kbdinteractiveauthentication) == no && $(eff pubkeyauthentication) == yes &&
       ${actual/without-password/prohibit-password} == "$1" ]]
}

# apply_keyonly <root 登录方式：prohibit-password | no | keep>
apply_keyonly() {
    local root_mode=$1 me u n total=0 saved='' backup='' tmp need_admin=0 admin=''
    me=$(current_user)
    load_effective
    [[ -n $SSHD_T ]] || { warn "无法读取 sshd 配置（sshd -T 失败），请先修好现有配置。"; return 1; }

    # keep 也要保留旧 drop-in 本身提供的 root 设置。
    if [[ $root_mode == keep ]]; then
        root_mode=$(eff permitrootlogin)
        root_mode=${root_mode/without-password/prohibit-password}
    fi
    case $root_mode in
        no|forced-commands-only) need_admin=1 ;;
        yes|prohibit-password) ;;
        *) warn "无法确定 root 登录方式，已取消。"; return 1 ;;
    esac

    # ---- 防止把自己锁在外面 -------------------------------------------------
    section "各用户已配置的公钥"
    while read -r u; do
        n=$(keys_of "$u")
        if [[ $u == root && $need_admin == 1 ]]; then
            badge "off|$n 把（root 不能登录交互式终端）"
            kv "$u" "$BADGE" 16; info "$KV"
            continue
        fi
        total=$(( total + n ))
        if (( n )); then
            # -l 指定命令只查询该命令的授权，不启动 shell，也不接受仅有其他命令权限的用户。
            if (( need_admin )) && [[ -z $admin ]] && command -v sudo >/dev/null &&
               sudo -n -l -U "$u" -u root /bin/sh >/dev/null 2>&1; then
                admin=$u
            fi
            badge "on|$n 把"
        else
            badge "warn|没有公钥，禁止密码后将无法登录"
        fi
        kv "$u" "$BADGE" 16; info "$KV"
    done < <(login_users)
    printf '\n'

    if (( total == 0 )); then
        warn "没有任何可登录的用户配置了公钥，现在禁止密码登录会把所有人锁在外面，已取消。"
        warn "请先用菜单里的「添加公钥」，并确认用密钥能登录。"
        return 1
    fi
    if (( need_admin )); then
        if [[ -z $admin ]]; then
            warn "root 将无法交互登录，未能确认有同一普通用户既有公钥又能通过 sudo 以 root 运行 /bin/sh，已取消。"
            warn "请检查 sudo 是否可用及其授权，保留当前连接，另开 SSH 会话验证密钥登录和管理权限。"
            return 1
        fi
        warn "请保留当前连接，先另开 SSH 会话用 $admin 验证密钥登录和 sudo 管理权限，确认可用后再继续。"
    fi
    if [[ ! ($me == root && $root_mode == no) ]] && (( $(keys_of "$me") == 0 )); then
        warn "你当前使用的用户 $me 没有公钥，禁止密码登录后 $me 将无法登录。"
        ask_yn "仍要继续吗？" n || { LT_LOG_RESULT=cancelled; info " 已取消，没有做任何修改。"; return 1; }
    fi
    if grep -qsiE '^[[:space:]]*Match[[:space:]]' "$MAIN_CONF" "$CONF_DIR"/*.conf; then
        warn "sshd 配置里有 Match 段，它可能为部分用户或来源重新打开密码登录，请自行检查。"
    fi

    printf '\n'
    ask_yn "确认禁止 SSH 密码登录吗？" n || { LT_LOG_RESULT=cancelled; info " 已取消，没有做任何修改。"; return 1; }

    # 暂存文件不匹配 *.conf，写完并设置权限后再替换。
    mkdir -p -- "$CONF_DIR" || return 1
    tmp=$(mktemp "$CONF.new.XXXXXXXX") || return 1
    if ! printf '%s\n' '# 由 Linux-tools ssh-keyonly.sh 生成。' \
        'PubkeyAuthentication yes' 'PasswordAuthentication no' \
        'KbdInteractiveAuthentication no' 'PermitEmptyPasswords no' \
        "PermitRootLogin $root_mode" > "$tmp" || ! chmod 644 "$tmp"; then
        rm -f -- "$tmp"
        return 1
    fi
    grep -qiE '^[[:space:]]*Include[[:space:]]+/etc/ssh/sshd_config\.d/\*\.conf([[:space:]]|$)' "$MAIN_CONF" || {
        if [[ $? != 1 ]] || ! backup=$(mktemp "$MAIN_CONF.bak.XXXXXXXX") ||
           ! cp -a -- "$MAIN_CONF" "$backup"; then
            rm -f -- "$tmp" "$backup"
            return 1
        fi
    }
    if [[ -e $CONF || -L $CONF ]]; then
        if ! saved=$(mktemp "$CONF.save.XXXXXXXX") || ! mv -fT -- "$CONF" "$saved"; then
            rm -f -- "$tmp" "$saved" "$backup"
            return 1
        fi
    fi
    if mv -fT -- "$tmp" "$CONF" && enable_keyonly "$root_mode" "$backup" && reload_ssh; then
        [[ -z $saved ]] || rm -f -- "$saved"
        [[ -z $backup ]] || info " 已添加 Include，主配置备份在 $backup"
    else
        warn "写入、校验或重载 SSH 配置失败，正在撤销修改，请保留当前会话。"
        if [[ -n $saved ]]; then
            mv -fT -- "$saved" "$CONF" || warn "请从 $saved 手动还原 $CONF。"
        else
            rm -f -- "$CONF" || warn "请手动删除 $CONF。"
        fi
        if [[ -n $backup ]]; then
            mv -fT -- "$backup" "$MAIN_CONF" || warn "请从 $backup 手动还原 $MAIN_CONF。"
        fi
        rm -f -- "$tmp"
        return 1
    fi
    ok "已禁止 SSH 密码登录，现在只能用密钥登录。"
    printf '\n %s%s 不要关闭当前这个 SSH 窗口！%s先另开一个终端测试：\n\n' "$RED$BOLD" "$G_WARN" "$NC"
    info "   1. 用密钥能登录"
    info "      $CYAN ssh ${admin:-$me}@<服务器IP>$NC"
    info "   2. 密码会被拒绝，应该提示 Permission denied (publickey)"
    info "      $CYAN ssh -o PubkeyAuthentication=no -o PreferredAuthentications=password ${admin:-$me}@<服务器IP>$NC"
    printf '\n'
    info " 如果登不上，在当前窗口（或服务商的 VNC / 控制台）执行下面这行即可恢复："
    info "   $CYAN rm -f $CONF && systemctl reload ssh$NC"
}

restore_login() {
    if [[ ! -f $CONF ]]; then
        LT_LOG_RESULT=skipped
        info " 没有应用过本脚本的配置，无需恢复。"
        return 0
    fi
    # 同目录暂存，避开 *.conf，失败时原样移回。
    local saved
    prep_sshd || return 1
    saved=$(mktemp "$CONF.restore.XXXXXXXX") || return 1
    mv -fT -- "$CONF" "$saved" || { rm -f -- "$saved"; return 1; }
    if ! "$SSHD" -t || ! reload_ssh; then
        if mv -fT -- "$saved" "$CONF"; then
            warn "恢复登录设置失败，已放回 $CONF，请核对服务状态。"
        else
            warn "恢复登录设置失败，请从 $saved 手动还原 $CONF。"
        fi
        return 1
    fi
    rm -f -- "$saved" || return 1
    ok "已删除 $CONF，恢复为系统原来的登录设置。"
    load_effective
    if [[ $(eff passwordauthentication) == no && $(eff kbdinteractiveauthentication) == no ]]; then
        info " 注意：系统的其他配置本身就禁止了密码登录，所以现在仍然是禁止的。"
    fi
}

# -----------------------------------------------------------------------------
# 添加公钥
# -----------------------------------------------------------------------------
# 仅在目标用户身份下执行。锁定目录，在同一文件系统暂存并保留原文件用于回滚。
write_authorized_key() (
    local home=$1 uid=$2 gid=$3 key work last digest result=added file=authorized_keys
    umask 077
    IFS= read -r key || return 1
    [[ $EUID == "$uid" && $home == /* && ! -L $home ]] || return 1
    cd -P -- "$home" || return 1
    [[ $PWD == "${home%/}" && $(stat -c %u:%a .) =~ ^$uid:[0-7]?[0-7][0145][0145]$ ]] || return 1
    [[ ! -L .ssh ]] || return 1
    if [[ ! -e .ssh ]]; then
        mkdir -m 700 -- .ssh || return 1
    fi
    [[ -d .ssh && ! -L .ssh ]] && cd -P -- .ssh || return 1
    [[ $(stat -c %u .) == "$uid" ]] || return 1
    exec 9<. || return 1
    flock -xn 9 || return 1
    chown "$uid:$gid" . && chmod 700 . || return 1
    [[ $(stat -c %u:%g:%a .) == "$uid:$gid:700" ]] || return 1

    work=$(mktemp -d .keys.XXXXXXXX) || return 1
    trap 'rm -f -- "$work/new" "$work/old"; rmdir -- "$work"' EXIT
    [[ ! -L $file ]] || return 1
    if [[ -e $file ]]; then
        [[ -f $file && $(stat -c %u:%h "$file") == "$uid:1" ]] || return 1
        cat -- "$file" > "$work/new" || return 1
        if grep -Fx -f - -- "$work/new" <<<"$key" >/dev/null; then
            result=duplicate
        elif [[ $? != 1 ]]; then
            return 1
        fi
        if [[ $result == added && -s $work/new ]]; then
            last=$(tail -c 1 -- "$work/new") || return 1
            if [[ -n $last ]]; then
                printf '\n' >> "$work/new" || return 1
            fi
        fi
        ln -T -- "$file" "$work/old" || return 1
    fi
    if [[ $result == added ]]; then
        printf '%s\n' "$key" >> "$work/new" || return 1
    fi
    chown "$uid:$gid" "$work/new" && chmod 600 "$work/new" || return 1
    [[ $(stat -c %u:%g:%a:%h "$work/new") == "$uid:$gid:600:1" ]] || return 1
    grep -Fx -f - -- "$work/new" <<<"$key" >/dev/null || return 1
    digest=$(sha256sum < "$work/new") || return 1
    mv -fT -- "$work/new" "$file" || return 1
    if [[ -f $file && ! -L $file && ! -L $home/.ssh && $home/.ssh -ef . &&
          $(stat -c %u:%g:%a .) == "$uid:$gid:700" &&
          $(stat -c %u:%g:%a:%h "$file") == "$uid:$gid:600:1" ]] &&
       sha256sum -c --status <<<"${digest%% *}  $file" &&
       grep -Fx -f - -- "$file" <<<"$key" >/dev/null && ssh-keygen -lf "$file" >/dev/null 2>&1; then
        printf '%s\n' "$result"
        return 0
    fi
    if [[ -e $work/old ]]; then
        mv -fT -- "$work/old" "$file" || {
            trap - EXIT
            printf '恢复失败，请检查 %s/.ssh/%s/old。\n' "$home" "$work" >&2
        }
    else
        rm -f -- "$file"
    fi
    return 1
)

add_key() {
    local user home uid gid key entry result
    page "SSH 禁止密码登录 $G_ARROW 添加公钥"
    info " 在你自己的电脑上执行 ${CYAN}ssh-keygen -t ed25519$NC 生成密钥，"
    info " 然后把 .pub 文件里的那一行粘贴到这里。"
    printf '\n'
    user=$(ask_value "给哪个用户添加" "$(current_user)" '^[a-z_][a-z0-9_.-]*$' '用户名应以小写字母或下划线开头。') || { LT_LOG_RESULT=cancelled; return 2; }
    entry=$(getent passwd "$user") || { warn "无法读取用户信息。"; return 1; }
    IFS=: read -r _ _ uid gid _ home _ <<<"$entry"
    [[ $uid =~ ^[0-9]+$ && $gid =~ ^[0-9]+$ && $home == /* ]] || {
        warn "用户 $user 的属主、组或家目录无效。"; return 1;
    }

    read_tty " $YELLOW?$NC 公钥（以 ssh-ed25519、ssh-rsa 等开头）: " || { LT_LOG_RESULT=cancelled; return 1; }
    key=$READ_LINE
    printf '\n'
    if [[ $key == -----* ]]; then
        warn "这是私钥！私钥不要发给任何服务器，请粘贴 .pub 文件里的公钥。"
        return 1
    fi
    if [[ -z $key || $key == *$'\n'* ]] || ! ssh-keygen -lf - <<<"$key" >/dev/null 2>&1; then
        warn "这不是有效的公钥，没有添加。"
        return 1
    fi

    # 不让 root 在普通用户可替换的路径上打开文件或修改权限。公钥只通过标准输入传递。
    if ! result=$(setpriv --reuid="$uid" --regid="$gid" --clear-groups --no-new-privs \
        env -i PATH=/usr/bin:/bin /bin/bash -uo pipefail -c \
        "$(declare -f write_authorized_key)"$'\nwrite_authorized_key "$@"' bash "$home" "$uid" "$gid" <<<"$key"); then
        warn "写入或校验公钥失败，请检查家目录、文件类型、属主和权限。"
        return 1
    fi
    case $result in
        added) ok "已添加到 $home/.ssh/authorized_keys" ;;
        duplicate) LT_LOG_RESULT=skipped; info " 这把公钥已经在 $home/.ssh/authorized_keys 里了。" ;;
        *) warn "无法确认公钥写入结果。"; return 1 ;;
    esac
}

# -----------------------------------------------------------------------------
# 交互式菜单
# -----------------------------------------------------------------------------
interactive_apply() {
    local mode crumb="SSH 禁止密码登录 $G_ARROW 禁止密码"
    menu_reset
    MENU_HEADER=(" 禁用密码登录后，请保留当前连接并验证新登录方式。")
    menu_item 1 "root 仅限密钥" "on|推荐" "root 将无法用密码登录，请先验证密钥可用。设置为 prohibit-password。" "root 仅限密钥" "先验证 root 密钥"
    menu_item 2 "禁止 root 登录" "warn|需 sudo 用户" "root 将无法通过 SSH 登录。请先确保另有能用 sudo 的普通用户。设置为 no。" "禁止 root 登录" "须另有 sudo 用户"
    menu_item 3 "保留 root 设置" "info|全局禁密码" "保持原有的 PermitRootLogin 设置，仍会全局禁用密码登录。" "保留 root 设置" "仍会禁用密码登录"
    menu_blank
    menu_item 0 "返回"
    menu_run "$crumb" 0 1
    case $MENU_CHOICE in
        1) mode=prohibit-password ;;
        2) mode=no ;;
        3) mode=keep ;;
        *) return 2 ;;   # 返回上一层，不用停下来
    esac
    page "$crumb"
    if [[ $mode == no && $(current_user) == root ]]; then
        warn "你现在是用 root 登录的，完全禁止 root 后将不能再用 root 登录。"
        ask_yn "仍要继续吗？" n || return 0
    fi
    lt_run ssh.keyonly apply_keyonly "$mode"
}

menu() {
    local last=1
    while true; do
        menu_reset
        status_rows
        MENU_HEADER=("${STATUS_ROWS[@]}")
        if [[ -f $CONF ]]; then
            menu_item 1 "重新应用" "info|先查公钥" "密码登录将被禁用。重新检查公钥并写入配置，请保留当前连接。" "重新应用" "保留连接，先查公钥"
        else
            menu_item 1 "禁止密码登录" "info|仅限密钥" "仅允许密钥登录，应用前会检查公钥。请保留当前连接并另开窗口验证。" "禁止密码登录" "保留连接，验证密钥"
        fi
        menu_item 2 "添加公钥" "info|追加写入" "将公钥写入目标用户的 ~/.ssh/authorized_keys。" "添加公钥" "写入用户公钥文件"
        if [[ -f $CONF ]]; then
            menu_item 3 "恢复登录方式" "info|移除配置" "可能重新允许密码登录。删除本脚本的配置，恢复原来的登录方式。" "恢复登录方式" "可能恢复密码登录"
        else
            menu_item 3 "恢复登录方式" "off|未应用" "未找到本脚本的配置，无需恢复。" "恢复登录方式" "无配置可移除"
        fi
        menu_blank
        menu_item 0 "$BACK_LABEL"
        menu_run "SSH 登录方式" 0 "$last"
        last=$MENU_CHOICE
        case $MENU_CHOICE in
            1) interactive_apply; [[ $? == 2 ]] && continue ;;
            2) lt_run ssh.add-key add_key ;;
            3)
                page "SSH 登录方式 $G_ARROW 恢复"
                ask_yn "删除本脚本的配置，恢复原来的登录方式吗？" n && { printf '\n'; lt_run ssh.restore restore_login; } ;;
            *) clear_screen; return 0 ;;
        esac
        pause
    done
}

main() {
    local action=''
    (( $# <= 1 )) || die "不接受附加参数，请使用 --help 查看用法。"
    case ${1:-} in
        --status)  action=status ;;
        --restore) action=restore ;;
        -h|--help) usage; exit 0 ;;
        '') (( $# == 0 )) || die "参数不能为空。" ;;
        *) usage >&2; die "未知参数：$1" ;;
    esac
    [[ $EUID -eq 0 ]] || die "请使用 root 权限运行：sudo bash $0"
    [[ -x $SSHD ]] || die "没有找到 sshd，请先安装 openssh-server。"

    case $action in
        status)  show_status ;;
        restore) lt_run ssh.restore restore_login ;;
        '')
            (( HAVE_TTY )) || die "需要交互式终端。"
            menu ;;
    esac
}

trap 'lt_log_finish "$?"' EXIT
main "$@"
