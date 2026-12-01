#!/usr/bin/env bats
# The hook runs tsqllint on staged SQL files through the dotnet tool runner,
# without setting DOTNET_ROLL_FORWARD: a dotnet tool that needs to run on a
# newer .NET runtime is installed with --allow-roll-forward instead.
#
# tsqllint is replaced by a stub on PATH that records its arguments and the
# DOTNET_ROLL_FORWARD it sees. DOTNET_TOOL_RUN_TSQLLINT=global tells
# lib/dotnet-tool.sh that tsqllint is a global tool on PATH, so the hook runs
# the stub. The real dotnet must still be on PATH for the hook to run its SQL
# .NET step, and sqlfluff is replaced by a stub that changes nothing.

load test_helper

setup() {
    PATH="${TEST_PATH}" command -v dotnet > /dev/null 2>&1 \
        || skip "dotnet is not at /usr/share/dotnet/dotnet, so the hook's tsqllint step cannot run"
    unset DOTNET_ROLL_FORWARD
    STUB_DIR="${BATS_TEST_TMPDIR}/stub"
    TSQLLINT_CALLS="${BATS_TEST_TMPDIR}/tsqllint-calls"
    write_tool "${STUB_DIR}" sqlfluff
}

# make_tsqllint_stub <exit status>
# Writes the tsqllint stub, which records "<args> DOTNET_ROLL_FORWARD=<value>"
# (<value> is "unset" when the variable is not set) and exits <exit status>.
make_tsqllint_stub() {
    write_tool "${STUB_DIR}" tsqllint \
        "printf '%s DOTNET_ROLL_FORWARD=%s\\n' \"\$*\" \"\${DOTNET_ROLL_FORWARD-unset}\" >> '${TSQLLINT_CALLS}'
exit $1"
}

# make_staged_sql_repo <branch>
# Creates a repo with an empty pre-commit config committed and query.sql
# staged, and prints its path.
make_staged_sql_repo() {
    local _t
    _t="$(make_repo "$1")"
    printf 'repos: []\n' > "${_t}/.pre-commit-config.yaml"
    commit_without_hooks "${_t}" .pre-commit-config.yaml > /dev/null
    printf 'SELECT 1;\n' > "${_t}/query.sql"
    git -C "${_t}" add -- query.sql
    printf '%s' "${_t}"
}

# run_hook_with_tsqllint_stub <repo>
run_hook_with_tsqllint_stub() {
    run_in_hook_env "$1" "${STUB_DIR}:${TEST_PATH}" DOTNET_TOOL_RUN_TSQLLINT=global \
        XDG_CACHE_HOME="${BATS_TEST_TMPDIR}/xdg-cache" sh "${HOOK}"
}

@test "hook runs tsqllint on staged SQL without setting DOTNET_ROLL_FORWARD" {
    local T
    T="$(make_staged_sql_repo feature/tsqllint-no-roll-forward)"
    make_tsqllint_stub 0

    run_hook_with_tsqllint_stub "${T}"

    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
    [ "$(cat "${TSQLLINT_CALLS}" 2> /dev/null)" = ". DOTNET_ROLL_FORWARD=unset" ] \
        || fail_test "unexpected tsqllint calls: $(cat "${TSQLLINT_CALLS}" 2> /dev/null)"
}

@test "hook fails when tsqllint reports problems" {
    local T
    T="$(make_staged_sql_repo feature/tsqllint-fails)"
    make_tsqllint_stub 1

    run_hook_with_tsqllint_stub "${T}"

    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"dotnet tsqllint"* ]] || fail_with_run_output "${status}" "${output}" 1
    [ -s "${TSQLLINT_CALLS}" ] || fail_test "tsqllint did not run"
}

@test "no hook, script or install helper sets DOTNET_ROLL_FORWARD" {
    run grep -rn DOTNET_ROLL_FORWARD "${REPO_DIR}/src" "${REPO_DIR}/lib" "${REPO_DIR}/install" \
        "${REPO_DIR}/install-deps-arch" "${REPO_DIR}/install-deps-debian" "${REPO_DIR}/check-setup"

    [ "${status}" -eq 1 ] || fail_test "DOTNET_ROLL_FORWARD found: ${output}"
}
