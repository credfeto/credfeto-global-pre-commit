#!/usr/bin/env bats
# Linter-specific acceptance tests.  Each linter pair verifies that an invalid
# file causes the hook to exit non-zero and a valid file allows it to pass.
# Tests for unavailable tools emit a SKIP message and return early.

load test_helper

ACTIONLINT_CONFIG='repos:
  - repo: local
    hooks:
      - id: actionlint
        name: actionlint
        entry: actionlint
        language: system
        files: ^\.github/workflows/.*\.(yml|yaml)$
        require_serial: true
'

COMPOSITE_ACTION_LINT_CONFIG='repos:
  - repo: local
    hooks:
      - id: composite-action-lint
        name: composite-action-lint
        entry: composite-action-lint
        language: system
        files: ^\.github/actions/.*\.(yml|yaml)$
'

ZIZMOR_CONFIG='repos:
  - repo: local
    hooks:
      - id: zizmor
        name: zizmor
        entry: run-zizmor
        language: system
        files: ^\.github/(workflows/.*|actions/.*/action)\.(yml|yaml)$
'

# Shared by the rejection test and the .github/linters/zizmor.yml ignore test,
# so the ignore test always suppresses the very finding the rejection test sees.
# shellcheck disable=SC2016 # a literal GitHub Actions expression, never expanded by the shell
ZIZMOR_INJECTION_WORKFLOW='name: Broken
on: issues
permissions: {}
jobs:
  test:
    runs-on: ubuntu-latest
    steps:
      - run: echo "${{ github.event.issue.title }}"
'

# ── actionlint ────────────────────────────────────────────────────────────────

@test "broken GitHub Actions workflow (undefined step output) is rejected" {
    require_tools actionlint pre-commit
    local T
    T="$(make_repo feature/broken-workflow-test)"
    printf '%s' "${ACTIONLINT_CONFIG}" > "${T}/.pre-commit-config.yaml"
    mkdir -p "${T}/.github/workflows"
    printf "name: Broken\non: push\njobs:\n  test:\n    runs-on: ubuntu-latest\n    steps:\n      - run: echo \"\${{ steps.undefined.outputs.value }}\"\n" > "${T}/.github/workflows/broken.yml"
    git -C "${T}" add .pre-commit-config.yaml ".github/workflows/broken.yml"
    run_hook "${T}"
    [ "${status}" -eq 1 ]
}

@test "valid GitHub Actions workflow passes" {
    require_tools actionlint pre-commit
    local T
    T="$(make_repo feature/valid-workflow-test)"
    printf '%s' "${ACTIONLINT_CONFIG}" > "${T}/.pre-commit-config.yaml"
    mkdir -p "${T}/.github/workflows"
    printf 'name: Valid\non: push\njobs:\n  test:\n    runs-on: ubuntu-latest\n    steps:\n      - run: echo "Hello World"\n' > "${T}/.github/workflows/valid.yml"
    git -C "${T}" add .pre-commit-config.yaml ".github/workflows/valid.yml"
    run_hook "${T}"
    [ "${status}" -eq 0 ]
}

@test "broken workflow among several is still rejected under require_serial" {
    # require_serial: true (added for #205) makes pre-commit run actionlint as
    # a single process over all matched files instead of sharding them across
    # concurrent processes. This confirms that serialising does not mask a
    # real finding when multiple workflow files are checked together.
    require_tools actionlint pre-commit
    local T
    T="$(make_repo feature/serial-multi-workflow-test)"
    printf '%s' "${ACTIONLINT_CONFIG}" > "${T}/.pre-commit-config.yaml"
    mkdir -p "${T}/.github/workflows"
    printf 'name: Valid One\non: push\njobs:\n  test:\n    runs-on: ubuntu-latest\n    steps:\n      - run: echo "Hello One"\n' > "${T}/.github/workflows/valid-one.yml"
    printf 'name: Valid Two\non: push\njobs:\n  test:\n    runs-on: ubuntu-latest\n    steps:\n      - run: echo "Hello Two"\n' > "${T}/.github/workflows/valid-two.yml"
    printf "name: Broken\non: push\njobs:\n  test:\n    runs-on: ubuntu-latest\n    steps:\n      - run: echo \"\${{ steps.undefined.outputs.value }}\"\n" > "${T}/.github/workflows/broken.yml"
    git -C "${T}" add .pre-commit-config.yaml ".github/workflows/valid-one.yml" ".github/workflows/valid-two.yml" ".github/workflows/broken.yml"
    run_hook "${T}"
    [ "${status}" -eq 1 ]
}

