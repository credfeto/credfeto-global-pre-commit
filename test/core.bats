#!/usr/bin/env bats
# Core pre-commit hook acceptance tests:
# branch protection, merge-commit guard, ignored-file guard, dotnet-tools.json guard.

load test_helper

# The helpers below read bats' ${status} and ${output} after their own
# run_hook, so they are defined before the first @test. shellcheck 0.11.0
# (super-linter) treats each @test as a subshell that assigns them, so a
# helper defined after any @test is reported as SC2030/SC2031.

# Stages $1 (a tool config file path relative to the repo root, such as
# .yamllint or .github/zizmor.yml; any parent directory is created) on a fresh
# repo on a feature branch and asserts the hook rejects it as a protected
# linter config, naming the file in its list of offending paths.
assert_linter_config_rejected() {
    local T
    T="$(make_repo feature/linter-config-test)"
    printf 'repos: []\n' > "${T}/.pre-commit-config.yaml"
    mkdir -p "${T}/$(dirname "$1")"
    printf '{}\n' > "${T}/$1"
    git -C "${T}" add .pre-commit-config.yaml "$1"
    run_hook "${T}"
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"Linter/style config files cannot be added"* ]] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"  $1"* ]] || fail_with_run_output "${status}" "${output}" 1
}

# Commits $2 (a file path relative to the repo root; any parent
# directory is created) to the repo $1 with an owner line naming the credfeto
# repo $3, sets $3 as the origin remote, then stages an edit to the file. The
# owner line starts with the comment marker $4 (default: #).
stage_owner_declared_edit() {
    local _marker="${4:-#}"
    git -C "$1" remote add origin "git@github.com:credfeto/$3.git"
    printf 'repos: []\n' > "$1/.pre-commit-config.yaml"
    git -C "$1" add .pre-commit-config.yaml
    mkdir -p "$1/$(dirname "$2")"
    printf '%s Maintain in repo: %s\n' "${_marker}" "$3" > "$1/$2"
    commit_without_hooks "$1" "$2"
    printf '%s Maintain in repo: %s\n\nEdited\n' "${_marker}" "$3" > "$1/$2"
    git -C "$1" add "$2"
}

# Runs the hook in the repo $1 and asserts the linter config guard rejects the
# staged change to every other argument (file paths relative to the repo root).
assert_linter_config_guard_rejects() {
    local _path
    run_hook "$1"
    shift
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"Linter/style config files cannot be added"* ]] || fail_with_run_output "${status}" "${output}" 1
    for _path in "$@"; do
        [[ "${output}" == *$'\n'"  ${_path}"$'\n'* ]] || fail_with_run_output "${status}" "${output}" 1
    done
}

# Runs the hook in the repo $1 and asserts the guard on files maintained in
# another repo rejects the staged change to the workflow or action file $2 (a
# path relative to the repo root).
assert_maintained_elsewhere_guard_rejects() {
    run_hook "$1"
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"Workflow/action files maintained in another repo cannot be added, changed, or deleted:"* ]] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *$'\n'"  $2"$'\n'* ]] || fail_with_run_output "${status}" "${output}" 1
}

# Stages a symlink $2 (a path relative to the root of the repo $1; any parent
# directory is created) holding the target text $3, replacing any file there.
# The target need not exist.
stage_link() {
    mkdir -p -- "$1/$(dirname -- "$2")"
    ln -sfn -- "$3" "$1/$2"
    git -C "$1" --literal-pathspecs add -- "$2"
}

# Creates a repo whose origin is some-service, commits two linter configs to
# it, .github/linters/owned.txt (owner line naming some-service) and
# .github/linters/foreign.txt (naming another repo), and prints its path. When
# $1 is given, a symlink of that name holding the target text $2 is committed
# too.
make_linked_config_repo() {
    local _t
    _t="$(make_repo feature/linked-linter-config-test)"
    git -C "${_t}" remote add origin "git@github.com:credfeto/some-service.git"
    printf 'repos: []\n' > "${_t}/.pre-commit-config.yaml"
    mkdir -p "${_t}/.github/linters"
    printf '# Maintain in repo: some-service\n' > "${_t}/.github/linters/owned.txt"
    printf '# Maintain in repo: funfair-server-template\n' > "${_t}/.github/linters/foreign.txt"
    git -C "${_t}" add .pre-commit-config.yaml
    [ "$#" -eq 0 ] || stage_link "${_t}" "$1" "$2"
    commit_without_hooks "${_t}" .github/linters
    printf '%s' "${_t}"
}

# Runs the hook in the repo $1 and asserts it allows the staged change.
assert_hook_allows() {
    run_hook "$1"
    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
}

# Asserts the linter config guard rejects an edit to $1 (a file path relative to
# the repo root) in the repo $2, even though the committed copy's owner line,
# which starts with the comment marker $3 (default: #), names that repo.
assert_owner_declared_edit_rejected() {
    local T
    T="$(make_repo feature/owner-declared-edit-test)"
    stage_owner_declared_edit "${T}" "$1" "$2" "${3:-#}"
    assert_linter_config_guard_rejects "${T}" "$1"
}

# Asserts the hook allows an edit to $1 (a file path relative to the repo
# root) in cs-template, when the committed copy carries an owner line.
assert_owner_declared_edit_allowed_in_cs_template() {
    local T
    T="$(make_repo feature/owner-declared-cs-template-edit-test)"
    stage_owner_declared_edit "${T}" "$1" cs-template
    run_hook "${T}"
    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
}

# Stages a new workflow file .github/workflows/$1 (a file name that is also a
# protected tool config name at the repo root or in .github/, such as
# zizmor.yml) on a fresh non-template repo on a feature branch and asserts the
# hook allows it, because the protection matches config paths, not file names.
assert_workflow_named_allowed() {
    local T
    T="$(make_repo feature/workflow-named-config-test)"
    git -C "${T}" remote add origin "git@github.com:credfeto/some-service.git"
    mkdir -p "${T}/.github/workflows"
    printf 'repos: []\n' > "${T}/.pre-commit-config.yaml"
    printf -- '---\nname: %s\n' "${1%.*}" > "${T}/.github/workflows/$1"
    git -C "${T}" add .pre-commit-config.yaml ".github/workflows/$1"
    run_hook "${T}"
    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
}

# ── nothing staged ────────────────────────────────────────────────────────────

@test "nothing staged exits non-zero" {
    local T
    T="$(make_repo)"
    run_hook "${T}"
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"nothing is staged; commit would be empty"* ]] || fail_with_run_output "${status}" "${output}" 1
}

@test "nothing staged is allowed when amending (issue #195: message-only amend of an unpushed commit)" {
    local T
    T="$(make_repo)"
    # Baseline commit made through a no-op hooksPath -- it only needs to
    # exist so there is a HEAD to (simulate) amending; the guard under test
    # is the one this bats invocation exercises via run_hook_as_amend below,
    # not this setup commit.
    mkdir -p "${T}/.no-hooks"
    git -C "${T}" config core.hooksPath "${T}/.no-hooks"
    printf 'repos: []\n' > "${T}/.pre-commit-config.yaml"
    git -C "${T}" add .pre-commit-config.yaml
    git -C "${T}" commit --quiet -m baseline
    run_hook_as_amend "${T}"
    [ "${status}" -eq 0 ]
}

# ── branch protection ─────────────────────────────────────────────────────────

@test "commit on main branch is rejected" {
    local T
    T="$(make_repo main)"
    printf 'hello\n' > "${T}/file.txt"
    git -C "${T}" add file.txt
    run_hook "${T}"
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"direct commits to main are not permitted"* ]] || fail_with_run_output "${status}" "${output}" 1
}

@test "commit on master branch is rejected" {
    local T
    T="$(make_repo master)"
    printf 'hello\n' > "${T}/file.txt"
    git -C "${T}" add file.txt
    run_hook "${T}"
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"direct commits to master are not permitted"* ]] || fail_with_run_output "${status}" "${output}" 1
}

# ── merge commit guard ────────────────────────────────────────────────────────

@test "merge commit is rejected" {
    local T
    T="$(make_repo feature/merge-test)"
    printf 'hello\n' > "${T}/file.txt"
    git -C "${T}" add file.txt
    printf 'deadbeef1234\n' > "${T}/.git/MERGE_HEAD"
    run_hook "${T}"
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"merge commits are not allowed"* ]] || fail_with_run_output "${status}" "${output}" 1
}

