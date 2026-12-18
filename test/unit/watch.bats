#!/usr/bin/env bats
# Watching: while following, kubetail looks for new pods and containers and tails them too.

load ../helpers/common

setup() {
	common_setup
	export KUBETAIL_COLORED_OUTPUT=false
	export KUBETAIL_WATCH=true
	export KUBETAIL_WATCH_INTERVAL=0.2
	export KUBETAIL_ERRORS="${BATS_TEST_TMPDIR}/errors"
	# The fake kubectl processes that keep following run as "sleep <this>", unique per test
	export FAKE_FOLLOW_SECONDS="3600.${BATS_TEST_NUMBER}$$"
}

teardown() {
	stop_started_kubetail
}

# The number of "get pods" calls so far
get_pods_count() {
	kubectl_get_pods_calls | wc -l | tr -d ' '
}

# Waits until kubetail has looked for pods $1 more times than it has so far
wait_for_polls() {
	local until=$(( $(get_pods_count) + $1 ))
	wait_until '[ "$(get_pods_count)" -ge '"${until}"' ]'
}

errors() {
	cat "${KUBETAIL_ERRORS}"
}

@test "tails a pod that starts after kubetail, with its whole log" {
	given_pods "app-1 web"
	start_kubetail app
	wait_until '[ "$(followers | wc -l)" -eq 1 ]'
	given_pods "app-1 web" "app-2 web"
	wait_until '[ "$(followers | wc -l)" -eq 2 ]'
	[[ "$(kubectl_logs_calls)" == *"logs app-1 web -f=true --previous=false --tail=10 -n default"* ]]
	[[ "$(kubectl_logs_calls)" == *"logs app-2 web -f=true --previous=false --tail=-1 -n default"* ]]
	[ "$(kubectl_logs_calls | wc -l | tr -d ' ')" -eq 2 ]
}

@test "leaves the streams that are running alone" {
	given_pods "app-1 web"
	start_kubetail app
	wait_until '[ "$(followers | wc -l)" -eq 1 ]'
	local before
	before=$(followers)
	given_pods "app-1 web" "app-2 web"
	wait_until '[ "$(followers | wc -l)" -eq 2 ]'
	wait_for_polls 3
	[[ "$(followers)" == *"${before}"* ]]
	[ "$(kubectl_logs_calls | grep -c 'logs app-1 ')" -eq 1 ]
}

@test "tails a container that is added to a pod" {
	given_pods "app-1 web"
	start_kubetail app
	wait_until '[ "$(followers | wc -l)" -eq 1 ]'
	given_pods "app-1 web sidecar"
	wait_until '[ "$(followers | wc -l)" -eq 2 ]'
	[[ "$(kubectl_logs_calls)" == *"logs app-1 sidecar -f=true --previous=false --tail=-1 "* ]]
}

@test "announces a stream that starts later on stderr, and not on stdout" {
	given_pods "app-1 web"
	start_kubetail app
	wait_until '[ "$(followers | wc -l)" -eq 1 ]'
	given_pods "app-1 web" "app-2 web sidecar"
	wait_until '[ "$(followers | wc -l)" -eq 3 ]'
	[ "$(errors)" = "$(printf '+ app-2 web\n+ app-2 sidecar')" ]
	refute_file_contains "${BATS_TEST_TMPDIR}/output" "+ app-2"
}

@test "announces a stream that starts later in its color" {
	given_pods "app-1 web"
	KUBETAIL_COLORED_OUTPUT=pod start_kubetail app
	wait_until '[ "$(followers | wc -l)" -eq 1 ]'
	given_pods "app-1 web" "app-2 web"
	wait_until '[ "$(followers | wc -l)" -eq 2 ]'
	# app-1 is the only stream at the start, so it has no color, and app-2 gets the first one
	[ "$(errors)" = "$(color 1)+ app-2 web$(reset_color)" ]
}

@test "-w false looks for pods only once" {
	given_pods "app-1 web"
	start_kubetail app -w false
	wait_until '[ "$(followers | wc -l)" -eq 1 ]'
	given_pods "app-1 web" "app-2 web"
	sleep 1
	[ "$(get_pods_count)" -eq 1 ]
	[ "$(followers | wc -l | tr -d ' ')" -eq 1 ]
}

