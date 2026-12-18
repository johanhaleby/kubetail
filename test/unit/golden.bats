#!/usr/bin/env bats
# The exact output of kubetail, byte for byte, for each color mode, with and without --jq and
# --line-buffered false. The expected output is in test/unit/golden/<name>.txt. The lines from
# different pods can come in any order, so the log lines are compared sorted, after the preview.
# Each line is compared byte for byte. Blank lines at the end are not, since bats run drops them.
#
# To write the files again after a change that is meant to change the output:
#   UPDATE_GOLDEN=1 bats test/unit/golden.bats

load ../helpers/common

GOLDEN_DIR="${BATS_TEST_DIRNAME}/golden"

setup() {
	common_setup
	given_pods "app-1 web" "app-2 web"
	given_logs app-1 web '{"msg":"INFO started"}' 'WARN disk almost full' '  indented \back slash' 'error: $HOME `date`'
	given_logs app-2 web '{"msg":"ERROR failed","code":2}' 'SUCCESS done' 'plain line'
}

# Prints the output with the preview first, as is, and the log lines after it sorted. With -b false
# on macOS, script echoes the end of its empty stdin as ^D and two backspaces before the first log
# line. That comes from the terminal, not from kubetail, and the logs in these tests hold neither
# character, so both are removed.
normalized_output() {
	local cleaned
	cleaned=$(printf '%s\n' "$output" | LC_ALL=C tr -d '\004\010')
	local preview_lines
	preview_lines=$(( ${#lines[@]} > 0 ? $(printf '%s\n' "$cleaned" | grep -n 'Will tail' | cut -d: -f1) : 0 ))
	local count
	count=$(printf '%s\n' "$cleaned" | sed -n "${preview_lines}p" | grep -oE '[0-9]+' | head -1)
	local header_end=$(( preview_lines + count ))
	printf '%s\n' "$cleaned" | head -n "${header_end}"
	printf '%s\n' "$cleaned" | tail -n +"$(( header_end + 1 ))" | LC_ALL=C sort
}

# Runs kubetail with the given arguments and compares its output with golden/<name>.txt
assert_golden() {
	local name="$1"
	shift
	run_kubetail "$@"
	assert_finished
	if [ -n "${UPDATE_GOLDEN}" ]; then
		normalized_output > "${GOLDEN_DIR}/${name}.txt"
	fi
	diff <(normalized_output) "${GOLDEN_DIR}/${name}.txt"
}

@test "golden: -k false" { assert_golden k-false app -f false -k false; }
@test "golden: -k pod" { assert_golden k-pod app -f false -k pod; }
@test "golden: -k line" { assert_golden k-line app -f false -k line; }
@test "golden: -k loglevel" { assert_golden k-loglevel app -f false -k loglevel; }
@test "golden: -k false -j" { assert_golden k-false-jq app -f false -k false -j .msg; }
@test "golden: -k pod -j" { assert_golden k-pod-jq app -f false -k pod -j .msg; }
@test "golden: -k line -j" { assert_golden k-line-jq app -f false -k line -j .msg; }
@test "golden: -k loglevel -j" { assert_golden k-loglevel-jq app -f false -k loglevel -j .msg; }
@test "golden: -k false -b false" { assert_golden k-false-b app -f false -k false -b false; }
@test "golden: -k pod -b false" { assert_golden k-pod-b app -f false -k pod -b false; }
@test "golden: -k line -b false" { assert_golden k-line-b app -f false -k line -b false; }
@test "golden: -k loglevel -b false" { assert_golden k-loglevel-b app -f false -k loglevel -b false; }
@test "golden: -k line -j -b false" { assert_golden k-line-jq-b app -f false -k line -j .msg -b false; }
@test "golden: -k loglevel -j -b false" { assert_golden k-loglevel-jq-b app -f false -k loglevel -j .msg -b false; }
@test "golden: one pod -k line" { assert_golden one-pod app-1 -f false -k line; }
@test "golden: one pod -k line -b false" { assert_golden one-pod-b app-1 -f false -k line -b false; }
@test "golden: -P false -k line" { assert_golden no-prefix app -f false -k line -P false; }
@test "golden: -i true -k pod" { assert_golden color-index app -f false -k pod -i true; }
@test "golden: --timestamps -j -k pod" { assert_golden timestamps-jq app -f false -k pod -j .msg --timestamps; }

@test "-b false with no matching pod exits with 1" {
	run_kubetail nothing-matches -b false -f false
	[ "$status" -eq 1 ]
	assert_output_contains "No pod exists that matches nothing-matches"
}

@test "-b false prints no colors when the output is not a terminal" {
	unset KUBETAIL_COLORED_OUTPUT
	run_kubetail app -f false -b false
	assert_finished
	assert_output_contains "[app-2] plain line"
	[[ "$output" != *$'\e['* ]]
}
