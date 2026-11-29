#!/usr/bin/env bats
# Acceptance tests for src/scripts/check-ascii-filenames and its step in
# src/hooks/pre-commit: file names must be ASCII only.

load test_helper

CHECK_ASCII_FILENAMES="${REPO_DIR}/src/scripts/check-ascii-filenames"

# run_check <cwd> [--all-files]
# Runs check-ascii-filenames from <cwd>. Sets $status and $output.
run_check() {
    run sh -c 'cd "$1" && shift && sh "$@"' _ "$1" "${CHECK_ASCII_FILENAMES}" "${@:2}"
}

# make_empty_config_repo <branch>
# Creates a repo on <branch> with an empty pre-commit config committed as a
# baseline, so only the hook's own checks react to what is staged.
make_empty_config_repo() {
    local _t
    _t="$(make_repo "$1")"
    printf 'repos: []\n' > "${_t}/.pre-commit-config.yaml"
    commit_without_hooks "${_t}" .pre-commit-config.yaml > /dev/null
    printf '%s' "${_t}"
}

# make_npm_shim
# Creates an npm command in $BATS_TEST_TMPDIR/shim that records each call in
# $BATS_TEST_TMPDIR/npm-calls, and prints the directory holding it.
make_npm_shim() {
    local _shim_dir="${BATS_TEST_TMPDIR}/shim"
    mkdir -p "${_shim_dir}"
    printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s/npm-calls"\nexit 0\n' "${BATS_TEST_TMPDIR}" > "${_shim_dir}/npm"
    chmod +x "${_shim_dir}/npm"
    printf '%s' "${_shim_dir}"
}

# make_npm_repo
# Creates a repo with a package.json committed as a baseline, so a JS change
# reaching the hook's category checks makes it run `npm test`.
make_npm_repo() {
    local _t
    _t="$(make_empty_config_repo feature/ascii-filenames-npm)"
    printf '{ "name": "fixture", "scripts": { "test": "true" } }\n' > "${_t}/package.json"
    commit_without_hooks "${_t}" package.json > /dev/null
    printf '%s' "${_t}"
}

# ── src/scripts/check-ascii-filenames ────────────────────────────────────────

@test "check-ascii-filenames rejects a staged file with a non-ASCII name and names it" {
    local T
    T="$(make_repo feature/ascii-filenames-staged)"
    mkdir -p "${T}/sub"
    printf 'hello\n' > "${T}/fóo.txt"
    printf 'hello\n' > "${T}/plain.txt"
    git -C "${T}" add -- fóo.txt plain.txt
    # Run from a subdirectory: the name must still be repo-root-relative.
    run_check "${T}/sub"
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"File names must be ASCII only"* ]]
    [[ "${output}" == *"  fóo.txt"* ]]
    [[ "${output}" != *"plain.txt"* ]]
}

@test "check-ascii-filenames passes staged files with ASCII names, including C-quoted ones" {
    local T
    T="$(make_repo feature/ascii-filenames-ascii)"
    printf 'hello\n' > "${T}/plain.txt"
    printf 'hello\n' > "${T}/qu\"ote.txt"
    printf 'hello\n' > "${T}/back\\slash.txt"
    # --literal-pathspecs: a backslash in a pathspec is otherwise a glob escape.
    git -C "${T}" --literal-pathspecs add -- plain.txt 'qu"ote.txt' 'back\slash.txt'
    run_check "${T}"
    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
}

@test "check-ascii-filenames passes a staged deletion of a file with a non-ASCII name" {
    local T
    T="$(make_repo feature/ascii-filenames-deletion)"
    printf 'hello\n' > "${T}/fóo.txt"
    printf 'hello\n' > "${T}/plain.txt"
    commit_without_hooks "${T}" . > /dev/null
    git -C "${T}" rm --quiet -- fóo.txt
    printf 'changed\n' > "${T}/plain.txt"
    git -C "${T}" add -- plain.txt
    run_check "${T}"
    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
}

@test "check-ascii-filenames ignores a tracked non-ASCII name that is not staged" {
    local T
    T="$(make_repo feature/ascii-filenames-unstaged)"
    printf 'hello\n' > "${T}/fóo.txt"
    commit_without_hooks "${T}" . > /dev/null
    printf 'hello\n' > "${T}/plain.txt"
    git -C "${T}" add -- plain.txt
    run_check "${T}"
    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
}

@test "check-ascii-filenames --all-files rejects a tracked file with a non-ASCII name" {
    local T
    T="$(make_repo feature/ascii-filenames-all-files)"
    mkdir -p "${T}/dír"
    printf 'hello\n' > "${T}/dír/bar.txt"
    commit_without_hooks "${T}" . > /dev/null
    run_check "${T}" --all-files
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"  dír/bar.txt"* ]]
}

@test "check-ascii-filenames --all-files passes when every tracked name is ASCII" {
    local T
    T="$(make_repo feature/ascii-filenames-all-files-clean)"
    printf 'hello\n' > "${T}/plain.txt"
    commit_without_hooks "${T}" . > /dev/null
    run_check "${T}" --all-files
    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
}

@test "check-ascii-filenames rejects an unknown argument" {
    local T
    T="$(make_repo feature/ascii-filenames-bad-arg)"
    run_check "${T}" --bogus
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"unknown argument: --bogus"* ]]
}

# ── src/hooks/pre-commit ─────────────────────────────────────────────────────

@test "hook rejects a staged JS file with a non-ASCII name before running npm test" {
    local T _shim_dir
    T="$(make_npm_repo)"
    _shim_dir="$(make_npm_shim)"
    printf 'console.log("hello");\n' > "${T}/tést.js"
    git -C "${T}" add -- tést.js
    run_hook_env "${T}" "${_shim_dir}:${TEST_PATH}" "${BATS_TEST_TMPDIR}/xdg-cache"
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"  tést.js"* ]]
    [[ "${output}" == *"file names must be ASCII only"* ]]
    [ ! -e "${BATS_TEST_TMPDIR}/npm-calls" ]
}

@test "hook --all-files rejects a tracked JS file with a non-ASCII name before running npm test" {
    local T _shim_dir
    T="$(make_npm_repo)"
    _shim_dir="$(make_npm_shim)"
    printf 'console.log("hello");\n' > "${T}/tést.js"
    commit_without_hooks "${T}" tést.js > /dev/null
    run_isolated "${T}" "${_shim_dir}:${TEST_PATH}" sh "${HOOK}" --all-files
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"  tést.js"* ]]
    [ ! -e "${BATS_TEST_TMPDIR}/npm-calls" ]
}

@test "hook passes a commit that deletes a file with a non-ASCII name" {
    local T
    T="$(make_empty_config_repo feature/ascii-filenames-hook-deletion)"
    printf 'hello\n' > "${T}/fóo.txt"
    printf 'hello\n' > "${T}/plain.txt"
    commit_without_hooks "${T}" . > /dev/null
    git -C "${T}" rm --quiet -- fóo.txt
    printf 'changed\n' > "${T}/plain.txt"
    git -C "${T}" add -- plain.txt
    run_hook "${T}"
    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
}