@test "--watch false is the same as -w false" {
	given_pods "app-1 web"
	start_kubetail app --watch false
	wait_until '[ "$(followers | wc -l)" -eq 1 ]'
	sleep 1
	[ "$(get_pods_count)" -eq 1 ]
}

@test "KUBETAIL_WATCH=false turns watching off" {
	given_pods "app-1 web"
	KUBETAIL_WATCH=false start_kubetail app
	wait_until '[ "$(followers | wc -l)" -eq 1 ]'
	sleep 1
	[ "$(get_pods_count)" -eq 1 ]
}

@test "-w turns watching on" {
	given_pods "app-1 web"
	KUBETAIL_WATCH=false start_kubetail app -w
	wait_for_polls 2
}

@test "-f false doesn't watch" {
	given_pods "app-1 web"
	run_kubetail app -f false
	assert_finished
	[ "$(get_pods_count)" -eq 1 ]
}

@test "-p doesn't watch" {
	given_pods "app-1 web"
	start_kubetail app -p
	wait_until '[ "$(followers | wc -l)" -eq 1 ]'
	sleep 1
	[ "$(get_pods_count)" -eq 1 ]
}

@test "-d doesn't watch" {
	given_pods "app-1 web"
	run_kubetail app -d
	assert_finished
	[ "$(get_pods_count)" -eq 1 ]
}

@test "waits for a matching pod when none matches at the start" {
	given_pods "other web"
	start_kubetail app
	wait_until 'grep -q "Waiting for pods matching app" "${KUBETAIL_ERRORS}"'
	wait_for_polls 2
	[ -z "$(followers)" ]
	given_pods "other web" "app-1 web"
	wait_until '[ "$(followers | wc -l)" -eq 1 ]'
	# The pod came after kubetail started, so it gets its whole log, as a later stream does
	[ "$(kubectl_logs_calls)" = "logs app-1 web -f=true --previous=false --tail=-1 -n default" ]
}

@test "exits with 1 when no pod matches and watching is off" {
	given_pods "other web"
	run_kubetail app -w false
	[ "$status" -eq 1 ]
	assert_output_contains "No pod exists that matches app"
}

@test "-c tails only the given container of a pod that starts later" {
	given_pods "app-1 web"
	start_kubetail app -c sidecar -c web
	wait_until '[ "$(followers | wc -l)" -eq 1 ]'
	given_pods "app-1 web" "app-2 sidecar metrics" "app-3 metrics"
	wait_until '[ "$(followers | wc -l)" -eq 2 ]'
	wait_for_polls 2
	[[ "$(kubectl_logs_calls)" == *"logs app-2 sidecar "* ]]
	[[ "$(kubectl_logs_calls)" != *"metrics"* ]]
	[[ "$(kubectl_logs_calls)" != *"app-3"* ]]
}

@test "-l tails a pod that gets the label later" {
	given_pods "app-1 web" "app-2 web"
	export FAKE_SELECTOR_FILE="${BATS_TEST_TMPDIR}/selector"
	echo "app-1" > "${FAKE_SELECTOR_FILE}"
	start_kubetail -l app=x
	wait_until '[ "$(followers | wc -l)" -eq 1 ]'
	wait_for_polls 2
	[ "$(followers | wc -l | tr -d ' ')" -eq 1 ]
	echo "app-1 app-2" > "${FAKE_SELECTOR_FILE}"
	wait_until '[ "$(followers | wc -l)" -eq 2 ]'
}

@test "a regex matches a pod that starts later" {
	given_pods "api-1 web"
	start_kubetail '^(api|worker)-' -e regex
	wait_until '[ "$(followers | wc -l)" -eq 1 ]'
	given_pods "api-1 web" "worker-1 web" "other-1 web"
	wait_until '[ "$(followers | wc -l)" -eq 2 ]'
	wait_for_polls 2
	[[ "$(kubectl_logs_calls)" == *"logs worker-1 web "* ]]
	[[ "$(kubectl_logs_calls)" != *"other-1"* ]]
}

