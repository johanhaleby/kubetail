#!/usr/bin/env bats
# The processes kubetail starts, and how it stops them when it exits (#108).

load ../helpers/common

setup() {
	common_setup
	export KUBETAIL_COLORED_OUTPUT=false
	# The fake kubectl processes that keep following run as "sleep <this>", unique per test
	export FAKE_FOLLOW_SECONDS="3600.${BATS_TEST_NUMBER}$$"
}

teardown() {
	stop_started_kubetail
}

@test "stops the kubectl processes it started when it is terminated" {
	given_pods "app-1 web" "app-2 web"
	start_kubetail app
	wait_until '[ "$(followers | wc -l)" -eq 2 ]'
	local started
	started=$(descendants_of "${KUBETAIL_PID}")
	kill -TERM "${KUBETAIL_PID}"
	wait_until 'none_alive ${started}'
	[ -z "$(followers)" ]
}

@test "stops the processes it started with -b false when it is terminated" {
	given_pods "app-1 web" "app-2 web"
	start_kubetail app -b false
	wait_until '[ "$(followers | wc -l)" -eq 2 ]'
	local started
	started=$(descendants_of "${KUBETAIL_PID}")
	kill -TERM "${KUBETAIL_PID}"
	# script needs a moment to stop the command it runs
	wait_until 'none_alive ${started}'
	[ -z "$(followers)" ]
}

@test "stops a kubectl process that still follows after the last one has stopped" {
	given_pods "app-1 web" "app-2 web"
	# kubectl stops for app-2, which is the last of the logs commands, and keeps following app-1
	FAKE_FOLLOW_PODS="app-1" start_kubetail app
	wait_until '[ "$(followers | wc -l)" -eq 1 ]'
	wait_until '[ "$(kubectl_logs_calls | wc -l)" -eq 2 ]'
	# Give the commands for app-2 time to stop. The output isn't checked, since tail only writes it
	# when its buffer is full or it exits, because its output is a file here.
	sleep 1
	kill -TERM "${KUBETAIL_PID}"
	wait_until '[ -z "$(followers)" ]'
}

@test "stops the kubectl processes it started when Ctrl+C is pressed again while it stops them" {
	given_pods "app-1 web" "app-2 web"
	start_kubetail app
	wait_until '[ "$(followers | wc -l)" -eq 2 ]'
	# Ctrl+C signals the whole process group. Some of these arrive while kubetail stops its processes.
	local i
	for i in $(seq 1 30); do
		kill -INT -- "-${KUBETAIL_PID}" 2>/dev/null || break
		sleep 0.01
	done
	wait_until '[ -z "$(followers)" ]'
}

# Writes a kubetail that runs with a PATH without ps, and prints its path
kubetail_without_ps() {
	local dir
	dir="${BATS_TEST_TMPDIR}/no-ps-bin"
	mkdir -p "$dir"
	local tool
	for tool in bash env basename tput xargs grep cut tail jq script uname cat tr printf sed sleep echo awk; do
		if type -P "$tool" > /dev/null; then
			ln -sf "$(type -P "$tool")" "$dir/$tool"
		fi
	done
	ln -sf "${HELPERS}/kubectl" "$dir/kubectl"
	# exec keeps the process id, so KUBETAIL_PID is kubetail itself
	printf '#!/bin/bash\nexec /usr/bin/env PATH="%s" "%s" "$@"\n' "$dir" "${KUBETAIL}" > "${BATS_TEST_TMPDIR}/kubetail-without-ps"
	chmod +x "${BATS_TEST_TMPDIR}/kubetail-without-ps"
	echo "${BATS_TEST_TMPDIR}/kubetail-without-ps"
}

@test "stops its whole process group when ps is not installed" {
	unset KUBECTL_BIN
	given_pods "my-pod app"
	KUBETAIL="$(kubetail_without_ps)" start_kubetail my-pod
	wait_until '[ "$(followers | wc -l)" -eq 1 ]'
	kill -TERM "${KUBETAIL_PID}"
	wait_until '[ -z "$(followers)" ]'
}

