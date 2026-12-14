#!/bin/sh

# A paste is refused when the terminal settings of a pane that would receive it
# could still turn it into a signal after control characters are escaped.

. ./regress-common.inc

TERM=screen
export TERM

[ -z "$TEST_TMUX" ] && TEST_TMUX=$(readlink -f ../tmux)
INNER="$TEST_TMUX -LtestI$$ -f/dev/null"
OUTER="$TEST_TMUX -LtestO$$ -f/dev/null"
D=$(test_tmpdir) || exit 1

cleanup()
{
	stop_server $OUTER
	stop_server $INNER
	rm -rf -- "$D"
}
trap cleanup 0
trap 'exit 1' 1 2 15

# A reader in canonical mode with signals on. It turns on bracketed paste if
# asked and shows ready-NAME once its settings are in place.
record()
{
	if [ -n "$3" ]; then
		bracket='\033[?2004h'
	else
		bracket=
	fi
	printf "stty -echo %s; printf '%sready-%s'; exec cat >%s" \
	    "$2" "$bracket" "$1" "$D/$1"
}

wait_ready()
{
	wait_for_text "ready-$2" $INNER capture-pane -pt "$1" || exit 1
}

respawn()
{
	$INNER respawn-pane -kt "$1" "$(record "$2" "$3" "$4")" || exit 1
	wait_ready "$1" "$2"
}

send_raw()
{
	$OUTER send-keys -t one -H $(printf '%b' "$1" | od -An -v -tx1) ||
	    exit 1
}

recorded()
{
	cat "$D/$1"
}

assert_recorded()
{
	wait_for_output "$2" recorded "$1" && return
	printf '%s: got %s, expected %s\n' "$1" "$(recorded "$1")" "$2" >&2
	exit 1
}

assert_alive()
{
	[ "$($INNER display -pt "$1" '#{pane_dead}')" = 0 ] && return
	printf '%s: the pane received a signal\n' "$1" >&2
	exit 1
}

pane=$($INNER new -d -s inner -x80 -y10 -P -F '#{pane_id}' \
    "$(record intr 'intr %')") || exit 1
$INNER set -g remain-on-exit on || exit 1
$INNER set -g assume-paste-time 0 || exit 1
$INNER set -g display-time 10000 || exit 1
$OUTER new -d -s one -x80 -y10 "$INNER attach" || exit 1
wait_for_clients 1 $INNER || exit 1
wait_ready "$pane" intr

# With intr set to %, a paste containing % is refused, and typing still works.
send_raw '\033[200~a%b\r\033[201~'
wait_for_text 'Pane settings could turn paste into a signal' \
    $OUTER capture-pane -pt one || exit 1
send_raw 'typed\r'
assert_recorded intr typed
assert_alive "$pane"

# So is paste-buffer, unless -S asks for the bytes unchanged.
$INNER set-buffer 'c%d' || exit 1
if $INNER paste-buffer -t "$pane" 2>/dev/null; then
	echo 'paste-buffer was not refused' >&2
	exit 1
fi
assert_alive "$pane"

# The paste markers carry ~, so intr set to ~ refuses a bracketed paste.
respawn "$pane" tilde 'intr ~' 1
send_raw '\033[200~x\r\033[201~'
send_raw 'typed\r'
assert_recorded tilde typed
assert_alive "$pane"

# Nor is an end marker with no paste in progress, which would otherwise go to
# the pane as the end of a paste whose start arrived as typed keys.
send_raw '\033[201~typed\r'
assert_recorded tilde "$(printf 'typed\ntyped')"
assert_alive "$pane"

# ISTRIP turns the second byte of the UTF-8 for a-breve (c4 83) into ^C.
respawn "$pane" istrip istrip
send_raw '\033[200~\0304\0203\r\033[201~'
send_raw 'typed\r'
assert_recorded istrip typed
assert_alive "$pane"

# A paste with no reachable signal character is delivered.
respawn "$pane" plain ''
send_raw '\033[200~a%b\r\033[201~'
assert_recorded plain 'a%b'
assert_alive "$pane"

# One affected synchronized pane refuses the paste for all of them.
respawn "$pane" left ''
other=$($INNER splitw -dt "$pane" -P -F '#{pane_id}' \
    "$(record right 'intr %')") || exit 1
wait_ready "$other" right
$INNER setw -t "$pane" synchronize-panes on || exit 1
send_raw '\033[200~s%t\r\033[201~'
send_raw 'typed\r'
assert_recorded left typed
assert_recorded right typed
assert_alive "$pane"
assert_alive "$other"

# With -S the bytes go unchanged, so the tty raises the signal.
$INNER setw -t "$pane" synchronize-panes off || exit 1
$INNER paste-buffer -S -t "$other" || exit 1
wait_for_output 1 $INNER display -pt "$other" '#{pane_dead}' || exit 1

exit 0
