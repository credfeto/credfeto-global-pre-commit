#!/usr/bin/env bats
# Acceptance tests for renaming a protected file away: every guard in the
# pre-commit hook must see the old name of a staged rename, not only the new.

load test_helper

# Commits $2 (a file path relative to the repo root; any parent directory is
# created) with the content $4 to the repo $1, then stages a rename of it to
# $3. Rename detection is turned on explicitly, so a caller's own git config
# cannot turn it off and hide the old name's absence from the diff.
stage_rename() {
    git -C "$1" config diff.renames true
    printf 'repos: []\n' > "$1/.pre-commit-config.yaml"
    git -C "$1" add .pre-commit-config.yaml
    mkdir -p "$1/$(dirname "$2")" "$1/$(dirname "$3")"
    printf '%s\n' "$4" > "$1/$2"
    commit_without_hooks "$1" "$2"
    git -C "$1" mv "$2" "$3"
}

# Asserts the last hook run was rejected with the guard heading $1, listing
# the old path $2. Reads ${status} and ${output} as run_hook set them.
assert_rename_rejected() {
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"$1"* ]] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *$'\n'"  $2"$'\n'* ]] || fail_with_run_output "${status}" "${output}" 1
}

@test "renaming CONTRIBUTING.md away is rejected by the linter config guard" {
    local T
    T="$(make_repo feature/rename-contributing-test)"
    stage_rename "${T}" CONTRIBUTING.md other.md '# Contributing'
    run_hook "${T}"
    assert_rename_rejected "Linter/style config files cannot be added, changed, or deleted:" CONTRIBUTING.md
}

@test "renaming a file out of .github/linters/ is rejected by the linter config guard" {
    local T
    T="$(make_repo feature/rename-linters-folder-test)"
    stage_rename "${T}" .github/linters/custom.txt docs/custom.txt 'rule: on'
    run_hook "${T}"
    assert_rename_rejected "Linter/style config files cannot be added, changed, or deleted:" .github/linters/custom.txt
}

@test "renaming CONTRIBUTING.md away in cs-template is allowed (whitelisted)" {
    local T
    T="$(make_repo feature/rename-contributing-cs-template-test)"
    git -C "${T}" remote add origin "git@github.com:credfeto/cs-template.git"
    stage_rename "${T}" CONTRIBUTING.md other.md '# Contributing'
    run_hook "${T}"
    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
}

@test "renaming a workflow maintained in a different repo is rejected" {
    local T
    T="$(make_repo feature/rename-other-workflow-test)"
    git -C "${T}" remote add origin "git@github.com:credfeto/some-service.git"
    stage_rename "${T}" .github/workflows/test.yml .github/workflows/renamed.yml $'---\n# Maintain in repo: owner-repo\nname: test'
    run_hook "${T}"
    assert_rename_rejected "Workflow/action files maintained in another repo cannot be added, changed, or deleted:" .github/workflows/test.yml
}

@test "renaming an ai/local/*.md away in hooks repo is rejected" {
    local T
    T="$(make_repo feature/rename-ai-local-hooks-test)"
    stage_rename "${T}" ai/local/notes.instructions.md docs/notes.md '# local notes'
    run_hook_as_hooks_repo "${T}"
    assert_rename_rejected "Protected files cannot be added or changed:" ai/local/notes.instructions.md
}

# A non-.md file, because the linter config guard rejects ai/global/*.md
# before the template-only guard runs.
@test "renaming a non-.md file out of ai/global/ is rejected by the template-only guard" {
    local T
    T="$(make_repo feature/rename-ai-global-test)"
    stage_rename "${T}" ai/global/notes.txt docs/notes.txt 'notes'
    run_hook "${T}"
    assert_rename_rejected "Template-only files cannot be changed in this repository:" ai/global/notes.txt
}

@test "a commit holding only a rename of an unprotected file is allowed" {
    local T
    T="$(make_repo feature/rename-unprotected-test)"
    stage_rename "${T}" notes.txt docs/notes.txt 'notes'
    run_hook "${T}"
    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
}
