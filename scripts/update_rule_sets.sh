#!/usr/bin/env bash
# 更新随安装包附带的分流名单 (国内网址, 国内 IP, 广告), 发新版前运行.
set -euo pipefail

BASE=https://raw.githubusercontent.com/SagerNet
OUT="$(cd "$(dirname "$0")/.." && pwd)/android/app/src/main/assets/rule-sets"

mkdir -p "$OUT"
for path in \
  sing-geosite/rule-set/geosite-cn \
  sing-geosite/rule-set/geosite-category-ads-all \
  sing-geoip/rule-set/geoip-cn; do
  curl -fL --retry 3 -sS -o "$OUT/${path##*/}.srs" "$BASE/$path.srs"
done
ls -l "$OUT"
