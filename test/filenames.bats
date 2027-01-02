#!/usr/bin/env bats
# Acceptance tests for src/scripts/check-filenames and its step in
# src/hooks/pre-commit: file names must be printable ASCII only, with no
# control character and no non-ASCII byte.

load test_helper

CHECK_FILENAMES="${REPO_DIR}/src/scripts/check-filenames"

# run_check <cwd> [--all-files]
# Runs check-filenames from <cwd>. Sets $status and $output.
run_check() {
    run sh -c 'cd "$1" && shift && sh "$@"' _ "$1" "${CHECK_FILENAMES}" "${@:2}"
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
    _t="$(make_empty_config_repo feature/filenames-npm)"
    printf '{ "name": "fixture", "scripts": { "test": "true" } }\n' > "${_t}/package.json"
    commit_without_hooks "${_t}" package.json > /dev/null
    printf '%s' "${_t}"
}

# ── src/scripts/check-filenames ──────────────────────────────────────────────

@test "check-filenames rejects a staged file with a non-ASCII name and names it escaped" {
    local T
    T="$(make_repo feature/filenames-staged)"
    mkdir -p "${T}/sub"
    printf 'hello\n' > "${T}/fóo.txt"
    printf 'hello\n' > "${T}/plain.txt"
    git -C "${T}" add -- fóo.txt plain.txt
    # Run from a subdirectory: the name must still be repo-root-relative.
    run_check "${T}/sub"
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"File names must be printable ASCII only"* ]]
    [[ "${output}" == *'  f\303\263o.txt'* ]]
    [[ "${output}" != *"plain.txt"* ]]
}

@test "check-filenames rejects a staged file with a newline in its name as one escaped name" {
    local T
    T="$(make_repo feature/filenames-newline)"
    printf 'hello\n' > "${T}/a"$'\n'"b.txt"
    git -C "${T}" add -- "a"$'\n'"b.txt"
    run_check "${T}"
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *'  a\nb.txt'* ]]
    [[ "${output}" != *"a"$'\n'"b.txt"* ]]
}

@test "check-filenames rejects a staged file with a tab in its name and escapes it" {
    local T
    T="$(make_repo feature/filenames-tab)"
    printf 'hello\n' > "${T}/t"$'\t'"x.txt"
    git -C "${T}" add -- "t"$'\t'"x.txt"
    run_check "${T}"
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *'  t\tx.txt'* ]]
    [[ "${output}" != *"t"$'\t'"x.txt"* ]]
}

@test "check-filenames rejects a staged file with an escape character in its name and escapes it" {
    local T
    T="$(make_repo feature/filenames-escape)"
    printf 'hello\n' > "${T}/e"$'\033'"y.txt"
    git -C "${T}" add -- "e"$'\033'"y.txt"
    run_check "${T}"
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *'  e\033y.txt'* ]]
    [[ "${output}" != *"e"$'\033'"y.txt"* ]]
}

@test "check-filenames rejects a staged file with a DEL or carriage return in its name" {
    local T
    T="$(make_repo feature/filenames-del-cr)"
    printf 'hello\n' > "${T}/d"$'\177'"l.txt"
    printf 'hello\n' > "${T}/c"$'\r'"r.txt"
    git -C "${T}" add -- "d"$'\177'"l.txt" "c"$'\r'"r.txt"
    run_check "${T}"
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *'  d\177l.txt'* ]]
    [[ "${output}" == *'  c\rr.txt'* ]]
}

@test "check-filenames escapes a backslash in a rejected name so the escapes stay unambiguous" {
    local T
    T="$(make_repo feature/filenames-backslash-tab)"
    printf 'hello\n' > "${T}/b\\"$'\t'".txt"
    git -C "${T}" --literal-pathspecs add -- "b\\"$'\t'".txt"
    run_check "${T}"
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *'  b\\\t.txt'* ]]
}

@test "check-filenames passes staged files with printable ASCII names, including C-quoted and spaced ones" {
    local T
    T="$(make_repo feature/filenames-ascii)"
    printf 'hello\n' > "${T}/plain.txt"
    printf 'hello\n' > "${T}/sp ace.txt"
    printf 'hello\n' > "${T}/qu\"ote.txt"
    printf 'hello\n' > "${T}/back\\slash.txt"
    # --literal-pathspecs: a backslash in a pathspec is otherwise a glob escape.
    git -C "${T}" --literal-pathspecs add -- plain.txt 'sp ace.txt' 'qu"ote.txt' 'back\slash.txt'
    run_check "${T}"
    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
}

@test "check-filenames passes when nothing is staged" {
    local T
    T="$(make_repo feature/filenames-nothing-staged)"
    run_check "${T}"
    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
}

