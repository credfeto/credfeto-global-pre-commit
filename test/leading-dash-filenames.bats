#!/usr/bin/env bats
# A staged file whose path starts with "-" must reach src/hooks/pre-commit's
# CloudFormation step as a file, not be read as an option by the commands the
# hook hands it to (grep for the template marker, then cfn-lint itself).

load test_helper

# make_cfn_repo
# Creates a repo with an empty pre-commit config committed as a baseline, and a
# CloudFormation template staged at -x/stack.yaml, and prints its path.
make_cfn_repo() {
    local _t
    _t="$(make_repo feature/leading-dash-cfn)"
    printf 'repos: []\n' > "${_t}/.pre-commit-config.yaml"
    commit_without_hooks "${_t}" .pre-commit-config.yaml > /dev/null
    mkdir -p "${_t}/-x"
    printf 'AWSTemplateFormatVersion: "2010-09-09"\nResources:\n  Topic:\n    Type: AWS::SNS::Topic\n' > "${_t}/-x/stack.yaml"
    git -C "${_t}" add -- -x/stack.yaml
    printf '%s' "${_t}"
}

@test "hook passes a staged CloudFormation template whose path starts with a dash to cfn-lint as a file" {
    local T _shim_dir
    T="$(make_cfn_repo)"
    _shim_dir="${BATS_TEST_TMPDIR}/shim"
    write_tool "${_shim_dir}" cfn-lint "printf '%s\\n' \"\$*\" >> '${BATS_TEST_TMPDIR}/cfn-lint-calls'"
    run_isolated "${T}" "${_shim_dir}:${TEST_PATH}" sh "${HOOK}" < /dev/null
    { [ "${status}" -eq 0 ] && grep -qxF -e "--include-checks I -- -x/stack.yaml" "${BATS_TEST_TMPDIR}/cfn-lint-calls" 2> /dev/null; } ||
        fail_with_run_output "${status}" "${output}" 0
}

@test "hook lints a valid staged CloudFormation template whose path starts with a dash with the real cfn-lint" {
    require_tools cfn-lint
    local T
    T="$(make_cfn_repo)"
    run_isolated "${T}" "${TEST_PATH}" sh "${HOOK}" < /dev/null
    { [ "${status}" -eq 0 ] && [[ "${output}" == *"running cfn-lint"* ]]; } ||
        fail_with_run_output "${status}" "${output}" 0
}
