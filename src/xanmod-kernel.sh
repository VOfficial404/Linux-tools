#!/bin/bash
exit 2 # @template

# XanMod 内核安装脚本
# 适用于 Debian 12+ (bookworm, trixie, sid)
#
# 先选好内核分支，再开始修改系统：没有 swap 时建 1G swap、可选升级系统、
# 导入 XanMod 密钥和软件源、按 CPU 微架构级别安装内核、写入网络优化参数。

# 启用严格错误检查
set -euo pipefail

# @include lib/ui.sh
# @include lib/input.sh
# @include lib/log.sh

# @include lib/menu.sh

log_info()  { step "$1"; }
log_ok()    { ok "$1"; }
log_warn()  { warn "$1"; }
log_error() { printf ' %s%s %s%s\n' "$RED" "$G_ERR" "$1" "$NC" >&2; }

# @include lib/swap.sh

SWAPFILE=/swapfile
DIST_UPGRADE=0
(( $# <= 1 )) || die "未知参数：$*，请使用 --help 查看用法。"
case "${1:-}" in
  -h|--help)
    printf '用法: sudo bash %s [--dist-upgrade]\n交互选择 XanMod 内核，默认不升级整个系统。--dist-upgrade 明确同意同时升级整个系统。\n' "${0##*/}"
    exit 0 ;;
  --dist-upgrade) DIST_UPGRADE=1 ;;
  '') (( $# == 0 )) || die "参数不能为空。" ;;
  *) die "未知参数：$*，请使用 --help 查看用法。" ;;
esac
(( HAVE_TTY )) || die "需要交互式终端选择内核，已取消安装。"

# apt 全程非交互；配置文件冲突时保留本地版本
export DEBIAN_FRONTEND=noninteractive
APT_OPTS=(-o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold)

# 检查是否以root用户运行
if [ "$(id -u)" -ne 0 ]; then
  log_error "请使用root权限运行此脚本：sudo bash $0"
  exit 1
fi

# 检测 Debian 版本
if [ ! -f /etc/os-release ]; then
  log_error "无法检测系统版本"
  exit 1
fi

source /etc/os-release

if [ "$ID" != "debian" ]; then
  log_error "此脚本仅支持 Debian 系统，当前系统: $ID"
  exit 1
fi

# 获取发行版代号：优先用 os-release，没有时再退回 lsb_release
DEBIAN_CODENAME="${VERSION_CODENAME:-}"
if [ -z "$DEBIAN_CODENAME" ]; then
  command -v lsb_release >/dev/null 2>&1 || die "无法确定 Debian 发行版代号，请先安装 lsb-release。"
  DEBIAN_CODENAME=$(lsb_release -sc)
fi

# 检查是否支持的版本
case "$DEBIAN_CODENAME" in
  bookworm|trixie|forky|sid) ;;
  *)
    log_warn "检测到 $PRETTY_NAME（$DEBIAN_CODENAME），可能不被 XanMod 官方支持"
    ask_yn "是否继续？" n || exit 1
    ;;
esac

# 按 x86-64 psABI 的定义检查整组指令集，只看到 avx2 / avx512 字样并不够
# （部分虚拟机会暴露 avx2 却缺 bmi2/fma，装 v3 内核后无法启动）
detect_cpu_level() {
  local flags
  flags=" $(grep -m1 '^flags' /proc/cpuinfo | cut -d: -f2) "
  has() {
    local f
    for f in "$@"; do [[ $flags == *" $f "* ]] || return 1; done
  }
  if ! has cx16 lahf_lm popcnt sse4_1 sse4_2 ssse3; then
    echo "x64v1"
  elif ! has avx avx2 bmi1 bmi2 f16c fma abm movbe xsave; then
    echo "x64v2"
  elif ! has avx512f avx512bw avx512cd avx512dq avx512vl; then
    echo "x64v3"
  else
    echo "x64v4"
  fi
}

CPU_LEVEL=$(detect_cpu_level)