@test "check-filenames passes a staged deletion of a file with a non-ASCII name" {
    local T
    T="$(make_repo feature/filenames-deletion)"
    printf 'hello\n' > "${T}/fóo.txt"
    printf 'hello\n' > "${T}/plain.txt"
    commit_without_hooks "${T}" . > /dev/null
    git -C "${T}" rm --quiet -- fóo.txt
    printf 'changed\n' > "${T}/plain.txt"
    git -C "${T}" add -- plain.txt
    run_check "${T}"
    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
}

@test "check-filenames passes a staged deletion of a file with a newline in its name" {
    local T
    T="$(make_repo feature/filenames-newline-deletion)"
    printf 'hello\n' > "${T}/a"$'\n'"b.txt"
    printf 'hello\n' > "${T}/plain.txt"
    commit_without_hooks "${T}" . > /dev/null
    git -C "${T}" rm --quiet -- "a"$'\n'"b.txt"
    printf 'changed\n' > "${T}/plain.txt"
    git -C "${T}" add -- plain.txt
    run_check "${T}"
    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
}

@test "check-filenames ignores a tracked non-ASCII name that is not staged" {
    local T
    T="$(make_repo feature/filenames-unstaged)"
    printf 'hello\n' > "${T}/fóo.txt"
    commit_without_hooks "${T}" . > /dev/null
    printf 'hello\n' > "${T}/plain.txt"
    git -C "${T}" add -- plain.txt
    run_check "${T}"
    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
}

@test "check-filenames --all-files rejects a tracked file with a non-ASCII name" {
    local T
    T="$(make_repo feature/filenames-all-files)"
    mkdir -p "${T}/dír"
    printf 'hello\n' > "${T}/dír/bar.txt"
    commit_without_hooks "${T}" . > /dev/null
    run_check "${T}" --all-files
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *'  d\303\255r/bar.txt'* ]]
}

@test "check-filenames --all-files rejects a tracked file with a control character in its name" {
    local T
    T="$(make_repo feature/filenames-all-files-control)"
    printf 'hello\n' > "${T}/a"$'\n'"b.txt"
    commit_without_hooks "${T}" . > /dev/null
    run_check "${T}" --all-files
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *'  a\nb.txt'* ]]
}

@test "check-filenames --all-files passes when every tracked name is printable ASCII" {
    local T
    T="$(make_repo feature/filenames-all-files-clean)"
    printf 'hello\n' > "${T}/plain.txt"
    commit_without_hooks "${T}" . > /dev/null
    run_check "${T}" --all-files
    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
}

@test "check-filenames rejects an unknown argument" {
    local T
    T="$(make_repo feature/filenames-bad-arg)"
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
    [[ "${output}" == *'  t\303\251st.js'* ]]
    [[ "${output}" == *"file names must be printable ASCII only"* ]]
    [ ! -e "${BATS_TEST_TMPDIR}/npm-calls" ]
}

@test "hook rejects a staged JS file with a newline in its name before running npm test" {
    local T _shim_dir
    T="$(make_npm_repo)"
    _shim_dir="$(make_npm_shim)"
    printf 'console.log("hello");\n' > "${T}/a"$'\n'"b.js"
    git -C "${T}" add -- "a"$'\n'"b.js"
    run_hook_env "${T}" "${_shim_dir}:${TEST_PATH}" "${BATS_TEST_TMPDIR}/xdg-cache"
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *'  a\nb.js'* ]]
    [[ "${output}" == *"file names must be printable ASCII only"* ]]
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
    [[ "${output}" == *'  t\303\251st.js'* ]]
    [ ! -e "${BATS_TEST_TMPDIR}/npm-calls" ]
}

@test "hook passes a commit that deletes a file with a non-ASCII name" {
    local T
    T="$(make_empty_config_repo feature/filenames-hook-deletion)"
    printf 'hello\n' > "${T}/fóo.txt"
    printf 'hello\n' > "${T}/plain.txt"
    commit_without_hooks "${T}" . > /dev/null
    git -C "${T}" rm --quiet -- fóo.txt
    printf 'changed\n' > "${T}/plain.txt"
    git -C "${T}" add -- plain.txt
    assert_hook_allows "${T}"
}

@test "hook passes a commit that deletes a file with a newline in its name" {
    local T
    T="$(make_empty_config_repo feature/filenames-hook-newline-deletion)"
    printf 'hello\n' > "${T}/a"$'\n'"b.txt"
    printf 'hello\n' > "${T}/plain.txt"
    commit_without_hooks "${T}" . > /dev/null
    git -C "${T}" rm --quiet -- "a"$'\n'"b.txt"
    printf 'changed\n' > "${T}/plain.txt"
    git -C "${T}" add -- plain.txt
    assert_hook_allows "${T}"
}
