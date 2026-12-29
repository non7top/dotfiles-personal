#!/usr/bin/env bats
# _bin/git-gcl: local branch cleanup against origin/<default>, in scratch repos

load ../hooks/helpers

setup() {
    common_setup
    git config --global alias.cd "$(git config -f "$REPO/_gitconfig" alias.cd)"
    make_origin
    GCL=$REPO/_bin/git-gcl
}

# merged_on_origin <branch>: a branch with a commit that origin/master got by a merge commit,
# leaving the local master stale; back on master afterwards
merged_on_origin() {
    git switch -q -c "$1"
    commit_file "$1-file"
    git_nohooks push -q origin "$1"
    git switch -q master
    git clone -q "$T/origin.git" "$T/other" 2>/dev/null
    git -C "$T/other" -c core.hooksPath=/dev/null merge -q --no-ff -m "merge $1" "origin/$1"
    git -C "$T/other" -c core.hooksPath=/dev/null push -q origin master
}

has_branch() { git show-ref --verify --quiet "refs/heads/$1"; }

@test "a branch merged on origin by a merge commit is deleted while HEAD is elsewhere" {
    merged_on_origin done
    git switch -q -c wip
    commit_file wip-file
    run "$GCL"
    assert_success
    ! has_branch done
}

@test "a branch with commits origin does not have is kept" {
    git switch -q -c wip
    commit_file wip-file
    git switch -q master
    merged_on_origin done
    run "$GCL"
    assert_success
    has_branch wip
}

@test "a branch at the tip of origin/master has no work yet and is kept" {
    merged_on_origin done
    git fetch -q
    git branch fresh origin/master
    run "$GCL"
    assert_success
    assert_output --partial "Skip branch fresh: no commits of its own"
    has_branch fresh
}

@test "-n only lists what would be deleted" {
    merged_on_origin done
    git fetch -q  # -n skips the fetch, so origin/master must already know
    git switch -q -c wip
    commit_file wip-file
    run "$GCL" -n
    assert_success
    assert_output --partial "would run: git branch -D done"
    has_branch done
}

@test "a merged branch checked out in a worktree with changes is kept" {
    merged_on_origin done
    git fetch -q
    git worktree add -q "$T/wt" done
    echo dirty > "$T/wt/untracked"
    run "$GCL"
    assert_success
    has_branch done
}

@test "a branch whose non-merge commits landed individually on origin/master is deleted" {
    git switch -q -c feat-cherry
    commit_file cherry-1
    commit_file cherry-2
    git_nohooks push -q origin feat-cherry
    git switch -q master
    commit_file master-advance
    git_nohooks push -q origin master
    git clone -q "$T/origin.git" "$T/other" 2>/dev/null
    git -C "$T/other" -c core.hooksPath=/dev/null cherry-pick "$(git rev-parse feat-cherry~1)" "$(git rev-parse feat-cherry)"
    git -C "$T/other" -c core.hooksPath=/dev/null push -q origin master
    git switch -q -c wip
    commit_file wip-file
    run env NO_COLOR=1 "$GCL"
    assert_success
    ! has_branch feat-cherry
}

@test "an unmerged branch is skipped with ahead/behind and unapplied commit count" {
    git switch -q -c unmerged-br
    commit_file unmerged-file
    git switch -q master
    commit_file master-advance
    git_nohooks push -q origin master
    run "$GCL"
    assert_success
    assert_output --partial "Skip branch unmerged-br: not merged (ahead 1, behind 1; 1 unapplied)"
    has_branch unmerged-br
}

@test "a branch merged into another remote branch reports merged into origin/<other>" {
    git switch -q -c staging
    commit_file staging-file
    git_nohooks push -q -u origin staging
    git switch -q -c topic staging
    commit_file topic-file
    git_nohooks push -q -u origin topic
    git clone -q "$T/origin.git" "$T/other" 2>/dev/null
    git -C "$T/other" -c core.hooksPath=/dev/null checkout -q staging
    git -C "$T/other" -c core.hooksPath=/dev/null merge -q --no-ff -m "merge topic" origin/topic
    git -C "$T/other" -c core.hooksPath=/dev/null push -q origin staging
    git switch -q master
    run "$GCL"
    assert_success
    assert_output --partial "Skip branch topic: merged into origin/staging"
    has_branch topic
}

@test "leftover stashes report fully merged, partially merged, and unmerged stashes" {
    git switch -q -c stash-branch
    commit_file merged-file "merged-content"
    git reset -q HEAD~1
    git_nohooks add merged-file
    git_nohooks stash push -m "WIP on stash-branch: stash with merged content" merged-file
    git switch -q master
    commit_file merged-file "merged-content"
    git_nohooks push -q origin master
    git switch -q -c unmerged-stash-branch
    echo "unmerged-content" > unmerged-file
    git_nohooks add unmerged-file
    git_nohooks stash push -m "WIP on unmerged-stash-branch: unmerged stash" unmerged-file
    git switch -q master
    git branch -D unmerged-stash-branch stash-branch
    run env NO_COLOR=1 "$GCL"
    assert_success
    assert_output --partial "Start checking leftover stashes"
    assert_output --partial "stash@{1}"
    assert_output --partial "fully merged (all 1 files in origin/master)"
    assert_output --partial "drop with: git stash drop stash@{1}"
    assert_output --partial "stash@{0}"
    assert_output --partial "on unmerged-stash-branch (branch gone)): not merged"
    assert_output --partial "Finish checking leftover stashes"
}

