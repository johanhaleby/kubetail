#!/usr/bin/env bats
# Command line handling: help, version, invalid input and kubectl detection.

load ../helpers/common

@test "prints usage and fails when called without arguments" {
	run_kubetail
	[ "$status" -eq 1 ]
	assert_output_contains "tail multiple Kubernetes pod logs at the same time"
	assert_output_contains "examples:"
}

@test "prints usage when called without arguments and kubectl is not installed" {
	KUBECTL_BIN=no-such-kubectl run_kubetail
	[ "$status" -eq 1 ]
	assert_output_contains "examples:"
	refute_output_contains "kubectl is not installed"
}

@test "-h prints usage and succeeds" {
	run_kubetail -h
	assert_success
	assert_output_contains "kubetail <search term> [-h]"
	assert_output_contains "--show-color-index"
}

@test "--help prints usage and succeeds" {
	run_kubetail --help
	assert_success
	assert_output_contains "kubetail <search term> [-h]"
}

@test "usage shows defaults that come from environment variables" {
	KUBETAIL_SINCE=5m KUBETAIL_TAIL=20 KUBETAIL_FOLLOW=false run_kubetail --help
	assert_success
	assert_output_contains "Defaults to 5m."
	assert_output_contains "Defaults to 20, showing all log lines."
	assert_output_contains "(true|false) Defaults to false."
}

@test "usage shows the namespace from the kubectl config as default" {
	FAKE_CONFIG_NAMESPACE=from-config run_kubetail --help
	assert_success
	assert_output_contains 'Defaults to "from-config".'
}

@test "-v prints the version" {
	run_kubetail -v
	assert_success
	[[ "$output" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-SNAPSHOT)?$ ]]
}

@test "--version prints the same version as -v" {
	run_kubetail -v
	local short="$output"
	run_kubetail --version
	assert_success
	[ "$output" = "$short" ]
}

@test "version printed matches the version variable in the script" {
	local expected
	expected=$(sed -n 's/^version="\(.*\)"$/\1/p' "${KUBETAIL}")
	run_kubetail --version
	[ "$output" = "$expected" ]
}

@test "rejects an unknown option" {
	run_kubetail my-pod --does-not-exist
	[ "$status" -eq 1 ]
	assert_output_contains "Invalid option '--does-not-exist'. Use --help to see the valid options"
}

@test "rejects an unknown short option" {
	run_kubetail my-pod -X
	[ "$status" -eq 1 ]
	assert_output_contains "Invalid option '-X'"
}

@test "rejects an invalid colored output value" {
	given_pods "my-pod app"
	run_kubetail my-pod -k rainbow
	[ "$status" -eq 1 ]
	assert_output_contains "Invalid colored output option: rainbow. Valid options are: pod, line, loglevel, false"
}

@test "rejects an invalid colored output value from KUBETAIL_COLORED_OUTPUT" {
	given_pods "my-pod app"
	KUBETAIL_COLORED_OUTPUT=rainbow run_kubetail my-pod
	[ "$status" -eq 1 ]
	assert_output_contains "Invalid colored output option: rainbow"
}

@test "accepts the search term between options" {
	given_pods "app-1 web" "other-1 web"
	run_kubetail -k false app -d
	assert_finished
	assert_line "Will tail 1 logs..."
	assert_line "app-1"
}

@test "a true|false option given on its own is followed by the search term" {
	given_pods "app-1 web" "other-1 web"
	KUBETAIL_COLORED_OUTPUT=false run_kubetail -p app -d
	assert_finished
	assert_line "Will tail 1 logs..."
	assert_line "app-1"
}

@test "every true|false option given on its own is followed by the search term" {
	given_pods "app-1 web" "other-1 web"
	for option in -P -b --timestamps; do
		KUBETAIL_COLORED_OUTPUT=false run_kubetail "$option" app -d
		assert_finished
		assert_line "Will tail 1 logs..."
		assert_line "app-1"
	done
}

@test "-e followed by a word other than regex or substring leaves it as the search term" {
	given_pods "app-1 web" "other-1 web"
	KUBETAIL_COLORED_OUTPUT=false run_kubetail -e app -d
	assert_finished
	assert_line "Will tail 1 logs..."
	assert_line "app-1"
}

@test "-b followed by a word other than true or false is an error" {
	run_kubetail my-pod -b yes
	[ "$status" -eq 1 ]
	assert_output_contains "Unexpected argument 'yes'"
}

@test "rejects a second search term" {
	given_pods "app-1 web" "other-1 web"
	run_kubetail app other -d
	[ "$status" -eq 1 ]
	assert_output_contains "Unexpected argument 'other'. Use --help to see the valid options"
}

@test "an option value may start with a dash" {
	given_pods "my-pod web"
	run_kubetail my-pod -s -5m -f false
	assert_finished
	[[ "$(kubectl_logs_calls)" == *" --since=-5m "* ]]
}

@test "-l ignores a search term given after it" {
	given_pods "app-1 web"
	KUBETAIL_COLORED_OUTPUT=false FAKE_SELECTOR_PODS="app-1" run_kubetail -l app=web other -d
	assert_finished
	assert_line "app-1"
}

