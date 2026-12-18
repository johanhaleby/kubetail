#!/usr/bin/env bats
# Selecting pods and containers, and the kubectl arguments used to find them.
# These tests use --dry-run, which prints the matched pods and containers.

load ../helpers/common

setup() {
	common_setup
	# Plain pod names in the dry run preview
	export KUBETAIL_COLORED_OUTPUT=false
}

@test "matches pods by substring" {
	given_pods "app1-v1-aaa web" "app1-v1-bbb web" "app2-v3-ccc web" "my-demo-ddd web"
	run_kubetail app1 -d
	assert_finished
	assert_line "Will tail 2 logs..."
	assert_line "app1-v1-aaa"
	assert_line "app1-v1-bbb"
	refute_line "app2-v3-ccc"
	refute_line "my-demo-ddd"
}

@test "substring matching does not treat the search term as a regex" {
	given_pods "app.1-a web" "appx1-b web"
	run_kubetail app.1 -d
	assert_finished
	assert_line "Will tail 2 logs..."
	# grep without -E still treats "." as any character, so both match
	assert_line "app.1-a"
	assert_line "appx1-b"
	refute_output_contains "Using regex"
}

@test "finds the pods and their containers with one kubectl call" {
	given_pods "my-pod web"
	run_kubetail my-pod -d
	assert_finished
	[ "$(kubectl_get_pods_calls | wc -l | tr -d ' ')" -eq 1 ]
}

@test "leaves out pods that have failed or succeeded (#131)" {
	given_pods "app-1 web" "app-2 phase=Failed web" "app-3 phase=Succeeded web" "app-4 phase=Unknown web"
	run_kubetail app -d
	assert_finished
	assert_line "Will tail 1 logs..."
	assert_line "app-1"
	refute_output_contains "app-2"
	refute_output_contains "app-3"
	refute_output_contains "app-4"
}

@test "leaves out failed and succeeded pods on the server" {
	given_pods "app-1 web"
	run_kubetail app -d
	assert_finished
	assert_file_contains "${FAKE_KUBECTL_LOG}" "--field-selector=status.phase!=Failed,status.phase!=Succeeded"
}

@test "tails the running init container of a pending pod, and not its waiting containers (#115)" {
	given_pods "app-1 phase=Pending web::waiting init-db"
	run_kubetail app -f false
	assert_finished
	[ "$(kubectl_logs_calls)" = "logs app-1 init-db -f=false --previous=false --tail=10 -n default" ]
}

@test "tails the containers of a running pod that have started, and not its waiting containers" {
	given_pods "app-1 web sidecar::waiting"
	run_kubetail app -f false
	assert_finished
	[ "$(kubectl_logs_calls)" = "logs app-1 web -f=false --previous=false --tail=10 -n default" ]
}

@test "leaves out a pending pod where only an ephemeral container has started, without -c" {
	given_pods "app-1 phase=Pending web::waiting +debugger"
	run_kubetail app -d
	[ "$status" -eq 1 ]
	assert_output_contains "No pod exists that matches app"
}

@test "tails a container that waits to restart, since kubectl logs prints its last instance" {
	given_pods "app-1 web:app-1-web-1:waiting"
	run_kubetail app -f false
	assert_finished
	[ "$(kubectl_logs_calls)" = "logs app-1 web -f=false --previous=false --tail=10 -n default" ]
}

@test "leaves out a pending pod whose containers have not started" {
	given_pods "app-1 phase=Pending web::none init-db::none" "app-2 phase=Pending web::waiting"
	run_kubetail app -d
	[ "$status" -eq 1 ]
	assert_output_contains "No pod exists that matches app"
}

@test "-c leaves out an ephemeral container that has not started" {
	given_pods "app-1 web +debugger::waiting"
	run_kubetail app -c debugger -d
	[ "$status" -eq 1 ]
	assert_output_contains "No container matching debugger exists in the pods that match app"
}

@test "reports when no pod matches" {
	given_pods "app1 web"
	run_kubetail nothing-matches
	[ "$status" -eq 1 ]
	assert_output_contains "No pod exists that matches nothing-matches"
}

@test "reports when there are no pods at all" {
	run_kubetail my-pod
	[ "$status" -eq 1 ]
	assert_output_contains "No pod exists that matches my-pod"
}

