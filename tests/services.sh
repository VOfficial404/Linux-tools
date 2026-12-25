#!/usr/bin/env bash
# 只抽取函数。卸载完全使用桩，配置仅操作独立临时目录。
set -euo pipefail
cd "$(dirname "$0")/.."
root=$(mktemp -d)
trap 'command rm -rf -- "$root"' EXIT
fail() { printf 'FAIL %s %s\n' "$scenario" "$*" >&2; exit 1; }
warn() { printf '%s\n' "$*" >> "$log"; }
info() { :; }
ok() { printf '%s\n' "$*" >> "$log"; }

removal_case() (
    local script=$1 scenario=$2 log=$root/log pkg action removed=0 stopped=0
    local SERVICE=sing-box SB_DIR=cfg INFO_FILE=nodes SOURCE_LIST=list KEYRING=key
    local COMPOSE_SHIM=Debian/docker.sh SHIM_MARK=SHIM_MARK
    local PACKAGES=(docker-ce containerd.io) EXTRA_PACKAGES=(docker-ce-rootless-extras)
    : > "$log"
    [[ $scenario != leftover* ]] || removed=1
    source lib/service.sh
    source <(sed -n '/^uninstall.*() {/,/^}/p' "Debian/$script.sh")
    if [[ $script == docker ]]; then pkg=docker-ce; action=uninstall_docker
    else pkg=sing-box-beta; action=uninstall; fi
    ask_yn() {
        [[ $2 == n ]] || fail default
        [[ $scenario != leftover_cancel && ( $1 != *删除* || ( $scenario != defaults && $scenario != leftover_keep ) ) ]]
    }
    dpkg-query() {
        [[ $scenario != query && ! ( $scenario == requery && $removed == 1 ) ]] || return 2
        printf 'containerd.io installed\n'
        if (( ! removed )) || [[ $scenario == remains ]]; then printf '%s installed\n' "$pkg"; fi
    }
    systemctl() {
        printf '%s\n' "$*" >> "$log"
        case $1 in
            show)
                if [[ $3 == LoadState ]]; then
                    [[ $scenario != load ]] || return 1
                    if [[ $scenario == missing || ( $scenario == leftover* && $scenario != leftover_service ) ]]; then printf not-found; else printf loaded; fi
                elif (( stopped )) && [[ $scenario != busy ]]; then printf inactive
                else printf active; fi ;;
            disable) [[ $scenario != stop ]] || return 1; stopped=1 ;;
            daemon-reload) [[ $scenario != reload ]] ;;
            *) fail systemctl ;;
        esac
    }
    if [[ $scenario != leftover* ]]; then docker() { [[ $scenario != ps ]]; }; fi
    grep() { [[ $scenario != shim_query ]] || return 2; [[ $scenario == shim ]]; }
    apt_get() {
        printf 'apt %s\n' "$*" >> "$log"
        [[ $* == "remove -y $pkg" ]] || fail packages
        [[ $scenario != apt ]] || return 1
        removed=1
    }
    rm() { printf 'rm %s\n' "$*" >> "$log"; [[ $scenario != delete && $scenario != shim ]]; }
    local rc=0 output LT_LOG_RESULT=''
    PATH=/dev/null
    "$action" || rc=$?
    if [[ $scenario == leftover_cancel || $scenario == leftover_keep ]]; then
        [[ $LT_LOG_RESULT == cancelled ]] || fail '拒绝残留清理未记录取消'
    else
        [[ -z $LT_LOG_RESULT ]] || fail '真实卸载或失败被记录为取消'
    fi
    output=$(<"$log")
    [[ $output != *containerd* ]] || fail shared
    case $scenario in
        leftover|leftover_cancel|leftover_keep)
            [[ $rc == 0 && $output != *'apt '* && $output != *disable* && $output != *卸载完成* ]] || fail leftovers
            if [[ $scenario == leftover ]]; then [[ $output == *'rm -f -- list key'* ]] || fail leftovers
            else [[ $output != *'rm '* ]] || fail kept; fi ;;
        defaults|missing|success)
            [[ $rc == 0 && $output == *卸载完成* && $removed == 1 ]] || fail success
            if [[ $scenario == defaults ]]; then [[ $output != *'rm '* ]] || fail defaults
            else [[ $output == *'rm -f -- list key'* ]] || fail cleanup; fi
            if [[ $scenario == missing ]]; then [[ $output != *disable* ]] || fail missing; fi ;;
        *)
            [[ $rc == 1 && $output != *卸载完成* ]] || fail status
            case $scenario in
                delete|shim) [[ $output == *'rm '* && ${output#*rm } != *'rm '* ]] || fail deletion ;;
                *) [[ $output != *'rm '* ]] || fail cleanup ;;
            esac
            case $scenario in
                query|load|stop|ps|shim_query|busy) [[ $output != *'apt '* ]] || fail premature ;;
            esac ;;
    esac
)
for script in docker singbox; do
    for scenario in query load stop busy apt requery remains reload delete defaults missing success leftover leftover_keep leftover_service leftover_cancel; do
        removal_case "$script" "$scenario"
    done
done
for scenario in ps shim_query shim; do removal_case docker "$scenario"; done