@test "stops parsing options after --" {
	given_pods "my-pod app"
	run_kubetail my-pod -d -- --not-an-option
	assert_finished
	assert_output_contains "Will tail 1 logs..."
}

# --- kubectl detection -----------------------------------------------------

# Creates a directory with only the tools kubetail needs, optionally with the
# fake kubectl under the given names, and prints its path.
isolated_path() {
	local dir="${BATS_TEST_TMPDIR}/isolated-bin"
	mkdir -p "$dir"
	local tool
	for tool in bash env basename tput xargs grep cut tail jq script uname cat tr printf sed sleep echo awk ps; do
		if type -P "$tool" > /dev/null; then
			ln -sf "$(type -P "$tool")" "$dir/$tool"
		fi
	done
	local name
	for name in "$@"; do
		ln -sf "${HELPERS}/kubectl" "$dir/$name"
	done
	echo "$dir"
}

@test "fails when kubectl cannot be found" {
	unset KUBECTL_BIN
	local dir
	dir=$(isolated_path)
	run "${HELPERS}/run-isolated" 10 /usr/bin/env PATH="$dir" "${KUBETAIL}" my-pod
	[ "$status" -eq 1 ]
	assert_output_contains "kubectl is not installed"
}

@test "fails when KUBECTL_BIN names a command that does not exist" {
	KUBECTL_BIN=no-such-kubectl run_kubetail my-pod
	[ "$status" -eq 1 ]
	assert_output_contains "kubectl is not installed"
}

@test "finds kubectl on the PATH when KUBECTL_BIN is not set" {
	unset KUBECTL_BIN
	given_pods "my-pod app"
	local dir
	dir=$(isolated_path kubectl)
	run "${HELPERS}/run-isolated" 10 /usr/bin/env PATH="$dir" "${KUBETAIL}" my-pod -d
	assert_finished
	assert_output_contains "Will tail 1 logs..."
}

@test "falls back to kubectl.exe when kubectl is not on the PATH" {
	unset KUBECTL_BIN
	given_pods "my-pod app"
	local dir
	dir=$(isolated_path kubectl.exe)
	run "${HELPERS}/run-isolated" 10 /usr/bin/env PATH="$dir" "${KUBETAIL}" my-pod -d
	assert_finished
	assert_output_contains "Will tail 1 logs..."
}

@test "falls back to microk8s.kubectl when only microk8s is installed" {
	unset KUBECTL_BIN
	given_pods "my-pod app"
	local dir
	dir=$(isolated_path microk8s microk8s.kubectl)
	run "${HELPERS}/run-isolated" 10 /usr/bin/env PATH="$dir" "${KUBETAIL}" my-pod -d
	assert_finished
	assert_output_contains "Will tail 1 logs..."
}

@test "fails when KUBECTL_BIN is a file that is not executable" {
	local file="${BATS_TEST_TMPDIR}/not-executable"
	touch "$file"
	KUBECTL_BIN="$file" run_kubetail my-pod
	[ "$status" -eq 1 ]
	assert_output_contains "kubectl is not installed"
}

@test "skips a kubectl on the PATH that is not executable" {
	unset KUBECTL_BIN
	given_pods "my-pod app"
	local dir
	dir=$(isolated_path kubectl.exe)
	touch "$dir/kubectl"
	run "${HELPERS}/run-isolated" 10 /usr/bin/env PATH="$dir" "${KUBETAIL}" my-pod -d
	assert_finished
	assert_output_contains "Will tail 1 logs..."
}

@test "fails when the only kubectl on the PATH is not executable" {
	unset KUBECTL_BIN
	local dir
	dir=$(isolated_path)
	touch "$dir/kubectl"
	run "${HELPERS}/run-isolated" 10 /usr/bin/env PATH="$dir" "${KUBETAIL}" my-pod
	[ "$status" -eq 1 ]
	assert_output_contains "kubectl is not installed"
}

@test "--help says where the default namespace comes from when kubectl is not installed" {
	KUBECTL_BIN=no-such-kubectl run_kubetail --help
	assert_success
	assert_output_contains "Defaults to the namespace of the kubectl context."
}

@test "still exits when ps is not installed" {
	unset KUBECTL_BIN
	given_pods "my-pod app"
	local dir
	dir=$(isolated_path kubectl)
	rm "$dir/ps"
	run "${HELPERS}/run-isolated" 10 /usr/bin/env PATH="$dir" "${KUBETAIL}" my-pod -f false
	# Without ps, kubetail stops its whole process group as before #108, which can also stop kubetail itself
	[ "$status" -eq 0 ] || [ "$status" -eq 143 ]
	assert_output_contains "log from my-pod/app"
}

@test "uses the kubectl given in KUBECTL_BIN" {
	given_pods "my-pod app"
	local custom="${BATS_TEST_TMPDIR}/my-kubectl"
	ln -s "${HELPERS}/kubectl" "$custom"
	KUBECTL_BIN="$custom" run_kubetail my-pod -d
	assert_finished
	assert_output_contains "Will tail 1 logs..."
}
