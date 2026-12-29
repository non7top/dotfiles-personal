#!/usr/bin/env bats
# pre-push.d/block-closed-pr-push, run directly with the pre-push stdin protocol
#   <local ref> <local sha> <remote ref> <remote sha>   (args: remote name, remote url)
# Through real git and the dispatcher: integration.bats.
#
# Contract: nothing may be pushed onto a branch whose PR is closed/merged. This hook is the
# enforcement point that lets the commit hook allow new branches cut from merged ones.

load helpers

setup() {
    common_setup
    make_origin
    make_merged_branch
    SHA=1111111111111111111111111111111111111111
    ZERO40=0000000000000000000000000000000000000000
    ZERO64=0000000000000000000000000000000000000000000000000000000000000000
}

# push_hook <remote> <refspec lines...>: feed "refs/heads/local <sha> <remote ref> <sha>" lines
push_hook() {
    local remote=$1 input=""
    shift
    for line in "$@"; do input+="$line"$'\n'; done
    run "$HOOKS/pre-push.d/block-closed-pr-push" "$remote" "${REMOTE_URL:-$T/origin.git}" <<<"$input"
}

branch_line() { echo "refs/heads/${2:-local} $SHA refs/heads/$1 $ZERO40"; }

# -- blocked ------------------------------------------------------------------------------------

@test "push onto a merged branch is blocked" {
    push_hook origin "$(branch_line "$MERGED_BR")"
    assert_failure 1
    assert_output --partial "Push blocked: branch '$MERGED_BR' has a MERGED pull request."
    assert_output --partial "Create a new branch"
    assert_gh_queried_closed_prs "$MERGED_BR"
}

@test "push of a differently named local branch onto a merged branch is blocked" {
    push_hook origin "$(branch_line "$MERGED_BR" from-merged)"
    assert_failure 1
}

@test "push onto a CLOSED (not merged) PR's branch is blocked" {
    gh_stub_pr abandoned CLOSED
    push_hook origin "$(branch_line abandoned)"
    assert_failure 1
    assert_output --partial "has a CLOSED pull request"
}

@test "branch name with a slash is queried verbatim and blocked" {
    gh_stub_pr feature/done MERGED
    push_hook origin "$(branch_line feature/done)"
    assert_failure 1
    assert_gh_queried_closed_prs feature/done
}

@test "one merged branch among several pushed refs blocks the whole push" {
    push_hook origin "$(branch_line fresh)" "$(branch_line "$MERGED_BR")" "$(branch_line fresh2)"
    assert_failure 1
    assert_output --partial "'$MERGED_BR'"
}

@test "every merged branch among the pushed refs is reported" {
    gh_stub_pr second MERGED
    push_hook origin "$(branch_line "$MERGED_BR")" "$(branch_line second)"
    assert_failure 1
    assert_output --partial "'$MERGED_BR'"
    assert_output --partial "'second'"
}

@test "a new remote sha (non-zero remote side) is still checked" {
    push_hook origin "refs/heads/x $SHA refs/heads/$MERGED_BR 2222222222222222222222222222222222222222"
    assert_failure 1
}

# -- allowed ------------------------------------------------------------------------------------

@test "push to a fresh branch name is allowed" {
    push_hook origin "$(branch_line fresh)"
    assert_success
    assert_gh_queried_closed_prs fresh
}

@test "open PR only: allowed" {
    gh_stub_pr wip OPEN
    push_hook origin "$(branch_line wip)"
    assert_success
}

@test "deleting a merged remote branch is allowed (cleanup), sha1 and sha256 zero ids" {
    push_hook origin "(delete) $ZERO40 refs/heads/$MERGED_BR $SHA"
    assert_success
    push_hook origin "(delete) $ZERO64 refs/heads/$MERGED_BR $SHA"
    assert_success
    assert_gh_not_called
}

@test "main, master and develop are skipped without asking gh" {
    for b in main master develop; do
        gh_stub_pr "$b" MERGED
        push_hook origin "$(branch_line "$b")"
        assert_success
    done
    assert_gh_not_called
}

@test "tags and other non-branch refs are skipped" {
    gh_stub_pr v1 MERGED
    push_hook origin "refs/tags/v1 $SHA refs/tags/v1 $ZERO40" "refs/heads/x $SHA refs/notes/commits $ZERO40"
    assert_success
    assert_gh_not_called
}

@test "empty ref list is allowed" {
    push_hook origin
    assert_success
}

# -- an open PR for the branch lifts the block ---------------------------------------------------

# fork_push <branch>: push to origin, which is me/fork on GitHub
fork_push() { REMOTE_URL=git@github.com:me/fork.git push_hook origin "$(branch_line "$1")"; }

@test "merged in the fork, open in the parent: allowed (issue 100)" {
    gh_stub_parent up/project
    gh_stub_pr fix/x MERGED me/fork me
    gh_stub_pr fix/x OPEN up/project me
    fork_push fix/x
    assert_success
}

@test "merged and open in the same repo, not a fork: allowed, owner case ignored" {
    gh_stub_pr again MERGED me/fork Me
    gh_stub_pr again OPEN me/fork Me
    fork_push again
    assert_success
}

