#!/usr/bin/env bash
#
# 生成整合版 linux-tools.sh（方案一）：把 menu.sh 和所有子脚本合成一个文件。
#
# 用法：bash build.sh
#
# 修改了 menu.sh、lib/ 或任何子脚本之后，都要重新运行一次，再把改动和 linux-tools.sh 一起提交。
# 它先把 lib/ 里的公共界面代码同步进 menu.sh 和各子脚本，再生成整合版。
# 本脚本只读写仓库里的文本文件，不会修改系统，不需要 root。
#
# 每个子脚本会变成一个函数，例如 Debian/clear.sh -> payload_Debian_clear_sh，
# 函数用带引号的 here-document 原样输出文件内容；menu.sh 里的 fetch_script 会优先用它们。

set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"

OUT="linux-tools.sh"
MARKER="# @@LT_PAYLOADS@@"
DELIM="__LT_PAYLOAD_END__"

die() { echo "错误：$*" >&2; exit 1; }

[[ $(grep -cxF "$MARKER" menu.sh) == 1 ]] || die "menu.sh 应有且只有一个标记行：$MARKER"

# 仅打包菜单实际使用的文件。不要把编辑器备份、临时文件一同发布。
files=(
  Debian/{clear,cve-2026-98432,cve-2026-99288,docker,golong,hostname,q,singbox,ssh-keyonly,swap,xanmod-kernel}.sh
  ssh-check.sh update-motd/{20-DSH,20-DSH-32,20-DSH-mono,20-DSH-mono-32,25-sysinfo}
)
for f in menu.sh lib/{menu,ui}.sh "${files[@]}"; do
  [[ -f $f && -r $f && ! -L $f ]] || die "缺少可读的普通文件：$f"
  ! grep -q $'\r' "$f" || die "$f 包含 CR，请转换为 LF"
  case $f in
    update-motd/*) sh -n "$f" ;;
    *) bash -n "$f" ;;
  esac || die "$f 有语法错误"
done
stage=$(mktemp -d ./.lt-build.XXXXXX)
trap 'rm -rf -- "$stage"' EXIT

# ---- 第一步：把 lib/ 里的公共代码同步进各脚本 ----
# 每个脚本都要能单独下载运行，所以公共的界面代码在每个脚本里各有一份，
# 夹在 "# >>> lib/xxx.sh >>>" 和 "# <<< lib/xxx.sh <<<" 两行之间。这里用 lib/ 的最新内容替换它们。
synced=0
mkdir -p "$stage/Debian" "$stage/update-motd"
for f in menu.sh "${files[@]}"; do cp -p -- "$f" "$stage/$f"; done
for lib in lib/{menu,ui}.sh; do
  start="# >>> $lib >>>"
  end="# <<< $lib <<<"
  [[ $(head -n 1 "$lib") == "$start" && $(tail -n 1 "$lib") == "$end" ]] \
    || die "$lib 的第一行和最后一行必须是 $start / $end"
  for f in menu.sh "${files[@]}"; do
    [[ $f == *.sh ]] || continue
    # 两个标记一起丢失时，旧副本仍可能通过语法检查。
    required=1
    case "$lib:$f" in
      lib/menu.sh:Debian/golong.sh|lib/menu.sh:Debian/hostname.sh|lib/menu.sh:Debian/q.sh|lib/menu.sh:ssh-check.sh) required=0 ;;
    esac
    awk -v lib="$lib" -v start="$start" -v end="$end" -v required="$required" '
      $0 == start {
        if (++seen > 1) exit 1
        while ((rc = getline l < lib) > 0) print l
        if (rc < 0) exit 1
        close(lib); skip = 1; next
      }
      $0 == end { if (!skip) exit 1; skip = 0; next }
      !skip { print }
      END { if (skip || (required && !seen)) exit 1 }
    ' "$stage/$f" > "$stage/sync" || die "$f 中 $lib 标记异常或读取失败"
    if ! cmp -s "$stage/sync" "$stage/$f"; then
      bash -n "$stage/sync" || die "同步 $lib 后 $f 有语法错误"
      cat "$stage/sync" > "$stage/$f"
      synced=$(( synced + 1 ))
    fi
  done
done

# ---- 第二步：在临时目录里生成整合版，检查通过后才替换仓库文件 ----
tmp="$stage/$OUT"
(
  cd "$stage"
  for f in "${files[@]}"; do
    ! grep -qxF "$DELIM" "$f" || die "$f 中包含结束标记 $DELIM，请换一个标记"
  done
  head -n 1 menu.sh
  echo "#"
  echo "# ============================================================================="
  echo "#  Linux-tools 整合版：所有子脚本都已内置在本文件里，单独下载这一个文件即可使用。"
  echo "#  本文件由 build.sh 自动生成，请不要直接修改。"
  echo "#  要改功能，请修改 menu.sh 或对应的子脚本，然后重新运行 bash build.sh。"
  echo "# ============================================================================="
  # menu.sh 标记行之前的部分（去掉第一行 shebang）
  sed -n "2,/^${MARKER}\$/p" menu.sh | sed '$d'

  echo 'BUNDLED=1'
  echo "# ---- 以下为内置子脚本（共 ${#files[@]} 个） ----"
  for f in "${files[@]}"; do
    printf '%s() {\ncat <<'"'"'%s'"'"'\n' "payload_${f//[^A-Za-z0-9]/_}" "$DELIM"
    cat "$f"
    # 文件末尾没有换行时补一个，否则结束标记会和最后一行连在一起
    [[ -z $(tail -c 1 "$f") ]] || echo
    printf '%s\n}\n\n' "$DELIM"
  done

  echo '# @@LT_PAYLOADS_END@@'
  # menu.sh 标记行之后的部分
  sed "1,/^${MARKER}\$/d" menu.sh
) > "$tmp"

bash -n "$tmp" || die "生成的文件有语法错误"
chmod +x "$tmp"
for f in menu.sh "${files[@]}"; do
  if ! cmp -s "$stage/$f" "$f"; then
    mv -fT -- "$stage/$f" "$f"
    echo "已同步 $f"
  fi
done
echo "公共代码同步完成：更新了 $synced 处"
mv -fT -- "$tmp" "$OUT"
echo "已生成 $OUT：内置 ${#files[@]} 个子脚本，$(wc -c < "$OUT") 字节"
