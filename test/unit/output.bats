#!/usr/bin/env bats
# What kubetail prints: prefixes, colors, jq parsing and line buffering.

load ../helpers/common

setup() {
	common_setup
	given_pods "app-1 web" "app-2 web"
}

# The escape sequences kubetail uses
c() { color "$1"; }
e() { reset_color; }

@test "prefixes each line with the pod name" {
	given_logs app-1 web "first line" "second line"
	run_kubetail app -k false -f false
	assert_finished
	assert_line "[app-1] first line"
	assert_line "[app-1] second line"
	assert_line "[app-2] log from app-2/web"
}

@test "keeps the order of lines from one pod" {
	given_logs app-1 web one two three four five
	run_kubetail app-1 -k false -f false
	assert_finished
	local got
	got=$(printf '%s\n' "${lines[@]}" | grep '^\[app-1\]')
	[ "$got" = "$(printf '[app-1] %s\n' one two three four five)" ]
}

@test "prints the matched pods before the logs" {
	run_kubetail app -k false -f false
	assert_finished
	[ "${lines[0]}" = "Will tail 2 logs..." ]
	[ "${lines[1]}" = "app-1" ]
	[ "${lines[2]}" = "app-2" ]
}

@test "the prefix contains the container name when a pod has several containers" {
	given_pods "app-1 web sidecar"
	given_logs app-1 sidecar "from sidecar"
	run_kubetail app-1 -k false -f false
	assert_line "[app-1 sidecar] from sidecar"
	assert_line "[app-1 web] log from app-1/web"
}

@test "-P false leaves out the pod name prefix" {
	given_logs app-1 web "first line"
	run_kubetail app -k false -P false -f false
	assert_finished
	assert_line "first line"
	assert_line "log from app-2/web"
	refute_output_contains "[app-1]"
}

@test "KUBETAIL_PREFIX=false leaves out the pod name prefix" {
	export KUBETAIL_PREFIX=false
	run_kubetail app-1 -k false -f false
	assert_line "log from app-1/web"
}

@test "--prefix true overrides KUBETAIL_PREFIX=false" {
	export KUBETAIL_PREFIX=false
	run_kubetail app-1 -k false --prefix true -f false
	assert_line "[app-1] log from app-1/web"
}

@test "keeps leading whitespace and backslashes in log lines" {
	given_logs app-1 web '   indented' 'C:\path\to\file' 'tab	separated'
	run_kubetail app-1 -k false -f false
	assert_line '[app-1]    indented'
	assert_line '[app-1] C:\path\to\file'
	assert_line '[app-1] tab	separated'
}

@test "does not expand shell syntax in log lines" {
	given_logs app-1 web 'cost: $HOME $(echo injected) `echo injected` *'
	run_kubetail app-1 -k false -f false
	assert_line '[app-1] cost: $HOME $(echo injected) `echo injected` *'
}

@test "prints a last log line that has no newline" {
	printf 'first line\npanic: last words' > "${FAKE_LOGS_DIR}/app-1_web.log"
	run_kubetail app-1 -k false -f false
	assert_finished
	assert_line '[app-1] first line'
	assert_line '[app-1] panic: last words'

	# Each color mode reads the lines in a loop of its own
	local mode
	for mode in pod line loglevel; do
		run_kubetail app-1 -k "$mode" -f false
		assert_output_contains "panic: last words"
	done
}

# --- colors ------------------------------------------------------------------

@test "-k false prints no escape sequences" {
	run_kubetail app -k false -f false
	refute_output_contains "${ESC}"
}

@test "-k line colors the whole line in one color per pod" {
	given_logs app-1 web "hello"
	given_logs app-2 web "world"
	run_kubetail app -k line -f false
	assert_finished
	assert_line "$(c 1)app-1$(e)"
	assert_line "$(c 2)app-2$(e)"
	assert_line "$(c 1)[$(e)$(c 1)app-1]$(e) $(c 1)hello$(e)"
	assert_line "$(c 2)[$(e)$(c 2)app-2]$(e) $(c 2)world$(e)"
}

@test "-k pod colors only the pod name" {
	given_logs app-1 web "hello"
	run_kubetail app -k pod -f false
	assert_finished
	assert_line "$(c 1)[$(e)$(c 1)app-1]$(e) hello"
	assert_line "$(c 2)[$(e)$(c 2)app-2]$(e) log from app-2/web"
}

@test "--colored-output is the same as -k" {
	given_logs app-1 web "hello"
	run_kubetail app --colored-output pod -f false
	assert_line "$(c 1)[$(e)$(c 1)app-1]$(e) hello"
}