@test "matches all running pods when the search term is empty" {
	given_pods "app1 web" "app2 web" "app3 web"
	run_kubetail "" -d
	assert_finished
	assert_line "Will tail 3 logs..."
}

@test "comma separated search terms match each term" {
	given_pods "app1-aaa web" "app2-bbb web" "app3-ccc web"
	run_kubetail app1,app2 -d
	assert_finished
	assert_line "Using regex '.*app1.*|.*app2.*' to match pods"
	assert_line "Will tail 2 logs..."
	assert_line "app1-aaa"
	assert_line "app2-bbb"
	refute_line "app3-ccc"
}

@test "comma separated search terms with three terms" {
	given_pods "a-1 web" "b-1 web" "c-1 web" "d-1 web"
	run_kubetail a-,b-,c- -d
	assert_finished
	assert_line "Using regex '.*a-.*|.*b-.*|.*c-.*' to match pods"
	assert_line "Will tail 3 logs..."
	refute_line "d-1"
}

@test "-e regex matches pods with a regular expression" {
	given_pods "app1-v1-aaa web" "app1-v2-bbb web" "my-demo-ccc web" "other-ddd web"
	run_kubetail '^app1-v1|.*my-demo.*' -e regex -d
	assert_finished
	assert_line "Using regex '^app1-v1|.*my-demo.*' to match pods"
	assert_line "Will tail 2 logs..."
	assert_line "app1-v1-aaa"
	assert_line "my-demo-ccc"
}

@test "--regex as the last argument enables regex matching" {
	given_pods "app1 web" "app2 web" "xapp3 web"
	run_kubetail '^app' --regex
	# no -d, so check the preview only
	assert_line "Using regex '^app' to match pods"
	assert_line "Will tail 2 logs..."
}

@test "-e substring keeps substring matching" {
	given_pods "app1-a web" "xapp1-b web"
	run_kubetail app1 -e substring -d
	assert_finished
	refute_output_contains "Using regex"
	assert_line "Will tail 2 logs..."
}

@test "a comma in the search term is a regex character when -e regex is given" {
	given_pods "a,b web" "a web"
	run_kubetail 'a,b' -e regex -d
	assert_finished
	assert_line "Using regex 'a,b' to match pods"
	assert_line "Will tail 1 logs..."
	assert_line "a,b"
}

# --- label selector ----------------------------------------------------------

@test "-l passes the label selector to kubectl" {
	given_pods "app1 web" "app2 web"
	FAKE_SELECTOR_PODS="app2" run_kubetail -l service=my-service -d
	assert_finished
	assert_file_contains "${FAKE_KUBECTL_LOG}" "--selector service=my-service"
	assert_line "Will tail 1 logs..."
	assert_line "app2"
}

@test "--selector ignores the pod search term" {
	given_pods "app1 web" "app2 web"
	FAKE_SELECTOR_PODS="app1 app2" run_kubetail app1 --selector app=x -d
	assert_finished
	assert_line "Will tail 2 logs..."
}

@test "a label selector with several labels is passed as one argument" {
	given_pods "app1 web"
	FAKE_SELECTOR_PODS="app1" run_kubetail --selector 'app=x,tier=backend' -d
	assert_finished
	assert_file_contains "${FAKE_KUBECTL_LOG}" "--selector app=x,tier=backend"
}

# --- namespace -----------------------------------------------------------------

@test "uses the default namespace when the kubectl config has none" {
	given_pods "my-pod web"
	run_kubetail my-pod
	assert_file_contains "${FAKE_KUBECTL_LOG}" "get pods -n default"
	while read -r call; do
		[[ "$call" == *" -n default"* ]]
	done < <(kubectl_logs_calls)
}

@test "uses the namespace from the current kubectl context" {
	given_pods "my-pod web"
	FAKE_CONFIG_NAMESPACE=team-a run_kubetail my-pod -f false
	assert_file_contains "${FAKE_KUBECTL_LOG}" "config view --minify --output jsonpath={..namespace}"
	assert_file_contains "${FAKE_KUBECTL_LOG}" "get pods -n team-a"
	[[ "$(kubectl_logs_calls)" == *" -n team-a"* ]]
}