# 让用户选择内核分支，结果放进 KERNEL_CHOICE（0 = 取消）
choose_branch() {
  local cur
  cur=$(uname -r)
  if (( TUI )); then
    menu_reset
    kv 系统 "$PRETTY_NAME"; MENU_HEADER+=("$KV")
    kv CPU级别 "$CPU_LEVEL ${DIM}（自动检测，决定安装哪个构建）$NC"; MENU_HEADER+=("$KV")
    kv 运行内核 "$cur"; MENU_HEADER+=("$KV")
    menu_group "选择内核分支"
    menu_item 1 "LTS 长期支持" "on|推荐" "需重启才能启用新内核。生产环境推荐此分支。" "LTS 长期支持" "需重启，生产推荐"
    menu_item 2 "MAIN 主线" "info|最新特性" "需重启才能启用新内核。适合需要最新特性的系统。" "MAIN 主线" "需重启，提供新特性"
    menu_item 3 "RT 实时内核" "info|低延迟" "需重启才能启用新内核。适合对延迟敏感的应用。" "RT 实时内核" "需重启，适合低延迟"
    menu_blank
    menu_item 0 "$BACK_LABEL"
    menu_run "安装 XanMod 内核" 0 1
    KERNEL_CHOICE=$MENU_CHOICE
  elif (( HAVE_TTY )); then
    printf '\n %s选择内核分支%s %s(CPU 级别 %s)%s\n' "$BOLD" "$NC" "$DIM" "$CPU_LEVEL" "$NC"
    printf '   %s1%s  LTS   %s长期支持，推荐用于生产环境%s\n' "$CYAN" "$NC" "$DIM" "$NC"
    printf '   %s2%s  MAIN  %s主线，最新特性%s\n' "$CYAN" "$NC" "$DIM" "$NC"
    printf '   %s3%s  RT    %s实时内核，用于低延迟场景%s\n' "$CYAN" "$NC" "$DIM" "$NC"
    printf '   %s0%s  取消\n' "$CYAN" "$NC"
    while true; do
      read_tty " 请选择 [1]: " || return 2
      KERNEL_CHOICE=${READ_LINE:-1}
      [[ $KERNEL_CHOICE =~ ^[0-3]$ ]] && break
      warn "请输入 0 到 3。"
    done
  else
    return 2
  fi
}

choose_branch || KERNEL_CHOICE=0

case "$KERNEL_CHOICE" in
  1) BRANCH="lts" ;;
  2) BRANCH="main" ;;
  3) BRANCH="rt" ;;
  *) clear_screen; info " 已取消，没有做任何修改。"; exit 0 ;;
esac

lt_log_begin xanmod.install
trap 'lt_log_finish "$?"' EXIT
page "安装 XanMod 内核 $G_ARROW ${BRANCH^^}"
kv 系统 "$PRETTY_NAME（$DEBIAN_CODENAME）"; info "$KV"
kv CPU级别 "$CPU_LEVEL"; info "$KV"
kv 内核分支 "${BRANCH^^}"; info "$KV"
printf '\n'

# 只补充缺失的 swap，绝不调整已有文件。
create_swap() {
  local dir fstype entry_status=0
  [[ ! -e $SWAPFILE && ! -L $SWAPFILE ]] || die "$SWAPFILE 已存在，已保留，请先检查。"
  detect_container
  [[ -z $CONTAINER ]] || die "容器中无法创建 swap。"
  fstab_has_swapfile || entry_status=$?
  (( entry_status < 2 )) || die "无法读取 /etc/fstab。"
  fstype=$(swap_filesystem 1024) || die "检查文件系统或剩余空间失败。"
  log_info "未检测到 SWAP，正在创建 1G 的交换空间..."
  dir=$(mktemp -d "$SWAPFILE.tmp.XXXXXXXX") || return 1
  local rc=0
  prepare_swap "$dir" 1024 "$fstype" && activate_swap "$dir/new" 1024 || rc=$?
  if (( rc )); then
    cleanup_swap "$dir"
    if (( rc == 3 )); then
      log_error "新 SWAP 仍在使用，请核对 /etc/fstab。已停止内核安装。"
    else
      log_error "创建 SWAP 失败，停止安装。"
    fi
    return 1
  fi
  cleanup_swap "$dir"
  log_ok "SWAP 创建成功"
}