# ── ignored file guard ────────────────────────────────────────────────────────

# The ignore rule lives in a nested .gitignore: the linter config guard
# rejects any change to the root .gitignore before this guard runs.
@test "ignored tracked file is rejected" {
    local T
    T="$(make_repo feature/ignored-file-test)"
    printf 'repos: []\n' > "${T}/.pre-commit-config.yaml"
    mkdir -p "${T}/src"
    printf '*.secret\n' > "${T}/src/.gitignore"
    printf 'password=hunter2\n' > "${T}/src/config.secret"
    git -C "${T}" add .pre-commit-config.yaml src/.gitignore
    git -C "${T}" add -f src/config.secret
    run_hook "${T}"
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"Ignored files found in tracking:"* ]] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *$'\n  src/config.secret\n'* ]] || fail_with_run_output "${status}" "${output}" 1
}

# ── dotnet-tools.json guard ───────────────────────────────────────────────────

@test "dotnet-tools.json anywhere in repo is rejected" {
    local T
    T="$(make_repo feature/dotnet-tools-json-test)"
    printf 'repos: []\n' > "${T}/.pre-commit-config.yaml"
    printf '# test\n' > "${T}/README.md"
    mkdir -p "${T}/.config"
    printf '{}\n' > "${T}/.config/dotnet-tools.json"
    git -C "${T}" add .pre-commit-config.yaml README.md
    run_hook "${T}"
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"dotnet-tools.json found in repo"* ]] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *$'/.config/dotnet-tools.json\n'* ]] || fail_with_run_output "${status}" "${output}" 1
}

@test "clean commit without dotnet-tools.json passes" {
    local T
    T="$(make_repo feature/no-dotnet-tools-json-test)"
    printf 'repos: []\n' > "${T}/.pre-commit-config.yaml"
    printf '# test\n' > "${T}/README.md"
    git -C "${T}" add .pre-commit-config.yaml README.md
    run_hook "${T}"
    [ "${status}" -eq 0 ]
}

# A commit consisting solely of a renamed file whose content was also edited
# is reported by git as status R, not M. Regression for a bug where STAGED
# was computed with --diff-filter=ACM, excluding R, so such a commit made
# STAGED empty and the hook exited 0 before running any check below it,
# including this dotnet-tools.json guard.
@test "rename with content edit (no other staged changes) still runs checks" {
    local T
    T="$(make_repo feature/rename-with-edit-test)"
    mkdir -p "${T}/.no-hooks"
    git -C "${T}" config core.hooksPath "${T}/.no-hooks"
    printf 'repos: []\n' > "${T}/.pre-commit-config.yaml"
    printf 'line1\nline2\nline3\nline4\nline5\n' > "${T}/old.txt"
    git -C "${T}" add .pre-commit-config.yaml old.txt
    git -C "${T}" commit --quiet -m baseline

    mkdir -p "${T}/.config"
    printf '{}\n' > "${T}/.config/dotnet-tools.json"

    git -C "${T}" mv old.txt new.txt
    printf 'line1\nline2-edited\nline3\nline4\nline5\nline6\n' > "${T}/new.txt"
    git -C "${T}" add new.txt

    run_hook "${T}"
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"dotnet-tools.json found in repo"* ]] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *$'/.config/dotnet-tools.json\n'* ]] || fail_with_run_output "${status}" "${output}" 1
}

# ── linter config guard: .ai-instructions and ai/global/*.md ──────────────────

# The linter config guard rejects .ai-instructions and ai/global/*.md in every
# repo but cs-template before the template-only guard runs, and an owner line
# naming the repo does not get them past it. The template-only guard therefore
# never sees those files, so only the non-.md test below exercises it.
@test "editing an .ai-instructions that declares this non-template repo as its owner is rejected by the linter config guard" {
    assert_owner_declared_edit_rejected .ai-instructions some-service
}

@test "editing an ai/global/*.md that declares this non-template repo as its owner is rejected by the linter config guard" {
    assert_owner_declared_edit_rejected ai/global/test.md some-service
}

# These two repos are exempt from the template-only guard, so only the linter
# config guard protects the files there.
@test "editing an .ai-instructions that declares funfair-server-template as its owner is rejected there" {
    assert_owner_declared_edit_rejected .ai-instructions funfair-server-template
}

@test "editing a nested .ai-instructions that declares funfair-server-template as its owner is rejected there" {
    assert_owner_declared_edit_rejected docs/.ai-instructions funfair-server-template
}

@test "editing an ai/global/*.md that declares funfair-server-template as its owner is rejected there" {
    assert_owner_declared_edit_rejected ai/global/test.md funfair-server-template
}

@test "editing an .ai-instructions that declares funfair-treasury-reporting as its owner is rejected there" {
    assert_owner_declared_edit_rejected .ai-instructions funfair-treasury-reporting
}

@test "editing a nested .ai-instructions that declares funfair-treasury-reporting as its owner is rejected there" {
    assert_owner_declared_edit_rejected docs/.ai-instructions funfair-treasury-reporting
}

@test "editing an ai/global/*.md that declares funfair-treasury-reporting as its owner is rejected there" {
    assert_owner_declared_edit_rejected ai/global/test.md funfair-treasury-reporting
}

@test "editing an .ai-instructions that declares cs-template as its owner is allowed in cs-template" {
    assert_owner_declared_edit_allowed_in_cs_template .ai-instructions
}

@test "editing an ai/global/*.md that declares cs-template as its owner is allowed in cs-template" {
    assert_owner_declared_edit_allowed_in_cs_template ai/global/test.md
}

@test "changing ai/global/ in cs-template is allowed (whitelisted: it's the canonical source)" {
    local T
    T="$(make_repo feature/ai-global-cs-template-whitelist-test)"
    git -C "${T}" remote add origin "git@github.com:credfeto/cs-template.git"
    printf 'repos: []\n' > "${T}/.pre-commit-config.yaml"
    mkdir -p "${T}/ai/global"
    printf '# global\n' > "${T}/ai/global/test.md"
    git -C "${T}" add .pre-commit-config.yaml ai/global/test.md
    run_hook "${T}"
    [ "${status}" -eq 0 ]
}

@test "changing .ai-instructions in cs-template is allowed (whitelisted: it's the canonical source)" {
    local T
    T="$(make_repo feature/ai-instructions-cs-template-whitelist-test)"
    git -C "${T}" remote add origin "git@github.com:credfeto/cs-template.git"
    printf 'repos: []\n' > "${T}/.pre-commit-config.yaml"
    printf '# instructions\n' > "${T}/.ai-instructions"
    git -C "${T}" add .pre-commit-config.yaml .ai-instructions
    run_hook "${T}"
    [ "${status}" -eq 0 ]
}

# funfair-treasury-reporting is exempt from the template-only guard, so the
# linter config guard is the only one that rejects these two changes.
@test "changing .ai-instructions in funfair-treasury-reporting is rejected by the linter config guard (issue #186: protected in all repos now)" {
    local T
    T="$(make_repo feature/template-only-treasury-test)"
    git -C "${T}" remote add origin "git@github.com:funfair-tech/funfair-treasury-reporting.git"
    printf 'repos: []\n' > "${T}/.pre-commit-config.yaml"
    printf '# instructions\n' > "${T}/.ai-instructions"
    git -C "${T}" add .pre-commit-config.yaml .ai-instructions
    run_hook "${T}"
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"Linter/style config files cannot be added"* ]] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *$'\n  .ai-instructions\n'* ]] || fail_with_run_output "${status}" "${output}" 1
}

@test "changing ai/global/ in funfair-treasury-reporting is rejected by the linter config guard (issue #186: protected in all repos now)" {
    local T
    T="$(make_repo feature/template-only-treasury-global-test)"
    git -C "${T}" remote add origin "git@github.com:funfair-tech/funfair-treasury-reporting.git"
    printf 'repos: []\n' > "${T}/.pre-commit-config.yaml"
    mkdir -p "${T}/ai/global"
    printf '# global\n' > "${T}/ai/global/test.md"
    git -C "${T}" add .pre-commit-config.yaml ai/global/test.md
    run_hook "${T}"
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"Linter/style config files cannot be added"* ]] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *$'\n  ai/global/test.md\n'* ]] || fail_with_run_output "${status}" "${output}" 1
}

