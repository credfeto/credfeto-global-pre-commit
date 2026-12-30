#!/usr/bin/env bats
# Acceptance tests for src/scripts/check-no-em-dashes and its step in
# src/hooks/pre-commit: no em dash (U+2014) or en dash (U+2013) on a line the
# commit adds, or anywhere in a tracked file with --all-files, following the
# rules of the pull request check-no-em-dashes action.
#
# The dashes are written as octal escapes of their UTF-8 bytes, which bash
# expands the same in every locale, so this file holds no dash itself.

load test_helper

CHECK_NO_EM_DASHES="${REPO_DIR}/src/scripts/check-no-em-dashes"
EM=$'\342\200\224'
EN=$'\342\200\223'

# run_check <cwd> [NAME=value ...] [--all-files]
# Runs check-no-em-dashes from <cwd> with any NAME=value assignments added to
# its environment. Sets $status and $output.
run_check() {
    local _cwd="$1"
    shift
    local _env=()
    while [ "$#" -gt 0 ] && [[ "$1" == *=* ]]; do
        _env+=("$1")
        shift
    done
    # shellcheck disable=SC2016 # intentionally literal; expanded by the inner sh, not here
    run env "${_env[@]}" sh -c 'cd "$1" && shift && sh "$@"' _ "${_cwd}" "${CHECK_NO_EM_DASHES}" "$@"
}

# expect_violations <output> <file:line>...
# Fails unless the reported violations, in order, are exactly the given ones.
expect_violations() {
    local _output="$1"
    shift
    local _expected _actual
    _expected="$(printf '  %s\n' "$@")"
    _actual="$(printf '%s\n' "${_output}" | grep '^  ' || true)"
    [ "${_actual}" = "${_expected}" ] ||
        fail_test "expected violations:
${_expected}
got:
${_actual}"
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

# The locale helpers below read bats' ${status} and ${output} after their own
# run_check, so they are defined before the first @test. shellcheck treats
# each @test as a subshell that assigns them, so a helper defined after any
# @test is reported as SC2030/SC2031.

# check_finds_dashes_in_locale <NAME=value>...
# Runs both modes with the given locale settings on the same fixture and
# fails unless each finds the em dash and the en dash.
check_finds_dashes_in_locale() {
    local T
    T="$(make_repo feature/dashes-locale)"
    printf 'old %s\n' "${EM}" > "${T}/committed.md"
    commit_without_hooks "${T}" committed.md > /dev/null
    printf 'new %s\nand %s\n' "${EM}" "${EN}" > "${T}/staged.md"
    git -C "${T}" add -- staged.md
    run_check "${T}" "$@"
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    expect_violations "${output}" staged.md:1 staged.md:2
    run_check "${T}" "$@" --all-files
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    expect_violations "${output}" committed.md:1 staged.md:1 staged.md:2
}

# require_locale <name>
# Skips the test unless the system has the named locale installed.
require_locale() {
    locale -a 2> /dev/null | sed 's/utf8$/UTF-8/' | grep -qxF "$1" || skip "locale $1 is not installed"
}

# ── src/scripts/check-no-em-dashes: commit mode ──────────────────────────────

@test "check-no-em-dashes rejects an em dash on an added line and reports file:line" {
    local T
    T="$(make_repo feature/dashes-em)"
    mkdir -p "${T}/docs" "${T}/sub"
    printf 'first\nsecond %s here\nthird\n' "${EM}" > "${T}/docs/notes.md"
    git -C "${T}" add -- docs/notes.md
    # Run from a subdirectory: the names must still be repo-root-relative.
    run_check "${T}/sub"
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"Found 1 em or en dash(es)"* ]]
    expect_violations "${output}" docs/notes.md:2
}

@test "check-no-em-dashes rejects an en dash on an added line" {
    local T
    T="$(make_repo feature/dashes-en)"
    printf 'pages 1%s3\n' "${EN}" > "${T}/range.txt"
    git -C "${T}" add -- range.txt
    run_check "${T}"
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    expect_violations "${output}" range.txt:1
}

