#!/usr/bin/env bash
# PreToolUse(Bash: gh pr create) で、HEAD ごとに 1 回 Codex レビューを挟む。
# 初回はレビュー結果を返して PR 作成を止め、同じ HEAD での再実行は通す。
# Codex が使えない・失敗した場合は止めずに警告だけ出す。
set -uo pipefail

allow_with_warning() {
  jq -n --arg msg "$1" '{systemMessage: $msg}'
  exit 0
}

cwd="$(jq -r '.cwd')"
cd "$cwd" 2>/dev/null || exit 0
git rev-parse --is-inside-work-tree >/dev/null 2>&1 || exit 0

head_sha="$(git rev-parse HEAD)"
marker_dir="$(git rev-parse --absolute-git-dir)/codex-reviewed"
[ -e "$marker_dir/$head_sha" ] && exit 0

base="$(git symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null || echo origin/main)"
[ "$(git rev-list --count "$base..HEAD" 2>/dev/null || echo 0)" -eq 0 ] && exit 0

companion="$(find "$HOME/.claude/plugins/cache/openai-codex/codex" -path '*/scripts/codex-companion.mjs' 2>/dev/null | sort -V | tail -1)"
[ -n "$companion" ] || allow_with_warning "Codex プラグインが見つからないため、PR 前レビューをスキップしました"

# 未コミットの変更を対象に含めないよう、 HEAD をきれいな worktree に取り出してレビューする。
worktree="$(mktemp -d)/review"
git worktree add --quiet --detach "$worktree" HEAD 2>/dev/null ||
  allow_with_warning "レビュー用 worktree を作れないため、PR 前レビューをスキップしました"
review="$(node "$companion" review --wait --cwd "$worktree" --base "$base" --scope branch 2>/dev/null)"
status=$?
git worktree remove --force "$worktree" 2>/dev/null
[ "$status" -eq 0 ] || allow_with_warning "Codex レビューが失敗したため、PR 前レビューをスキップしました"

mkdir -p "$marker_dir"
touch "$marker_dir/$head_sha"

jq -n --arg review "$review" '{
  hookSpecificOutput: {
    hookEventName: "PreToolUse",
    permissionDecision: "deny",
    permissionDecisionReason: ("PR 作成前に Codex レビューを実行しました。指摘をユーザーに報告し、対応するか判断を仰いでください。修正して commit すれば新しい HEAD で再レビューされます。この HEAD のまま gh pr create を再実行すれば通ります。\n\n" + $review)
  }
}'
