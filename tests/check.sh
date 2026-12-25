#!/usr/bin/env bash
# 从项目任意位置执行。所有构建及故障注入都在仓库内的临时副本进行。
set -euo pipefail
cd -- "$(dirname -- "$0")/.."
work='' phase='脚本语法'
finish_checks() {
    local rc=$?
    if (( rc != 0 )); then
        # 只公开固定的检查阶段和退出码，避免把日志中的主机路径等带进注释。
        if [[ ${GITHUB_ACTIONS:-} == true ]]; then
            printf '::error file=tests/check.sh::%s 检查失败，退出码 %d\n' "$phase" "$rc"
        else
            printf '%s 检查失败，退出码 %d\n' "$phase" "$rc" >&2
        fi
    fi
    [[ -z $work ]] || rm -rf -- "$work"
}
trap finish_checks EXIT
trap 'printf "检查失败，第 %s 行\n" "$LINENO" >&2' ERR
for f in *.sh src/*.sh lib/*.sh Debian/*.sh tests/*.sh; do bash -n "$f"; done
work=$(mktemp -d "$PWD/.check-build.XXXXXXXX")
export TMPDIR="$work"
for f in update-motd/20-DSH{,-32,-mono,-mono-32} update-motd/25-sysinfo; do
    sh -n "$f"
    if command -v dash >/dev/null; then dash -n "$f"; fi
done
for t in args-keys orphans operations metrics maintenance hostname installers detection menu clear-input navigation ui submenus cleanup-errors swap-failures recovery services; do
    phase="tests/$t.sh"
    printf '检查 %s\n' "$t"
    rc=0
    bash "tests/$t.sh" 2>"$work/$t.stderr" || rc=$?
    cat "$work/$t.stderr" >&2
    (( rc == 0 )) || exit "$rc"
    if grep -Eiq 'command not found|unbound variable|未找到命令|找不到命令|未绑定.*变量' "$work/$t.stderr"; then
        printf '%s 出现未处理的脚本错误\n' "$t" >&2
        exit 1
    fi
done

# 只在 Linux 普通用户下运行已审查过的入口，避免将安装脚本误当成支持 --help。
if [[ $OSTYPE == linux* && $EUID != 0 ]]; then
    help_scripts=(menu.sh linux-tools.sh ssh-check.sh Debian/{clear,cve-2026-98432,cve-2026-99288,docker,golong,hostname,q,singbox,ssh-keyonly,swap,xanmod-kernel}.sh)
    for f in "${help_scripts[@]}"; do
        phase="$f --help"
        output=$(timeout 5 bash "$f" --help </dev/null) || { printf '%s --help 执行失败\n' "$f" >&2; exit 1; }
        [[ $output == *用法* ]] || { printf '%s 未打印用法\n' "$f" >&2; exit 1; }
    done
    for f in menu.sh linux-tools.sh; do
        phase="$f --preview"
        output=$(timeout 8 bash "$f" --preview </dev/null) || exit 1
        [[ $output == *只读预览* && $output == *系统清理* && $output == *流媒体解锁检测* && $output != *$'\033'* ]] || {
            printf '%s 预览状态或终端控制符异常\n' "$f" >&2; exit 1;
        }
        phase="$f 进程替换与权限提示"
        # 用本地文件模拟 README 的 Bash 进程替换，离线验证帮助页。
        output=$(timeout 5 bash <(cat -- "$f") --help </dev/null) || exit 1
        direct="bash <(curl -fsSL https://raw.githubusercontent.com/VOfficial404/Linux-tools/main/$f)"
        [[ $output == *用法* && $output == *"$direct"* && $output != *'sudo bash '* ]] || {
            printf '%s 进程替换帮助页没有给出可复用的命令\n' "$f" >&2; exit 1;
        }
        rc=0
        output=$(timeout 5 bash <(cat -- "$f") </dev/null 2>&1) || rc=$?
        [[ $rc == 1 && $output == *root* && $output == *"$direct"* && $output != *'/dev/fd/'* ]] || {
            printf '%s 进程替换权限提示异常\n' "$f" >&2; exit 1;
        }
        rc=0
        output=$(timeout 5 bash "$f" </dev/null 2>&1) || rc=$?
        [[ $rc == 1 && $output == *root* && $output == *"sudo bash $f"* ]] || { printf '%s 本地权限提示异常\n' "$f" >&2; exit 1; }
    done
    printf 'Linux 入口验证通过，%d 个帮助页、2 个只读预览、2 个进程替换、4 个权限检查\n' "${#help_scripts[@]}"
    if command -v python3 >/dev/null && [[ -c /dev/ptmx ]]; then
        phase='tests/terminal.py'
        timeout 30 python3 -B tests/terminal.py
    else
        printf '跳过伪终端测试，需要 python3 和 /dev/ptmx\n'
    fi
else
    printf '跳过入口验证，需以 Linux 普通用户运行\n'
fi

phase='构建一致性与失败保护'
# 只复制编译输入。即使整个 Debian/ 不存在也能恢复全部独立脚本。
mkdir -p "$work"/{src,lib,update-motd}
for f in build.sh src/*.sh lib/*.sh update-motd/20-DSH{,-32,-mono,-mono-32} update-motd/25-sysinfo; do
    cp -- "$f" "$work/$f"
done
printf 'ignored\n' > "$work/src/old.bak"
bash "$work/build.sh"
compare_release() {
    local f
    for f in menu.sh Debian/*.sh ssh-check.sh linux-tools.sh; do
        cmp -- "$f" "$work/$f" || { printf '%s 未同步，请运行 bash build.sh\n' "$f" >&2; exit 1; }
    done
}
compare_release
bash "$work/build.sh"
compare_release
reject_build() {
    if bash "$work/build.sh" >/dev/null 2>&1; then printf '错误构建未被拒绝 · %s\n' "$1" >&2; exit 1; fi
    compare_release
}
printf '\nif true; then\n' >> "$work/src/q.sh"
reject_build '子脚本语法'
cp -- src/q.sh "$work/src/q.sh"
printf '\n# @include lib/ui.sh\n' >> "$work/src/ssh-check.sh"
reject_build '重复引用'
sed '/^# @include lib\/ui\.sh$/d' src/ssh-check.sh > "$work/src/ssh-check.sh"
reject_build '缺失引用'
cp -- src/ssh-check.sh "$work/src/ssh-check.sh"
printf '\n__LT_PAYLOAD_END__\n' >> "$work/src/clear.sh"
reject_build '内置脚本分隔符冲突'
printf '离线回归、构建一致性与失败保护检查通过\n'
