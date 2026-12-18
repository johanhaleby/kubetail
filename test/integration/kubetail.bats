#!/usr/bin/env bats
# Integration tests that run kubetail against a real Kubernetes cluster,
# for example one created with kind. They use the current kubectl context.
#
# Run with: KUBETAIL_INTEGRATION=1 bats test/integration
# Without KUBETAIL_INTEGRATION=1 the tests are skipped.

REPO_ROOT="$(cd "${BATS_TEST_DIRNAME}/../.." && pwd)"
KUBETAIL="${REPO_ROOT}/kubetail"
NAMESPACE=kubetail-it

setup_file() {
	[ "${KUBETAIL_INTEGRATION}" = "1" ] || return 0
	kubectl apply -f "${BATS_TEST_DIRNAME}/pods.yaml"
	kubectl wait --namespace "${NAMESPACE}" --for=condition=Ready pod --selector 'app!=slow' --timeout=180s
	# slow-init never gets ready, so wait until its init container runs
	local i
	for i in $(seq 1 90); do
		[ -n "$(kubectl get pod slow-init --namespace "${NAMESPACE}" --output=jsonpath='{.status.initContainerStatuses[0].state.running.startedAt}')" ] && break
		sleep 2
	done
	# An ephemeral container, as kubectl debug adds them. A pod that an earlier run left has it already.
	[ -n "$(kubectl get pod multi-container --namespace "${NAMESPACE}" --output=jsonpath='{.spec.ephemeralContainers[*].name}')" ] ||
		kubectl debug multi-container --namespace "${NAMESPACE}" --image=busybox:1.36 --container=debugger -- \
		sh -c 'i=0; while true; do echo "debugger line $i"; i=$((i+1)); sleep 1; done'
	for i in $(seq 1 60); do
		[ -n "$(kubectl get pod multi-container --namespace "${NAMESPACE}" --output=jsonpath='{.status.ephemeralContainerStatuses[0].state.running.startedAt}')" ] && break
		sleep 2
	done
	# Make sure that every container has written a few lines
	sleep 3
}

teardown_file() {
	[ "${KUBETAIL_INTEGRATION}" = "1" ] || return 0
	kubectl delete namespace "${NAMESPACE}" --wait=false || true
}

setup() {
	[ "${KUBETAIL_INTEGRATION}" = "1" ] || skip "set KUBETAIL_INTEGRATION=1 to run against a cluster"
	unset KUBECTL_BIN
	local var
	for var in $(env | grep -o '^KUBETAIL_[A-Z_]*' | grep -v '^KUBETAIL_INTEGRATION$'); do
		unset "$var"
	done
	export TERM=xterm-256color
	export KUBETAIL_COLORED_OUTPUT=false
	export KUBETAIL_NAMESPACE="${NAMESPACE}"
	# Without watching, kubetail ends when its streams end. The tests of watching turn it on.
	export KUBETAIL_WATCH=false
}

# Runs kubetail in its own process group with a timeout (see test/helpers/run-isolated)
run_kubetail() {
	run "${REPO_ROOT}/test/helpers/run-isolated" "${KUBETAIL_TIMEOUT:-30}" "${KUBETAIL}" "$@"
}

assert_finished() {
	if [ "$status" -ne 0 ]; then
		echo "unexpected status $status. Output:" >&2
		echo "$output" >&2
		return 1
	fi
}

assert_output_contains() {
	if [[ "$output" != *"$1"* ]]; then
		printf 'expected output to contain:\n  %s\nactual output:\n%s\n' "$1" "$output" >&2
		return 1
	fi
}

refute_output_contains() {
	if [[ "$output" == *"$1"* ]]; then
		printf 'expected output not to contain:\n  %s\nactual output:\n%s\n' "$1" "$output" >&2
		return 1
	fi
}

# Number of output lines that start with the given text
count_lines_starting_with() {
	printf '%s\n' "${lines[@]}" | grep -cF -- "$1" || true
}

# The template kubetail finds the pods with, as it is in kubetail
pods_template() {
	eval "$(sed -n '/^container_status_template=/p; /^pods_template=/p' "${KUBETAIL}")"
	printf '%s' "${pods_template}"
}

