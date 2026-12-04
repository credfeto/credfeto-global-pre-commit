#!/usr/bin/env bats
# Acceptance tests for src/scripts/check-changelog:
# - lints staged CHANGELOG.md files via `dotnet changelog --lint`
# - in *-template repos, additionally rejects any CHANGELOG.md entries
#
# `dotnet changelog` is a local dotnet tool resolved by walking up the cwd
# from the repo under test; bats repos live under a tmp tree with no such
# ancestor manifest, so these tests run against a fake `dotnet` on PATH
# rather than the real tool (see fake_dotnet_path below).

load test_helper

CHECK_CHANGELOG="${REPO_DIR}/src/scripts/check-changelog"

# The exact blank skeleton `dotnet changelog` writes for a brand new file:
# used both as the fake tool's canned output and as a valid staged fixture.
PRISTINE_CHANGELOG='# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]
### Security
### Added
### Fixed
### Changed
### Deprecated
### Removed
### Deployment Changes
<!--
Releases that have at least been deployed to staging, BUT NOT necessarily released to live.  Changes should be moved from [Unreleased] into here as they are merged into the appropriate release branch
-->
## [0.0.0] - Project created'

# Installs a fake `dotnet` at "$1/dotnet" that understands just enough of
# `tool list` and the `changelog` subcommand to drive check-changelog:
#   - `tool list` reports credfeto.changelog.cmd as installed
#   - `changelog --lint -f FILE` always reports success (lint correctness is
#     a pre-existing, separately covered concern, not under test here)
#   - `changelog -f FILE -a ... -m ...` writes FILE to the pristine blank
#     skeleton, mirroring what the real tool produces for a fresh file, but
#     only when FILE does not already exist; like the real tool, it errors
#     against an existing (even empty) file instead of overwriting it. This
#     is what catches a regression to pre-creating the reference file (e.g.
#     `mktemp` on a bare path) before the first `-a` call.
#   - `changelog -f FILE -r ... -m ...` and `--lint --fix` are no-ops, since
#     starting from the pristine skeleton they have nothing to do
#   - when FAKE_DOTNET_FAIL_ADD=1 is set in the environment, the `-a` call
#     instead prints a distinctive stderr line and exits 1 without writing
#     FILE, simulating a real-tool failure (e.g. the #219 root cause) so
#     tests can assert that check-changelog surfaces it
fake_dotnet_path() {
    local _bin="$1"
    mkdir -p "${_bin}"
    printf '%s\n' "${PRISTINE_CHANGELOG}" > "${_bin}/pristine.md"
    cat > "${_bin}/dotnet" <<'FAKE_DOTNET_EOF'
#!/bin/sh
DIR="$(cd "$(dirname "$0")" && pwd)"
if [ "$1" = "tool" ] && [ "$2" = "list" ]; then
    printf 'Package Id               Version  Commands   Manifest\n'
    printf 'credfeto.changelog.cmd   1.0.0    changelog  /fake\n'
    exit 0
fi
if [ "$1" = "changelog" ]; then
    shift
    FILE=""
    ADD=0
    LINT=0
    FIX=0
    while [ $# -gt 0 ]; do
        case "$1" in
            -f) FILE="$2"; shift 2 ;;
            -a) ADD=1; shift 2 ;;
            -r) shift 2 ;;
            -m) shift 2 ;;
            --lint) LINT=1; shift ;;
            --fix) FIX=1; shift ;;
            *) shift ;;
        esac
    done
    if [ "$ADD" -eq 1 ] && [ -n "$FILE" ]; then
        if [ "${FAKE_DOTNET_FAIL_ADD:-0}" -eq 1 ]; then
            echo "ERROR: __FAKE_DOTNET_FAIL_ADD__ Could not find [Unreleased] section of file" >&2
            exit 1
        fi
        if [ -e "$FILE" ]; then
            echo "ERROR: Could not find [Unreleased] section of file" >&2
            exit 1
        fi
        cp "$DIR/pristine.md" "$FILE"
        exit 0
    fi
    if [ "$LINT" -eq 1 ]; then
        # FAKE_DOTNET_FIX_APPENDS lets a test simulate --fix actually
        # modifying the file, to verify the caller re-stages the result.
        if [ "$FIX" -eq 1 ] && [ "${FAKE_DOTNET_FIX_APPENDS:-0}" -eq 1 ] && [ -n "$FILE" ]; then
            printf '\n<!-- fixed-by-fake-dotnet -->\n' >> "$FILE"
        fi
        printf 'Changelog is valid\n'
        exit 0
    fi
    exit 0
