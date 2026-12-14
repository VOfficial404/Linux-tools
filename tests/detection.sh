#!/usr/bin/env bash
# 离线加载检测函数，不执行入口、系统探测、升级或缓解。
set -euo pipefail
cd -- "$(dirname -- "$0")/.."
load_fn() {
    local code
    code=$(awk -v name="$2" 'index($0, name "() {") == 1 {show=1} show {print} show && /^}/ {exit}' "$1")
    [[ -n $code ]] || exit 1
    eval "$code"
}
fail() { printf 'FAIL %s\n' "$*" >&2; exit 1; }

load_fn ssh-check.sh check_sshd
eval "$(sed -n '/^declare -A FIXED_PKG=/,/^)/p' ssh-check.sh)"
result() { printf '%s\n' "$2"; }
find_sshd() { [[ -n $server ]] && echo fake_sshd; }
fake_sshd() { echo "$server" >&2; return 1; }
ssh() { echo OpenSSH_9.8p1; }
dpkg-query() { printf '%s\t%s\n' "$status" "$version"; }
dpkg() { [[ $3 == ge ]] || return 2; [[ $2 == "$4" ]]; }
expect_ssh() {
    local rc=0 out
    out=$(check_sshd debian:bookworm) || rc=$?
    [[ $rc == "$1" && $out == *"$2"* ]] || fail "SSH $rc $out (预期 $1 $2)"
    printf 'PASS SSH %s %s -> %s\n' "$status" "$server" "$rc"
}
server=''; status='deinstall ok config-files'; version=1:9.2p1-2+deb12u3
expect_ssh 2 '未找到 sshd'
server=OpenSSH_9.2p1
expect_ssh 1 'OpenSSH 9.2'
status='install ok unpacked'; server=unknown
expect_ssh 3 '无法解析'
status='install ok installed'
expect_ssh 0 '已安装'
version=1:9.2p1-2+deb12u2
expect_ssh 1 '受影响'
server=OpenSSH_9.8p1; status='deinstall ok config-files'
expect_ssh 0 'OpenSSH 9.8'

# 下列版本样本只比较相同分支、等长数字的 Debian 构建。
uname() { echo "$build"; }
dpkg() { [[ $3 == ge && ( $2 == "$4" || $2 > $4 ) ]]; }
dpkg-query() {
    if [[ $3 == 'linux-image-[0-9]*' ]]; then
        printf '%s\tlinux-image-%s\t%s\n' "$abbr" "$KREL" "$disk"
    elif [[ $3 == "linux-image-$KREL" ]]; then
        printf '%s\t%s\n' "$status" "$disk"
    else
        return 1
    fi
}
changelog_fixed() { [[ $log == yes ]]; }
mitigation_loaded() { return 1; }
sysctl() { echo 0; }
eval_exposure() { EXPOSE=unknown; EXPOSE_WHY=mock; }
syncookies_value() { echo 1; }
term_size() { UI_W=100; }
badge() { BADGE=$1; }
kv() { KV="$1 $2"; }
DIM='' NC='' YELLOW='' NFT_FILE='' RXQ_STATE=''
expect_kernel() {
    check_state
    [[ $CHECK_RC == "$1" && $CHECK_LEVEL == "$2" ]] || fail "$CVE $3 $CHECK_RC $CHECK_MSG"
    if [[ $1 == 2 ]]; then [[ $CHECK_MSG == *确认启动项* ]] || fail "$CHECK_MSG"; fi
    printf 'PASS %s %s -> %s\n' "$CVE" "$3" "$CHECK_RC"
}
for id in 98432 99288; do
    CVE=CVE-2026-$id
    file=Debian/cve-2026-$id.sh
    eval "$(sed -n '/^declare -A UPSTREAM_FIX=/p' "$file")"
    for fn in upstream_status debian_status pkg_status eval_running eval_installed status_badge check_state; do
        load_fn "$file" "$fn"
    done
    OS_ID=debian; ARCH=x86_64; KREL=6.1.0-41-amd64; CONTAINER=''
    build='SMP Debian 6.1.189-1'; disk=6.1.192-1; log=yes
    status='install ok installed'; abbr='ii '
    expect_kernel 2 warn 同ABI旧构建
    CONTAINER=docker
    expect_kernel 1 danger 容器忽略本地包
    [[ $FIXED_INSTALLED == 0 && ${#KPKGS[@]} == 0 ]] || fail 容器包残留
    CONTAINER=''; build=unknown
    expect_kernel 3 warn 仅ABI无法判断
    build="SMP Debian $disk"; log=no
    expect_kernel 0 on 运行修复版
    [[ $id == 99288 ]] || continue
    ARCH=aarch64
    expect_kernel 3 warn 非x86只达到主补丁版本
    build='SMP Debian 6.1.189-1'
    expect_kernel 1 danger 非x86已装包不能确认完整修复
    ARCH=x86_64
    disk=6.1.189-1; build="SMP Debian $disk"; log=yes
    CONTAINER=lxc
    expect_kernel 1 danger 容器同构建也不采信本地日志
    CONTAINER=''
    expect_kernel 0 on 同构建日志
    [[ $RUN_BY_LOG == 1 ]] || fail 未使用日志
    ARCH=aarch64
    expect_kernel 3 warn 非x86额外补丁未知
    [[ ${CHECK_ROWS[*]} != *已修复* && $CHECK_MSG == *5b5d8f351dd9* ]] || fail "$CHECK_MSG"
    ARCH=x86_64; abbr='rc '; status='deinstall ok config-files'
    expect_kernel 1 danger 残留日志
    OS_ID=ubuntu; abbr='ii '; status='install ok installed'
    expect_kernel 3 warn Ubuntu未核实运行构建
    OS_ID=debian; KREL=4.3.0; build=unknown; ARCH=aarch64
    expect_kernel 0 on 早于影响范围
done
