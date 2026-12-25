#!/usr/bin/env bash
# 只加载指定函数，不执行脚本入口。所有样本和临时文件留在仓库内。
set -euo pipefail
cd -- "$(dirname -- "$0")/.."
sandbox=$(mktemp -d "$PWD/.maintenance.XXXXXXXX")
trap 'rm -rf -- "$sandbox"' EXIT
export TMPDIR="$sandbox"
load_fn() {
    local code
    code=$(awk -v name="$2" 'index($0, name "() {") == 1 {show=1} show {print} show && /^}/ {exit}' "Debian/$1.sh")
    if [[ ${3:-} == mock_link ]]; then
        code=${code//-L \/etc\/fstab/1 == 1}
    fi
    code=${code//\/etc\/fstab/\"\$sandbox\/fstab\"}
    code=${code//\/etc\/ssh\/sshd_config/mock_sshd_config}
    [[ -n $code && $code != *'/etc/'* && $code != *'main "$@"'* ]] || exit 1
    eval "$code"
}
failures=0
check() {
    local description=$1; shift
    if "$@"; then printf 'PASS %s\n' "$description"; else
        builtin printf 'FAIL %s\n' "$description" >&2
        failures=$((failures + 1))
    fi
}
reject() { ! "$@"; }
warn() { :; }
info() { :; }
ok() { successes=$((successes + 1)); }
successes=0

# 默认透传原命令，仅在指定的故障用例中返回失败。
fault=none
cp() {
    if [[ $fault == backup && ${!#} == "$sandbox/fstab.bak."* ]]; then return 1; fi
    [[ $fault != cp ]] && command cp "$@"
}
chmod() { [[ $fault != chmod ]] && command chmod "$@"; }
printf() {
    [[ $fault != write || ${2-} != '# 由 Linux-tools '* ]] || return 1
    builtin printf "$@"
}

load_fn hostname valid_hostname
check '正常域名' valid_hostname web-1.example
check '拒绝多行参数' reject valid_hostname $'web\nextra'
check '拒绝空标签' reject valid_hostname a..b
builtin printf -v label '%063d' 0
check '允许 64 字节' valid_hostname "${label:1}.a"
check '拒绝 65 字节' reject valid_hostname "$label.a"

load_fn clear step_usercache
CACHE_DIRS=("$sandbox/cache dir")
run() { args=("$@"); }
step_usercache
check '限制缓存遍历到同一文件系统' test "${args[*]}" = "find ${CACHE_DIRS[0]} -xdev -mindepth 1 -delete"

load_fn swap parse_size
load_fn swap inspect_swapfile
load_fn swap stop_swapfile
load_fn swap resume_swapfile
load_fn swap remove_swapfile
check '保留前导零及单位解析' test "$(parse_size 02GB)" = 2048
check '拒绝会回绕到 64M 的大小' reject parse_size 18446744073709551680M
check '纯数字按十进制 MB' test "$(parse_size 0089)" = 89
for size in 89m 89M 89mb '89 mB' '89  Mb'; do
    check "$size 按 MB 解析" test "$(parse_size "$size")" = 89
done
for size in 2g 2G 2gb '2 Gb' '02 gB'; do
    check "$size 按 GB 解析" test "$(parse_size "$size")" = 2048
done
for size in '' B 100B 100b '100 B' -1G 1.5G '1 2M' '2 G B' 2GiB 9007199254740992G; do
    check "拒绝无效大小 [$size]" reject parse_size "$size"
done
SWAPFILE="$sandbox/swapfile"
(
    load_fn swap ask_value
    source lib/log.sh
    lt_log_write() { :; }
    load_fn swap interactive_add
    load_fn swap main
    DIM='' NC='' RED='' YELLOW='' G_ARROW='' BOLD='' KV=''
    page() { :; }
    kv() { :; }
    recommend_mb() { echo 512; }
    human_mb() { echo "$1"; }
    read_tty() { IFS= read -r READ_LINE; }
    ask_yn() { return 0; }
    add_swap() { added=$1; }
    detect_container() { :; }
    die() { [[ $1 == 请使用* ]] || exit 1; }
    interactive_add <<<'100B
02 gB'
    [[ $added == 2048 ]]
    main --add 08 G
    [[ $added == 8192 ]]
    main -a '089 mB'
    [[ $added == 89 ]]
    if (main --add 100 B); then exit 1; fi
)
swapfile_active() { return 1; }
swapon() { return 1; }
swapoff() { return 1; }
blkid() { printf '%s\n' "$signature"; }
fstab_has_swapfile() { return 1; }
fstab_remove_swapfile() { return "$fstab_status"; }
signature=ext4; fstab_status=0
builtin printf 'data' > "$SWAPFILE"
check '拒删非 swap 文件' reject remove_swapfile
check '保留原数据' test -s "$SWAPFILE"
builtin printf 'swap' > "$SWAPFILE"
signature=swap; fstab_status=1
check 'fstab 修改失败时返回失败' reject remove_swapfile
check 'fstab 修改失败保留文件' test -s "$SWAPFILE"
fstab_status=0
check '可删除已识别的 swap 样本' remove_swapfile
check '确认样本已删除' test ! -e "$SWAPFILE"
check '重复删除无副作用' remove_swapfile

swapfile_active() { return 0; }
mem_mb() { printf '100'; }
step() { :; }
swapon() { if [[ $1 == "$SWAPFILE" ]]; then resumed=1; else printf '%s 0\n' "$SWAPFILE"; fi; }
swapoff() { resumed=0; }
builtin printf 'swap' > "$SWAPFILE"
fstab_status=1; resumed=0
check '关闭后更新失败' reject remove_swapfile
check '尝试重新启用原 swap' test "$resumed" = 1

load_fn swap fstab_has_swapfile
load_fn swap fstab_remove_swapfile
load_fn swap fstab_add_swapfile
load_fn swap rewrite_fstab
load_fn swap backup_fstab
date() { printf '20250101_000000'; }
fault=backup
SWAPFILE=/sample
builtin printf '/sample /mnt ext4 defaults 0 0\n/other none swap sw 0 0\n' > "$sandbox/expected"
command cp "$sandbox/expected" "$sandbox/fstab"
builtin printf '/sample none swap sw 0 0\n' >> "$sandbox/fstab"
command cp "$sandbox/fstab" "$sandbox/before"
check '备份失败中止写入' reject fstab_remove_swapfile
check '备份失败内容不变' cmp -s "$sandbox/before" "$sandbox/fstab"
fault=none
check '未留下失败备份' reject compgen -G "$sandbox/fstab.bak.*"
command chmod 640 "$sandbox/fstab"
mode=$(stat -c %a "$sandbox/fstab")
check '移除挂载表条目' fstab_remove_swapfile
check '保留同路径非 swap 和其他 swap' cmp -s "$sandbox/expected" "$sandbox/fstab"
check '移除保留权限' test "$(stat -c %a "$sandbox/fstab")" = "$mode"
first=("$sandbox"/fstab.bak.*)
builtin printf '%s' "$(cat "$sandbox/expected")" > "$sandbox/no-newline"
cat "$sandbox/no-newline" > "$sandbox/fstab"
check '末行无换行时添加挂载表条目' fstab_add_swapfile
check '添加保留权限' test "$(stat -c %a "$sandbox/fstab")" = "$mode"
check '重复写入挂载表' fstab_add_swapfile
check '条目独立成行且没有重复' cmp -s "$sandbox/before" "$sandbox/fstab"
backups=("$sandbox"/fstab.bak.20250101_000000.*)
check '同秒两次修改保留两份备份' test "${#backups[@]}" = 2
check '首份备份未覆盖' cmp -s "$sandbox/before" "${first[0]}"
for backup in "${backups[@]}"; do
    [[ $backup == "${first[0]}" ]] || check '第二份备份保留原末行' cmp -s "$sandbox/no-newline" "$backup"
done
unset -f date

for action in remove add; do
    original="$sandbox/before"
    if [[ $action == add ]]; then original="$sandbox/no-newline"; fi
    command cp "$original" "$sandbox/fstab"
    awk() {
        if [[ $* == *"-v action="* ]]; then printf 'partial'; return 1; fi
        command awk "$@"
    }
    check "$action 部分写入返回失败" reject "fstab_${action}_swapfile"
    unset -f awk
    check "$action 部分写入保留原件" cmp -s "$original" "$sandbox/fstab"
    mv() { return 1; }
    check "$action 替换失败返回失败" reject "fstab_${action}_swapfile"
    unset -f mv
    check "$action 替换失败保留原件" cmp -s "$original" "$sandbox/fstab"
    check "$action 清理临时文件" reject compgen -G "$sandbox/fstab.tmp.*"
done

rm -- "$sandbox/fstab"
command mkdir "$sandbox/fstab"
check '添加拒绝目录' reject fstab_add_swapfile
check '移除拒绝目录' reject fstab_remove_swapfile
rmdir "$sandbox/fstab"
target="$sandbox/target"
command cp "$sandbox/no-newline" "$target"
if ! MSYS=winsymlinks:nativestrict ln -s "$target" "$sandbox/fstab" 2>/dev/null || [[ ! -L $sandbox/fstab ]]; then
    builtin printf '当前环境无法创建符号链接，仅模拟 -L 判定\n'
    target="$sandbox/fstab"
    command cp "$sandbox/no-newline" "$target"
    load_fn swap fstab_has_swapfile mock_link
    load_fn swap backup_fstab mock_link
fi
check '添加拒绝符号链接' reject fstab_add_swapfile
check '移除拒绝无条目的符号链接' reject fstab_remove_swapfile
check '链接目标不变' cmp -s "$sandbox/no-newline" "$target"
command cp "$sandbox/before" "$target"
check '添加拒绝已有条目的符号链接' reject fstab_add_swapfile
check '移除拒绝符号链接' reject fstab_remove_swapfile
if [[ $target != "$sandbox/fstab" ]]; then check '保留链接' test -L "$sandbox/fstab"; fi
check '保留链接目标' cmp -s "$sandbox/before" "$target"

load_fn ssh-keyonly restore_login
CONF="$sandbox/managed.conf"
SSHD=mock_sshd
prep_sshd() { :; }
mock_sshd() { [[ $1 == -t && ! -e $CONF && $syntax == good ]]; }
reload_ssh() { reloads=$((reloads + 1)); [[ $reload == good ]]; }
load_effective() { :; }
eff() { printf 'yes'; }
syntax=bad; reload=good; reloads=0; successes=0
builtin printf 'original\n\n' > "$sandbox/original"
command cp "$sandbox/original" "$CONF"
check 'SSH 校验失败返回错误' reject restore_login
check '校验失败不重载' test "$reloads" = 0
check '校验失败原样恢复配置' cmp -s "$sandbox/original" "$CONF"
command cp "$sandbox/original" "$CONF"
syntax=good; reload=bad
check 'SSH 重载失败返回错误' reject restore_login
check '重载失败原样恢复配置' cmp -s "$sandbox/original" "$CONF"
check '失败时不报成功' test "$successes" = 0
reload=good; reloads=0
command cp "$sandbox/original" "$CONF"
check 'SSH 恢复成功' restore_login
check '成功后删除配置' test ! -e "$CONF"
check '重复恢复成功' restore_login
check '仅重载一次' test "$reloads" = 1

(
    load_fn ssh-keyonly keys_of
    getent() { printf 'member:x:1000:1000::%s:/bin/bash\n' "$sandbox"; }
    eff() { echo none; }
    ssh-keygen() { printf 'fixture\n'; }
    printf 'fixture\n' > "$sandbox/none"
    [[ $(keys_of member) == 0 ]]
) || { printf 'FAIL AuthorizedKeysFile none 被当成公钥路径\n' >&2; exit 1; }
printf 'PASS AuthorizedKeysFile none 不接受同名文件\n'
load_fn ssh-keyonly enable_keyonly
load_fn ssh-keyonly apply_keyonly
CONF_DIR=$sandbox
MAIN_CONF="$sandbox/sshd_config"
RED='' BOLD='' G_WARN='' NC='' CYAN='' BADGE='' KV=''
section() { :; }
badge() { :; }
kv() { :; }
prompts=0; sudo_user=alice; bob_keys=0
ask_yn() { prompts=$((prompts + 1)); [[ $fault != cancel ]]; }
current_user() { printf root; }
login_users() { printf 'root\nalice\nbob\n'; }
keys_of() {
    case $1 in
        root) printf 1 ;;
        alice) printf '%s' "$alice_keys" ;;
        bob) printf '%s' "$bob_keys" ;;
    esac
}
sudo() {
    [[ $# == 7 && $1 == -n && $2 == -l && $3 == -U && $4 == "$sudo_user" &&
       $5 == -u && $6 == root && $7 == /bin/sh ]] || return 1
    printf '/bin/sh\n'
}
mock_sshd() { [[ $1 == -t && $fault != syntax ]]; }
load_effective() { SSHD_T=mock; }
eff() {
    case $1 in
        permitrootlogin) printf '%s' "$root_setting" ;;
        pubkeyauthentication) if [[ $fault == pubkey ]]; then printf no; else printf yes; fi ;;
        *) printf no ;;
    esac
}
sed() { command sed "$@" && [[ $fault != sed ]]; }
fault=none; alice_keys=1; root_setting=no; successes=0
printf '# main\n' > "$sandbox/main.before"
cp "$sandbox/main.before" "$MAIN_CONF"
cp "$sandbox/original" "$CONF"
reloads=0; sudo_user=bob
check '密钥与 sudo 分属两人时拒绝禁止 root' reject apply_keyonly no
root_setting=forced-commands-only
check '保留强制命令模式也需密钥管理员' reject apply_keyonly keep
root_setting=no; sudo_user=''
check '保持禁止 root 时拒绝无授权用户' reject apply_keyonly keep
without_sudo() (
    unset -f sudo
    PATH=$sandbox
    ! apply_keyonly no && (( prompts == 0 ))
)
check '找不到 sudo 时在确认前拒绝' without_sudo
check '资格不足不进入确认' test "$prompts" = 0
sudo_user=alice; fault=cancel
check '管理员仍需确认' reject apply_keyonly no
check '确认一次' test "$prompts" = 1
check '拒绝或取消不重载' test "$reloads" = 0
check '拒绝或取消不改主配置' cmp -s "$sandbox/main.before" "$MAIN_CONF"
check '拒绝或取消不改旧配置' cmp -s "$sandbox/original" "$CONF"
check '拒绝或取消不生成备份' reject compgen -G "$MAIN_CONF.bak.*"
for fault in cp write chmod sed syntax pubkey root reload; do
    reloads=0; reload=good; root_setting=no
    if [[ $fault == root ]]; then root_setting=yes; fi
    if [[ $fault == reload ]]; then reload=bad; fi
    check "SSH 应用失败 $fault" reject apply_keyonly no
    check "$fault 主配置原样保留" cmp -s "$sandbox/main.before" "$MAIN_CONF"
    check "$fault 旧配置原样保留" cmp -s "$sandbox/original" "$CONF"
    if [[ $fault == reload ]]; then expected=1; else expected=0; fi
    check "$fault 重载次数" test "$reloads" = "$expected"
