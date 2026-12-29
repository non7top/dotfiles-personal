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

# Each forge has <forge>_parent <repo>, <forge>_default <repo>, and, for PRs in <target> whose head
# is <branch> of <repo>, <forge>_open_bases and <forge>_closed <target> <repo> <branch>.

# live_pr <repo> <branch> [seen]: succeed if an open PR leads somewhere, else print a dead-end base
live_pr() {
    local repo=$1 branch=$2 seen="${3:-} $1:$2 " parent target base dead=""
    parent=$("${forge}_parent" "$repo")
    for target in "$repo" ${parent:+"$parent"}; do
        for base in $("${forge}_open_bases" "$target" "$repo" "$branch"); do
            dead_end "$target" "$base" "$seen" || return 0
            dead=$base
        done
    done
    echo "$dead"
    return 1
}

# dead_end <repo> <branch> <seen>: the branch was merged or closed and no open PR takes it further
dead_end() {
    local repo=$1 branch=$2 seen=$3 parent target state=""
    case $branch in main | master | develop) return 1 ;; esac
    [[ $seen != *" $repo:$branch "* ]] || return 0
    [[ $branch != "$("${forge}_default" "$repo")" ]] || return 1
    parent=$("${forge}_parent" "$repo")
    for target in "$repo" ${parent:+"$parent"}; do
        if ! state=$("${forge}_closed" "$target" "$repo" "$branch"); then
            echo "Warning: could not check target branch '$branch'." >&2
            return 1
        fi
        [[ -z "$state" ]] || break
    done
    [[ -n "$state" ]] || return 1
    ! live_pr "$repo" "$branch" "$seen" >/dev/null
}

# owned <owner>: from "owner value" lines, print the values for that owner
owned() {
    awk -v o="$1" 'tolower($1) == tolower(o) { print $2 }'
}

