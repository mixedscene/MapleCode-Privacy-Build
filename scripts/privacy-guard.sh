#!/usr/bin/env bash
# 隐私构建防泄漏检查，在已打好补丁的上游源码上运行。任一项不满足即失败，不出包。
# 用法：scripts/privacy-guard.sh <源码目录> [--update-baseline]
#
# 1. 固定断言：Maple_AI 账户与 T3 不启动、更新只读本仓库清单。文件被上游移动或改名时同样判失败。
# 2. 入口基线：统计 Maple_AI / T3 模块以外的代码对这些模块和服务地址的引用次数（按文件）。
#    出现新文件或次数增加，说明上游可能新加了入口，需要人工确认后再用 --update-baseline 刷新基线。
set -euo pipefail

src=${1:?用法: privacy-guard.sh <源码目录> [--update-baseline]}
mode=${2:-}
here=$(cd "$(dirname "$0")/.." && pwd)
baseline="$here/patches/guard-baseline.txt"
manifest_url="https://github.com/mixedscene/MapleCode-Privacy-Build/releases/latest/download/update.json"
pkg="app/src/main/kotlin/io/github/mangi/eta"

cd "$src"
failures=0
fail() { echo "::error::$*"; failures=$((failures + 1)); }

# 文件里必须有这段原文。
must_contain() {
  local file=$1 text=$2 why=$3
  if [[ ! -f "$file" ]]; then
    fail "${why}：找不到 $file"
  elif ! grep -qF -- "$text" "$file"; then
    fail "${why}：$file 里没有 \`$text\`"
  fi
}

# 扩展正则在给定范围内不得命中；第三个参数之后是要排除的路径片段。
must_not_match() {
  local why=$1 pattern=$2
  shift 2
  local hits
  hits=$(grep -rnE --include='*.kt' --include='*.kts' -- "$pattern" app/src/main app/build.gradle.kts || true)
  local exclude
  for exclude in "$@"; do
    hits=$(printf '%s\n' "$hits" | grep -vF -- "$exclude" || true)
  done
  if [[ -n "$hits" ]]; then
    fail "$why"
    printf '%s\n' "$hits"
  fi
}

echo "== 固定断言"
must_not_match "Maple_AI 账户不得在启动时初始化" 'MapleAccountRepository\.init\('
must_not_match "T3 只能在 data/t3 内部使用" 'T3Repository\.get\(' "$pkg/data/t3/"
must_not_match "不得显示 T3 启动弹窗" 'T3StartupDialogs\(' "$pkg/ui/components/maple/T3StartupDialogs.kt"
must_not_match "不得内置 Maple_AI 模型服务商" 'id = MAPLE_AI_ID'
must_not_match "更新检查不得查询 T3" 'checkUpdate\(currentVersion\)' "$pkg/data/t3/"
must_contain "$pkg/data/account/MapleAccountRepository.kt" \
  'MutableStateFlow<MapleAccountState>(MapleAccountState.SignedOut)' "Maple_AI 账户初始状态必须是未登录"
must_contain "$pkg/data/update/AppUpdateStore.kt" 't3 = { null }' "更新检查必须跳过 T3"
must_contain "$pkg/data/update/AppUpdateChecker.kt" "\"$manifest_url\"" "更新清单必须指向隐私构建仓库"
must_contain "$pkg/ui/app/AgentAppRoot.kt" 'updateStore.checkAtLaunch()' "启动时要检查隐私构建的更新"

echo "== 入口基线"
pattern='io\.github\.mangi\.eta\.(data\.account|data\.t3|ui\.screens\.account)\.|MapleAccountRepository\.|T3Repository|T3Api|MapleBrand\.(ACCOUNT_BASE_URL|API_BASE_URL|OPENAI_BASE_URL|PRICING_URL|CONNECT_GUIDE_URL|CONSOLE_URL|WALLET_URL|SUPPORT_URL|TELEGRAM_[A-Z_]+)|mapleai\.dev|t3yanzheng|t3data'
# Maple_AI 与 T3 模块自身不计入：只要外部没有入口，模块内部的代码就不会运行。
modules="^($pkg/data/account/|$pkg/data/t3/|$pkg/ui/screens/account/|$pkg/core/MapleBrand\.kt:)"
current=$(mktemp)
trap 'rm -f "$current"' EXIT
{ grep -rcE --include='*.kt' --include='*.xml' -- "$pattern" app/src/main || true; } \
  | grep -vE -- ':0$' | grep -vE -- "$modules" \
  | awk -F: '{ print $1 " " $NF }' | LC_ALL=C sort > "$current"

if [[ "$mode" == "--update-baseline" ]]; then
  cp "$current" "$baseline"
  echo "已刷新基线 ${baseline}（$(wc -l < "$baseline" | tr -d ' ') 个文件）。"
elif [[ ! -f "$baseline" ]]; then
  fail "缺少基线 ${baseline}，先在确认过的源码上运行 --update-baseline。"
else
  changes=$(awk 'NR == FNR { base[$1] = $2; next }
    !($1 in base) { print "NEW " $1 " " $2; next }
    $2 > base[$1] { print "MORE " $1 " " base[$1] " " $2 }' "$baseline" "$current")
  awk 'NR == FNR { now[$1] = 1; next } !($1 in now) { print "已不再引用：" $1 }' "$current" "$baseline"
  if [[ -n "$changes" ]]; then
    fail "Maple_AI / T3 模块外出现新的引用，确认不会联网或已在补丁里处理后，用 --update-baseline 刷新基线。"
    while read -r kind file before after; do
      if [[ "$kind" == "NEW" ]]; then
        echo "新文件 ${file}（$before 处）："
      else
        echo "${file}：$before → $after 处："
      fi
      grep -nE -- "$pattern" "$file" | sed 's/^/    /'
    done <<< "$changes"
  fi
fi

if (( failures > 0 )); then
  echo "防泄漏检查失败：$failures 项。"
  exit 1
fi
echo "防泄漏检查通过。"
