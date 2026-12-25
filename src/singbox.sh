#!/usr/bin/env bash
exit 2 # @template
#
# sing-box 安装与 AnyTLS / AnyReality 节点配置（Debian 12 / 13）
#
# 在 fixed_script.sh（Manus AI 生成的 AnyTLS/AnyReality 配置脚本）的基础上优化，
# 同时保留原 singbox.sh 的功能：从 sing-box 官方 apt 源安装 / 升级程序。
#
# 用法：
#   sudo bash singbox.sh             交互式菜单
#   sudo bash singbox.sh --install   只安装 / 升级 sing-box 程序
#   sudo bash singbox.sh --link      显示节点链接
#
# 与 fixed_script.sh 的不同：
#   * 从官方 apt 源安装稳定版并校验签名密钥；原脚本用 curl | sh 安装测试版（--beta）
#   * 选错配置模式时直接返回；原脚本会写出一个没有任何入站的配置并重启服务
#   * 暂存并检查配置和证书，备份后再替换；重启验证失败时回滚文件并尝试恢复服务
#   * 端口检查改用系统自带的 ss，不再安装 net-tools；重新配置时 sing-box 自己占着的端口不算冲突
#   * 取公网 IP 的函数不再叫 ip（原脚本把系统的 ip 命令覆盖了），并有多个备用地址；
#     IPv6 地址在链接里加方括号，密码做 URL 编码
#   * 配置、私钥、节点信息（含密码）只有 root 和 sing-box 服务用户能读
#   * 卸载用 apt 删除软件包，删除配置和软件源前分别确认
#   * 所有提问从 /dev/tty 读，用 bash <(curl ...) 或从主菜单调用时都能正常交互

set -uo pipefail
export DEBIAN_FRONTEND=noninteractive

SB_DIR="/etc/sing-box"
CONFIG_FILE="$SB_DIR/config.json"
TLS_DIR="$SB_DIR/anytls/tls"
INFO_FILE="/root/.sb_info.json"
SERVICE="sing-box"

KEYRING="/etc/apt/keyrings/sagernet.asc"
SOURCE_LIST="/etc/apt/sources.list.d/sagernet.list"
GPG_KEY_URL="https://sing-box.app/gpg.key"

DEFAULT_SNI="genshin.hoyoverse.com"
MIN_VERSION="1.12.0"   # AnyTLS 入站从 1.12.0 开始支持

# @include lib/ui.sh
# @include lib/input.sh
# @include lib/log.sh

# @include lib/menu.sh

