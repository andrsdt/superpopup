#!/bin/bash
# Drives the real window through the hook interface: JSON in, injected keys, JSON out. Popups appear on screen.
# Usage: ./build.sh test && test/run.sh
cd "$(dirname "$0")"; bin=./superpopup; fail=0; export SUPERPOPUP_KEYS
unset CLAUDE_CODE_ENTRYPOINT CLAUDE_CODE_SESSION_ATTENDED SUPERPOPUP CLAUDE_CODE_SESSION_ID CLAUDE_PROJECT_DIR
ok() { if [ "$2" = "$3" ]; then echo "ok    $1"; else echo "FAIL  $1: got '$2', want '$3'"; fail=1; fi; }
hook() { perl -e 'alarm 15; exec @ARGV' $bin hook 2>/tmp/superpopup-test.err; }
asks() { local pre; pre=$(hook <<<"${1/PermissionRequest/PreToolUse}"); if [ -n "$pre" ]; then echo "$pre"; else hook <<<"$1"; fi; }   # as Claude Code does: the length first, then the question
base='"session_id":"test","cwd":"'$PWD'"'
Q1='{'$base',"hook_event_name":"PermissionRequest","tool_name":"AskUserQuestion","tool_input":{"questions":[{"question":"Which?","header":"Pick","multiSelect":false,"options":[{"label":"Red"},{"label":"Blue"}]}]}}'
QM='{'$base',"hook_event_name":"PermissionRequest","tool_name":"AskUserQuestion","tool_input":{"questions":[{"question":"Which?","header":"One","multiSelect":false,"options":[{"label":"Red"},{"label":"Blue"}]},{"question":"Toppings?","header":"Many","multiSelect":true,"options":[{"label":"A"},{"label":"B"},{"label":"C"}]}]}}'
QS='{'$base',"hook_event_name":"PermissionRequest","tool_name":"AskUserQuestion","tool_input":{"questions":[{"question":"Which?","header":"One","multiSelect":false,"options":[{"label":"Red"},{"label":"Blue"},{"label":"Green"}]},{"question":"Size?","header":"Two","multiSelect":false,"options":[{"label":"S"},{"label":"L"}]}]}}'
P='{'$base',"hook_event_name":"PermissionRequest","tool_name":"Bash","tool_input":{"command":"ls"},"permission_suggestions":[{"type":"addRules","rules":[{"toolName":"Bash","ruleContent":"ls *"}],"behavior":"allow","destination":"localSettings"}]}'
END='{'$base',"hook_event_name":"SessionEnd"}'
$bin toggle on >/dev/null; hook <<<"$END"   # clean state, even after an interrupted run
ans='.hookSpecificOutput.decision.updatedInput.answers'; dec='.hookSpecificOutput.decision'