@test "keeps its streams when kubectl can't list the pods" {
	export FAKE_GET_PODS_FAILS="${BATS_TEST_TMPDIR}/get-pods-fails"
	given_pods "app-1 web" "app-2 web"
	start_kubetail app
	wait_until '[ "$(followers | wc -l)" -eq 2 ]'
	local before
	before=$(followers)
	touch "${FAKE_GET_PODS_FAILS}"
	given_pods "app-1 web" "app-2 web" "app-3 web"
	wait_for_polls 3
	[ "$(followers)" = "${before}" ]
	rm "${FAKE_GET_PODS_FAILS}"
	wait_until '[ "$(followers | wc -l)" -eq 3 ]'
	[[ "$(followers)" == *"${before}"* ]]
}

@test "keeps running after all of its streams have ended" {
	given_pods "app-1 web"
	FAKE_FOLLOW_PODS="nothing" start_kubetail app
	wait_until '[ "$(kubectl_logs_calls | wc -l)" -eq 1 ]'
	wait_for_polls 3
	kill -0 "${KUBETAIL_PID}"
}

@test "tails a pod again that comes back with the same name after its stream ended" {
	given_pods "app-1 web" "app-2 web"
	# app-2's kubectl ends at once, like it does for a pod that is deleted
	FAKE_FOLLOW_PODS="app-1" start_kubetail app
	wait_until '[ "$(kubectl_logs_calls | wc -l)" -eq 2 ]'
	given_pods "app-1 web"
	wait_for_polls 2
	given_pods "app-1 web" "app-2 web"
	wait_until '[ "$(kubectl_logs_calls | grep -c "logs app-2 ")" -eq 2 ]'
	[[ "$(kubectl_logs_calls | grep 'logs app-2 ' | tail -1)" == *"--tail=-1 "* ]]
}

@test "doesn't tail a pod again while its stream still runs" {
	given_pods "app-1 web" "app-2 web"
	start_kubetail app
	wait_until '[ "$(followers | wc -l)" -eq 2 ]'
	given_pods "app-1 web"
	wait_for_polls 2
	given_pods "app-1 web" "app-2 web"
	wait_for_polls 3
	[ "$(kubectl_logs_calls | grep -c 'logs app-2 ')" -eq 1 ]
}

@test "stops the streams it started later when it is terminated" {
	given_pods "app-1 web"
	start_kubetail app
	wait_until '[ "$(followers | wc -l)" -eq 1 ]'
	given_pods "app-1 web" "app-2 web" "app-3 web"
	wait_until '[ "$(followers | wc -l)" -eq 3 ]'
	kill -TERM "${KUBETAIL_PID}"
	wait_until '[ -z "$(followers)" ]'
}

@test "stops the streams it started later on Ctrl+C" {
	given_pods "app-1 web"
	start_kubetail app
	wait_until '[ "$(followers | wc -l)" -eq 1 ]'
	given_pods "app-1 web" "app-2 web" "app-3 web"
	wait_until '[ "$(followers | wc -l)" -eq 3 ]'
	kill -INT -- "-${KUBETAIL_PID}"
	wait_until '[ -z "$(followers)" ]'
}

@test "Ctrl+C while new streams start leaves no kubectl running" {
	local round pods i
	for round in $(seq 1 10); do
		given_pods "app-0 web"
		: > "${FAKE_KUBECTL_LOG}"
		start_kubetail app
		wait_until '[ "$(followers | wc -l)" -ge 1 ]'
		pods=()
		for i in $(seq 0 9); do
			pods+=("app-$i web")
		done
		given_pods "${pods[@]}"
		# Somewhere while the streams for the new pods start
		sleep "0.$(( RANDOM % 4 + 1 ))"
		kill -INT -- "-${KUBETAIL_PID}"
		wait_until '! kill -0 "${KUBETAIL_PID}" 2>/dev/null'
		sleep 0.3
		if [ -n "$(followers)" ]; then
			echo "round ${round}: followers left: $(followers)" >&2
			return 1
		fi
		wait "${RUNNER_PID}" 2>/dev/null || true
		KUBETAIL_PID=""
		RUNNER_PID=""
	done
}