# ── template-only file protection ────────────────────────────────────────────

# A non-.md file under ai/global/ is not on the linter config guard's list,
# so it reaches the template-only guard.
@test "changing a non-.md file under ai/global/ in a non-template repo is rejected by the template-only guard" {
    local T
    T="$(make_repo feature/template-only-ai-global-non-md-test)"
    printf 'repos: []\n' > "${T}/.pre-commit-config.yaml"
    mkdir -p "${T}/ai/global"
    printf 'notes\n' > "${T}/ai/global/notes.txt"
    git -C "${T}" add .pre-commit-config.yaml ai/global/notes.txt
    run_hook "${T}"
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"Template-only files cannot be changed in this repository:"* ]] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *$'\n  ai/global/notes.txt\n'* ]] || fail_with_run_output "${status}" "${output}" 1
}

# ── linter/style config protection (all repos) ───────────────────────────────

@test "staging .shellcheckrc in non-hooks repo is rejected" {
    local T
    T="$(make_repo feature/shellcheckrc-nonhooks-test)"
    printf 'repos: []\n' > "${T}/.pre-commit-config.yaml"
    printf 'check-sourced=false\n' > "${T}/.shellcheckrc"
    git -C "${T}" add .pre-commit-config.yaml .shellcheckrc
    assert_linter_config_guard_rejects "${T}" .shellcheckrc
}

@test "staging release.rule-settings.json in non-hooks repo is rejected" {
    local T
    T="$(make_repo feature/release-rule-settings-nonhooks-test)"
    printf 'repos: []\n' > "${T}/.pre-commit-config.yaml"
    mkdir -p "${T}/src"
    printf '{}\n' > "${T}/src/release.rule-settings.json"
    git -C "${T}" add .pre-commit-config.yaml src/release.rule-settings.json
    assert_linter_config_guard_rejects "${T}" src/release.rule-settings.json
}

@test "staging pre-release.rule-settings.json in non-hooks repo is rejected" {
    local T
    T="$(make_repo feature/pre-release-rule-settings-nonhooks-test)"
    printf 'repos: []\n' > "${T}/.pre-commit-config.yaml"
    mkdir -p "${T}/src"
    printf '{}\n' > "${T}/src/pre-release.rule-settings.json"
    git -C "${T}" add .pre-commit-config.yaml src/pre-release.rule-settings.json
    assert_linter_config_guard_rejects "${T}" src/pre-release.rule-settings.json
}

# ── issue #186: .globalconfig and friends, now protected in ALL repos ────────

@test "staging .globalconfig in non-hooks repo is rejected" {
    local T
    T="$(make_repo feature/globalconfig-nonhooks-test)"
    printf 'repos: []\n' > "${T}/.pre-commit-config.yaml"
    printf '<GlobalConfig></GlobalConfig>\n' > "${T}/.globalconfig"
    git -C "${T}" add .pre-commit-config.yaml .globalconfig
    assert_linter_config_guard_rejects "${T}" .globalconfig
}

@test "modifying an already-committed .globalconfig in non-hooks repo is rejected (credfeto-database-source-generator#169 scenario)" {
    local T
    T="$(make_repo feature/globalconfig-modify-nonhooks-test)"
    # The baseline commit below must bypass the real hook (core.hooksPath) --
    # with this fix in place a .globalconfig could never be committed through
    # it in the first place, but the point of this test is what happens when
    # one is *already* tracked (e.g. from before this fix existed) and gets
    # modified in place, as in credfeto-database-source-generator#169.
    mkdir -p "${T}/.no-hooks"
    git -C "${T}" config core.hooksPath "${T}/.no-hooks"
    printf 'repos: []\n' > "${T}/.pre-commit-config.yaml"
    printf '<GlobalConfig>\n  <NoWarn>FFS0040=suggestion</NoWarn>\n</GlobalConfig>\n' > "${T}/.globalconfig"
    git -C "${T}" add .pre-commit-config.yaml .globalconfig
    git -C "${T}" commit --quiet -m baseline
    printf '<GlobalConfig>\n  <NoWarn>FFS0040=error</NoWarn>\n</GlobalConfig>\n' > "${T}/.globalconfig"
    git -C "${T}" add .globalconfig
    assert_linter_config_guard_rejects "${T}" .globalconfig
}

@test "staging a nested .globalconfig in non-hooks repo is rejected" {
    local T
    T="$(make_repo feature/globalconfig-nested-nonhooks-test)"
    printf 'repos: []\n' > "${T}/.pre-commit-config.yaml"
    mkdir -p "${T}/src"
    printf '<GlobalConfig></GlobalConfig>\n' > "${T}/src/.globalconfig"
    git -C "${T}" add .pre-commit-config.yaml src/.globalconfig
    assert_linter_config_guard_rejects "${T}" src/.globalconfig
}

@test "staging .globalconfig in hooks repo is still rejected" {
    local T
    T="$(make_repo feature/globalconfig-hooks-test)"
    printf 'repos: []\n' > "${T}/.pre-commit-config.yaml"
    printf '<GlobalConfig></GlobalConfig>\n' > "${T}/.globalconfig"
    git -C "${T}" add .pre-commit-config.yaml .globalconfig
    run_hook_as_hooks_repo "${T}"
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"Linter/style config files cannot be added"* ]] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *$'\n  .globalconfig\n'* ]] || fail_with_run_output "${status}" "${output}" 1
}

@test "staging global.json in non-hooks repo is now rejected" {
    local T
    T="$(make_repo feature/globaljson-nonhooks-test)"
    printf 'repos: []\n' > "${T}/.pre-commit-config.yaml"
    printf '{"sdk":{"version":"8.0.0"}}\n' > "${T}/global.json"
    git -C "${T}" add .pre-commit-config.yaml global.json
    assert_linter_config_guard_rejects "${T}" global.json
}

@test "staging .sqlfluff in non-hooks repo is now rejected" {
    local T
    T="$(make_repo feature/sqlfluff-nonhooks-test)"
    printf 'repos: []\n' > "${T}/.pre-commit-config.yaml"
    printf '[sqlfluff]\ndialect = tsql\n' > "${T}/.sqlfluff"
    git -C "${T}" add .pre-commit-config.yaml .sqlfluff
    assert_linter_config_guard_rejects "${T}" .sqlfluff
}

@test "staging .tsqllintrc in non-hooks repo is now rejected" {
    local T
    T="$(make_repo feature/tsqllintrc-nonhooks-test)"
    printf 'repos: []\n' > "${T}/.pre-commit-config.yaml"
    printf '{}\n' > "${T}/.tsqllintrc"
    git -C "${T}" add .pre-commit-config.yaml .tsqllintrc
    assert_linter_config_guard_rejects "${T}" .tsqllintrc
}

@test "staging Directory.Build.props in non-hooks repo is now rejected" {
    local T
    T="$(make_repo feature/directory-build-props-nonhooks-test)"
    printf 'repos: []\n' > "${T}/.pre-commit-config.yaml"
    printf '<Project></Project>\n' > "${T}/Directory.Build.props"
    git -C "${T}" add .pre-commit-config.yaml Directory.Build.props
    assert_linter_config_guard_rejects "${T}" Directory.Build.props
}

@test "staging Directory.Build.targets in non-hooks repo is rejected (issue #277)" {
    local T
    T="$(make_repo feature/dbt-root-nonhooks-test)"
    printf 'repos: []\n' > "${T}/.pre-commit-config.yaml"
    printf '<Project></Project>\n' > "${T}/Directory.Build.targets"
    git -C "${T}" add .pre-commit-config.yaml Directory.Build.targets
    assert_linter_config_guard_rejects "${T}" Directory.Build.targets
}

@test "staging src/Directory.Build.targets in non-hooks repo is rejected (issue #277)" {
    local T
    T="$(make_repo feature/dbt-src-nonhooks-test)"
    printf 'repos: []\n' > "${T}/.pre-commit-config.yaml"
    mkdir -p "${T}/src"
    printf '<Project></Project>\n' > "${T}/src/Directory.Build.targets"
    git -C "${T}" add .pre-commit-config.yaml src/Directory.Build.targets
    assert_linter_config_guard_rejects "${T}" src/Directory.Build.targets
}