@test "-r: an unmerged remote branch is skipped with the real reason, not merged into itself" {
    git switch -q -c feat/x
    commit_file feat-file
    git_nohooks push -q origin feat/x
    git switch -q master
    commit_file master-advance
    git_nohooks push -q origin master
    run env NO_COLOR=1 "$GCL" -r
    assert_success
    assert_output --partial "Skip remote branch feat/x: not merged (ahead 1, behind 1; 1 unapplied)"
    refute_output --partial "merged into origin/feat/x"
}

# -- merged PRs on other forges -----------------------------------------------------------------

# forge_origin <host>: origin becomes git@<host>:me/app.git, served from $T/forge by a fake ssh;
# feat has one commit that master does not have
forge_origin() {
    mkdir -p "$T/forge/me"
    git switch -q -c feat
    commit_file feat-file
    git switch -q master
    SHA=$(git rev-parse feat)
    git clone -q --bare "$T/origin.git" "$T/forge/me/app.git"
    printf '#!/usr/bin/env bash\ncd %q && eval "${!#}"\n' "$T/forge" > "$T/bin/fake-ssh"
    chmod +x "$T/bin/fake-ssh"
    export GIT_SSH_COMMAND=$T/bin/fake-ssh GIT_SSH_VARIANT=simple
    git remote set-url origin "git@$1:me/app.git"
}

# pr_ref <repo> <number>: the forge's refs/pull/<number>/head at feat's commit
pr_ref() { git_nohooks push -q "$T/forge/$1.git" "feat:refs/pull/$2/head"; }

cb_pull() {
    mkdir -p "$GH_STUB_DIR/cb/${1/\//_}/pulls"
    echo "{\"merged\":$3}" > "$GH_STUB_DIR/cb/${1/\//_}/pulls/$2.json"
}

fj_pull() {
    mkdir -p "$GH_STUB_DIR/fj"
    printf 'Title #%s\nBy me \xe2\x80\x94 %s \xe2\x80\x94 +1 -0\n' "$2" "$3" > "$GH_STUB_DIR/fj/${1/\//_}_$2"
}

run_gcl() {
    run env NO_COLOR=1 "$GCL"
    assert_success
}

@test "gitlab: a branch whose head has a merged MR is deleted" {
    forge_origin gitlab.com
    glab_project me/app 7
    add_json "$GH_STUB_DIR/glab/me%2Fapp.mrs.json" "{\"source_branch\":\"feat\",\"state\":\"merged\",\"sha\":\"$SHA\"}"
    run_gcl
    ! has_branch feat
    assert_gh_not_called
}

@test "gitlab: a merged MR for an older commit keeps the branch" {
    forge_origin gitlab.com
    glab_project me/app 7
    add_json "$GH_STUB_DIR/glab/me%2Fapp.mrs.json" '{"source_branch":"feat","state":"merged","sha":"0000"}'
    run_gcl
    has_branch feat
}

@test "codeberg with cb: a branch whose head has a merged PR is deleted" {
    forge_origin codeberg.org
    cb_repo me/app
    pr_ref me/app 4
    cb_pull me/app 4 true
    run_gcl
    ! has_branch feat
    assert_gh_not_called
}

@test "codeberg with cb: a closed, unmerged PR keeps the branch" {
    forge_origin codeberg.org
    cb_repo me/app
    pr_ref me/app 4
    cb_pull me/app 4 false
    run_gcl
    has_branch feat
}

@test "codeberg with cb: merged in the parent of a fork: deleted" {
    forge_origin codeberg.org
    git clone -q --bare "$T/origin.git" "$T/forge/up.app" 2>/dev/null
    mkdir -p "$T/forge/up"
    mv "$T/forge/up.app" "$T/forge/up/app"
    cb_repo me/app up/app
    git_nohooks push -q "$T/forge/up/app" feat:refs/pull/9/head
    cb_pull up/app 9 true
    run_gcl
    ! has_branch feat
}

@test "codeberg with fj only: a merged PR deletes the branch" {
    forge_origin codeberg.org
    rm "$T/bin/cb"
    pr_ref me/app 4
    fj_pull me/app 4 Merged
    run_gcl
    ! has_branch feat
}

@test "codeberg with fj only: a closed PR keeps the branch" {
    forge_origin codeberg.org
    rm "$T/bin/cb"
    pr_ref me/app 4
    fj_pull me/app 4 Closed
    run_gcl
    has_branch feat
}
