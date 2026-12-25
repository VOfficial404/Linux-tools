#!/bin/bash
exit 2 # @template
#
# 安装 q（命令行 DNS 查询工具，https://github.com/natesales/q）
# 添加 natesales 的 APT 软件源并安装 q 软件包。

# 启用严格错误检查模式
set -euo pipefail

# 定义常量
KEYRINGS_DIR="/etc/apt/keyrings"
REPO_NAME="natesales"
GPG_KEY_URL="https://repo.natesales.net/apt/gpg.key"
GPG_KEY_PATH="$KEYRINGS_DIR/$REPO_NAME.gpg"
SOURCE_LIST_PATH="/etc/apt/sources.list.d/$REPO_NAME.list"
REPO_ENTRY="deb [signed-by=$GPG_KEY_PATH] https://repo.natesales.net/apt * *"

# @include lib/ui.sh
# @include lib/input.sh
# @include lib/log.sh

(( $# <= 1 )) || die '不接受附加参数，请使用 --help 查看用法。'
case ${1:-} in
  -h|--help) printf '用法：sudo bash Debian/q.sh\n添加官方软件源，安装或升级 q（DNS 查询工具）。\n'; exit 0 ;;
esac
(( $# == 0 )) || die '未知参数，请使用 --help 查看用法。'

# 检查依赖项
check_deps() {
  local missing=()
  command -v curl &> /dev/null || missing+=(curl)
  command -v gpg  &> /dev/null || missing+=(gpg)
  if (( ${#missing[@]} )); then
    step "正在安装依赖项: ${missing[*]} ..."
    apt-get -o APT::Update::Error-Mode=any update -qq
    apt-get install -y -qq "${missing[@]}"
  fi
}

# 检查 root 权限
check_root() {
  if [ "$(id -u)" -ne 0 ]; then
    die "请使用 root 权限运行此脚本：sudo bash $0"
  fi
}

# 创建密钥目录
create_keyring_dir() {
  if [ ! -d "$KEYRINGS_DIR" ]; then
    step "创建密钥目录: $KEYRINGS_DIR"
    mkdir -p "$KEYRINGS_DIR"
    chmod 755 "$KEYRINGS_DIR"
  fi
}

# 导入 GPG 密钥
import_gpg_key() {
  step "下载并验证 GPG 密钥 ..."
  # 由 main 的 EXIT 处理器统一清理临时文件并记录退出码。
  temp_key=$(mktemp)

  # 下载密钥并验证状态码
  if ! curl -fsSL "$GPG_KEY_URL" -o "$temp_key"; then
    die "无法下载 GPG 密钥"
  fi

  # 验证密钥格式（--show-keys 只解析，不写入 root 的密钥环）
  if ! gpg --show-keys "$temp_key" &> /dev/null; then
    die "无效的 GPG 密钥格式"
  fi

  # 转换并安装密钥
  temp_ring=$(mktemp "$GPG_KEY_PATH.XXXXXXXX")
  gpg --dearmor --yes -o "$temp_ring" "$temp_key"
  gpg --show-keys "$temp_ring" >/dev/null 2>&1 || die "转换后的密钥无效"
  chmod 644 "$temp_ring"
  mv -fT -- "$temp_ring" "$GPG_KEY_PATH"
}

# 添加软件源
add_repository() {
  step "添加软件源 ..."
  temp_list=$(mktemp "$SOURCE_LIST_PATH.XXXXXXXX")
  printf '%s\n' "$REPO_ENTRY" > "$temp_list"
  chmod 644 "$temp_list"
  mv -fT -- "$temp_list" "$SOURCE_LIST_PATH"
  info "   ${DIM}$REPO_ENTRY$NC"
}

# 安装软件包
install_package() {
  step "更新软件包列表 ..."
  apt-get -o APT::Update::Error-Mode=any update -qq

  step "安装 q ..."
  if ! apt-get install -y -qq q; then
    warn "软件包安装失败，建议："
    info "   1. 检查仓库配置: $SOURCE_LIST_PATH"
    info "   2. 确认网络连接正常"
    exit 1
  fi

  if ! command -v q &> /dev/null; then
    die "软件包安装后未找到可执行文件"
  fi

  section "安装版本"
  q -V | sed 's/^/   /'
}

# 主流程
main() {
  check_root
  temp_key='' temp_ring='' temp_list=''
  lt_log_begin q.install
  trap 'lt_log_finish "$?"; rm -f -- "$temp_key" "$temp_ring" "$temp_list"' EXIT
  page "安装 q（DNS 查询工具）"
  check_deps
  create_keyring_dir
  import_gpg_key
  add_repository
  install_package
  printf '\n'
  ok "安装完成。用法示例：${CYAN}q example.com$NC"
}

# 执行主函数
main
