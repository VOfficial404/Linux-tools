#!/usr/bin/env bash
# 离线校验菜单状态。用调用次数验证仅查看详情不重复探测，避免依赖机器耗时。
set -euo pipefail
cd -- "$(dirname -- "$0")/.."
export NO_COLOR=1 COLUMNS=80 LINES=24
source lib/ui.sh
source lib/menu.sh
source <(sed -n '/^menu_probe() {/,/^}/p; /^status_kernel() {/,/^}/p; /^service_status() {/,/^}/p; /^status_docker() {/,/^}/p; /^status_singbox() {/,/^}/p; /^status_swap() {/,/^}/p; /^menu_memory() {/,/^}/p; /^main() {/,/^}/p' menu.sh)
fail() { printf 'FAIL 菜单状态 · %s\n' "$*" >&2; exit 1; }
menu_memory <<<$'MemTotal: 8192 kB\nMemAvailable: 2048 kB\nSwapTotal: 1572864 kB'
[[ $MENU_MEM_TOTAL == 8192 && $MENU_MEM_AVAILABLE == 2048 && $MENU_SWAP_MB == 1536 ]] || fail '内存与 Swap 未共享一次采样'
status_swap
[[ $MENU_STATUS == 'on|1.5G'* ]] || fail 'Swap 容量'
menu_memory <<<$'MemTotal: 8192 kB\nMemAvailable: wrong kB\nSwapTotal: 0 kB'
status_swap
[[ $MENU_MEM_AVAILABLE == -1 && $MENU_STATUS == 'warn|未启用' ]] || fail '缺失内存值或 Swap 未启用'
menu_memory </dev/null
status_swap
[[ $MENU_MEM_TOTAL == 0 && $MENU_MEM_AVAILABLE == -1 && $MENU_STATUS == 'info|容量未知' ]] || fail '沿用上次采样'
printf 'PASS 内存和 Swap 一次采样、容量换算及缺失回退\n'
(
    # 拦截真实探测，检查超时参数、版本解析和不可达服务的降级状态。
    PATH=/nonexistent
    docker() { fail '未限制 Docker 探测时间'; }
    sing-box() { fail '未限制 sing-box 探测时间'; }
    dpkg-query() { fail '未限制 dpkg 探测时间'; }
    timeout() {
        [[ $1 == -k && $2 == 1 && $3 == 2 ]] || return 125
        shift 3
        case $1 in
            docker) printf 'Docker version 28.0.1, build example\n' ;;
            sing-box) printf 'sing-box version 1.12.1\nEnvironment: example\n' ;;
            systemctl) return "$state" ;;
            dpkg-query) printf 'rc \nii \n'; return "$state" ;;
            *) return 127 ;;
        esac
    }
    state=0
    status_docker; [[ $MENU_STATUS == 'on|28.0.1 运行中' ]] || fail 'Docker 版本'
    MENU_KERNEL=demo
    status_kernel; [[ $MENU_STATUS == 'warn|已安装 XanMod，重启后生效' ]] || fail 'XanMod 软件包'
    state=3
    status_singbox; [[ $MENU_STATUS == 'warn|1.12.1 未运行' ]] || fail 'sing-box 版本'
    state=124
    status_docker; [[ $MENU_STATUS == 'warn|28.0.1 状态待确认' ]] || fail '服务超时误报未运行'
    status_kernel; [[ $MENU_STATUS == 'info|状态待确认' ]] || fail '查询超时误报未安装'
    MENU_KERNEL=demo-xanmod
    status_kernel; [[ $MENU_STATUS == 'on|正在使用 XanMod' ]] || fail '运行中内核'
)
printf 'PASS 服务版本、状态超时与内核复用\n'
(
    # 只在模拟终端中走预览分支，禁止真正分派，保留主循环本身。
    code=$(declare -f main)
    eval "${code//\[\[ -t 1 \]\]/true}"
    HAVE_TTY=1 TUI=1 probes=0 builds=0 views=0 actions=0
    detect_system() { probes=$((probes + 1)); }
    build_main_menu() { builds=$((builds + 1)); MENU_REFRESH=0; }
    menu_run() {
        actions=$((actions + 1))
        case $actions in
            1|2) MENU_CHOICE=9 ;;
            3) MENU_REFRESH=1 MENU_CHOICE=9 ;;
            4) [[ $3 == 9 ]] || fail '刷新丢失选择'; MENU_CHOICE=0 ;;
            *) fail '预览未退出' ;;
        esac
    }
    menu_find() { FOUND=1; }
    page() { :; }
    pause() { :; }
    menu_details() { views=$((views + 1)); }
    run_feature() { fail '分派了实际操作'; }
    cleanup() { printf '计数 %s %s %s %s\n' "$probes" "$builds" "$views" "$actions"; }
    result=$(main --preview)
    [[ $result == *'计数 2 2 2 4'* ]] || fail "详情页或刷新探测次数错误 $result"
)
printf 'PASS 连看两次详情未重复探测，手动刷新重新采集并保留选择\n'