usage() {
    cat <<EOF
用法: sudo bash ${0##*/} [选项]

  （不带参数）   打开交互式菜单
  --install      只安装 / 升级 sing-box 程序（官方 apt 源）
  --link         显示节点链接
  -h, --help     显示本帮助
EOF
}

# -----------------------------------------------------------------------------
# 工具函数
# -----------------------------------------------------------------------------
# 新装的 VPS 上 unattended-upgrades 经常持有 dpkg 锁，最多等 120 秒
apt_get() { apt-get -o DPkg::Lock::Timeout=120 "$@"; }

sb_installed() { command -v sing-box >/dev/null 2>&1; }
sb_version()   { sing-box version 2>/dev/null | awk 'NR == 1 { print $NF }'; }

# 端口被其他程序占用时返回 0；sing-box 自己占着的不算，重新配置后会重启它
port_busy() {
    local out
    out=$(ss -Htulnp "sport = :$1" 2>/dev/null) || return 1
    [[ -n $out ]] && grep -qv '"sing-box"' <<<"$out"
}

# 公网 IP，IPv6 带方括号；多个地址依次尝试
SERVER_HOST=''
public_host() {
    [[ -n $SERVER_HOST ]] && { printf '%s' "$SERVER_HOST"; return; }
    local u a
    for u in https://api.ipify.org https://ifconfig.me https://ipv4.icanhazip.com; do
        a=$(curl -fs4 --max-time 5 "$u" 2>/dev/null | tr -d '[:space:]')
        [[ $a =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]] && { SERVER_HOST=$a; printf '%s' "$a"; return; }
    done
    for u in https://api64.ipify.org https://ifconfig.me https://ipv6.icanhazip.com; do
        a=$(curl -fs6 --max-time 5 "$u" 2>/dev/null | tr -d '[:space:]')
        [[ $a =~ ^[0-9A-Fa-f:]+$ && $a == *:* ]] && { SERVER_HOST="[$a]"; printf '%s' "$SERVER_HOST"; return; }
    done
    return 1
}

# 含私钥和密码的文件：只给 root 和 sing-box 服务用户读
protect() {
    local user group
    user=$(systemctl show -p User --value "$SERVICE" 2>/dev/null) || return 1
    if [[ -n $user && $user != root ]]; then
        group=$(id -gn "$user") || return 1
        chown root:"$group" "$@" && chmod 640 "$@"
    else
        chown root:root "$@" && chmod 600 "$@"
    fi
}

# -----------------------------------------------------------------------------
# 安装 sing-box（官方 apt 源）
# -----------------------------------------------------------------------------
install_singbox() {
    local missing=() tmp
    command -v curl    >/dev/null 2>&1 || missing+=(curl)
    command -v gpg     >/dev/null 2>&1 || missing+=(gpg)
    command -v jq      >/dev/null 2>&1 || missing+=(jq)
    command -v openssl >/dev/null 2>&1 || missing+=(openssl)
    if (( ${#missing[@]} )); then
        step "安装依赖：${missing[*]} ..."
        { apt_get -o APT::Update::Error-Mode=any update -qq && apt_get install -y -qq "${missing[@]}"; } || { warn "依赖安装失败"; return 1; }
    fi

    step "配置 sing-box 官方软件源..."
    install -d -m 755 /etc/apt/keyrings || return 1
    tmp=$(mktemp "$KEYRING.XXXXXXXX") || return 1
    if ! curl -fsSL "$GPG_KEY_URL" -o "$tmp" || ! gpg --show-keys "$tmp" >/dev/null 2>&1; then
        rm -f -- "$tmp"
        warn "下载或校验签名密钥失败：$GPG_KEY_URL"
        return 1
    fi
    if ! chmod 644 "$tmp" || ! mv -fT -- "$tmp" "$KEYRING"; then
        rm -f -- "$tmp"
        warn "安装签名密钥失败：$KEYRING"
        return 1
    fi
    tmp=$(mktemp "$SOURCE_LIST.XXXXXXXX") || return 1
    if ! printf 'deb [arch=%s signed-by=%s] https://deb.sagernet.org/ * *\n' \
        "$(dpkg --print-architecture)" "$KEYRING" > "$tmp" ||
       ! chmod 644 "$tmp" || ! mv -fT -- "$tmp" "$SOURCE_LIST"; then
        rm -f -- "$tmp"
        warn "写入软件源失败：$SOURCE_LIST"
        return 1
    fi

    step "安装 sing-box..."
    apt_get -o APT::Update::Error-Mode=any update -qq || { warn "apt update 失败，请检查网络和 $SOURCE_LIST"; return 1; }
    apt_get install -y sing-box || { warn "sing-box 安装失败"; return 1; }
    hash -r
    sb_installed || { warn "安装后找不到 sing-box 命令"; return 1; }
    ok "sing-box $(sb_version) 已安装"
}

# -----------------------------------------------------------------------------
# 配置节点
# -----------------------------------------------------------------------------
# ask_port <名称> <默认端口> [不能相同的端口]
ask_port() {
    local label=$1 def=$2 other=${3:-} p
    while true; do
        p=$(ask_value "$label 端口" "$def" '^[0-9]{1,5}$') || return 2
        p=$((10#$p))
        if (( p < 1 || p > 65535 )); then warn "端口必须在 1-65535 之间"; continue; fi
        if [[ $p == "$other" ]]; then warn "两个协议不能用同一个端口"; continue; fi
        if port_busy "$p"; then
            warn "端口 $p 已被其他程序占用："
            ss -Htulnp "sport = :$p" >&2
            continue
        fi
        printf '%s' "$p"
        return
    done
}

ask_password() {
    local pw
    pw=$(ask_value "$1 密码（不回显，回车随机生成）" "" '^[^[:space:]]{0,128}$' '最多 128 个字符，不能包含空白。' hidden) || return 2
    [[ -n $pw ]] || pw=$(openssl rand -hex 16) || return 1
    printf '%s' "$pw"
}

gen_cert() {
    local dir=$2
    openssl req -x509 -nodes -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 \
        -keyout "$dir/server.key" -out "$dir/server.crt" \
        -subj "/CN=$1" -addext "subjectAltName=DNS:$1" -days 3650 >/dev/null 2>&1 || return 1
    protect "$dir/server.key" && chmod 644 "$dir/server.crt"
}

# 防火墙：ufw 开着时询问是否放行（AnyTLS 只用 TCP）
open_firewall() {
    local p
    command -v ufw >/dev/null 2>&1 || return 0
    ufw status 2>/dev/null | grep -q '^Status: active' || return 0
    if ask_yn "检测到 ufw 防火墙已开启，放行端口 $* (TCP) 吗？" y; then
        for p in "$@"; do ufw allow "$p/tcp" >/dev/null && info "   已放行 $p/tcp"; done
    fi
}

# 在目标目录内原子替换，节点信息与配置可能分属不同文件系统。
replace_file() {
    local tmp
    tmp=$(mktemp "$2.XXXXXXXX") || return 1
    if ! cp -aT -- "$1" "$tmp" || ! mv -fT -- "$tmp" "$2"; then
        rm -f -- "$tmp"
        return 1
    fi
}

backup_file() {
    local src=$1 dest=$2
    [[ -f $src && ! -L $src ]] && cp -aT -- "$src" "$dest"
}

# 仅由 apply_config 的 EXIT trap 调用，使用其局部变量。备份始终保留。
finish_config() {
    local i failed=0 restored_state
    trap '' HUP INT TERM
    if (( ! committed && touched )); then
        for (( i=touched-1; i>=0; i-- )); do
            if (( existed[i] )); then
                [[ -f $backup/${names[i]} ]] && replace_file "$backup/${names[i]}" "${targets[i]}" || failed=1
            else
                rm -f -- "${targets[i]}" || failed=1
            fi
        done
        if (( failed )); then
            warn "文件回滚不完整，请立即检查 $backup 和服务状态。"
        fi
        if (( enabling )); then
            systemctl disable "$SERVICE" || warn "无法恢复原来的开机启动设置"
        fi
        if (( restarting )); then
            if [[ $active == active ]]; then
                if (( failed )) || ! systemctl restart "$SERVICE" || ! sleep 1 ||
                   ! systemctl is-active --quiet "$SERVICE"; then
                    warn "无法确认旧服务已恢复，请检查 $backup 和服务日志。"
                fi
            elif ! systemctl stop "$SERVICE" ||
                 ! restored_state=$(systemctl show -p ActiveState --value "$SERVICE") ||
                 [[ $restored_state != inactive ]]; then
                warn "无法确认服务已恢复停止状态，请手动检查。"
            fi
        fi
    fi
    rm -rf -- "$stage" || warn "清理暂存目录失败，请检查 $stage"
}

apply_config() (
    local ib=$1 ci=$2 sni=$3 stage backup active enabled file i
    local committed=0 touched=0 enabling=0 restarting=0
    local existed=() names=(config.json info) targets=("$CONFIG_FILE" "$INFO_FILE")
    [[ ! -L $SB_DIR ]] || return 1
    [[ -d $SB_DIR ]] || mkdir -m 755 -- "$SB_DIR" || return 1
    if [[ -n $sni ]]; then
        [[ ! -L ${TLS_DIR%/*} && ! -L $TLS_DIR ]] || return 1
        names+=(server.key server.crt)
        targets+=("$TLS_DIR/server.key" "$TLS_DIR/server.crt")
    fi
    stage=$(mktemp -d "$SB_DIR/.stage.XXXXXXXX") || return 1
    trap finish_config EXIT
    trap 'exit 1' HUP INT TERM
    mkdir "$stage/check" || return 1
    if [[ -n $sni ]]; then
        gen_cert "$sni" "$stage" || { warn "生成证书失败"; return 1; }
    fi
    printf '%s\n' "$ci" > "$stage/info" && chmod 600 "$stage/info" || return 1
    jq -n --argjson ib "$ib" '{log: {level: "info", timestamp: true}, inbounds: $ib}' > "$stage/config.json" || return 1
    protect "$stage/config.json" || return 1
    # 官方服务合并同目录的 JSON。检查副本引用新证书，正式配置仍使用固定路径。
    shopt -s nullglob dotglob
    for file in "$SB_DIR"/*.json; do
        [[ $file == "$CONFIG_FILE" ]] && continue
        [[ -f $file ]] && cp -L -- "$file" "$stage/check/" || return 1
    done
    jq --arg dir "$stage" '(.inbounds[] | select(.tag == "anytls-in") | .tls) |=
        (.certificate_path = ($dir + "/server.crt") | .key_path = ($dir + "/server.key"))' \
        "$stage/config.json" > "$stage/check/config.json" || return 1
    sing-box check -C "$stage/check" >/dev/null 2>&1 || { warn "暂存配置检查失败"; return 1; }

    active=$(systemctl show -p ActiveState --value "$SERVICE") || return 1
    enabled=$(systemctl show -p UnitFileState --value "$SERVICE") || return 1
    [[ $active == active || $active == inactive || $active == failed ]] || return 1
    [[ $enabled == enabled || $enabled == disabled ]] || return 1
    backup=$(mktemp -d "$CONFIG_FILE.bak.XXXXXXXX") || return 1
    for i in "${!targets[@]}"; do
        [[ ! -L ${targets[i]} ]] || { warn "拒绝替换符号链接"; return 1; }
        existed[i]=0
        [[ -e ${targets[i]} ]] || continue
        existed[i]=1
        backup_file "${targets[i]}" "$backup/${names[i]}" || { warn "备份失败，未替换配置"; return 1; }
    done
    info " 旧文件备份目录：$backup"
    if [[ -n $sni ]]; then
        mkdir -p -- "$TLS_DIR" || return 1
    fi
    for i in "${!targets[@]}"; do
        touched=$((i+1))
        replace_file "$stage/${names[i]}" "${targets[i]}" || return 1
    done
    sing-box check -C "$SB_DIR" >/dev/null 2>&1 || return 1
    if [[ $enabled == disabled ]]; then
        enabling=1
        systemctl enable "$SERVICE" || return 1
    fi
    restarting=1
    systemctl restart "$SERVICE" && sleep 1 && systemctl is-active --quiet "$SERVICE" || return 1
    committed=1
)

configure() {
    local mode rp='' rpw rsni kp priv pub sid ap='' apw asni=''
    local ib='[]' ci='{}' c

    if ! sb_installed; then
        lt_run singbox.install install_singbox || return 1
    fi
    if ! dpkg --compare-versions "$(sb_version)" ge "$MIN_VERSION" 2>/dev/null; then
        warn "当前 sing-box 版本 $(sb_version) 不支持 AnyTLS（需要 $MIN_VERSION 以上），请先用菜单升级。"
        return 1
    fi
    for c in jq openssl; do
        command -v "$c" >/dev/null 2>&1 || { warn "缺少 $c，请先用菜单「安装 / 升级 sing-box」"; return 1; }
    done

    menu_reset
    MENU_HEADER=(" 重新配置会覆盖现有节点，原配置会先备份。")
    menu_item 1 "仅 AnyReality" "on|推荐" "借用目标网站的证书，无需自备域名。" "仅 AnyReality" "无需自备域名"
    menu_item 2 "仅 AnyTLS" "info|自签证书" "客户端需跳过证书验证，节点使用自签证书。" "仅 AnyTLS" "需跳过证书验证"
    menu_item 3 "双协议" "info|两个端口" "AnyTLS 需跳过证书验证。AnyReality 和 AnyTLS 各用一个端口。" "双协议" "AnyTLS 跳过证书验证"
    menu_blank
    menu_item 0 "返回"
    menu_run "sing-box $G_ARROW 配置节点" 0 1
    mode=$MENU_CHOICE
    [[ $mode == 0 ]] && return 2
    page "sing-box $G_ARROW 配置节点"

    if [[ $mode == 1 || $mode == 3 ]]; then
        section AnyReality
        rp=$(ask_port AnyReality 1443) || return $?
        rpw=$(ask_password AnyReality) || return $?
        rsni=$(ask_value "Reality 目标网站（需支持 TLS 1.3）" "$DEFAULT_SNI" '^[A-Za-z0-9.-]+$') || return 2
        kp=$(sing-box generate reality-keypair 2>/dev/null) || return 1
        priv=$(awk '/^PrivateKey/ { print $2 }' <<<"$kp")
        pub=$(awk '/^PublicKey/ { print $2 }' <<<"$kp")
        [[ -n $priv && -n $pub ]] || { warn "生成 Reality 密钥失败"; return 1; }
        sid=$(openssl rand -hex 8) || return 1

        ib=$(jq --arg p "$rp" --arg w "$rpw" --arg s "$rsni" --arg k "$priv" --arg id "$sid" '. + [{
            type: "anytls",
            tag: "anyreality-in",
            listen: "::",
            listen_port: ($p | tonumber),
            users: [{name: "user", password: $w}],
            padding_scheme: ["stop=8","0=30-30","1=100-400","2=400-500,c,500-1000,c,500-1000,c,500-1000,c,500-1000","3=9-9,500-1000","4=500-1000","5=500-1000","6=500-1000","7=500-1000"],
            tls: {
                enabled: true,
                server_name: $s,
                reality: {
                    enabled: true,
                    handshake: {server: $s, server_port: 443},
                    private_key: $k,
                    short_id: [$id]
                }
            }
        }]' <<<"$ib") || return 1
        ci=$(jq --arg p "$rp" --arg w "$rpw" --arg s "$rsni" --arg pk "$pub" --arg id "$sid" \
            '. + {reality: {port: $p, pwd: $w, sni: $s, pk: $pk, id: $id}}' <<<"$ci") || return 1
    fi

    if [[ $mode == 2 || $mode == 3 ]]; then
        section AnyTLS
        ap=$(ask_port AnyTLS 2026 "$rp") || return $?
        apw=$(ask_password AnyTLS) || return $?
        asni=$(ask_value "证书域名（自签证书，随便填）" "$DEFAULT_SNI" '^[A-Za-z0-9.-]+$') || return 2

        ib=$(jq --arg p "$ap" --arg w "$apw" --arg cert "$TLS_DIR/server.crt" --arg key "$TLS_DIR/server.key" '. + [{
            type: "anytls",
            tag: "anytls-in",
            listen: "::",
            listen_port: ($p | tonumber),
            users: [{password: $w}],
            padding_scheme: ["stop=6","0=23-23","1=50-200","2=330-400,c,500-600,c,700-750,c,780-790,c,800-1200","3=1-1,2800-998","4=670-1800","5=340-600"],
            tls: {
                enabled: true,
                certificate_path: $cert,
                key_path: $key
            }
        }]' <<<"$ib") || return 1
        ci=$(jq --arg p "$ap" --arg w "$apw" --arg s "$asni" \
            '. + {anytls: {port: $p, pwd: $w, sni: $s}}' <<<"$ci") || return 1
    fi

    step "暂存并检查配置..."
    lt_run singbox.configure apply_config "$ib" "$ci" "$asni" || { warn "更新失败，请检查配置和服务状态。"; return 1; }
    ok "sing-box 已按新配置启动"
    open_firewall $rp $ap      # 故意不加引号：没配置的协议端口为空，不传
    show_links
}

# -----------------------------------------------------------------------------
# 节点链接
# -----------------------------------------------------------------------------
show_links() {
    local host name p w s k d
    [[ -f $INFO_FILE ]] || { warn "还没有配置过节点（找不到 $INFO_FILE）"; return 1; }
    command -v jq >/dev/null 2>&1 || { warn "缺少 jq，请先用菜单「安装 / 升级 sing-box」"; return 1; }
    host=$(public_host) || { warn "获取公网 IP 失败，链接里用 <服务器IP> 代替"; host='<服务器IP>'; }
    name=${host//[\[\]]/}

    # 链接单独占一行、不加缩进和颜色，方便整行复制
    if jq -e .reality "$INFO_FILE" >/dev/null 2>&1; then
        read -r p w s k d < <(jq -r '.reality | [.port, (.pwd | @uri), .sni, .pk, .id] | @tsv' "$INFO_FILE")
        section "AnyReality $G_DOT 端口 $p"
        printf 'anytls://%s@%s:%s/?sni=%s&fp=chrome&pbk=%s&sid=%s#AnyReality_%s\n' "$w" "$host" "$p" "$s" "$k" "$d" "$name"
    fi
    if jq -e .anytls "$INFO_FILE" >/dev/null 2>&1; then
        read -r p w s < <(jq -r '.anytls | [.port, (.pwd | @uri), .sni] | @tsv' "$INFO_FILE")
        section "AnyTLS $G_DOT 端口 $p"
        printf 'anytls://%s@%s:%s/?sni=%s&insecure=1#AnyTLS_%s\n' "$w" "$host" "$p" "$s" "$name"
    fi
    printf '\n %s把整行链接导入支持 AnyTLS 的客户端（sing-box 1.12+、mihomo 等）。%s\n' "$DIM" "$NC"
}

# -----------------------------------------------------------------------------
# 服务管理 / 卸载
# -----------------------------------------------------------------------------
# 返回 2 表示选了「返回」，不用停下来
manage_service() {
    local crumb="sing-box $G_ARROW 服务" def=1
    menu_reset
    status_header
    if systemctl is-active --quiet "$SERVICE" 2>/dev/null; then
        def=3
        menu_item 1 "启动服务" "off|运行中" "服务已在运行，选择后会启用开机自启。" "启动服务" "启用开机自启"
        menu_item 2 "停止服务" "warn|会断开" "现有节点连接会断开，开机自启设置不变。" "停止服务" "节点连接会断开"
    else
        menu_item 1 "启动服务" "info|开机自启" "立即启动 sing-box，并设为开机自启。" "启动服务" "启动并设为自启"
        menu_item 2 "停止服务" "off|未运行" "服务当前未运行，无需停止。" "停止服务" "当前无需停止"
    fi
    menu_item 3 "重启服务" "info|短暂中断" "连接可能短暂中断，服务将重新加载配置。" "重启服务" "会断开并重载配置"
    menu_blank
    menu_item 0 "返回"
    menu_run "$crumb" 0 "$def"
    case $MENU_CHOICE in
        1) page "$crumb"; lt_run singbox.start systemctl enable --now "$SERVICE" && ok "已启动" ;;
        2) page "$crumb"; lt_run singbox.stop systemctl stop "$SERVICE" && ok "已停止" ;;
        3) page "$crumb"; lt_run singbox.restart systemctl restart "$SERVICE" && ok "已重启" ;;
        *) return 2 ;;
    esac
}

show_logs() {
    section "服务状态"
    systemctl status "$SERVICE" --no-pager 2>&1 | head -n 12
    section "最近 50 行日志"
    journalctl -u "$SERVICE" -n 50 --no-pager
}

# @include lib/service.sh

uninstall() {
    local installed=() units=() leftovers=0
    local candidates=(sing-box sing-box-beta)
    removal_packages "${candidates[@]}" || { warn "查询软件包状态失败"; return 1; }
    removal_units "$SERVICE" || return 1
    if (( ! ${#installed[@]} )); then
        check_leftovers sing-box || return 1
        ask_yn "未检测到 sing-box 软件包，逐项检查上次保留的文件吗？" n || { LT_LOG_RESULT=cancelled; return 0; }
        leftovers=1
    else
        ask_yn "卸载 sing-box 吗？" n || { LT_LOG_RESULT=cancelled; return 0; }
        stop_and_remove "${candidates[@]}" || return 1
    fi
    local cleaned=0
    if ask_yn "同时删除配置、证书和节点信息（$SB_DIR、$INFO_FILE）吗？" n; then
        rm -rf -- "$SB_DIR" || return 1
        rm -f -- "$INFO_FILE" || return 1
        cleaned=1
    fi
    if ask_yn "同时删除 sing-box 的 apt 软件源吗？" n; then
        rm -f -- "$SOURCE_LIST" "$KEYRING" || return 1
        cleaned=1
    fi
    if (( leftovers && ! cleaned )); then LT_LOG_RESULT=cancelled; info " 已保留全部残留文件。"
    elif (( leftovers )); then ok "残留检查完成"; else ok "卸载完成"; fi
}

# -----------------------------------------------------------------------------
# 菜单
# -----------------------------------------------------------------------------
# 已配置的节点，如「AnyReality 端口 1443，AnyTLS 端口 2026」，没有时为空
node_summary() {
    [[ -f $INFO_FILE ]] && command -v jq >/dev/null 2>&1 || return 0
    jq -r '[(if .reality then "AnyReality 端口 \(.reality.port)" else empty end),
            (if .anytls then "AnyTLS 端口 \(.anytls.port)" else empty end)] | join("，")' "$INFO_FILE" 2>/dev/null
}

# status_header：程序和节点状态放进 MENU_HEADER
status_header() {
    local v nodes
    if sb_installed; then
        v=$(sb_version)
        if systemctl is-active --quiet "$SERVICE" 2>/dev/null; then badge "on|$v 运行中"; else badge "warn|$v 未运行"; fi
    else
        badge "off|未安装"
    fi
    kv sing-box "$BADGE"; MENU_HEADER+=("$KV")
    nodes=$(node_summary)
    if [[ -n $nodes ]]; then badge "on|$nodes"; else badge "off|未配置"; fi
    kv 节点 "$BADGE"; MENU_HEADER+=("$KV")
}

menu() {
    local last=1 installed=0 nodes
    while true; do
        menu_reset
        status_header
        sb_installed && installed=1 || installed=0
        nodes=$(node_summary)
        menu_group "节点"
        if [[ -n $nodes ]]; then
            menu_item 1 "重新配置节点" "info|会覆盖" "会覆盖现有节点，原配置会先备份。可选 AnyReality 或 AnyTLS。" "重新配置节点" "先备份再覆盖节点"
            menu_item 2 "显示节点链接" "info|含密码" "链接含密码，请妥善保管。复制整行导入客户端。" "显示节点链接" "含密码，请勿外泄"
        else
            menu_item 1 "安装并配置节点" "info|选择协议" "未安装时先安装 sing-box，再配置 AnyReality 或 AnyTLS。" "安装并配置节点" "先安装再选择协议"
            menu_item 2 "显示节点链接" "off|未配置" "请先配置节点，再查看客户端导入链接。" "显示节点链接" "请先配置节点"
        fi
        menu_group "服务"
        if (( installed )); then
            menu_item 3 "服务管理" "" "启动、停止或重启 sing-box。停止或重启会中断连接。" "服务管理" "停止或重启会断线"
            menu_item 4 "状态和日志" "info|最近 50 行" "查看服务状态和最近 50 行日志。" "状态和日志" "查看最近 50 行日志"
            menu_item 5 "升级 sing-box" "info|当前 $(sb_version)" "通过官方 apt 源升级 sing-box。" "升级 sing-box" "使用官方 apt 源"
            menu_item 6 "卸载 sing-box" "warn|节点会断开" "节点会断开。可选删除配置、证书和节点信息，默认保留。" "卸载 sing-box" "会断线，配置可保留"
        else
            menu_item 3 "服务管理" "off|未安装" "安装 sing-box 后可启动、停止或重启服务。" "服务管理" "请先安装 sing-box"
            menu_item 4 "状态和日志" "off|未安装" "安装 sing-box 后可查看服务状态和最近 50 行日志。" "状态和日志" "请先安装 sing-box"
            menu_item 5 "只安装 sing-box" "info|官方 apt 源" "从官方 apt 源安装 sing-box，不配置节点。" "只安装 sing-box" "不配置节点"
            menu_item 6 "检查卸载残留" "info|默认保留" "逐项确认是否删除配置、证书、节点信息和软件源，默认保留。" "检查卸载残留" "逐项确认，默认保留"
        fi
        menu_blank
        menu_item 0 "$BACK_LABEL"
        menu_run "sing-box 节点" 0 "$last"
        last=$MENU_CHOICE
        case $MENU_CHOICE in
            1) page "sing-box $G_ARROW 配置节点"; configure; [[ $? == 2 ]] && continue ;;
            2) page "sing-box $G_ARROW 节点链接"; show_links ;;
            3) manage_service; [[ $? == 2 ]] && continue ;;
            4) page "sing-box $G_ARROW 状态和日志"; show_logs ;;
            5) page "sing-box $G_ARROW 安装 / 升级"; lt_run singbox.install install_singbox ;;
            6) page "sing-box $G_ARROW 卸载与残留检查"; lt_run singbox.uninstall uninstall ;;
            *) clear_screen; return 0 ;;
        esac
        pause
    done
}

main() {
    local action=''
    (( $# <= 1 )) || die "不接受附加参数，请使用 --help 查看用法。"
    case ${1:-} in
        --install) action=install ;;
        --link)    action=link ;;
        -h|--help) usage; exit 0 ;;
        '') (( $# == 0 )) || die "参数不能为空。" ;;
        *) usage >&2; die "未知参数：$1" ;;
    esac
    [[ $EUID -eq 0 ]] || die "请使用 root 权限运行：sudo bash $0"

    case $action in
        install) lt_run singbox.install install_singbox ;;
        link)    show_links ;;
        '')
            (( HAVE_TTY )) || die "需要交互式终端。"
            menu ;;
    esac
}

trap 'lt_log_finish "$?"' EXIT
main "$@"