@test "colors lines by default when the output is a terminal" {
	command -v script > /dev/null || skip "script is not installed"
	unset KUBETAIL_COLORED_OUTPUT
	local cmd
	printf -v cmd '%q ' "${KUBETAIL}" app -f false
	# script gives kubetail a terminal as its output
	if [[ "$(uname)" == "Darwin" || "$(uname)" == "FreeBSD" ]]; then
		run "${HELPERS}/run-isolated" 10 script -q /dev/null bash -c "$cmd"
	else
		run "${HELPERS}/run-isolated" 10 script -q -c "$cmd" /dev/null
	fi
	assert_output_contains "$(c 1)"
}

@test "KUBETAIL_COLORED_OUTPUT sets the default color mode" {
	given_logs app-1 web "hello"
	KUBETAIL_COLORED_OUTPUT=pod run_kubetail app -f false
	assert_line "$(c 1)[$(e)$(c 1)app-1]$(e) hello"
}

@test "an empty -k keeps the default color mode" {
	given_logs app-1 web "hello"
	KUBETAIL_COLORED_OUTPUT=false run_kubetail app -k "" -f false
	assert_line "[app-1] hello"
}

@test "a single pod with a single container is not colored" {
	given_logs app-1 web "hello"
	run_kubetail app-1 -k line -f false
	assert_finished
	assert_line "$(e)[$(e)$(e)app-1]$(e) $(e)hello$(e)"
	refute_output_contains "$(c 1)"
}

@test "each container gets its own color" {
	given_pods "app-1 web sidecar"
	given_logs app-1 web "from web"
	given_logs app-1 sidecar "from sidecar"
	run_kubetail app-1 -k pod -f false
	assert_line "$(c 1)[$(e)$(c 1)app-1 web]$(e) from web"
	assert_line "$(c 2)[$(e)$(c 2)app-1 sidecar]$(e) from sidecar"
}

@test "skips colors 7 and 8 by default" {
	given_pods "p1 c" "p2 c" "p3 c" "p4 c" "p5 c" "p6 c" "p7 c" "p8 c"
	run_kubetail p -k pod -d
	assert_finished
	assert_line "$(c 6)p6$(e)"
	assert_line "$(c 9)p7$(e)"
	assert_line "$(c 10)p8$(e)"
	refute_output_contains "$(c 7)"
	refute_output_contains "$(c 8)"
}

@test "-z skips the given colors" {
	given_pods "p1 c" "p2 c" "p3 c"
	run_kubetail p -k pod -z 1,2,4 -d
	assert_finished
	assert_line "$(c 3)p1$(e)"
	assert_line "$(c 5)p2$(e)"
	assert_line "$(c 6)p3$(e)"
}

@test "KUBETAIL_SKIP_COLORS sets the colors to skip" {
	given_pods "p1 c" "p2 c"
	KUBETAIL_SKIP_COLORS=1 run_kubetail p -k pod -d
	assert_line "$(c 2)p1$(e)"
	assert_line "$(c 3)p2$(e)"
}

@test "an empty -z keeps the default colors to skip" {
	given_pods "p1 c" "p2 c" "p3 c" "p4 c" "p5 c" "p6 c" "p7 c"
	run_kubetail p -k pod -z "" -d
	assert_line "$(c 9)p7$(e)"
}

@test "-i true shows the color index in the prefix and the preview" {
	given_logs app-1 web "hello"
	run_kubetail app -k pod -i true -f false
	assert_finished
	assert_line "1:$(c 1)app-1$(e)"
	assert_line "$(c 1)[$(e)1:$(c 1)app-1]$(e) hello"
	assert_line "$(c 2)[$(e)2:$(c 2)app-2]$(e) log from app-2/web"
}

@test "KUBETAIL_SHOW_COLOR_INDEX=true shows the color index" {
	KUBETAIL_SHOW_COLOR_INDEX=true run_kubetail app -k pod -d
	assert_line "1:$(c 1)app-1$(e)"
}

@test "the color index matches the color when colors are skipped" {
	given_pods "p1 c" "p2 c"
	run_kubetail p -k pod -z 1 --show-color-index true -d
	assert_line "2:$(c 2)p1$(e)"
	assert_line "3:$(c 3)p2$(e)"
}

@test "-i on its own shows the color index" {
	run_kubetail app -k pod -i -d
	assert_finished
	assert_output_contains "1:"
}

@test "an empty -i keeps the default" {
	run_kubetail app -k pod -i "" -d
	assert_finished
	refute_output_contains "1:"
}

@test "-i true shows no index when colors are turned off" {
	run_kubetail app -k false -i true -f false
	assert_line "[app-1] log from app-1/web"
}

