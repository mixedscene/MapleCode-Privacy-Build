#!/usr/bin/env bash
# 隐私构建防泄漏检查，在已打好补丁的上游源码上运行。任一项不满足即失败，不出包。
# 用法：scripts/privacy-guard.sh <源码目录> [--update-baseline]
#
# 1. 固定断言：Maple_AI 账户与 T3 不启动、更新只读本仓库清单。文件被上游移动或改名时同样判失败。
# 2. 入口基线：逐条记录模块外的引用（文件路径 + 代码行，保留重复行）。
#    新引用、同次数替换和重复调用均需复核，需要人工确认后再用 --update-baseline 刷新基线。
set -euo pipefail

src=${1:?用法: privacy-guard.sh <源码目录> [--update-baseline]}
mode=${2:-}
if [[ -n "$mode" && "$mode" != "--update-baseline" ]]; then
  echo "未知参数：$mode" >&2
  exit 2
fi
here=$(cd "$(dirname "$0")/.." && pwd)
baseline="$here/patches/guard-baseline.txt"
allowlist="$here/patches/guard-allowlist.txt"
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
# 模块自身保留在源码中；这里检查其外部入口。
modules="^($pkg/data/account/|$pkg/data/t3/|$pkg/ui/screens/account/|$pkg/core/MapleBrand[.]kt:)"
scratch=$(mktemp -d)
trap 'rm -f -- "$scratch/raw" "$scratch/all" "$scratch/current"; rmdir -- "$scratch"' EXIT
current="$scratch/current"
status=0
grep -rHE --include='*.kt' --include='*.kts' --include='*.xml' -- "$pattern" app/src/main app/build.gradle.kts > "$scratch/raw" || status=$?
if (( status > 1 )); then
  echo "::error::扫描源码失败，拒绝生成基线或发布。"
  exit 1
fi
awk -v modules="$modules" '
  $0 !~ modules {
    splitAt = index($0, ":")
    file = substr($0, 1, splitAt - 1)
    code = substr($0, splitAt + 1)
    sub(/^[[:space:]]+/, "", code)
    sub(/[[:space:]]+$/, "", code)
    print file "\t" code
  }' "$scratch/raw" | LC_ALL=C sort > "$scratch/all"

# 精确到文件与完整导入行，不放行整个 account 包或任意调用。
if [[ ! -f "$allowlist" ]]; then
  fail "缺少精确导入白名单 $allowlist"
  cp "$scratch/all" "$current"
else
  awk 'FILENAME == ARGV[1] { if ($0 !~ /^#/ && NF) allowed[$0] = 1; next } !($0 in allowed)' \
    "$allowlist" "$scratch/all" > "$current"
fi

if [[ "$mode" == "--update-baseline" ]]; then
  # 固定断言不通过时绝不覆盖已审核的基线。
  if (( failures > 0 )); then
    echo "固定断言失败，基线未改动。"
    exit 1
  fi
  if [[ -f "$baseline" ]]; then
    echo "待审核的新引用："
    LC_ALL=C comm -13 "$baseline" "$current"
  fi
  cp "$current" "$baseline"
  echo "已刷新基线 $baseline（$(wc -l < "$baseline" | tr -d ' ') 条引用）。请审核差异后提交。"
elif [[ ! -f "$baseline" ]]; then
  fail "缺少基线 $baseline，先在确认过的源码上运行 --update-baseline。"
else
  changes=$(LC_ALL=C comm -13 "$baseline" "$current")
  removed=$(LC_ALL=C comm -23 "$baseline" "$current")
  if [[ -n "$removed" ]]; then
    echo "已不再引用（不阻塞构建）："
    printf '%s\n' "$removed"
  fi
  if [[ -n "$changes" ]]; then
    fail "出现新的 Maple_AI / T3 引用；人工确认后才可用 --update-baseline 刷新基线。"
    printf '%s\n' "$changes"
  fi
fi

if (( failures > 0 )); then
  echo "防泄漏检查失败：$failures 项。"
  exit 1
fi
echo "防泄漏检查通过。"
