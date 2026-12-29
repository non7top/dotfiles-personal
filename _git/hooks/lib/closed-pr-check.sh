# Sourced by pre-commit.d/block-closed-pr-branch and pre-push.d/block-closed-pr-push.

# remote_repo <url>: print [HOST/]OWNER/REPO for an ssh/https/scp-style remote URL, fail otherwise
remote_repo() {
    local url=$1 host path
    if [[ $url =~ ^[a-z+]+://([^/@]+@)?([^/:]+)(:[0-9]+)?/(.+)$ ]]; then
        host=${BASH_REMATCH[2]} path=${BASH_REMATCH[4]}
    elif [[ $url =~ ^([^/@]+@)?([^/:]+):(.+)$ ]]; then
        host=${BASH_REMATCH[2]} path=${BASH_REMATCH[3]}
    else
        return 1
    fi
    path=${path%/} path=${path%.git}
    [[ $path =~ ^[^/]+/[^/]+$ ]] || return 1
    if [[ $host == github.com ]]; then echo "$path"; else echo "$host/$path"; fi
}

# open_pr_exists <branch> <[HOST/]OWNER/REPO pushed to>: is a PR from that owner's branch open there or in the parent?
open_pr_exists() {
    local branch=$1 head_repo=$2 owner host="" parent base
    [[ -n "$head_repo" ]] || return 1
    owner=${head_repo%/*} owner=${owner##*/}
    [[ $head_repo == */*/* ]] && host=${head_repo%%/*}/
    parent=$(gh repo view "$head_repo" --json parent --jq '.parent | select(. != null) | .owner.login + "/" + .name' 2>/dev/null || true)

    for base in "$head_repo" ${parent:+"$host$parent"}; do
        # --head matches the branch name in any fork, so the head owner has to be checked too
        gh pr list -R "$base" --head "$branch" --state open --json headRepositoryOwner --jq '.[].headRepositoryOwner.login' 2>/dev/null |
            grep -ixF -- "$owner" >/dev/null && return 0
    done
    return 1
}

# closed_pr_check <branch> <Action> <repo or ""> <head repo or "">: return 1 if the branch has a closed
# or merged PR and no open one.
# Without a repo, gh resolves it from the current directory (origin).
# gh is advisory -- missing or unauthenticated gh is a warning, not a hard failure.
closed_pr_check() {
    local branch=$1 action=$2 repo=${3:-} head_repo=${4:-} pr_state

    if ! command -v gh &>/dev/null; then
        echo "Warning: 'gh' not found; skipping closed-PR check." >&2
        return 0
    fi

    if ! gh auth status &>/dev/null; then
        echo "Warning: 'gh' is not authenticated; skipping closed-PR check." >&2
        return 0
    fi

    pr_state=$(gh pr list ${repo:+-R "$repo"} --head "$branch" --state closed --json state --jq '.[0].state' 2>/dev/null || true)

    if [[ "$pr_state" == "CLOSED" || "$pr_state" == "MERGED" ]]; then
        open_pr_exists "$branch" "$head_repo" && return 0
        echo "$action blocked: branch '$branch' has a ${pr_state} pull request." >&2
        echo "Create a new branch for your changes." >&2
        return 1
    fi
}