source <(sed -n '/^ask_port() {/,/^}/p; /^ask_password() {/,/^}/p; /^replace_file() {/,/^)/p' Debian/singbox.sh)
ask_value() { return 2; }
openssl() { exit 63; }
scenario=eof
for fn in ask_port ask_password; do
    rc=0
    "$fn" test 1234 >/dev/null || rc=$?
    [[ $rc == 2 ]] || fail "$fn"
done

# 两个协议的域名读取失败都必须在生成材料和提交前返回。
for scenario in 1 2; do
    (
        source <(sed -n '/^configure() {/,/^}/p' Debian/singbox.sh)
        G_ARROW='' DEFAULT_SNI=example.invalid MIN_VERSION=1
        sb_installed() { :; }
        sb_version() { printf 1; }
        dpkg() { :; }
        menu_reset() { :; }
        menu_item() { :; }
        menu_blank() { :; }
        menu_run() { MENU_CHOICE=$scenario; }
        page() { :; }
        section() { :; }
        ask_port() { printf 1234; }
        ask_password() { :; }
        jq() { exit 64; }
        sing-box() { exit 65; }
        apply_config() { exit 66; }
        PATH=/dev/null
        rc=0
        configure || rc=$?
        [[ $rc == 2 ]] || fail domain
    )
done

config_case() (
    local scenario=$1 base=$root/$1 log=$root/$1.log SERVICE=sing-box
    local SB_DIR=$base/config INFO_FILE=$base/nodes
    local CONFIG_FILE=$SB_DIR/config.json TLS_DIR=$SB_DIR/anytls/tls
    local files=("$CONFIG_FILE" "$INFO_FILE" "$TLS_DIR/server.key" "$TLS_DIR/server.crt")
    local file rc=0 restarts=0 initial_enabled=disabled state=active
    mkdir -p "$TLS_DIR"
    : > "$log"
    printf extra > "$SB_DIR/extra.json"
    if [[ $scenario == first ]]; then state=inactive
    else for file in "${files[@]}"; do printf 'old-%s' "${file##*/}" > "$file"; done; fi
    jq() { printf new; }
    protect() { [[ $scenario != protect ]]; }
    gen_cert() {
        printf new > "$2/server.key"
        printf new > "$2/server.crt"
        [[ $scenario != cert ]]
    }
    sleep() { :; }
    sing-box() {
        [[ $1 == check && $2 == -C && -f $3/config.json && -f $3/extra.json ]] || return 1
        if [[ $3 == "$SB_DIR" ]]; then
            printf 'live\n' >> "$log"
            [[ $scenario != live ]]
        else
            printf 'stage\n' >> "$log"
            [[ -f $3/../server.key && $scenario != check ]]
        fi
    }
    systemctl() {
        printf '%s\n' "$1" >> "$log"
        case $1 in
            show)
                [[ $scenario != query ]] || return 1
                if [[ $3 == ActiveState ]]; then printf '%s' "$state"; else printf '%s' "$initial_enabled"; fi ;;
            enable) [[ $scenario != enable ]] ;;
            disable) : ;;
            stop) state=inactive ;;
            restart)
                (( ++restarts ))
                [[ $scenario != recovery && ( $scenario != restart || $restarts != 1 ) ]] ;;
            is-active) [[ $restarts != 1 || ( $scenario != health && $scenario != first ) ]] ;;
            *) fail systemctl ;;
        esac
    }
    mv() {
        if [[ $scenario == info && ${!#} == "$INFO_FILE" && ! -f $base/fault ]]; then
            : > "$base/fault"
            return 1
        fi
        command mv "$@"
    }
    apply_config '[]' new example.invalid || rc=$?
    local output backups=("$CONFIG_FILE".bak.*) stages
    output=$(<"$log")
    stages=("$SB_DIR"/.stage.*)
    [[ ! -e ${stages[0]} ]] || fail stage
    if [[ $scenario == success ]]; then
        [[ $rc == 0 && $output == *stage*live*enable*restart*is-active* ]] || fail commit
    else
        [[ $rc == 1 ]] || fail status
    fi
    for file in "${files[@]}"; do
        case $scenario in
            first) [[ ! -e $file ]] || fail leftover ;;
            success) [[ $(<"$file") == new ]] || fail new ;;
            *) [[ $(<"$file") == "old-${file##*/}" ]] || fail restored ;;
        esac
    done
    case $scenario in
        cert|protect|check|query) [[ $output != *restart* && ! -e ${backups[0]} ]] || fail preflight ;;
        first) [[ $output == *disable*stop* ]] || fail inactive ;;
        *)
            for file in config.json info server.key server.crt; do
                [[ $(<"${backups[0]}/$file") == "old-${file/info/nodes}" ]] || fail backup
            done ;;
    esac
    case $scenario in
        info|live) [[ $output != *enable* ]] || fail premature ;;
        enable) [[ $output == *disable* && $output != *restart* ]] || fail enable ;;
        restart|health) [[ $output == *restart*disable*restart*is-active* ]] || fail recovery ;;
        recovery) [[ $output == *无法确认旧服务* ]] || fail warning ;;
    esac
)
for scenario in cert protect check query info live enable restart health recovery first success; do
    config_case "$scenario"
done
printf 'services OK\n'