@test "staging src/Directory.Build.props in non-hooks repo is rejected (issue #277)" {
    local T
    T="$(make_repo feature/dbp-src-nonhooks-test)"
    printf 'repos: []\n' > "${T}/.pre-commit-config.yaml"
    mkdir -p "${T}/src"
    printf '<Project></Project>\n' > "${T}/src/Directory.Build.props"
    git -C "${T}" add .pre-commit-config.yaml src/Directory.Build.props
    assert_linter_config_guard_rejects "${T}" src/Directory.Build.props
}

@test "staging src/.globalconfig in non-hooks repo is rejected (issue #277)" {
    local T
    T="$(make_repo feature/gc-src2-nonhooks-test)"
    printf 'repos: []\n' > "${T}/.pre-commit-config.yaml"
    mkdir -p "${T}/src"
    printf '<Project></Project>\n' > "${T}/src/.globalconfig"
    git -C "${T}" add .pre-commit-config.yaml src/.globalconfig
    assert_linter_config_guard_rejects "${T}" src/.globalconfig
}

@test "staging a file under .github/linters/ in non-hooks repo is now rejected" {
    local T
    T="$(make_repo feature/github-linters-nonhooks-test)"
    printf 'repos: []\n' > "${T}/.pre-commit-config.yaml"
    mkdir -p "${T}/.github/linters"
    printf 'rules: {}\n' > "${T}/.github/linters/.yamllint.yml"
    git -C "${T}" add .pre-commit-config.yaml .github/linters/.yamllint.yml
    assert_linter_config_guard_rejects "${T}" .github/linters/.yamllint.yml
}

@test "staging an unrelated dotfile that merely contains lint in its name passes (no broad wildcard, explicit names only)" {
    local T
    T="$(make_repo feature/unrelated-lint-named-file-test)"
    printf 'repos: []\n' > "${T}/.pre-commit-config.yaml"
    printf 'rules: {}\n' > "${T}/.foolint"
    git -C "${T}" add .pre-commit-config.yaml .foolint
    run_hook "${T}"
    [ "${status}" -eq 0 ]
}

@test "staging .checkov.yml in non-hooks repo is rejected" {
    assert_linter_config_rejected .checkov.yml
}

@test "staging .ansible-lint.yaml in non-hooks repo is rejected" {
    assert_linter_config_rejected .ansible-lint.yaml
}

@test "staging .cfnlintrc in non-hooks repo is rejected" {
    assert_linter_config_rejected .cfnlintrc
}

@test "staging .cfnlintrc.yaml in non-hooks repo is rejected" {
    assert_linter_config_rejected .cfnlintrc.yaml
}

@test "staging .yamllint in non-hooks repo is rejected" {
    assert_linter_config_rejected .yamllint
}

@test "staging .yamllint.yaml in non-hooks repo is rejected" {
    assert_linter_config_rejected .yamllint.yaml
}

@test "staging .golangci.yaml in non-hooks repo is rejected" {
    assert_linter_config_rejected .golangci.yaml
}

@test "staging .golangci.json in non-hooks repo is rejected" {
    assert_linter_config_rejected .golangci.json
}

@test "staging .golangci.toml in non-hooks repo is rejected" {
    assert_linter_config_rejected .golangci.toml
}

@test "staging .stylelintrc in non-hooks repo is rejected" {
    assert_linter_config_rejected .stylelintrc
}

@test "staging .stylelintrc.yml in non-hooks repo is rejected" {
    assert_linter_config_rejected .stylelintrc.yml
}

@test "staging .stylelintrc.yaml in non-hooks repo is rejected" {
    assert_linter_config_rejected .stylelintrc.yaml
}

@test "staging .textlintrc.json in non-hooks repo is rejected" {
    assert_linter_config_rejected .textlintrc.json
}

@test "staging .textlintrc.yml in non-hooks repo is rejected" {
    assert_linter_config_rejected .textlintrc.yml
}

@test "staging .textlintrc.yaml in non-hooks repo is rejected" {
    assert_linter_config_rejected .textlintrc.yaml
}

@test "staging .groovylintrc in non-hooks repo is rejected" {
    assert_linter_config_rejected .groovylintrc
}

@test "staging .groovylintrc.yml in non-hooks repo is rejected" {
    assert_linter_config_rejected .groovylintrc.yml
}

@test "staging .groovylintrc.yaml in non-hooks repo is rejected" {
    assert_linter_config_rejected .groovylintrc.yaml
}

@test "staging .csharpierrc.json in non-hooks repo is rejected" {
    assert_linter_config_rejected .csharpierrc.json
}

@test "staging .csharpierrc.yml in non-hooks repo is rejected" {
    assert_linter_config_rejected .csharpierrc.yml
}

@test "staging .csharpierrc.yaml in non-hooks repo is rejected" {
    assert_linter_config_rejected .csharpierrc.yaml
}

@test "staging .tflint.json in non-hooks repo is rejected" {
    assert_linter_config_rejected .tflint.json
}

# The hooks-repo guard covers only ai/local/*.md (tested below). .shellcheckrc
# and global.json are not on its list; the linter config guard rejects them in
# every repo, the hooks repo included, which is what these two tests check.
@test "staging .shellcheckrc in hooks repo is rejected by the linter config guard" {
    local T
    T="$(make_repo feature/shellcheckrc-protection-test)"
    printf 'repos: []\n' > "${T}/.pre-commit-config.yaml"
    printf 'check-sourced=false\n' > "${T}/.shellcheckrc"
    git -C "${T}" add .pre-commit-config.yaml .shellcheckrc
    run_hook_as_hooks_repo "${T}"
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"Linter/style config files cannot be added"* ]] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *$'\n  .shellcheckrc\n'* ]] || fail_with_run_output "${status}" "${output}" 1
}

@test "staging global.json in hooks repo is rejected by the linter config guard" {
    local T
    T="$(make_repo feature/hooks-repo-globaljson-test)"
    printf 'repos: []\n' > "${T}/.pre-commit-config.yaml"
    printf '{"sdk":{"version":"8.0.0"}}\n' > "${T}/global.json"
    git -C "${T}" add .pre-commit-config.yaml global.json
    run_hook_as_hooks_repo "${T}"
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"Linter/style config files cannot be added"* ]] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *$'\n  global.json\n'* ]] || fail_with_run_output "${status}" "${output}" 1
}

# ── hooks-repo protected file guard ──────────────────────────────────────────

@test "staging non-protected file in hooks repo passes" {
    local T
    T="$(make_repo feature/hooks-repo-non-protected-test)"
    printf 'repos: []\n' > "${T}/.pre-commit-config.yaml"
    printf '# Test\n' > "${T}/README.md"
    git -C "${T}" add .pre-commit-config.yaml README.md
    run_hook_as_hooks_repo "${T}"
    [ "${status}" -eq 0 ]
}

@test "staging ai/local/*.md in non-hooks repo passes (issue #186: the AI-memory workflow must keep working everywhere)" {
    local T
    T="$(make_repo feature/ai-local-nonhooks-test)"
    printf 'repos: []\n' > "${T}/.pre-commit-config.yaml"
    mkdir -p "${T}/ai/local"
    printf '# local notes\n' > "${T}/ai/local/notes.instructions.md"
    git -C "${T}" add .pre-commit-config.yaml ai/local/notes.instructions.md
    run_hook "${T}"
    [ "${status}" -eq 0 ]
}

@test "staging ai/local/*.md in hooks repo is rejected" {
    local T
    T="$(make_repo feature/ai-local-hooks-test)"
    printf 'repos: []\n' > "${T}/.pre-commit-config.yaml"
    mkdir -p "${T}/ai/local"
    printf '# local notes\n' > "${T}/ai/local/notes.instructions.md"
    git -C "${T}" add .pre-commit-config.yaml ai/local/notes.instructions.md
    run_hook_as_hooks_repo "${T}"
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"Protected files cannot be added or changed:"* ]] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *$'\n  ai/local/notes.instructions.md\n'* ]] || fail_with_run_output "${status}" "${output}" 1
}