@test "KUBETAIL_NAMESPACE overrides the namespace of the kubectl context" {
	given_pods "my-pod web"
	FAKE_CONFIG_NAMESPACE=team-a KUBETAIL_NAMESPACE=team-b run_kubetail my-pod -f false
	assert_file_contains "${FAKE_KUBECTL_LOG}" "get pods -n team-b"
	refute_file_contains "${FAKE_KUBECTL_LOG}" "team-a"
}

@test "KUBETAIL_NAMESPACE overrides the namespace of the context given with --context" {
	given_pods "my-pod web"
	FAKE_CONTEXT_NAMESPACES="prod:prod-ns" KUBETAIL_NAMESPACE=team-b run_kubetail my-pod --context prod -d
	assert_file_contains "${FAKE_KUBECTL_LOG}" "get pods --context=prod -n team-b"
}

@test "-n overrides the namespace of the context given with --context" {
	given_pods "my-pod web"
	FAKE_CONTEXT_NAMESPACES="prod:prod-ns" run_kubetail my-pod --context prod -n team-c -d
	assert_file_contains "${FAKE_KUBECTL_LOG}" "get pods --context=prod --namespace team-c"
}

@test "uses the default namespace when the context given with --context does not exist" {
	given_pods "my-pod web"
	FAKE_CONFIG_NAMESPACE=team-a run_kubetail my-pod --context missing -d
	assert_file_contains "${FAKE_KUBECTL_LOG}" "get pods --context=missing -n default"
	refute_output_contains "cannot locate context"
}

@test "-n sets the namespace for all kubectl calls" {
	given_pods "my-pod web"
	FAKE_CONFIG_NAMESPACE=team-a run_kubetail my-pod -n team-c -f false
	assert_file_contains "${FAKE_KUBECTL_LOG}" "get pods --namespace team-c --field-selector=status.phase!=Failed,status.phase!=Succeeded --output=jsonpath={range"
	[[ "$(kubectl_logs_calls)" == *"--namespace team-c"* ]]
}

@test "--namespace overrides KUBETAIL_NAMESPACE" {
	given_pods "my-pod web"
	KUBETAIL_NAMESPACE=team-b run_kubetail my-pod --namespace team-c -d
	assert_file_contains "${FAKE_KUBECTL_LOG}" "get pods --namespace team-c"
	refute_file_contains "${FAKE_KUBECTL_LOG}" "team-b"
}

@test "an empty -n keeps the default namespace" {
	given_pods "my-pod web"
	FAKE_CONFIG_NAMESPACE=team-a run_kubetail my-pod -n "" -d
	assert_finished
	assert_file_contains "${FAKE_KUBECTL_LOG}" "get pods -n team-a"
}

# --- context and cluster -------------------------------------------------------

@test "-t passes the context to every kubectl call that reads pods" {
	given_pods "my-pod web"
	run_kubetail my-pod -t int1-context -f false
	assert_file_contains "${FAKE_KUBECTL_LOG}" "get pods --context=int1-context -n default --field-selector=status.phase!=Failed,status.phase!=Succeeded --output=jsonpath={range"
	[[ "$(kubectl_logs_calls)" == "--context=int1-context logs my-pod web "* ]]
}

@test "--context is not passed when it is not given" {
	given_pods "my-pod web"
	run_kubetail my-pod -f false
	refute_file_contains "${FAKE_KUBECTL_LOG}" "--context"
}

@test "-r passes the cluster to the pod query and the logs calls" {
	given_pods "my-pod web"
	run_kubetail my-pod -r my-cluster -f false
	assert_file_contains "${FAKE_KUBECTL_LOG}" "get pods -n default --cluster my-cluster --field-selector=status.phase!=Failed,status.phase!=Succeeded --output=jsonpath={range"
	[[ "$(kubectl_logs_calls)" == *"--cluster my-cluster" ]]
}

# --- containers ----------------------------------------------------------------

@test "tails every container of a pod" {
	given_pods "my-pod web sidecar"
	run_kubetail my-pod -d
	assert_finished
	assert_line "Will tail 2 logs..."
	assert_line "my-pod web"
	assert_line "my-pod sidecar"
}