@test "a pod that starts later is tailed with -b false" {
	given_pods "app-1 web"
	given_logs app-2 web "late line"
	start_kubetail app -b false
	wait_until '[ "$(followers | wc -l)" -eq 1 ]'
	given_pods "app-1 web" "app-2 web"
	wait_until 'grep -q "\[app-2\] late line" "${BATS_TEST_TMPDIR}/output"'
	# script puts stdout and stderr together, but the announcement still goes to kubetail's stderr
	grep -q "+ app-2 web" "${KUBETAIL_ERRORS}"
	! grep -q "+ app-2 web" "${BATS_TEST_TMPDIR}/output"
}

@test "exits with 1 when the regex is not valid, also while watching" {
	given_pods "app-1 web"
	KUBETAIL_TIMEOUT=5 run_kubetail '[' -e regex
	[ "$status" -eq 1 ]
	assert_output_contains "is not a valid"
}

@test "-j and -k loglevel apply to a pod that starts later" {
	given_pods "app-1 web"
	given_logs app-2 web '{"msg":"ERROR late"}'
	KUBETAIL_COLORED_OUTPUT=loglevel start_kubetail app -b false -j .msg
	wait_until '[ "$(followers | wc -l)" -eq 1 ]'
	given_pods "app-1 web" "app-2 web"
	wait_until 'grep -qF "app-2]$(reset_color) $(color 1)ERROR late$(reset_color)" "${BATS_TEST_TMPDIR}/output"'
}

@test "colors start again after the 15 basic colors" {
	local pods=() i
	for i in $(seq 1 20); do
		pods+=("app-$i web")
	done
	given_pods "${pods[@]}"
	KUBETAIL_COLORED_OUTPUT=pod run_kubetail app -d
	assert_finished
	# Colors 7 and 8 are skipped by default, so 13 colors are used before the first comes again
	assert_line "$(color 15)app-13$(reset_color)"
	assert_line "$(color 1)app-14$(reset_color)"
	assert_line "$(color 2)app-15$(reset_color)"
}

@test "-z that skips every color prints no colors" {
	given_pods "app-1 web" "app-2 web"
	KUBETAIL_COLORED_OUTPUT=pod run_kubetail app -d -z 1,2,3,4,5,6,7,8,9,10,11,12,13,14,15
	assert_finished
	assert_line "$(reset_color)app-1$(reset_color)"
	assert_line "$(reset_color)app-2$(reset_color)"
}

@test "waits for pods with the label when none has it at the start" {
	given_pods "app-1 web"
	start_kubetail -l app=x
	wait_until 'grep -q "Waiting for pods matching app=x" "${KUBETAIL_ERRORS}"'
}

@test "stops watching when its whole process group is stopped at once with -b false" {
	# A sleep of the watching shell that no other test uses
	export KUBETAIL_WATCH_INTERVAL="0.2${BATS_TEST_NUMBER}"
	given_pods "app-1 web"
	start_kubetail app -b false
	wait_until '[ "$(followers | wc -l)" -eq 1 ]'
	given_pods "app-1 web" "app-2 web"
	wait_until '[ "$(followers | wc -l)" -eq 2 ]'
	# Like a terminal or a process manager that stops all of kubetail's process group
	kill -TERM -- "-${KUBETAIL_PID}"
	wait_until '[ -z "$(followers)" ]'
	wait_until '! pgrep -f "sleep ${KUBETAIL_WATCH_INTERVAL}" > /dev/null'
}

@test "exits with 1 when the first kubectl get pods fails, also while watching" {
	given_pods "app-1 web"
	export FAKE_GET_PODS_FAILS="${BATS_TEST_TMPDIR}/get-pods-fails"
	touch "${FAKE_GET_PODS_FAILS}"
	KUBETAIL_WATCH=true KUBETAIL_TIMEOUT=5 run_kubetail app
	[ "$status" -eq 1 ]
	[ -z "$(kubectl_logs_calls)" ]
}

@test "watches by default" {
	unset KUBETAIL_WATCH
	given_pods "app-1 web"
	start_kubetail app
	wait_until '[ "$(followers | wc -l)" -eq 1 ]'
	given_pods "app-1 web" "app-2 web"
	wait_until '[ "$(followers | wc -l)" -eq 2 ]'
}

