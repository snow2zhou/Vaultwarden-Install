#!/usr/bin/env bash
# 在解压后的源码包目录中运行：还原 Git 历史，保留当前工作区内容
set -euo pipefail
cd "$(dirname "$0")"
[ -f git-history.bundle ] || { echo "未找到 Git 历史包：git-history.bundle" >&2; exit 1; }
[ -f git-restore.txt ] || { echo "未找到 Git 元数据：git-restore.txt" >&2; exit 1; }

if [ -d .git ]; then
  if [ "${FORCE:-0}" != "1" ]; then
    echo "当前目录已存在 .git；如要重建请运行：FORCE=1 bash restore-git-history.sh" >&2
    exit 1
  fi
  rm -rf .git
fi

echo '==> 初始化 Git 仓库并从 git-history.bundle 还原历史 ...'
git init -q
git fetch -q git-history.bundle '+refs/heads/*:refs/remotes/origin/*' '+refs/tags/*:refs/tags/*'

branch="$(grep -m1 '^Branch=' git-restore.txt | cut -d= -f2- || true)"
[ -n "$branch" ] || branch='main'
ref="refs/remotes/origin/$branch"
if ! git show-ref --verify --quiet "$ref"; then
  first="$(git for-each-ref --format='%(refname:short)' refs/remotes/origin | head -n1 || true)"
  [ -n "$first" ] || { echo 'Git 历史包中未找到任何分支' >&2; exit 1; }
  branch="${first#origin/}"
  ref="refs/remotes/origin/$branch"
fi

git branch -f "$branch" "$ref"
git symbolic-ref HEAD "refs/heads/$branch"
git reset -q --mixed HEAD

while IFS=$'\t' read -r name url; do
  [ -n "$name" ] && [ -n "$url" ] || continue
  if ! git remote get-url "$name" >/dev/null 2>&1; then
    git remote add "$name" "$url"
    echo "   已恢复远程：$name -> $url"
  fi
done < <(grep '^Remote=' git-restore.txt | sed 's/^Remote=//')

echo ''
echo '==> Git 历史还原完成'
echo "   当前分支：$branch"
git log -1 --oneline
echo '   当前工作区内容已保留（未执行 checkout/reset --hard），可直接 git status / commit / pull。'
