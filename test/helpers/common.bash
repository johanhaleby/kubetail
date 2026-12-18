# Shared setup for the kubetail unit tests.

REPO_ROOT="$(cd "${BATS_TEST_DIRNAME}/../.." && pwd)"
KUBETAIL="${REPO_ROOT}/kubetail"
HELPERS="${REPO_ROOT}/test/helpers"

ESC=$'\033'

common_setup() {
	export KUBECTL_BIN="${HELPERS}/kubectl"
	export FAKE_KUBECTL_LOG="${BATS_TEST_TMPDIR}/kubectl.log"
	export FAKE_PODS_FILE="${BATS_TEST_TMPDIR}/pods"
	export FAKE_LOGS_DIR="${BATS_TEST_TMPDIR}/logs"
	export FAKE_CONFIG_NAMESPACE=""
	export FAKE_SELECTOR_PODS=""
	mkdir -p "${FAKE_LOGS_DIR}"
	: > "${FAKE_KUBECTL_LOG}"
	: > "${FAKE_PODS_FILE}"

	# A terminal type is needed for tput; colors are tested explicitly with -k
	export TERM=xterm-256color
	unset NO_COLOR

	# Make sure that no KUBETAIL_* settings from the environment leak into the tests
	local var
	for var in $(env | grep -o '^KUBETAIL_[A-Z_]*'); do
		unset "$var"
	done
	# Without watching, kubetail ends when its streams end. The tests of watching turn it on.
	export KUBETAIL_WATCH=false
}

# Test files can define their own setup() that calls common_setup
setup() {
	common_setup
}

# Usage: given_pods "pod-a container1 container2" "pod-b container1" ...
given_pods() {
	printf '%s\n' "$@" > "${FAKE_PODS_FILE}"
}

# Usage: given_logs <pod> <container> <line>...
given_logs() {
	local pod="$1" container="$2"
	shift 2
	printf '%s\n' "$@" > "${FAKE_LOGS_DIR}/${pod}_${container}.log"
}

# Runs kubetail in its own process group with a timeout, so that its
# "tail -f" never blocks the test runner.
# Usage: run_kubetail [args...]
run_kubetail() {
	run "${HELPERS}/run-isolated" "${KUBETAIL_TIMEOUT:-10}" "${KUBETAIL}" "$@"
}

# The "kubectl logs" calls made by kubetail, one per line
kubectl_logs_calls() {
	grep ' logs \|^logs ' "${FAKE_KUBECTL_LOG}" || true
}

# The "kubectl get pods" calls made by kubetail, one per line
kubectl_get_pods_calls() {
	grep 'get pods' "${FAKE_KUBECTL_LOG}" || true
}

assert_success() {
	if [ "$status" -ne 0 ]; then
		echo "expected success, got status $status. Output:" >&2
		echo "$output" >&2
		return 1
	fi
}

assert_finished() {
	if [ "$status" -ne 0 ]; then
		echo "expected kubetail to finish with status 0, got status $status. Output:" >&2
		echo "$output" >&2
		return 1
	fi
}

assert_failure() {
	if [ "$status" -eq 0 ]; then
		echo "expected failure, got status 0. Output:" >&2
		echo "$output" >&2
		return 1
	fi
}

assert_output_contains() {
	if [[ "$output" != *"$1"* ]]; then
		printf 'expected output to contain:\n  %q\nactual output:\n%s\n' "$1" "$output" >&2
		return 1
	fi
}

refute_output_contains() {
	if [[ "$output" == *"$1"* ]]; then
		printf 'expected output not to contain:\n  %q\nactual output:\n%s\n' "$1" "$output" >&2
		return 1
	fi
}

assert_line() {
	local line
	for line in "${lines[@]}"; do
		[[ "$line" == "$1" ]] && return 0
	done
	printf 'expected a line equal to:\n  %q\nactual output:\n%s\n' "$1" "$output" >&2
	return 1
}

refute_line() {
	local line
	for line in "${lines[@]}"; do
		if [[ "$line" == "$1" ]]; then
			printf 'expected no line equal to:\n  %q\nactual output:\n%s\n' "$1" "$output" >&2
			return 1
		fi
	done
}

assert_file_contains() {
	if ! grep -qF -- "$2" "$1"; then
		printf 'expected %s to contain:\n  %s\nactual content:\n%s\n' "$1" "$2" "$(cat "$1")" >&2
		return 1
	fi
}

refute_file_contains() {
	if grep -qF -- "$2" "$1"; then
		printf 'expected %s not to contain:\n  %s\nactual content:\n%s\n' "$1" "$2" "$(cat "$1")" >&2
		return 1
	fi
}

# Escape sequences as produced by tput for xterm-256color
color() { tput setaf "$1"; }
reset_color() { tput sgr0; }

# --- kubetail running in the background --------------------------------------
# These need FAKE_FOLLOW_SECONDS to be unique per test, see processes.bats

# Stops what start_kubetail started, for teardown
stop_started_kubetail() {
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

# Starts kubetail in the background, in its own process group, and sets KUBETAIL_PID. Its output
# goes to $BATS_TEST_TMPDIR/output, and its errors too, unless KUBETAIL_ERRORS names another file.
start_kubetail() {
	if [ -n "${KUBETAIL_ERRORS}" ]; then
		"${HELPERS}/run-isolated" 30 "${KUBETAIL}" "$@" > "${BATS_TEST_TMPDIR}/output" 2> "${KUBETAIL_ERRORS}" &
	else
		"${HELPERS}/run-isolated" 30 "${KUBETAIL}" "$@" > "${BATS_TEST_TMPDIR}/output" 2>&1 &
	fi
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
