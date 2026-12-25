#!/usr/bin/env bash
# 从 src/ 和 lib/ 生成独立入口及整合版。构建期间不执行任何业务脚本。
set -euo pipefail
cd -- "$(dirname -- "${BASH_SOURCE[0]}")"
die() { printf '构建失败 · %s\n' "$*" >&2; exit 1; }

marker='# @@LT_PAYLOADS@@'
delim='__LT_PAYLOAD_END__'
# 明确限定发布清单，忽略编辑器备份、测试夹具等其他文件。
scripts=(Debian/{clear,cve-2026-98432,cve-2026-99288,docker,golong,hostname,q,singbox,ssh-keyonly,swap,xanmod-kernel}.sh ssh-check.sh)
motd=(update-motd/{20-DSH,20-DSH-32,20-DSH-mono,20-DSH-mono-32,25-sysinfo})
files=("${scripts[@]}" "${motd[@]}")
libs=(lib/{ui,input,log,menu,swap,kernel,service}.sh)
outputs=(menu.sh "${scripts[@]}" linux-tools.sh)

check_source() {
    local f=$1
    [[ -f $f && -r $f && ! -L $f ]] || die "应为可读的普通文件 $f"
    ! grep -q $'\r' "$f" || die "$f 含有 CR，请改用 LF"
    case $f in
        update-motd/*) sh -n "$f" ;;
        *) bash -n "$f" ;;
    esac || die "$f 语法错误"
}

for lib in "${libs[@]}"; do
    check_source "$lib"
    [[ $(head -n 1 "$lib") == "# >>> $lib >>>" && $(tail -n 1 "$lib") == "# <<< $lib <<<" ]] || die "$lib 边界标记无效"
done
for f in "${motd[@]}"; do check_source "$f"; done
for f in "${outputs[@]}"; do
    [[ ! -L $f && ( ! -e $f || -f $f ) ]] || die "不替换链接或特殊文件 $f"
done
[[ ! -L Debian && ! -L src && ! -L lib ]] || die '项目目录不能为符号链接'
stage=$(mktemp -d ./.lt-build.XXXXXXXX)
trap 'rm -rf -- "$stage"' EXIT
mkdir -p "$stage/Debian" "$stage/update-motd"
cp -- "${motd[@]}" "$stage/update-motd/"

# 依赖列表还规定内联顺序。模板缺少整条引用也要报错，不能发布半成品。
render() {
    local f=$1 src="src/${1##*/}" required='lib/ui.sh lib/input.sh'
    if [[ $f != ssh-check.sh ]]; then required+=' lib/log.sh'; fi
    case $f in
        Debian/golong.sh|Debian/hostname.sh|Debian/q.sh|ssh-check.sh) ;;
        *) required+=' lib/menu.sh' ;;
    esac
    case $f in
        Debian/swap.sh|Debian/xanmod-kernel.sh) required+=' lib/swap.sh' ;;
        Debian/cve-*.sh) required+=' lib/kernel.sh' ;;
        Debian/docker.sh|Debian/singbox.sh) required+=' lib/service.sh' ;;
    esac
    check_source "$src"
    awk -v src="$src" -v required="$required" '
        BEGIN { n=split(required, libs, " ") }
        NR == 1 { if ($0 !~ /^#!/) exit 1; print; next }
        NR == 2 {
            if ($0 !~ /^exit 2 # @template$/) exit 1
            print "# 由 build.sh 生成，请修改 " src " 和 lib/ 下的公共库。"
            next
        }
        /^# @include/ {
            if (++i > n || $0 != "# @include " libs[i]) exit 1
            file=libs[i]
            while ((rc=getline line < file) > 0) print line
            if (rc < 0) exit 1
            close(file); next
        }
        /^# (>>>|<<<) lib\// || /# @template/ { exit 1 }
        { print }
        END { if (i != n) exit 1 }
    ' "$src" > "$stage/$f" || die "$src 模板或依赖异常，应按顺序引用 $required"
    bash -n "$stage/$f" || die "$f 展开后语法错误"
}
for f in menu.sh "${scripts[@]}"; do render "$f"; done
[[ $(grep -cxF "$marker" "$stage/menu.sh") == 1 ]] || die 'src/menu.sh 需要一个打包插入点'

# 从同一临时目录嵌入，子脚本独立下载和整合版解包的内容完全相同。
(
    cd "$stage"
    head -n 1 menu.sh
    printf '# Linux-tools 整合版，由 build.sh 生成。入口源码见 src/menu.sh。\n'
    sed -n "3,/^${marker}\$/p" menu.sh | sed '$d'
    printf 'BUNDLED=1\n'
    for f in "${files[@]}"; do
        ! grep -qxF "$delim" "$f" || die "$f 包含保留结束标记"
        [[ -z $(tail -c 1 "$f") ]] || die "$f 末尾缺少换行"
        printf "%s() {\ncat <<'%s'\n" "payload_${f//[^A-Za-z0-9]/_}" "$delim"
        cat "$f"
        printf '%s\n}\n\n' "$delim"
    done
    printf '# @@LT_PAYLOADS_END@@\n'
    sed "1,/^${marker}\$/d" menu.sh
) > "$stage/linux-tools.sh"
bash -n "$stage/linux-tools.sh" || die '整合版语法错误'

# 完成所有模板、依赖及语法校验后，逐文件原子替换。相同输出保留时间戳。
mkdir -p Debian
changed=0
for f in "${outputs[@]}"; do
    if ! cmp -s -- "$stage/$f" "$f"; then
        chmod 755 "$stage/$f"
        mv -fT -- "$stage/$f" "$f"
        changed=$(( changed + 1 ))
    fi
done
printf '构建完成，更新 %d 个文件，整合版内置 %d 个文件，%s 字节\n' "$changed" "${#files[@]}" "$(wc -c < linux-tools.sh)"
