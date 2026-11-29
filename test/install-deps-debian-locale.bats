#!/usr/bin/env bats
# Acceptance tests for the locale step of install-deps-debian.
#
# Never installs anything: the script runs with fakes first on PATH, so sudo
# never elevates and keeps the caller's umask as the real one does, locale
# reports no installed locales, locale-gen only records the umask it runs
# under, and apt-get fails, so the script stops straight after the locale step.

load test_helper

bats_require_minimum_version 1.5.0

setup() {
    FAKE_BIN="${BATS_TEST_TMPDIR}/bin"
    export UMASK_LOG="${BATS_TEST_TMPDIR}/umask.log"
    : > "${UMASK_LOG}"

    write_fake_sudo "${FAKE_BIN}"
    write_tool "${FAKE_BIN}" locale
    write_tool "${FAKE_BIN}" apt-get "exit 1"
    # shellcheck disable=SC2016 # expanded by the fake, not here
    write_tool "${FAKE_BIN}" locale-gen 'umask >> "$UMASK_LOG"'
}

@test "install-deps-debian generates each missing locale under umask 022 even when the caller's umask is 027" {
    run bash -c "umask 027; PATH='${FAKE_BIN}:/usr/bin:/bin' '${REPO_DIR}/install-deps-debian'"

    [ "${status}" -ne 0 ] || fail_with_run_output "${status}" "${output}" "non-zero"
    [ "$(wc -l < "${UMASK_LOG}")" -eq 2 ] || fail_test "expected 2 locale-gen calls: $(cat "${UMASK_LOG}")"
    [ "$(sort -u "${UMASK_LOG}")" = "0022" ] || fail_test "unexpected locale-gen umask: $(cat "${UMASK_LOG}")"
}