swap_names=$(swapon --noheadings --raw --show=NAME 2>/dev/null) || die "查询 SWAP 失败，停止安装。"
if [[ -z $swap_names ]]; then
  create_swap
else
  log_ok "已存在 SWAP 空间"
fi
swapon --show | sed 's/^/   /'

# 更新系统并安装依赖
log_info "更新软件包列表..."
apt-get -o APT::Update::Error-Mode=any update -y

log_info "安装必要依赖..."
apt-get install -y --no-install-recommends \
  curl \
  wget \
  gpg \
  lsb-release \
  apt-transport-https \
  ca-certificates

if (( DIST_UPGRADE )); then
  log_info "升级系统软件包..."
  apt-get "${APT_OPTS[@]}" dist-upgrade -y
fi

# 处理 XanMod GPG 密钥
keyring_path="/etc/apt/keyrings/xanmod-archive-keyring.gpg"
temp_key=$(mktemp)

cleanup() {
  rm -f "$temp_key"
}
trap 'lt_log_finish "$?"; cleanup' EXIT

# 创建 keyrings 目录
mkdir -p /etc/apt/keyrings

log_info "正在下载 XanMod 官方 GPG 密钥..."
# mktemp 已经创建了文件，必须加 --yes，否则 gpg 会停下来询问是否覆盖
if ! wget -qO - https://dl.xanmod.org/archive.key | gpg --dearmor --yes -o "$temp_key"; then
  log_error "密钥下载或转换失败"
  exit 1
fi

# 验证密钥有效性
if ! gpg --show-keys --with-colons "$temp_key" 2>/dev/null | grep '^pub:' >/dev/null; then
  log_error "无效的 GPG 密钥格式"
  exit 1
fi

# 安装已验证的密钥
mv -f "$temp_key" "$keyring_path"
chmod 644 "$keyring_path"
log_ok "GPG 密钥安装成功"

# 添加软件源
sources_list="/etc/apt/sources.list.d/xanmod-release.list"
log_info "配置 XanMod 软件源..."
echo "deb [signed-by=$keyring_path] http://deb.xanmod.org $DEBIAN_CODENAME main" > "$sources_list"
info "   ${DIM}$(cat "$sources_list")$NC"

log_info "更新软件包列表..."
apt-get -o APT::Update::Error-Mode=any update

