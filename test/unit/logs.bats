#!/usr/bin/env bats
# The arguments kubetail passes to "kubectl logs", and the environment
# variables that change their defaults.

load ../helpers/common

setup() {
	common_setup
	export KUBETAIL_COLORED_OUTPUT=false
	given_pods "my-pod web"
}

# The single "kubectl logs" call, after running kubetail with the given arguments
logs_call() {
	run_kubetail my-pod "$@"
	kubectl_logs_calls
}

@test "uses the documented defaults for kubectl logs" {
	run_kubetail my-pod -f false
	assert_finished
	# -f false is given here, everything else is the default
	[ "$(kubectl_logs_calls)" = "logs my-pod web -f=false --previous=false --tail=10 -n default" ]
}

@test "follows the logs by default and keeps running" {
	# kubectl keeps following, so kubetail does too
	FAKE_FOLLOW_SECONDS=5 KUBETAIL_TIMEOUT=2 run_kubetail my-pod
	# 124 means kubetail was still running when the timeout expired
	[ "$status" -eq 124 ]
	[[ "$(kubectl_logs_calls)" == *" -f=true "* ]]
	assert_output_contains "[my-pod] log from my-pod/web"
}

@test "-f false prints the logs and exits" {
	KUBETAIL_TIMEOUT=5 run_kubetail my-pod -f false
	assert_finished
	assert_line "[my-pod] log from my-pod/web"
}

@test "--follow false is the same as -f false" {
	[[ "$(logs_call --follow false)" == *" -f=false "* ]]
}

@test "-f without a value follows" {
	[[ "$(KUBETAIL_TIMEOUT=2 logs_call -p false -f)" == *" -f=true "* ]]
}

@test "-f followed by a word other than true or false is an error" {
	run_kubetail my-pod -f yes
	[ "$status" -eq 1 ]
	assert_output_contains "Unexpected argument 'yes'"
	[ -z "$(kubectl_logs_calls)" ]
}

@test "KUBETAIL_FOLLOW=false turns off following" {
	export KUBETAIL_FOLLOW=false
	run_kubetail my-pod
	assert_finished
	[[ "$(kubectl_logs_calls)" == *" -f=false "* ]]
}

@test "-f true overrides KUBETAIL_FOLLOW=false" {
	export KUBETAIL_FOLLOW=false
	[[ "$(KUBETAIL_TIMEOUT=2 logs_call -f true)" == *" -f=true "* ]]
}

@test "-p true asks for the logs of the previous container" {
	[[ "$(logs_call -f false -p true)" == *" --previous=true "* ]]
}

@test "-p without a value asks for the logs of the previous container" {
	[[ "$(logs_call -f false -p)" == *" --previous=true "* ]]
}

@test "--previous false keeps the current container" {
	[[ "$(logs_call -f false --previous false)" == *" --previous=false "* ]]
}

@test "KUBETAIL_PREVIOUS=true sets the default for --previous" {
	export KUBETAIL_PREVIOUS=true
	[[ "$(logs_call -f false)" == *" --previous=true "* ]]
}

@test "-s sets how old logs may be" {
	[[ "$(logs_call -f false -s 5m)" == *" --since=5m "* ]]
}

@test "--since sets how old logs may be" {
	[[ "$(logs_call -f false --since 3h)" == *" --since=3h "* ]]
}

@test "--since without a value means 10s" {
	[[ "$(logs_call -f false --since '')" == *" --since=10s "* ]]
}

@test "--since on its own shows all lines of that time" {
	[[ "$(logs_call -f false --since 5m)" != *"--tail"* ]]
}

@test "--since and --tail can be given together" {
	local call
	call=$(logs_call -f false --since 1h --tail 50)
	[[ "${call}" == *" --since=1h "* ]]
	[[ "${call}" == *" --tail=50 "* ]]
}

