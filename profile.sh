unalias gp gpf 2>/dev/null || true
gp() {
    _git_push_branch "" "$@"
}

gpf() {
    _git_push_branch --force-with-lease "$@"
}

_git_push_branch() {
    local -a push=(git push)
    if [ -n "$1" ]; then
        push+=("$1")
    fi
    shift

    if [ "$#" -eq 1 ] && [[ $1 != -* ]]; then
        local branch="refs/heads/$1" remote=""
        if git remote get-url -- "$1" >/dev/null 2>&1; then
            remote=$1
        fi
        if git show-ref --verify --quiet "$branch"; then
            if [ -n "$remote" ]; then
                printf '%s is both a remote and a local branch\n' "$1" >&2
                return 1
            fi
            remote=$(git config --default origin --get "branch.$1.remote") || return
        elif [ -n "$remote" ]; then
            branch=$(git symbolic-ref --quiet HEAD) || {
                echo 'Cannot push the current branch with a detached HEAD' >&2
                return 1
            }
        else
            printf 'No remote or local branch named %s\n' "$1" >&2
            return 1
        fi
        set -- --no-follow-tags -- "$remote" "$branch:$branch"
    fi
    "${push[@]}" "$@"
}

_gp() {
    local branch
    COMPREPLY=()
    if (( COMP_CWORD == 1 || COMP_CWORD == 2 )); then
        while IFS= read -r branch; do
            if [[ $branch == "$2"* ]]; then
                COMPREPLY+=("$branch")
            fi
        done < <(git for-each-ref --format='%(refname:lstrip=2)' refs/heads 2>/dev/null)
    fi
}
complete -o default -F _gp gp gpf

gl() {
    if git show-ref --verify --quiet refs/remotes/origin/gh-pages; then
        git lolao "$@"
    else
        git lola "$@"
    fi
}

# We only install nvim and not vim so let's make vim shortcut to nvim
alias vim='nvim'

# Rank resume commands by literal occurrence count across Claude and Codex histories.
which_agent() {
    if [ "$#" -ne 1 ]; then
        echo 'Usage: which_agent STRING' >&2
        return 2
    fi
    local directory matches file session_id count
    local -a histories=()
    for directory in "$HOME/.claude/projects" "$HOME/.codex/sessions" "$HOME/.codex/archived_sessions"; do
        if [ -d "$directory" ]; then
            histories+=("$directory")
        fi
    done
    if [ "${#histories[@]}" -eq 0 ]; then
        return 1
    fi
    matches=$(grep -rlF --include='*.jsonl' -- "$1" "${histories[@]}") || return $?
    while IFS= read -r file; do
        count=$(grep -oF -- "$1" "$file" | wc -l)
        case "$file" in
            "$HOME/.codex/"*)
                # Subagents have their own id; session_id identifies the main session.
                session_id=$(head -n 1 "$file" | jq -er '.payload | .session_id // .parent_thread_id // .id') || return $?
                printf '%s\tcodex resume %q\n' "$count" "$session_id"
                ;;
            *)
                session_id=${file##*/}
                printf '%s\tclaude --resume %q\n' "$count" "${session_id%.jsonl}"
                ;;
        esac
    done <<< "$matches" | awk -F '\t' '
        { counts[$2] += $1 }
        END { for (command in counts) printf "%d\t%s\n", counts[command], command }
    ' | sort -k1,1nr -k2
}

## Julia shortcuts

jp() {
	cd ~/.julia/dev
	if [ "$#" -ge 1 ]; then
		cd $1
	fi
}

jclone() {
	cd ~/.julia/dev
    git clone "git@github.com:$1/$2.jl.git" && mv $2.jl $2 && cd $2
}

alias jformat="julia -e 'using JuliaFormatter; format(\"src\"); format(\"test\")'"
alias jformatall="julia -e 'using JuliaFormatter; format(\".\", verbose=true)'"
alias pluto="julia -e 'import Pluto; Pluto.run()'"

export PATH="$HOME/.juliaup/bin:$HOME/.julia/bin${PATH:+:$PATH}"

# Julia REPL for Vim
jv() {
    julia "$@" -i -e 'using Revise; using REPLSmuggler; smuggle()'
}

jt() {
    if [ -f test/Project.toml ]; then
        jv --project=test
    else
        jv --project
    fi
}

jd() {
    jv --project=docs
}

