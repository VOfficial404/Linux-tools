#!/bin/bash
exit 2 # @template
#
# Go 语言安装 / 升级脚本（Debian / Ubuntu）
#
# 用法：
#   sudo bash golong.sh              # 安装官方最新稳定版
#   sudo GO_VERSION=1.23.4 bash golong.sh   # 安装指定版本
#
# 安装到 /usr/local/go，PATH 写入 /etc/profile.d/go.sh（对所有用户生效）。
# GOPATH 使用 Go 默认值 $HOME/go，无需额外配置。

set -euo pipefail

INSTALL_DIR="/usr/local"
PROFILE_SNIPPET="/etc/profile.d/go.sh"
GO_VERSION="${GO_VERSION:-}"

# @include lib/ui.sh
# @include lib/input.sh
# @include lib/log.sh

(( $# <= 1 )) || die '不接受附加参数，请使用 --help 查看用法。'
case ${1:-} in
  -h|--help) printf '用法：sudo bash Debian/golong.sh\n可设置 GO_VERSION=1.23.4 指定版本，默认使用最新稳定版。\n'; exit 0 ;;
esac
(( $# == 0 )) || die '未知参数，请使用 --help 查看用法。'
[ "$(id -u)" -eq 0 ] || die "请使用 sudo 或 root 权限运行此脚本"

# 同版本重试时也检查 PATH。先准备完整文件，用硬链接发布，避免覆盖已有配置。
ensure_go_profile() {
  local tmp
  if [[ -e $PROFILE_SNIPPET || -L $PROFILE_SNIPPET ]]; then
    [[ -f $PROFILE_SNIPPET && -s $PROFILE_SNIPPET ]] || { warn "$PROFILE_SNIPPET 异常，已保留，请手动检查。"; return 1; }
    info "   已保留 $PROFILE_SNIPPET，请确认 PATH 包含 $INSTALL_DIR/go/bin。"
    return 0
  fi
  tmp=$(mktemp "$PROFILE_SNIPPET.XXXXXXXX") || return 1
  if ! printf '%s\n' '# Go 环境变量（由 golong.sh 生成）' 'export PATH="$PATH:/usr/local/go/bin:$HOME/go/bin"' > "$tmp" ||
     ! chmod 644 "$tmp" || ! ln -T -- "$tmp" "$PROFILE_SNIPPET"; then
    rm -f -- "$tmp"
    warn "无法写入 $PROFILE_SNIPPET，修复后重新运行即可。"
    return 1
  fi
  rm -f -- "$tmp"
}

lt_log_begin go.install
trap 'lt_log_finish "$?"' EXIT
page "安装 Go 语言"

for cmd in curl tar sha256sum; do
  command -v "$cmd" >/dev/null 2>&1 || die "缺少命令：$cmd"
done

# 架构检测
case "$(uname -m)" in
  x86_64)        ARCH="linux-amd64" ;;
  aarch64|arm64) ARCH="linux-arm64" ;;
  armv6l|armv7l) ARCH="linux-armv6l" ;;
  i386|i686)     ARCH="linux-386" ;;
  *) die "不支持的架构：$(uname -m)" ;;
esac

resolve_go_version() {
  if [[ -z $GO_VERSION || ${GO_VERSION,,} == latest ]]; then
    GO_VERSION=$(curl -fsSL "https://go.dev/VERSION?m=text" | head -n 1) \
      || die "无法获取最新版本号，请用 GO_VERSION=x.y.z 指定"
  fi
  GO_VERSION=${GO_VERSION#[Gg][Oo]}
  [[ $GO_VERSION =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]] || die "版本号格式不对：$GO_VERSION"
}
resolve_go_version

# 已安装版本检查（直接用绝对路径，不依赖当前 PATH）
GO_BIN="$INSTALL_DIR/go/bin/go"
if [ -x "$GO_BIN" ]; then
  current=$("$GO_BIN" version | awk '{print $3}')
  if [ "$current" = "go$GO_VERSION" ]; then
    # PATH 文件缺失时仍需补建，只有配置也已就绪才记作跳过。
    if [[ -s $PROFILE_SNIPPET ]]; then LT_LOG_RESULT=skipped; fi
    ensure_go_profile
    ok "已经是 $current，无需安装。"
    exit 0
  fi
  kv 已安装 "$current"; info "$KV"
  kv 目标版本 "go$GO_VERSION"; info "$KV"
  printf '\n'
  ask_yn "是否替换为 go$GO_VERSION？" n || { LT_LOG_RESULT=cancelled; info " 保留现有安装，没有做任何修改。"; exit 0; }
fi

temp_dir=$(mktemp -d "$INSTALL_DIR/.go-install.XXXXXXXX")
cleanup_go() {
  if [[ -e $temp_dir/previous || -L $temp_dir/previous ]]; then
    warn "旧安装保留在 $temp_dir/previous，请检查后手动恢复。"
  else
    rm -rf -- "$temp_dir"
  fi
}
trap 'lt_log_finish "$?"; cleanup_go' EXIT

package="go$GO_VERSION.$ARCH.tar.gz"
url="https://dl.google.com/go/$package"

step "正在下载 $package ..."
curl -fL --progress-bar -o "$temp_dir/$package" "$url" || die "下载失败：$url"

# 官方 .sha256 文件里只有哈希值，没有文件名，需要拼成 "哈希  文件名" 再校验
step "验证文件完整性 ..."
expected=$(curl -fsSL "$url.sha256") || die "无法下载校验文件"
[[ $expected =~ ^[[:xdigit:]]{64}$ ]] || die "校验文件格式无效"
(cd "$temp_dir" && printf '%s  %s\n' "$expected" "$package" | sha256sum -c --quiet -) \
  || die "校验和不匹配！文件可能损坏或被篡改"

# 在同一文件系统的空目录中解压并验证，失败时不动旧安装。
step "验证新版本 ..."
tar -C "$temp_dir" -xzf "$temp_dir/$package"
staged_go="$temp_dir/go/bin/go"
version=$(GOROOT="$temp_dir/go" GOTOOLCHAIN=local "$staged_go" version)
[[ $version == "go version go$GO_VERSION "* ]] || die "解压后的 Go 版本不匹配"
info "   $version"

# 用 go run 跑一个单文件程序，模块模式下不需要 go.mod
cat > "$temp_dir/hello.go" <<'EOF'
package main

import "fmt"

func main() {
	fmt.Println("Go 安装成功！")
}
EOF
GOROOT="$temp_dir/go" GOTOOLCHAIN=local GOCACHE="$temp_dir/cache" GOPATH="$temp_dir/gopath" \
  "$staged_go" run "$temp_dir/hello.go" | sed 's/^/   /'

step "正在安装到 $INSTALL_DIR/go ..."
if [[ -e $INSTALL_DIR/go || -L $INSTALL_DIR/go ]]; then
  [[ -x $GO_BIN ]] || die "目标路径已有非标准安装，请先检查 $INSTALL_DIR/go"
  mv -T -- "$INSTALL_DIR/go" "$temp_dir/previous"
fi
if ! mv -T -- "$temp_dir/go" "$INSTALL_DIR/go"; then
  if [[ -e $temp_dir/previous || -L $temp_dir/previous ]]; then
    mv -T -- "$temp_dir/previous" "$INSTALL_DIR/go" || die "恢复旧安装失败"
  fi
  die "安装新版本失败"
fi
rm -rf -- "$temp_dir/previous"

ensure_go_profile

printf '\n'
ok "安装完成！"
info "   重新登录或执行 ${CYAN}source $PROFILE_SNIPPET$NC 后即可直接使用 go 命令。"
