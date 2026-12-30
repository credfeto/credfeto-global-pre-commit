#!/usr/bin/env bats
# Linter-specific acceptance tests.  Each linter pair verifies that an invalid
# file causes the hook to exit non-zero and a valid file allows it to pass.
# Tests for unavailable tools emit a SKIP message and return early.

load test_helper

# ── eslint ────────────────────────────────────────────────────────────────────

@test "JavaScript with unused variable is rejected" {
    require_tools eslint pre-commit
    local T ESLINT_CONFIG
    T="$(make_repo feature/broken-js-test)"
    ESLINT_CONFIG="repos:
  - repo: local
    hooks:
      - id: eslint
        name: eslint
        entry: ${REPO_DIR}/src/scripts/run-eslint
        language: system
        files: \\.(ts|tsx|js|jsx)\$
"
    printf '%s' "${ESLINT_CONFIG}" > "${T}/.pre-commit-config.yaml"
    printf 'module.exports = [{ rules: { "no-unused-vars": "error" } }];\n' > "${T}/eslint.config.cjs"
    printf '{"scripts":{"test":"true"}}' > "${T}/package.json"
    printf 'var unused = 1;\n' > "${T}/bad.js"
    git -C "${T}" add .pre-commit-config.yaml bad.js
    run_hook "${T}"
    assert_rejected_by eslint "${status}" "${output}"
}

@test "clean JavaScript passes" {
    require_tools eslint pre-commit
    local T ESLINT_CONFIG
    T="$(make_repo feature/valid-js-test)"
    ESLINT_CONFIG="repos:
  - repo: local
    hooks:
      - id: eslint
        name: eslint
        entry: ${REPO_DIR}/src/scripts/run-eslint
        language: system
        files: \\.(ts|tsx|js|jsx)\$
"
    printf '%s' "${ESLINT_CONFIG}" > "${T}/.pre-commit-config.yaml"
    printf 'module.exports = [{ rules: { "no-unused-vars": "error" } }];\n' > "${T}/eslint.config.cjs"
    printf '{"scripts":{"test":"true"}}' > "${T}/package.json"
    printf 'var x = 1;\nconsole.log(x);\n' > "${T}/clean.js"
    git -C "${T}" add .pre-commit-config.yaml clean.js
    run_hook "${T}"
    [ "${status}" -eq 0 ]
}

# ── stylelint ─────────────────────────────────────────────────────────────────

@test "CSS with empty block is rejected" {
    require_tools stylelint pre-commit
    local T STYLELINT_CONFIG
    T="$(make_repo feature/broken-css-test)"
    STYLELINT_CONFIG="repos:
  - repo: local
    hooks:
      - id: stylelint
        name: stylelint
        entry: ${REPO_DIR}/src/scripts/run-stylelint
        language: system
        files: \\.css\$
"
    printf '%s' "${STYLELINT_CONFIG}" > "${T}/.pre-commit-config.yaml"
    printf '{"rules":{"block-no-empty":true}}\n' > "${T}/.stylelintrc.json"
    printf '{"scripts":{"test":"true"}}\n' > "${T}/package.json"
    printf 'a {}\n' > "${T}/bad.css"
    git -C "${T}" add .pre-commit-config.yaml package.json bad.css
    run_hook "${T}"
    assert_rejected_by stylelint "${status}" "${output}"
}

@test "valid CSS passes" {
    require_tools stylelint pre-commit
    local T STYLELINT_CONFIG
    T="$(make_repo feature/valid-css-test)"
    STYLELINT_CONFIG="repos:
  - repo: local
    hooks:
      - id: stylelint
        name: stylelint
        entry: ${REPO_DIR}/src/scripts/run-stylelint
        language: system
        files: \\.css\$
"
    printf '%s' "${STYLELINT_CONFIG}" > "${T}/.pre-commit-config.yaml"
    printf '{"rules":{"block-no-empty":true}}\n' > "${T}/.stylelintrc.json"
    printf '{"scripts":{"test":"true"}}\n' > "${T}/package.json"
    printf 'a { color: red; }\n' > "${T}/clean.css"
    git -C "${T}" add .pre-commit-config.yaml package.json clean.css
    run_hook "${T}"
    [ "${status}" -eq 0 ]
}

# ── run-eslint / run-stylelint wrapper arguments ──────────────────────────────
# A stub tool on PATH prints the arguments the wrapper passed it (see
# write_argv_stub), so the wrapper's argument handling is checked without the
# real tool installed. Each file argument starting with '-' must reach the
# tool as ./<name> after --, so the tool cannot read it as an option.

RUN_ESLINT="${REPO_DIR}/src/scripts/run-eslint"
RUN_STYLELINT="${REPO_DIR}/src/scripts/run-stylelint"

