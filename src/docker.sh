#!/usr/bin/env bash
exit 2 # @template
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

# @include lib/ui.sh
# @include lib/input.sh
# @include lib/log.sh

# @include lib/menu.sh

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
        ask_yn "仍要继续吗？" n || { LT_LOG_RESULT=cancelled; return 1; }
    fi

    # ---- 冲突的软件包 -------------------------------------------------------
    for p in "${CONFLICTS[@]}"; do
        pkg_installed "$p" && conflicts+=("$p")
    done
    if (( ${#conflicts[@]} )); then
        warn "以下软件包与 Docker 官方版冲突，需要先卸载：${conflicts[*]}"
        info " /var/lib/docker 里的镜像、容器和数据卷会保留，但用旧版跑着的容器会停止。"
        ask_yn "卸载这些软件包并继续吗？" n || { LT_LOG_RESULT=cancelled; info " 已取消，没有做任何修改。"; return 1; }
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
# @include lib/service.sh

uninstall_docker() {
    local installed=() units=() leftovers=0 unit state running remove_shim=0
    local candidates=("${PACKAGES[@]}" "${EXTRA_PACKAGES[@]}")
    removal_packages "${candidates[@]}" || { warn "查询软件包状态失败"; return 1; }
    removal_units docker.socket docker.service || return 1
    if (( ! ${#installed[@]} )); then
        check_leftovers docker dockerd || return 1
        ask_yn "未检测到 Docker 软件包，逐项检查上次保留的文件吗？" n || { LT_LOG_RESULT=cancelled; return 0; }
        leftovers=1
    else
        ask_yn "卸载 Docker 和 Docker Compose 吗？" n || { LT_LOG_RESULT=cancelled; return 0; }
    fi
    for unit in "${units[@]}"; do
        if [[ $unit == docker.service ]]; then
            state=$(systemctl show -p ActiveState --value "$unit") || return 1
            case $state in
                active)
                    running=$(docker ps -q) || { warn "查询运行中的容器失败"; return 1; }
                    if [[ -n $running ]]; then
                        warn "当前有容器在运行，卸载会把它们停掉。"
                        ask_yn "仍要继续吗？" n || { LT_LOG_RESULT=cancelled; return 0; }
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
    local cleaned=0
    if (( remove_shim )) && { (( ! leftovers )) || ask_yn "删除工具创建的 Compose 兼容命令吗？" n; }; then
        rm -f -- "$COMPOSE_SHIM" || return 1
        cleaned=1
    fi
    info " 保留可能共用的 containerd 服务、软件包和数据。"
    if ask_yn "永久删除 /var/lib/docker 下的镜像、容器和数据卷吗？" n; then
        rm -rf -- /var/lib/docker || return 1
        cleaned=1
        ok "已删除 /var/lib/docker"
    fi
    if ask_yn "删除 Docker 的配置（/etc/docker）和 apt 软件源吗？" n; then
        rm -rf -- /etc/docker || return 1
        rm -f -- "$SOURCE_LIST" "$KEYRING" || return 1
        cleaned=1
    fi
    if (( leftovers && ! cleaned )); then LT_LOG_RESULT=cancelled; info " 已保留全部残留文件。"
    elif (( leftovers )); then ok "残留检查完成"; else ok "卸载完成"; fi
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
    MENU_HEADER=(" 已安装时会升级到最新版。请选择软件源。")
    menu_item 1 "Docker 官方源" "info|直接下载" "从 download.docker.com 安装 Docker 和 Compose。" "Docker 官方源" "download.docker.com"
    menu_item 2 "阿里云镜像" "info|国内推荐" "从 mirrors.aliyun.com 安装，推荐国内服务器使用。" "阿里云镜像" "mirrors.aliyun.com"
    menu_item 3 "清华大学镜像" "info|国内镜像" "从 mirrors.tuna.tsinghua.edu.cn 安装 Docker 和 Compose。" "清华大学镜像" "使用清华镜像源"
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
    lt_run docker.install install_docker
}

menu() {
    local last=1
    while true; do
        menu_reset
        status_header
        if docker_installed; then
            menu_item 1 "升级 Docker" "info|最新版" "选择软件源，将 Docker 和 Compose 插件升级到最新版。" "升级 Docker" "同时升级 Compose"
            menu_item 2 "卸载 Docker" "warn|容器会停止" "容器会停止。可选永久删除镜像、容器和数据卷，默认保留。" "卸载 Docker" "容器停机，数据可删"
        else
            menu_item 1 "安装 Docker" "info|含 Compose" "安装 Docker 和 Compose 插件，可选国内镜像源。" "安装 Docker" "可选国内镜像源"
            menu_item 2 "检查卸载残留" "info|默认保留" "逐项确认是否删除残留数据、配置和软件源，默认保留。" "检查卸载残留" "逐项确认，默认保留"
        fi
        menu_blank
        menu_item 0 "$BACK_LABEL"
        menu_run "Docker + Compose" 0 "$last"
        last=$MENU_CHOICE
        case $MENU_CHOICE in
            1) interactive_install; [[ $? == 2 ]] && continue ;;
            2) page "Docker $G_ARROW 卸载与残留检查"; lt_run docker.uninstall uninstall_docker ;;
            *) clear_screen; return 0 ;;
        esac
        pause
    done
}

main() {
    local action=''
    (( $# <= 1 )) || die "不接受附加参数，请使用 --help 查看用法。"
    case ${1:-} in
        --install)   action=install ;;
        --uninstall) action=uninstall ;;
        -h|--help)   usage; exit 0 ;;
        '') (( $# == 0 )) || die "参数不能为空。" ;;
        *) usage >&2; die "未知参数：$1" ;;
    esac
    [[ $EUID -eq 0 ]] || die "请使用 root 权限运行：sudo bash $0"
    detect_os

    case $action in
        install)
            ASSUME_YES=1
            lt_run docker.install install_docker ;;
        uninstall)
            (( HAVE_TTY )) || die "卸载需要交互式终端确认。"
            lt_run docker.uninstall uninstall_docker ;;
        '')
            (( HAVE_TTY )) || die "需要交互式终端。非交互安装请加 --install。"
            menu ;;
    esac
}

trap 'lt_log_finish "$?"' EXIT
main "$@"