# ── composite-action-lint ─────────────────────────────────────────────────────

@test "broken composite action (run step missing shell) is rejected" {
    require_tools composite-action-lint pre-commit
    local T
    T="$(make_repo feature/broken-composite-action-test)"
    printf '%s' "${COMPOSITE_ACTION_LINT_CONFIG}" > "${T}/.pre-commit-config.yaml"
    mkdir -p "${T}/.github/actions/bad-action"
    printf 'name: "Bad Action"\ndescription: "Missing shell"\nruns:\n  using: composite\n  steps:\n    - run: echo "hello"\n' > "${T}/.github/actions/bad-action/action.yml"
    git -C "${T}" add .pre-commit-config.yaml ".github/actions/bad-action/action.yml"
    run_hook "${T}"
    [ "${status}" -eq 1 ]
}

@test "valid composite action (shell specified) passes" {
    require_tools composite-action-lint pre-commit
    local T
    T="$(make_repo feature/valid-composite-action-test)"
    printf '%s' "${COMPOSITE_ACTION_LINT_CONFIG}" > "${T}/.pre-commit-config.yaml"
    mkdir -p "${T}/.github/actions/good-action"
    printf 'name: "Good Action"\ndescription: "Valid composite action"\nruns:\n  using: composite\n  steps:\n    - run: echo "hello"\n      shell: bash\n' > "${T}/.github/actions/good-action/action.yml"
    git -C "${T}" add .pre-commit-config.yaml ".github/actions/good-action/action.yml"
    run_hook "${T}"
    [ "${status}" -eq 0 ]
}

# ── zizmor ────────────────────────────────────────────────────────────────────

@test "workflow with a template injection is rejected by zizmor" {
    require_tools zizmor pre-commit
    local T
    T="$(make_repo feature/zizmor-broken-workflow-test)"
    printf '%s' "${ZIZMOR_CONFIG}" > "${T}/.pre-commit-config.yaml"
    mkdir -p "${T}/.github/workflows"
    printf '%s' "${ZIZMOR_INJECTION_WORKFLOW}" > "${T}/.github/workflows/broken.yml"
    git -C "${T}" add .pre-commit-config.yaml ".github/workflows/broken.yml"
    run_hook "${T}"
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"template-injection"* ]] || fail_with_run_output "${status}" "${output}" 1
}

@test "workflow with no findings passes zizmor" {
    require_tools zizmor pre-commit
    local T
    T="$(make_repo feature/zizmor-valid-workflow-test)"
    printf '%s' "${ZIZMOR_CONFIG}" > "${T}/.pre-commit-config.yaml"
    mkdir -p "${T}/.github/workflows"
    printf 'name: Valid\non: push\npermissions: {}\njobs:\n  test:\n    runs-on: ubuntu-latest\n    steps:\n      - run: echo "Hello World"\n' > "${T}/.github/workflows/valid.yml"
    git -C "${T}" add .pre-commit-config.yaml ".github/workflows/valid.yml"
    run_hook "${T}"
    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
}

