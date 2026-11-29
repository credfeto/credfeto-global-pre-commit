#!/usr/bin/env bats
# Tests for src/scripts/run-shellcheck, the wrapper that runs shellcheck one
# file per process under a memory and a time cap (#322). A stub shellcheck on
# PATH stands in for the real one: it logs each call and simulates findings,
# running out of memory, hanging or being killed from markers in its input.

load test_helper

RUN_SHELLCHECK="${REPO_DIR}/src/scripts/run-shellcheck"
RUN_SHELLCHECK_LIBRARIES="${REPO_DIR}/src/scripts/run-shellcheck-libraries"

setup() {
    STUB_DIR="${BATS_TEST_TMPDIR}/bin"
    STUB_LOG="${BATS_TEST_TMPDIR}/shellcheck.log"
    export STUB_LOG
    mkdir -p "${STUB_DIR}"
    # Logs "<ulimit -v> | <argv>" per call, then acts on the marker in the
    # last argument's file (or stdin when that argument is -).
    cat > "${STUB_DIR}/shellcheck" << 'STUB'
#!/bin/sh
printf '%s |' "$(ulimit -v)" >> "$STUB_LOG"
for _a do printf ' %s' "$_a" >> "$STUB_LOG"; done
printf '\n' >> "$STUB_LOG"
for _last do :; done
if [ "$_last" = "-" ]; then
    _content=$(cat)
else
    _content=$(cat -- "$_last")
fi
case "$_content" in
    *SIMULATE_OOM*)
        echo "shellcheck: out of memory" >&2
        exit 251
        ;;
    *SIMULATE_HANG*) exec sleep 30 ;;
    *SIMULATE_KILLED*) kill -9 $$ ;;
    *SIMULATE_FINDING*)
        echo "In $_last line 1: SC2086 (info): Double quote to prevent globbing"
        exit 1
        ;;
esac
exit 0
STUB
    chmod +x "${STUB_DIR}/shellcheck"
    WORK="${BATS_TEST_TMPDIR}/work"
    mkdir -p "${WORK}"
    cd "${WORK}" || return 1
}

# Runs <command...> with the stub shellcheck first on PATH.
run_with_stub() {
    run env PATH="${STUB_DIR}:${PATH}" "$@"
}

@test "run-shellcheck runs each file in its own shellcheck process with the options before --" {
    printf '#!/bin/sh\necho a\n' > a.sh
    printf '#!/bin/sh\necho b\n' > b.sh
    run_with_stub "${RUN_SHELLCHECK}" -x --source-path=SCRIPTDIR -- a.sh b.sh
    [ "${status}" -eq 0 ]
    [ "$(wc -l < "${STUB_LOG}")" -eq 2 ]
    grep -Fx '2097152 | -x --source-path=SCRIPTDIR -- a.sh' "${STUB_LOG}"
    grep -Fx '2097152 | -x --source-path=SCRIPTDIR -- b.sh' "${STUB_LOG}"
}

@test "run-shellcheck treats leading dash arguments as options when there is no --" {
    printf '#!/bin/sh\necho a\n' > a.sh
    run_with_stub "${RUN_SHELLCHECK}" --shell=sh --severity=warning a.sh
    [ "${status}" -eq 0 ]
    grep -Fx '2097152 | --shell=sh --severity=warning -- a.sh' "${STUB_LOG}"
}

@test "run-shellcheck exits 0 without running shellcheck when given no files" {
    run_with_stub "${RUN_SHELLCHECK}" -x --
    [ "${status}" -eq 0 ]
    [ ! -e "${STUB_LOG}" ]
}

@test "run-shellcheck reports lint findings as exit 1 without a cap message" {
    printf 'SIMULATE_FINDING\n' > bad.sh
    printf '#!/bin/sh\n' > good.sh
    run_with_stub "${RUN_SHELLCHECK}" -- bad.sh good.sh
    [ "${status}" -eq 1 ]
    [[ "${output}" == *"SC2086"* ]]
    [[ "${output}" != *"cap"* ]]
    [ "$(wc -l < "${STUB_LOG}")" -eq 2 ]
}

@test "run-shellcheck fails with a memory-cap message naming the file when shellcheck runs out of memory" {
    printf 'SIMULATE_OOM\n' > huge.bats
    printf '#!/bin/sh\n' > good.sh
    run_with_stub "${RUN_SHELLCHECK}" -- huge.bats good.sh
    [ "${status}" -eq 2 ]
    [[ "${output}" == *"huge.bats: shellcheck exceeded the memory cap of 2147483648 bytes (SHELLCHECK_MEMORY_LIMIT_BYTES)"* ]]
    [[ "${output}" == *"not checked, shellcheck hit a cap or failed to run: huge.bats"* ]]
    # The other file is still checked in its own process.
    grep -F -- '-- good.sh' "${STUB_LOG}"
}

