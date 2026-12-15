#!/usr/bin/env bats
# Acceptance tests for src/scripts/lib/dash-file-args.sh, which run-eslint,
# run-pylint and run-stylelint source to prefix ./ to each of their own
# arguments that starts with '-'. The lib is sourced directly by an inner sh
# that then passes its positional parameters to a write_argv_stub stub to
# print; the wrappers are also run through a symlink in another directory, as
# a per-user install links them into ~/.local/bin, so the lib must be found
# next to the wrapper's real path rather than next to the link.

load test_helper

LIB="${REPO_DIR}/src/scripts/lib/dash-file-args.sh"

# run_lib [arg ...]
# Sources $LIB with no arguments from an inner sh whose positional parameters
# are the given arguments, then execs a write_argv_stub stub with them, so
# they are printed in the format expected_argv checks against. The lib's and
# the stub's paths reach the inner sh through the environment, so neither is
# one of the positional parameters being rewritten.
run_lib() {
    local _stub
    _stub="$(write_argv_stub argv)/argv"
    # shellcheck disable=SC2016 # intentionally literal; expanded by the inner sh, not here
    run env DASH_FILE_ARGS_LIB="${LIB}" ARGV_STUB="${_stub}" sh -c '
        . "$DASH_FILE_ARGS_LIB"
        exec "$ARGV_STUB" "$@"
    ' _ "$@"
}

# run_linked_wrapper <repo> <wrapper> <tool> [arg ...]
# Symlinks src/scripts/<wrapper> into a directory of its own and runs the link
# in <repo>'s hook environment with the given arguments, with a
# write_argv_stub stub standing in for <tool> first on PATH.
run_linked_wrapper() {
    local _repo="$1" _wrapper="$2" _shim_dir _bin="${BATS_TEST_TMPDIR}/linked-bin"
    _shim_dir="$(write_argv_stub "$3")"
    shift 3
    mkdir -p "${_bin}"
    ln -s "${REPO_DIR}/src/scripts/${_wrapper}" "${_bin}/${_wrapper}"
    run_in_hook_env "${_repo}" "${_shim_dir}:${TEST_PATH}" "${_bin}/${_wrapper}" "$@"
}

@test "dash-file-args prefixes ./ to each argument starting with '-' and keeps the rest, in order" {
    # Sort order: the input-class order of the shell edge-case test policy
    # (spaces, quotes, glob characters, leading dash, newline, non-ASCII
    # text), then a dash inside a name, a name already starting with ./, an
    # option word, a bare -, and an empty argument last.
    local _given=(
        "with space.x"
        "quote'd \"name\".x"
        "glob*?[ab].x"
        "-leading-dash.x"
        "new"$'\n'"line.x"
        "caf$(printf '\303\251').x"
        "mid-dash.x"
        "./-already.x"
        "--init"
        "-"
        ""
    )
    # Sort order: the same order as _given, entry for entry.
    local _expected=(
        "with space.x"
        "quote'd \"name\".x"
        "glob*?[ab].x"
        "./-leading-dash.x"
        "new"$'\n'"line.x"
        "caf$(printf '\303\251').x"
        "mid-dash.x"
        "./-already.x"
        "./--init"
        "./-"
        ""
    )

    run_lib "${_given[@]}"

    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
    [ "${output}" = "$(expected_argv "${_expected[@]}")" ] \
        || fail_with_run_output "${status}" "${output}" 0
}

@test "dash-file-args leaves no arguments when given none" {
    run_lib

    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
    [ "${output}" = "$(expected_argv)" ] || fail_with_run_output "${status}" "${output}" 0
}

@test "run-eslint run through a symlink elsewhere finds dash-file-args and prefixes ./" {
    local T
    T="$(make_repo feature/run-eslint-symlink-test)"
    printf '{}' > "${T}/package.json"
    printf 'module.exports = [];\n' > "${T}/eslint.config.cjs"

    run_linked_wrapper "${T}" run-eslint eslint -a.js b.js

    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
    [ "${output}" = "$(expected_argv -- ./-a.js b.js)" ] || fail_with_run_output "${status}" "${output}" 0
}

@test "run-stylelint run through a symlink elsewhere finds dash-file-args and prefixes ./" {
    local T
    T="$(make_repo feature/run-stylelint-symlink-test)"
    printf '{}' > "${T}/package.json"

    run_linked_wrapper "${T}" run-stylelint stylelint -a.css b.css

    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
    [ "${output}" = "$(expected_argv -- ./-a.css b.css)" ] || fail_with_run_output "${status}" "${output}" 0
}

@test "run-pylint run through a symlink elsewhere finds dash-file-args and prefixes ./" {
    local T
    T="$(make_repo feature/run-pylint-symlink-test)"

    run_linked_wrapper "${T}" run-pylint pylint -a.py b.py

    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
    [ "${output}" = "$(expected_argv ./-a.py b.py)" ] || fail_with_run_output "${status}" "${output}" 0
}