# ── linter config guard: .gitignore and CONTRIBUTING.md ───────────────────────

@test "staging root .gitignore in non-hooks repo is rejected (issue #186 follow-up)" {
    local T
    T="$(make_repo feature/root-gitignore-nonhooks-test)"
    printf 'repos: []\n' > "${T}/.pre-commit-config.yaml"
    printf 'bin/\nobj/\n' > "${T}/.gitignore"
    git -C "${T}" add .pre-commit-config.yaml .gitignore
    assert_linter_config_guard_rejects "${T}" .gitignore
}

@test "staging a nested .gitignore in non-hooks repo passes (root-only)" {
    local T
    T="$(make_repo feature/nested-gitignore-nonhooks-test)"
    printf 'repos: []\n' > "${T}/.pre-commit-config.yaml"
    mkdir -p "${T}/src"
    printf 'bin/\nobj/\n' > "${T}/src/.gitignore"
    git -C "${T}" add .pre-commit-config.yaml src/.gitignore
    run_hook "${T}"
    [ "${status}" -eq 0 ]
}

@test "staging root CONTRIBUTING.md in non-cs-template repo is rejected" {
    local T
    T="$(make_repo feature/root-contributing-nonhooks-test)"
    printf 'repos: []\n' > "${T}/.pre-commit-config.yaml"
    printf '# Contributing\n' > "${T}/CONTRIBUTING.md"
    git -C "${T}" add .pre-commit-config.yaml CONTRIBUTING.md
    assert_linter_config_guard_rejects "${T}" CONTRIBUTING.md
}

@test "staging a nested CONTRIBUTING.md in non-cs-template repo is rejected (any depth)" {
    local T
    T="$(make_repo feature/nested-contributing-nonhooks-test)"
    printf 'repos: []\n' > "${T}/.pre-commit-config.yaml"
    mkdir -p "${T}/.github"
    printf '# Contributing\n' > "${T}/.github/CONTRIBUTING.md"
    git -C "${T}" add .pre-commit-config.yaml .github/CONTRIBUTING.md
    assert_linter_config_guard_rejects "${T}" .github/CONTRIBUTING.md
}

@test "staging CONTRIBUTING.md in hooks repo is rejected by the linter config guard" {
    local T
    T="$(make_repo feature/contributing-hooks-test)"
    printf 'repos: []\n' > "${T}/.pre-commit-config.yaml"
    printf '# Contributing\n' > "${T}/CONTRIBUTING.md"
    git -C "${T}" add .pre-commit-config.yaml CONTRIBUTING.md
    run_hook_as_hooks_repo "${T}"
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"Linter/style config files cannot be added"* ]] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *$'\n  CONTRIBUTING.md\n'* ]] || fail_with_run_output "${status}" "${output}" 1
}

@test "staging root CONTRIBUTING.md in cs-template passes (whitelisted)" {
    local T
    T="$(make_repo feature/root-contributing-cs-template-test)"
    git -C "${T}" remote add origin "git@github.com:credfeto/cs-template.git"
    printf 'repos: []\n' > "${T}/.pre-commit-config.yaml"
    printf '# Contributing\n' > "${T}/CONTRIBUTING.md"
    git -C "${T}" add .pre-commit-config.yaml CONTRIBUTING.md
    run_hook "${T}"
    [ "${status}" -eq 0 ]
}

@test "staging a nested CONTRIBUTING.md in cs-template passes (whitelisted at any depth)" {
    local T
    T="$(make_repo feature/nested-contributing-cs-template-test)"
    git -C "${T}" remote add origin "git@github.com:credfeto/cs-template.git"
    printf 'repos: []\n' > "${T}/.pre-commit-config.yaml"
    mkdir -p "${T}/.github"
    printf '# Contributing\n' > "${T}/.github/CONTRIBUTING.md"
    git -C "${T}" add .pre-commit-config.yaml .github/CONTRIBUTING.md
    run_hook "${T}"
    [ "${status}" -eq 0 ]
}

@test "editing a root CONTRIBUTING.md that declares this non-cs-template repo as its owner is rejected" {
    assert_owner_declared_edit_rejected CONTRIBUTING.md some-service
}

@test "editing a nested CONTRIBUTING.md that declares this non-cs-template repo as its owner is rejected" {
    assert_owner_declared_edit_rejected .github/CONTRIBUTING.md some-service
}

@test "editing a CONTRIBUTING.md that declares cs-template as its owner is allowed in cs-template" {
    assert_owner_declared_edit_allowed_in_cs_template CONTRIBUTING.md
}

@test "staging root .gitignore in cs-template is also rejected (no template exemption; unlike .ai-instructions/ai/global, it has no cs-template-authored canonical copy to protect)" {
    local T
    T="$(make_repo feature/root-gitignore-cs-template-test)"
    git -C "${T}" remote add origin "git@github.com:credfeto/cs-template.git"
    printf 'repos: []\n' > "${T}/.pre-commit-config.yaml"
    printf 'bin/\nobj/\n' > "${T}/.gitignore"
    git -C "${T}" add .pre-commit-config.yaml .gitignore
    assert_linter_config_guard_rejects "${T}" .gitignore
}

@test "staging root .gitignore in hooks repo is rejected by the linter config guard" {
    local T
    T="$(make_repo feature/root-gitignore-hooks-test)"
    printf 'repos: []\n' > "${T}/.pre-commit-config.yaml"
    printf 'bin/\nobj/\n' > "${T}/.gitignore"
    git -C "${T}" add .pre-commit-config.yaml .gitignore
    run_hook_as_hooks_repo "${T}"
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"Linter/style config files cannot be added"* ]] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *$'\n  .gitignore\n'* ]] || fail_with_run_output "${status}" "${output}" 1
}

# ── maintain-in-repo ownership (workflow/action files) ───────────────────────

@test "editing a workflow file maintained in this repo is allowed" {
    local T
    T="$(make_repo feature/maintain-own-workflow-test)"
    git -C "${T}" remote add origin "git@github.com:credfeto/example-repo.git"
    mkdir -p "${T}/.no-hooks" "${T}/.github/workflows"
    git -C "${T}" config core.hooksPath "${T}/.no-hooks"
    printf 'repos: []\n' > "${T}/.pre-commit-config.yaml"
    printf -- '---\n# Maintain in repo: example-repo\nname: test\n' > "${T}/.github/workflows/test.yml"
    git -C "${T}" add .pre-commit-config.yaml .github/workflows/test.yml
    git -C "${T}" commit --quiet -m baseline
    printf -- '---\n# Maintain in repo: example-repo\nname: test\non: push\n' > "${T}/.github/workflows/test.yml"
    git -C "${T}" add .github/workflows/test.yml
    run_hook "${T}"
    [ "${status}" -eq 0 ]
}

@test "editing a workflow file maintained in a different repo is rejected" {
    local T
    T="$(make_repo feature/maintain-other-workflow-test)"
    git -C "${T}" remote add origin "git@github.com:credfeto/attacker-repo.git"
    mkdir -p "${T}/.no-hooks" "${T}/.github/workflows"
    git -C "${T}" config core.hooksPath "${T}/.no-hooks"
    printf 'repos: []\n' > "${T}/.pre-commit-config.yaml"
    printf -- '---\n# Maintain in repo: owner-repo\nname: test\n' > "${T}/.github/workflows/test.yml"
    git -C "${T}" add .pre-commit-config.yaml .github/workflows/test.yml
    git -C "${T}" commit --quiet -m baseline
    printf -- '---\n# Maintain in repo: owner-repo\nname: test\non: push\n' > "${T}/.github/workflows/test.yml"
    git -C "${T}" add .github/workflows/test.yml
    assert_maintained_elsewhere_guard_rejects "${T}" .github/workflows/test.yml
}

@test "editing a workflow file whose // owner line names a different repo is rejected" {
    local T
    T="$(make_repo feature/maintain-other-workflow-slash-test)"
    stage_owner_declared_edit "${T}" .github/workflows/test.yml owner-repo //
    git -C "${T}" remote set-url origin "git@github.com:credfeto/attacker-repo.git"
    assert_maintained_elsewhere_guard_rejects "${T}" .github/workflows/test.yml
}