# 并非每个分支都提供所有级别（例如 x64v4 已停止单独构建），
# 依次尝试 本级别 -> 更低级别 -> LTS，选第一个软件源里真实存在的包
pkg_name() {
  if [ "$1" = "main" ]; then echo "linux-xanmod-$2"; else echo "linux-xanmod-$1-$2"; fi
}
levels=()
for lv in x64v4 x64v3 x64v2 x64v1; do
  [[ ${#levels[@]} -gt 0 || $lv == "$CPU_LEVEL" ]] && levels+=("$lv")
done

KERNEL_PACKAGE=''
for br in "$BRANCH" lts; do
  for lv in "${levels[@]}"; do
    candidate=$(pkg_name "$br" "$lv")
    if apt-cache show "$candidate" >/dev/null 2>&1; then
      KERNEL_PACKAGE=$candidate
      break 2
    fi
  done
done

if [ -z "$KERNEL_PACKAGE" ]; then
  log_error "软件源里找不到适合 $CPU_LEVEL 的 XanMod 内核包"
  log_error "请检查 $sources_list 以及 $DEBIAN_CODENAME 是否受 XanMod 支持"
  exit 1
fi
[ "$KERNEL_PACKAGE" = "$(pkg_name "$BRANCH" "$CPU_LEVEL")" ] \
  || log_warn "软件源中没有 $(pkg_name "$BRANCH" "$CPU_LEVEL")，改用 $KERNEL_PACKAGE"

log_info "正在安装 XanMod 内核：$KERNEL_PACKAGE"
if apt-get "${APT_OPTS[@]}" install -y "$KERNEL_PACKAGE"; then
  log_ok "XanMod 内核安装成功"
else
  log_error "内核安装失败，请检查上面的错误信息并重试"
  exit 1
fi

# 应用网络优化配置
log_info "正在应用网络优化配置..."

sysctl_conf="/etc/sysctl.d/99-xanmod-optimizations.conf"

if [[ -e $sysctl_conf || -L $sysctl_conf ]]; then
  log_warn "已保留现有配置 $sysctl_conf，跳过写入和加载。"
else
  cat > "$sysctl_conf" <<'EOF'
# XanMod 网络优化配置

# TCP BBR 拥塞控制算法
net.ipv4.tcp_congestion_control = bbr
net.core.default_qdisc = fq_pie

# 网络缓冲区大小
net.core.rmem_max = 67108864
net.core.wmem_max = 67108864
net.core.rmem_default = 1048576
net.core.wmem_default = 1048576
net.core.optmem_max = 65536

# TCP 缓冲区调优
net.ipv4.tcp_rmem = 4096 1048576 67108864
net.ipv4.tcp_wmem = 4096 1048576 67108864

# 连接队列
net.core.somaxconn = 16384
net.core.netdev_max_backlog = 16384
net.ipv4.tcp_max_syn_backlog = 8192

# TCP 优化
net.ipv4.tcp_adv_win_scale = -2
net.ipv4.tcp_sack = 1
net.ipv4.tcp_timestamps = 1
net.ipv4.tcp_tw_reuse = 1
net.ipv4.tcp_fin_timeout = 30
net.ipv4.tcp_ecn = 1
net.ipv4.tcp_max_tw_buckets = 16384
net.ipv4.tcp_max_orphans = 16384
net.ipv4.tcp_syncookies = 1
net.ipv4.tcp_syn_retries = 3
net.ipv4.tcp_synack_retries = 3
net.ipv4.tcp_slow_start_after_idle = 0
net.ipv4.tcp_fastopen = 3

# 路由优化
net.ipv4.route.gc_timeout = 100

# 文件系统
fs.file-max = 1000000
fs.inotify.max_user_instances = 256
fs.inotify.max_user_watches = 524288

# 虚拟内存
vm.swappiness = 60
vm.vfs_cache_pressure = 50
EOF

  # 应用配置。当前还在旧内核上，个别参数可能暂不支持，失败不应中断脚本，重启后会自动生效
  if sysctl -p "$sysctl_conf" >/dev/null; then
    log_ok "网络优化配置已应用"
  else
    log_warn "部分参数在当前内核上未能应用，重启进入 XanMod 内核后会自动生效"
  fi
fi

# 显示已安装的内核
section "已安装的内核"
dpkg -l | awk '$1 == "ii" && $2 ~ /^linux-(image|xanmod)/ { printf "   %-44s %s\n", $2, $3 }' || true

# 完成提示
term_size; hr "$UI_W"
printf '\n%s\n' "$HR"
log_ok "XanMod 内核安装完成！"
kv 内核包 "$KERNEL_PACKAGE"; info "$KV"
kv 优化配置 "$sysctl_conf"; info "$KV"
kv 运行内核 "$(uname -r) ${DIM}（重启后才会换成 XanMod）$NC"; info "$KV"
printf '\n'
log_warn "需要重启系统才能使用新内核"

# 重启提示
if ask_yn "是否现在重启系统？" n; then
  log_info "系统将在 5 秒后重启..."
  sleep 5
  reboot
else
  info " 请稍后手动重启系统。重启后用 ${CYAN}uname -r$NC 确认内核版本。"
fi