# --- log level colors ----------------------------------------------------------

@test "-k loglevel colors log lines by level" {
	given_logs app-1 web "INFO all good" "WARN careful" "ERROR broken" "SUCCESS done" "no level"
	run_kubetail app -k loglevel -f false
	assert_finished
	local prefix
	prefix="$(c 1)[$(e)$(c 1)app-1]$(e) "
	assert_line "${prefix}INFO all good"
	assert_line "${prefix}$(c 3)WARN careful$(e)"
	assert_line "${prefix}$(c 1)ERROR broken$(e)"
	assert_line "${prefix}$(c 2)SUCCESS done$(e)"
	assert_line "${prefix}no level"
}

@test "-k loglevel recognizes lower case and short level names" {
	given_logs app-1 web "a warning here" "an err here" "warn: x" "error: y"
	run_kubetail app -k loglevel -f false
	local prefix
	prefix="$(c 1)[$(e)$(c 1)app-1]$(e) "
	assert_line "${prefix}$(c 3)a warning here$(e)"
	assert_line "${prefix}$(c 1)an err here$(e)"
	assert_line "${prefix}$(c 3)warn: x$(e)"
	assert_line "${prefix}$(c 1)error: y$(e)"
}

@test "-k loglevel only matches whole words" {
	given_logs app-1 web "stderr output" "information" "forewarned"
	run_kubetail app -k loglevel -f false
	local prefix
	prefix="$(c 1)[$(e)$(c 1)app-1]$(e) "
	assert_line "${prefix}stderr output"
	assert_line "${prefix}information"
	assert_line "${prefix}forewarned"
}

@test "-k loglevel uses the first matching level in the order info, warn, error, success" {
	given_logs app-1 web "INFO recovered from ERROR"
	run_kubetail app -k loglevel -f false
	assert_line "$(c 1)[$(e)$(c 1)app-1]$(e) INFO recovered from ERROR"
}

# --- jq --------------------------------------------------------------------------

@test "-j parses JSON log lines with the jq selector" {
	given_logs app-1 web '{"level":"info","message":"hello"}' '{"level":"warn","message":"careful"}'
	run_kubetail app-1 -k false -j '.message' -f false
	assert_finished
	assert_line "[app-1] hello"
	assert_line "[app-1] careful"
}

@test "-j prints lines that are not JSON unchanged" {
	given_logs app-1 web 'plain text line' '{"message":"json"}'
	run_kubetail app-1 -k false --jq '.message' -f false
	assert_line "[app-1] plain text line"
	assert_line "[app-1] json"
}

@test "-j supports expressions that build a string" {
	given_logs app-1 web '{"logger":"main","message":"started"}'
	run_kubetail app-1 -k false -j '.logger + " " + .message' -f false
	assert_line "[app-1] main started"
}

@test "-j accepts a selector with a single quote" {
	given_logs app-1 web '{"name":"kubetail"}'
	run_kubetail app-1 -k false -j ".name + \"'s logs\"" -f false
	assert_line "[app-1] kubetail's logs"
}

@test "-j accepts a selector with a single quote with -b false" {
	given_logs app-1 web '{"name":"kubetail"}'
	run_kubetail app-1 -k false -j ".name + \"'s logs\"" -f false -b false
	[[ "$output" == *"[app-1] kubetail's logs"* ]]
}

@test "KUBETAIL_JQ_SELECTOR sets the default jq selector" {
	given_logs app-1 web '{"message":"from env"}'
	KUBETAIL_JQ_SELECTOR=.message run_kubetail app-1 -k false -f false
	assert_line "[app-1] from env"
}

@test "-j works together with colors" {
	given_logs app-1 web '{"message":"hello"}'
	run_kubetail app -k pod -j .message -f false
	assert_line "$(c 1)[$(e)$(c 1)app-1]$(e) hello"
}

@test "-j with --timestamps keeps the timestamp in front of the jq result" {
	given_logs app-1 web '{"message":"hello"}' 'plain text line'
	run_kubetail app-1 -k false -j .message --timestamps -f false
	assert_finished
	assert_line "[app-1] 2024-01-01T00:00:00.000000000Z hello"
	assert_line "[app-1] 2024-01-01T00:00:00.000000000Z plain text line"
}

@test "-j with --timestamps prints a JSON result on one line" {
	given_logs app-1 web '{"message":{"a":1}}'
	run_kubetail app-1 -k false -j .message --timestamps -f false
	assert_line '[app-1] 2024-01-01T00:00:00.000000000Z {"a":1}'
}