@test "prints that it waits for pods on stderr" {
	given_pods "other web"
	start_kubetail app
	wait_until 'grep -q "Waiting for pods matching app" "${KUBETAIL_ERRORS}"'
	! grep -q "Waiting" "${BATS_TEST_TMPDIR}/output"
}

@test "KUBETAIL_WATCH_INTERVAL must be a number of seconds above 0" {
	given_pods "app-1 web"
	local value
	for value in 0 abc -1 .; do
		KUBETAIL_WATCH_INTERVAL="${value}" KUBETAIL_TIMEOUT=5 run_kubetail app
		[ "$status" -eq 1 ]
		assert_output_contains "KUBETAIL_WATCH_INTERVAL must be a number of seconds above 0"
	done
	# Without watching it isn't used
	KUBETAIL_WATCH_INTERVAL=abc run_kubetail app -d
	assert_finished
	KUBETAIL_WATCH_INTERVAL=abc run_kubetail -h
	assert_finished
}

@test "KUBETAIL_WATCH_INTERVAL can be a fraction without a leading 0" {
	given_pods "app-1 web"
	KUBETAIL_WATCH_INTERVAL=.5 start_kubetail app
	wait_until '[ "$(followers | wc -l)" -eq 1 ]'
	given_pods "app-1 web" "app-2 web"
	wait_until '[ "$(followers | wc -l)" -eq 2 ]'
	! grep -q "error" "${KUBETAIL_ERRORS}"
}

@test "KUBETAIL_WATCH_INTERVAL can have a leading 0 that isn't read as octal" {
	given_pods "app-1 web"
	KUBETAIL_WATCH_INTERVAL=08 start_kubetail app
	wait_until '[ "$(followers | wc -l)" -eq 1 ]'
	given_pods "app-1 web" "app-2 web"
	# The first poll is after 8 seconds
	sleep 9
	[ "$(followers | wc -l)" -eq 2 ]
	! grep -q "error" "${KUBETAIL_ERRORS}"
}

@test "names the container it waits for with -c" {
	given_pods "app-1 web"
	start_kubetail app -c sidecar
	wait_until 'grep -q "Waiting for container sidecar in pods matching app" "${KUBETAIL_ERRORS}"'
}

# The state letters of the processes that kubetail started, such as "S" or "T" for stopped
descendant_states() {
	local pid
	for pid in $(descendants_of "${KUBETAIL_PID}"); do
		ps -o state= -p "${pid}" 2>/dev/null | cut -c1
	done | sort -u | tr -d '\n'
}

@test "Ctrl+Z suspends the streams and the watching too, and fg resumes them" {
	given_pods "app-1 web"
	start_kubetail app
	wait_until '[ "$(followers | wc -l)" -eq 1 ]'
	kill -TSTP -- "-${KUBETAIL_PID}"
	wait_until '[ "$(descendant_states)" = "T" ]'
	local polls
	polls=$(get_pods_count)
	given_pods "app-1 web" "app-2 web"
	sleep 1
	[ "$(get_pods_count)" -eq "${polls}" ]
	kill -CONT -- "-${KUBETAIL_PID}"
	wait_until '[ "$(followers | wc -l)" -eq 2 ]'
	[[ "$(descendant_states)" != *T* ]]
	kill -0 "${KUBETAIL_PID}"
}

@test "keeps using the context that was current when it started" {
	export FAKE_CURRENT_CONTEXT_FILE="${BATS_TEST_TMPDIR}/current-context" FAKE_CONTEXT_NAMESPACES="cluster-a:default cluster-b:default"
	echo cluster-a > "${FAKE_CURRENT_CONTEXT_FILE}"
	given_pods "app-1 web"
	start_kubetail app
	wait_until '[ "$(followers | wc -l)" -eq 1 ]'
	echo cluster-b > "${FAKE_CURRENT_CONTEXT_FILE}"
	given_pods "app-1 web" "app-2 web"
	wait_until '[ "$(followers | wc -l)" -eq 2 ]'
	! grep "get pods\|logs " "${FAKE_KUBECTL_LOG}" | grep -v -- "--context=cluster-a"
}