# Rebase BRANCH (default: the current one) onto BASE (default: main) after some
# of its first commits were squash-merged into BASE on GitHub. A prefix of the
# branch is considered merged if its diff matches a commit of BASE, prefixes are
# matched one after the other so several stacked PRs merged separately are
# detected. Rebase BRANCH in its worktree if checked out, or use `git replay`
# otherwise. Move local branches with the rewritten commits, skipping dirty
# worktrees.
rebase_merged() {
    local branch=${1:-$(git branch --show-current)} base=${2:-main}
    local upstream fork from last id commit squashed worktree
    if [ -z "$branch" ]; then
        echo 'Usage: rebase_merged [BRANCH [BASE]]' >&2
        return 2
    fi
    git rev-parse --verify -q "refs/heads/$branch" >/dev/null || {
        echo "No branch $branch" >&2
        return 1
    }
    upstream=$base
    if git rev-parse --verify -q "refs/remotes/origin/$base" >/dev/null; then
        git fetch -q origin "$base" || return $?
        upstream=origin/$base
    fi
    fork=$(git merge-base "$upstream" "$branch") || return $?
    squashed=$(git log -p --no-merges "$fork..$upstream" | git patch-id --stable | cut -d' ' -f1)
    from=$fork
    last=
    for commit in $(git rev-list --reverse "$fork..$branch"); do
        id=$(git diff "$from" "$commit" | git patch-id --stable | cut -d' ' -f1)
        if [ -n "$id" ] && grep -qxF "$id" <<< "$squashed"; then
            from=$commit
            last=$commit
        fi
    done
    if [ -z "$last" ]; then
        echo "No prefix of $branch was squash-merged into $upstream" >&2
        return 1
    fi
    echo "Dropping $(git rev-list --count "$fork..$last") commits of $branch up to $(git log -1 --format='%h %s' "$last")"

    local ref old new changes refs
    local -A worktrees=() tips=() rewritten=()
    refs=$(git for-each-ref --format='%(refname)%09%(objectname)%09%(worktreepath)' refs/heads) || return
    while IFS=$'\t' read -r ref old worktree; do
        if [ -n "$worktree" ]; then
            worktrees[$ref]=$worktree
            tips[$ref]=$old
        fi
    done <<< "$refs"

    local target=refs/heads/$branch
    if [ -n "${worktrees[$target]-}" ]; then
        # --update-refs skips checked-out branches. Capture Git's old/new
        # commit pairs on fd 3, separate from the usual rebase output.
        changes=$(git -C "${worktrees[$target]}" \
            -c hook.rebase-merged.event=post-rewrite \
            -c "hook.rebase-merged.command=sh -c 'cat >&3'" \
            rebase --update-refs --onto "$upstream" "$last" 3>&1 >&2) || return
        while read -r old new; do
            if [ -n "$old" ]; then
                rewritten[$old]=$new
            fi
        done <<< "$changes"

        # Git omits commits that became empty from post-rewrite. Their
        # branches follow the rewritten parent, as with --update-refs.
        local parent onto
        onto=$(git rev-parse "$upstream") || return
        if [ -n "$changes" ] || [ "$(git rev-parse "$target")" = "$onto" ]; then
            rewritten[$last]=$onto
        fi
        while read -r old parent; do
            if [ -n "$parent" ] && [ -z "${rewritten[$old]-}" ]; then
                rewritten[$old]=${rewritten[$parent]-}
            fi
        done < <(git rev-list --reverse --topo-order --parents "$last..${tips[$target]}")
        unset 'rewritten[$last]'
    else
        # Apply only branches without worktrees in the ref transaction.
        # Moving a checked-out ref directly leaves its index out of sync.
        changes=$(git replay --contained --ref-action=print --onto "$upstream" "$last..$branch") || {
            echo "Conflict, run: wt switch $branch && git rebase --update-refs --onto $upstream $last" >&2
            return 1
        }
        if [ -z "$changes" ]; then
            return 0
        fi
        local -a other_refs=()
        while read -r _ ref new old; do
            if [ -n "${worktrees[$ref]-}" ]; then
                rewritten[$old]=$new
            else
                other_refs+=("update $ref $new $old")
            fi
        done <<< "$changes"
        printf '%s\n' "${other_refs[@]}" | git update-ref --stdin || return
    fi

    local failed=0
    for ref in "${!worktrees[@]}"; do
        old=${tips[$ref]}
        new=${rewritten[$old]-}
        if [ -n "$new" ] && [ "$ref" != "$target" ]; then
            _rebase_merged_worktree "${worktrees[$ref]}" "$ref" "$old" "$new" || failed=1
        fi
    done
    return "$failed"
}

_rebase_merged_worktree() {
    local worktree=$1 ref=$2 old=$3 new=$4 status
    if [ "$(git -C "$worktree" symbolic-ref -q HEAD)" != "$ref" ] ||
       [ "$(git -C "$worktree" rev-parse HEAD)" != "$old" ]; then
        echo "Skipping $ref because its worktree changed" >&2
        return 0
    fi
    status=$(git -C "$worktree" status --porcelain -unormal --ignore-submodules=none) || return
    if [ -n "$status" ]; then
        echo "Skipping $ref because $worktree has local changes" >&2
        return 0
    fi
    git -C "$worktree" switch --no-overwrite-ignore -C "${ref#refs/heads/}" "$new"
}
