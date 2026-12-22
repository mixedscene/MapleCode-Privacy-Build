#!/usr/bin/env bash
# 把 patches/*.patch 依次以三方合并方式打到上游源码上，效果等同把 privacy 提交 rebase 到新标签。
# 用法：scripts/apply-patches.sh <上游源码目录>
# 源码目录需含完整 git 历史：三方合并要用到补丁基线（patches/BASE）里的文件版本。
set -euo pipefail

src=${1:?用法: apply-patches.sh <上游源码目录>}
here=$(cd "$(dirname "$0")/.." && pwd)

shopt -s nullglob
patches=("$here"/patches/*.patch)
if (( ${#patches[@]} == 0 )); then
  echo "::error::patches/ 下没有补丁。"
  exit 1
fi

target=$(git -C "$src" describe --tags --always 2>/dev/null || echo "当前版本")
echo "补丁基线 $(cat "$here/patches/BASE" 2>/dev/null || echo 未记录)，目标 ${target}，共 ${#patches[@]} 个补丁。"

if ! git -C "$src" \
    -c user.name="MapleCode Privacy Build" \
    -c user.email="privacy-build@users.noreply.github.com" \
    am --3way --quiet "${patches[@]}"; then
  echo "::error::补丁无法自动合并到 ${target}，需要手动处理冲突（见 scripts/refresh-patches.sh）。"
  echo "冲突文件："
  git -C "$src" diff --name-only --diff-filter=U || true
  git -C "$src" am --abort || true
  exit 1
fi

git -C "$src" log --oneline -n "${#patches[@]}"