@test "passes a current context with a space in its name as one argument" {
	export FAKE_CURRENT_CONTEXT="my ctx" FAKE_CONTEXT_NAMESPACES="my:default"
	given_pods "app-1 web"
	# Without -d, so that kubectl logs runs too, which fails on an argument it doesn't expect
	run_kubetail app -f false
	assert_finished
	assert_output_contains "log from app-1/web"
	refute_output_contains "unsupported call"
}

# --- restarts and resumes (#67) -----------------------------------------------

@test "tails a new instance of a container after it restarted, with its whole log" {
	given_pods "app-1 web:id-1"
	start_kubetail app
	wait_until '[ "$(followers | wc -l)" -eq 1 ]'
	wait_for_polls 2
	given_pods "app-1 web:id-2"
	# kubectl stops following when the old instance stops
	pkill -f "sleep ${FAKE_FOLLOW_SECONDS}"
	wait_until '[ "$(kubectl_logs_calls | wc -l)" -eq 2 ]'
	[[ "$(kubectl_logs_calls | tail -1)" == "logs app-1 web -f=true --previous=false --tail=-1 -n default" ]]
	wait_for_polls 3
	[ "$(kubectl_logs_calls | wc -l | tr -d ' ')" -eq 2 ]
}

@test "doesn't tail a new instance again while the stream that may already read it still runs" {
	given_pods "app-1 web:id-1"
	start_kubetail app
	wait_until '[ "$(followers | wc -l)" -eq 1 ]'
	# As when the container restarted between listing the pods and starting the stream
	given_pods "app-1 web:id-2"
	wait_for_polls 3
	[ "$(kubectl_logs_calls | wc -l | tr -d ' ')" -eq 1 ]
	[ "$(followers | wc -l)" -eq 1 ]
}

@test "tails each instance of a crash-looping container once" {
	given_pods "app-1 web:id-1:waiting"
	FAKE_FOLLOW_PODS="nothing" start_kubetail app
	wait_until '[ "$(kubectl_logs_calls | wc -l)" -eq 1 ]'
	given_pods "app-1 web:id-2:waiting"
	wait_until '[ "$(kubectl_logs_calls | wc -l)" -eq 2 ]'
	wait_for_polls 3
	given_pods "app-1 web:id-3:waiting"
	wait_until '[ "$(kubectl_logs_calls | wc -l)" -eq 3 ]'
	wait_for_polls 3
	[ "$(kubectl_logs_calls | wc -l | tr -d ' ')" -eq 3 ]
}

@test "waits for a containerID before it tails a container that starts later" {
	given_pods "app-1 web"
	start_kubetail app
	wait_until '[ "$(followers | wc -l)" -eq 1 ]'
	given_pods "app-1 web" "app-2 web::waiting"
	wait_for_polls 3
	[ "$(kubectl_logs_calls | wc -l | tr -d ' ')" -eq 1 ]
	given_pods "app-1 web" "app-2 web:id-1"
	wait_until '[ "$(followers | wc -l)" -eq 2 ]'
}

@test "resumes a stream that stopped while its container still runs, from when it last ran" {
	given_pods "app-1 web"
	local before
	before=$(date -u +%Y-%m-%dT%H:%M:%SZ)
	# The first stream ends after a second, the container keeps running
	FAKE_FOLLOW_SECONDS=1 start_kubetail app
	wait_until '[ "$(kubectl_logs_calls | wc -l)" -eq 2 ]'
	local resumed
	resumed=$(kubectl_logs_calls | tail -1)
	[[ "${resumed}" =~ ^"logs app-1 web -f=true --previous=false --since-time="([0-9T:Z-]+)" -n default"$ ]]
	local since_time="${BASH_REMATCH[1]}"
	# RFC 3339 in UTC, and not earlier than kubetail started
	[[ "${since_time}" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]]
	[[ ! "${since_time}" < "${before}" ]]
	# Neither the default --tail nor --since
	[[ "${resumed}" != *"--tail"* ]]
	[[ "${resumed}" != *"--since="* ]]
}

