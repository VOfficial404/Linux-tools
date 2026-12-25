#!/usr/bin/env bash
# 只抽取参数解析和公钥写入函数。业务入口、身份切换和权限均使用桩。
set -euo pipefail
cd -- "$(dirname -- "$0")/.."
sandbox=$(mktemp -d "$PWD/.args-keys.XXXXXXXX")
trap 'rm -rf -- "$sandbox"' EXIT
export TMPDIR="$sandbox" HOME="$sandbox/home"
printf() {
    if [[ ${fault:-} == write && ${2:-} == 'ssh-ed25519 MOCK-ONLY' ]]; then return 1; fi
    builtin printf "$@"
}
fail() { printf 'FAIL %s\n' "$*" >&2; exit 1; }
die() { exit 1; }
usage() { :; }
info() { :; }
source <(sed -n '/^parse_size() {/,/^}/p' src/swap.sh)
source <(sed -n '/^valid_hostname() {/,/^}/p' src/hostname.sh)

# 42 表示到达权限检查或环境检测。截断后不含任何业务函数或系统命令。
expect() {
    local expected=$1 rc=0
    shift
    (parse_args "$@") >/dev/null 2>&1 || rc=$?
    [[ $rc == "$expected" ]] || fail "$name 参数数量 $#，预期 $expected，实际 $rc"
}
for name in docker singbox ssh-keyonly cve-2026-98432 cve-2026-99288 hostname swap golong q ssh-check xanmod-kernel; do
    src=src/$name.sh
    case $name in
        golong|q|ssh-check) code=$(sed -n '/^(( \$# <= 1 /,/^(( \$# == 0 /p' "$src") ;;
        xanmod-kernel) code=$(sed -n '/^DIST_UPGRADE=0$/,/^esac$/p' "$src") ;;
        *) code=$(awk '/^main\(\) \{/ {p=1; next} p && (/\$EUID/ || /^    detect_env$/) {exit} p {print}' "$src") ;;
    esac
    [[ $code == *'--help'* && $code != *'ASSUME_YES=1'* && $code != *'main "$@"'* ]] || fail "$name 入口边界"
    eval "parse_args() {
$code
exit 42
}"
    expect 42
    expect 0 -h
    expect 0 --help
    expect 1 --help ''
    expect 1 -h extra
    expect 1 ''
    expect 1 --unsupported
    case $name in
        docker) options=(--install --uninstall) ;;
        singbox) options=(--install --link) ;;
        ssh-keyonly) options=(--status --restore) ;;
        cve-*) options=(--check --fix) ;;
        hostname) options=(Web-01.example); expect 1 bad_name ;;
        xanmod-kernel) options=(--dist-upgrade) ;;
        swap)
            options=(-r --remove)
            expect 42 --add 08 G
            expect 42 -a '089 mB'
            expect 42 --add 2G
            expect 42 -s 000
            expect 42 --swappiness 100
            expect 1 --add 2 '' G
            expect 1 --add 2G ''
            expect 1 -a ''
            expect 1 -a 2 B
            expect 1 -s ''
            expect 1 -s 101
            expect 1 --swappiness 10 '' ;;
        *) options=() ;;
    esac
    for option in "${options[@]}"; do
        expect 42 "$option"
        expect 1 "$option" ''
        expect 1 "$option" --extra
        expect 1 "$option" --dry-run
    done
done
builtin printf 'PASS 11 个脚本的参数校验\n'

source <(sed -n '/^write_authorized_key() (/,/^)/p; /^add_key() {/,/^}/p' src/ssh-keyonly.sh)
# 额外使用临时家目录和一次性测试公钥，直接验证 Linux 文件操作，不触碰任何系统账户。
if [[ $OSTYPE == linux* ]] && command -v ssh-keygen >/dev/null && command -v flock >/dev/null; then
    (
        umask 077
        demo=$sandbox/fixture-home
        command mkdir -m 700 -- "$demo"
        command ssh-keygen -q -t ed25519 -N '' -C fixture -f "$sandbox/fixture-key" </dev/null
        key=$(<"$sandbox/fixture-key.pub")
        command ssh-keygen -lf - <<<"$key" >/dev/null || fail '公钥标准输入校验'
        gid=$(id -g)
        file=$demo/.ssh/authorized_keys
        for expected in added duplicate; do
            result=$(write_authorized_key "$demo" "$EUID" "$gid" <<<"$key") || fail 'Linux 写入'
            [[ $result == "$expected" ]] || fail 'Linux 添加或去重'
            cmp -s "$file" "$sandbox/fixture-key.pub" || fail 'Linux 公钥内容'
            [[ $(command stat -c %a "$demo/.ssh") == 700 && $(command stat -c %a:%h "$file") == 600:1 ]] || fail 'Linux 权限'
            ! compgen -G "$demo/.ssh/.keys.*" >/dev/null || fail 'Linux 暂存残留'
        done
    )
    builtin printf 'PASS Linux 临时家目录中真实公钥写入、权限及去重\n'