@test "rewriting the ownership comment to self-authorise in the same commit is still rejected" {
    local T
    T="$(make_repo feature/maintain-rewrite-attack-test)"
    git -C "${T}" remote add origin "git@github.com:credfeto/attacker-repo.git"
    mkdir -p "${T}/.no-hooks" "${T}/.github/workflows"
    git -C "${T}" config core.hooksPath "${T}/.no-hooks"
    printf 'repos: []\n' > "${T}/.pre-commit-config.yaml"
    printf -- '---\n# Maintain in repo: owner-repo\nname: test\n' > "${T}/.github/workflows/test.yml"
    git -C "${T}" add .pre-commit-config.yaml .github/workflows/test.yml
    git -C "${T}" commit --quiet -m baseline
    # Attempt to claim ownership by rewriting the comment in the same diff --
    # the check must still consult HEAD's (unmodified) declared owner.
    printf -- '---\n# Maintain in repo: attacker-repo\nname: test\n' > "${T}/.github/workflows/test.yml"
    git -C "${T}" add .github/workflows/test.yml
    assert_maintained_elsewhere_guard_rejects "${T}" .github/workflows/test.yml
}

@test "editing an action.yml maintained in a different repo is rejected" {
    local T
    T="$(make_repo feature/maintain-other-action-test)"
    git -C "${T}" remote add origin "git@github.com:credfeto/attacker-repo.git"
    mkdir -p "${T}/.no-hooks" "${T}/.github/actions/some-action"
    git -C "${T}" config core.hooksPath "${T}/.no-hooks"
    printf 'repos: []\n' > "${T}/.pre-commit-config.yaml"
    printf -- '---\n# Maintain in repo: owner-repo\nname: test\n' > "${T}/.github/actions/some-action/action.yml"
    git -C "${T}" add .pre-commit-config.yaml .github/actions/some-action/action.yml
    git -C "${T}" commit --quiet -m baseline
    printf -- '---\n# Maintain in repo: owner-repo\nname: test v2\n' > "${T}/.github/actions/some-action/action.yml"
    git -C "${T}" add .github/actions/some-action/action.yml
    assert_maintained_elsewhere_guard_rejects "${T}" .github/actions/some-action/action.yml
}

@test "deleting a workflow file maintained in a different repo is rejected" {
    local T
    T="$(make_repo feature/maintain-delete-test)"
    git -C "${T}" remote add origin "git@github.com:credfeto/attacker-repo.git"
    mkdir -p "${T}/.no-hooks" "${T}/.github/workflows"
    git -C "${T}" config core.hooksPath "${T}/.no-hooks"
    printf 'repos: []\n' > "${T}/.pre-commit-config.yaml"
    printf -- '---\n# Maintain in repo: owner-repo\nname: test\n' > "${T}/.github/workflows/test.yml"
    git -C "${T}" add .pre-commit-config.yaml .github/workflows/test.yml
    git -C "${T}" commit --quiet -m baseline
    git -C "${T}" rm --quiet .github/workflows/test.yml
    assert_maintained_elsewhere_guard_rejects "${T}" .github/workflows/test.yml
}

@test "editing a workflow file with no ownership comment is allowed from any repo" {
    local T
    T="$(make_repo feature/maintain-no-marker-test)"
    git -C "${T}" remote add origin "git@github.com:credfeto/some-repo.git"
    mkdir -p "${T}/.no-hooks" "${T}/.github/workflows"
    git -C "${T}" config core.hooksPath "${T}/.no-hooks"
    printf 'repos: []\n' > "${T}/.pre-commit-config.yaml"
    printf -- '---\nname: test\n' > "${T}/.github/workflows/test.yml"
    git -C "${T}" add .pre-commit-config.yaml .github/workflows/test.yml
    git -C "${T}" commit --quiet -m baseline
    printf -- '---\nname: test\non: push\n' > "${T}/.github/workflows/test.yml"
    git -C "${T}" add .github/workflows/test.yml
    run_hook "${T}"
    [ "${status}" -eq 0 ]
}

@test "adding a new workflow file in a template repo without self-declaring ownership is rejected" {
    local T
    T="$(make_repo feature/maintain-new-file-template-no-marker-test)"
    git -C "${T}" remote add origin "git@github.com:credfeto/example-server-template.git"
    mkdir -p "${T}/.github/workflows"
    printf 'repos: []\n' > "${T}/.pre-commit-config.yaml"
    printf -- '---\nname: test\n' > "${T}/.github/workflows/test.yml"
    git -C "${T}" add .pre-commit-config.yaml .github/workflows/test.yml
    assert_maintained_elsewhere_guard_rejects "${T}" .github/workflows/test.yml
}

@test "adding a new workflow file in a template repo that self-declares ownership is allowed" {
    local T
    T="$(make_repo feature/maintain-new-file-template-marker-test)"
    git -C "${T}" remote add origin "git@github.com:credfeto/example-server-template.git"
    mkdir -p "${T}/.github/workflows"
    printf 'repos: []\n' > "${T}/.pre-commit-config.yaml"
    printf -- '---\n# Maintain in repo: example-server-template\nname: test\n' > "${T}/.github/workflows/test.yml"
    git -C "${T}" add .pre-commit-config.yaml .github/workflows/test.yml
    run_hook "${T}"
    [ "${status}" -eq 0 ]
}

@test "adding a new workflow file in a template repo that self-declares ownership in a // owner line is allowed" {
    local T
    T="$(make_repo feature/maintain-new-file-template-slash-marker-test)"
    git -C "${T}" remote add origin "git@github.com:credfeto/example-server-template.git"
    mkdir -p "${T}/.github/workflows"
    printf 'repos: []\n' > "${T}/.pre-commit-config.yaml"
    printf -- '---\n// Maintain in repo: example-server-template\nname: test\n' > "${T}/.github/workflows/test.yml"
    git -C "${T}" add .pre-commit-config.yaml .github/workflows/test.yml
    run_hook "${T}"
    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
}

@test "adding a new workflow file in a non-template repo requires no ownership marker" {
    local T
    T="$(make_repo feature/maintain-new-file-nontemplate-test)"
    git -C "${T}" remote add origin "git@github.com:credfeto/some-service.git"
    mkdir -p "${T}/.github/workflows"
    printf 'repos: []\n' > "${T}/.pre-commit-config.yaml"
    printf -- '---\nname: test\n' > "${T}/.github/workflows/test.yml"
    git -C "${T}" add .pre-commit-config.yaml .github/workflows/test.yml
    run_hook "${T}"
    [ "${status}" -eq 0 ]
}

@test "a file outside .github/workflows and .github/actions with a maintain comment is not checked" {
    local T
    T="$(make_repo feature/maintain-unrelated-file-test)"
    git -C "${T}" remote add origin "git@github.com:credfeto/attacker-repo.git"
    mkdir -p "${T}/.no-hooks" "${T}/config"
    git -C "${T}" config core.hooksPath "${T}/.no-hooks"
    printf 'repos: []\n' > "${T}/.pre-commit-config.yaml"
    printf -- '# Maintain in repo: owner-repo\nkey: value\n' > "${T}/config/settings.yml"
    git -C "${T}" add .pre-commit-config.yaml config/settings.yml
    git -C "${T}" commit --quiet -m baseline
    printf -- '# Maintain in repo: owner-repo\nkey: changed\n' > "${T}/config/settings.yml"
    git -C "${T}" add config/settings.yml
    run_hook "${T}"
    [ "${status}" -eq 0 ]
}

# ── maintain-in-repo exemption for the always-blocked list (issue #186 follow-up) ──

@test "editing a protected file is allowed when this repo is the declared owner" {
    local T
    T="$(make_repo feature/maintain-exempt-shellcheckrc-test)"
    git -C "${T}" remote add origin "git@github.com:credfeto/example-server-template.git"
    mkdir -p "${T}/.no-hooks"
    git -C "${T}" config core.hooksPath "${T}/.no-hooks"
    printf 'repos: []\n' > "${T}/.pre-commit-config.yaml"
    printf -- '# Maintain in repo: example-server-template\ncheck-sourced=false\n' > "${T}/.shellcheckrc"
    git -C "${T}" add .pre-commit-config.yaml .shellcheckrc
    git -C "${T}" commit --quiet -m baseline
    printf -- '# Maintain in repo: example-server-template\ncheck-sourced=true\n' > "${T}/.shellcheckrc"
    git -C "${T}" add .shellcheckrc
    run_hook "${T}"
    [ "${status}" -eq 0 ]
}