fi
exit 1
FAKE_DOTNET_EOF
    chmod +x "${_bin}/dotnet"
}

# Runs check-changelog inside "$1" with the fake dotnet from "$2" prepended
# to TEST_PATH, passing any further arguments on to check-changelog. Sets
# $status and $output via bats run.
run_check_changelog() {
    local _repo="$1" _fake_bin="$2"
    shift 2
    run bash -c 'cd "$1" && env PATH="$2:$3" sh "${@:4}"' \
        _ "${_repo}" "${_fake_bin}" "${TEST_PATH}" "${CHECK_CHANGELOG}" "$@"
}

# Same as run_check_changelog, but passes --all-files: targets every tracked
# CHANGELOG.md (git ls-files) instead of only staged ones, and runs
# --lint --fix, staging any change (see src/scripts/check-changelog).
run_check_changelog_all_files() {
    run_check_changelog "$1" "$2" --all-files
}

setup() {
    FAKE_BIN="${BATS_TEST_TMPDIR}/fake_bin"
    fake_dotnet_path "${FAKE_BIN}"
}

# ── nothing staged ────────────────────────────────────────────────────────────

@test "no staged CHANGELOG.md passes" {
    local T
    T="$(make_repo feature/changelog-none-test)"
    printf 'hello\n' > "${T}/file.txt"
    git -C "${T}" add file.txt
    run_check_changelog "${T}" "${FAKE_BIN}"
    [ "${status}" -eq 0 ]
}

# ── template repos: blank enforcement ─────────────────────────────────────────

@test "blank CHANGELOG.md in a *-template repo passes" {
    local T
    T="$(make_repo feature/changelog-template-blank-test)"
    git -C "${T}" remote add origin "git@github.com:credfeto/cs-template.git"
    printf '%s\n' "${PRISTINE_CHANGELOG}" > "${T}/CHANGELOG.md"
    git -C "${T}" add CHANGELOG.md
    run_check_changelog "${T}" "${FAKE_BIN}"
    [ "${status}" -eq 0 ]
}

@test "CHANGELOG.md with an entry in a *-template repo is rejected" {
    local T
    T="$(make_repo feature/changelog-template-entry-test)"
    git -C "${T}" remote add origin "git@github.com:credfeto/cs-template.git"
    printf '%s\n' "${PRISTINE_CHANGELOG}" \
        | sed 's/^### Added$/### Added\n- Add a new feature/' \
        > "${T}/CHANGELOG.md"
    git -C "${T}" add CHANGELOG.md
    run_check_changelog "${T}" "${FAKE_BIN}"
    [ "${status}" -eq 1 ]
    [[ "${output}" == *"must keep CHANGELOG.md blank"* ]]
}

@test "CHANGELOG.md with a release entry in a *-template repo is rejected" {
    local T
    T="$(make_repo feature/changelog-template-release-entry-test)"
    git -C "${T}" remote add origin "git@github.com:funfair-tech/funfair-server-template.git"
    printf '%s\n' "${PRISTINE_CHANGELOG}" \
        | sed 's/^## \[0.0.0\] - Project created$/## [1.0.0] - 2026-01-01\n### Fixed\n- Fixed a bug\n\n## [0.0.0] - Project created/' \
        > "${T}/CHANGELOG.md"
    git -C "${T}" add CHANGELOG.md
    run_check_changelog "${T}" "${FAKE_BIN}"
    [ "${status}" -eq 1 ]
    [[ "${output}" == *"must keep CHANGELOG.md blank"* ]]
}

