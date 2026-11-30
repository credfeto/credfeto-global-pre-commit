#!/usr/bin/env bats
# check-ignored-files fails when a tracked file is matched by the ignore rules.
# Only files actually named .gitignore are exempt from the check; a file whose
# path merely contains ".gitignore" is checked like any other.

load test_helper

run_check_ignored_files() {
    run sh -c 'cd "$1" && sh "$2"' _ "$1" "${REPO_DIR}/src/scripts/check-ignored-files"
}

@test "check-ignored-files reports tracked ignored files whose path contains .gitignore but is not named it" {
    local T
    T="$(make_repo feature/check-ignored-gitignore-substring)"
    mkdir -p "${T}/docs" "${T}/templates"
    printf '*.md\n*.example\n' > "${T}/.gitignore"
    printf 'notes\n' > "${T}/docs/.gitignore-notes.md"
    printf 'example\n' > "${T}/templates/x.gitignore.example"
    git -C "${T}" add .gitignore
    git -C "${T}" add --force -- docs/.gitignore-notes.md templates/x.gitignore.example
    run_check_ignored_files "${T}"
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"  docs/.gitignore-notes.md"* ]]
    [[ "${output}" == *"  templates/x.gitignore.example"* ]]
}

@test "check-ignored-files still excludes tracked root and nested .gitignore files" {
    local T
    T="$(make_repo feature/check-ignored-gitignore-files)"
    mkdir -p "${T}/sub"
    printf '.gitignore\n' > "${T}/.gitignore"
    printf '*.log\n' > "${T}/sub/.gitignore"
    git -C "${T}" add --force -- .gitignore sub/.gitignore
    run_check_ignored_files "${T}"
    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
}
