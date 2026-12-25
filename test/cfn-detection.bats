#!/usr/bin/env bats
# src/hooks/pre-commit treats a staged .yaml, .yml, .json or .template file as
# a CloudFormation template, and hands it to cfn-lint, only when
# AWSTemplateFormatVersion is a top-level key: at column 0 in YAML, a quoted
# key in JSON. A file that merely mentions the name (in a comment, a string or
# a nested key) is not a template and must not reach cfn-lint.

load test_helper

# make_empty_config_repo <branch>
# Creates a repo with an empty pre-commit config committed as a baseline, and
# prints its path.
make_empty_config_repo() {
    local _t
    _t="$(make_repo "$1")"
    printf 'repos: []\n' > "${_t}/.pre-commit-config.yaml"
    commit_without_hooks "${_t}" .pre-commit-config.yaml > /dev/null
    printf '%s' "${_t}"
}

# run_hook_with_cfn_shim <repo> <file>...
# Stages <file>... (already written in <repo>) and runs the hook
# with a cfn-lint shim on PATH that records each call's arguments in
# $BATS_TEST_TMPDIR/cfn-lint-calls. Sets $status and $output via bats run.
run_hook_with_cfn_shim() {
    local _repo="$1" _shim_dir="${BATS_TEST_TMPDIR}/shim"
    shift
    git -C "${_repo}" add -- "$@"
    write_tool "${_shim_dir}" cfn-lint "printf '%s\\n' \"\$*\" >> '${BATS_TEST_TMPDIR}/cfn-lint-calls'"
    run_isolated "${_repo}" "${_shim_dir}:${TEST_PATH}" sh "${HOOK}" < /dev/null
}

# assert_cfn_linted <file>
# Fails unless the hook passed and called cfn-lint on <file>.
assert_cfn_linted() {
    { [ "${status}" -eq 0 ] && grep -qxF -e "--include-checks I -- $1" "${BATS_TEST_TMPDIR}/cfn-lint-calls" 2> /dev/null; } ||
        fail_with_run_output "${status}" "${output}" 0
}

# assert_cfn_not_run
# Fails unless the hook passed without detecting a template: cfn-lint (which
# is on PATH, so the step is not skipped for lack of it) was never called.
assert_cfn_not_run() {
    { [ "${status}" -eq 0 ] && [ ! -s "${BATS_TEST_TMPDIR}/cfn-lint-calls" ] && [[ "${output}" != *"running cfn-lint"* ]]; } ||
        fail_with_run_output "${status}" "${output}" 0
}

@test "hook lints a YAML file with a top-level AWSTemplateFormatVersion key as a CloudFormation template" {
    local T
    T="$(make_empty_config_repo feature/cfn-detection)"
    printf 'AWSTemplateFormatVersion: "2010-09-09"\nResources: {}\n' > "${T}/stack.yaml"
    run_hook_with_cfn_shim "${T}" stack.yaml
    assert_cfn_linted stack.yaml
}

@test "hook lints a YAML file with a quoted top-level AWSTemplateFormatVersion key as a CloudFormation template" {
    local T
    T="$(make_empty_config_repo feature/cfn-detection)"
    printf '"AWSTemplateFormatVersion": "2010-09-09"\nResources: {}\n' > "${T}/stack.yml"
    run_hook_with_cfn_shim "${T}" stack.yml
    assert_cfn_linted stack.yml
}

@test "hook lints a JSON file with an AWSTemplateFormatVersion key as a CloudFormation template" {
    local T
    T="$(make_empty_config_repo feature/cfn-detection)"
    printf '{\n    "AWSTemplateFormatVersion" : "2010-09-09",\n    "Resources": {}\n}\n' > "${T}/stack.json"
    run_hook_with_cfn_shim "${T}" stack.json
    assert_cfn_linted stack.json
}

@test "hook lints a .template file with a top-level AWSTemplateFormatVersion key in YAML or JSON form" {
    local T
    T="$(make_empty_config_repo feature/cfn-detection)"
    printf 'AWSTemplateFormatVersion: "2010-09-09"\nResources: {}\n' > "${T}/yaml-stack.template"
    printf '{\n    "AWSTemplateFormatVersion": "2010-09-09",\n    "Resources": {}\n}\n' > "${T}/json-stack.template"
    run_hook_with_cfn_shim "${T}" yaml-stack.template json-stack.template
    assert_cfn_linted yaml-stack.template
    assert_cfn_linted json-stack.template
}

@test "hook does not lint a YAML file whose AWSTemplateFormatVersion key is nested under another key" {
    local T
    T="$(make_empty_config_repo feature/cfn-detection)"
    printf 'settings:\n  AWSTemplateFormatVersion: "2010-09-09"\n' > "${T}/settings.yaml"
    run_hook_with_cfn_shim "${T}" settings.yaml
    assert_cfn_not_run
}

@test "hook does not lint a YAML file that mentions AWSTemplateFormatVersion only in a comment" {
    local T
    T="$(make_empty_config_repo feature/cfn-detection)"
    printf '# AWSTemplateFormatVersion: is the CloudFormation marker\nname: example\n' > "${T}/notes.yml"
    run_hook_with_cfn_shim "${T}" notes.yml
    assert_cfn_not_run
}

# The shape that first hit this: a composite action whose file selector names
# the key inside a block scalar and a quoted string.
@test "hook does not lint a YAML file that mentions AWSTemplateFormatVersion only in a string" {
    local T
    T="$(make_empty_config_repo feature/cfn-detection)"
    mkdir -p "${T}/tools"
    printf 'name: "Select templates"\ndescription: "Files holding AWSTemplateFormatVersion: are templates"\ninputs:\n  patterns:\n    default: |\n      AWSTemplateFormatVersion\n' > "${T}/tools/select.yml"
    run_hook_with_cfn_shim "${T}" tools/select.yml
    assert_cfn_not_run
}

@test "hook does not lint a JSON file that mentions AWSTemplateFormatVersion only in a string value" {
    local T
    T="$(make_empty_config_repo feature/cfn-detection)"
    printf '{\n    "description": "AWSTemplateFormatVersion"\n}\n' > "${T}/config.json"
    run_hook_with_cfn_shim "${T}" config.json
    assert_cfn_not_run
}