@test "a memory-cap hit outranks lint findings in another file" {
    printf 'SIMULATE_FINDING\n' > bad.sh
    printf 'SIMULATE_OOM\n' > huge.sh
    run_with_stub "${RUN_SHELLCHECK}" -- huge.sh bad.sh
    [ "${status}" -eq 2 ]
    [[ "${output}" == *"huge.sh: shellcheck exceeded the memory cap"* ]]
    [[ "${output}" == *"SC2086"* ]]
}

@test "run-shellcheck stops a hanging shellcheck at the time cap and names the file" {
    printf 'SIMULATE_HANG\n' > slow.sh
    SECONDS=0
    run_with_stub env SHELLCHECK_TIMEOUT_SECONDS=1 "${RUN_SHELLCHECK}" -- slow.sh
    [ "${status}" -eq 2 ]
    [[ "${output}" == *"slow.sh: shellcheck exceeded the time cap of 1s (SHELLCHECK_TIMEOUT_SECONDS)"* ]]
    [ "${SECONDS}" -lt 20 ]
}

@test "run-shellcheck reports a killed shellcheck (exit 137) as not checked" {
    printf 'SIMULATE_KILLED\n' > killed.sh
    run_with_stub "${RUN_SHELLCHECK}" -- killed.sh
    [ "${status}" -eq 2 ]
    [[ "${output}" == *"killed.sh: shellcheck was killed (exit 137)"* ]]
}

@test "SHELLCHECK_MEMORY_LIMIT_BYTES overrides the memory cap" {
    printf '#!/bin/sh\n' > a.sh
    run_with_stub env SHELLCHECK_MEMORY_LIMIT_BYTES=1073741824 "${RUN_SHELLCHECK}" -- a.sh
    [ "${status}" -eq 0 ]
    grep -Fx '1048576 | -- a.sh' "${STUB_LOG}"
}

@test "run-shellcheck falls back to ulimit -v when prlimit is not used" {
    printf '#!/bin/sh\n' > a.sh
    run_with_stub env RUN_SHELLCHECK_NO_PRLIMIT_TEST_OVERRIDE=1 \
        SHELLCHECK_MEMORY_LIMIT_BYTES=1073741824 "${RUN_SHELLCHECK}" -- a.sh
    [ "${status}" -eq 0 ]
    grep -Fx '1048576 | -- a.sh' "${STUB_LOG}"
}

@test "the ulimit -v fallback still reports a memory-cap hit" {
    printf 'SIMULATE_OOM\n' > huge.sh
    run_with_stub env RUN_SHELLCHECK_NO_PRLIMIT_TEST_OVERRIDE=1 "${RUN_SHELLCHECK}" -- huge.sh
    [ "${status}" -eq 2 ]
    [[ "${output}" == *"huge.sh: shellcheck exceeded the memory cap"* ]]
}

@test "a cap of 0 disables the memory cap" {
    printf '#!/bin/sh\n' > a.sh
    run_with_stub env SHELLCHECK_MEMORY_LIMIT_BYTES=0 SHELLCHECK_TIMEOUT_SECONDS=0 "${RUN_SHELLCHECK}" -- a.sh
    [ "${status}" -eq 0 ]
    # Unchanged from the caller's own limit (unlimited under bats).
    grep -Fx "$(ulimit -v) | -- a.sh" "${STUB_LOG}"
}

@test "run-shellcheck rejects a memory limit that is not a whole number" {
    printf '#!/bin/sh\n' > a.sh
    run_with_stub env SHELLCHECK_MEMORY_LIMIT_BYTES=2G "${RUN_SHELLCHECK}" -- a.sh
    [ "${status}" -eq 2 ]
    [[ "${output}" == *"SHELLCHECK_MEMORY_LIMIT_BYTES must be a whole number of bytes"* ]]
    [ ! -e "${STUB_LOG}" ]
}

@test "run-shellcheck rejects a memory limit too small to be in bytes" {
    printf '#!/bin/sh\n' > a.sh
    run_with_stub env SHELLCHECK_MEMORY_LIMIT_BYTES=2048 "${RUN_SHELLCHECK}" -- a.sh
    [ "${status}" -eq 2 ]
    [[ "${output}" == *"must be at least 1048576"* ]]
}