@test "open PR in the parent from someone else's fork of the same branch name: blocked" {
    gh_stub_parent up/project
    gh_stub_pr fix/x MERGED me/fork me
    gh_stub_pr fix/x OPEN up/project stranger
    fork_push fix/x
    assert_failure 1
}

@test "open PR into my repo from someone else's fork: blocked" {
    gh_stub_pr fix/x MERGED me/fork me
    gh_stub_pr fix/x OPEN me/fork stranger
    fork_push fix/x
    assert_failure 1
}

@test "open PR in an unrelated repo: blocked" {
    gh_stub_parent up/project
    gh_stub_pr fix/x MERGED me/fork me
    gh_stub_pr fix/x OPEN other/project me
    fork_push fix/x
    assert_failure 1
}

# -- scope limits (documented gaps) -----------------------------------------------------------

@test "another remote: the PR is looked up in the repo named by its URL, not origin's" {
    REMOTE_URL=https://github.com/someone/fork.git push_hook fork "$(branch_line "$MERGED_BR")"
    assert_failure 1
    assert_output --partial "Push blocked: branch '$MERGED_BR' has a MERGED pull request."
    assert_gh_queried_closed_prs "$MERGED_BR"
    grep -qF -- "-R someone/fork --head $MERGED_BR --state closed" <<<"$(gh_calls)"
}

@test "another remote with an scp-style URL" {
    REMOTE_URL=git@github.com:someone/fork.git push_hook fork "$(branch_line "$MERGED_BR")"
    assert_failure 1
    grep -qF -- "-R someone/fork --head $MERGED_BR --state closed" <<<"$(gh_calls)"
}

@test "another remote on another host: the host is part of the repo" {
    REMOTE_URL=ssh://git@ghe.example.com:2222/team/app.git push_hook corp "$(branch_line "$MERGED_BR")"
    assert_failure 1
    grep -qF -- "-R ghe.example.com/team/app --head $MERGED_BR --state closed" <<<"$(gh_calls)"
}

@test "another remote with a URL that names no repo (local path): not checked" {
    push_hook backup "$(branch_line "$MERGED_BR")"
    assert_success
    assert_gh_not_called
}

# -- gh unavailable: advisory ------------------------------------------------------------------

@test "gh missing: warns and allows" {
    gh_stub_absent
    push_hook origin "$(branch_line "$MERGED_BR")"
    assert_success
    assert_output --partial "'gh' not found; skipping closed-PR check"
}

@test "gh unauthenticated: warns and allows" {
    gh_stub_auth_rc 1
    push_hook origin "$(branch_line "$MERGED_BR")"
    assert_success
    assert_output --partial "'gh' is not authenticated; skipping closed-PR check"
}

@test "gh pr list failing: allowed" {
    gh_stub_pr_list_rc 1
    push_hook origin "$(branch_line "$MERGED_BR")"
    assert_success
}

# -- the open PR's target branch ------------------------------------------------------------------

# stacked <target>: fix/x has a merged PR and an open one into <target>, all in me/app
stacked() {
    git remote set-url --push origin git@github.com:me/app.git
    gh_stub_pr fix/x MERGED me/app me
    gh_stub_pr fix/x OPEN me/app me "$1"
}

push_x() {
    run "$HOOKS/pre-push.d/block-closed-pr-push" origin git@github.com:me/app.git \
        <<<"refs/heads/fix/x $SHA refs/heads/fix/x $ZERO"
}

@test "open PR into a merged branch does not lift the block" {
    stacked feat/base
    gh_stub_pr feat/base MERGED me/app me
    push_x
    assert_failure 1
    assert_output --partial "targets 'feat/base', which is merged or closed"
}

@test "open PR into a branch that still has its own open PR: allowed" {
    stacked feat/base
    gh_stub_pr feat/base MERGED me/app me
    gh_stub_pr feat/base OPEN me/app me
    push_x
    assert_success
}

@test "open PR into a branch with no PR at all: allowed" {
    stacked release/1
    push_x
    assert_success
}

@test "a stranger's merged PR from a same-named branch does not make the target dead" {
    stacked feat/base
    gh_stub_pr feat/base MERGED me/app stranger
    push_x
    assert_success
}

@test "a dead end two levels down blocks" {
    stacked feat/b
    gh_stub_pr feat/b MERGED me/app me
    gh_stub_pr feat/b OPEN me/app me feat/a
    gh_stub_pr feat/a CLOSED me/app me
    push_x
    assert_failure 1
}

@test "open PRs that only target each other block" {
    stacked feat/b
    gh_stub_pr feat/b MERGED me/app me
    gh_stub_pr feat/b OPEN me/app me fix/x
    push_x
    assert_failure 1
}

@test "the default branch is never a dead end, whatever it is called" {
    stacked trunk
    gh_stub_default trunk
    gh_stub_pr trunk MERGED me/app me
    push_x
    assert_success
}

@test "a parent's open PR into the parent's merged branch does not lift the block" {
    stacked x
    jq 'map(select(.state != "OPEN"))' "$GH_STUB_DIR/prs.json" > "$T/prs.json"
    mv "$T/prs.json" "$GH_STUB_DIR/prs.json"
    gh_stub_parent up/app
    gh_stub_pr fix/x OPEN up/app me feat/up
    gh_stub_pr feat/up MERGED up/app up
    push_x
    assert_failure 1
}