@test "resumes from the last poll at which the stream still ran" {
	given_pods "app-1 web"
	FAKE_FOLLOW_SECONDS=2 start_kubetail app
	wait_until '[ "$(kubectl_logs_calls | wc -l)" -eq 1 ]'
	sleep 1.5
	local alive
	alive=$(date -u +%Y-%m-%dT%H:%M:%SZ)
	sleep 0.3
	wait_until '[ "$(kubectl_logs_calls | wc -l)" -eq 2 ]'
	local since_time
	since_time=$(kubectl_logs_calls | tail -1 | grep -oE -- '--since-time=[^ ]+' | cut -d= -f2)
	# The stream ran for 2 seconds, polls are every 0.2 seconds
	[[ ! "${since_time}" < "${alive}" ]]
}

@test "doesn't resume a stream whose container has stopped" {
	given_pods "app-1 web:id-1:terminated"
	FAKE_FOLLOW_PODS="nothing" start_kubetail app
	wait_until '[ "$(kubectl_logs_calls | wc -l)" -eq 1 ]'
	wait_for_polls 5
	[ "$(kubectl_logs_calls | wc -l | tr -d ' ')" -eq 1 ]
}

@test "waits longer each time before it starts a stream that keeps failing" {
	given_pods "app-1 web" "app-2 web"
	FAKE_FAIL_PODS="app-2" start_kubetail app
	wait_until '[ "$(followers | wc -l)" -eq 1 ]'
	# 2 seconds before the second try, 4 before the third
	sleep 3
	local count
	count=$(kubectl_logs_calls | grep -c 'logs app-2 ')
	[ "${count}" -ge 1 ] && [ "${count}" -le 2 ]
	grep -q "container web in pod app-2 is waiting to start" "${KUBETAIL_ERRORS}"
}

@test "doubles the wait each time a stream fails again" {
	given_pods "app-1 web" "app-2 web"
	KUBETAIL_WATCH_INTERVAL=0.5 FAKE_FAIL_PODS="app-2" start_kubetail app
	wait_until '[ "$(followers | wc -l)" -eq 1 ]'
	# Tries at about 0, 2 and 6 seconds, and the next one at 14. A fixed wait of 2 seconds would
	# have tried 5 times by now.
	sleep 9
	local count
	count=$(kubectl_logs_calls | grep -c 'logs app-2 ')
	[ "${count}" -eq 3 ]
}

@test "resumes a stream that ends at once with exit 0 only once per wait, not every poll" {
	given_pods "app-1 web"
	FAKE_FOLLOW_PODS="nothing" start_kubetail app
	sleep 3
	local count
	count=$(kubectl_logs_calls | wc -l | tr -d ' ')
	[ "${count}" -ge 2 ] && [ "${count}" -le 3 ]
}

@test "a resume that fails at once keeps the time to resume from" {
	given_pods "app-1 web"
	export FAKE_FAIL_PODS_FILE="${BATS_TEST_TMPDIR}/fail-pods"
	# The first stream runs for a second, then every resume fails at once
	FAKE_FOLLOW_SECONDS=1 start_kubetail app
	wait_until '[ "$(kubectl_logs_calls | wc -l)" -eq 1 ]'
	echo app-1 > "${FAKE_FAIL_PODS_FILE}"
	# The stream stopped early, so the resumes come at about 3 and 7 seconds
	sleep 8
	[ "$(kubectl_logs_calls | grep -c -- --since-time=)" -ge 2 ]
	[ "$(kubectl_logs_calls | grep -o -- '--since-time=[^ ]*' | sort -u | wc -l | tr -d ' ')" -eq 1 ]
}

@test "starts a stream that no poll saw running again with the history it first had" {
	given_pods "app-1 web"
	FAKE_FOLLOW_PODS="nothing" start_kubetail app
	wait_until '[ "$(kubectl_logs_calls | wc -l)" -eq 2 ]'
	[ "$(kubectl_logs_calls | sort -u | wc -l | tr -d ' ')" -eq 1 ]
	[[ "$(kubectl_logs_calls | head -1)" == *"--tail=10"* ]]
}