@test "the pods template prints the phase, containers and container statuses of each pod" {
	run kubectl get pods --namespace "${NAMESPACE}" --output=jsonpath="$(pods_template)"
	[ "$status" -eq 0 ]
	# Shown in the test output, so that the format can be checked against a real cluster
	printf '# %s\n' "${lines[@]}" >&3
	local tab=$'\t' multi pending
	multi=$(printf '%s\n' "${lines[@]}" | grep "^multi-container${tab}")
	pending=$(printf '%s\n' "${lines[@]}" | grep "^slow-init${tab}")
	[[ "$multi" == "multi-container${tab}Running${tab}web sidecar init-step ${tab}"* ]]
	[[ "$multi" =~ web\|[a-z0-9.-]+://[0-9a-f]+\|[0-9TZ:-]+\|\| ]]
	[[ "$multi" =~ init-step\|[a-z0-9.-]+://[0-9a-f]+\|\|\|Completed ]]
	[[ "$multi" =~ debugger\|[a-z0-9.-]+://[0-9a-f]+\|[0-9TZ:-]+\|\| ]]
	[[ "$multi" == *"${tab}debugger " ]]
	[[ "$pending" == "slow-init${tab}Pending${tab}app wait-step ${tab}"* ]]
	[[ "$pending" =~ app\|\|\|PodInitializing\| ]]
	[[ "$pending" =~ wait-step\|[a-z0-9.-]+://[0-9a-f]+\|[0-9TZ:-]+\|\| ]]
}

@test "-c tails an ephemeral container" {
	run_kubetail multi-container -c debugger -f false --since 1h
	assert_finished
	assert_output_contains "[multi-container] debugger line 0"
}

@test "tails only the started containers of a pending pod" {
	run_kubetail slow-init -f false --since 1h
	assert_finished
	assert_output_contains "Will tail 1 logs..."
	assert_output_contains "[slow-init] wait-step line 0"
	refute_output_contains "Error"
}

@test "tails the running init container of a pending pod (#115)" {
	run_kubetail slow-init -c wait-step -f false --since 1h
	assert_finished
	assert_output_contains "[slow-init] wait-step line 0"
}

@test "dry run lists all containers of the matching pods, including init containers" {
	run_kubetail multi-container -d
	assert_finished
	assert_output_contains "Will tail 3 logs..."
	assert_output_contains "multi-container web"
	assert_output_contains "multi-container sidecar"
	assert_output_contains "multi-container init-step"
}

@test "dry run lists pods by substring" {
	run_kubetail container -d
	assert_finished
	assert_output_contains "Will tail 4 logs..."
	assert_output_contains "single-container"
}

@test "prints the logs of every container with a prefix" {
	run_kubetail multi-container -f false --since 1h
	assert_finished
	assert_output_contains "[multi-container web] web line 0"
	assert_output_contains "[multi-container sidecar] sidecar line 0"
	assert_output_contains "[multi-container init-step] init step done"
}

@test "-c only prints the logs of the given container" {
	run_kubetail multi-container -c sidecar -f false --since 1h
	assert_finished
	assert_output_contains "[multi-container] sidecar line 0"
	refute_output_contains "web line"
}

@test "comma separated search terms tail several pods" {
	run_kubetail single-container,json-logger -f false --since 1h
	assert_finished
	assert_output_contains "[single-container] main line 0"
	assert_output_contains "[json-logger] plain line 0"
}

@test "regex matching tails the matching pods" {
	run_kubetail '^single' -e regex -f false --since 1h
	assert_finished
	assert_output_contains "Will tail 1 logs..."
	assert_output_contains "[single-container] main line 0"
}

@test "-l selects pods by label" {
	run_kubetail -l app=demo -d
	assert_finished
	assert_output_contains "Will tail 4 logs..."
	refute_output_contains "json-logger"
}

@test "-n selects the namespace" {
	unset KUBETAIL_NAMESPACE
	run_kubetail single-container -n "${NAMESPACE}" -f false --since 1h
	assert_finished
	assert_output_contains "[single-container] main line 0"
}

@test "reports that no pod matches in another namespace" {
	unset KUBETAIL_NAMESPACE
	run_kubetail single-container -n default -d
	[ "$status" -eq 1 ]
	assert_output_contains "No pod exists that matches single-container"
}

@test "-t uses the given context" {
	local context
	context=$(kubectl config current-context)
	run_kubetail single-container -t "$context" -f false --since 1h
	assert_finished
	assert_output_contains "[single-container] main line 0"
}

@test "--tail limits the number of lines" {
	run_kubetail single-container -f false --since 1h --tail 2
	assert_finished
	[ "$(count_lines_starting_with "[single-container] main line")" -eq 2 ]
}

@test "shows the last 10 lines of each container by default" {
	# The container prints a line every second, so wait until it has printed more than 10
	local i
	for i in $(seq 1 30); do
		[ "$(kubectl logs -n "${NAMESPACE}" single-container | wc -l)" -gt 10 ] && break
		sleep 1
	done
	run_kubetail single-container -f false
	assert_finished
	[ "$(count_lines_starting_with "[single-container] main line")" -eq 10 ]
}

@test "--since limits how old the logs are" {
	run_kubetail single-container -f false --since 1s
	assert_finished
	[ "$(printf '%s\n' "${lines[@]}" | grep -cx '\[single-container\] main line [0-2]')" -eq 0 ]
}

@test "--timestamps adds a timestamp to each line" {
	run_kubetail single-container -f false --since 1h --tail 1 --timestamps
	assert_finished
	[[ "$output" =~ \[single-container\]\ [0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:.]+Z\ main\ line ]]
}

@test "-j parses JSON lines and keeps other lines" {
	run_kubetail json-logger -j .message -f false --since 1h
	assert_finished
	assert_output_contains "[json-logger] json line 0"
	assert_output_contains "[json-logger] plain line 0"
	refute_output_contains '"level"'
}

@test "follows the logs by default" {
	KUBETAIL_TIMEOUT=6 run_kubetail single-container --since 1s
	# 124: still running when the timeout expired
	[ "$status" -eq 124 ]
	# At least 3 new lines in about 5 seconds
	[ "$(count_lines_starting_with "[single-container] main line")" -ge 3 ]
}

@test "aggregates followed logs from several pods" {
	KUBETAIL_TIMEOUT=6 run_kubetail -l app=demo --since 1s
	[ "$status" -eq 124 ]
	assert_output_contains "[single-container] main line"
	assert_output_contains "[multi-container web] web line"
	assert_output_contains "[multi-container sidecar] sidecar line"
}

@test "-k line colors the output" {
	run_kubetail -l app=demo -k line -f false --since 1h --tail 1
	assert_finished
	assert_output_contains $'\033[31m'
}

@test "-b false prints the logs" {
	run_kubetail single-container -b false -f false --since 1h --tail 1
	assert_finished
	assert_output_contains "[single-container] main line"
}

@test "watching tails a pod that is created after kubetail started" {
	kubectl delete pod late-pod --namespace "${NAMESPACE}" --ignore-not-found --wait=true
	local out="${BATS_TEST_TMPDIR}/output"
	# -b false, so that the lines reach the file while kubetail runs
	KUBETAIL_WATCH=true "${REPO_ROOT}/test/helpers/run-isolated" 150 "${KUBETAIL}" late-pod -b false > "${out}" 2>&1 &
	local runner=$! i
	local waited=false
	for i in $(seq 1 30); do
		grep -q "Waiting for pods matching late-pod" "${out}" && { waited=true; break; }
		sleep 1
	done
	[ "${waited}" = true ]
	kubectl run late-pod --namespace "${NAMESPACE}" --image=busybox:1.36 --restart=Never -- sh -c 'echo "late pod line"; sleep 3600'
	local found=false
	for i in $(seq 1 120); do
		if grep -q "late pod line" "${out}"; then
			found=true
			break
		fi
		sleep 1
	done
	kill -TERM -- "-$(pgrep -P "${runner}")" 2>/dev/null || true
	wait "${runner}" || true
	kubectl delete pod late-pod --namespace "${NAMESPACE}" --wait=false || true
	cat "${out}"
	[ "${found}" = true ]
}

@test "watching tails the pod that replaces a deleted pod of a Deployment" {
	kubectl delete deployment replaced --namespace "${NAMESPACE}" --ignore-not-found --wait=true
	kubectl create deployment replaced --namespace "${NAMESPACE}" --image=busybox:1.36 -- sh -c 'echo "started $(hostname)"; sleep 3600'
	kubectl rollout status deployment replaced --namespace "${NAMESPACE}" --timeout=120s
	local first
	first=$(kubectl get pods --namespace "${NAMESPACE}" --selector app=replaced --output=jsonpath='{.items[0].metadata.name}')
	local out="${BATS_TEST_TMPDIR}/output"
	KUBETAIL_WATCH=true "${REPO_ROOT}/test/helpers/run-isolated" 200 "${KUBETAIL}" replaced -b false > "${out}" 2>&1 &
	local runner=$!
	local i
	for i in $(seq 1 30); do
		grep -q "started ${first}" "${out}" && break
		sleep 1
	done
	kubectl delete pod "${first}" --namespace "${NAMESPACE}" --wait=false
	local found=false
	for i in $(seq 1 150); do
		if grep "started replaced-" "${out}" | grep -qv "started ${first}"; then
			found=true
			break
		fi
		sleep 1
	done
	kill -TERM -- "-$(pgrep -P "${runner}")" 2>/dev/null || true
	wait "${runner}" || true
	kubectl delete deployment replaced --namespace "${NAMESPACE}" --wait=false || true
	cat "${out}"
	[ "${found}" = true ]
}

@test "watching tails a container again after it restarted (#67)" {
	kubectl delete pod restarter --namespace "${NAMESPACE}" --ignore-not-found --wait=true
	kubectl run restarter --namespace "${NAMESPACE}" --image=busybox:1.36 --restart=Always -- sh -c 'echo "instance $(cat /proc/sys/kernel/random/uuid)"; sleep 5; exit 1'
	kubectl wait --namespace "${NAMESPACE}" --for=condition=Ready pod/restarter --timeout=120s
	local out="${BATS_TEST_TMPDIR}/output"
	KUBETAIL_WATCH=true "${REPO_ROOT}/test/helpers/run-isolated" 200 "${KUBETAIL}" restarter -b false > "${out}" 2>&1 &
	local runner=$!
	local i found=false
	for i in $(seq 1 150); do
		if [ "$(grep -o 'instance [0-9a-f-]*' "${out}" | sort -u | wc -l)" -ge 2 ]; then
			found=true
			break
		fi
		sleep 1
	done
	kill -TERM -- "-$(pgrep -P "${runner}")" 2>/dev/null || true
	wait "${runner}" || true
	kubectl delete pod restarter --namespace "${NAMESPACE}" --wait=false || true
	cat "${out}"
	[ "${found}" = true ]
}