@test "check-no-em-dashes reports every added dash in file then line order" {
    local T
    T="$(make_repo feature/dashes-order)"
    printf 'a %s\nplain\nb %s and %s\n' "${EM}" "${EN}" "${EM}" > "${T}/b.txt"
    printf 'plain\n%s\n' "${EN}" > "${T}/a.txt"
    git -C "${T}" add -- a.txt b.txt
    run_check "${T}"
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"Found 3 em or en dash(es)"* ]]
    expect_violations "${output}" a.txt:2 b.txt:1 b.txt:3
}

@test "check-no-em-dashes passes staged files that hold no dash" {
    local T
    T="$(make_repo feature/dashes-clean)"
    printf 'plain - hyphen, and some UTF-8: caf\303\251 \342\200\230quoted\342\200\231\n' > "${T}/plain.md"
    git -C "${T}" add -- plain.md
    run_check "${T}"
    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
}

@test "check-no-em-dashes ignores a dash already committed on a line the commit does not touch" {
    local T
    T="$(make_repo feature/dashes-untouched)"
    printf 'old %s line\nkeep\nlast\n' "${EM}" > "${T}/notes.md"
    commit_without_hooks "${T}" notes.md > /dev/null
    printf 'old %s line\nkeep\nlast changed\n' "${EM}" > "${T}/notes.md"
    git -C "${T}" add -- notes.md
    run_check "${T}"
    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
}

@test "check-no-em-dashes numbers an added dash by its line in the staged file" {
    local T
    T="$(make_repo feature/dashes-line-number)"
    printf 'old %s line\none\ntwo\nthree\n' "${EM}" > "${T}/notes.md"
    commit_without_hooks "${T}" notes.md > /dev/null
    printf 'old %s line\none\nnew %s\ntwo\nthree\nend %s\n' "${EM}" "${EN}" "${EM}" > "${T}/notes.md"
    git -C "${T}" add -- notes.md
    run_check "${T}"
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    expect_violations "${output}" notes.md:3 notes.md:6
}

@test "check-no-em-dashes checks the staged copy, not the working tree" {
    local T
    T="$(make_repo feature/dashes-staged-copy)"
    printf 'staged %s\n' "${EM}" > "${T}/staged.md"
    printf 'clean\n' > "${T}/worktree.md"
    git -C "${T}" add -- staged.md worktree.md
    printf 'fixed but not staged\n' > "${T}/staged.md"
    printf 'unstaged %s\n' "${EM}" > "${T}/worktree.md"
    run_check "${T}"
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    expect_violations "${output}" staged.md:1
}

@test "check-no-em-dashes ignores a staged deletion of a file holding a dash" {
    local T
    T="$(make_repo feature/dashes-deletion)"
    printf 'old %s\n' "${EM}" > "${T}/gone.md"
    printf 'plain\n' > "${T}/plain.md"
    commit_without_hooks "${T}" . > /dev/null
    git -C "${T}" rm --quiet -- gone.md
    printf 'changed\n' > "${T}/plain.md"
    git -C "${T}" add -- plain.md
    run_check "${T}"
    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
}

@test "check-no-em-dashes reports every dash of a renamed file under its new name" {
    local T
    T="$(make_repo feature/dashes-rename)"
    printf 'old %s\nplain\n' "${EM}" > "${T}/before.md"
    commit_without_hooks "${T}" before.md > /dev/null
    git -C "${T}" mv -- before.md after.md
    run_check "${T}"
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    expect_violations "${output}" after.md:1
}

@test "check-no-em-dashes skips ai/global/ only at the repository root" {
    local T
    T="$(make_repo feature/dashes-ai-global)"
    mkdir -p "${T}/ai/global" "${T}/ai/local" "${T}/docs/ai/global"
    printf 'synced %s\n' "${EM}" > "${T}/ai/global/rules.md"
    printf 'local %s\n' "${EM}" > "${T}/ai/local/rules.md"
    printf 'nested %s\n' "${EM}" > "${T}/docs/ai/global/rules.md"
    git -C "${T}" add -- ai docs
    run_check "${T}"
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    expect_violations "${output}" ai/local/rules.md:1 docs/ai/global/rules.md:1
}