@test "-j with --timestamps drops a line that the selector selects nothing from" {
	given_logs app-1 web '{"level":"debug","message":"noise"}' '{"level":"info","message":"kept"}'
	run_kubetail app-1 -k false -j 'select(.level == "info") | .message' --timestamps -f false
	refute_output_contains "noise"
	assert_line "[app-1] 2024-01-01T00:00:00.000000000Z kept"
}

@test "-j with --timestamps false parses the whole line" {
	given_logs app-1 web '{"message":"hello"}'
	run_kubetail app-1 -k false -j .message --timestamps false -f false
	assert_line "[app-1] hello"
	[[ "$(kubectl_logs_calls)" == *" --timestamps=false" ]]
}

# --- line buffering ------------------------------------------------------------------

@test "-b false runs the tail through script and still prints the logs" {
	given_logs app-1 web "unbuffered line"
	run_kubetail app -k false -b false -f false
	assert_finished
	[[ "$output" == *"[app-1] unbuffered line"* ]]
	[[ "$output" == *"[app-2] log from app-2/web"* ]]
}

@test "KUBETAIL_LINE_BUFFERED=false runs the tail through script" {
	given_logs app-1 web "unbuffered line"
	KUBETAIL_LINE_BUFFERED=false run_kubetail app-1 -k false -f false
	assert_finished
	[[ "$output" == *"[app-1] unbuffered line"* ]]
}

@test "-b false works when SHELL is a POSIX shell that isn't bash" {
	[ -x /bin/sh ] && ! /bin/sh -c '[ -n "$BASH_VERSION" ]' || skip "/bin/sh is bash"
	SHELL=/bin/sh run_kubetail app -k false -b false -f false
	refute_output_contains "Syntax error"
	assert_output_contains "[app-1] log from app-1/web"
}

@test "-b true prints the logs" {
	run_kubetail app -k false -b true -f false
	assert_finished
	assert_line "[app-1] log from app-1/web"
}

@test "prints a log line that looks like an echo option as it is" {
	given_logs app-1 web "-n" "-e"
	run_kubetail app-1 -k false -P false -f false
	assert_finished
	assert_line "-n"
	assert_line "-e"
}

@test "-b false hands bash every function that the streams call" {
	local listed defined name body called
	listed=" $(sed -n 's/^streams_functions="\(.*\)"$/\1/p' "${KUBETAIL}") "
	[ "${listed}" != "  " ]
	defined=$(sed -n 's/^function \([a-z_]*\).*/\1/p' "${KUBETAIL}")
	for name in ${listed}; do
		body=$(awk -v name="${name}" '$0 ~ "^function " name " " { found = 1; next } found && /^}/ { exit } found && !/^[[:space:]]*#/' "${KUBETAIL}")
		[ -n "${body}" ] || { echo "no function ${name}" >&2; return 1; }
		for called in ${defined}; do
			if [[ "${listed}" != *" ${called} "* ]] && grep -qw -- "${called}" <<< "${body}"; then
				echo "${name} calls ${called}, which streams_functions doesn't list" >&2
				return 1
			fi
		done
	done
}

@test "-b false hands bash only variables that kubetail sets" {
	local listed name
	listed=$(sed -n 's/^streams_variables="\(.*\)"$/\1/p' "${KUBETAIL}")
	[ -n "${listed}" ]
	for name in ${listed}; do
		grep -qE "(^|[[:space:](])${name}(\+?=|\[)" "${KUBETAIL}" || { echo "kubetail never sets ${name}" >&2; return 1; }
	done
}

@test "colors lines by default also when the output is piped, as TERM supports colors" {
	unset KUBETAIL_COLORED_OUTPUT
	given_logs app-1 web "hello"
	run_kubetail app -f false
	assert_output_contains "$(c 1)"
}

@test "NO_COLOR turns the colors off" {
	unset KUBETAIL_COLORED_OUTPUT
	given_logs app-1 web "hello"
	NO_COLOR=1 run_kubetail app -f false
	assert_finished
	[[ "$output" != *$'\e['* ]]
}

@test "-k and KUBETAIL_COLORED_OUTPUT win over NO_COLOR" {
	given_logs app-1 web "hello"
	NO_COLOR=1 run_kubetail app -f false -k line
	assert_output_contains "$(c 1)"
	NO_COLOR=1 KUBETAIL_COLORED_OUTPUT=line run_kubetail app -f false
	assert_output_contains "$(c 1)"
}

@test "an empty NO_COLOR keeps the colors" {
	unset KUBETAIL_COLORED_OUTPUT
	given_logs app-1 web "hello"
	NO_COLOR= run_kubetail app -f false
	assert_output_contains "$(c 1)"
}