SUPERPOPUP_KEYS="type 2;return";              ok "number and return"      "$(hook <<<"$Q1" | jq -c $ans)" '{"Which?":"Blue"}'
ok "window takes the keyboard" "$(grep -c 'key=true' /tmp/superpopup-test.err)" 2
SUPERPOPUP_KEYS="type a green one;return";    ok "free text"              "$(hook <<<"$Q1" | jq -c $ans)" '{"Which?":"a green one"}'
SUPERPOPUP_KEYS="click 1";                    ok "click"                  "$(hook <<<"$Q1" | jq -c $ans)" '{"Which?":"Red"}'
SUPERPOPUP_KEYS="click 1";                    ok "no popup before Claude Code asks too" "$(hook <<<"${Q1/PermissionRequest/PreToolUse}")" ''
SUPERPOPUP_KEYS="return;esc";                 ok "dismiss says nothing"   "$(hook <<<"$Q1")" ''
SUPERPOPUP_KEYS="count;click 1;wait 0.5;count;click 1;click 3;return"; ok "two questions, multi-select" "$(hook <<<"$QM" | jq -cS $ans)" '{"Toppings?":"A, C","Which?":"Red"}'
ok "counts the answers still owed" "$(grep -o 'count=[0-9]*' /tmp/superpopup-test.err | xargs)" 'count=2 count=1'   # a real popup waiting elsewhere adds to both
SUPERPOPUP_KEYS="click 3;wait 0.5;click 2"; ok "second question with fewer options" "$(hook <<<"$QS" | jq -cS $ans)" '{"Size?":"L","Which?":"Green"}'
SUPERPOPUP_KEYS="type 1;return";              ok "allow"                  "$(hook <<<"$P" | jq -c $dec)" '{"behavior":"allow"}'
SUPERPOPUP_KEYS="type 2;return";              ok "always allow"           "$(hook <<<"$P" | jq -r "$dec.updatedPermissions[0].rules[0].ruleContent")" 'ls *'
SUPERPOPUP_KEYS="type use rg;return";         ok "deny with message"      "$(hook <<<"$P" | jq -r "$dec|.behavior+\" \"+.message")" 'deny The user said no and replied: use rg'
SUPERPOPUP_KEYS="type 9;return;esc";          ok "mistyped number decides nothing" "$(hook <<<"$P")" ''
SUPERPOPUP_KEYS="type 3;return";              hook <<<"$P" >/dev/null
SUPERPOPUP_KEYS="esc";                        ok "bypass: next one is silent" "$(hook <<<"$P" | jq -c $dec)" '{"behavior":"allow"}'
SUPERPOPUP_KEYS="click 2";                    ok "bypass answers no question" "$(hook <<<"$Q1" | jq -c $ans)" '{"Which?":"Blue"}'
hook <<<"$END"; SUPERPOPUP_KEYS="esc";        ok "bypass ends with the session" "$(hook <<<"$P")" ''
SUPERPOPUP_KEYS="esc";                        ok "own notify needs no popup" "$(jq -c '.tool_input.command="superpopup notify \"Done.\""' <<<"$P" | hook | jq -c $dec)" '{"behavior":"allow"}'

# finished: saved by notify, shown by Stop, reply on stderr with exit code 2
STOP='{'$base',"hook_event_name":"Stop"}'
SUPERPOPUP_KEYS="esc"; hook <<<"$STOP"; ok "stop without a sentence is silent" "$?" 0
CLAUDE_CODE_SESSION_ID=test $bin notify "All green."; SUPERPOPUP_KEYS="type ship it;return"; hook <<<"$STOP"; rc=$?
ok "reply wakes the session" "$rc $(grep replied /tmp/superpopup-test.err)" "2 The user replied from the popup: ship it"
CLAUDE_CODE_SESSION_ID=test $bin notify "Pull request 7 is green. https://github.com/a/b/pull/7"; SUPERPOPUP_KEYS="link;wait 0.5;type merged;return"; hook <<<"$STOP"; rc=$?
ok "a link opens and the popup stays" "$rc $(grep -c 'opened=https://github.com/a/b/pull/7' /tmp/superpopup-test.err) $(grep -c 'popup: merged' /tmp/superpopup-test.err)" "2 1 1"

# to the conversation: it opens, and the popup goes without an answer
desk() { CLAUDE_CODE_ENTRYPOINT=claude-desktop CLAUDE_CODE_HOST_SESSION_ID=local_12ab hook; }
opened() { grep -o 'opened=.*' /tmp/superpopup-test.err; }
SUPERPOPUP_KEYS="open;wait 60"; ok "to the conversation, with no answer" "$(desk <<<"$Q1"; echo "$? $(opened)")" '0 opened=claude://code/continue?session=local_12ab'
SUPERPOPUP_KEYS="open;wait 60"; ok "to the conversation from a permission" "$(desk <<<"$P"; echo "$? $(opened)")" '0 opened=claude://code/continue?session=local_12ab'
export __CFBundleIdentifier=com.apple.finder   # always running, for a run with no app above it
SUPERPOPUP_KEYS="open;wait 60"; ok "outside the Claude app, to the app it runs in" "$(hook <<<"$Q1"; echo "$? $(opened | grep -c '^opened=file:.*\.app/$')")" '0 1'
SUPERPOPUP_KEYS="open;wait 0.5;esc"; perl -e 'alarm 15; exec @ARGV' $bin show "Nobody asks." 2>/tmp/superpopup-test.err; ok "no session, no conversation to open" "$? $(opened)" '0 '

