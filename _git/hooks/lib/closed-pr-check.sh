# Sourced by pre-commit.d/block-closed-pr-branch and pre-push.d/block-closed-pr-push.
# GitHub is queried with gh, GitLab with glab, Codeberg with cb (+ jq).

# remote_parts <url>: print "HOST PATH" for an ssh/https/scp-style remote URL, fail otherwise
remote_parts() {
    local url=$1 host path
    if [[ $url =~ ^[a-z+]+://([^/@]+@)?([^/:]+)(:[0-9]+)?/(.+)$ ]]; then
        host=${BASH_REMATCH[2]} path=${BASH_REMATCH[4]}
    elif [[ $url =~ ^([^/@]+@)?([^/:]+):(.+)$ ]]; then
        host=${BASH_REMATCH[2]} path=${BASH_REMATCH[3]}
    else
        return 1
    fi
    path=${path%/} path=${path%.git}
    [[ $path =~ ^[^/]+(/[^/]+)+$ ]] || return 1
    echo "$host $path"
}

# forge_of <host>: self-hosted GitLab is recognised by its name or by being in glab's config
forge_of() {
    local config=${GLAB_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/glab-cli}/config.yml
    case $1 in
        github.com) echo github ;;
        codeberg.org) echo forgejo ;;
        *gitlab*) echo gitlab ;;
        *) if grep -qxE " +${1//./\\.}:" "$config" 2>/dev/null; then echo gitlab; else echo github; fi ;;
    esac
}