done
fault=none; reloads=0
rm -- "$CONF"
check '首次应用重载失败' reject apply_keyonly no
check '撤销新增配置' test ! -e "$CONF"
check '撤销新增 Include' cmp -s "$sandbox/main.before" "$MAIN_CONF"
check '应用失败不报成功' test "$successes" = 0
reload=good; reloads=0; alice_keys=0
check '保持 root 禁用时不能只靠 root 密钥' reject apply_keyonly keep
check '锁定风险不重载' test "$reloads" = 0
alice_keys=1
check '保持 root 禁用' apply_keyonly keep
check '写入原 root 设置' grep -Fxq 'PermitRootLogin no' "$CONF"
check '添加 Include' grep -Fxq 'Include mock_sshd_config.d/*.conf' "$MAIN_CONF"
check '保留主配置备份' cmp -s "$sandbox/main.before" "$MAIN_CONF".bak.*
cp "$MAIN_CONF" "$sandbox/included"
root_setting=forced-commands-only; sudo_user=bob; bob_keys=1
info() { printf '%s\n' "$*" >> "$sandbox/messages"; }
check '后一个用户同时有密钥和授权' apply_keyonly keep
check '保留强制命令模式' grep -Fxq 'PermitRootLogin forced-commands-only' "$CONF"
check '两条验证命令均使用管理员' test "$(grep -c 'ssh .*bob@' "$sandbox/messages")" = 2
check '不建议 root 登录' reject grep -q 'root@' "$sandbox/messages"
info() { :; }
root_setting=without-password; sudo_user=''; alice_keys=0; bob_keys=0
check '保留 without-password 时允许仅有 root 密钥' apply_keyonly keep
check '写入规范名称' grep -Fxq 'PermitRootLogin prohibit-password' "$CONF"
check '接受 sshd 的 without-password 别名' apply_keyonly prohibit-password
check '不重复添加 Include' cmp -s "$sandbox/included" "$MAIN_CONF"
check '每次成功仅重载一次' test "$reloads" = 4
reload=bad; root_setting=no; sudo_user=alice; alice_keys=1
printf 'no final newline' > "$sandbox/old"
cp "$sandbox/old" "$CONF"
check '已有 Include 时重载失败' reject apply_keyonly no
check '已有 Include 保持原样' cmp -s "$sandbox/included" "$MAIN_CONF"
check '恢复无末尾换行的旧配置' cmp -s "$sandbox/old" "$CONF"
reload=good
: > "$MAIN_CONF"
check '空主配置应用成功' apply_keyonly no
check '空主配置实际写入 Include' grep -Fxq 'Include mock_sshd_config.d/*.conf' "$MAIN_CONF"
exit "$failures"
