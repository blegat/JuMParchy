#!/usr/bin/env bash
# Run with bash test/rebase_merged.sh.
set -euo pipefail

source "$(dirname "$0")/../profile.sh"
mkdir -p "$HOME/Worktrees"
root=$(mktemp -d "$HOME/Worktrees/JuMParchy-rebase.XXXXXXXX")
trap 'rm -rf -- "$root"' EXIT

for method in rebase replay; do
    echo "Testing rebase_merged with git $method"
    git init -q -b main "$root/$method/main"
    cd "$root/$method/main"
    git commit -qm base --allow-empty
    git switch -qc bl/tip
    for file in a b first dropped second tip; do
        echo "$file" > "$file"
        git add "$file"
        git commit -qm "$file"
    done
    git switch -q main
    git branch bl/prefix bl/tip~4
    git merge -q --squash bl/prefix
    git commit -qm squash
    # The next upstream commit makes the middle patch redundant.
    echo upstream > upstream
    echo dropped > dropped
    git add upstream dropped
    git commit -qm upstream

    git worktree add -q -b bl/first "../bl/with spaces" bl/tip~3
    git worktree add -q -b bl/dropped ../bl/dropped bl/tip~2
    git worktree add -q -b bl/second ../bl/second bl/tip~
    git branch bl/plain bl/tip~
    if [ "$method" = rebase ]; then
        git worktree add -q ../bl/tip bl/tip
    fi

    old=$(git rev-parse bl/second)
    for branch in staged unstaged untracked; do
        git worktree add -q -b "bl/$branch" "../bl/$branch" "$old"
    done
    echo staged >> ../bl/staged/first
    git -C ../bl/staged add first
    echo unstaged >> ../bl/unstaged/first
    echo untracked > ../bl/untracked/file
    git config status.showUntrackedFiles no

    rebase_merged bl/tip

    test "$(git rev-parse bl/tip~3)" = "$(git rev-parse main)"
    test "$(git rev-parse bl/first)" = "$(git rev-parse bl/tip~2)"
    test "$(git rev-parse bl/dropped)" = "$(git rev-parse bl/first)"
    test "$(git rev-parse bl/second)" = "$(git rev-parse bl/tip~)"
    test "$(git rev-parse bl/plain)" = "$(git rev-parse bl/second)"
    test "$(git rev-parse bl/prefix)" = "$(git rev-parse "$old~3")"
    for path in "../bl/with spaces" ../bl/dropped ../bl/second; do
        test "$(cat "$path/upstream")" = upstream
        test -z "$(git -C "$path" status --porcelain -u)"
    done
    for branch in staged unstaged untracked; do
        test "$(git rev-parse "bl/$branch")" = "$old"
    done
    test "$(git -C ../bl/staged status --porcelain)" = 'M  first'
    test "$(git -C ../bl/unstaged status --porcelain)" = ' M first'
    test "$(cat ../bl/untracked/file)" = untracked
done