CLAUDE_CODE_SESSION_ID=test $bin notify "Stale."; hook <<<'{'$base',"hook_event_name":"UserPromptSubmit"}'; SUPERPOPUP_KEYS="esc"; hook <<<"$STOP"; ok "a new prompt drops the old sentence" "$(grep -c key= /tmp/superpopup-test.err)" 0

NOTE='{'$base',"hook_event_name":"UserPromptSubmit","prompt":"<task-notification>\n<task-id>x</task-id>"}'   # how a finished background task arrives
CLAUDE_CODE_SESSION_ID=test $bin notify "Kept."; hook <<<"$NOTE"; SUPERPOPUP_KEYS="type ok;return"; hook <<<"$STOP"; rc=$?
ok "a finished background task keeps the sentence" "$rc $(grep replied /tmp/superpopup-test.err)" "2 The user replied from the popup: ok"

# too long to read at a glance: it goes back to Claude to be rewritten, once
twenty='one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen twenty'
QF=$(jq -c --arg q "$twenty" '.tool_input.questions[0].question=$q' <<<"$Q1"); QL=$(jq -c --arg q "$twenty more?" '.tool_input.questions[0].question=$q' <<<"$Q1")
SUPERPOPUP_KEYS="click 2";                    ok "a question of twenty words is shown" "$(asks "$QF" | jq -r "$ans|to_entries[0].value")" Blue
SUPERPOPUP_KEYS="esc";                        ok "a longer question goes back" "$(asks "$QL" | jq -r '.hookSpecificOutput|.permissionDecision+" "+(.permissionDecisionReason|test("at 21 words")|tostring)')" 'deny true'
SUPERPOPUP_KEYS="click 1";                    ok "and is shown the second time" "$(asks "$QL" | jq -r "$ans|to_entries[0].value")" Red
NEW='{'$base',"hook_event_name":"UserPromptSubmit"}'   # sent back and never asked again: the next turn starts with its chance intact
SUPERPOPUP_KEYS="esc"; asks "$QL" >/dev/null; hook <<<"$NEW"
ok "a new prompt gives the chance to rewrite back" "$(asks "$QL" | jq -r '.hookSpecificOutput.permissionDecision')" deny
hook <<<"$NOTE"; SUPERPOPUP_KEYS="click 1";   ok "a finished background task in between leaves the second try alone" "$(asks "$QL" | jq -r "$ans|to_entries[0].value")" Red
SUPERPOPUP_KEYS="esc"; asks "$QL" >/dev/null
SUPERPOPUP_KEYS="click 1"; asks "$Q1" >/dev/null   # the rewrite that was asked for: it fits, and it is shown
SUPERPOPUP_KEYS="esc";                        ok "after a rewrite that fits, the next long question goes back too" "$(asks "$QL" | jq -r '.hookSpecificOutput.permissionDecision')" deny
hook <<<"$NEW"
CLAUDE_CODE_SESSION_ID=test $bin notify "$twenty" 2>/dev/null
SUPERPOPUP_KEYS="esc";                        ok "a sentence sent back leaves the question its own chance" "$(asks "$QL" | jq -r '.hookSpecificOutput.permissionDecision')" deny
hook <<<"$NEW"
CLAUDE_CODE_SESSION_ID=test $bin notify "$twenty" 2>/tmp/superpopup-test.note; rc=$?
ok "a long sentence goes back" "$rc $(grep -c 'at most 15 words' /tmp/superpopup-test.note)" '1 1'
SUPERPOPUP_KEYS="type no;return"; hook <<<"$STOP"; ok "and nothing is kept of it" "$(grep -c replied /tmp/superpopup-test.err)" 0
CLAUDE_CODE_SESSION_ID=test $bin notify "$twenty"; rc=$?; SUPERPOPUP_KEYS="type ok;return"; hook <<<"$STOP"
ok "the second time it is shown" "$rc $(grep -c 'from the popup: ok' /tmp/superpopup-test.err)" '0 1'
CLAUDE_CODE_SESSION_ID=test $bin notify "${twenty%% sixteen*} https://github.com/a/b/pull/7"; ok "a link is not counted" "$?" 0
hook <<<"$END"; rm -f /tmp/superpopup-test.note

