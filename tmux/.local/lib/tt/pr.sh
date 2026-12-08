# shellcheck shell=bash
# Pull requests: which task already has one, and how it stands. One `gh pr list` per repo, cached in $prs_dir and
# refreshed in the background at most once a minute (from tt count, run by the status line every few seconds, and
# when a picker opens), never per row as rows are drawn. A refresh tags each task window with its branch's pull
# request; tt ui's find and the status line's window names read the tags.
#
#   window   @tt_pr       "<number> <state> <checks> <review>", - for an empty field: state open, draft, merged or
#                         closed; checks pass, fail or pending; review approved or changes
#   window   @tt_pr_tab   the same, short, for the window's name in the status line

[ -z "${tt_lib_pr:-}" ] || return 0
tt_lib_pr=1

# shellcheck source=pick.sh
source "${BASH_SOURCE[0]%/*}/pick.sh"

prs_dir=${XDG_CACHE_HOME:-$HOME/.cache}/tt/prs

# The query, per branch: its open pull request, or else its newest; checks as one word (any failed, else any still
# running, else passed); the review only when it decided something.
# shellcheck disable=SC2016 # jq's variables
prs_jq='group_by(.headRefName) | map(sort_by([.state == "OPEN", .number]) | last) | .[]
    | (.statusCheckRollup // []) as $c
    | [.headRefName, .number,
       (if .state == "OPEN" and .isDraft then "draft" else .state | ascii_downcase end),
       (if ($c | length) == 0 then "-"
        elif any($c[]; (.conclusion // .state // "") | test("FAILURE|ERROR|TIMED_OUT|CANCELLED|ACTION_REQUIRED|STARTUP_FAILURE"))
        then "fail"
        elif any($c[]; (.status // "COMPLETED") != "COMPLETED" or .state == "PENDING" or .state == "EXPECTED")
        then "pending"
        else "pass" end),
       ({APPROVED: "approved", CHANGES_REQUESTED: "changes"}[.reviewDecision // ""] // "-")]
    | @tsv'

# Nerd Font glyphs (the terminal's font is one), as GitHub draws a pull request in each state.
pr_open=$'' pr_draft=$'' pr_merged=$'' pr_closed=$''

# prs_file <repo>: the repo's cache: a line per branch with a pull request: branch, number, state, checks, review.
# The file may be missing: nothing fetched yet, or only failures.
prs_file() { printf '%s/%s.tsv\n' "$prs_dir" "${1//[^A-Za-z0-9]/-}"; }

# prs_fresh <repo>: whether the repo's cache was fetched under a minute ago, by the time in its .at file (epoch
# seconds). Not the file's own time: BSD and GNU stat differ, and BSD find's -mmin rounds up to whole minutes.
prs_fresh() {
    local at
    read -r at 2>/dev/null <"$(prs_file "$1").at" || return 1
    [ $(($(date +%s) - at)) -lt 60 ]
}

# prs_fetch <repo>: the repo's pull requests from GitHub into its cache. A failure (offline, no gh login) fails, but
# still stamps the cache, which keeps what it held, so it's tried again only a minute later.
prs_fetch() {
    local repo=$1 f out
    f=$(prs_file "$repo")
    mkdir -p "$prs_dir"
    date +%s >"$f.at"
    if out=$(cd "$repo" && gh pr list --state all --limit 200 \
        --json headRefName,number,state,isDraft,reviewDecision,statusCheckRollup --jq "$prs_jq" 2>/dev/null); then
        printf '%s\n' "$out" | grep . >"$f.$$" || true
        mv "$f.$$" "$f"
    else
        return 1
    fi
}

# prs_tag <repo>: tags each task window of the repo's session with its branch's pull request from the cache, or
# untags it.
prs_tag() {
    local repo=$1 w pr short args=()
    while IFS=$us read -r w pr short; do
        if [ -n "$pr" ]; then
            args+=(set -w -t "$w" @tt_pr "$pr" \; set -w -t "$w" @tt_pr_tab "$short" \;)
        else
            args+=(set -wu -t "$w" @tt_pr \; set -wu -t "$w" @tt_pr_tab \;)
        fi
    done < <(tmux list-windows -a -F "$(formats '#{window_id}' '#{@task}' '#{@repo}')" 2>/dev/null |
        awk -F'\t' -v repo="$repo" -v open="$pr_open" -v draft="$pr_draft" -v merged="$pr_merged" \
            -v closed="$pr_closed" '
            FILENAME == ARGV[1] { pr[$1] = $2 " " $3 " " $4 " " $5; st[$1] = $3; ck[$1] = $4; next }
            $2 == "" || $3 != repo { next }
            !($2 in pr) { print $1 "\037\037"; next }
            {
                glyph = st[$2] == "open" ? open : st[$2] == "draft" ? draft : st[$2] == "merged" ? merged : closed
                check = ck[$2] == "fail" ? "✗" : ck[$2] == "pending" ? "●" : ""
                print $1 "\037" pr[$2] "\037" glyph (st[$2] == "open" || st[$2] == "draft" ? check : "")
            }' <(cat "$(prs_file "$repo")" 2>/dev/null) -)
    [ ${#args[@]} -gt 0 ] || return 0
    # Without the ; that ends the last command.
    tmux "${args[@]:0:${#args[@]}-1}"
}

# prs_refresh: fetches the pull requests of every repo with a project session whose cache is over a minute old, and
# tags its task windows; open pickers then reload. A task window opened since gets its tags with the next fetch. One refresh per repo at a time: a lock directory, which mkdir makes
# or fails to, atomically; one left by a killed refresh expires.
prs_refresh() {
    local repo f fetched=
    command -v gh >/dev/null || return 0
    mkdir -p "$prs_dir"
    while read -r repo; do
        if [ ! -d "$repo" ] || prs_fresh "$repo"; then continue; fi
        f=$(prs_file "$repo")
        find "$f.lock" -maxdepth 0 -mmin +2 -exec rmdir {} \; 2>/dev/null || true
        mkdir "$f.lock" 2>/dev/null || continue
        # The tags stay as they were when GitHub doesn't answer.
        if prs_fetch "$repo"; then
            prs_tag "$repo"
            fetched=1
        fi
        rmdir "$f.lock"
    done < <(tmux list-sessions -F '#{@kind}#{@repo}' 2>/dev/null | sed -n 's/^agent//p' | sort -u)
    [ -z "$fetched" ] || notify
}

# prs_refresh_bg: prs_refresh, detached: what calls it (the status line's tt count, a picker opening) doesn't wait
# for GitHub, and its output doesn't hold the status line's pipe open.
prs_refresh_bg() { prs_refresh </dev/null >/dev/null 2>&1 & }