@test "composite action with a template injection is rejected by zizmor" {
    require_tools zizmor pre-commit
    local T
    T="$(make_repo feature/zizmor-broken-action-test)"
    printf '%s' "${ZIZMOR_CONFIG}" > "${T}/.pre-commit-config.yaml"
    mkdir -p "${T}/.github/actions/bad-action"
    printf "name: \"Bad Action\"\ndescription: \"Template injection\"\nruns:\n  using: composite\n  steps:\n    - run: echo \"\${{ github.event.issue.title }}\"\n      shell: bash\n" > "${T}/.github/actions/bad-action/action.yml"
    git -C "${T}" add .pre-commit-config.yaml ".github/actions/bad-action/action.yml"
    run_hook "${T}"
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"template-injection"* ]] || fail_with_run_output "${status}" "${output}" 1
}

@test "composite action with no findings passes zizmor" {
    require_tools zizmor pre-commit
    local T
    T="$(make_repo feature/zizmor-valid-action-test)"
    printf '%s' "${ZIZMOR_CONFIG}" > "${T}/.pre-commit-config.yaml"
    mkdir -p "${T}/.github/actions/good-action"
    printf 'name: "Good Action"\ndescription: "Valid composite action"\nruns:\n  using: composite\n  steps:\n    - run: echo "hello"\n      shell: bash\n' > "${T}/.github/actions/good-action/action.yml"
    git -C "${T}" add .pre-commit-config.yaml ".github/actions/good-action/action.yml"
    run_hook "${T}"
    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
}

# The config is left untracked, as a consuming repo's would already be
# committed, because staging a file under .github/linters/ is rejected.
@test "a finding ignored by the repo's .github/linters/zizmor.yml passes zizmor" {
    require_tools zizmor pre-commit
    local T
    T="$(make_repo feature/zizmor-config-ignore-test)"
    printf '%s' "${ZIZMOR_CONFIG}" > "${T}/.pre-commit-config.yaml"
    mkdir -p "${T}/.github/linters" "${T}/.github/workflows"
    printf 'rules:\n  template-injection:\n    ignore:\n      - broken.yml\n' > "${T}/.github/linters/zizmor.yml"
    printf '%s' "${ZIZMOR_INJECTION_WORKFLOW}" > "${T}/.github/workflows/broken.yml"
    git -C "${T}" add .pre-commit-config.yaml ".github/workflows/broken.yml"
    run_hook "${T}"
    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
}

# ── run-zizmor wrapper ────────────────────────────────────────────────────────
# A stub zizmor that prints its argument count and then each argument in
# brackets on its own line, and exits with ZIZMOR_STUB_EXIT, so the wrapper's
# arguments and exit status are checked without zizmor installed.

RUN_ZIZMOR="${REPO_DIR}/src/scripts/run-zizmor"

# write_zizmor_stub
# Writes a zizmor stub that prints its argument count, then each argument as
# [<argument>] on its own line, and exits with $ZIZMOR_STUB_EXIT (default 0),
# and prints the directory holding it for the caller to put on PATH. The count
# and brackets keep the output unambiguous: a name holding a newline cannot be
# mistaken for two arguments, and an empty argument still shows as [] where a
# bare empty last line would be dropped from bats' $output.
write_zizmor_stub() {
    local _shim_dir="${BATS_TEST_TMPDIR}/shim"
    # shellcheck disable=SC2016 # expanded by the stub when it runs, not here
    write_tool "${_shim_dir}" zizmor 'printf "%s\n" "$#"; for a do printf "[%s]\n" "$a"; done; exit "${ZIZMOR_STUB_EXIT:-0}"'
    printf '%s' "${_shim_dir}"
}