# muted folder, headless run
$bin toggle off >/dev/null; SUPERPOPUP_KEYS="type 1;return"; ok "muted folder" "$(hook <<<"$P")" ''; $bin toggle on >/dev/null
export CLAUDE_CODE_SESSION_ATTENDED=0; ok "headless run" "$(hook <<<"$P")" ''; unset CLAUDE_CODE_SESSION_ATTENDED

# the queue is served in the order asked, and a file left by a popup that died hard holds nobody back
tmp=$(getconf DARWIN_USER_TEMP_DIR); order=/tmp/superpopup-test.order; : > $order
touch -t 202001010000 "${tmp}superpopup.waiting.$$"   # older than the process that now has that number: stale
ask() { (perl -e 'alarm 30; exec @ARGV' $bin hook <<<"$Q1" >/dev/null 2>&1; echo $1 >> $order) & }
SUPERPOPUP_KEYS="wait 1.5;click 1"; ask 1; SUPERPOPUP_KEYS="click 1"; for n in 2 3 4 5; do sleep 0.3; ask $n; done; wait
ok "queue in the order asked" "$(xargs < $order)" '1 2 3 4 5'
ok "stale waiting file is swept" "$(ls "$tmp" | grep -c "superpopup.waiting.$$\$")" 0; rm -f $order
# a popup that gets a dead one's process number replaces the leftover file, so it is counted and keeps its place
SUPERPOPUP_KEYS="wait 1.5;click 1"
perl -e 'my $f = shift() . "superpopup.waiting.$$"; open(my $h, ">", $f); close $h; utime(1577836800, 1577836800, $f); alarm 15; exec @ARGV' "$tmp" $bin hook <<<"$Q1" >/dev/null 2>&1 & a=$!; sleep 1.8
ok "a leftover with its own number is replaced" "$(ls "$tmp" | grep -c "superpopup.waiting.$a\$")" 1; wait $a

# a new prompt closes open and queued popups of that session, and only those
SUPERPOPUP_KEYS="wait 60"
$bin hook <<<"$P" & a=$!; sleep 2; $bin hook <<<"$P" & b=$!; $bin hook <<<"${P/\"test\"/\"other\"}" & c=$!; sleep 2
alive() { echo "$(kill -0 $a 2>/dev/null && echo a)$(kill -0 $b 2>/dev/null && echo b)$(kill -0 $c 2>/dev/null && echo c)"; }
$bin hook <<<"$NOTE"; sleep 1; ok "a finished background task closes nothing" "$(alive)" abc
$bin hook <<<'{'$base',"hook_event_name":"UserPromptSubmit"}'; sleep 1
ok "new prompt closes open and queued" "$(alive)" c
kill $c; wait 2>/dev/null

# answered in the terminal: the transcript gets a result
t=$(mktemp); use='{"message":{"content":[{"type":"tool_use","id":"X","name":"Bash","input":{"command":"ls"}}]}}'; echo "$use" > "$t"
$bin hook <<<"$(jq -c --arg t "$t" '.transcript_path=$t' <<<"$P")" & a=$!; sleep 3; kill -0 $a && echo '{"message":{"content":[{"type":"tool_result","tool_use_id":"X"}]}}' >> "$t"; sleep 2
ok "answer in the terminal closes the popup" "$(kill -0 $a 2>/dev/null && echo open)" ''
echo '{"message":{"content":[{"type":"tool_use","id":"Y","name":"AskUserQuestion","input":{"questions":[{"question":"Which?","header":"Pick","options":[{"label":"Red"},{"label":"Blue"}]}]}}]}}' > "$t"   # no multiSelect: Claude may leave it out
$bin hook <<<"$(jq -c --arg t "$t" '.transcript_path=$t' <<<"$Q1")" & a=$!; sleep 3; was=$(kill -0 $a && echo open); echo '{"message":{"content":[{"type":"tool_result","tool_use_id":"Y"}]}}' >> "$t"; sleep 2
ok "and closes a question" "$was $(kill -0 $a 2>/dev/null && echo open)" 'open '; rm -f "$t" /tmp/superpopup-test.err
exit $fail
