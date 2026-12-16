#!/usr/bin/env bats
# tt proj: the repo's session, with a window for every worktree that has none.

# shellcheck source=helpers.bash
source "$BATS_TEST_DIRNAME/helpers.bash"

setup() {
    setup_tt
    git_repo app
}

teardown() {
    teardown_tt
}

@test "the session comes with a window per worktree, each resuming its newest conversation" {
    git worktree add -q -b one "$tmp/wt/one"
    git worktree add -q -b two "$tmp/wt/two"
    conversation "$tmp/wt/one" 1111
    run "$tt" proj </dev/null
    # Outside tmux it attaches, which fails without a terminal.
    assert_equal "$(tmux list-windows -t app -F '#{window_name}:#{@task_path}')" "orch:
one:$tmp/wt/one
two:$tmp/wt/two"
    eventually claude_ran "$tmp/wt/one" '--resume 1111'
    eventually claude_ran "$tmp/wt/two" ''
}

@test "a worktree with a window already gets no second one" {
    git worktree add -q -b one "$tmp/wt/one"
    "$tt" proj </dev/null || true
    "$tt" proj </dev/null || true
    assert_equal "$(tmux list-windows -t app | wc -l | tr -d ' ')" 2
}

@test "a worktree that was deleted gets no window" {
    git worktree add -q -b one "$tmp/wt/one"
    rm -rf "$tmp/wt/one"
    "$tt" proj </dev/null || true
    assert_equal "$(tmux list-windows -t app | wc -l | tr -d ' ')" 1
}

@test "a directory outside git is refused" {
    run "$tt" proj "$tmp" </dev/null
    assert_failure
    assert_output "tt: $tmp is not in a git repo"
}

@test "a linked worktree is refused, bare or by path, and no window opens" {
    git worktree add -q -b one "$tmp/wt/one"
    git worktree add -q -b two "$tmp/wt/two"
    cd "$tmp/wt/one"
    run "$tt" proj </dev/null
    assert_failure
    assert_output "tt: $tmp/wt/one is a worktree of $tmp/app; tt proj takes the repo's main checkout"
    cd "$tmp/app"
    run "$tt" proj "$tmp/wt/one" </dev/null
    assert_failure
    assert_output "tt: $tmp/wt/one is a worktree of $tmp/app; tt proj takes the repo's main checkout"
    run tmux list-windows -a -F '#{@task_path}'
    refute_output --partial "$tmp/wt"
}

@test "a folder inside the main checkout works" {
    mkdir "$tmp/app/sub"
    "$tt" proj "$tmp/app/sub" </dev/null || true
    assert_equal "$(tmux list-windows -t app -F '#{window_name}')" orch
}

@test "a server tt proj starts runs from home: run from a directory deleted later, new panes still start" {
    stop_tmux
    mkdir "$tmp/gone"
    (cd "$tmp/gone" && "$tt" proj "$tmp/app" </dev/null) || true
    rm -rf "$tmp/gone"
    starts_in "$tmp/app"
}
