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
	# kubetail runs in its own process group, so a test that fails before kubetail has stopped
	# leaves nothing behind once that group is stopped
	[ -z "${KUBETAIL_PID}" ] || kill -TERM -- "-${KUBETAIL_PID}" 2>/dev/null || true
	pkill -f "sleep ${FAKE_FOLLOW_SECONDS}" || true
	if [ -n "${RUNNER_PID}" ]; then
		kill "${RUNNER_PID}" 2>/dev/null || true
		wait "${RUNNER_PID}" 2>/dev/null || true
	fi
}

followers() {
	pgrep -f "sleep ${FAKE_FOLLOW_SECONDS}" || true
}

# Runs the command given as a string until it succeeds, for at most 5 seconds
wait_until() {
	local i
	for i in $(seq 1 50); do
		eval "$1" && return 0
		sleep 0.1
	done
	echo "timed out waiting for: $1" >&2
	return 1
}

# The descendants of process $1
descendants_of() {
	local processes child
	processes=$(ps -A -o pid= -o ppid=)
	for child in $(awk -v parent="$1" '$2 == parent { print $1 }' <<< "${processes}"); do
		descendants_of "${child}"
		echo "${child}"
	done
}

# Starts kubetail in the background, in its own process group, and sets KUBETAIL_PID
start_kubetail() {
	"${HELPERS}/run-isolated" 30 "${KUBETAIL}" "$@" > "${BATS_TEST_TMPDIR}/output" 2>&1 &
	RUNNER_PID=$!
	wait_until '[ -n "$(pgrep -P "${RUNNER_PID}")" ]'
	KUBETAIL_PID=$(pgrep -P "${RUNNER_PID}")
}

none_alive() {
	local pid
	for pid in "$@"; do
		kill -0 "${pid}" 2>/dev/null && return 1
	done
	return 0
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

@test "stops its whole process group when ps is not installed" {
	unset KUBECTL_BIN
	given_pods "my-pod app"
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
	KUBETAIL="${BATS_TEST_TMPDIR}/kubetail-without-ps" start_kubetail my-pod
	wait_until '[ "$(followers | wc -l)" -eq 1 ]'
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
