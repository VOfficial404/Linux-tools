#!/usr/bin/env bash
exit 2 # @template
#
# 修改主机名（Debian 12 / 13）
#
# 用法：
#   sudo bash hostname.sh            交互式输入新主机名
#   sudo bash hostname.sh <新主机名>  直接修改，如 web01 或 web01.example.com
#
# 除了 hostnamectl set-hostname，还会：
#   * 同步 /etc/hosts 里的 127.0.1.1 一行（Debian 的约定）。不改的话 sudo 每次都会提示
#     "unable to resolve host <新主机名>"
#   * 云服务器上 cloud-init 默认会在重启时把主机名改回去，检测到时询问是否让它保留新主机名
#   * 没有 systemd 的环境（部分容器）里改用 /etc/hostname + hostname 命令

set -uo pipefail

HOSTS="/etc/hosts"
CLOUD_CFG_DIR="/etc/cloud/cloud.cfg.d"
CLOUD_KEEP="$CLOUD_CFG_DIR/99-linux-tools-hostname.cfg"

# @include lib/ui.sh
# @include lib/input.sh
# @include lib/log.sh

# Linux 内核主机名最多 64 字节；分段读取前先检查整个参数，避免漏掉换行后的内容。
valid_hostname() {
    local LC_ALL=C h=$1 label labels=()
    [[ ${#h} -le 64 && $h =~ ^[a-z0-9.-]+$ && $h != *. && $h != .* ]] || return 1
    IFS='.' read -ra labels <<<"$h"
    for label in "${labels[@]}"; do
        [[ $label =~ ^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$ ]] || return 1
    done
}

current_hostname() { hostnamectl --static 2>/dev/null || cat /etc/hostname 2>/dev/null || hostname; }

set_hostname() {
    local new=$1
    if command -v hostnamectl >/dev/null 2>&1 && hostnamectl set-hostname "$new" 2>/dev/null; then
        return 0
    fi
    # 没有 systemd（或 hostnamectl 不可用）时的做法
    printf '%s\n' "$new" > /etc/hostname && hostname "$new"
}

# 把 /etc/hosts 的 127.0.1.1 一行改成新主机名，没有就加一行
update_hosts() {
    local new=$1 old=$2 short=${1%%.*} entry tmp b
    if [[ -L $HOSTS || ! -f $HOSTS ]]; then
        warn "拒绝更新 $HOSTS：文件不存在、不是普通文件或是符号链接。"
        return 1
    fi
    if [[ $new == *.* ]]; then entry="127.0.1.1	$new $short"; else entry="127.0.1.1	$new"; fi

    # 同名重试时忽略空白、额外别名和注释，映射已正确就不备份或重写。
    if awk -v name="$new" -v short="$short" '
        $1 == "127.0.1.1" {
            sub(/#.*/, "")
            for (i = 2; i <= NF; i++) if ($i == short) found = 1
            matched = ($2 == name && found)
            exit
        }
        END { exit !matched }
    ' "$HOSTS"; then
        info "   $HOSTS 已包含目标映射，保留原文件。"
        return 0
    fi

    b=$(mktemp -- "$HOSTS.bak.XXXXXXXX") || return 1
    if ! cp -a -- "$HOSTS" "$b"; then
        rm -f -- "$b"
        warn "备份 $HOSTS 失败。"
        return 1
    fi
    tmp=$(mktemp -- "$HOSTS.tmp.XXXXXXXX") || return 1
    # 从备份生成新内容。awk 的 print 会补齐末行换行，pipefail 捕获读取失败。
    if ! cat -- "$b" | awk -v e="$entry" -v name="$new" -v short="$short" '
        $1 == "127.0.1.1" && !done {
            pos = index($0, "#")
            if (pos) { comment = substr($0, pos); $0 = substr($0, 1, pos - 1) }
            split($2, prior, /[.]/)
            for (i = 3; i <= NF; i++) {
                if ($i != name && $i != short && $i != prior[1]) e = e " " $i
            }
            print e (pos ? " " comment : "")
            done = 1; next
        }
        { print }
        END { if (!done) print e }
    ' > "$tmp" ||
       ! chown --reference="$b" -- "$tmp" ||
       ! chmod --reference="$b" -- "$tmp" ||
       [[ -L $HOSTS ]] || ! mv -fT -- "$tmp" "$HOSTS"; then
        # 容器中的 hosts 可能是挂载点，不能原子替换时也不能直接覆盖。
        rm -f -- "$tmp"
        warn "更新 $HOSTS 失败，原文件备份在 $b。"
        return 1
    fi
    ok "已更新 $HOSTS：$entry"
    info "   ${DIM}原文件备份在 $b$NC"

    # 其他行里还出现旧主机名时只提醒，不擅自修改
    if [[ -n $old && $old != "$new" ]] &&
       grep -vE '^[[:space:]]*(#|127\.0\.1\.1[[:space:]])' "$HOSTS" | grep -qwF -- "$old"; then
        warn "$HOSTS 的其他行里还有旧主机名 $old，请自行检查："
        grep -nwF -- "$old" "$HOSTS" | grep -v '127\.0\.1\.1' | sed 's/^/     /' >&2
    fi
}

# cloud-init 的 preserve_hostname 默认是 false，重启时会把主机名改回服务商设置的值
keep_with_cloud_init() {
    local tmp
    [[ -d /etc/cloud ]] || return 0
    command -v cloud-init >/dev/null 2>&1 || return 0
    if [[ -L $CLOUD_CFG_DIR || -L $CLOUD_KEEP ]]; then
        warn "拒绝通过符号链接写入 $CLOUD_KEEP。"
        return 1
    fi
    if grep -rqsE '^[[:space:]]*preserve_hostname:[[:space:]]*true' /etc/cloud/cloud.cfg "$CLOUD_CFG_DIR"; then
        return 0
    fi
    if [[ -e $CLOUD_KEEP ]]; then
        warn "$CLOUD_KEEP 已存在，保留原配置，请手动检查 preserve_hostname。"
        return 0
    fi
    warn "检测到 cloud-init，它默认会在重启时把主机名改回服务商面板里的名字。"
    if ask_yn "让 cloud-init 保留新主机名吗？（写入 $CLOUD_KEEP）" y; then
        mkdir -p -- "$CLOUD_CFG_DIR" || return 1
        tmp=$(mktemp -- "$CLOUD_KEEP.tmp.XXXXXXXX") || return 1
        # 只在目标仍不存在时发布完整文件，避免覆盖同时创建的手工配置。
        if ! printf '# 由 Linux-tools hostname.sh 生成：重启时不要改回主机名\npreserve_hostname: true\n' > "$tmp" ||
           ! ln -T -- "$tmp" "$CLOUD_KEEP"; then
            rm -f -- "$tmp"
            return 1
        fi
        rm -f -- "$tmp" || return 1
        ok "已写入 $CLOUD_KEEP"
    else
        info " 没有修改 cloud-init，重启后主机名可能会被改回去。"
    fi
}

main() {
    local old new input
    (( $# <= 1 )) || die "不接受附加参数，请使用 --help 查看用法。"
    case ${1:-} in
        -h|--help) info "用法: sudo bash ${0##*/} [新主机名]"; exit 0 ;;
        *) (( $# == 0 )) || valid_hostname "${1,,}" || die "主机名不合法。" ;;
    esac
    [[ $EUID -eq 0 ]] || die "请使用 root 权限运行：sudo bash $0"

    old=$(current_hostname)
    page "修改主机名"
    kv 当前主机名 "$BOLD$old$NC" 10; info "$KV"

    input=${1:-}
    if [[ -z $input ]]; then
        (( HAVE_TTY )) || die "需要交互式终端，或者直接把新主机名写在参数里。"
        info "   ${DIM}只能用字母、数字、- 和 .，例如 web01 或 web01.example.com$NC"
        printf '\n'
        read_tty " $YELLOW?$NC 新主机名 ${DIM}（直接回车取消）$NC: " || READ_LINE=''
        input=$READ_LINE
        [[ -n $input ]] || { info " 已取消，没有做任何修改。"; exit 0; }
    fi

    new=${input,,}
    [[ $new != "$input" ]] && info "   ${DIM}主机名不区分大小写，统一用小写：$new$NC"
    valid_hostname "$new" || die "主机名不合法：$input（总长最多 64 字节，每段 1-63 个字母、数字或 -，不能以 - 开头或结尾）"
    local status="主机名已改为 $new" prompt="把主机名从 $old 改成 $BOLD$new$NC 吗？"
    if [[ $new == "$old" ]]; then
        status="主机名已经是 $new"
        prompt="主机名相同，继续检查并同步 hosts 和 cloud-init 吗？"
    fi
    if [[ -z ${1:-} ]] && ! ask_yn "$prompt" y; then
        info " 已取消，没有做任何修改。"
        exit 0
    fi

    lt_log_begin hostname.sync
    if [[ $new != "$old" ]]; then
        set_hostname "$new" || die "修改主机名失败。"
    fi
    ok "$status"
    update_hosts "$new" "$old" || die "$status，但更新 $HOSTS 失败。请手动检查 127.0.1.1 的映射。"
    keep_with_cloud_init || die "$status，但配置 cloud-init 失败，重启后主机名可能会被改回去。"
    [[ $new != "$old" ]] || return 0
    info "   ${DIM}当前 shell 的提示符要重新登录后才会显示新主机名。$NC"
}

trap 'lt_log_finish "$?"' EXIT
main "$@"
