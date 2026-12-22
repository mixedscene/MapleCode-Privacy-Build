#!/usr/bin/env bash
# 上游新版本与补丁冲突，或要新增、修改隐私改动时，在本地重做补丁。
#
#   scripts/refresh-patches.sh start <上游克隆目录> <标签>
#     拉取上游标签，在 privacy-<标签> 分支上以三方合并方式打补丁。
#     有冲突时按 git 提示改好文件，git add 后 git am --continue，直到全部打完。
#     要新增或修改改动，就在这个分支上直接提交（或 git commit --amend / git rebase -i）。
#
#   scripts/refresh-patches.sh export <上游克隆目录> <标签>
#     把 <标签>..HEAD 的提交重新导出到 patches/，写入 patches/BASE，并刷新防泄漏基线。
#     刷新前先看一眼 privacy-guard 列出的新引用，确认不会联网再提交。
set -euo pipefail

cmd=${1:-}
work=${2:-}
tag=${3:-}
if [[ -z "$cmd" || -z "$work" || -z "$tag" ]]; then
  sed -n '2,12p' "$0"
  exit 2
fi
here=$(cd "$(dirname "$0")/.." && pwd)

case "$cmd" in
  start)
    git -C "$work" fetch --tags origin
    git -C "$work" switch -C "privacy-$tag" "$tag"
    "$here/scripts/apply-patches.sh" "$work" || {
      echo "补丁有冲突。处理方式：cd ${work}，git am --3way $here/patches/*.patch，"
      echo "解决冲突后 git add <文件> && git am --continue，全部完成后运行 export。"
      exit 1
    }
    "$here/scripts/privacy-guard.sh" "$work" || true
    echo "补丁已打完。需要调整就在 $work 的 privacy-$tag 分支上提交，然后运行 export。"
    ;;
  export)
    if ! git -C "$work" rev-parse -q --verify "refs/tags/$tag" >/dev/null; then
      echo "上游克隆里没有标签 $tag"
      exit 1
    fi
    rm -f "$here"/patches/*.patch
    git -C "$work" format-patch --quiet --zero-commit --no-signature \
      -o "$here/patches" "$tag..HEAD"
    echo "$tag" > "$here/patches/BASE"
    "$here/scripts/privacy-guard.sh" "$work" --update-baseline
    ls "$here/patches"
    ;;
  *)
    sed -n '2,12p' "$0"
    exit 2
    ;;
esac