@test "stops the streams it started while watching when ps is not installed" {
	unset KUBECTL_BIN
	given_pods "my-pod app"
	KUBETAIL_WATCH=true KUBETAIL_WATCH_INTERVAL=0.2 KUBETAIL="$(kubetail_without_ps)" start_kubetail my-pod
	wait_until '[ "$(followers | wc -l)" -eq 1 ]'
	given_pods "my-pod app" "my-pod-2 app"
	wait_until '[ "$(followers | wc -l)" -eq 2 ]'
	kill -TERM "${KUBETAIL_PID}"
	wait_until '[ -z "$(followers)" ]'
}

@test "stops the kubectl processes it started on Ctrl+C" {
	given_pods "app-1 web" "app-2 web"
	start_kubetail app
	wait_until '[ "$(followers | wc -l)" -eq 2 ]'
	kill -INT -- "-${KUBETAIL_PID}"
	wait_until '[ -z "$(followers)" ]'
}

@test "exits once every stream has ended, when it follows without watching" {
	given_pods "app-1 web" "app-2 web"
	FAKE_FOLLOW_PODS="none" KUBETAIL_TIMEOUT=5 run_kubetail app
	assert_finished
	assert_output_contains "[app-1] log from app-1/web"
	assert_output_contains "[app-2] log from app-2/web"
}

@test "exits once every stream has ended with -b false, when it follows without watching" {
	given_pods "app-1 web" "app-2 web"
	FAKE_FOLLOW_PODS="none" KUBETAIL_TIMEOUT=5 run_kubetail app -b false
	assert_finished
	assert_output_contains "log from app-1/web"
	assert_output_contains "log from app-2/web"
}

@test "writes each line as it arrives, also when its output is a file" {
	given_pods "app-1 web"
	start_kubetail app
	wait_until 'grep -qF "log from app-1/web" "${BATS_TEST_TMPDIR}/output"'
	kill -TERM "${KUBETAIL_PID}"
	wait_until '[ -z "$(followers)" ]'
}

@test "dies of SIGINT on Ctrl+C, so that the shell that runs it stops too" {
	given_pods "app-1 web" "app-2 web"
	start_kubetail app
	wait_until '[ "$(followers | wc -l)" -eq 2 ]'
	kill -INT -- "-${KUBETAIL_PID}"
	local status=0
	wait "${RUNNER_PID}" || status=$?
	[ "${status}" -eq 130 ]
	wait_until '[ -z "$(followers)" ]'
}

@test "stops when its output is closed, also while watching" {
	mkdir -p "${BATS_TEST_TMPDIR}/logs"
	seq 1 50 > "${BATS_TEST_TMPDIR}/logs/app-1_web.log"
	given_pods "app-1 web"
	export FAKE_LOGS_DIR="${BATS_TEST_TMPDIR}/logs" FAKE_LINE_DELAY=0.1 KUBETAIL_WATCH=true
	run "${HELPERS}/run-isolated" 10 bash -c '"$1" app | head -4' _ "${KUBETAIL}"
	[ "$status" -eq 0 ]
	[ "${lines[3]}" = "[app-1] 2" ] || [ "${lines[3]}" = "2" ]
	wait_until '[ -z "$(followers)" ]'
	[ -z "$(pgrep -f "${FAKE_LOGS_DIR}" || true)" ]
}

@test "stops every process when the output of several streams is closed while SIGPIPE is ignored" {
	mkdir -p "${BATS_TEST_TMPDIR}/logs"
	seq 1 50 > "${BATS_TEST_TMPDIR}/logs/app-1_web.log"
	seq 1 50 > "${BATS_TEST_TMPDIR}/logs/app-2_web.log"
	given_pods "app-1 web" "app-2 web"
	export FAKE_LOGS_DIR="${BATS_TEST_TMPDIR}/logs" FAKE_LINE_DELAY=0.05
	local i
	for i in 1 2 3 4 5; do
		run perl -e '$SIG{PIPE} = "IGNORE"; exec @ARGV' "${HELPERS}/run-isolated" 10 bash -c '"$1" app | head -4' _ "${KUBETAIL}"
		[ "$status" -eq 0 ]
		wait_until '[ -z "$(followers)" ] && [ -z "$(pgrep -f "${FAKE_LOGS_DIR}" || true)" ]'
	done
}
