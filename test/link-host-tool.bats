#!/usr/bin/env bats
# Tests for link_host_tool in test_helper.bash, which gives a test's
# fakes-only PATH a host tool.
#
# firejail is not on every host, so a stand-in models how a firecfg shim finds
# its program: by its own name on PATH, skipping links to firejail itself. The
# made-up tool name keeps the host's own shims out of the tests.

load test_helper

bats_require_minimum_version 1.5.0

setup() {
    SHIM_DIR="${BATS_TEST_TMPDIR}/shims"
    PROGRAM_DIR="${BATS_TEST_TMPDIR}/programs"
    FAKE_BIN="${BATS_TEST_TMPDIR}/bin"
    mkdir -p "${SHIM_DIR}" "${FAKE_BIN}"

    # shellcheck disable=SC2016 # expanded by the stand-in when it runs, not here
    write_tool "${PROGRAM_DIR}" firejail '_name="${0##*/}"
IFS=:
for _dir in $PATH; do
    if [ -x "$_dir/$_name" ] && ! [ "$_dir/$_name" -ef "$0" ]; then
        unset IFS
        echo "sandboxed"
        exec "$_dir/$_name" "$@"
    fi
done
echo "Error: cannot find the program in the path" >&2
exit 1'
    write_tool "${PROGRAM_DIR}" host-only-tool
    write_tool "${FAKE_BIN}" fake-tool
    export PATH="${SHIM_DIR}:${PROGRAM_DIR}:${PATH}"
}

# write_program
# Writes the real linked-tool, which prints its arguments and which commands it
# can find on its PATH, then exits 3.
write_program() {
    # shellcheck disable=SC2016 # expanded by the program when it runs, not here
    write_tool "${PROGRAM_DIR}" linked-tool 'printf "[%s]\n" "$@"
# Sort order: alphabetical, ascending, case-insensitive
for _command in fake-tool host-only-tool; do
    if command -v "$_command" > /dev/null; then echo "$_command found"; else echo "$_command hidden"; fi
done
exit 3'
}

@test "link_host_tool runs a firejail-shimmed tool through its shim without exposing other host tools" {
    write_program
    ln -s "${PROGRAM_DIR}/firejail" "${SHIM_DIR}/linked-tool"

    link_host_tool linked-tool "${FAKE_BIN}"
    PATH="${FAKE_BIN}" run linked-tool "two words" last

    [ "${status}" -eq 3 ] || fail_with_run_output "${status}" "${output}" 3
    [ "${output}" = "sandboxed
[two words]
[last]
fake-tool found
host-only-tool hidden" ] || fail_with_run_output "${status}" "${output}" "3 with the program run by the shim"
}

@test "link_host_tool links a tool that is not a firejail shim directly" {
    write_program

    link_host_tool linked-tool "${FAKE_BIN}"

    [ "$(readlink "${FAKE_BIN}/linked-tool")" = "${PROGRAM_DIR}/linked-tool" ] \
        || fail_test "not a link to the host tool: $(ls -l "${FAKE_BIN}/linked-tool")"
}

@test "link_host_tool fails naming a firejail shim whose program is not installed" {
    ln -s "${PROGRAM_DIR}/firejail" "${SHIM_DIR}/linked-tool"

    run link_host_tool linked-tool "${FAKE_BIN}"

    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [ "${output}" = "link_host_tool: host tool 'linked-tool' is a firejail shim with no real program on PATH" ] \
        || fail_with_run_output "${status}" "${output}" "1 naming the tool"
    [ ! -e "${FAKE_BIN}/linked-tool" ] || fail_test "a wrapper was written for a missing program"
}
