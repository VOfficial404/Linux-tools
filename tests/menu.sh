#!/usr/bin/env bash
# 仅加载菜单函数及打包数据。测试不启动菜单，不连接网络，不读写真实的 /etc。
set -euo pipefail
cd -- "$(dirname -- "$0")/.."
work=$(mktemp -d "$PWD/.menu-test.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
trap 'printf "失败，菜单测试第 %s 行\n" "$LINENO" >&2' ERR
source <(sed -n '/^payload_fn() /,/^# 子脚本输出前后的分隔线/p; /^remove_logos() /,/^do_motd() /{ /^do_motd() /!p; }' menu.sh)
warn() { :; }
info() { :; }
ok() { :; }
ask_yn() { return 0; }
require_failure() { if "$@"; then printf '未按预期拒绝 %s\n' "$1" >&2; exit 1; fi; }
WORK_DIR="$work/cache"
BASE_DIR="$work/local"
CLEAR=Debian/clear.sh
REPO_RAW=https://example.invalid
DIM='' NC='' BUNDLED=0
declare -A MOTD_URL=()
mkdir -p "$BASE_DIR/Debian" "$WORK_DIR"
printf 'local\n' > "$BASE_DIR/$CLEAR"
[[ $(fetch_script "$CLEAR") == "$BASE_DIR/$CLEAR" ]]
curl() {
    while (( $# )) && [[ $1 != -o ]]; do shift; done
    [[ $# -ge 2 ]] || return 1
    printf '%s\n' "$sample" > "$2"
    return "$status"
}
status=0 sample='<html>error</html>'
require_failure download "$REPO_RAW/page" "$work/test"
sample=$'#!/bin/bash\nif true; then'
require_failure download "$REPO_RAW/bad" "$work/test" 2>/dev/null
sample=$'#!/bin/bash\ntrue'
require_failure download http://example.invalid/unsafe "$work/test"
status=1
require_failure download "$REPO_RAW/partial" "$work/test"
[[ ! -e $work/test && ! -e $work/test.part ]]
status=0
download "$REPO_RAW/test" "$work/test"
[[ $(cat "$work/test") == "$sample" ]]

# 模拟仅安装 Wget 的机器，直链可用，跳转失败不替换已有文件。
(
    command() {
        if [[ $1 == -v && $2 == curl ]]; then return 1; fi
        builtin command "$@"
    }
    wget() {
        [[ " $* " == *' --max-redirect=0 '* && " $* " == *' --no-config '* ]] || return 2
        while (( $# )) && [[ $1 != -O ]]; do shift; done
        [[ $# -ge 2 ]] || return 1
        printf '%s\n' "$sample" > "$2"
        return "$status"
    }
    download "$REPO_RAW/direct" "$work/wget"
    sample=$'#!/bin/bash\nfalse' status=8
    require_failure download "$REPO_RAW/redirect" "$work/wget"
    [[ ! -e $work/wget.part ]] && cmp -- "$work/test" "$work/wget"
)

# 只提取构建生成的函数定义，不执行任何一个子脚本。
source <(sed -n '/^BUNDLED=1$/,/^# @@LT_PAYLOADS_END@@$/p' linux-tools.sh)
[[ $BUNDLED == 1 && $(script_source) == 整合版内置 ]]
count=0
for rel in Debian/*.sh ssh-check.sh update-motd/20-DSH{,-32,-mono,-mono-32} update-motd/25-sysinfo; do
    path=$(fetch_script "$rel")
    [[ $path == "$WORK_DIR/$rel" ]]
    cmp -- "$rel" "$path"
    ((++count))
done
require_failure fetch_script Debian/missing.sh
[[ $count == $(grep -c '^payload_.*() {$' linux-tools.sh) ]]
printf '整合版逐文件比对通过，共 %d 个\n' "$count"

MOTD_DIR="$work/motd.d" MOTD_FILE="$work/motd" MOTD_BACKUP="$work/motd.bak"
mkdir -p "$MOTD_DIR"
printf original > "$MOTD_FILE"
( cp() { return 1; }; require_failure motd_hide_default )
[[ $(cat "$MOTD_FILE") == original && ! -e $MOTD_BACKUP ]]
motd_hide_default
[[ ! -s $MOTD_FILE && $(cat "$MOTD_BACKUP") == original ]]
printf custom > "$MOTD_FILE"
require_failure motd_hide_default
require_failure motd_uninstall
[[ $(cat "$MOTD_FILE") == custom && $(cat "$MOTD_BACKUP") == original ]]
: > "$MOTD_FILE"
printf keep > "$MOTD_DIR/20-DSH-custom"
printf logo > "$MOTD_DIR/20-DSH"
( install() { return 1; }; require_failure motd_install_file "$work/test" "$MOTD_DIR/20-DSH" )
[[ $(cat "$MOTD_DIR/20-DSH") == logo ]]
motd_install_file "$work/test" "$MOTD_DIR/20-DSH-mono"
remove_logos "$MOTD_DIR/20-DSH-mono"
[[ -s $MOTD_DIR/20-DSH-mono && ! -e $MOTD_DIR/20-DSH ]]
motd_uninstall
[[ $(cat "$MOTD_FILE") == original && ! -e $MOTD_BACKUP && -f $MOTD_DIR/20-DSH-custom && ! -e $MOTD_DIR/20-DSH-mono ]]

(
    source <(sed -n '/^ask_value() /,/^}/p; /^do_go() /,/^}/p' menu.sh)
    GOLANG=Debian/golong.sh RED='' YELLOW='' BADGE=''
    page() { :; }
    badge() { :; }
    status_go() { :; }
    pause() { :; }
    read_tty() { IFS= read -r READ_LINE; }
    run_script() { [[ $1 == "GO_VERSION=$expected" && $2 == "$GOLANG" ]]; }
    expected=''
    do_go <<<$'LaTeSt\n1.23.4'
    expected=1.23.4
    for ver in 1.23.4 go1.23.4 GO1.23.4; do
        do_go <<<"$ver"
    done
    do_go <<<$'golatest\n1.23.4' 2>/dev/null
) >/dev/null

source <(sed -n '/^memsw_delta() /,/^}/p' update-motd/25-sysinfo)
[[ $(memsw_delta 1024 1024) == 0 && $(memsw_delta 620 600) == 20 ]]
[[ $(memsw_delta 600 620) == 0 && -z $(memsw_delta '' 100) ]]
source <(sed -n '/^ask_yn() /,/^}/p; /^ask_value() /,/^}/p' lib/input.sh)
source <(sed -n '/^ssh_config_status() /,/^}/p; /^read_args() /,/^}/p' menu.sh)
[[ $(ssh_config_status <<<$'passwordauthentication no\nkbdinteractiveauthentication yes\nusepam yes') == warn* ]]
[[ $(ssh_config_status <<<$'passwordauthentication no\nkbdinteractiveauthentication no') == on* ]]
[[ $(ssh_config_status <<<'passwordauthentication no') == info* ]]
[[ $(ssh_config_status <<<'passwordauthentication yes') == warn* ]]
HAVE_TTY=1 ASSUME_YES=0 YELLOW=''
read_tty() { return 1; }
require_failure ask_yn test y
rc=0; value=$(ask_value test 1 '^[0-3]$') || rc=$?
[[ $rc == 2 && -z $value ]]
require_failure read_args test
read_tty() { READ_LINE=''; }
ask_yn test y
require_failure ask_yn test n
printf '菜单、下载、登录面板和输入边界测试通过\n'