# Sort order: the input-class order of the shell edge-case test policy
# (spaces, quotes, glob characters, leading dash, newline, non-ASCII text),
# then a name that is also an option word, a bare -, and an empty argument
# last, where an output of one bare line per argument would lose it.
WRAPPER_EDGE_NAMES=(
    "with space.x"
    "quote'd \"name\".x"
    "glob*?[ab].x"
    "-leading-dash.x"
    "new"$'\n'"line.x"
    "caf$(printf '\303\251').x"
    "--init"
    "-"
    ""
)

# What each WRAPPER_EDGE_NAMES entry must reach the tool as, after --.
# Sort order: the same order as WRAPPER_EDGE_NAMES, entry for entry.
WRAPPER_EDGE_NAMES_PASSED=(
    "with space.x"
    "quote'd \"name\".x"
    "glob*?[ab].x"
    "./-leading-dash.x"
    "new"$'\n'"line.x"
    "caf$(printf '\303\251').x"
    "./--init"
    "./-"
    ""
)

@test "run-eslint ends eslint's options and passes file names starting with '-' as ./ paths" {
    local T _shim_dir
    T="$(make_repo feature/run-eslint-edge-names-test)"
    printf '{}' > "${T}/package.json"
    printf 'module.exports = [];\n' > "${T}/eslint.config.cjs"
    _shim_dir="$(write_argv_stub eslint)"

    run_in_hook_env "${T}" "${_shim_dir}:${TEST_PATH}" "${RUN_ESLINT}" "${WRAPPER_EDGE_NAMES[@]}"

    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
    [ "${output}" = "$(expected_argv -- "${WRAPPER_EDGE_NAMES_PASSED[@]}")" ] \
        || fail_with_run_output "${status}" "${output}" 0
}

@test "run-stylelint ends stylelint's options and passes file names starting with '-' as ./ paths" {
    local T _shim_dir
    T="$(make_repo feature/run-stylelint-edge-names-test)"
    printf '{}' > "${T}/package.json"
    _shim_dir="$(write_argv_stub stylelint)"

    run_in_hook_env "${T}" "${_shim_dir}:${TEST_PATH}" "${RUN_STYLELINT}" "${WRAPPER_EDGE_NAMES[@]}"

    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
    [ "${output}" = "$(expected_argv -- "${WRAPPER_EDGE_NAMES_PASSED[@]}")" ] \
        || fail_with_run_output "${status}" "${output}" 0
}

@test "run-eslint ends eslint's options with no file arguments when given none" {
    local T _shim_dir
    T="$(make_repo feature/run-eslint-no-args-test)"
    printf '{}' > "${T}/package.json"
    printf 'module.exports = [];\n' > "${T}/eslint.config.cjs"
    _shim_dir="$(write_argv_stub eslint)"

    run_in_hook_env "${T}" "${_shim_dir}:${TEST_PATH}" "${RUN_ESLINT}"

    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
    [ "${output}" = "$(expected_argv --)" ] || fail_with_run_output "${status}" "${output}" 0
}

@test "run-stylelint ends stylelint's options with no file arguments when given none" {
    local T _shim_dir
    T="$(make_repo feature/run-stylelint-no-args-test)"
    printf '{}' > "${T}/package.json"
    _shim_dir="$(write_argv_stub stylelint)"

    run_in_hook_env "${T}" "${_shim_dir}:${TEST_PATH}" "${RUN_STYLELINT}"

    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
    [ "${output}" = "$(expected_argv --)" ] || fail_with_run_output "${status}" "${output}" 0
}

@test "run-eslint lints a file whose name starts with '-'" {
    require_tools eslint
    local T
    T="$(make_repo feature/run-eslint-leading-dash-test)"
    printf '{}' > "${T}/package.json"
    printf 'module.exports = [{ rules: { "no-unused-vars": "error" } }];\n' > "${T}/eslint.config.cjs"
    printf 'var unused = 1;\n' > "${T}/-bad.js"

    run_in_hook_env "${T}" "${TEST_PATH}" "${RUN_ESLINT}" -bad.js

    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"no-unused-vars"* ]] || fail_with_run_output "${status}" "${output}" 1
}

@test "run-stylelint lints a file whose name starts with '-'" {
    require_tools stylelint
    local T
    T="$(make_repo feature/run-stylelint-leading-dash-test)"
    printf '{}' > "${T}/package.json"
    printf '{"rules":{"block-no-empty":true}}\n' > "${T}/.stylelintrc.json"
    printf 'a {}\n' > "${T}/-bad.css"

    run_in_hook_env "${T}" "${TEST_PATH}" "${RUN_STYLELINT}" -bad.css

    [ "${status}" -eq 2 ] || fail_with_run_output "${status}" "${output}" 2
    [[ "${output}" == *"block-no-empty"* ]] || fail_with_run_output "${status}" "${output}" 2
}