@test "run-shellcheck rejects a time limit that is not a whole number" {
    printf '#!/bin/sh\n' > a.sh
    run_with_stub env SHELLCHECK_TIMEOUT_SECONDS=2m "${RUN_SHELLCHECK}" -- a.sh
    [ "${status}" -eq 2 ]
    [[ "${output}" == *"SHELLCHECK_TIMEOUT_SECONDS must be a whole number of seconds"* ]]
}

@test "stdin mode passes the arguments through unchanged in one capped process" {
    # shellcheck disable=SC2016
    run_with_stub sh -c 'printf "echo hi\n" | "$1" --norc -f json --shell bash -e SC1091 -' _ "${RUN_SHELLCHECK}"
    [ "${status}" -eq 0 ]
    [ "$(wc -l < "${STUB_LOG}")" -eq 1 ]
    grep -Fx '2097152 | --norc -f json --shell bash -e SC1091 -' "${STUB_LOG}"
}

@test "stdin mode keeps shellcheck's findings exit status and reports a cap hit" {
    # shellcheck disable=SC2016
    run_with_stub sh -c 'printf "SIMULATE_FINDING\n" | "$1" -f json -' _ "${RUN_SHELLCHECK}"
    [ "${status}" -eq 1 ]
    # shellcheck disable=SC2016
    run_with_stub sh -c 'printf "SIMULATE_OOM\n" | "$1" -f json -' _ "${RUN_SHELLCHECK}"
    [ "${status}" -eq 2 ]
    [[ "${output}" == *"<stdin>: shellcheck exceeded the memory cap"* ]]
}

@test "run-shellcheck-libraries checks each library under the cap" {
    mkdir -p lib
    printf '# shellcheck shell=bash\nSIMULATE_OOM\n' > lib/huge
    printf '# shellcheck shell=bash\necho ok\n' > lib/small
    printf 'not a library\n' > notes
    run_with_stub "${RUN_SHELLCHECK_LIBRARIES}" lib/huge lib/small notes
    [ "${status}" -eq 2 ]
    [[ "${output}" == *"lib/huge: shellcheck exceeded the memory cap"* ]]
    [ "$(wc -l < "${STUB_LOG}")" -eq 2 ]
    grep -Fx '2097152 | -x --check-sourced --source-path=SCRIPTDIR -- lib/small' "${STUB_LOG}"
}

# The production hook config, run through the real pre-commit hook: a file
# that blows the memory cap fails the commit with the cap message.
@test "pre-commit shellcheck hook fails a commit whose file hits the memory cap" {
    if ! command -v pre-commit > /dev/null 2>&1; then
        skip "pre-commit not installed"
    fi
    local T
    T="$(make_repo feature/shellcheck-cap-test)"
    printf '%s' 'repos:
  - repo: local
    hooks:
      - id: shellcheck
        name: shellcheck
        entry: run-shellcheck
        args: [-x, --check-sourced, --source-path=SCRIPTDIR, --]
        language: system
        types: [shell]
' > "${T}/.pre-commit-config.yaml"
    printf '#!/bin/sh\n# SIMULATE_OOM\n' > "${T}/huge.sh"
    git -C "${T}" add .pre-commit-config.yaml huge.sh
    run_in_hook_env "${T}" "${STUB_DIR}:${TEST_PATH}" sh "${HOOK}"
    [ "${status}" -ne 0 ]
    [[ "${output}" == *"huge.sh: shellcheck exceeded the memory cap"* ]]
}

@test "actionlint's embedded shellcheck runs under the cap through run-shellcheck" {
    if ! command -v actionlint > /dev/null 2>&1; then
        skip "actionlint not installed"
    fi
    mkdir -p .github/workflows
    printf 'name: Huge\non: push\njobs:\n  test:\n    runs-on: ubuntu-latest\n    steps:\n      - run: echo SIMULATE_OOM\n' > .github/workflows/huge.yml
    run_with_stub actionlint "-shellcheck=${RUN_SHELLCHECK}" .github/workflows/huge.yml
    [ "${status}" -ne 0 ]
    [[ "${output}" == *"shellcheck exceeded the memory cap"* ]]
}

@test "run-shellcheck with the real shellcheck rejects a finding and passes a clean script" {
    if ! command -v shellcheck > /dev/null 2>&1; then
        skip "shellcheck not installed"
    fi
    # shellcheck disable=SC2016
    printf '#!/bin/sh\necho $1\n' > bad.sh
    # shellcheck disable=SC2016
    printf '#!/bin/sh\necho "$1"\n' > good.sh
    run "${RUN_SHELLCHECK}" -x -- bad.sh
    [ "${status}" -eq 1 ]
    [[ "${output}" == *"SC2086"* ]]
    run "${RUN_SHELLCHECK}" -x -- good.sh
    [ "${status}" -eq 0 ]
}
