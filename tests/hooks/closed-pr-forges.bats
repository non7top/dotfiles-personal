#!/usr/bin/env bats
# The closed-PR check on GitLab (glab) and Codeberg (cb) remotes, run through the push hook.

load helpers

setup() {
    common_setup
    make_origin
    SHA=1111111111111111111111111111111111111111
}

# push_to <url> [branch]
push_to() {
    run "$HOOKS/pre-push.d/block-closed-pr-push" origin "$1" \
        <<<"refs/heads/local $SHA refs/heads/${2:-fix/x} 0000000000000000000000000000000000000000"
}

GL=git@gitlab.com:me/sub/app.git
CB=https://codeberg.org/me/app.git

# -- GitLab -------------------------------------------------------------------------------------

@test "gitlab: merged MR blocks, nested group path, gh not asked" {
    glab_project me/sub/app 7
    glab_mr me/sub/app fix/x merged 7
    push_to $GL
    assert_failure 1
    assert_output --partial "has a MERGED pull request"
    assert_gh_not_called
}

@test "gitlab: closed MR blocks" {
    glab_project me/sub/app 7
    glab_mr me/sub/app fix/x closed 7
    push_to $GL
    assert_failure 1
    assert_output --partial "has a CLOSED pull request"
}

@test "gitlab: merged in the fork, open in the parent: allowed" {
    glab_project me/sub/app 7 up/app
    glab_mr me/sub/app fix/x merged 7
    glab_mr up/app fix/x opened 7
    push_to $GL
    assert_success
}

@test "gitlab: another project's open MR does not lift the block" {
    glab_project me/sub/app 7 up/app
    glab_mr me/sub/app fix/x merged 7
    glab_mr up/app fix/x opened 99
    push_to $GL
    assert_failure 1
}

@test "gitlab: another project's merged MR does not block" {
    glab_project me/sub/app 7
    glab_mr me/sub/app fix/x merged 99
    push_to $GL
    assert_success
}

@test "gitlab: a self-hosted host listed in glab's config is queried with glab" {
    mkdir -p "$HOME/.config/glab-cli"
    printf 'hosts:\n    git.example.org:\n        api_protocol: https\n' > "$HOME/.config/glab-cli/config.yml"
    glab_project me/app 7
    glab_mr me/app fix/x merged 7
    push_to ssh://git@git.example.org:22/me/app.git
    assert_failure 1
    assert_gh_not_called
}

@test "gitlab: failing query warns and allows" {
    push_to $GL
    assert_success
    assert_output --partial "'glab' query failed; skipping"
}

@test "gitlab: glab missing: warns and allows" {
    rm "$T/bin/glab"
    export PATH="$T/bin:/usr/bin:/bin"
    push_to $GL
    assert_success
    assert_output --partial "'glab' not found"
}

@test "gitlab: open MR into a merged branch does not lift the block" {
    glab_project me/app 7
    glab_mr me/app fix/x merged 7
    glab_mr me/app fix/x opened 7 feat/base
    glab_mr me/app feat/base merged 7
    push_to git@gitlab.com:me/app.git
    assert_failure 1
    assert_output --partial "targets 'feat/base'"
}

@test "gitlab: open MR into a live branch: allowed" {
    glab_project me/app 7
    glab_mr me/app fix/x merged 7
    glab_mr me/app fix/x opened 7 feat/base
    push_to git@gitlab.com:me/app.git
    assert_success
}

# -- Codeberg -----------------------------------------------------------------------------------

@test "codeberg: merged PR blocks even after the branch was deleted" {
    cb_repo me/app
    cb_pr me/app fix/x merged me deleted
    push_to $CB
    assert_failure 1
    assert_output --partial "has a MERGED pull request"
    assert_gh_not_called
}

@test "codeberg: closed PR on a later page blocks" {
    cb_repo me/app
    cb_pr me/app a merged me
    cb_pr me/app b merged me
    cb_pr me/app fix/x closed me
    push_to $CB
    assert_failure 1
    assert_output --partial "has a CLOSED pull request"
}

@test "codeberg: merged in the fork, open in the parent: allowed" {
    cb_repo me/app up/app
    cb_repo up/app
    cb_pr me/app fix/x merged me
    cb_pr up/app fix/x open me
    push_to $CB
    assert_success
}

@test "codeberg: a stranger's open PR does not lift the block" {
    cb_repo me/app up/app
    cb_repo up/app
    cb_pr me/app fix/x merged me
    cb_pr up/app fix/x open stranger
    push_to $CB
    assert_failure 1
}

@test "codeberg: a stranger's merged PR does not block" {
    cb_repo me/app
    cb_pr me/app fix/x merged stranger
    push_to $CB
    assert_success
}

@test "codeberg: failing query warns and allows" {
    push_to $CB
    assert_success
    assert_output --partial "'cb' query failed; skipping"
}

@test "codeberg: open PR into a merged branch does not lift the block" {
    cb_repo me/app
    cb_pr me/app fix/x merged me
    cb_pr me/app fix/x open me - feat/base
    cb_pr me/app feat/base merged me
    push_to $CB
    assert_failure 1
    assert_output --partial "targets 'feat/base'"
}

@test "codeberg: one of two open PRs leads somewhere: allowed" {
    cb_repo me/app
    cb_pr me/app fix/x merged me
    cb_pr me/app fix/x open me - feat/base
    cb_pr me/app fix/x open me
    cb_pr me/app feat/base merged me
    push_to $CB
    assert_success
}

# -- through the commit hook --------------------------------------------------------------------

@test "commit hook: merged PR on a codeberg origin blocks" {
    git switch -q -c fix/x --no-track
    git config branch.fix/x.remote origin
    git config branch.fix/x.merge refs/heads/master
    git remote set-url origin $CB
    export GIT_ALLOW_PROTOCOL=file
    cb_repo me/app
    cb_pr me/app fix/x merged me
    run "$HOOKS/pre-commit.d/block-closed-pr-branch"
    assert_failure 1
    assert_output --partial "Commit blocked"
}
