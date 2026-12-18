#!/usr/bin/env bats
# Tests for known bugs. Each test describes the expected behaviour and is
# skipped until the linked issue is fixed: remove the skip line together with
# the fix.

load ../helpers/common

setup() {
	common_setup
	export KUBETAIL_COLORED_OUTPUT=false
}

@test "exits with status 0 after printing logs with --follow false (#108)" {
	skip "kubetail runs 'kill 0' on exit: https://github.com/johanhaleby/kubetail/issues/108"
	given_pods "my-pod web"
	run_kubetail my-pod -f false
	[ "$status" -eq 0 ]
}

@test "does not kill the shell script that runs it (#108)" {
	skip "kubetail runs 'kill 0' on exit: https://github.com/johanhaleby/kubetail/issues/108"
	given_pods "my-pod web"
	run "${HELPERS}/run-isolated" 10 bash -c '"$1" my-pod -d > /dev/null; echo "script continued"' _ "${KUBETAIL}"
	assert_output_contains "script continued"
}

@test "--timestamps works together with --jq (#142)" {
	skip "https://github.com/johanhaleby/kubetail/issues/142"
	given_pods "my-pod web"
	given_logs my-pod web '{"message":"hello"}'
	run_kubetail my-pod -j .message --timestamps -f false
	[[ "$(kubectl_logs_calls)" == *"--timestamps"* ]]
}

@test "uses the namespace of the context given with --context (#109)" {
	skip "https://github.com/johanhaleby/kubetail/issues/109"
	given_pods "my-pod web"
	FAKE_CONFIG_NAMESPACE=dev FAKE_CONTEXT_NAMESPACES="prod:prod-ns" run_kubetail my-pod --context prod -d
	assert_file_contains "${FAKE_KUBECTL_LOG}" "get pods --context=prod -n prod-ns"
}

@test "only uses containers of the matched pod, not of pods whose name contains it (#152)" {
	skip "https://github.com/johanhaleby/kubetail/issues/152"
	given_pods "app-1 web" "my-app-1 other"
	run_kubetail app-1 -e regex -d
	assert_line "Will tail 2 logs..."
	refute_line "app-1 other"
	run_kubetail '^app-1$' -e regex -d
	assert_line "Will tail 1 logs..."
	assert_line "app-1"
}

@test "accepts the search term after the options (#159)" {
	skip "https://github.com/johanhaleby/kubetail/issues/159"
	given_pods "app-1 web" "other-1 web"
	run_kubetail -n default app -d
	assert_line "Will tail 1 logs..."
	assert_line "app-1"
}

@test "accepts a negative value for --tail (#160)" {
	skip "https://github.com/johanhaleby/kubetail/issues/160"
	given_pods "my-pod web"
	run_kubetail my-pod --tail -1 -f false
	assert_finished
	[[ "$(kubectl_logs_calls)" == *" --tail=-1 "* ]]
}

@test "KUBETAIL_TIMESTAMPS=true asks kubectl for timestamps (#161)" {
	skip "https://github.com/johanhaleby/kubetail/issues/161"
	given_pods "my-pod web"
	KUBETAIL_TIMESTAMPS=true run_kubetail my-pod -f false
	[[ "$(kubectl_logs_calls)" == *" --timestamps" ]]
	[[ "$(kubectl_logs_calls)" != *" true" ]]
}

@test "--cluster is used when looking up the containers of the pods (#162)" {
	skip "https://github.com/johanhaleby/kubetail/issues/162"
	given_pods "my-pod web"
	run_kubetail my-pod -r my-cluster -d
	[ "$(grep -c -- '--cluster my-cluster' "${FAKE_KUBECTL_LOG}")" -eq 2 ]
}

@test "-k loglevel respects --prefix false (#163)" {
	skip "https://github.com/johanhaleby/kubetail/issues/163"
	given_pods "app-1 web" "app-2 web"
	given_logs app-1 web "INFO hello"
	run_kubetail app -k loglevel -P false -f false
	assert_line "INFO hello"
}

@test "-k loglevel does not color the prefix of a single pod (#163)" {
	skip "https://github.com/johanhaleby/kubetail/issues/163"
	given_pods "app-1 web"
	given_logs app-1 web "INFO hello"
	run_kubetail app-1 -k loglevel -f false
	assert_line "[app-1] INFO hello"
}

@test "--line-buffered false works together with --jq (#164)" {
	skip "https://github.com/johanhaleby/kubetail/issues/164"
	given_pods "my-pod web"
	given_logs my-pod web '{"message":"hello"}'
	run_kubetail my-pod -b false -j .message -f false
	refute_output_contains "syntax error"
	assert_output_contains "[my-pod] hello"
}

@test "does not print colors by default when the output is not a terminal (#165)" {
	skip "https://github.com/johanhaleby/kubetail/issues/165"
	given_pods "app-1 web" "app-2 web"
	unset KUBETAIL_COLORED_OUTPUT
	# TERM supports colors, but the output is captured by the test, not a terminal
	run_kubetail app -f false
	refute_output_contains "${ESC}"
}

@test "--help and --version work when kubectl is not installed (#166)" {
	skip "https://github.com/johanhaleby/kubetail/issues/166"
	KUBECTL_BIN=no-such-kubectl run_kubetail --version
	assert_success
	KUBECTL_BIN=no-such-kubectl run_kubetail --help
	assert_success
}

@test "--help and --version do not call kubectl (#166)" {
	skip "https://github.com/johanhaleby/kubetail/issues/166"
	run_kubetail --version
	[ ! -s "${FAKE_KUBECTL_LOG}" ]
}

@test "reports a missing kubectl when KUBECTL_BIN is a path that does not exist (#167)" {
	skip "https://github.com/johanhaleby/kubetail/issues/167"
	KUBECTL_BIN=/no/such/kubectl run_kubetail my-pod
	[ "$status" -eq 1 ]
	assert_output_contains "kubectl is not installed"
}
