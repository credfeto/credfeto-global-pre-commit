#!/usr/bin/env bats
# Acceptance tests for the locale step in src/hooks/pre-commit (#361): the hooks
# get a UTF-8 locale whatever the caller set, and a caller's UTF-8 locale is
# passed through unchanged.

load test_helper

# make_probe_repo <branch>
# Creates a repo whose only hook records the LC_ALL it sees and the encoding
# Python picks in $BATS_TEST_TMPDIR/seen, with one staged file, and prints its path.
# Python runs isolated (-I, which implies -E) so an inherited PYTHONUTF8 or other
# PYTHON* variable cannot change the encoding it reports (#375); only the locale
# the hook sets decides it.
make_probe_repo() {
    local _t _probe="${BATS_TEST_TMPDIR}/probe"
    _t="$(make_repo "$1")"
    # shellcheck disable=SC2016 # the probe script is written literally; its $ expands when the hook runs it
    printf '#!/bin/sh\nprintf "%%s|%%s\\n" "${LC_ALL-unset}" "$(python3 -I -c "import locale; print(locale.getpreferredencoding(False))")" > "%s/seen"\n' "${BATS_TEST_TMPDIR}" > "${_probe}"
    chmod +x "${_probe}"
    printf 'repos:\n  - repo: local\n    hooks:\n      - id: locale-probe\n        name: locale-probe\n        entry: %s\n        language: system\n        pass_filenames: false\n        always_run: true\n' "${_probe}" > "${_t}/.pre-commit-config.yaml"
    printf 'hello\n' > "${_t}/file.txt"
    git -C "${_t}" add .pre-commit-config.yaml file.txt
    printf '%s' "${_t}"
}

# has_locale <name>
# True when the system has the named locale installed.
has_locale() {
    locale -a 2>/dev/null | sed 's/utf8$/UTF-8/' | grep -qxF "$1"
}

@test "LC_ALL=C from the caller gives the hooks C.UTF-8" {
    require_tools pre-commit python3 locale
    local T
    T="$(make_probe_repo feature/locale-c)"
    run_in_hook_env "${T}" "${TEST_PATH}" LC_ALL=C sh "${HOOK}"
    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
    [ "$(cat "${BATS_TEST_TMPDIR}/seen")" = "C.UTF-8|UTF-8" ]
}

@test "LC_ALL=POSIX from the caller gives the hooks C.UTF-8" {
    require_tools pre-commit python3 locale
    local T
    T="$(make_probe_repo feature/locale-posix)"
    run_in_hook_env "${T}" "${TEST_PATH}" LC_ALL=POSIX sh "${HOOK}"
    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
    [ "$(cat "${BATS_TEST_TMPDIR}/seen")" = "C.UTF-8|UTF-8" ]
}

@test "a UTF-8 LANG from the caller is left alone" {
    require_tools pre-commit python3 locale
    local T
    T="$(make_probe_repo feature/locale-lang-utf8)"
    # LC_ALL and LC_CTYPE both override LANG for the character set, so clear any
    # the caller inherited; otherwise the hook never sees this LANG.
    run_in_hook_env "${T}" "${TEST_PATH}" env -u LC_ALL -u LC_CTYPE LANG=C.UTF-8 sh "${HOOK}"
    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
    [ "$(cat "${BATS_TEST_TMPDIR}/seen")" = "unset|UTF-8" ]
}

@test "a caller's en_GB.UTF-8 LC_ALL is passed through unchanged" {
    require_tools pre-commit python3 locale
    if ! has_locale en_GB.UTF-8; then
        skip "en_GB.UTF-8 locale not installed"
    fi
    local T
    T="$(make_probe_repo feature/locale-en-gb)"
    run_in_hook_env "${T}" "${TEST_PATH}" LC_ALL=en_GB.UTF-8 sh "${HOOK}"
    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
    [ "$(cat "${BATS_TEST_TMPDIR}/seen")" = "en_GB.UTF-8|UTF-8" ]
}