@test "shows the last 10 lines when neither --since nor --tail is given" {
	local call
	call=$(logs_call -f false)
	[[ "${call}" == *" --tail=10 "* ]]
	[[ "${call}" != *"--since"* ]]
}

@test "KUBETAIL_SINCE sets the default for --since" {
	export KUBETAIL_SINCE=1h
	[[ "$(logs_call -f false)" == *" --since=1h "* ]]
}

@test "--tail sets the number of lines" {
	[[ "$(logs_call -f false --tail 5)" == *" --tail=5 "* ]]
}

@test "--tail without a value means 10" {
	[[ "$(logs_call -f false --tail '')" == *" --tail=10 "* ]]
}

@test "--tail -1 shows all lines" {
	local call
	call=$(logs_call -f false --tail -1)
	[[ "${call}" == *" --tail=-1 "* ]]
	[[ "${call}" != *"--since"* ]]
}

@test "--tail 0 shows no old lines" {
	[[ "$(logs_call -f false --tail 0)" == *" --tail=0 "* ]]
}

@test "KUBETAIL_SINCE and KUBETAIL_TAIL set to empty count as not set" {
	export KUBETAIL_SINCE="" KUBETAIL_TAIL=""
	[[ "$(logs_call -f false)" == *" --tail=10 "* ]]
}

@test "KUBETAIL_SINCE alone turns off the default line limit" {
	export KUBETAIL_SINCE=2h
	local call
	call=$(logs_call -f false)
	[[ "${call}" == *" --since=2h "* ]]
	[[ "${call}" != *"--tail"* ]]
}

@test "KUBETAIL_TAIL sets the default for --tail" {
	export KUBETAIL_TAIL=100
	[[ "$(logs_call -f false)" == *" --tail=100 "* ]]
}

@test "--timestamps asks kubectl for timestamps" {
	run_kubetail my-pod -f false --timestamps
	assert_finished
	[[ "$(kubectl_logs_calls)" == *" --timestamps" ]]
	assert_line "[my-pod] 2024-01-01T00:00:00.000000000Z log from my-pod/web"
}

@test "--timestamps true asks kubectl for timestamps" {
	[[ "$(logs_call -f false --timestamps true)" == *" --timestamps" ]]
}

@test "KUBETAIL_TIMESTAMPS=false is passed on as --timestamps=false" {
	KUBETAIL_TIMESTAMPS=false run_kubetail my-pod -f false
	[[ "$(kubectl_logs_calls)" == *" --timestamps=false" ]]
}

@test "--timestamps false is passed on as --timestamps=false" {
	run_kubetail my-pod -f false --timestamps false
	[[ "$(kubectl_logs_calls)" == *" --timestamps=false" ]]
	assert_line "[my-pod] log from my-pod/web"
}

@test "no timestamps are asked for by default" {
	[[ "$(logs_call -f false)" != *"--timestamps"* ]]
}

@test "starts one kubectl logs call per pod and container" {
	given_pods "app-1 web sidecar" "app-2 web"
	run_kubetail app -f false
	assert_finished
	local calls
	calls=$(kubectl_logs_calls | cut -d ' ' -f1-3 | sort)
	[ "$calls" = "$(printf 'logs app-1 sidecar\nlogs app-1 web\nlogs app-2 web')" ]
}

@test "-b false passes the same arguments to kubectl logs as -b true" {
	local args=(-t int1-context -n team-c -s 5m --tail 3 -p true --timestamps -f false)
	run_kubetail my-pod "${args[@]}" -b true
	assert_finished
	local buffered
	buffered=$(kubectl_logs_calls)
	[ "${buffered}" = "--context=int1-context logs my-pod web -f=false --previous=true --since=5m --tail=3 --namespace team-c --timestamps" ]
	: > "${FAKE_KUBECTL_LOG}"
	run_kubetail my-pod "${args[@]}" -b false
	assert_finished
	[ "$(kubectl_logs_calls)" = "${buffered}" ]
}
