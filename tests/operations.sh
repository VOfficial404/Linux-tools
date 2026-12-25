#!/usr/bin/env bash
# 日志写入真实临时目录。业务、网络、身份和清理均使用桩，绝不读写系统日志。
set -euo pipefail
cd -- "$(dirname -- "$0")/.."
sandbox=$(mktemp -d "$PWD/.operations.XXXXXXXX")
trap 'rm -rf -- "$sandbox"' EXIT
fail() { printf 'FAIL 操作日志 · %s\n' "$*" >&2; exit 1; }
export LT_LOG_DIR="$sandbox/unsafe"
source lib/log.sh
[[ $LT_LOG_DIR == /var/log/linux-tools ]] || fail '环境变量改变写入位置'
LT_LOG_DIR=$sandbox/linux-tools
file=$LT_LOG_DIR/operations.log
umask_before=$(umask)
if [[ $OSTYPE != linux* ]]; then
    # Git Bash 的挂载权限并非 POSIX。真正的权限、链接和特殊文件另在 Linux 验证。
    stat() {
        case $2 in
            %a) printf '700' ;;
            %a:%h) printf '600:1' ;;
            *) command stat "$@" ;;
        esac
    }
fi
lt_log_finish 0
[[ ! -e $LT_LOG_DIR ]] || fail '未执行操作时创建了日志'
private_output() { printf 'private-output %s\n' "$1"; printf 'private-error\n' >&2; return "$2"; }
rc=0
lt_run ssh.add-key private_output $'private-argument\naction=fake' 23 >"$sandbox/out" 2>"$sandbox/err" || rc=$?
[[ $rc == 23 && $(<"$sandbox/err") == private-error && $(<"$sandbox/out") == *private-argument* ]] || fail '业务输出或退出码被改变'
[[ -f $file && $(umask) == "$umask_before" ]] || fail '未创建日志或 umask 泄漏'
lt_run docker.install true
rc=0
lt_run swap.remove private_output private-input 130 >/dev/null 2>&1 || rc=$?
[[ $rc == 130 ]] || fail '中断退出码'
lt_log_finish 0
cancel() { LT_LOG_RESULT=cancelled; }
lt_run docker.uninstall cancel
rc=0
( trap 'lt_log_finish "$?"' EXIT; lt_log_begin go.install; exit 17 ) || rc=$?
[[ $rc == 17 ]] || fail 'EXIT 吞掉失败'
mapfile -t lines < "$file"
[[ ${#lines[@]} == 5 && ${lines[0]} == *' action=ssh.add-key result=failed rc=23 '* &&
    ${lines[1]} == *' action=docker.install result=success rc=0 '* &&
    ${lines[2]} == *' action=swap.remove result=interrupted rc=130 '* &&
    ${lines[3]} == *' action=docker.uninstall result=cancelled rc=0 '* &&
    ${lines[4]} == *' action=go.install result=failed rc=17 '* ]] || fail '状态、顺序或重复计数'
pattern='^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z action=[a-z0-9.-]+ result=[a-z]+ rc=[0-9]+ elapsed_s=[0-9]+$'
for line in "${lines[@]}"; do [[ $line =~ $pattern && $line != *private* ]] || fail '记录格式或敏感信息'; done
printf 'PASS 日志追加、时间与耗时、异常退出、脱敏、取消及中断\n'
(
    LT_LOG_DIR=$sandbox/bad
    mkdir "$LT_LOG_DIR"
    mkdir "$LT_LOG_DIR/operations.log"
    rc=0
    { lt_run docker.install true; lt_run docker.install false || rc=$?; } 2>"$sandbox/warnings"
    [[ $rc == 1 && $(grep -c '操作日志写入失败' "$sandbox/warnings") == 1 ]] || fail '日志失败干扰业务或重复警告'
    LT_LOG_DIR=$sandbox/invalid
    lt_run $'fake\nnew' true
    [[ ! -e $LT_LOG_DIR ]] || fail '操作名注入'
)
if [[ $OSTYPE == linux* ]]; then
    [[ $(stat -c %a "$LT_LOG_DIR") == 700 && $(stat -c %a:%h "$file") == 600:1 ]] || fail '权限'
    (
        ref=$sandbox/original
        cp "$file" "$ref"
        chmod 644 "$file"
        lt_run ssh.restore true 2>/dev/null
        cmp "$ref" "$file"
        chmod 600 "$file"
        chmod 755 "$LT_LOG_DIR"
        lt_run ssh.restore true
        cmp "$ref" "$file"
        chmod 700 "$LT_LOG_DIR"
        mv "$file" "$sandbox/target"
        ln -s "$sandbox/target" "$file"
        lt_run ssh.restore true
        rm -- "$file"
        ln "$sandbox/target" "$file"
        lt_run ssh.restore true
        rm -- "$file"
        mkfifo "$file"
        lt_run ssh.restore true
        rm -- "$file"
        mv "$sandbox/target" "$file"
        ln -s "$LT_LOG_DIR" "$sandbox/link"
        LT_LOG_DIR=$sandbox/link
        lt_run ssh.restore true
        cmp "$ref" "$file"
    )
    printf 'PASS Linux 实际权限、宽松权限拒写、软硬链接及 FIFO 保护\n'
fi
printf 'PASS 日志写入失败保留业务结果，非法操作名拒写\n'
(
    source <(sed -n '/^run_step() {/,/^}/p' Debian/clear.sh)
    CYAN='' NC='' G_SEL='' BOLD=''
    step_test() { STEP_SKIPPED=1; }
    info() { :; }; ok() { :; }; warn() { :; }
    DRY_RUN=1
    before=$(<"$file")
    run_step test step_test >/dev/null
    [[ $(<"$file") == "$before" ]] || fail '预演写入日志'
    DRY_RUN=0
    run_step test step_test >/dev/null
    [[ $(tail -1 "$file") == *'action=clear.test result=skipped rc=0 '* ]] || fail '跳过误报成功'
    step_test() { STEP_SKIPPED=1; LT_LOG_RESULT=cancelled; }
    run_step test step_test >/dev/null
    [[ $(tail -1 "$file") == *'action=clear.test result=cancelled rc=0 '* ]] || fail '清理主动取消被跳过结果覆盖'
    # 从发布文件取出两组 find 参数，只替换搜索根目录，验证最终的匹配结果。
    source <(sed -n '/^ROTATED_FIND=(/,+1p; /^ACTIVE_LOG_FIND=(/,+1p' Debian/clear.sh)
    [[ ${ROTATED_FIND[0]} == /var/log && ${ACTIVE_LOG_FIND[0]} == /var/log ]] || fail '清理根目录'
    ROTATED_FIND[0]=$sandbox ACTIVE_LOG_FIND[0]=$sandbox
    printf 'demo\n' > "$sandbox/other.log"
    cp "$sandbox/other.log" "$sandbox/other.log.1"
    cp "$sandbox/other.log" "$file.1"
    [[ $(find "${ACTIVE_LOG_FIND[@]}" -print) == "$sandbox/other.log" ]] || fail '截断范围'
    [[ $(find "${ROTATED_FIND[@]}" -print) == "$sandbox/other.log.1" ]] || fail '轮转清理范围'
)
printf 'PASS 预演零写入、跳过状态和两种清理均排除工具日志\n'
(
    source <(sed -n '/^do_nodequality() {/,/^}/p; /^has_arg() {/,/^}/p' menu.sh)
    YELLOW='' G_WARN='' NC='' NODEQUALITY_URL='local' ARGS=()
    menu_reset() { :; }; menu_item() { :; }; info() { :; }; warn() { :; }; pause() { :; }
    preset_menu() { ARGS=(private-argument); }
    fetch_remote() { printf 'local'; }
    run_remote() { return 1; }
    ask_yn() { return 1; }
    before=$(<"$file")
    do_nodequality
    [[ $(<"$file") == "$before" ]] || fail '未确认上传就记录已执行'
    ask_yn() { return 0; }
    do_nodequality || :
    [[ $(tail -1 "$file") == *' action=network.nodequality result=finished rc=1 '* && $(<"$file") != *private* ]] || fail '第三方退出码被误判或参数泄漏'
)
printf 'PASS 网络测试默认取消，NodeQuality 保留原退出码且不推断结果\n'
(
    source <(sed -n '/^run_script() {/,/^}/p' menu.sh)
    SSH_CHECK=ssh-check.sh
    fetch_script() { return 1; }
    before=$(<"$file")
    run_script Debian/clear.sh --dry-run || [[ $? == 127 ]]
    run_script "$SSH_CHECK" || [[ $? == 127 ]]
    [[ $(<"$file") == "$before" ]] || fail '只读入口下载失败写日志'
    run_script 'GO_VERSION=private-option' Debian/golong.sh || [[ $? == 127 ]]
    [[ $(tail -1 "$file") == *' action=fetch.golong.sh result=failed rc=127 '* && $(<"$file") != *private* ]] || fail '子脚本准备失败记录'
)
printf 'PASS 子脚本获取失败仅记录操作名，排除预演和只读检查\n'

# 同时核对业务调用与实际落盘记录。只比较返回码无法区分「拒绝」和「完成」。
(
    DIM='' NC='' calls='' answers='' fault=''
    SYSCTL_FILE=$sandbox/sysctl RXQ_STATE=$sandbox/queues
    UNIT_FILE=$sandbox/unit NFT_FILE=$sandbox/rules/table NFT_TABLE=test
    info() { :; }; warn() { :; }; ok() { :; }
    ask_yn() { local answer=${answers:0:1}; answers=${answers:1}; [[ $answer == y ]]; }
    remove_syncookies() { calls+=s; [[ $fault != s ]]; }
    remove_rxq() { calls+=q; [[ $fault != q ]]; }
    # 旧版恢复会只读查询 nft 表。这里始终模拟空表，不允许调用系统命令。
    nft() { [[ $* == 'list tables ip' ]]; }
    sysctl() { fail '意外调用 sysctl'; }
    systemctl() { fail '意外调用 systemctl'; }
    save_config() { fail '意外写入配置'; }
    check_event() {
        local action=$1 fn=$2 expected=$3 status=$4 expected_calls=$5 rc=0 n
        calls='' answers=$6 fault=${7:-}
        n=$(wc -l < "$file")
        lt_run "$action" "$fn" >/dev/null || rc=$?
        [[ $rc == "$status" && $calls == "$expected_calls" && -z $answers ]] || fail "$action / $expected 调用或返回值错误"
        [[ $(wc -l < "$file") == "$(( n + 1 ))" && $(tail -1 "$file") == *" action=$action result=$expected rc=$status "* ]] || fail "$action / $expected 实际日志不符"
    }
    source <(sed -n '/^apply_syncookies() {/,/^}/p; /^remove_mitigation() {/,/^}/p' Debian/cve-2026-99288.sh)
    check_event cve99288.syncookies apply_syncookies cancelled 1 '' n
    check_event cve99288.restore remove_mitigation skipped 0 '' ''
    : > "$SYSCTL_FILE"
    check_event cve99288.restore remove_mitigation cancelled 0 '' n
    check_event cve99288.restore remove_mitigation success 0 s y
    : > "$RXQ_STATE"
    check_event cve99288.restore remove_mitigation cancelled 0 '' nn
    check_event cve99288.restore remove_mitigation partial 0 s yn
    check_event cve99288.restore remove_mitigation partial 0 q ny
    check_event cve99288.restore remove_mitigation success 0 sq yy
    check_event cve99288.restore remove_mitigation failed 1 s y s
    check_event cve99288.restore remove_mitigation failed 1 q ny q
    check_event cve99288.restore remove_mitigation failed 1 sq yy q
    source <(sed -n '/^remove_mitigation() {/,/^}/p' Debian/cve-2026-98432.sh)
    check_event cve98432.restore remove_mitigation cancelled 0 '' n
    mkdir "$sandbox/rules"
    : > "$NFT_FILE"
    check_event cve98432.restore remove_mitigation partial 0 '' n
    [[ ! -e $NFT_FILE && -f $SYSCTL_FILE ]] || fail '部分恢复丢失保留项'
    rm -- "$SYSCTL_FILE"
    check_event cve98432.restore remove_mitigation skipped 0 '' ''
)
printf 'PASS 实际操作日志区分主动拒绝、无需恢复、部分恢复、全部完成和中途失败\n'
