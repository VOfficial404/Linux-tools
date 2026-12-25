# >>> lib/log.sh >>>
# 仅在执行操作时记录。路径由脚本固定，不能用调用者的环境变量指定 root 写入位置。
LT_LOG_DIR=/var/log/linux-tools
LT_LOG_ACTION='' LT_LOG_RESULT='' LT_LOG_START=0 LT_LOG_WARNED=0

# 在私有目录内追加单行。不接管已有的不安全路径，不改变业务脚本的 umask。
lt_log_write() (
    local dir=$LT_LOG_DIR file=$LT_LOG_DIR/operations.log
    umask 077
    if [[ ! -e $dir && ! -L $dir ]]; then
        mkdir -m 700 -- "$dir" || [[ -d $dir ]] || return 1
    fi
    [[ -d $dir && ! -L $dir && -O $dir && $(stat -c %a -- "$dir") == 700 ]] || return 1
    if [[ ! -e $file && ! -L $file ]]; then
        ( set -C; : > "$file" ) || [[ -f $file ]] || return 1
    fi
    [[ -f $file && ! -L $file && -O $file && $(stat -c %a:%h -- "$file") == 600:1 ]] || return 1
    TZ=UTC0 printf '%(%Y-%m-%dT%H:%M:%SZ)T action=%s result=%s rc=%d elapsed_s=%d\n' \
        -1 "$1" "$2" "$3" "$4" >> "$file"
)

# 操作名只用源码中的常量。禁止传入用户参数、命令文本、输出或错误原文。
lt_log_begin() {
    LT_LOG_ACTION=$1 LT_LOG_START=$SECONDS LT_LOG_RESULT=''
}

# 供操作返回和 EXIT 清理共用。先消费当前操作，避免退出时重复记一笔。
lt_log_finish() {
    local rc=$1 action=$LT_LOG_ACTION result=$LT_LOG_RESULT elapsed=$(( SECONDS - LT_LOG_START ))
    LT_LOG_ACTION='' LT_LOG_RESULT=''
    [[ -n $action ]] || return 0
    case $rc in
        129|130|143) result=interrupted ;;
        *) case $result in
            cancelled|finished) ;;
            skipped|partial) if (( rc != 0 )); then result=failed; fi ;;
            *) if (( rc == 0 )); then result=success; else result=failed; fi ;;
        esac ;;
    esac
    if [[ ! $action =~ ^[a-z0-9][a-z0-9_.-]{0,63}$ ]] || ! lt_log_write "$action" "$result" "$rc" "$elapsed" 2>/dev/null; then
        if (( ! LT_LOG_WARNED )); then
            printf '操作日志写入失败，请检查 /var/log/linux-tools 的权限和磁盘空间。\n' >&2 || :
            LT_LOG_WARNED=1
        fi
    fi
    return 0
}

# 用于会返回菜单的操作。在 pause 或下一次按键覆盖退出码之前记录结果。
lt_run() {
    local lt_rc=0
    lt_log_begin "$1"
    shift
    "$@" || lt_rc=$?
    lt_log_finish "$lt_rc"
    return "$lt_rc"
}
# <<< lib/log.sh <<<
