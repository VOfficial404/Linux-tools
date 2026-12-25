#!/usr/bin/env bash
# 只抽取待测函数，主机操作全部模拟，文件操作限定在仓库内。
set -euo pipefail
cd -- "$(dirname -- "$0")/.."
# 路径特意带 OK，防止错误日志中的备份路径被识别成成功提示。
sandbox=$(mktemp -d "$PWD/.hostname.OK.XXXXXXXX")
trap 'rm -rf -- "$sandbox"' EXIT
export TMPDIR="$sandbox"
HOSTS="$sandbox/hosts"
CLOUD_CFG_DIR="$sandbox/cloud/cloud.cfg.d"
CLOUD_KEEP="$CLOUD_CFG_DIR/99-linux-tools-hostname.cfg"
BOLD='' DIM='' NC='' KV='' fault=''
shopt -s nullglob
source lib/log.sh
lt_log_write() { :; }

for fn in valid_hostname update_hosts keep_with_cloud_init main; do
    code=$(awk -v name="$fn" 'index($0, name "() {") == 1 {show=1} show {print} show && /^}/ {exit}' Debian/hostname.sh)
    code=${code//\/etc\/cloud/\"\$sandbox\/cloud\"}
    code=${code//\$EUID/0}
    [[ -n $code && $code != *'/etc/'* && $code != *'main "$@"'* ]] || exit 1
    eval "$code"
done
current_hostname() { builtin printf 'old\n'; }
set_hostname() { builtin printf '%s\n' "$1" > "$sandbox/name"; }
cloud-init() { return 1; }
page() { :; }
kv() { :; }
ask_yn() { return 0; }
info() { builtin printf '%s\n' "$*"; }
warn() { info "$*" >&2; }
ok() { info "OK $*"; }
die() { warn "$*"; exit 1; }
fail() { warn "FAIL $*"; exit 1; }

mktemp() {
    [[ $fault != backup || $* != *'.bak.'* ]] || return 1
    [[ $fault != temp || $* != *'.tmp.'* ]] || return 1
    command mktemp "$@"
}
cp() { [[ $fault != cp ]] && command cp "$@"; }
cat() { if [[ $fault == cat ]]; then printf partial; return 1; fi; command cat "$@"; }
awk() { if [[ $fault == awk ]]; then printf partial; return 1; fi; command awk "$@"; }
chown() { [[ $fault != chown ]] && command chown "$@"; }
chmod() { [[ $fault != chmod ]] && command chmod "$@"; }
mv() { [[ $fault != mv ]] && command mv "$@"; }
mkdir() { [[ $fault != mkdir ]] && command mkdir "$@"; }
ln() { [[ $fault != ln ]] && command ln "$@"; }
printf() {
    [[ $fault != write || $1 != *preserve_hostname* ]] || return 1
    builtin printf "$@"
}
no_temp() {
    local files=("$HOSTS".tmp.* "$CLOUD_KEEP".tmp.*)
    (( ${#files[@]} == 0 )) || fail "残留临时文件 $fault"
}

printf '127.0.0.1 localhost\n  127.0.1.1 old\n# keep\n' > "$HOSTS"
chmod 640 "$HOSTS"
attrs=$(stat -c '%a:%u:%g' "$HOSTS")
cp "$HOSTS" "$sandbox/original"
update_hosts web.example old > "$sandbox/log"
grep -q '^OK ' "$sandbox/log" || fail '更新成功却没有成功提示'
printf '127.0.0.1 localhost\n127.0.1.1\tweb.example web\n# keep\n' > "$sandbox/expected"
cmp "$HOSTS" "$sandbox/expected"
[[ $(stat -c '%a:%u:%g' "$HOSTS") == "$attrs" ]] || fail '权限或属主变化'
backups=("$HOSTS".bak.*)
(( ${#backups[@]} == 1 )) && cmp "${backups[0]}" "$sandbox/original" || fail '备份不完整'
printf '127.0.0.1 localhost' > "$HOSTS"
update_hosts node old > "$sandbox/log"
printf '127.0.0.1 localhost\n127.0.1.1\tnode\n' > "$sandbox/expected"
cmp "$HOSTS" "$sandbox/expected"
all=("$HOSTS".bak.*)
(( ${#all[@]} == 2 )) && cmp "${backups[0]}" "$sandbox/original" || fail '备份被覆盖'
no_temp
info 'PASS 替换、权限、唯一备份、无末尾换行时追加'

for fault in backup cp temp cat awk chown chmod mv; do
    if update_hosts changed node > "$sandbox/log" 2>&1; then fail "$fault 返回成功"; fi
    cmp "$HOSTS" "$sandbox/expected"
    if grep -q '^OK ' "$sandbox/log"; then fail "$fault 误报成功"; fi
    no_temp
done
info 'PASS 备份、生成、权限、替换失败均保留原文件'

mkdir -p "$sandbox/cloud"
fault=mv
if (main new) > "$sandbox/log" 2>&1; then fail 'main 忽略 hosts 失败'; fi
[[ $(<"$sandbox/name") == new && ! -e $CLOUD_KEEP ]]
grep -Fq "主机名已改为 new，但更新 $HOSTS 失败" "$sandbox/log"
cmp "$HOSTS" "$sandbox/expected"
for fault in mkdir temp write ln; do
    if keep_with_cloud_init > "$sandbox/log" 2>&1; then fail "cloud-init $fault 返回成功"; fi
    [[ ! -e $CLOUD_KEEP ]] || fail '留下不完整配置'
    if grep -q '已写入' "$sandbox/log"; then fail '误报 cloud-init 成功'; fi
    no_temp
done
# 首次失败后系统名已经更改，重试不得再次调用 set_hostname。
current_hostname() { builtin printf '%s\n' "$(<"$sandbox/name")"; }
set_hostname() { fail '同名重试再次设置主机名'; }
fault=mv
if (main new) > "$sandbox/log" 2>&1; then fail '同名重试忽略 hosts 失败'; fi
grep -Fq '主机名已经是 new，但更新' "$sandbox/log"
printf '127.0.1.1 old.example old alias # keep\n' > "$HOSTS"
fault=ln
if (main new) > "$sandbox/log" 2>&1; then fail 'main 忽略 cloud-init 失败'; fi
[[ $(<"$HOSTS") == $'127.0.1.1\tnew alias # keep' ]]
all=("$HOSTS".bak.*)
grep -Fq '但配置 cloud-init 失败' "$sandbox/log"
fault=''
(main new) > "$sandbox/log" 2>&1
grep -Fxq 'preserve_hostname: true' "$CLOUD_KEEP"
printf '  127.0.1.1   new alias # local' > "$HOSTS"
fault=backup
(main new) > "$sandbox/log" 2>&1
[[ $(<"$HOSTS") == '  127.0.1.1   new alias # local' ]]
unchanged=("$HOSTS".bak.*)
(( ${#all[@]} == ${#unchanged[@]} )) || fail '重复同步生成多余备份'
if grep -Eq '已更新|已写入|已改为' "$sandbox/log"; then fail '同名误报修改'; fi
fault=''
info 'PASS 同名重试修复 hosts 和 cloud-init，保留别名且无重复写入'
printf 'preserve_hostname: false\n' > "$CLOUD_KEEP"
keep_with_cloud_init > "$sandbox/log" 2>&1
[[ $(<"$CLOUD_KEEP") == 'preserve_hostname: false' ]] || fail '覆盖手工配置'
no_temp
info 'PASS main 部分失败提示、cloud-init 写入与手工配置保护'

# Git Bash 默认可能把 ln -s 模拟成复制，仅对真实链接做断言。
if { MSYS=winsymlinks:nativestrict ln -s "$HOSTS" "$sandbox/link" 2>/dev/null ||
     MSYS=winsymlinks:lnk ln -s "$HOSTS" "$sandbox/link" 2>/dev/null; } && [[ -L $sandbox/link ]]; then
    HOSTS="$sandbox/link"
    if update_hosts changed new > "$sandbox/log" 2>&1; then fail '接受 hosts 链接'; fi
    CLOUD_KEEP="$sandbox/link"
    if keep_with_cloud_init > "$sandbox/log" 2>&1; then fail '接受 cloud-init 链接'; fi
    [[ -L $sandbox/link ]]
    info 'PASS 拒绝符号链接'
else
    info 'SKIP 当前环境未创建真实符号链接'
fi
