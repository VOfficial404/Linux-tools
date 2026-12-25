#!/usr/bin/env bash
# 只提取函数，不加载入口。所有文件读写限于本次临时目录。
set -euo pipefail
cd -- "$(dirname -- "$0")/.."
root=$PWD
sandbox=$(mktemp -d)
trap 'cd "$root"; rm -rf -- "$sandbox"' EXIT
cd "$sandbox"
load_fn() {
    local code
    code=$(awk -v name="$2" '
        index($0, name "() {") == 1 {show=1}
        show {print}
        /<<EOF/ {doc=1}
        /^EOF$/ {doc=0}
        show && !doc && /^}$/ {exit}' "$root/Debian/$1.sh")
    [[ -n $code ]] || exit 1
    code=${code//\/sys\/class\/net/mock_net}
    code=${code//\/proc\/sys/mock_proc}
    code=${code//\/etc\/sysctl/mock_etc}
    code=${code//\/run\/sysctl/mock_run}
    code=${code//\/usr\/lib\/sysctl/mock_lib}
    code=${code//\/bin\/sh/mock_sh}
    eval "$code"
}
fail() { printf 'FAIL %s\n' "$*" >&2; exit 1; }
reject() {
    successes=0; calls=''
    if "$@"; then fail "$* 应失败 ($fault)"; fi
    [[ $successes == 0 ]] || fail "$* 误报成功 ($fault)"
    if [[ $1 == remove_* && $fault == daemon-reload ]]; then
        [[ -s $UNIT_FILE ]] || fail 重载失败丢失单元文件
    fi
    printf 'PASS %s 拒绝或保留重试 (%s)\n' "$*" "$fault"
}
info() { :; }
warn() { :; }
step() { :; }
ok() { successes=$((successes + 1)); }
ask_yn() { return 0; }
systemctl() {
    calls+=" $1"
    if [[ $1 == is-active ]]; then [[ $active != none && $* == *"$active"* ]]; else [[ $fault != "$1" ]]; fi
}
sysctl() {
    if [[ $1 == -n ]]; then printf '1\n'; return; fi
    calls+=" $3"
    [[ $fault != sysctl ]] || return 1
    runtime=${3#*=}
}
nft() {
    calls+=" nft-$1"
    [[ $fault != "nft-$1" ]] || return 1
    case $1 in
        -f) loaded=1 ;;
        list) if (( loaded )); then echo "table ip $NFT_TABLE"; fi ;;
        delete) loaded=0 ;;
        *) return 1 ;;
    esac
}
ethtool() { calls+=" ethtool"; [[ $fault != ethtool ]]; }
mock_sh() { calls+=" script"; [[ $fault != script ]]; }
mv() { [[ $fault != "save-${!#}" ]] && command mv "$@"; }
rm() { [[ $fault != "rm-${!#}" ]] && command rm "$@"; }
DIM='' NC='' G_DOT='' G_ARROW='' fault='' active=none calls='' successes=0
CONF=managed.conf
SSHD=mock_sshd
mock_sshd() { [[ $1 == -t ]]; }
prep_sshd() { :; }
load_effective() { SSHD_T=stub; }
eff() { case $1 in passwordauthentication) echo "$password" ;; kbdinteractiveauthentication) echo "$kbd" ;; *) echo yes ;; esac; }
yn_badge() { BADGE=$1; }
badge() { BADGE=$1; }
kv() { KV=$2; }
for fn in reload_ssh restore_login status_rows; do load_fn ssh-keyonly "$fn"; done
printf 'original\n' > "$CONF"
password=no; kbd=no
reject restore_login
[[ $(cat "$CONF") == original ]] || fail SSH回滚
status_rows
[[ ${STATUS_ROWS[*]} == *未检测到* ]] || fail SSH状态
active=ssh.service
for pair in 'yes no' 'no yes' 'no no'; do
    read -r password kbd <<<"$pair"
    status_rows
    if [[ $pair == 'no no' ]]; then [[ ${STATUS_ROWS[*]} == *'on|'* ]]; else [[ ${STATUS_ROWS[*]} == *'warn|'* ]]; fi || fail "$pair"
done
fault=reload; reject restore_login
[[ $(cat "$CONF") == original ]] || fail 重载回滚
active=ssh.socket; fault=''; restore_login
[[ ! -e $CONF ]] || fail 套接字恢复

