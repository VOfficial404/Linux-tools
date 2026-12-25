#!/bin/bash
exit 2 # @template
#
# 检查 sshd 是否受 regreSSHion（CVE-2024-6387）影响
#
# 受影响的上游版本：< 4.4p1，以及 8.5p1 <= 版本 < 9.8p1
# Debian / Ubuntu 会把补丁移植回旧版本号，所以先按发行版的软件包版本判断。
#
# 返回码（与旧版保持一致）：
#   0 = 不受影响   1 = 受影响   2 = 未找到 sshd   3 = 无法判断版本

# @include lib/ui.sh
# @include lib/input.sh

# result <级别> <文字>：输出到终端时带颜色和符号；被其他程序读取时只输出原样的一行文字
result() {
  if [[ -t 1 ]]; then badge "$1|$2"; printf ' %s
' "$BADGE"; else printf '%s
' "$2"; fi
}

# 各发行版里修复该漏洞的 openssh-server 版本
declare -A FIXED_PKG=(
  [debian:bookworm]="1:9.2p1-2+deb12u3"
  [ubuntu:jammy]="1:8.9p1-3ubuntu0.10"
  [ubuntu:noble]="1:9.6p1-3ubuntu13.3"
)

find_sshd() {
  command -v sshd 2>/dev/null || { [[ -x /usr/sbin/sshd ]] && echo /usr/sbin/sshd; }
}

check_sshd() {
  local distro=$1 fixed pkg pkg_ver sshd_bin version_str major minor v
  fixed=${FIXED_PKG[$distro]:-}
  if [[ -n $fixed ]] && pkg=$(dpkg-query -W -f='${Status}\t${Version}' openssh-server 2>/dev/null) &&
     [[ $pkg == *' ok installed'$'\t'?* ]]; then
    pkg_ver=${pkg#*$'\t'}
    if dpkg --compare-versions "$pkg_ver" ge "$fixed"; then
      result on "不受影响：已安装 openssh-server $pkg_ver（$distro 已包含修复）"
      return 0
    elif [[ $? == 1 ]]; then
      result danger "受影响：openssh-server $pkg_ver（$distro 的修复版本为 $fixed），请执行 apt update && apt install openssh-server"
      return 1
    fi
    result warn "无法比较 openssh-server 版本：$pkg_ver"
    return 3
  fi

  if ! sshd_bin=$(find_sshd) || [[ -z $sshd_bin ]]; then
    result warn "未找到 sshd，无法用 SSH 客户端版本判断服务端"
    return 2
  fi
  # 旧版 sshd 不认识 -V，但会在用法说明的第一行打印版本号
  version_str=$("$sshd_bin" -V 2>&1) || true
  if [[ ! $version_str =~ OpenSSH_([0-9]+)\.([0-9]+) ]]; then
    result warn "无法解析版本号：$version_str"
    return 3
  fi
  major=${BASH_REMATCH[1]}
  minor=${BASH_REMATCH[2]}
  v=$(( major * 100 + minor ))

  if (( v < 404 || (v >= 805 && v < 908) )); then
    result danger "受影响：OpenSSH $major.$minor（若发行版已移植补丁，这可能是误报）"
    return 1
  fi
  result on "不受影响：OpenSSH $major.$minor"
  return 0
}

(( $# <= 1 )) || die '不接受附加参数，请使用 --help 查看用法。'
case ${1:-} in
  -h|--help) printf '用法：bash ssh-check.sh\n读取本机 OpenSSH 服务端版本。退出码 0 不受影响，1 受影响，2 未找到，3 无法确认。\n'; exit 0 ;;
esac
(( $# == 0 )) || die '未知参数，请使用 --help 查看用法。'

distro=:
if [[ -r /etc/os-release ]]; then
  distro=$( . /etc/os-release; echo "${ID:-}:${VERSION_CODENAME:-}" )
fi
check_sshd "$distro"