@test "check-no-em-dashes checks the root CHANGELOG.md only above its first released heading" {
    local T
    T="$(make_repo feature/dashes-changelog)"
    mkdir -p "${T}/docs"
    printf '# Changelog\n\n## [Unreleased]\n### Added\n- plain\n\n## [1.0.0] - 2020-01-01\n### Added\n- plain\n' > "${T}/CHANGELOG.md"
    printf '## [1.0.0]\n- plain\n' > "${T}/docs/CHANGELOG.md"
    commit_without_hooks "${T}" . > /dev/null
    printf '# Changelog\n\n## [Unreleased]\n### Added\n- new %s\n- plain\n\n## [1.0.0] - 2020-01-01\n### Added\n- old %s\n- plain\n' "${EM}" "${EN}" > "${T}/CHANGELOG.md"
    printf '## [1.0.0]\n- nested %s\n- plain\n' "${EM}" > "${T}/docs/CHANGELOG.md"
    git -C "${T}" add -- CHANGELOG.md docs/CHANGELOG.md
    run_check "${T}"
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    expect_violations "${output}" CHANGELOG.md:5 docs/CHANGELOG.md:2
}

@test "check-no-em-dashes treats an Unreleased heading in any case as unreleased" {
    local T
    T="$(make_repo feature/dashes-changelog-case)"
    printf '# Changelog\n## [unreleased]\n- new %s\n## [0.1.0]\n- old %s\n' "${EM}" "${EM}" > "${T}/CHANGELOG.md"
    git -C "${T}" add -- CHANGELOG.md
    run_check "${T}"
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    expect_violations "${output}" CHANGELOG.md:3
}

@test "check-no-em-dashes skips a file with a NUL byte, even one past git's binary heuristic" {
    local T
    T="$(make_repo feature/dashes-binary)"
    printf 'dash %s\n' "${EM}" > "${T}/late-nul.dat"
    head -c 9000 /dev/zero | tr '\000' 'x' >> "${T}/late-nul.dat"
    printf '\000\n' >> "${T}/late-nul.dat"
    printf '\000 %s\n' "${EM}" > "${T}/early-nul.dat"
    git -C "${T}" add -- late-nul.dat early-nul.dat
    run_check "${T}"
    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
}

@test "check-no-em-dashes checks a text file that .gitattributes marks binary" {
    local T
    T="$(make_repo feature/dashes-binary-attribute)"
    printf '*.txt binary\n' > "${T}/.gitattributes"
    printf 'plain\nmarked %s\n' "${EM}" > "${T}/marked.txt"
    git -C "${T}" add -- .gitattributes marked.txt
    run_check "${T}"
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    expect_violations "${output}" marked.txt:2
}

@test "check-no-em-dashes skips a symlink whose target holds a dash" {
    local T
    T="$(make_repo feature/dashes-symlink)"
    ln -s "target${EM}name" "${T}/link"
    git -C "${T}" add -- link
    run_check "${T}"
    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
}

@test "check-no-em-dashes finds a dash on a CRLF line and among invalid UTF-8 bytes" {
    local T
    T="$(make_repo feature/dashes-bytes)"
    printf 'one\r\ntwo %s\r\n' "${EM}" > "${T}/crlf.txt"
    printf '\377\376 %s \300\n' "${EN}" > "${T}/latin.txt"
    git -C "${T}" add -- crlf.txt latin.txt
    run_check "${T}"
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    expect_violations "${output}" crlf.txt:2 latin.txt:1
}

@test "check-no-em-dashes handles names with spaces, a leading dash and glob characters" {
    local T
    T="$(make_repo feature/dashes-names)"
    printf 'a %s\n' "${EM}" > "${T}/with space.md"
    printf 'b %s\n' "${EM}" > "${T}/-leading.md"
    printf 'c %s\n' "${EM}" > "${T}/star*.md"
    printf 'plain\n' > "${T}/starry.md"
    git -C "${T}" add -- "with space.md" -leading.md "star*.md" starry.md
    run_check "${T}"
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    expect_violations "${output}" -leading.md:1 "star*.md:1" "with space.md:1"
}

# ── src/scripts/check-no-em-dashes: --all-files ──────────────────────────────

@test "check-no-em-dashes --all-files reports every dash in every tracked file" {
    local T
    T="$(make_repo feature/dashes-all-files)"
    mkdir -p "${T}/ai/global" "${T}/dir"
    printf '# Changelog\n## [Unreleased]\n- new %s\n## [1.0.0]\n- old %s\n' "${EM}" "${EM}" > "${T}/CHANGELOG.md"
    printf 'synced %s\n' "${EM}" > "${T}/ai/global/rules.md"
    printf 'plain\nold %s\nplain\nold %s\n' "${EN}" "${EM}" > "${T}/dir/old.md"
    printf 'plain\n' > "${T}/plain.md"
    ln -s "target${EM}name" "${T}/link"
    commit_without_hooks "${T}" . > /dev/null
    printf 'untracked %s\n' "${EM}" > "${T}/untracked.md"
    run_check "${T}" --all-files
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    expect_violations "${output}" CHANGELOG.md:3 dir/old.md:2 dir/old.md:4
}