@test "differing preamble wording and version number in a *-template repo still passes" {
    local T
    T="$(make_repo feature/changelog-template-preamble-test)"
    git -C "${T}" remote add origin "git@github.com:credfeto/cs-template.git"
    cat > "${T}/CHANGELOG.md" <<'CHANGELOG_EOF'
# Changelog
All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

<!--
Please ADD ALL Changes to the UNRELEASED SECTION and not a specific release
-->

## [Unreleased]
### Security
### Added
### Fixed
### Changed
### Deprecated
### Removed
### Deployment Changes
<!--
Releases that have at least been deployed to staging, BUT NOT necessarily released to live.  Changes should be moved from [Unreleased] into here as they are merged into the appropriate release branch
-->
## [1.0.0] - Project created
CHANGELOG_EOF
    git -C "${T}" add CHANGELOG.md
    run_check_changelog "${T}" "${FAKE_BIN}"
    [ "${status}" -eq 0 ]
}

@test "reference blank changelog is generated even though the fake dotnet errors on an existing file (regression guard for #219)" {
    local T
    T="$(make_repo feature/changelog-template-reference-generation-test)"
    git -C "${T}" remote add origin "git@github.com:credfeto/cs-template.git"
    printf '%s\n' "${PRISTINE_CHANGELOG}" > "${T}/CHANGELOG.md"
    git -C "${T}" add CHANGELOG.md
    run_check_changelog "${T}" "${FAKE_BIN}"
    [ "${status}" -eq 0 ]
    [[ "${output}" != *"could not generate reference blank changelog"* ]]
}

@test "reference generation failure surfaces the underlying dotnet changelog error (regression guard for #221)" {
    local T
    T="$(make_repo feature/changelog-template-reference-failure-test)"
    git -C "${T}" remote add origin "git@github.com:credfeto/cs-template.git"
    printf '%s\n' "${PRISTINE_CHANGELOG}" > "${T}/CHANGELOG.md"
    git -C "${T}" add CHANGELOG.md
    export FAKE_DOTNET_FAIL_ADD=1
    run_check_changelog "${T}" "${FAKE_BIN}"
    unset FAKE_DOTNET_FAIL_ADD
    [ "${status}" -eq 1 ]
    [[ "${output}" == *"could not generate reference blank changelog"* ]]
    [[ "${output}" == *"__FAKE_DOTNET_FAIL_ADD__"* ]]
    [[ "${output}" == *"exit 1"* ]]
}

@test "CHANGELOG.md with entries in a non-template repo passes (blank check does not apply)" {
    local T
    T="$(make_repo feature/changelog-nontemplate-entry-test)"
    git -C "${T}" remote add origin "git@github.com:credfeto/credfeto-global-pre-commit.git"
    printf '%s\n' "${PRISTINE_CHANGELOG}" \
        | sed 's/^### Added$/### Added\n- Add a new feature/' \
        > "${T}/CHANGELOG.md"
    git -C "${T}" add CHANGELOG.md
    run_check_changelog "${T}" "${FAKE_BIN}"
    [ "${status}" -eq 0 ]
}

# ── all-files mode ────────────────────────────────────────────────────────────

@test "default mode skips a tracked but unstaged CHANGELOG.md (nothing to lint)" {
    local T
    T="$(make_repo feature/changelog-allfiles-default-skips-test)"
    printf '%s\n' "${PRISTINE_CHANGELOG}" > "${T}/CHANGELOG.md"
    git -C "${T}" add CHANGELOG.md
    git -C "${T}" commit --quiet --no-verify -m seed
    run_check_changelog "${T}" "${FAKE_BIN}"
    [ "${status}" -eq 0 ]
    [[ "${output}" != *"Linting"* ]]
}

