#!/usr/bin/env bats
# Shell completion scripts and the zsh plugin.

load ../helpers/common

setup() {
	common_setup
	# The completion scripts call "kubectl" directly
	mkdir -p "${BATS_TEST_TMPDIR}/bin"
	ln -s "${HELPERS}/kubectl" "${BATS_TEST_TMPDIR}/bin/kubectl"
	export PATH="${BATS_TEST_TMPDIR}/bin:${PATH}"
	export FAKE_CONTEXTS=$'dev-context\nprod-context'
	export FAKE_NAMESPACES="default kube-system team-a"
	given_pods "app1-aaa web" "app1-bbb web" "app2-ccc web"
}

# Runs the bash completion for the given words, the last word being the one
# to complete, and prints the completions one per line.
complete_bash() {
	bash -c '
		source "$1/completion/kubetail.bash"
		shift
		COMP_WORDS=("$@")
		COMP_CWORD=$(( ${#COMP_WORDS[@]} - 1 ))
		_kubetail
		printf "%s\n" "${COMPREPLY[@]}"
	' _ "${REPO_ROOT}" "$@"
}

@test "bash: registers completion for kubetail and kt" {
	run bash -c 'source "$1/completion/kubetail.bash"; complete -p kubetail; complete -p kt' _ "${REPO_ROOT}"
	[ "$status" -eq 0 ]
	assert_line "complete -F _kubetail kubetail"
	assert_line "complete -F _kubetail kt"
}

@test "bash: completes pod names" {
	run complete_bash kubetail app1
	[ "$status" -eq 0 ]
	[ "$output" = "$(printf 'app1-aaa\napp1-bbb')" ]
}

@test "bash: completes all pod names for an empty word" {
	run complete_bash kubetail ""
	[ "${#lines[@]}" -eq 3 ]
}

@test "bash: looks for pods in all namespaces by default" {
	run complete_bash kubetail app
	assert_file_contains "${FAKE_KUBECTL_LOG}" "get pods --all-namespaces"
}

@test "bash: looks for pods in the namespace given with -n" {
	run complete_bash kubetail -n team-a app
	assert_file_contains "${FAKE_KUBECTL_LOG}" "get pods --namespace team-a"
}

@test "bash: looks for pods in the namespace given with --namespace" {
	run complete_bash kubetail --namespace team-a app
	assert_file_contains "${FAKE_KUBECTL_LOG}" "get pods --namespace team-a"
}

@test "bash: looks for pods in KUBETAIL_NAMESPACE" {
	KUBETAIL_NAMESPACE=team-b run complete_bash kubetail app
	assert_file_contains "${FAKE_KUBECTL_LOG}" "get pods --namespace team-b"
}

@test "bash: looks for pods in the context given with -t" {
	run complete_bash kubetail -t prod-context app
	assert_file_contains "${FAKE_KUBECTL_LOG}" "--context=prod-context get pods"
}

@test "bash: completes contexts after -t" {
	run complete_bash kubetail -t pro
	[ "$output" = "prod-context" ]
}

@test "bash: completes contexts after --context" {
	run complete_bash kubetail --context ""
	[ "$output" = "$(printf 'dev-context\nprod-context')" ]
}

@test "bash: completes namespaces after -n" {
	run complete_bash kubetail -n te
	[ "$output" = "team-a" ]
}

@test "bash: completes namespaces in the context given with -t" {
	run complete_bash kubetail -t dev-context --namespace ""
	[ "${#lines[@]}" -eq 3 ]
	assert_file_contains "${FAKE_KUBECTL_LOG}" "--context=dev-context get namespaces"
}

@test "zsh: completion script has valid syntax" {
	command -v zsh > /dev/null || skip "zsh is not installed"
	run zsh -n "${REPO_ROOT}/completion/kubetail.zsh"
	[ "$status" -eq 0 ]
}

@test "zsh: plugin adds the kubetail directory to PATH and the completion directory to fpath" {
	command -v zsh > /dev/null || skip "zsh is not installed"
	run zsh -f -c 'source "$1/kubetail.plugin.zsh"; print -l -- "PATH=$PATH" "FPATH=${fpath[1]}"' _ "${REPO_ROOT}"
	[ "$status" -eq 0 ]
	assert_output_contains ":${REPO_ROOT}"
	assert_line "FPATH=${REPO_ROOT}/completion"
}

@test "zsh: kubetail can be run after loading the plugin" {
	command -v zsh > /dev/null || skip "zsh is not installed"
	run zsh -f -c 'source "$1/kubetail.plugin.zsh"; kubetail --version' _ "${REPO_ROOT}"
	[ "$status" -eq 0 ]
	[[ "$output" =~ ^[0-9]+\.[0-9]+\.[0-9]+ ]]
}

@test "fish: completes pod names" {
	command -v fish > /dev/null || skip "fish is not installed"
	run fish --no-config -c "source '${REPO_ROOT}/completion/kubetail.fish'; complete -C 'kubetail app1'"
	[ "$status" -eq 0 ]
	assert_line "app1-aaa"
	assert_line "app1-bbb"
	refute_line "app2-ccc"
}
