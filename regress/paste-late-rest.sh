#!/bin/sh

# Keys cannot produce a paste end marker. After a timeout has ended a paste,
# input with an end marker before any start marker is the late rest of that
# paste: it must arrive as pasted text and not as keys. Input without an end
# marker is still typed, and a new paste forgets the timed-out one.

PATH=/bin:/usr/bin
TERM=screen
export PATH TERM

[ -z "$TEST_TMUX" ] && TEST_TMUX=$(readlink -f ../tmux)
INNER="$TEST_TMUX -LtestI$$ -f/dev/null"
OUTER="$TEST_TMUX -LtestO$$ -f/dev/null"

fail()
{
	echo "$*" >&2
	exit 1
}

cleanup()
{
	$OUTER kill-server 2>/dev/null
	$INNER kill-server 2>/dev/null
}
trap cleanup 0
trap 'exit 1' 1 2 15

$INNER new-session -d -s inner -x80 -y10 \
    "stty raw -echo; printf '\033[?2004h'; exec cat -v" || exit 1
$INNER set-option -g status off || exit 1
$INNER set-option -g assume-paste-time 0 || exit 1
$INNER unbind-key -a -T root || exit 1
$INNER bind-key -n a send-keys -l A || exit 1
$OUTER new-session -d -s outer -x80 -y10 "$INNER attach -t inner" || exit 1
$OUTER set-option -g assume-paste-time 0 || exit 1

i=0
while [ -z "$($INNER list-clients -F '#{client_name}')" ] ||
    [ "$($INNER display-message -p '#{bracket_paste_flag}')" != 1 ]; do
	[ "$i" -lt 100 ] || fail 'client did not attach or enable bracketed paste'
	sleep 0.05
	i=$((i + 1))
done

send_raw()
{
	bytes=$(printf '%s' "$1" | od -An -v -tx1)
	$OUTER send-keys -H $bytes || exit 1
}

assert_output()
{
	i=0
	while [ "$i" -lt 100 ]; do
		actual=$($INNER capture-pane -p | tr -d '\n')
		[ "$actual" = "$1" ] && return 0
		sleep 0.05
		i=$((i + 1))
	done
	fail "got '$actual', expected '$1'"
}

# Let the timeout end a paste.
time_out()
{
	send_raw "$(printf '\033[200~a')"
	expected=$expected'^[[200~a'
	assert_output "$expected"
	sleep 5
	expected=$expected'^[[201~'
	assert_output "$expected"
}

# The late rest is pasted up to its end marker, and what follows is typed.
expected=
time_out
send_raw "$(printf 'a\033[201~a')"
expected=$expected'^[[200~a^[[201~A'
assert_output "$expected"

# Typed input without an end marker stays typed, and a late rest after it is
# still pasted.
time_out
send_raw a
expected=$expected'A'
assert_output "$expected"
send_raw "$(printf 'a\033[201~a')"
expected=$expected'^[[200~a^[[201~A'
assert_output "$expected"

# A new paste forgets the timed-out one, so an end marker after it leaves the
# keys around it typed and goes to the pane, as the end of a paste whose start
# was missed.
time_out
send_raw "$(printf '\033[200~a\033[201~')"
expected=$expected'^[[200~a^[[201~'
assert_output "$expected"
send_raw "$(printf 'a\033[201~a')"
expected=$expected'A^[[201~A'
assert_output "$expected"

exit 0