github_parent() {
    local prefix=""
    [[ $1 == */*/* ]] && prefix=${1%/*/*}/
    gh repo view "$1" --json parent --jq ".parent | select(. != null) | \"$prefix\" + .owner.login + \"/\" + .name" 2>/dev/null || true
}

github_default() {
    gh repo view "$1" --json defaultBranchRef --jq .defaultBranchRef.name 2>/dev/null || true
}

# --head matches the branch name in any fork, so the head owner has to be checked too
github_open_bases() {
    local owner=${2%/*}
    gh pr list -R "$1" --head "$3" --state open --json headRepositoryOwner,baseRefName \
        --jq '.[] | .headRepositoryOwner.login + " " + .baseRefName' 2>/dev/null | owned "${owner##*/}"
}

github_closed() {
    local owner=${2%/*} out
    out=$(gh pr list -R "$1" --head "$3" --state closed --json headRepositoryOwner,state \
        --jq '.[] | .headRepositoryOwner.login + " " + .state' 2>/dev/null) || return 1
    owned "${owner##*/}" <<<"$out"
}

# github_state <branch> <-R repo or ""> <HOST or ""> <PATH or "">: print "STATE [dead base]" if blocked
github_state() {
    local branch=$1 repo=$2 host=$3 path=$4 state dead="" spec
    state=$(gh pr list ${repo:+-R "$repo"} --head "$branch" --state closed --json state --jq '.[0].state' 2>/dev/null) || return 1
    [[ "$state" == "CLOSED" || "$state" == "MERGED" ]] || return 0

    if [[ $path =~ ^[^/]+/[^/]+$ ]]; then
        spec=$path
        [[ $host == github.com ]] || spec=$host/$path
        dead=$(live_pr "$spec" "$branch") && return 0
    fi
    echo "$state $dead"
}

gitlab_api() {
    glab api --hostname "$FORGE_HOST" "$1" --jq "$2" 2>/dev/null
}

gitlab_project() {
    gitlab_api "projects/$(urlencode "$1")" "$2"
}

gitlab_parent() {
    gitlab_project "$1" '.forked_from_project.path_with_namespace // empty' || true
}

gitlab_default() {
    gitlab_project "$1" '.default_branch // empty' || true
}

# gitlab_mrs <target> <repo> <branch> <state> <jq filter on the MRs whose source is repo>
gitlab_mrs() {
    local id
    id=$(gitlab_project "$2" .id) || return 1
    [[ $id =~ ^[0-9]+$ ]] || return 1
    gitlab_api "projects/$(urlencode "$1")/merge_requests?per_page=100&source_branch=$(urlencode "$3")&state=$4" \
        "map(select(.source_project_id == $id)) | $5"
}

gitlab_open_bases() {
    gitlab_mrs "$1" "$2" "$3" opened '.[].target_branch' || true
}

gitlab_closed() {
    gitlab_mrs "$1" "$2" "$3" all \
        'map(select(.state == "closed" or .state == "merged"))[0].state // empty | ascii_upcase'
}

# gitlab_state <branch> <PATH>: as github_state
gitlab_state() {
    local branch=$1 path=$2 state dead
    state=$(gitlab_closed "$path" "$path" "$branch") || return 1
    [[ -n "$state" ]] || return 0
    dead=$(live_pr "$path" "$branch") && return 0
    echo "$state $dead"
}

# forgejo_match <target> <branch> <owner> <open|closed>: print "STATE base" per matching PR;
# for closed, stop at the first page that has one
forgejo_match() {
    local target=$1 branch=$2 owner=$3 state=$4 page=1 json out
    while :; do
        json=$(cb api GET "/repos/$target/pulls?state=$state&sort=recentupdate&limit=50&page=$page" 2>/dev/null) || return 1
        [[ $(jq length <<<"$json") != 0 ]] || return 0
        # Forgejo turns head.ref into refs/pull/N/head once the branch is deleted; label keeps the name
        out=$(jq -r --arg b "$branch" --arg o "$owner" '.[] | select((.head.label == $b or .head.ref == $b)
                    and ((.head.repo.owner.login // "") | ascii_downcase) == ($o | ascii_downcase))
                | (if .merged then "MERGED" elif .state == "open" then "OPEN" else "CLOSED" end) + " " + .base.ref' <<<"$json") || return 1
        if [[ -n "$out" ]]; then
            echo "$out"
            [[ $state == open ]] || return 0
        fi
        page=$((page + 1))
    done
}

forgejo_repo() {
    cb api GET "/repos/$1" 2>/dev/null | jq -r "$2" 2>/dev/null
}

forgejo_parent() {
    forgejo_repo "$1" '.parent.full_name // empty' || true
}

forgejo_default() {
    forgejo_repo "$1" '.default_branch // empty' || true
}

forgejo_open_bases() {
    forgejo_match "$1" "$3" "${2%/*}" open | awk '{ print $2 }' || true
}

forgejo_closed() {
    local out
    out=$(forgejo_match "$1" "$3" "${2%/*}" closed) || return 1
    [[ -z "$out" ]] || echo "${out%% *}"
}

# forgejo_state <branch> <PATH>: as github_state
forgejo_state() {
    local branch=$1 path=$2 state dead
    state=$(forgejo_closed "$path" "$path" "$branch") || return 1
    [[ -n "$state" ]] || return 0
    dead=$(live_pr "$path" "$branch") && return 0
    echo "$state $dead"
}

# closed_pr_check <branch> <Action> <pushed-to URL> [explicit]: return 1 if the branch has a closed or
# merged PR and no open one, in that repo or its parent, that leads somewhere. "explicit": gh must be told the repo (-R),
# otherwise it resolves it from the current directory (origin).
# The CLIs are advisory -- a missing or failing one is a warning, not a hard failure.
closed_pr_check() {
    local branch=$1 action=$2 url=$3 explicit=${4:-} parts host="" path="" forge=github cli repo="" result state dead FORGE_HOST

    if parts=$(remote_parts "$url"); then
        read -r host path <<<"$parts"
        FORGE_HOST=$host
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

    if ! result=$(case $forge in
        github) github_state "$branch" "$repo" "$host" "$path" ;;
        gitlab) gitlab_state "$branch" "$path" ;;
        forgejo) forgejo_state "$branch" "$path" ;;
    esac); then
        echo "Warning: '$cli' query failed; skipping closed-PR check." >&2
        return 0
    fi

    if [[ -n "$result" ]]; then
        read -r state dead <<<"$result"
        echo "$action blocked: branch '$branch' has a ${state} pull request." >&2
        [[ -z "$dead" ]] || echo "Its open pull request targets '$dead', which is merged or closed itself." >&2
        echo "Create a new branch for your changes." >&2
        return 1
    fi
}