urlencode() {
    local LC_ALL=C s=$1 out="" c i
    for ((i = 0; i < ${#s}; i++)); do
        c=${s:i:1}
        [[ $c == [a-zA-Z0-9._~-] ]] || printf -v c '%%%02X' "$(($(printf '%d' "'$c") & 255))"
        out+=$c
    done
    echo "$out"
}

# github_state <branch> <-R repo or ""> <HOST or ""> <PATH or "">: print CLOSED/MERGED if that blocks
github_state() {
    local branch=$1 repo=$2 host=$3 path=$4 state spec parent base prefix=""
    state=$(gh pr list ${repo:+-R "$repo"} --head "$branch" --state closed --json state --jq '.[0].state' 2>/dev/null) || return 1
    [[ "$state" == "CLOSED" || "$state" == "MERGED" ]] || return 0

    if [[ $path =~ ^[^/]+/[^/]+$ ]]; then
        [[ $host == github.com ]] || prefix=$host/
        spec=$prefix$path
        parent=$(gh repo view "$spec" --json parent --jq '.parent | select(. != null) | .owner.login + "/" + .name' 2>/dev/null || true)
        for base in "$spec" ${parent:+"$prefix$parent"}; do
            # --head matches the branch name in any fork, so the head owner has to be checked too
            gh pr list -R "$base" --head "$branch" --state open --json headRepositoryOwner --jq '.[].headRepositoryOwner.login' 2>/dev/null |
                grep -ixF -- "${path%/*}" >/dev/null && return 0
        done
    fi
    echo "$state"
}

# gitlab_state <branch> <HOST> <PATH>: as github_state
gitlab_state() {
    local branch=$1 host=$2 path=$3 info id parent state base query
    info=$(glab api --hostname "$host" "projects/$(urlencode "$path")" \
        --jq '"\(.id) \(.forked_from_project.path_with_namespace // "")"' 2>/dev/null) || return 1
    read -r id parent <<<"$info"
    [[ $id =~ ^[0-9]+$ ]] || return 1
    query="merge_requests?per_page=100&source_branch=$(urlencode "$branch")"

    state=$(glab api --hostname "$host" "projects/$(urlencode "$path")/$query&state=all" \
        --jq "map(select(.source_project_id == $id and (.state == \"closed\" or .state == \"merged\")))[0].state // empty | ascii_upcase" 2>/dev/null) || return 1
    [[ -n "$state" ]] || return 0

    for base in "$path" ${parent:+"$parent"}; do
        glab api --hostname "$host" "projects/$(urlencode "$base")/$query&state=opened" --jq '.[].source_project_id' 2>/dev/null |
            grep -xF -- "$id" >/dev/null && return 0
    done
    echo "$state"
}

# forgejo_match <base> <branch> <owner> <open|closed>: print the state of the first matching PR
forgejo_match() {
    local base=$1 branch=$2 owner=$3 state=$4 page=1 json out
    while :; do
        json=$(cb api GET "/repos/$base/pulls?state=$state&sort=recentupdate&limit=50&page=$page" 2>/dev/null) || return 1
        # Forgejo turns head.ref into refs/pull/N/head once the branch is deleted; label keeps the name
        out=$(jq -r --arg b "$branch" --arg o "$owner" 'if length == 0 then "END" else
            first(.[] | select((.head.label == $b or .head.ref == $b)
                    and ((.head.repo.owner.login // "") | ascii_downcase) == ($o | ascii_downcase))
                | if .merged then "MERGED" elif .state == "open" then "OPEN" else "CLOSED" end) // empty end' <<<"$json") || return 1
        [[ "$out" == END ]] && return 0
        [[ -n "$out" ]] && { echo "$out"; return 0; }
        page=$((page + 1))
    done
}

# forgejo_state <branch> <PATH>: as github_state
forgejo_state() {
    local branch=$1 path=$2 owner=${2%/*} state parent base json
    state=$(forgejo_match "$path" "$branch" "$owner" closed) || return 1
    [[ -n "$state" ]] || return 0

    json=$(cb api GET "/repos/$path" 2>/dev/null || true)
    parent=$(jq -r '.parent.full_name // empty' <<<"$json" 2>/dev/null || true)
    for base in "$path" ${parent:+"$parent"}; do
        [[ -n "$(forgejo_match "$base" "$branch" "$owner" open || true)" ]] && return 0
    done
    echo "$state"
}

# closed_pr_check <branch> <Action> <pushed-to URL> [explicit]: return 1 if the branch has a closed or
# merged PR and no open one in that repo or its parent. "explicit": gh must be told the repo (-R),
# otherwise it resolves it from the current directory (origin).
# The CLIs are advisory -- a missing or failing one is a warning, not a hard failure.
closed_pr_check() {
    local branch=$1 action=$2 url=$3 explicit=${4:-} parts host="" path="" forge=github cli repo="" state

    if parts=$(remote_parts "$url"); then
        read -r host path <<<"$parts"
        forge=$(forge_of "$host")
    fi
    case $forge in
        github) cli=gh ;;
        gitlab) cli=glab ;;
        forgejo) cli=cb ;;
    esac

    if ! command -v "$cli" &>/dev/null; then
        echo "Warning: '$cli' not found; skipping closed-PR check." >&2
        return 0
    fi

    if [[ $forge == github ]]; then
        if [[ -n "$explicit" ]]; then
            [[ $path =~ ^[^/]+/[^/]+$ ]] || return 0
            repo=$path
            [[ $host == github.com ]] || repo=$host/$path
        fi
        if ! gh auth status &>/dev/null; then
            echo "Warning: 'gh' is not authenticated; skipping closed-PR check." >&2
            return 0
        fi
    fi

    if [[ $forge == forgejo ]] && ! command -v jq &>/dev/null; then
        echo "Warning: 'jq' not found; skipping closed-PR check." >&2
        return 0
    fi

    if ! state=$(case $forge in
        github) github_state "$branch" "$repo" "$host" "$path" ;;
        gitlab) gitlab_state "$branch" "$host" "$path" ;;
        forgejo) forgejo_state "$branch" "$path" ;;
    esac); then
        echo "Warning: '$cli' query failed; skipping closed-PR check." >&2
        return 0
    fi

    if [[ -n "$state" ]]; then
        echo "$action blocked: branch '$branch' has a ${state} pull request." >&2
        echo "Create a new branch for your changes." >&2
        return 1
    fi
}