@test "check-no-em-dashes --all-files checks the working tree copy of a tracked file" {
    local T
    T="$(make_repo feature/dashes-all-files-worktree)"
    printf 'plain\n' > "${T}/notes.md"
    commit_without_hooks "${T}" notes.md > /dev/null
    printf 'plain\nedited %s\n' "${EM}" > "${T}/notes.md"
    run_check "${T}" --all-files
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    expect_violations "${output}" notes.md:2
}

@test "check-no-em-dashes --all-files passes when no tracked file holds a dash" {
    local T
    T="$(make_repo feature/dashes-all-files-clean)"
    printf 'plain - hyphen\n' > "${T}/plain.md"
    commit_without_hooks "${T}" . > /dev/null
    run_check "${T}" --all-files
    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
}

@test "this repository holds no em or en dash outside ai/global/" {
    git -C "${REPO_DIR}" rev-parse --git-dir > /dev/null 2>&1 || skip "REPO_DIR is not a git checkout"
    run_check "${REPO_DIR}" --all-files
    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
}

# ── src/scripts/check-no-em-dashes: unknown argument ─────────────────────────

@test "check-no-em-dashes rejects an unknown argument" {
    local T
    T="$(make_repo feature/dashes-bad-arg)"
    run_check "${T}" --bogus
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"unknown argument: --bogus"* ]]
}

# ── Locale independence ──────────────────────────────────────────────────────

@test "check-no-em-dashes finds dashes under LC_ALL=C" {
    check_finds_dashes_in_locale LC_ALL=C LANG=C
}

@test "check-no-em-dashes finds dashes under LC_ALL=C.UTF-8" {
    require_tools locale
    require_locale C.UTF-8
    check_finds_dashes_in_locale LC_ALL=C.UTF-8 LANG=C.UTF-8
}

@test "check-no-em-dashes finds dashes under LANG=C.UTF-8 with LC_ALL empty" {
    require_tools locale
    require_locale C.UTF-8
    check_finds_dashes_in_locale LC_ALL= LANG=C.UTF-8
}

@test "check-no-em-dashes finds dashes under LC_ALL=en_US.UTF-8" {
    require_tools locale
    require_locale en_US.UTF-8
    check_finds_dashes_in_locale LC_ALL=en_US.UTF-8 LANG=en_US.UTF-8
}

# ── src/hooks/pre-commit ─────────────────────────────────────────────────────

@test "hook rejects a commit that adds an em dash and names file:line" {
    local T
    T="$(make_empty_config_repo feature/dashes-hook)"
    printf 'plain\nnew %s\n' "${EM}" > "${T}/notes.md"
    git -C "${T}" add -- notes.md
    run_hook "${T}"
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"  notes.md:2"* ]]
    [[ "${output}" == *"em dashes (U+2014) and en dashes (U+2013) are not allowed"* ]]
}

@test "hook passes a commit that edits another line of a file holding an old dash" {
    local T
    T="$(make_empty_config_repo feature/dashes-hook-untouched)"
    printf 'old %s\nplain\n' "${EM}" > "${T}/notes.md"
    commit_without_hooks "${T}" notes.md > /dev/null
    printf 'old %s\nplain edited\n' "${EM}" > "${T}/notes.md"
    git -C "${T}" add -- notes.md
    run_hook "${T}"
    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
}

@test "hook --all-files rejects a tracked file holding an en dash" {
    local T
    T="$(make_empty_config_repo feature/dashes-hook-all-files)"
    printf 'old %s\n' "${EN}" > "${T}/notes.md"
    commit_without_hooks "${T}" notes.md > /dev/null
    run_isolated "${T}" "${TEST_PATH}" sh "${HOOK}" --all-files
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"  notes.md:1"* ]]
    [[ "${output}" == *"em dashes (U+2014) and en dashes (U+2013) are not allowed"* ]]
}
