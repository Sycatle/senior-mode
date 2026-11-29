#!/usr/bin/env bash
# Tests for `senior-mode serve`: head-of-line reservation and blocked-by cycles (#727, spec 327 section 2). A ticket whose Paths collide
# with an earlier one that waited only for a collision does not start; a ticket passed over for another reason reserves nothing; the
# tickets of a blocked-by cycle get needs-human once. Offline, with the stubs of lib/serve-fixture.sh.
# shellcheck disable=SC2016,SC2119 # jq programs and stub bodies, not expanded here; board with no argument
# shellcheck source=plugins/senior-mode/bin/tests/lib/serve-fixture.sh
. "$(dirname "$0")/lib/serve-fixture.sh"

blocked_by() { # <ticket> <blocker>: the ticket of the board is blocked by an open ticket
  jq -c --argjson n "$1" --argjson b "$2" '(.data.node.items.nodes[] | select(.content.number == $n) | .content.blockedBy.nodes)
    += [{number: $b, state: "OPEN"}]' "$FIX/board.json" >"$work/b" && mv "$work/b" "$FIX/board.json"
}
size_of() { # <ticket> <size>: Size of a ticket of the board (not S, so that no ticket is batched with another)
  jq -c --argjson n "$1" --arg s "$2" '(.data.node.items.nodes[] | select(.content.number == $n) | .fieldValues.nodes[]
    | select(.field.name == "Size") | .name) = $s' "$FIX/board.json" >"$work/b" && mv "$work/b" "$FIX/board.json"
}
all_started() { local n out=""; for n in "$@"; do ! started "$n" || out="$out $n"; done; echo "${out# }"; }
labelled() { grep -c "api repos/acme/app/issues/$1/labels .*needs-human" "$GH_LOG" || true; }

# K1: the critical ticket waits on a running ticket with colliding Paths (#82 on #81) while a slot is free: #83, whose Paths collide
# with #82 only, does not start (#82 would never get its turn); #84, which collides with none, does.
config '{"parallel": 4}'
board 81 82 83 84
paths_of 81 'src/a/**'
paths_of 82 'src/a/**,src/b/**'
paths_of 83 'src/b/**'
paths_of 84 'src/c/**'
for n in 81 82 83 84; do size_of "$n" XS; done
for n in 81 82 83 84; do session "$n-sonnet" delivered pr; done
fresh
once || fail "K1: serve failed: $(cat "$work/out")"
[ "$(all_started 81 82 83 84)" = "81 84" ] || fail "K1: expected #81 and #84 only, started: $(all_started 81 82 83 84)"

# K2: a ticket passed over for another reason reserves nothing. The last of four slots is kept for a gardening ticket (#351): #34
# is passed over for that, and #40, a gardening ticket whose Paths collide with #34, starts.
config '{"parallel": 4}'
boardx "31:Ready:XS:P1 next" "32:Ready:XS:P1 next" "33:Ready:XS:P1 next" "34:Ready:XS:P1 next" "40:Ready:XS:P2 later:gardening"
paths_of 31 'src/a/**'
paths_of 32 'src/b/**'
paths_of 33 'src/c/**'
paths_of 34 'src/d/**'
paths_of 40 'src/d/**'
for n in 31 32 33 34 40; do session "$n-sonnet" delivered pr; done
fresh
once || fail "K2: serve failed: $(cat "$work/out")"
grep -q 'the last free slot is kept for a gardening ticket' "$work/out" || fail "K2: #34 was not passed over for the slot kept: $(cat "$work/out")"
[ "$(all_started 31 32 33 34 40)" = "31 32 33 40" ] || fail "K2: expected #40 to start next to #31 #32 #33, started: $(all_started 31 32 33 34 40)"

# K3: A blocks B and B blocks A. Two polls: each gets needs-human once with the comment, no session starts on them, #93 starts.
config '{"parallel": 2}'
board 91 92 93
blocked_by 91 92
blocked_by 92 91
session 93-sonnet delivered pr
fresh
once || fail "K3: serve failed: $(cat "$work/out")"
started 91 || started 92 && fail "K3: a session started on a ticket of a cycle: $(cat "$CLAUDE_LOG")"
started 93 || fail "K3: serve did not go on with #93: $(cat "$CLAUDE_LOG")"
[ "$(labelled 91)$(labelled 92)" = 11 ] || fail "K3: needs-human on #91 and #92 once each in the first poll: $(grep -E 'issues/[0-9]+/labels' "$GH_LOG")"
[ "$(grep -c 'issues/91/comments.*blocked-by cycle: #91 #92' "$GH_LOG")" = 1 ] || fail "K3: no comment on #91: $(grep comments "$GH_LOG")"
[ "$(grep -c 'issues/92/comments.*blocked-by cycle: #91 #92' "$GH_LOG")" = 1 ] || fail "K3: no comment on #92: $(grep comments "$GH_LOG")"
board 91 92
blocked_by 91 92
blocked_by 92 91
once || fail "K3: second poll failed: $(cat "$work/out")"
[ "$(labelled 91)$(labelled 92)" = 00 ] || fail "K3: the second poll labelled again: $(grep -E 'issues/[0-9]+/labels' "$GH_LOG")"
grep -qE 'issues/[0-9]+/comments' "$GH_LOG" && fail "K3: the second poll commented again: $(grep comments "$GH_LOG")"
started 91 || started 92 && fail "K3: a session started on a ticket of a cycle at the second poll"
# A cycle of three; a ticket that only waits on a member (#98) is not part of it, and one that is not a cycle is left alone.
board 95 96 97 98 99
blocked_by 95 96
blocked_by 96 97
blocked_by 97 95
blocked_by 98 95
blocked_by 99 98
fresh
once || fail "K3: serve failed with a cycle of three: $(cat "$work/out")"
[ "$(labelled 95)$(labelled 96)$(labelled 97)" = 111 ] || fail "K3: needs-human on #95 #96 #97: $(grep -E 'issues/[0-9]+/labels' "$GH_LOG")"
[ "$(labelled 98)$(labelled 99)" = 00 ] || fail "K3: a ticket outside the cycle was labelled: $(grep -E 'issues/[0-9]+/labels' "$GH_LOG")"
grep -q 'issues/96/comments.*blocked-by cycle: #95 #96 #97' "$GH_LOG" || fail "K3: no comment naming the three: $(grep comments "$GH_LOG")"
# No cycle: nothing is labelled or commented.
board 91 92
blocked_by 92 91
session 91-sonnet delivered pr
fresh
once || fail "K3: serve failed with a chain: $(cat "$work/out")"
grep -E 'issues/[0-9]+/(labels|comments)' "$GH_LOG" | grep -vq worker: && fail "K3: a chain was taken for a cycle: $(grep -E 'issues/[0-9]+/(labels|comments)' "$GH_LOG")"

[ "$failures" -eq 0 ] && echo "serve critical: all cases pass"
exit "$failures"
