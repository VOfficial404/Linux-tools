#!/usr/bin/env bash
# 只运行隔离后的函数和 XanMod 安装前半段。所有文件及命令记录限于临时目录。
set -euo pipefail
cd -- "$(dirname -- "$0")/.."
sandbox=$(mktemp -d "$PWD/.swap-tests.XXXXXXXX")
trap 'rm -rf -- "$sandbox"' EXIT
export TMPDIR="$sandbox"
for script in Debian/{swap,xanmod-kernel}.sh; do
    sed -n '/^# >>> lib\/swap.sh >>>$/,/^# <<< lib\/swap.sh <<<$/p' "$script" | cmp - lib/swap.sh
done
swap_code=$(sed -n '/^human_mb()/,/^main() {/p' Debian/swap.sh | sed '$d')
xan=$(sed '/^# 处理 XanMod GPG 密钥/,$d' Debian/xanmod-kernel.sh)
[[ $xan == *'dist-upgrade -y'* && $xan != *wget\ -qO* && $xan != *'keyring_path='* ]]
cd "$sandbox"
swap_code=${swap_code//\/etc\/fstab/fstab}
swap_code=${swap_code//\/etc\//etc/}
swap_code=${swap_code//\/proc\//proc/}
xan=${xan//\/etc\//etc/}
xan=${xan//\/proc\//proc/}
xan=${xan//\/dev\/tty/\/dev\/null}
xan=${xan//SWAPFILE=\/swapfile/SWAPFILE=swapfile}
xan=${xan/'DIST_UPGRADE=0'/'DIST_UPGRADE=0; HAVE_TTY=$tty; TUI=0; read_tty() { IFS= read -r READ_LINE; }; detect_container() { CONTAINER=""; }'}
mkdir etc proc
printf 'ID=debian\nVERSION_CODENAME=bookworm\nPRETTY_NAME=Debian\n' > etc/os-release
printf 'flags : test\n' > proc/cpuinfo
: > etc/fstab
: > fstab
: > calls
SWAPFILE=swapfile SYSCTL_FILE=settings CONTAINER=''
DIM='' NC='' G_ARROW='' BOLD='' KV=''
eval "$swap_code"
warn() { printf '%s\n' "$*" >&2; }
info() { :; }
step() { :; }
page() { :; }
kv() { :; }
ok() { echo success >> calls; }
ask_yn() { return 1; }
ask_value() { return 2; }
findmnt() { echo ext4; }
df() { printf 'header\nfs 9999 0 9999\n'; }
stty() { echo '24 80'; }
id() { echo root-check >> calls; echo 0; }
apt-get() { echo "apt $*" >> calls; }
blkid() { echo swap; [[ $fault != signature ]]; }
mem_mb() {
    [[ $fault != empty_mem ]] || return 0
    echo 256
    [[ $fault != memory ]]
}
swapon() {
    case $* in
        *NAME,USED*)
            case $fault in
                missing) return 0 ;;
                malformed) echo 'swapfile x' ;;
                low) echo 'swapfile 268435457' ;;
                *) echo 'swapfile 0' ;;
            esac
            [[ $fault != usage ]] ;;
        *NAME*)
            [[ ! -e active ]] || echo swapfile
            [[ $fault != probe ]] ;;
        --show) return 0 ;;
        swapfile)
            echo "enable $(<swapfile)" >> calls
            if [[ $fault == enable && $(<swapfile) != original ]]; then return 1; fi
            : > active ;;
        *) return 90 ;;
    esac
}
swapoff() { echo off >> calls; [[ $fault != off ]] || return 1; rm -f active; }
fallocate() { echo allocate >> calls; [[ $fault != allocate ]] || return 1; printf new > "${!#}"; }
dd() { echo dd >> calls; [[ $fault != allocate ]] || return 1; printf new > "${2#of=}"; }
chmod() { echo chmod >> calls; [[ $fault != chmod ]]; }
mkswap() { echo format >> calls; [[ $fault != format ]]; }
sysctl() { echo sysctl >> calls; [[ $fault != runtime ]]; }
mv() { [[ $fault != persist || ${!#} != settings ]] || return 1; command mv "$@"; }
expect_failure() {
    local rc=0
    : > calls
    "$@" > output 2> errors || rc=$?
    [[ $rc == 1 && -s errors ]] && ! grep -q success calls || { echo "FAIL $fault $*"; cat calls errors; exit 1; }
    printf 'PASS %s %s\n' "$fault" "$*"
}
printf original > swapfile
: > active
for fault in probe usage missing malformed memory empty_mem low off; do
    expect_failure remove_swapfile
    [[ -e active && $(<swapfile) == original && ! -s fstab ]]
    [[ $fault == off || ! -s calls ]]
done
for fault in probe allocate chmod format enable; do
    expect_failure add_swap 128
    [[ -e active && $(<swapfile) == original && ! -s fstab ]]
    if [[ $fault == enable ]]; then
        grep -qx 'enable original' calls
    else
        ! grep -qx off calls || exit 1
    fi
    if [[ $fault == chmod ]]; then ! grep -qx format calls || exit 1; fi
done
# 新文件已经启用才遇到持久化失败。安全时切回旧文件，不安全时必须同时保留两份。
(
    fstab_add_swapfile() { return 1; }
    fault=save_after_enable
    expect_failure add_swap 128
    [[ -e active && $(<swapfile) == original && ! -s fstab ]]
    grep -qx 'enable original' calls
    swapoff() { [[ $(<swapfile) == original ]] || return 1; rm -f active; }
    fault=save_and_stop
    expect_failure add_swap 128
    [[ -e active && $(<swapfile) == new ]]
    files=(swapfile.tmp.*/old)
    [[ ${#files[@]} == 1 && $(<"${files[0]}") == original ]]
    grep -qF "${files[0]}" errors
    command mv -f -- "${files[0]}" swapfile
    rmdir -- "${files[0]%/old}"
)
rm active
fault=signature
expect_failure remove_swapfile
[[ $(<swapfile) == original ]]
printf prior > settings
for fault in chmod runtime persist; do
    expect_failure set_swappiness 08
    [[ $(<settings) == prior ]]
    ! compgen -G 'settings.tmp.*' || exit 1
    if [[ $fault == persist ]]; then grep -q '临时' errors && grep -q sysctl calls || exit 1; fi
done
fault=unsafe_target
SYSCTL_FILE=etc
expect_failure set_swappiness 08
[[ ! -s calls ]]
SYSCTL_FILE=settings
if MSYS=winsymlinks:nativestrict ln -s settings linked 2>/dev/null && [[ -L linked ]]; then
    SYSCTL_FILE=linked
    expect_failure set_swappiness 08
    [[ ! -s calls && -L linked && $(<settings) == prior ]]
    SYSCTL_FILE=settings
fi
fault=none
printf staged > staged
if swap_publish staged; then exit 1; fi
[[ $(<staged) == staged && $(<swapfile) == original ]]
set_swappiness 08
grep -qx 'vm.swappiness = 8' settings
for fn in interactive_add interactive_swappiness; do
    : > calls
    rc=0
    "$fn" > output 2> errors || rc=$?
    [[ $rc == 2 && ! -s calls ]]
done
run_xan() {
    local expected=$1 input=$2 rc
    shift 2
    : > calls
    set +e
    (set -e; eval "$xan") < "$input" > output 2> errors
    rc=$?
    set -e
    [[ $rc == "$expected" ]] || { cat output errors calls; exit 1; }
    printf 'PASS XanMod %s %s %s rc=%s\n' "$fault" "$input" "$*" "$rc"
}
tty=0
run_xan 0 /dev/null --help
[[ ! -s calls ]]
run_xan 1 /dev/null --unknown
[[ ! -s calls ]]
run_xan 1 /dev/null
[[ ! -s calls ]]
tty=1
printf '0\n' > cancel
printf '\n' > default
for input in /dev/null cancel; do
    run_xan 0 "$input" --dist-upgrade
    [[ $(<calls) == root-check ]]
done
run_xan 1 default
grep -q '已存在，已保留' errors
[[ $(<calls) == root-check && $(<swapfile) == original ]]
rm swapfile
for fault in probe chmod; do
    run_xan 1 default
    [[ ! -e swapfile && ! -s etc/fstab ]]
    if [[ $fault == probe ]]; then
        grep -q '查询 SWAP 失败' errors
        [[ $(<calls) == root-check ]]
    else
        grep -qx chmod calls
        grep -q '创建 SWAP 失败' errors
    fi
    ! grep -Eq 'apt |format|enable' calls || exit 1
done
fault=none
run_xan 0 default
[[ -e active && $(<swapfile) == new ]]
grep -qx 'swapfile none swap sw 0 0' etc/fstab
grep -q '^apt install' calls
! grep -q dist-upgrade calls || exit 1
run_xan 0 default --dist-upgrade
grep -q 'dist-upgrade -y' calls
! grep -q allocate calls || exit 1
printf 'PASS Swap 隔离测试\n'
