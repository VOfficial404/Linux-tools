#!/usr/bin/env bash
# 从项目任意位置执行。所有构建及故障注入都在仓库内的临时副本进行。
set -euo pipefail
cd -- "$(dirname -- "$0")/.."
trap 'printf "检查失败，第 %s 行\n" "$LINENO" >&2' ERR
for f in *.sh lib/*.sh Debian/*.sh tests/*.sh; do bash -n "$f"; done
for f in update-motd/20-DSH{,-32,-mono,-mono-32} update-motd/25-sysinfo; do
    sh -n "$f"
    if command -v dash >/dev/null; then dash -n "$f"; fi
done
for t in maintenance hostname installers detection menu clear-input navigation; do bash "tests/$t.sh"; done

# 只在 Linux 普通用户下运行已审查过的入口，避免将安装脚本误当成支持 --help。
if [[ $OSTYPE == linux* && $EUID != 0 ]]; then
    help_scripts=(menu.sh linux-tools.sh Debian/{clear,cve-2026-98432,cve-2026-99288,docker,hostname,singbox,ssh-keyonly,swap}.sh)
    for f in "${help_scripts[@]}"; do
        output=$(timeout 5 bash "$f" --help </dev/null) || { printf '%s --help 执行失败\n' "$f" >&2; exit 1; }
        [[ $output == *用法* ]] || { printf '%s 未打印用法\n' "$f" >&2; exit 1; }
    done
    for f in menu.sh linux-tools.sh; do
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
    printf 'Linux 入口验证通过，%d 个帮助页、2 个进程替换、4 个权限检查\n' "${#help_scripts[@]}"
else
    printf '跳过入口验证，需以 Linux 普通用户运行\n'
fi

work=$(mktemp -d "$PWD/.check-build.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
mkdir -p "$work"/{lib,Debian,update-motd}
for f in build.sh menu.sh ssh-check.sh lib/*.sh Debian/*.sh update-motd/20-DSH{,-32,-mono,-mono-32} update-motd/25-sysinfo; do
    cp -- "$f" "$work/$f"
done
# 构建不应打包额外的备份文件，也不应修改已同步的源文件。
printf 'ignored\n' > "$work/Debian/old.bak"
bash "$work/build.sh"
for f in menu.sh Debian/*.sh ssh-check.sh linux-tools.sh; do
    cmp -- "$f" "$work/$f" || { printf '%s 未同步，请运行 bash build.sh\n' "$f" >&2; exit 1; }
done
# 单独渲染的脚本语法错误，不能被整合版的 here-document 掩盖。
printf '\nif true; then\n' >> "$work/Debian/q.sh"
if bash "$work/build.sh" >/dev/null 2>&1; then printf '错误构建未被拒绝\n' >&2; exit 1; fi
cmp -- linux-tools.sh "$work/linux-tools.sh"
cp -- Debian/q.sh "$work/Debian/q.sh"
# 标记错误必须在写回任何源文件之前失败。
printf '\n# <<< lib/ui.sh <<<\n' >> "$work/ssh-check.sh"
if bash "$work/build.sh" >/dev/null 2>&1; then printf '重复标记未被拒绝\n' >&2; exit 1; fi
cmp -- menu.sh "$work/menu.sh"
cmp -- linux-tools.sh "$work/linux-tools.sh"
# 即使语法合法，也不能放过一整对公共代码标记同时消失。
sed '/^# >>> lib\/ui\.sh >>>$/d; /^# <<< lib\/ui\.sh <<<$/d' ssh-check.sh > "$work/ssh-check.sh"
bash -n "$work/ssh-check.sh"
if bash "$work/build.sh" >/dev/null 2>&1; then printf '缺失标记未被拒绝\n' >&2; exit 1; fi
cmp -- linux-tools.sh "$work/linux-tools.sh"
printf '离线回归、构建一致性与失败保护检查通过\n'