@test "run-zizmor runs zizmor offline on the given files when the repo has no zizmor config" {
    local T _shim_dir
    T="$(make_repo feature/run-zizmor-no-config-test)"
    _shim_dir="$(write_zizmor_stub)"

    run_in_hook_env "${T}" "${_shim_dir}:${TEST_PATH}" "${RUN_ZIZMOR}" .github/workflows/a.yml .github/actions/b/action.yml

    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
    [ "${output}" = "4
[--offline]
[--]
[.github/workflows/a.yml]
[.github/actions/b/action.yml]" ] || fail_with_run_output "${status}" "${output}" 0
}

@test "run-zizmor passes the repo's .github/linters/zizmor.yml to zizmor" {
    local T _shim_dir
    T="$(make_repo feature/run-zizmor-config-test)"
    mkdir -p "${T}/.github/linters"
    printf 'rules: {}\n' > "${T}/.github/linters/zizmor.yml"
    _shim_dir="$(write_zizmor_stub)"

    run_in_hook_env "${T}" "${_shim_dir}:${TEST_PATH}" "${RUN_ZIZMOR}" .github/workflows/a.yml

    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
    [ "${output}" = "5
[--offline]
[--config]
[$(git -C "${T}" rev-parse --show-toplevel)/.github/linters/zizmor.yml]
[--]
[.github/workflows/a.yml]" ] || fail_with_run_output "${status}" "${output}" 0
}

@test "run-zizmor passes file names with spaces, quotes, glob characters, a leading dash, a newline and non-ASCII text through unchanged" {
    local T _shim_dir
    T="$(make_repo feature/run-zizmor-edge-names-test)"
    _shim_dir="$(write_zizmor_stub)"
    local _name
    # Sort order: the input-class order of the shell edge-case test policy
    # (spaces, quotes, glob characters, leading dash, newline, non-ASCII text)
    local -a _names=(
        ".github/workflows/with space.yml"
        ".github/workflows/quote'd \"name\".yml"
        ".github/workflows/glob*?[ab].yml"
        "-leading-dash.yml"
        ".github/workflows/new"$'\n'"line.yml"
        ".github/workflows/caf$(printf '\303\251').yml"
    )

    run_in_hook_env "${T}" "${_shim_dir}:${TEST_PATH}" "${RUN_ZIZMOR}" "${_names[@]}"

    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
    local _expected="$((${#_names[@]} + 2))
[--offline]
[--]"
    for _name in "${_names[@]}"; do
        _expected="${_expected}
[${_name}]"
    done
    [ "${output}" = "${_expected}" ] || fail_with_run_output "${status}" "${output}" 0
}

@test "run-zizmor runs zizmor offline with no file arguments when given none" {
    local T _shim_dir
    T="$(make_repo feature/run-zizmor-no-args-test)"
    _shim_dir="$(write_zizmor_stub)"

    run_in_hook_env "${T}" "${_shim_dir}:${TEST_PATH}" "${RUN_ZIZMOR}"

    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
    [ "${output}" = "2
[--offline]
[--]" ] || fail_with_run_output "${status}" "${output}" 0
}

# The empty argument is last, where an output of one bare line per argument
# would lose it.
@test "run-zizmor passes an empty argument through unchanged" {
    local T _shim_dir
    T="$(make_repo feature/run-zizmor-empty-arg-test)"
    _shim_dir="$(write_zizmor_stub)"

    run_in_hook_env "${T}" "${_shim_dir}:${TEST_PATH}" "${RUN_ZIZMOR}" .github/workflows/a.yml ''

    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
    [ "${output}" = "4
[--offline]
[--]
[.github/workflows/a.yml]
[]" ] || fail_with_run_output "${status}" "${output}" 0
}

@test "run-zizmor exits with zizmor's findings exit status" {
    local T _shim_dir
    T="$(make_repo feature/run-zizmor-exit-status-test)"
    _shim_dir="$(write_zizmor_stub)"

    run_in_hook_env "${T}" "${_shim_dir}:${TEST_PATH}" ZIZMOR_STUB_EXIT=13 "${RUN_ZIZMOR}" .github/workflows/a.yml

    [ "${status}" -eq 13 ] || fail_with_run_output "${status}" "${output}" 13
}