fi
G_ARROW='' CYAN='' NC='' YELLOW=''
page() { :; }
current_user() { printf tester; }
ask_value() { printf tester; }
read_tty() { READ_LINE='ssh-ed25519 MOCK-ONLY'; }
getent() { printf 'tester:x:%s:123::%s:/bin/bash\n' "$EUID" "$HOME"; }
warn() { printf 'WARN\n'; }
ok() { printf 'SUCCESS\n'; }
info() { if [[ $* == *已经在* ]]; then printf 'DUPLICATE\n'; fi; }
# 执行实际传给子 shell 的函数文本，保留当前测试桩。
setpriv() (
    [[ $1 == "--reuid=$EUID" && $2 == --regid=123 && $3 == --clear-groups && $4 == --no-new-privs ]] || exit 1
    [[ $fault != identity ]] || exit 1
    shift 11
    local program=$1
    shift 2
    [[ $1 == "$HOME" ]] || exit 1
    eval "$program"
)
flock() { [[ $fault != lock ]]; }
ssh-keygen() {
    if [[ $2 == - ]]; then [[ $fault != input ]]; else [[ $fault != final ]]; fi
}
mkdir() { [[ $fault != mkdir ]] && command mkdir "$@"; }
chown() { [[ $1 == "$EUID:123" && $fault != "owner-${2##*/}" ]]; }
chmod() { [[ $fault != "mode-$1" ]]; }
stat() {
    case $2 in
        %u:%a) printf '%s:755' "$EUID" ;;
        %u) printf '%s' "$EUID" ;;
        %u:%g:%a) printf '%s:123:700' "$EUID" ;;
        %u:%h) command stat -c %u:%h "$3" ;;
        %u:%g:%a:%h)
            [[ $fault != "stat-${3##*/}" ]] || return 1
            printf '%s:123:600:1' "$EUID" ;;
        *) return 1 ;;
    esac
}
grep() { [[ $fault != grep ]] || return 2; command grep "$@"; }
tail() { [[ $fault != tail ]] && command tail "$@"; }
cat() { [[ $fault != copy ]] && command cat "$@"; }
mv() {
    [[ $fault != rename ]] && command mv "$@" || return 1
    if [[ $fault == corrupt && $3 == */new ]]; then printf 'damage\n' >> "$4"; fi
}
run_key() {
    local rc=0 out
    fault=$1
    out=$(add_key 2>&1) || rc=$?
    [[ $out != *MOCK-ONLY* ]] || fail '泄露输入'
    case $2 in
        added) [[ $rc == 0 && $out == *SUCCESS* ]] || fail '添加' ;;
        duplicate) [[ $rc == 0 && $out == *DUPLICATE* && $out != *SUCCESS* ]] || fail '去重' ;;
        fail) [[ $rc == 1 && $out == *WARN* && $out != *SUCCESS* && $out != *DUPLICATE* ]] || fail "$fault 误报" ;;
    esac
    ! compgen -G "$HOME/.ssh/.keys.*" >/dev/null || fail "$fault 临时文件残留"
}
fault=''
mkdir "$HOME"
file=$HOME/.ssh/authorized_keys
run_key mkdir fail
run_key final fail
[[ ! -e $file ]] || fail '新文件回滚'
run_key none added
printf 'ssh-ed25519 MOCK-ONLY\n' > "$sandbox/expected"
cmp -s "$sandbox/expected" "$file" || fail '新文件内容'
run_key none duplicate
run_key mode-600 fail
cmp -s "$sandbox/expected" "$file" || fail '重复追加'
printf 'ssh-ed25519 MOCK-ONLY' > "$file"
cp "$file" "$sandbox/expected"
run_key none duplicate
cmp -s "$sandbox/expected" "$file" || fail '重复输入改动末行'
printf 'previous' > "$sandbox/old"
cp "$sandbox/old" "$file"
for problem in input identity lock owner-. mode-700 copy grep tail write owner-new mode-600 stat-new rename corrupt stat-authorized_keys final; do
    run_key "$problem" fail
    cmp -s "$sandbox/old" "$file" || fail "$problem 原文件被改动"
done
run_key none added
printf 'previous\nssh-ed25519 MOCK-ONLY\n' > "$sandbox/expected"
cmp -s "$sandbox/expected" "$file" || fail '缺失换行'
rm -- "$file"
ln "$sandbox/old" "$file"
run_key hardlink fail
rm -- "$file"
mkdir "$file"
run_key directory fail
rmdir "$file"
if [[ $OSTYPE == linux* ]]; then
    mkfifo "$file"
    run_key fifo fail
    rm -- "$file"
    ln -s "$sandbox/old" "$file"
    run_key symlink fail
    rm -- "$file"
    rmdir "$HOME/.ssh"
    ln -s "$sandbox" "$HOME/.ssh"
    run_key linked-dir fail
fi
[[ $(cat "$sandbox/old") == previous ]] || fail '链接目标被改动'
printf 'PASS SSH 公钥添加、去重、权限、失败回滚和特殊文件\n'