@test "all-files mode lints a tracked but unstaged CHANGELOG.md" {
    local T
    T="$(make_repo feature/changelog-allfiles-lints-test)"
    printf '%s\n' "${PRISTINE_CHANGELOG}" > "${T}/CHANGELOG.md"
    git -C "${T}" add CHANGELOG.md
    git -C "${T}" commit --quiet --no-verify -m seed
    run_check_changelog_all_files "${T}" "${FAKE_BIN}"
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"Linting"* ]]
}

@test "all-files mode fixes and stages a tracked but unstaged CHANGELOG.md" {
    local T
    T="$(make_repo feature/changelog-allfiles-fixes-and-stages-test)"
    printf '%s\n' "${PRISTINE_CHANGELOG}" > "${T}/CHANGELOG.md"
    git -C "${T}" add CHANGELOG.md
    git -C "${T}" commit --quiet --no-verify -m seed
    export FAKE_DOTNET_FIX_APPENDS=1
    run_check_changelog_all_files "${T}" "${FAKE_BIN}"
    unset FAKE_DOTNET_FIX_APPENDS
    [ "${status}" -eq 0 ]
    run git -C "${T}" diff --cached --name-only
    [[ "${output}" == *"CHANGELOG.md"* ]]
}

@test "all-files mode fixes and stages a CHANGELOG.md whose path starts with a dash" {
    local T
    T="$(make_repo feature/changelog-allfiles-dash-path-test)"
    mkdir -p "${T}/-docs"
    printf '%s\n' "${PRISTINE_CHANGELOG}" > "${T}/-docs/CHANGELOG.md"
    git -C "${T}" add -- -docs/CHANGELOG.md
    git -C "${T}" commit --quiet --no-verify -m seed
    FAKE_DOTNET_FIX_APPENDS=1 run_check_changelog_all_files "${T}" "${FAKE_BIN}" < /dev/null
    [ "${status}" -eq 0 ]
    run git -C "${T}" show ":-docs/CHANGELOG.md"
    [[ "${output}" == *"fixed-by-fake-dotnet"* ]]
}

@test "blank CHANGELOG.md whose path starts with a dash in a *-template repo passes" {
    local T
    T="$(make_repo feature/changelog-template-dash-path-test)"
    git -C "${T}" remote add origin "git@github.com:credfeto/cs-template.git"
    mkdir -p "${T}/-docs"
    printf '%s\n' "${PRISTINE_CHANGELOG}" > "${T}/-docs/CHANGELOG.md"
    git -C "${T}" add -- -docs/CHANGELOG.md
    run_check_changelog "${T}" "${FAKE_BIN}" < /dev/null
    [ "${status}" -eq 0 ]
}

@test "all-files mode runs the *-template blank-check against an unstaged CHANGELOG.md" {
    local T
    T="$(make_repo feature/changelog-allfiles-template-blank-test)"
    git -C "${T}" remote add origin "git@github.com:credfeto/cs-template.git"
    printf '%s\n' "${PRISTINE_CHANGELOG}" \
        | sed 's/^### Added$/### Added\n- Add a new feature/' \
        > "${T}/CHANGELOG.md"
    git -C "${T}" add CHANGELOG.md
    git -C "${T}" commit --quiet --no-verify -m seed
    run_check_changelog_all_files "${T}" "${FAKE_BIN}"
    [ "${status}" -eq 1 ]
    [[ "${output}" == *"must keep CHANGELOG.md blank"* ]]
}

@test "check-changelog rejects an unknown argument" {
    local T
    T="$(make_repo feature/changelog-unknown-arg-test)"
    run bash -c 'cd "$1" && env PATH="$2:$3" sh "$4" --bogus' \
        _ "${T}" "${FAKE_BIN}" "${TEST_PATH}" "${CHECK_CHANGELOG}"
    [ "${status}" -eq 1 ]
}
