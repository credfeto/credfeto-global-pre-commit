#!/usr/bin/env bats
# Acceptance tests for src/scripts/verify-install: every language: system hook
# in the pre-commit config must name, as the first word of its entry, an
# executable file on PATH with src/scripts searched first. Each problem is
# listed and the script exits non-zero; entries containing "/" and hooks of any
# other language are not checked.
#
# Never depends on the host's tools: the script is copied into a temp tree
# beside a test config, and PATH holds only stand-in tools and the host's awk
# and dirname, which the script itself runs.

load test_helper

bats_require_minimum_version 1.5.0

setup() {
    STAGE="${BATS_TEST_TMPDIR}/stage"
    STAGE_SCRIPTS="${STAGE}/src/scripts"
    TOOLS="${BATS_TEST_TMPDIR}/tools"
    HOST_TOOLS="${BATS_TEST_TMPDIR}/host-tools"
    CONFIG="${STAGE}/src/.pre-commit-config.yaml"
    mkdir -p "${STAGE_SCRIPTS}" "${TOOLS}" "${HOST_TOOLS}"

    cp "${REPO_DIR}/src/scripts/verify-install" "${STAGE_SCRIPTS}/verify-install"
    link_host_tool awk "${HOST_TOOLS}"
    link_host_tool dirname "${HOST_TOOLS}"
}

# write_config <yaml>
# Writes the staged pre-commit config.
write_config() {
    printf '%s\n' "$1" > "${CONFIG}"
}

run_verify_install() {
    run env PATH="${TOOLS}:${HOST_TOOLS}" "${STAGE_SCRIPTS}/verify-install"
}

TWO_HOOKS_CONFIG='repos:
  - repo: local
    hooks:
      - id: shellcheck
        name: shellcheck
        entry: run-shellcheck
        language: system
        types: [shell]

      - id: yamllint
        name: yamllint
        entry: yamllint
        language: system'

@test "passes when every hook's command is an executable wrapper or tool" {
    write_config "${TWO_HOOKS_CONFIG}"
    write_tool "${STAGE_SCRIPTS}" run-shellcheck
    write_tool "${TOOLS}" yamllint

    run_verify_install

    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
    [[ "${output}" == *"All 2 system hook commands resolve to executables"* ]]
}

@test "fails naming the hook and wrapper when a wrapper is deleted but its entry kept" {
    write_config "${TWO_HOOKS_CONFIG}"
    write_tool "${TOOLS}" yamllint

    run_verify_install

    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"hook shellcheck: run-shellcheck not found on PATH"* ]]
}

@test "fails naming the hook when its wrapper is not executable" {
    write_config "${TWO_HOOKS_CONFIG}"
    write_tool "${STAGE_SCRIPTS}" run-shellcheck
    chmod 0644 "${STAGE_SCRIPTS}/run-shellcheck"
    write_tool "${TOOLS}" yamllint

    run_verify_install

    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"hook shellcheck: run-shellcheck is not executable"* ]]
}

@test "accepts an executable later on PATH when an earlier match is not executable" {
    write_config "${TWO_HOOKS_CONFIG}"
    write_tool "${STAGE_SCRIPTS}" run-shellcheck
    chmod 0644 "${STAGE_SCRIPTS}/run-shellcheck"
    write_tool "${TOOLS}" run-shellcheck
    write_tool "${TOOLS}" yamllint

    run_verify_install

    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
}

@test "passes when a wrapper and the hook that ran it are both removed" {
    write_config 'repos:
  - repo: local
    hooks:
      - id: yamllint
        name: yamllint
        entry: yamllint
        language: system'
    write_tool "${TOOLS}" yamllint

    run_verify_install

    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
    [[ "${output}" == *"All 1 system hook commands resolve to executables"* ]]
}

@test "fails naming the hook and tool when an external tool is missing" {
    write_config "${TWO_HOOKS_CONFIG}"
    write_tool "${STAGE_SCRIPTS}" run-shellcheck

    run_verify_install

    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"hook yamllint: yamllint not found on PATH"* ]]
}

@test "lists every hook that cannot run" {
    write_config "${TWO_HOOKS_CONFIG}"

    run_verify_install

    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"hook shellcheck: run-shellcheck not found on PATH"* ]]
    [[ "${output}" == *"hook yamllint: yamllint not found on PATH"* ]]
}

@test "checks only the first word of an entry with arguments or a folded block" {
    write_config "repos:
  - repo: local
    hooks:
      - id: trufflehog
        name: TruffleHog
        entry: >-
          trufflehog git file://.
          --since-commit HEAD
        language: system
        pass_filenames: false

      - id: dotenv-linter
        name: dotenv-linter
        entry: dotenv-linter check
        language: system

      - id: quoted
        name: quoted
        entry: \"quoted-tool --flag\"
        language: system"
    write_tool "${TOOLS}" trufflehog
    write_tool "${TOOLS}" dotenv-linter

    run_verify_install

    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"hook quoted: quoted-tool not found on PATH"* ]]
    [[ "${output}" != *"hook trufflehog"* ]]
    [[ "${output}" != *"hook dotenv-linter"* ]]
}

@test "skips an entry that is a path" {
    write_config 'repos:
  - repo: local
    hooks:
      - id: by-path
        name: by-path
        entry: ./missing/tool
        language: system

      - id: yamllint
        name: yamllint
        entry: yamllint
        language: system'
    write_tool "${TOOLS}" yamllint

    run_verify_install

    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
    [[ "${output}" == *"All 1 system hook commands resolve to executables"* ]]
}

@test "ignores hooks that are not language: system" {
    write_config 'repos:
  - repo: local
    hooks:
      - id: managed
        name: managed
        entry: missing-managed-tool
        language: python

      - id: yamllint
        name: yamllint
        entry: yamllint
        language: system'
    write_tool "${TOOLS}" yamllint

    run_verify_install

    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
}

@test "fails when the config has no language: system hooks" {
    write_config 'repos: []'

    run_verify_install

    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"No language: system hooks found in"* ]]
}

@test "fails naming the config when it is missing" {
    run_verify_install

    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"Pre-commit config not found: "*".pre-commit-config.yaml"* ]]
}

@test "finds the real config's wrappers in src/scripts and names its missing external tools" {
    cp "${REPO_DIR}/src/.pre-commit-config.yaml" "${CONFIG}"
    cp -R "${REPO_DIR}/src/scripts/." "${STAGE_SCRIPTS}/"

    run_verify_install

    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    local _hook
    # Sort order: the order the hooks appear in src/.pre-commit-config.yaml
    for _hook in shellcheck shellcheck-libraries check-compose-volumes check-msbuild-path-separator check-zone-files zizmor pylint stylelint eslint bats; do
        [[ "${output}" != *"hook ${_hook}:"* ]] || fail_with_run_output "${status}" "${output}" "no problem for ${_hook}"
    done
    [[ "${output}" == *"hook trufflehog: trufflehog not found on PATH"* ]]
    [[ "${output}" == *"hook ansible-lint: ansible-lint not found on PATH"* ]]
    [[ "${output}" == *"hook dotenv-linter: dotenv-linter not found on PATH"* ]]
    [[ "${output}" == *"hook trivy: trivy not found on PATH"* ]]
    [[ "${output}" == *"hook check-merge-conflict: check-merge-conflict not found on PATH"* ]]
}
