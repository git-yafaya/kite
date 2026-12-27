#!/usr/bin/env bash
# 更新随安装包附带的分流名单 (国内网址, 国内 IP, 广告), 发新版前运行.
set -euo pipefail

BASE=https://raw.githubusercontent.com/SagerNet
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/android/app/src/main/assets/rule-sets"

# 下载中断或上游返回错误页时，保留原来的整套离线名单。
mkdir -p "$ROOT/build"
stage="$(mktemp -d "$ROOT/build/rule-sets.XXXXXX")"
trap 'rm -f "$stage"/*.srs; rmdir "$stage"' EXIT

for path in \
  sing-geosite/rule-set/geosite-cn \
  sing-geosite/rule-set/geosite-category-ads-all \
  sing-geoip/rule-set/geoip-cn; do
  file="${path##*/}.srs"
  echo "下载 $file"
  curl -fL --retry 3 -sS -o "$stage/$file" "$BASE/$path.srs"
  if [[ "$(head -c 3 "$stage/$file")" != SRS ]]; then
    echo "$file 的文件头不是 SRS，未更新名单" >&2
    exit 1
  fi
done

mkdir -p "$OUT"
mv "$stage"/*.srs "$OUT/"
ls -l "$OUT"