@test "includes init containers" {
	# The fake returns containers and init containers in the same list, like the jsonpath query does
	given_pods "my-pod web init-db"
	run_kubetail my-pod -d
	assert_finished
	assert_file_contains "${FAKE_KUBECTL_LOG}" "{range .spec.initContainers[*]}{.name}"
	assert_line "my-pod init-db"
}

@test "reads the containers of a pod by its literal name, not as a regex" {
	# "db.v1 " as a regex would also match the row of "dbav1"
	given_pods "dbav1 other" "db.v1 web"
	run_kubetail '^db[.]v1$' -e regex -d
	assert_finished
	assert_line "Will tail 1 logs..."
	assert_line "db.v1"
	refute_line "db.v1 other"
}

@test "a pod with one container is shown by pod name only" {
	given_pods "my-pod web"
	run_kubetail my-pod -d
	assert_finished
	assert_line "Will tail 1 logs..."
	assert_line "my-pod"
}

@test "-c tails only the given container" {
	given_pods "my-pod web sidecar"
	run_kubetail my-pod -c web -d
	assert_finished
	assert_line "Will tail 1 logs..."
	assert_line "my-pod"
}

@test "-c can be given several times" {
	given_pods "my-pod web sidecar metrics"
	run_kubetail my-pod -c web -c metrics -d
	assert_finished
	assert_line "Will tail 2 logs..."
	assert_line "my-pod web"
	assert_line "my-pod metrics"
	refute_line "my-pod sidecar"
}

@test "pod names that look like the same number are told apart" {
	given_pods "1 web" "01 sidecar"
	run_kubetail '^1$' -e regex -f false
	assert_finished
	[ "$(kubectl_logs_calls)" = "logs 1 web -f=false --previous=false --tail=10 -n default" ]
}

@test "-c applies to every matched pod" {
	given_pods "app-1 web sidecar" "app-2 web sidecar"
	run_kubetail app -c sidecar -f false
	[[ "$(kubectl_logs_calls)" == *"logs app-1 sidecar "* ]]
	[[ "$(kubectl_logs_calls)" == *"logs app-2 sidecar "* ]]
	[ "$(kubectl_logs_calls | wc -l | tr -d ' ')" -eq 2 ]
}

@test "-c tails an ephemeral container, which isn't tailed without -c" {
	given_pods "app-1 web +debugger"
	run_kubetail app -d
	assert_finished
	assert_line "Will tail 1 logs..."
	run_kubetail app -c debugger -f false
	assert_finished
	[ "$(kubectl_logs_calls)" = "logs app-1 debugger -f=false --previous=false --tail=10 -n default" ]
}

@test "-c leaves out the pods that don't have the container" {
	given_pods "app-1 web sidecar" "app-2 web"
	run_kubetail app -c sidecar -f false
	assert_finished
	[ "$(kubectl_logs_calls)" = "logs app-1 sidecar -f=false --previous=false --tail=10 -n default" ]
}

@test "-c with a container that no matching pod has exits with 1" {
	given_pods "app-1 web" "app-2 web"
	run_kubetail app -c sidecar -c metrics -d
	[ "$status" -eq 1 ]
	assert_output_contains "No container matching sidecar, metrics exists in the pods that match app"
	[ -z "$(kubectl_logs_calls)" ]
}

@test "--container sets the container" {
	given_pods "my-pod web sidecar"
	run_kubetail my-pod --container sidecar -f false
	[[ "$(kubectl_logs_calls)" == *"logs my-pod sidecar "* ]]
}

@test "counts every pod and container that will be tailed" {
	given_pods "app-1 web sidecar" "app-2 web" "app-3 web sidecar init"
	run_kubetail app -d
	assert_finished
	assert_line "Will tail 6 logs..."
}

@test "dry run does not read any logs" {
	given_pods "my-pod web"
	run_kubetail my-pod -d
	assert_finished
	[ -z "$(kubectl_logs_calls)" ]
	refute_output_contains "log from"
}

@test "--dry-run is the same as -d" {
	given_pods "my-pod web"
	run_kubetail my-pod --dry-run
	assert_finished
	assert_line "Will tail 1 logs..."
	[ -z "$(kubectl_logs_calls)" ]
}
