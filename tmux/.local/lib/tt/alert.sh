# shellcheck shell=bash
# Desktop notifications: an agent out of sight that waits on its person (blocked, asking) or is done says so in a
# macOS notification, and a click on it goes to its pane. Not `notify`: that one reloads the open pickers.
#
# terminal-notifier, not osascript's `display notification`: only terminal-notifier runs a command on a click
# (-execute), and replaces a pane's earlier notification instead of piling them up (-group).

[ -z "${tt_lib_alert:-}" ] || return 0
tt_lib_alert=1

# shellcheck source=common.sh
source "${BASH_SOURCE[0]%/*}/common.sh"

# The terminal tmux runs in, which a click brings forward.
terminal_app=org.alacritty

# last_said <hook json>: what the agent said last, from its Stop hook: last_assistant_message, which Claude Code
# passes since 2.1; before that, the last text of an assistant entry at the end of the transcript. Each transcript
# line is parsed on its own (fromjson?): the last one may still be being written.
last_said() {
    local said path
    said=$(jq -r '.last_assistant_message // ""' <<<"$1" 2>/dev/null) || said=
    if [ -z "$said" ]; then
        path=$(jq -r '.transcript_path // ""' <<<"$1" 2>/dev/null) || path=
        [ -f "$path" ] || return 0
        said=$(tail -n 200 "$path" | jq -Rr 'fromjson? | select(.type == "assistant")
            | [.message.content[]? | select(.type == "text") | .text] | join("\n") | select(. != "") | @json' |
            tail -1 | jq -r . 2>/dev/null) || said=
    fi
    printf '%s' "$said"
}

# asked_for <hook json>: what a blocked agent waits on: the Notification's message, AskUserQuestion's first question,
# or the tool a PermissionRequest is for.
asked_for() {
    jq -r '.message // .tool_input.questions[0].question //
        (if .tool_name then "wants to use \(.tool_name)" else "" end)' <<<"$1" 2>/dev/null || true
}

# plain_line <first|last>: stdin's first or last non-empty line, without the markdown around it (headings, quotes,
# list marks, bold, code), so it reads as a line of text.
plain_line() {
    awk -v which="$1" '{ t = $0; gsub(/[[:space:]]/, "", t) } t != "" { l = $0; if (which == "first") exit } END {
        sub(/^[[:space:]#>*-]+/, "", l); gsub(/\*\*|__|`/, "", l); sub(/[[:space:]]+$/, "", l); print l }'
}

# asks <text>: whether the text ends on a question: its last non-empty line ends in ?, after any markdown or closing
# bracket or quote. A heuristic: a turn that ends "…, should I go ahead?" waits on its person, though not in a
# prompt Claude Code knows of.
asks() {
    local last closing='[][:space:]*_`)"'\''>]$'
    last=$(printf '%s\n' "$1" | awk '{ t = $0; gsub(/[[:space:]]/, "", t) } t != "" { l = $0 } END { print l }')
    while [[ $last =~ $closing ]]; do last=${last%?}; done
    [[ $last == *\? ]]
}

# alert <state> <said>: the notification that the agent in $TMUX_PANE is in the state (blocked, asking or done):
# its session and task (or window), and a line of what it said: the question it ends on when it asks, else the
# first. Silent without terminal-notifier. In the background, so the hook doesn't wait on it.
alert() {
    command -v terminal-notifier >/dev/null || return 0
    local state=$1 said=$2 sname where label line cmd sound=()
    IFS=$us read -r sname where < <(tmux display -p -t "$TMUX_PANE" \
        "#{session_name}$us#{?#{@task},#{@task},#{?#{==:#{@role},orchestrator},orch,#{window_name}}}")
    case $state in
    blocked) label='⚠ waiting on you' sound=(-sound default) ;;
    asking) label='? asks you' sound=(-sound default) ;;
    *) label='✓ done' ;;
    esac
    if [ "$state" = asking ]; then line=$(plain_line last <<<"$said"); else line=$(plain_line first <<<"$said"); fi
    [ -n "$line" ] || line=$label
    # terminal-notifier takes a message that starts with [, ( or - for an option, unless escaped.
    [[ $line != [\[\(-]* ]] || line="\\$line"
    # The click runs in a shell of launchd's: no PATH of ours, no $TMUX to find the server by.
    # shellcheck disable=SC2154 # src is the absolute path set by tt.
    printf -v cmd 'PATH=%q TMUX=%q %q _goto %q' "$PATH" "${TMUX:-}" "$src" "$TMUX_PANE"
    terminal-notifier -title "$sname: $where" -subtitle "$label" -message "${line:0:200}" \
        -group "tt-$TMUX_PANE" -execute "$cmd" "${sound[@]}" </dev/null >/dev/null 2>&1 &
}

# goto <pane>: a notification's click: the client used last shows the pane, and the terminal comes forward. A
# client that was the ui's no longer is.
goto() {
    local client
    client=$(tmux list-clients -F "#{client_activity}$tab#{client_name}" | sort -rn | head -1 | cut -f2)
    [ -n "$client" ] || return 0
    [ "$client" != "$(tmux show -qv -t "=$ui_session:" @tt_ui_client 2>/dev/null)" ] ||
        tmux set -u -t "=$ui_session:" @tt_ui_client
    tmux switch-client -c "$client" -t "$1" \; select-window -t "$1" \; select-pane -t "$1"
    focus_terminal
}

# focus_terminal: brings the terminal forward: AeroSpace focuses its window, on whatever workspace it is (its first
# window, when there are several: none says which tmux client it holds); without AeroSpace, macOS activates the app.
focus_terminal() {
    local id
    if command -v aerospace >/dev/null; then
        id=$(aerospace list-windows --all --app-bundle-id "$terminal_app" --format '%{window-id}' 2>/dev/null |
            head -1)
        [ -z "$id" ] || ! aerospace focus --window-id "$id" || return 0
    fi
    open -b "$terminal_app" 2>/dev/null || true
}