@test "editing .globalconfig is still rejected when this repo is not the declared owner" {
    local T
    T="$(make_repo feature/maintain-not-exempt-globalconfig-test)"
    git -C "${T}" remote add origin "git@github.com:credfeto/some-consumer-repo.git"
    mkdir -p "${T}/.no-hooks"
    git -C "${T}" config core.hooksPath "${T}/.no-hooks"
    printf 'repos: []\n' > "${T}/.pre-commit-config.yaml"
    printf -- '# Maintain in repo: example-server-template\n<GlobalConfig></GlobalConfig>\n' > "${T}/.globalconfig"
    git -C "${T}" add .pre-commit-config.yaml .globalconfig
    git -C "${T}" commit --quiet -m baseline
    printf -- '# Maintain in repo: example-server-template\n<GlobalConfig>\n  <NoWarn>FFS0040=error</NoWarn>\n</GlobalConfig>\n' > "${T}/.globalconfig"
    git -C "${T}" add .globalconfig
    assert_linter_config_guard_rejects "${T}" .globalconfig
}

@test "rewriting .globalconfig's ownership comment to self-authorise in the same commit is still rejected" {
    local T
    T="$(make_repo feature/maintain-globalconfig-rewrite-attack-test)"
    git -C "${T}" remote add origin "git@github.com:credfeto/some-consumer-repo.git"
    mkdir -p "${T}/.no-hooks"
    git -C "${T}" config core.hooksPath "${T}/.no-hooks"
    printf 'repos: []\n' > "${T}/.pre-commit-config.yaml"
    printf -- '# Maintain in repo: example-server-template\n<GlobalConfig></GlobalConfig>\n' > "${T}/.globalconfig"
    git -C "${T}" add .pre-commit-config.yaml .globalconfig
    git -C "${T}" commit --quiet -m baseline
    printf -- '# Maintain in repo: some-consumer-repo\n<GlobalConfig></GlobalConfig>\n' > "${T}/.globalconfig"
    git -C "${T}" add .globalconfig
    assert_linter_config_guard_rejects "${T}" .globalconfig
}

# JavaScript has no # comment, so eslint.config.cjs names its owner in a //
# comment.
@test "editing .github/linters/eslint.config.cjs is allowed in the repo its // owner line names" {
    local T
    T="$(make_repo feature/slash-owner-line-test)"
    stage_owner_declared_edit "${T}" .github/linters/eslint.config.cjs funfair-server-template //
    run_hook "${T}"
    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
}

@test "editing .github/linters/eslint.config.cjs is rejected in a repo its // owner line does not name" {
    local T
    T="$(make_repo feature/slash-owner-line-other-repo-test)"
    stage_owner_declared_edit "${T}" .github/linters/eslint.config.cjs funfair-server-template //
    git -C "${T}" remote set-url origin "git@github.com:credfeto/some-service.git"
    assert_linter_config_guard_rejects "${T}" .github/linters/eslint.config.cjs
}

@test "an indented // owner line does not make a protected file editable" {
    assert_owner_declared_edit_rejected .github/linters/eslint.config.cjs funfair-server-template "  //"
}

@test "a // owner line does not make CONTRIBUTING.md editable in the repo it names" {
    assert_owner_declared_edit_rejected CONTRIBUTING.md some-service //
}

@test "a // owner line does not make .ai-instructions editable in the repo it names" {
    assert_owner_declared_edit_rejected .ai-instructions funfair-server-template //
}

@test "a // owner line does not make an ai/global/*.md editable in the repo it names" {
    assert_owner_declared_edit_rejected ai/global/test.md funfair-server-template //
}

# ── linter config guard: symlinks into .github/linters/ (issue #428) ──────────

# Symlinks into .github/linters/ (issue #428). tool.yml is not a name the guard
# lists, so only the link's target can make it protected.

@test "deleting a symlink into .github/linters/ is rejected" {
    local T
    T="$(make_linked_config_repo tool.yml .github/linters/foreign.txt)"
    git -C "${T}" rm --quiet tool.yml
    assert_linter_config_guard_rejects "${T}" tool.yml
}

@test "repointing a symlink out of .github/linters/ is rejected" {
    local T
    T="$(make_linked_config_repo tool.yml .github/linters/foreign.txt)"
    stage_link "${T}" tool.yml docs/relaxed.txt
    assert_linter_config_guard_rejects "${T}" tool.yml
}

@test "replacing a symlink into .github/linters/ with a regular file is rejected" {
    local T
    T="$(make_linked_config_repo tool.yml .github/linters/foreign.txt)"
    rm "${T}/tool.yml"
    printf 'rule: off\n' > "${T}/tool.yml"
    git -C "${T}" add tool.yml
    assert_linter_config_guard_rejects "${T}" tool.yml
}

@test "replacing a regular file with a symlink into .github/linters/ is rejected" {
    local T
    T="$(make_linked_config_repo)"
    printf 'rule: on\n' > "${T}/tool.yml"
    commit_without_hooks "${T}" tool.yml
    stage_link "${T}" tool.yml .github/linters/foreign.txt
    assert_linter_config_guard_rejects "${T}" tool.yml
}

@test "adding a symlink into .github/linters/ is rejected" {
    local T
    T="$(make_linked_config_repo)"
    stage_link "${T}" tool.yml .github/linters/foreign.txt
    assert_linter_config_guard_rejects "${T}" tool.yml
}

@test "adding a symlink into .github/linters/ as the first commit is rejected" {
    local T
    T="$(make_repo feature/linked-linter-config-first-commit-test)"
    stage_link "${T}" tool.yml .github/linters/foreign.txt
    assert_linter_config_guard_rejects "${T}" tool.yml
}

@test "renaming a symlink into .github/linters/ is rejected, naming both paths" {
    local T
    T="$(make_linked_config_repo tool.yml .github/linters/foreign.txt)"
    git -C "${T}" config diff.renames true
    git -C "${T}" mv tool.yml renamed.yml
    assert_linter_config_guard_rejects "${T}" tool.yml renamed.yml
}

@test "a symlink target is resolved from the link's own directory" {
    local T
    T="$(make_linked_config_repo)"
    stage_link "${T}" .github/tool.yml linters/foreign.txt
    stage_link "${T}" docs/tool.yml ../.github/linters/foreign.txt
    stage_link "${T}" docs/deep/tool.yml ../.././docs/..//.github/linters/foreign.txt
    assert_linter_config_guard_rejects "${T}" .github/tool.yml docs/tool.yml docs/deep/tool.yml
}

@test "a symlink to a missing .github/linters/ file, or to the folder itself, is rejected" {
    local T
    T="$(make_linked_config_repo)"
    stage_link "${T}" missing.yml .github/linters/missing.txt
    stage_link "${T}" folder .github/linters
    assert_linter_config_guard_rejects "${T}" missing.yml folder
}

@test "symlinks into .github/linters/ with unusual names are rejected" {
    local T
    local -a _links=(-tool.yml "my tool.yml" "*.yml" 'to\col.yml' tóol.yml)
    local _link
    T="$(make_linked_config_repo)"
    for _link in "${_links[@]}"; do
        stage_link "${T}" "${_link}" .github/linters/foreign.txt
    done
    assert_linter_config_guard_rejects "${T}" "${_links[@]}"
}

# Z.yml sorts between the two names holding a newline, so a hook that read the
# first newline as the end of a name would pair Z.yml with the wrong entry (the
# second newline shifts the pairs back). The target of the link in the
# directory with a newline in its name only resolves into the folder when that
# whole name counts as one directory.
@test "a newline in a file name does not hide a symlink into .github/linters/" {
    local T
    T="$(make_linked_config_repo)"
    printf 'note\n' > "${T}/!"$'\n'"note.txt"
    git -C "${T}" add -- "!"$'\n'"note.txt"
    stage_link "${T}" Z.yml .github/linters/foreign.txt
    stage_link "${T}" "a"$'\n'"b/tool.yml" ../.github/linters/foreign.txt
    assert_linter_config_guard_rejects "${T}" Z.yml "a?b/tool.yml"
}

