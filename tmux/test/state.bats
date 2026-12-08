#!/usr/bin/env bats
# tt state, run by the agent's hooks, and tt count, the status line's sum of what needs looking at.

# shellcheck source=helpers.bash
source "$BATS_TEST_DIRNAME/helpers.bash"

setup() {
    setup_tt
    git_repo app
    "$tt" new task </dev/null
    pane=$(pane_of "$TT_WORKTREES/app/task")
    eventually runs "$pane" claude
}

teardown() {
    teardown_tt
}

# notified <n>: whether there were n notifications.
notified() { [ "$(wc -l <"$tmp/notified")" -eq "$1" ]; }

# hook <state> <json> [agent]: tt state as the agent's hook in the task's pane runs it.
hook() { TMUX_PANE=$pane "$tt" state "$1" ${3:+"$3"} <<<"$2"; }

@test "start tags the pane with the agent and its session, and records it for tt up" {
    hook start '{"session_id": "s1", "source": "startup"}'
    assert_equal "$(tag "$pane" @agent) $(tag "$pane" @agent_session)" "claude s1"
    run cut -f5,8 "$XDG_STATE_HOME/tt/open.tsv"
    assert_output "task$(printf "\t")s1"
}

@test "a state change tags the pane, not seen while nobody looks at it" {
    hook start '{"session_id": "s1", "source": "startup"}'
    hook working '{"session_id": "s1"}'
    assert_equal "$(tag "$pane" @agent_state)" working
    tmux set -p -t "$pane" @agent_seen 1
    hook "done" '{"session_id": "s1"}'
    assert_equal "$(tag "$pane" @agent_state)" "done"
    assert_equal "$(tag "$pane" @agent_seen)" ""
}

@test "the same state again changes nothing" {
    hook start '{"session_id": "s1", "source": "startup"}'
    hook "done" '{"session_id": "s1"}'
    tmux set -p -t "$pane" @agent_seen 1
    hook "done" '{"session_id": "s1"}'
    assert_equal "$(tag "$pane" @agent_seen)" 1
}

@test "events from another session in the pane are ignored" {
    hook start '{"session_id": "s1", "source": "startup"}'
    hook working '{"session_id": "s2"}'
    assert_equal "$(tag "$pane" @agent_state)" ""
}

@test "a start from a claude -p inside the agent leaves the pane to the agent" {
    # An agent no process above the hook is named after, as for a claude -p off the terminal: the tests may run
    # inside a real claude.
    hook start '{"session_id": "s1", "source": "startup"}' codex
    hook start '{"session_id": "s2", "source": "startup"}' codex
    assert_equal "$(tag "$pane" @agent_session)" s1
}

@test "/clear and /resume switch the pane to the new session" {
    hook start '{"session_id": "s1", "source": "startup"}'
    hook start '{"session_id": "s2", "source": "clear"}'
    assert_equal "$(tag "$pane" @agent_session)" s2
}

@test "clear removes the tags" {
    hook start '{"session_id": "s1", "source": "startup"}'
    hook working '{"session_id": "s1"}'
    hook clear '{"session_id": "s1"}'
    assert_equal "$(tag "$pane" @agent)$(tag "$pane" @agent_session)$(tag "$pane" @agent_state)" ""
}

@test "another agent's hooks name it" {
    hook start '{"session_id": "s1", "source": "startup"}' codex
    assert_equal "$(tag "$pane" @agent)" codex
}

@test "an unknown state is refused" {
    run hook sleeping '{"session_id": ""}'
    assert_failure
    assert_output "tt: state is start, working, done, asking, blocked or clear"
}

@test "a turn that ends in a question is asking, not done" {
    hook start '{"session_id": "s1", "source": "startup"}'
    hook "done" '{"session_id": "s1", "last_assistant_message": "Ticket: Fix the login.\n\nShould I go ahead?\n"}'
    assert_equal "$(tag "$pane" @agent_state)" asking
}

@test "a question in markdown counts too; one earlier in the text doesn't" {
    hook start '{"session_id": "s1", "source": "startup"}'
    hook "done" '{"session_id": "s1", "last_assistant_message": "Here it is.\n**Go ahead?**"}'
    assert_equal "$(tag "$pane" @agent_state)" asking
    hook working '{"session_id": "s1"}'
    hook "done" '{"session_id": "s1", "last_assistant_message": "Why did it fail? A typo.\nFixed it."}'
    assert_equal "$(tag "$pane" @agent_state)" "done"
}

