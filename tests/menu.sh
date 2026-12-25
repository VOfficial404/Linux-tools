#!/usr/bin/env bash
# 仅加载菜单函数及打包数据。测试不启动菜单，不连接网络，不读写真实的 /etc。
set -euo pipefail
cd -- "$(dirname -- "$0")/.."
work=$(mktemp -d "$PWD/.menu-test.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
trap 'printf "失败，菜单测试第 %s 行\n" "$LINENO" >&2' ERR
source <(sed -n '/^payload_fn() /,/^# 子脚本输出前后的分隔线/p' menu.sh)
source <(sed -n '/^motd_state_ready() /,/^do_motd() /{ /^do_motd() /!p; }' menu.sh)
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
source lib/log.sh
MOTD_STATE="$work/state" LT_LOG_DIR="$work/log"
lt_log_write() { logged=$2:$3; }
check_motd() {
    local expected=$1 logged='' rc=0
    shift
    lt_run motd.test "$@" || rc=$?
    [[ $logged == "$expected:$rc" ]]
    case $expected in
        failed|cancelled) [[ $rc == 1 ]] ;;
        *) [[ $rc == 0 ]] ;;
    esac
}
mkdir -p "$MOTD_DIR"
# Git Bash 的 NTFS 不保存 Unix 权限。只模拟私有记录的模式，Linux 直接检查实际权限。
if [[ $OSTYPE == msys* ]]; then
    mkdir "$MOTD_STATE"
    stat() {
        if [[ $2 == %a && $4 == "$MOTD_STATE" ]]; then printf '700\n'
        elif [[ $2 == %a && $4 == "$MOTD_STATE/"* ]]; then printf '600\n'
        else command stat "$@"; fi
    }
fi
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
logo=$MOTD_DIR/20-DSH mono=$MOTD_DIR/20-DSH-mono panel=$MOTD_DIR/25-sysinfo kernel=$MOTD_DIR/10-uname
printf logo > "$work/logo"
motd_install_file "$work/logo" "$logo"
( install() { return 1; }; require_failure motd_install_file "$work/test" "$logo" )
( mv() { [[ ${!#} != "$logo" ]] && command mv "$@"; }; require_failure motd_install_file "$work/test" "$logo" )
[[ $(cat "$logo") == logo ]]
motd_replace_logo "$work/test" "$mono"
[[ -s $mono && ! -e $logo && ! -e $MOTD_STATE/20-DSH ]]
motd_install_file "$work/test" "$panel"
motd_install_file "$work/test" "$panel"
( ask_yn() { return 1; }; check_motd cancelled motd_uninstall; [[ -s $panel ]] )
( rm() { [[ ${!#} != "$panel" ]] && command rm "$@"; }; check_motd failed motd_uninstall; [[ -f $panel && -f $MOTD_STATE/25-sysinfo ]] )
check_motd success motd_uninstall
( ok() { exit 1; }; check_motd skipped motd_uninstall; check_motd skipped remove_logos )
[[ $(cat "$MOTD_FILE") == original && ! -e $MOTD_BACKUP && -f $MOTD_DIR/20-DSH-custom && ! -e $mono && ! -e $panel ]]

# 同名旧文件即使内容相同也不能认领。更换、单独移除及卸载都保留。
printf logo > "$logo"
printf custom > "$panel"
check_motd skipped motd_replace_logo "$work/logo" "$logo"
check_motd skipped motd_install_file "$work/test" "$panel"
check_motd partial motd_replace_logo "$work/test" "$mono"
[[ -s $mono && -s $logo ]]
check_motd partial remove_logos
check_motd skipped motd_uninstall
[[ ! -e $mono && $(cat "$logo") == logo && $(cat "$panel") == custom ]]
rm -- "$logo" "$panel"
LT_LOG_RESULT=''
( motd_save() { return 1; }; require_failure motd_install_file "$work/test" "$panel"; [[ ! -e $panel ]] )
motd_install_file "$work/test" "$panel"
motd_install_file "$work/test" "$logo"
printf edited > "$logo"
printf edited > "$panel"
check_motd skipped motd_replace_logo "$work/test" "$logo"
check_motd skipped motd_install_file "$work/test" "$panel"
check_motd skipped motd_uninstall
motd_install_file "$work/test" "$mono"
check_motd partial motd_uninstall
[[ ! -e $mono ]]
[[ $(cat "$logo") == edited && $(cat "$panel") == edited ]]
rm -- "$logo" "$panel"
motd_uninstall

# 记录只作数据比较，损坏的记录不能授权删除或执行命令。
motd_install_file "$work/test" "$panel"
printf 'touch "%s"\n' "$work/executed" > "$MOTD_STATE/25-sysinfo"
check_motd skipped motd_uninstall
[[ ! -e $work/executed && -s $panel ]]
rm -- "$panel" "$MOTD_STATE/25-sysinfo"

if [[ $OSTYPE == linux* ]]; then
    [[ $(stat -c %a "$MOTD_STATE") == 700 ]]
    printf uname > "$kernel"
    chmod 640 "$kernel"
    motd_hide_default
    motd_uninstall
    [[ ! -e $MOTD_STATE/10-uname && $(stat -c %a "$kernel") == 640 ]]
    chmod 751 "$kernel"
    ( chmod() { return 1; }; require_failure motd_hide_default; [[ ! -e $MOTD_STATE/10-uname ]] )
    motd_hide_default
    motd_hide_default
    [[ $(stat -c %a "$kernel") == 640 && $(stat -c %a "$MOTD_STATE/10-uname") == 600 ]]
    ( chmod() { return 1; }; require_failure motd_uninstall; [[ -f $MOTD_STATE/10-uname ]] )
    motd_uninstall
    [[ $(stat -c %a "$kernel") == 751 && ! -e $MOTD_STATE/10-uname ]]
    motd_hide_default
    chmod 600 "$kernel"
    check_motd partial motd_uninstall
    [[ $(stat -c %a "$kernel") == 600 ]]
    chmod 640 "$kernel"
    printf edited > "$kernel"
    motd_install_file "$work/test" "$panel"
    chmod 700 "$panel"
    ln -s "$work/test" "$logo"
    check_motd skipped motd_install_file "$work/test" "$logo"
    check_motd skipped motd_uninstall
    [[ -L $logo && -s $work/test && $(stat -c %a "$panel") == 700 && $(stat -c %a "$kernel") == 640 ]]
    chmod 755 "$panel"
    ln "$panel" "$work/link"
    check_motd skipped motd_uninstall
    [[ $panel -ef $work/link ]]
    rm -- "$work/link"
    chmod 755 "$MOTD_STATE"
    require_failure motd_uninstall
    [[ -f $panel ]]
else
    printf '跳过 Linux 文件权限和链接检查\n'
fi

(
    source <(sed -n '/^ask_value() /,/^}/p; /^do_go() /,/^}/p' menu.sh)
    GOLANG=Debian/golong.sh RED='' YELLOW='' BADGE=''
    page() { :; }
    badge() { :; }
    status_go() { MENU_STATUS='off|未安装'; }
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