@test "symlinks that do not resolve into .github/linters/ can be added and deleted" {
    local T
    T="$(make_linked_config_repo old.yml docs/notes.txt)"
    git -C "${T}" rm --quiet old.yml
    stage_link "${T}" plain.yml docs/notes.txt
    stage_link "${T}" similar.yml .github/linters-old/foreign.txt
    stage_link "${T}" back-out.yml .github/linters/../notes.txt
    stage_link "${T}" docs/nested.yml .github/linters/foreign.txt
    stage_link "${T}" absolute.yml /.github/linters/foreign.txt
    stage_link "${T}" outside.yml ../.github/linters/foreign.txt
    stage_link "${T}" docs/outside.yml ../../.github/linters/foreign.txt
    assert_hook_allows "${T}"
}

@test "a regular file holding the path of a .github/linters/ file is not a symlink into it" {
    local T
    T="$(make_linked_config_repo)"
    printf '.github/linters/foreign.txt' > "${T}/tool.yml"
    git -C "${T}" add tool.yml
    assert_hook_allows "${T}"
}

@test "the owner of a .github/linters/ file can add and delete symlinks to it" {
    local T
    T="$(make_linked_config_repo old.yml .github/linters/owned.txt)"
    git -C "${T}" rm --quiet old.yml
    stage_link "${T}" docs/new.yml ../.github/linters/owned.txt
    assert_hook_allows "${T}"
}

@test "the owner of a .github/linters/ file can repoint a symlink away from it" {
    local T
    T="$(make_linked_config_repo tool.yml .github/linters/owned.txt)"
    stage_link "${T}" tool.yml docs/notes.txt
    assert_hook_allows "${T}"
}

@test "repointing a symlink between an owned and an unowned .github/linters/ file is rejected either way" {
    local T
    T="$(make_linked_config_repo to-foreign.yml .github/linters/owned.txt)"
    stage_link "${T}" to-owned.yml .github/linters/foreign.txt
    commit_without_hooks "${T}" to-owned.yml
    stage_link "${T}" to-foreign.yml .github/linters/foreign.txt
    stage_link "${T}" to-owned.yml .github/linters/owned.txt
    assert_linter_config_guard_rejects "${T}" to-foreign.yml to-owned.yml
}

@test "an owner line added to a .github/linters/ file in the same commit does not free its symlink" {
    local T
    T="$(make_linked_config_repo tool.yml .github/linters/foreign.txt)"
    printf '# Maintain in repo: some-service\n' > "${T}/.github/linters/foreign.txt"
    git -C "${T}" add .github/linters/foreign.txt
    git -C "${T}" rm --quiet tool.yml
    assert_linter_config_guard_rejects "${T}" tool.yml
}

@test "a symlink whose own name is protected follows the owner line of its .github/linters/ target" {
    local T
    T="$(make_linked_config_repo .yamllint.yml .github/linters/owned.txt)"
    git -C "${T}" rm --quiet .yamllint.yml
    assert_hook_allows "${T}"
}

@test "replacing a protected regular file with a symlink to an owned .github/linters/ file is rejected" {
    local T
    T="$(make_linked_config_repo)"
    printf 'rules: {}\n' > "${T}/.yamllint.yml"
    commit_without_hooks "${T}" .yamllint.yml
    stage_link "${T}" .yamllint.yml .github/linters/owned.txt
    assert_linter_config_guard_rejects "${T}" .yamllint.yml
}

@test "a symlink to an owned .github/linters/ file does not make CONTRIBUTING.md editable" {
    local T
    T="$(make_linked_config_repo CONTRIBUTING.md .github/linters/owned.txt)"
    git -C "${T}" rm --quiet CONTRIBUTING.md
    assert_linter_config_guard_rejects "${T}" CONTRIBUTING.md
}

@test "a whitelisted name does not free a symlink to an unowned .github/linters/ file" {
    local T
    T="$(make_linked_config_repo CONTRIBUTING.md .github/linters/foreign.txt)"
    git -C "${T}" remote set-url origin "git@github.com:credfeto/cs-template.git"
    git -C "${T}" rm --quiet CONTRIBUTING.md
    assert_linter_config_guard_rejects "${T}" CONTRIBUTING.md
}

@test "--all-files allows a tracked symlink into .github/linters/ but still rejects a staged change to one" {
    local T
    T="$(make_linked_config_repo tool.yml .github/linters/foreign.txt)"
    run_hook_all_files "${T}"
    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
    git -C "${T}" rm --quiet tool.yml
    run_hook_all_files "${T}"
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"Linter/style config files cannot be added"* ]] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *$'\n'"  tool.yml"$'\n'* ]] || fail_with_run_output "${status}" "${output}" 1
}

# ── linter config guard: scanner configs, .gitattributes, .yamllint.yml ───────

@test "staging .gitleaks.toml in non-hooks repo is rejected" {
    assert_linter_config_rejected .gitleaks.toml
}

@test "staging .gitleaks (no extension) in non-hooks repo is allowed" {
    local T
    T="$(make_repo feature/gitleaks-no-extension-test)"
    printf 'repos: []\n' > "${T}/.pre-commit-config.yaml"
    printf '[allowlist]\n' > "${T}/.gitleaks"
    git -C "${T}" add .pre-commit-config.yaml .gitleaks
    run_hook "${T}"
    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
}

@test "staging zizmor.yml in non-hooks repo is rejected" {
    assert_linter_config_rejected zizmor.yml
}

@test "staging .github/zizmor.yml in non-hooks repo is rejected" {
    assert_linter_config_rejected .github/zizmor.yml
}

@test "adding a workflow named zizmor.yml in a non-template repo is allowed" {
    assert_workflow_named_allowed zizmor.yml
}

@test "staging zizmor.yaml in non-hooks repo is rejected" {
    assert_linter_config_rejected zizmor.yaml
}

@test "staging .github/zizmor.yaml in non-hooks repo is rejected" {
    assert_linter_config_rejected .github/zizmor.yaml
}

@test "adding a workflow named zizmor.yaml in a non-template repo is allowed" {
    assert_workflow_named_allowed zizmor.yaml
}

@test "staging .github/actionlint.yml in non-hooks repo is rejected" {
    assert_linter_config_rejected .github/actionlint.yml
}

@test "adding a workflow named actionlint.yml in a non-template repo is allowed" {
    assert_workflow_named_allowed actionlint.yml
}

@test "staging .github/actionlint.yaml in non-hooks repo is rejected" {
    assert_linter_config_rejected .github/actionlint.yaml
}

@test "adding a workflow named actionlint.yaml in a non-template repo is allowed" {
    assert_workflow_named_allowed actionlint.yaml
}

@test "staging trivy.yaml in non-hooks repo is rejected" {
    assert_linter_config_rejected trivy.yaml
}

@test "adding a workflow named trivy.yaml in a non-template repo is allowed" {
    assert_workflow_named_allowed trivy.yaml
}

@test "staging .gitattributes in non-hooks repo is rejected (was missing entirely)" {
    local T
    T="$(make_repo feature/gitattributes-nonhooks-test)"
    printf 'repos: []\n' > "${T}/.pre-commit-config.yaml"
    printf '* text=auto\n' > "${T}/.gitattributes"
    git -C "${T}" add .pre-commit-config.yaml .gitattributes
    assert_linter_config_guard_rejects "${T}" .gitattributes
}

@test "staging .yamllint.yml in non-hooks repo is rejected (was a pre-existing naming bug)" {
    local T
    T="$(make_repo feature/yamllint-nonhooks-test)"
    printf 'repos: []\n' > "${T}/.pre-commit-config.yaml"
    printf 'rules: {}\n' > "${T}/.yamllint.yml"
    git -C "${T}" add .pre-commit-config.yaml .yamllint.yml
    assert_linter_config_guard_rejects "${T}" .yamllint.yml
}

# ── clean commit ──────────────────────────────────────────────────────────────

@test "clean commit on feature branch passes" {
    local T
    T="$(make_repo feature/clean-test)"
    printf 'repos: []\n' > "${T}/.pre-commit-config.yaml"
    printf '# Test\n' > "${T}/README.md"
    git -C "${T}" add .pre-commit-config.yaml README.md
    run_hook "${T}"
    [ "${status}" -eq 0 ]
}
