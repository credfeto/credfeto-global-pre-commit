#!/usr/bin/env bats
# Acceptance tests for die in lib/common.sh: it must write its message to
# stderr only, leaving stdout empty, and exit 1.
#
# die runs in its own bash -c, so its exit never ends the test itself; under
# bats stderr is not a terminal, so the message is printed without colour.

load test_helper

bats_require_minimum_version 1.5.0

@test "die writes its message to stderr only and exits 1" {
    # shellcheck disable=SC2016 # $1 is expanded by the inner bash, not here
    run --separate-stderr bash -c '. "$1/lib/common.sh"; die "something broke"' _ "${REPO_DIR}"

    [ "${status}" -eq 1 ]
    [ -z "${output}" ]
    [[ "${stderr}" == *"✗ something broke"* ]]
}
