#!/usr/bin/env bash
# 只抽取待测片段，禁用外部命令，所有写入指向 /dev/null 或由函数模拟。
set -euo pipefail
cd "$(dirname "$0")/.."
for script in docker golong q singbox xanmod-kernel; do
    bash -n "Debian/$script.sh"
done

# 包括首次安装依赖时的更新，不能在部分软件源失败后使用旧索引继续安装。
awk '
    /(^|[[:space:]])apt[-_]get[[:space:]].*update([[:space:]]|$)/ {
        if ($0 !~ /apt[-_]get -o APT::Update::Error-Mode=any update([[:space:]]|$)/) {
            print FILENAME ":" FNR " 未严格检查 APT 索引更新" > "/dev/stderr"
            bad=1
        }
        seen++
    }
    END { if (!seen || bad) exit 1; print "APT 严格更新检查通过，共 " seen " 处" }
' Debian/*.sh

checksum=$(sed -n '/^expected=$(curl/,/die "校验和不匹配/p' Debian/golong.sh)
swap_go=$(sed -n '/^if \[\[ -e \$INSTALL_DIR\/go /,/^rm -rf -- "\$temp_dir\/previous"/p' Debian/golong.sh)
import_q=$(sed -n '/^import_gpg_key() {/,/^}/p' Debian/q.sh)
update_docker=$(sed -n '/^    apt_get -o APT::Update/,/^    apt_get install -y "${PACKAGES/p' Debian/docker.sh)
write_config=$(sed -n '/^    local tmp$/,/^    # 官方服务用/p' Debian/singbox.sh)
check_key=$(sed -n '/^if ! gpg --show-keys --with-colons/,/^fi$/p' Debian/xanmod-kernel.sh)
for part in "$checksum" "$swap_go" "$import_q" "$update_docker" "$write_config" "$check_key"; do
    [[ -n $part ]] || exit 1
done

source <(sed -n '/^resolve_go_version() {/,/^}/p' Debian/golong.sh)
PATH=/dev/null
step() { :; }
warn() { :; }
log_error() { :; }
die() { exit 17; }
# 在独立子 shell 中检查具体退出码，避免把命令缺失误判为预期失败。
expect() {
    local want=$1 got
    shift
    set +e
    (
        set -C
        case $1 in
            failed_update|failed_config) set +e ;; # 与 Docker、sing-box 的选项一致
            *) set -e ;;
        esac
        "$@"
    )
    got=$?
    set -e
    [[ $got == "$want" ]] || { printf 'FAIL %s (%s != %s)\n' "$1" "$got" "$want" >&2; exit 1; }
}

check_go_version() {
    local GO_VERSION=$1
    curl() { printf 'go1.24.0\n'; }
    head() { local line; read -r line; printf '%s' "$line"; }
    resolve_go_version
    [[ $GO_VERSION == "$2" ]]
}
for ver in '' latest LaTeSt; do expect 0 check_go_version "$ver" 1.24.0; done
for ver in 1.23.4 go1.23.4 GO1.23.4; do expect 0 check_go_version "$ver" 1.23.4; done
for ver in go golatest gogo1.23.4 1.23.4beta; do expect 17 check_go_version "$ver" ''; done

check_digest() {
    local url=unused package=archive temp_dir=. digest=$1
    curl() { printf '%s' "$digest"; }
    sha256sum() { local line; read -r line; [[ $line == "$digest  archive" ]]; }
    eval "$checksum"
}
printf -v hex '%064d' 0
expect 0 check_digest "$hex"
expect 17 check_digest "$hex"$'\nextra'
expect 17 check_digest "${hex:1}"

failed_swap() {
    local INSTALL_DIR=Debian GO_BIN=. temp_dir=stage
    # 用现有目录模拟 go 和 previous，检查恢复动作的顺序。
    local calls=0
    mv() {
        ((++calls))
        case $calls in
            1) [[ $3 == Debian/go && $4 == stage/previous ]] ;;
            2) return 1 ;;
            3) [[ $3 == stage/previous && $4 == Debian/go ]] ;;
        esac
    }
    die() { [[ $calls == 3 ]] && exit 19; exit 20; }
    local code=${swap_go//-e \$INSTALL_DIR\/go/-e Debian}
    eval "${code//-e \$temp_dir\/previous/-e Debian}"
}
expect 19 failed_swap

failed_dearmor() {
    local GPG_KEY_PATH=live GPG_KEY_URL=unused
    eval "$import_q"
    mktemp() { printf staged; }
    rm() { :; }
    curl() { :; }
    gpg() {
        [[ $1 == --show-keys ]] && return 0
        [[ $4 == staged ]] || exit 21
        return 22
    }
    import_gpg_key
}
expect 22 failed_dearmor

failed_update() {
    local SOURCE_LIST=unused conflicts=(old) PACKAGES=(new)
    apt_get() { [[ $* == '-o APT::Update::Error-Mode=any update -qq' ]] || exit 23; return 1; }
    eval "$update_docker"
}
expect 1 failed_update

failed_config() {
    local CONFIG_FILE=Debian/singbox.sh SB_DIR=Debian bak='' ib='[]'
    install() { :; }
    mktemp() { printf /dev/null; }
    cp() { return 1; }
    rm() { :; }
    jq() { exit 24; }
    mv() { exit 25; }
    eval "$write_config"
}
expect 1 failed_config

key_records() {
    local temp_key=unused record=$1
    gpg() { printf '%s\n' "$record"; }
    grep() { local line; read -r line; [[ $line =~ $1 ]]; }
    eval "$check_key"
}
expect 1 key_records 'sub:'
expect 0 key_records 'pub:'
printf 'installers OK\n'
