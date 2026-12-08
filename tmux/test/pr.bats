#!/usr/bin/env bats
# Pull requests: one gh pr list per repo, cached, and each task window tagged with its branch's.

# shellcheck source=helpers.bash
source "$BATS_TEST_DIRNAME/helpers.bash"

setup() {
    setup_tt
    git_repo app
    "$tt" new task </dev/null
    "$tt" new other </dev/null
    # gh pr list as GitHub answers it, before the --jq query; the query itself runs in jq. Each call logged.
    # shellcheck disable=SC2016 # expanded by the stub
    stub gh 'echo "$PWD" >>"'"$tmp"'/gh.log"
q=; while [ $# -gt 0 ]; do [ "$1" = --jq ] && q=$2; shift; done
jq -r "$q" "'"$tmp"'/prs.json"'
    cat >"$tmp/prs.json" <<'JSON'
[
 {"headRefName": "task", "number": 7, "state": "CLOSED", "isDraft": false, "reviewDecision": "", "statusCheckRollup": []},
 {"headRefName": "task", "number": 9, "state": "OPEN", "isDraft": false, "reviewDecision": "APPROVED",
  "statusCheckRollup": [{"status": "COMPLETED", "conclusion": "SUCCESS"}, {"status": "IN_PROGRESS", "conclusion": ""}]},
 {"headRefName": "gone", "number": 3, "state": "MERGED", "isDraft": false, "reviewDecision": null, "statusCheckRollup": null}
]
JSON
}

teardown() {
    teardown_tt
}

# has_pr <task path>: whether the task's window is tagged with a pull request.
has_pr() { [ -n "$(tag "$(window_of "$1")" @tt_pr)" ]; }

@test "a refresh tags each task window with its branch's open pull request, and those without none" {
    run "$tt" _prs
    assert_success
    assert_equal "$(tag "$(window_of "$TT_WORKTREES/app/task")" @tt_pr)" "9 open pending approved"
    assert_equal "$(tag "$(window_of "$TT_WORKTREES/app/task")" @tt_pr_tab)" $'●'
    assert_equal "$(tag "$(window_of "$TT_WORKTREES/app/other")" @tt_pr)" ""
}

@test "checks: one failed fails them, all passed pass; a draft is a draft; a merged one has no checks mark" {
    cat >"$tmp/prs.json" <<'JSON'
[
 {"headRefName": "task", "number": 9, "state": "OPEN", "isDraft": true, "reviewDecision": "CHANGES_REQUESTED",
  "statusCheckRollup": [{"state": "SUCCESS"}, {"status": "COMPLETED", "conclusion": "FAILURE"}]},
 {"headRefName": "other", "number": 4, "state": "MERGED", "isDraft": false, "reviewDecision": "",
  "statusCheckRollup": [{"status": "COMPLETED", "conclusion": "SUCCESS"}, {"state": "SUCCESS"}]}
]
JSON
    run "$tt" _prs
    assert_equal "$(tag "$(window_of "$TT_WORKTREES/app/task")" @tt_pr)" "9 draft fail changes"
    assert_equal "$(tag "$(window_of "$TT_WORKTREES/app/task")" @tt_pr_tab)" $'✗'
    assert_equal "$(tag "$(window_of "$TT_WORKTREES/app/other")" @tt_pr)" "4 merged pass -"
    assert_equal "$(tag "$(window_of "$TT_WORKTREES/app/other")" @tt_pr_tab)" $''
}

@test "the cache holds for a minute: a second refresh asks GitHub nothing" {
    "$tt" _prs
    "$tt" _prs
    assert_equal "$(wc -l <"$tmp/gh.log" | tr -d ' ')" 1
}

@test "a failing gh keeps the tags, and waits a minute too" {
    "$tt" _prs
    stub gh 'echo failed >>"'"$tmp"'/gh.log"; exit 1'
    # A minute later.
    for at in "$HOME"/.cache/tt/prs/*.at; do echo $(($(cat "$at") - 60)) >"$at"; done
    run "$tt" _prs
    assert_success
    assert_equal "$(tag "$(window_of "$TT_WORKTREES/app/task")" @tt_pr)" "9 open pending approved"
    run "$tt" _prs
    assert_equal "$(grep -cx failed "$tmp/gh.log")" 1
}

@test "count refreshes them in the background, without waiting for it" {
    run "$tt" count
    assert_success
    eventually has_pr "$TT_WORKTREES/app/task"
}
