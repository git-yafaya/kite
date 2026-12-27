#!/usr/bin/env bash
# 在临时项目中模拟下载，检查失败不会污染原有的三份名单。
set -euo pipefail

root="$(cd "$(dirname "$0")/../.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
assets=android/app/src/main/assets/rule-sets
mkdir -p "$work/scripts" "$work/$assets" "$work/build"
cp "$root/scripts/update_rule_sets.sh" "$work/scripts/"
export FIXTURES="$root/$assets"
export PATH="$work:$PATH"

cat > "$work/curl" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
while [[ "$1" != -o ]]; do shift; done
file=$2
case "$CASE:${file##*/}" in
  interrupted:geosite-category-ads-all.srs) printf 'SRSpart' > "$file"; exit 18 ;;
  missing:geoip-cn.srs) exit 22 ;;
  html:geosite-category-ads-all.srs) printf '<html>error</html>' > "$file"; exit 0 ;;
esac
cp "$FIXTURES/${file##*/}" "$file"
MOCK
chmod +x "$work/curl"

for file in "$FIXTURES"/*.srs; do
  printf 'old' > "$work/$assets/${file##*/}"
done
for problem in interrupted missing html; do
  if CASE="$problem" bash "$work/scripts/update_rule_sets.sh" > "$work/run.log" 2>&1; then
    echo "预期更新失败，实际成功 ($problem)" >&2
    exit 1
  fi
  for file in "$FIXTURES"/*.srs; do
    printf 'old' | cmp - "$work/$assets/${file##*/}"
  done
  [[ -z "$(ls -A "$work/build")" ]]
done
CASE=ok bash "$work/scripts/update_rule_sets.sh" > "$work/run.log"
diff -r "$FIXTURES" "$work/$assets"
[[ -z "$(ls -A "$work/build")" ]]