@test "without last_assistant_message, the question is read from the end of the transcript" {
    hook start '{"session_id": "s1", "source": "startup"}'
    {
        echo '{"type": "assistant", "message": {"content": [{"type": "text", "text": "Done?"}]}}'
        echo '{"type": "user", "message": {"content": "go on"}}'
        echo '{"type": "assistant", "message": {"content": [{"type": "text", "text": "Title: Fix it."}, {"type": "text", "text": "Shall I start?"}]}}'
        echo '{"type": "assistant", "message": {"content": [{"type": "tool_use", "name": "Bash"}]}}'
        printf '{"type": "system", "trunc'
    } >"$tmp/transcript.jsonl"
    hook "done" '{"session_id": "s1", "transcript_path": "'"$tmp/transcript.jsonl"'"}'
    assert_equal "$(tag "$pane" @agent_state)" asking
}

@test "a state change records when it began" {
    hook start '{"session_id": "s1", "source": "startup"}'
    hook working '{"session_id": "s1"}'
    since=$(tag "$pane" @agent_since)
    assert [ $(($(date +%s) - since)) -le 2 ]
    hook clear '{"session_id": "s1"}'
    assert_equal "$(tag "$pane" @agent_since)" ""
}

@test "an agent nobody looks at notifies when it's done, asks or is blocked; once per state, and not for working" {
    hook start '{"session_id": "s1", "source": "startup"}'
    hook working '{"session_id": "s1"}'
    hook "done" '{"session_id": "s1", "last_assistant_message": "## Fixed the login\n\nTests pass."}'
    eventually grep -q '' "$tmp/notified"
    hook "done" '{"session_id": "s1", "last_assistant_message": "Again."}'
    hook working '{"session_id": "s1"}'
    hook "done" '{"session_id": "s1", "last_assistant_message": "Ticket: [NUX-1] Fix it\nGo ahead?"}'
    hook working '{"session_id": "s1"}'
    hook blocked '{"session_id": "s1", "tool_name": "Bash"}'
    eventually notified 3
    sleep 0.3
    run cat "$tmp/notified"
    assert_line --index 0 --partial "-title|app: task|-subtitle|✓ done|-message|Fixed the login|-group|tt-$pane|-execute|"
    assert_line --index 0 --partial "_goto $pane"
    assert_line --index 1 --partial "|? asks you|-message|Go ahead?|"
    assert_line --index 1 --partial "|-sound|default"
    assert_line --index 2 --partial "|⚠ waiting on you|-message|wants to use Bash|"
    assert_equal "${#lines[@]}" 3
}

@test "a click on a notification goes to the pane and brings the terminal forward" {
    hook start '{"session_id": "s1", "source": "startup"}'
    # shellcheck disable=SC2016 # expanded by the stub
    stub tmux 'echo "$*" >>"'"$tmp"'/tmux.log"; case "$1" in list-clients) printf "5\tidle\n9\tlast\n" ;; esac'
    run "$tt" _goto "$pane"
    assert_success
    grep -qF "switch-client -c last -t $pane ; select-window -t $pane ; select-pane -t $pane" "$tmp/tmux.log"
    grep -qxF "focus --window-id 7" "$tmp/aerospace.log"
}

@test "outside tmux nothing is tagged" {
    run env -u TMUX_PANE "$tt" state working <<<'{"session_id": "s1"}'
    assert_success
    assert_equal "$(tag "$pane" @agent_state)" ""
}

@test "the agent's state goes to a file named after its pid, in tmux or not" {
    mkdir "$tmp/agent"
    ln -s "$(command -v bash)" "$tmp/agent/claude"
    # shellcheck disable=SC2016 # expanded by the agent's shell
    "$tmp/agent/claude" -c 'echo $$ >"$1/pid"; "$2" state working <<<"{\"session_id\": \"s1\"}"; true' _ "$tmp" "$tt"
    assert_equal "$(cat "$XDG_RUNTIME_DIR/agents/$(cat "$tmp/pid")")" "working$(printf "\t")s1"
    # shellcheck disable=SC2016 # expanded by the agent's shell
    "$tmp/agent/claude" -c 'echo $$ >"$1/pid"; "$2" state clear <<<"{}"; true' _ "$tmp" "$tt"
    assert [ ! -e "$XDG_RUNTIME_DIR/agents/$(cat "$tmp/pid")" ]
}

@test "count: blocked agents, and asking and finished ones nobody looked at" {
    hook start '{"session_id": "s1", "source": "startup"}'
    hook blocked '{"session_id": "s1"}'
    second=$(tmux split-window -d -P -F '#{pane_id}' -t "$pane" claude)
    agent_in "$second" "done"
    third=$(tmux split-window -d -P -F '#{pane_id}' -t "$pane" claude)
    agent_in "$third" asking
    run "$tt" count
    assert_output "⚠1 ?1 ✓1 "
    tmux set -p -t "$second" @agent_seen 1 \; set -p -t "$third" @agent_seen 1
    run "$tt" count
    assert_output "⚠1 "
}

@test "count ignores the tags of an agent that's gone" {
    hook start '{"session_id": "s1", "source": "startup"}'
    hook blocked '{"session_id": "s1"}'
    tmux send-keys -t "$pane" C-d
    eventually runs "$pane" bash
    run "$tt" count
    assert_output ""
}