CVE=mock; SYSCTL_FILE=setting; UNIT_FILE=unit; UNIT_NAME=mock.service
STATE_DIR=state; RXQ_STATE=state/record; RXQ_SCRIPT=state/script; CONTAINER=''
for fn in save_config remove_unit apply_syncookies remove_syncookies apply_rxq run_rxq remove_rxq remove_mitigation; do load_fn cve-2026-99288 "$fn"; done
syncookies_value() { echo "$runtime"; }
other_netns() { NS_PIDS=(); }
eval_exposure() { EXPOSE=no; }
nic_list() { echo eth0; }
rx_count() { RXN=4; }
channels() { CH_COMBINED=4; CH_RX=''; }
runtime=2; fault=save-setting; reject apply_syncookies
[[ $runtime == 2 && ! -e $SYSCTL_FILE ]] || fail 保存失败
fault=sysctl; reject apply_syncookies
[[ $runtime == 2 ]] && grep -Fxq '# 原值: 2' "$SYSCTL_FILE" || fail 应用失败丢失原值
fault=''; apply_syncookies; apply_syncookies
[[ $runtime == 0 ]] && grep -Fxq '# 原值: 2' "$SYSCTL_FILE" || fail 重复覆盖原值
fault=sysctl; reject remove_mitigation
[[ $runtime == 0 && -f $SYSCTL_FILE ]] || fail 丢失原值
fault=rm-setting; reject remove_syncookies
fault=''; remove_syncookies
[[ $runtime == 2 && ! -e $SYSCTL_FILE ]] || fail 恢复原值
echo '# 原值: x' > "$SYSCTL_FILE"
reject remove_syncookies
[[ -f $SYSCTL_FILE && -z $calls ]] || fail 损坏记录
rm "$SYSCTL_FILE"
qdir=mock_net/eth0/queues/rx-0
mkdir -p "$qdir" mock_proc/net/core
echo ff > "$qdir/rps_cpus"; echo 8 > "$qdir/rps_flow_cnt"; echo 16 > mock_proc/net/core/rps_sock_flow_entries
fault=save-state/record; reject apply_rxq
[[ ! -e $RXQ_STATE && -z $calls ]] || fail 未保存先执行
for fault in script save-unit daemon-reload enable; do
    reject apply_rxq
    [[ -s $RXQ_STATE && -s $RXQ_SCRIPT ]] || fail 队列记录
    if [[ $fault == daemon-reload && $calls == *enable* ]]; then fail 重载失败仍启用; fi
done
fault=''; apply_rxq
cp "$RXQ_STATE" original
fault=ethtool; reject remove_rxq
[[ $calls == ' ethtool' ]] || fail 恢复失败仍清理
fault=missing-queue
mv "$qdir" missing
reject remove_rxq 2>/dev/null
[[ $calls == ' ethtool' && -f $UNIT_FILE ]] || fail 队列写回失败仍清理
mv missing "$qdir"
echo 0 > "$qdir/rps_cpus"; echo 0 > "$qdir/rps_flow_cnt"; echo 0 > mock_proc/net/core/rps_sock_flow_entries
for fault in disable daemon-reload rm-state/script; do
    reject remove_rxq
    cmp original "$RXQ_STATE" && [[ -s $RXQ_SCRIPT ]] || fail 队列清理
done
fault=''; remove_rxq
[[ $(<"$qdir/rps_cpus") == ff && $(<"$qdir/rps_flow_cnt") == 8 && $(<mock_proc/net/core/rps_sock_flow_entries) == 16 ]] || fail 队列原值
[[ ! -e $RXQ_STATE && ! -e $RXQ_SCRIPT && ! -e $UNIT_FILE ]] || fail 队列重试

NFT_FILE=rules/mock.nft; NFT_TABLE=mock; loaded=0
for fn in save_config remove_unit apply_mitigation migrate_record_valid remove_mitigation; do load_fn cve-2026-98432 "$fn"; done
for fault in save-rules/mock.nft nft--f save-unit daemon-reload enable; do
    reject apply_mitigation
    [[ ! -e $SYSCTL_FILE ]] || fail 持久化失败仍写设置
done
runtime=1; fault=save-setting; reject apply_mitigation
[[ $runtime == 1 && ! -e $SYSCTL_FILE ]] || fail 请求迁移保存失败
fault=sysctl; reject apply_mitigation
[[ $runtime == 1 ]] && grep -Fxq '# 原值: 1' "$SYSCTL_FILE" || fail 请求迁移原值
fault=''; apply_mitigation
[[ $runtime == 0 && $loaded == 1 ]] || fail 规则应用
for fault in sysctl disable nft-list nft-delete daemon-reload; do
    reject remove_mitigation
    [[ -f $SYSCTL_FILE && -f $NFT_FILE ]] || fail 规则记录
    if [[ $fault == sysctl && $calls == *disable* ]]; then fail 请求迁移恢复失败仍清理; fi
done
fault=''; remove_mitigation
[[ $runtime == 1 && $loaded == 0 && ! -e $SYSCTL_FILE && ! -e $NFT_FILE && ! -e $UNIT_FILE ]] || fail 规则重试
printf '# 由 Linux-tools cve-2026-98432.sh 生成\nnet.ipv4.tcp_migrate_req = 0\n' > "$SYSCTL_FILE"
runtime=0; remove_mitigation
[[ $runtime == 1 && ! -e $SYSCTL_FILE ]] || fail 旧版恢复
printf 'PASS 隔离恢复回归\n'
