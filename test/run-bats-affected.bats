#!/usr/bin/env bats
# Tests for which bats files run-bats selects when it is given staged files.
# shellcheck disable=SC2154  # status/output are set by bats' run

load test_helper

# write_marker_test <file> <test name> <comment>
# Writes a one-test bats file whose passing test is named <test name>, with
# <comment> as a comment line so the file can mention a path.
write_marker_test() {
    printf '#!/usr/bin/env bats\n# %s\n@test "%s" {\n  true\n}\n' "$3" "$2" > "$1"
}

# make_affected_repo
# Creates a fixture repo whose test/ suite has one marker test per file, so a
# run's output shows exactly which files bats ran:
#   test/alpha-tool.bats  marker-alpha  (named after src/scripts/alpha-tool.sh)
#   test/beta.bats        marker-beta   (mentions src/scripts/shared-tool.sh)
#   test/gamma.bats       marker-gamma  (mentions shared-tool.sh)
#   test/delta.bats       marker-delta  (mentions nothing)
#   test/odd ref.bats     marker-odd    (mentions src/scripts/my script.sh)
#   test/ünï.bats         marker-unicode
#   test/util-lib.bats    marker-util     (named after src/scripts/lib/util-lib.sh,
#                                          which no fixture file sources)
#   test/base-tool.bats   marker-base     (named after src/scripts/base-tool.sh)
#   test/alias-tool.bats  marker-alias    (named after src/scripts/alias-tool.sh,
#                                          a symlink to base-tool.sh)
make_affected_repo() {
    local _t
    _t="$(make_repo feature/bats-affected)"
    mkdir -p "${_t}/test" "${_t}/src/scripts/lib"
    write_marker_test "${_t}/test/alpha-tool.bats" marker-alpha "no references"
    write_marker_test "${_t}/test/beta.bats" marker-beta "covers src/scripts/shared-tool.sh"
    write_marker_test "${_t}/test/gamma.bats" marker-gamma "calls shared-tool.sh"
    write_marker_test "${_t}/test/delta.bats" marker-delta "no references"
    write_marker_test "${_t}/test/odd ref.bats" marker-odd "covers src/scripts/my script.sh"
    write_marker_test "${_t}/test/ünï.bats" marker-unicode "no references"
    write_marker_test "${_t}/test/util-lib.bats" marker-util "no references"
    write_marker_test "${_t}/test/base-tool.bats" marker-base "no references"
    write_marker_test "${_t}/test/alias-tool.bats" marker-alias "no references"
    printf 'helper() { true; }\n' > "${_t}/test/test_helper.bash"
    local _script
    for _script in alpha-tool.sh base-tool.sh shared-tool.sh "my script.sh" orphan.sh lib/util-lib.sh; do
        printf '#!/bin/sh\necho hello\n' > "${_t}/src/scripts/${_script}"
    done
    ln -s base-tool.sh "${_t}/src/scripts/alias-tool.sh"
    printf '%s' "${_t}"
}

ALL_MARKERS=(marker-alpha marker-beta marker-gamma marker-delta marker-odd marker-unicode marker-util marker-base marker-alias)

# assert_ran_only <status> <output> <marker>...
# Passes when the run succeeded and ran exactly the named marker tests.
assert_ran_only() {
    local _status="$1" _output="$2" _marker
    shift 2
    [ "${_status}" -eq 0 ] || fail_with_run_output "${_status}" "${_output}" 0
    for _marker in "${ALL_MARKERS[@]}"; do
        case " $* " in
            *" ${_marker} "*)
                [[ "${_output}" == *"ok "*" ${_marker}"* ]] ||
                    fail_with_run_output "${_status}" "${_output}" "0 with ${_marker} run"
                ;;
            *)
                [[ "${_output}" != *" ${_marker}"* ]] ||
                    fail_with_run_output "${_status}" "${_output}" "0 without ${_marker} run"
                ;;
        esac
    done
}

assert_ran_full_suite() {
    assert_ran_only "$1" "$2" "${ALL_MARKERS[@]}"
}

# run_affected <repo> <arg>...
# Runs run-bats with <arg>... from <repo> through run_isolated.
run_affected() {
    local _repo="$1"
    shift
    run_isolated "${_repo}" "${TEST_PATH}" "${REPO_DIR}/src/scripts/run-bats" "$@"
}

# T is the fixture repo from make_affected_repo, rebuilt for every test.
setup() {
    require_tools bats
    T="$(make_affected_repo)"
}

@test "run-bats with a staged .bats file under test/ runs only that file" {
    run_affected "${T}" test/delta.bats
    assert_ran_only "${status}" "${output}" marker-delta
}

@test "run-bats with a script runs the test file named after it" {
    run_affected "${T}" src/scripts/alpha-tool.sh
    assert_ran_only "${status}" "${output}" marker-alpha
}

@test "run-bats with a script referenced by several tests runs all of them and no others" {
    run_affected "${T}" src/scripts/shared-tool.sh
    assert_ran_only "${status}" "${output}" marker-beta marker-gamma
}

@test "run-bats with several files runs the union of their tests" {
    run_affected "${T}" src/scripts/alpha-tool.sh test/delta.bats README.md
    assert_ran_only "${status}" "${output}" marker-alpha marker-delta
}

@test "run-bats with an absolute path inside the repo maps it like a relative one" {
    run_affected "${T}" "${T}/src/scripts/alpha-tool.sh"
    assert_ran_only "${status}" "${output}" marker-alpha
}

@test "run-bats with an absolute path through a symlinked repo root maps it like a relative one" {
    ln -s "${T}" "${BATS_TEST_TMPDIR}/repo-link"
    run_affected "${T}" "${BATS_TEST_TMPDIR}/repo-link/src/scripts/alpha-tool.sh"
    assert_ran_only "${status}" "${output}" marker-alpha
}

@test "run-bats from a subdirectory resolves a relative .bats path against the repo root" {
    run_affected "${T}/src" test/delta.bats
    assert_ran_only "${status}" "${output}" marker-delta
}

@test "run-bats from a subdirectory resolves a relative extensionless script against the repo root" {
    printf '#!/bin/sh\necho hello\n' > "${T}/src/scripts/delta"
    run_affected "${T}/src" src/scripts/delta
    assert_ran_only "${status}" "${output}" marker-delta
}

@test "run-bats from a subdirectory with an absolute path to src/.pre-commit-config.yaml runs the full suite" {
    printf 'repos: []\n' > "${T}/src/.pre-commit-config.yaml"
    run_affected "${T}/src" "${T}/src/.pre-commit-config.yaml"
    assert_ran_full_suite "${status}" "${output}"
}

@test "run-bats with a .pre-commit-config.yaml outside src/ does not treat it as qualifying" {
    mkdir -p "${T}/other"
    printf 'repos: []\n' > "${T}/other/.pre-commit-config.yaml"
    run_affected "${T}" other/.pre-commit-config.yaml src/scripts/alpha-tool.sh
    assert_ran_only "${status}" "${output}" marker-alpha
}

@test "run-bats maps a symlinked script by its own name, not its target's" {
    run_affected "${T}" src/scripts/alias-tool.sh
    assert_ran_only "${status}" "${output}" marker-alias
}

@test "run-bats with a symlink under test/ to a mapped script runs the full suite" {
    ln -s ../src/scripts/alpha-tool.sh "${T}/test/linked-tool.sh"
    run_affected "${T}" test/linked-tool.sh
    assert_ran_full_suite "${status}" "${output}"
}

@test "run-bats with a script also runs the tests of an untracked symlink to it" {
    run_affected "${T}" src/scripts/base-tool.sh
    assert_ran_only "${status}" "${output}" marker-base marker-alias
}

@test "run-bats with a script also runs the tests of a committed symlink to it" {
    commit_without_hooks "${T}" . > /dev/null
    stage_edit "${T}" src/scripts/base-tool.sh
    run_affected "${T}" src/scripts/base-tool.sh
    assert_ran_only "${status}" "${output}" marker-base marker-alias
}

@test "run-bats with a script a symlink under test/ points at runs the full suite" {
    ln -s ../src/scripts/base-tool.sh "${T}/test/linked-tool.sh"
    run_affected "${T}" src/scripts/base-tool.sh
    assert_ran_full_suite "${status}" "${output}"
}

@test "run-bats with a script that an untested symlink points at runs the full suite" {
    ln -s alpha-tool.sh "${T}/src/scripts/untested-alias.sh"
    run_affected "${T}" src/scripts/alpha-tool.sh
    assert_ran_full_suite "${status}" "${output}"
}

@test "run-bats ignores a dangling symlink when mapping a script" {
    ln -s missing-tool.sh "${T}/src/scripts/dangling.sh"
    run_affected "${T}" src/scripts/alpha-tool.sh
    assert_ran_only "${status}" "${output}" marker-alpha
}

@test "run-bats with every .bats file under test/ runs every test file" {
    run_affected "${T}" test/alpha-tool.bats test/beta.bats test/gamma.bats test/delta.bats "test/odd ref.bats" "test/ünï.bats" test/util-lib.bats test/base-tool.bats test/alias-tool.bats
    assert_ran_full_suite "${status}" "${output}"
}

@test "run-bats with test/test_helper.bash runs the full suite" {
    run_affected "${T}" test/test_helper.bash
    assert_ran_full_suite "${status}" "${output}"
}

# write_helper <repo> <path> [<load line>...]
# Writes <repo>/<path>, a bats helper defining one function, followed by
# <load line>... so it can load other helpers.
write_helper() {
    local _repo="$1" _path="$2"
    shift 2
    { printf 'helper_fn() { true; }\n'; printf '%s\n' "$@"; } > "${_repo}/${_path}"
}

# add_load <repo> <bats file> <load line>
# Appends <load line> to the fixture .bats file <repo>/test/<bats file>.
add_load() {
    printf '%s\n' "$3" >> "$1/test/$2"
}

@test "run-bats with a test helper runs exactly the .bats files that load it, in any load form" {
    mkdir -p "${T}/test/helpers"
    write_helper "${T}" test/helpers/shared_helper.bash
    add_load "${T}" alpha-tool.bats 'load helpers/shared_helper'
    add_load "${T}" beta.bats 'load "helpers/shared_helper"'
    add_load "${T}" gamma.bats "load 'helpers/shared_helper.bash'"
    run_affected "${T}" test/helpers/shared_helper.bash
    assert_ran_only "${status}" "${output}" marker-alpha marker-beta marker-gamma
}

@test "run-bats with a test helper runs the .bats files that load it through another helper" {
    write_helper "${T}" test/inner_helper.bash
    write_helper "${T}" test/outer_helper.bash 'load inner_helper'
    add_load "${T}" delta.bats 'load outer_helper'
    add_load "${T}" alpha-tool.bats 'load inner_helper'
    run_affected "${T}" test/inner_helper.bash
    assert_ran_only "${status}" "${output}" marker-alpha marker-delta
}

@test "run-bats follows a load cycle between test helpers once" {
    # The load back to one_helper sits in a function nothing calls, so the
    # cycle exists for run-bats' search without making bats recurse.
    write_helper "${T}" test/one_helper.bash 'load two_helper'
    write_helper "${T}" test/two_helper.bash 'never_called() {' '    load one_helper' '}'
    add_load "${T}" delta.bats 'load two_helper'
    run_affected "${T}" test/one_helper.bash
    assert_ran_only "${status}" "${output}" marker-delta
}

@test "run-bats with a test helper no .bats file loads runs the full suite and names it" {
    write_helper "${T}" test/unused_helper.bash
    run_affected "${T}" test/unused_helper.bash
    assert_ran_full_suite "${status}" "${output}"
    [[ "${output}" == *"run-bats: no .bats file loads test/unused_helper.bash, running the whole suite"* ]] ||
        fail_with_run_output "${status}" "${output}" "0 naming test/unused_helper.bash"
}

@test "run-bats does not treat a load of a longer helper name ending in the helper's as loading it" {
    write_helper "${T}" test/helper.bash
    write_helper "${T}" test/my_helper.bash
    add_load "${T}" delta.bats 'load my_helper'
    run_affected "${T}" test/helper.bash
    assert_ran_full_suite "${status}" "${output}"
}

@test "run-bats with a test helper named only .bash runs the full suite" {
    write_helper "${T}" test/.bash
    add_load "${T}" delta.bats 'load .bash'
    run_affected "${T}" test/.bash
    assert_ran_full_suite "${status}" "${output}"
}

@test "run-bats with a test helper loaded by a helper whose name holds a newline runs the full suite" {
    write_helper "${T}" test/target_helper.bash
    write_helper "${T}" "test/new"$'\n'"line_helper.bash" 'load target_helper'
    run_affected "${T}" test/target_helper.bash
    assert_ran_full_suite "${status}" "${output}"
}

@test "run-bats maps a non-.bash file under test/ only by a load naming it in full" {
    write_helper "${T}" test/tool.sh
    write_helper "${T}" test/tool.bash
    add_load "${T}" alpha-tool.bats 'load tool'
    add_load "${T}" beta.bats 'load tool.sh'
    run_affected "${T}" test/tool.sh
    assert_ran_only "${status}" "${output}" marker-beta
}

@test "run-bats with a shell script no test mentions runs the full suite" {
    run_affected "${T}" src/scripts/orphan.sh
    assert_ran_full_suite "${status}" "${output}"
}

@test "run-bats with src/.pre-commit-config.yaml runs the full suite" {
    printf 'repos: []\n' > "${T}/src/.pre-commit-config.yaml"
    run_affected "${T}" src/.pre-commit-config.yaml
    assert_ran_full_suite "${status}" "${output}"
}

@test "run-bats with a .bats file outside test/ runs the full suite" {
    write_marker_test "${T}/src/elsewhere.bats" marker-elsewhere "outside test/"
    run_affected "${T}" src/elsewhere.bats
    assert_ran_full_suite "${status}" "${output}"
}

@test "run-bats with a deleted .bats file under test/ runs the full suite" {
    run_affected "${T}" test/removed.bats
    assert_ran_full_suite "${status}" "${output}"
}

@test "run-bats with a file outside the repo runs the full suite" {
    printf '#!/bin/sh\necho hello\n' > "${BATS_TEST_TMPDIR}/outside.sh"
    run_affected "${T}" "${BATS_TEST_TMPDIR}/outside.sh"
    assert_ran_full_suite "${status}" "${output}"
}

@test "run-bats with a mapped script and an unmapped script runs the full suite" {
    run_affected "${T}" src/scripts/alpha-tool.sh src/scripts/orphan.sh
    assert_ran_full_suite "${status}" "${output}"
}

@test "run-bats credits a test line to every passed basename it contains" {
    # tool.sh has no test of its own; the only lines naming it are the ones
    # naming shared-tool.sh, which holds it.
    write_script "${T}" src/scripts/tool.sh 'true'
    run_affected "${T}" src/scripts/shared-tool.sh src/scripts/tool.sh
    assert_ran_only "${status}" "${output}" marker-beta marker-gamma
}

@test "run-bats with several scripts adds the tests of the naming files of each" {
    write_script "${T}" src/scripts/delta 'sh ./alpha-tool.sh'
    run_affected "${T}" src/scripts/alpha-tool.sh src/scripts/shared-tool.sh
    assert_ran_only "${status}" "${output}" marker-alpha marker-beta marker-gamma marker-delta
}

@test "run-bats with a script whose name holds a newline runs the full suite" {
    write_script "${T}" "src/scripts/new"$'\n'"line.sh" 'true'
    run_affected "${T}" "src/scripts/new"$'\n'"line.sh" src/scripts/alpha-tool.sh
    assert_ran_full_suite "${status}" "${output}"
}

@test "run-bats --all-files runs the full suite" {
    commit_without_hooks "${T}" . > /dev/null
    run_bats_all_files "${T}"
    assert_ran_full_suite "${status}" "${output}"
}

@test "run-bats with no arguments runs the full suite" {
    run_affected "${T}"
    assert_ran_full_suite "${status}" "${output}"
}

@test "RUN_BATS_FULL=1 makes run-bats run the full suite for a mappable file" {
    run_isolated "${T}" "${TEST_PATH}" env RUN_BATS_FULL=1 "${REPO_DIR}/src/scripts/run-bats" test/delta.bats
    assert_ran_full_suite "${status}" "${output}"
}

@test "run-bats maps a script whose name contains a space" {
    run_affected "${T}" "src/scripts/my script.sh"
    assert_ran_only "${status}" "${output}" marker-odd
}

@test "run-bats runs a staged .bats file with a space in its name" {
    run_affected "${T}" "test/odd ref.bats"
    assert_ran_only "${status}" "${output}" marker-odd
}

@test "run-bats runs a staged .bats file with a non-ASCII name" {
    run_affected "${T}" "test/ünï.bats"
    assert_ran_only "${status}" "${output}" marker-unicode
}

# write_script <repo> <path> <line>...
# Writes <repo>/<path>, a sh script whose body is <line>..., so a test can
# make it run or source another fixture file.
write_script() {
    local _repo="$1" _path="$2"
    shift 2
    { printf '#!/bin/sh\n'; printf '%s\n' "$@"; } > "${_repo}/${_path}"
}

# write_sourcing_script <repo> <line>...
# Writes src/scripts/delta, the script test/delta.bats is named after, whose
# body is <line>..., so a test can make it source src/scripts/lib/util-lib.sh
# in a given form and see marker-delta run when that form is recognised.
write_sourcing_script() {
    local _repo="$1"
    shift
    write_script "${_repo}" src/scripts/delta "$@"
}

@test "run-bats with a library no other file sources narrows to its tests" {
    run_affected "${T}" src/scripts/lib/util-lib.sh
    assert_ran_only "${status}" "${output}" marker-util
}

@test "run-bats with a script another script runs adds the tests of the script that runs it" {
    # shellcheck disable=SC2016 # literal script text, written to the fixture unexpanded
    write_script "${T}" src/scripts/delta 'sh "$(dirname "$0")/alpha-tool.sh"'
    run_affected "${T}" src/scripts/alpha-tool.sh
    assert_ran_only "${status}" "${output}" marker-alpha marker-delta
}

@test "run-bats with a library a tested script sources adds the tests of that script" {
    # shellcheck disable=SC2016 # literal script text, written to the fixture unexpanded
    write_script "${T}" src/scripts/delta '. "$(dirname "$0")/lib/util-lib.sh"'
    run_affected "${T}" src/scripts/lib/util-lib.sh
    assert_ran_only "${status}" "${output}" marker-util marker-delta
}

@test "run-bats with a script named by a committed script adds that script's tests" {
    write_script "${T}" src/scripts/delta 'sh ./alpha-tool.sh'
    commit_without_hooks "${T}" . > /dev/null
    run_affected "${T}" src/scripts/alpha-tool.sh
    assert_ran_only "${status}" "${output}" marker-alpha marker-delta
}

@test "run-bats looks for files naming a script outside src/" {
    mkdir -p "${T}/tools"
    write_script "${T}" tools/delta 'sh ../src/scripts/alpha-tool.sh'
    run_affected "${T}" src/scripts/alpha-tool.sh
    assert_ran_only "${status}" "${output}" marker-alpha marker-delta
}

@test "run-bats goes only one level up from a changed script" {
    write_script "${T}" src/scripts/delta 'sh ./alpha-tool.sh'
    write_script "${T}" src/scripts/gamma 'sh ./delta'
    run_affected "${T}" src/scripts/alpha-tool.sh
    assert_ran_only "${status}" "${output}" marker-alpha marker-delta
}

@test "run-bats ignores a file that names a script but does not qualify" {
    printf 'Run src/scripts/alpha-tool.sh to start.\n' > "${T}/README.md"
    printf 'see alpha-tool.sh\n' > "${T}/src/scripts/NOTES"
    run_affected "${T}" src/scripts/alpha-tool.sh
    assert_ran_only "${status}" "${output}" marker-alpha
}

@test "run-bats with a script named by a test helper narrows to the script's own tests" {
    printf 'helper() { sh src/scripts/alpha-tool.sh; }\n' > "${T}/test/test_helper.bash"
    run_affected "${T}" src/scripts/alpha-tool.sh
    assert_ran_only "${status}" "${output}" marker-alpha
}

@test "run-bats with a script named by src/.pre-commit-config.yaml narrows to the script's own tests" {
    printf 'repos:\n  - hooks:\n      - entry: alpha-tool.sh\n' > "${T}/src/.pre-commit-config.yaml"
    run_affected "${T}" src/scripts/alpha-tool.sh
    assert_ran_only "${status}" "${output}" marker-alpha
}

@test "run-bats with a script named by a script with no tests narrows to the script's own tests" {
    write_script "${T}" src/scripts/user-tool.sh 'sh ./alpha-tool.sh'
    run_affected "${T}" src/scripts/alpha-tool.sh
    assert_ran_only "${status}" "${output}" marker-alpha
}

@test "run-bats does not add the tests that mention a script naming a changed script" {
    write_script "${T}" src/scripts/shared-tool.sh 'sh ./alpha-tool.sh'
    run_affected "${T}" src/scripts/alpha-tool.sh
    assert_ran_only "${status}" "${output}" marker-alpha
}

@test "run-bats with a library another script sources with . adds that script's tests" {
    # shellcheck disable=SC2016 # literal script text, written to the fixture unexpanded
    write_sourcing_script "${T}" 'SCRIPT_DIR=$(dirname "$0")' '. "$SCRIPT_DIR/lib/util-lib.sh"'
    run_affected "${T}" src/scripts/lib/util-lib.sh
    assert_ran_only "${status}" "${output}" marker-util marker-delta
}

@test "run-bats with a library another script sources with source adds that script's tests" {
    # shellcheck disable=SC2016 # literal script text, written to the fixture unexpanded
    write_sourcing_script "${T}" '[ -n "$1" ] && source "$(dirname "$0")/lib/util-lib.sh"'
    run_affected "${T}" src/scripts/lib/util-lib.sh
    assert_ran_only "${status}" "${output}" marker-util marker-delta
}

@test "run-bats with a library named only by a shellcheck source directive adds that script's tests" {
    # shellcheck disable=SC2016 # literal script text, written to the fixture unexpanded
    write_sourcing_script "${T}" '# shellcheck source=src/scripts/lib/util-lib.sh' '. "$LIB"'
    run_affected "${T}" src/scripts/lib/util-lib.sh
    assert_ran_only "${status}" "${output}" marker-util marker-delta
}

@test "run-bats with a library sourced by a committed script adds that script's tests" {
    write_sourcing_script "${T}" '. ./lib/util-lib.sh'
    commit_without_hooks "${T}" . > /dev/null
    run_affected "${T}" src/scripts/lib/util-lib.sh
    assert_ran_only "${status}" "${output}" marker-util marker-delta
}

@test "run-bats does not treat a library as sourced when a source line names a longer file ending in its name" {
    # shellcheck disable=SC2016 # literal script text, written to the fixture unexpanded
    write_sourcing_script "${T}" '. "$(dirname "$0")/lib/my-util-lib.sh"'
    run_affected "${T}" src/scripts/lib/util-lib.sh
    assert_ran_only "${status}" "${output}" marker-util
}

@test "run-bats with submodule.recurse set still adds the tests of a script naming a changed script" {
    git -C "${T}" config submodule.recurse true
    write_script "${T}" src/scripts/delta 'sh ./alpha-tool.sh'
    run_affected "${T}" src/scripts/alpha-tool.sh
    assert_ran_only "${status}" "${output}" marker-alpha marker-delta
}

@test "run-bats with submodule.recurse set still maps a test helper to the .bats files that load it" {
    git -C "${T}" config submodule.recurse true
    write_helper "${T}" test/shared_helper.bash
    add_load "${T}" beta.bats 'load shared_helper'
    run_affected "${T}" test/shared_helper.bash
    assert_ran_only "${status}" "${output}" marker-beta
}

# make_failing_git_grep
# Prints a directory holding a `git` that fails every `git grep` with status
# 128, as git does when it refuses one, and runs the real git otherwise.
make_failing_git_grep() {
    local _bin="${BATS_TEST_TMPDIR}/failing-git-grep" _git
    _git="$(command -v git)"
    mkdir -p "${_bin}"
    # shellcheck disable=SC2016 # literal script text, written to the fixture unexpanded
    printf '#!/bin/sh\nfor arg in "$@"; do\n    [ "$arg" = grep ] && { echo "fatal: grep refused" >&2; exit 128; }\ndone\nexec "%s" "$@"\n' \
        "${_git}" > "${_bin}/git"
    chmod +x "${_bin}/git"
    printf '%s' "${_bin}"
}

@test "run-bats runs the full suite and warns when the search for naming files fails" {
    local _bin
    _bin="$(make_failing_git_grep)"
    run_isolated "${T}" "${_bin}:${TEST_PATH}" "${REPO_DIR}/src/scripts/run-bats" src/scripts/alpha-tool.sh
    assert_ran_full_suite "${status}" "${output}"
    [[ "${output}" == *"run-bats: git grep failed (exit 128), running the whole suite"* ]] ||
        fail_with_run_output "${status}" "${output}" "0 with the git grep warning"
    [[ "${output}" == *"fatal: grep refused"* ]] ||
        fail_with_run_output "${status}" "${output}" "0 with git's own error visible"
}

@test "run-bats runs the full suite and warns when the search for a test helper's loaders fails" {
    local _bin
    _bin="$(make_failing_git_grep)"
    write_helper "${T}" test/shared_helper.bash
    add_load "${T}" beta.bats 'load shared_helper'
    run_isolated "${T}" "${_bin}:${TEST_PATH}" "${REPO_DIR}/src/scripts/run-bats" test/shared_helper.bash
    assert_ran_full_suite "${status}" "${output}"
    [[ "${output}" == *"run-bats: git grep failed (exit 128), running the whole suite"* ]] ||
        fail_with_run_output "${status}" "${output}" "0 with the git grep warning"
}

# commit_fixture_and_stage_removal <repo> <path>...
# Commits the whole fixture, then stages the removal of each <path>, as a
# commit deleting those files would before pre-commit runs.
commit_fixture_and_stage_removal() {
    local _repo="$1"
    shift
    commit_without_hooks "${_repo}" . > /dev/null
    git -C "${_repo}" rm --quiet -- "$@"
}

# stage_edit <repo> <path>...
# Appends a line to each <path> and stages it, so the path is part of the
# staged change, as every file pre-commit passes to a commit run is.
stage_edit() {
    local _repo="$1" _path
    shift
    for _path in "$@"; do
        printf '# edited\n' >> "${_repo}/${_path}"
        git -C "${_repo}" add -- "${_path}"
    done
}

# run_affected_range <repo> <from> <to> <arg>...
# Runs run-bats with <arg>... from <repo> as pre-commit runs a hook for
# `pre-commit run --from-ref <from> --to-ref <to>`, and for a pre-push.
run_affected_range() {
    local _repo="$1" _from="$2" _to="$3"
    shift 3
    run_isolated "${_repo}" "${TEST_PATH}" env PRE_COMMIT_FROM_REF="${_from}" PRE_COMMIT_TO_REF="${_to}" \
        "${REPO_DIR}/src/scripts/run-bats" "$@"
}

@test "run-bats with a staged deletion of a script runs the full suite when narrowing another" {
    commit_fixture_and_stage_removal "${T}" src/scripts/alpha-tool.sh
    stage_edit "${T}" src/scripts/shared-tool.sh
    run_affected "${T}" src/scripts/shared-tool.sh
    assert_ran_full_suite "${status}" "${output}"
}

@test "run-bats with a staged deletion of a script runs the full suite when no passed file qualifies" {
    commit_fixture_and_stage_removal "${T}" src/scripts/alpha-tool.sh
    stage_edit "${T}" README.md
    run_affected "${T}" README.md
    assert_ran_full_suite "${status}" "${output}"
}

@test "run-bats with a staged deletion of a test helper under test/ runs the full suite" {
    commit_fixture_and_stage_removal "${T}" test/test_helper.bash
    stage_edit "${T}" src/scripts/alpha-tool.sh
    run_affected "${T}" src/scripts/alpha-tool.sh
    assert_ran_full_suite "${status}" "${output}"
}

@test "run-bats with a staged deletion of an extensionless script runs the full suite" {
    printf '#!/usr/bin/env bash\necho hello\n' > "${T}/src/scripts/plain-tool"
    commit_fixture_and_stage_removal "${T}" src/scripts/plain-tool
    stage_edit "${T}" src/scripts/alpha-tool.sh
    run_affected "${T}" src/scripts/alpha-tool.sh
    assert_ran_full_suite "${status}" "${output}"
}

@test "run-bats with a staged rename of a script runs the full suite" {
    commit_without_hooks "${T}" . > /dev/null
    git -C "${T}" mv src/scripts/alpha-tool.sh src/scripts/alpha-renamed.sh
    stage_edit "${T}" src/scripts/shared-tool.sh
    # pre-commit passes the rename's new path as well as the edited file.
    run_affected "${T}" src/scripts/alpha-renamed.sh src/scripts/shared-tool.sh
    assert_ran_full_suite "${status}" "${output}"
}

@test "run-bats with a staged deletion of a non-shell file still narrows" {
    printf 'docs\n' > "${T}/README.md"
    printf 'no shebang\n' > "${T}/src/scripts/NOTES"
    commit_fixture_and_stage_removal "${T}" README.md src/scripts/NOTES
    stage_edit "${T}" src/scripts/alpha-tool.sh
    run_affected "${T}" src/scripts/alpha-tool.sh
    assert_ran_only "${status}" "${output}" marker-alpha
}

@test "run-bats with a qualifying staged deletion runs the full suite only in the chunk holding the first changed text file" {
    # pre-commit passes the staged files in chunks, one run-bats call each:
    # README.md sorts first, so only its chunk makes the deletion decision.
    commit_fixture_and_stage_removal "${T}" src/scripts/alpha-tool.sh
    stage_edit "${T}" README.md src/scripts/shared-tool.sh
    run_affected "${T}" src/scripts/shared-tool.sh
    assert_ran_only "${status}" "${output}" marker-beta marker-gamma
    run_affected "${T}" README.md
    assert_ran_full_suite "${status}" "${output}"
}

@test "run-bats does not designate a changed binary file or symlink, which pre-commit never passes to the hook" {
    commit_fixture_and_stage_removal "${T}" src/scripts/alpha-tool.sh
    printf 'bin\000ary\n' > "${T}/0-data.bin"
    ln -s README.md "${T}/1-link.md"
    git -C "${T}" add -- 0-data.bin 1-link.md
    stage_edit "${T}" README.md src/scripts/shared-tool.sh
    run_affected "${T}" README.md
    assert_ran_full_suite "${status}" "${output}"
    run_affected "${T}" src/scripts/shared-tool.sh
    assert_ran_only "${status}" "${output}" marker-beta marker-gamma
}

@test "run-bats ignores a leftover staged deletion when a passed file is not part of the staged change" {
    # As `pre-commit run --files` or --all-files does with a deletion left
    # staged: the passed file is not in the staged change, so the deletion is
    # not part of what is being checked.
    commit_fixture_and_stage_removal "${T}" src/scripts/alpha-tool.sh
    run_affected "${T}" src/scripts/shared-tool.sh
    assert_ran_only "${status}" "${output}" marker-beta marker-gamma
}

@test "run-bats with a deletion in a --from-ref/--to-ref range runs the full suite" {
    commit_fixture_and_stage_removal "${T}" src/scripts/alpha-tool.sh
    stage_edit "${T}" src/scripts/shared-tool.sh
    commit_without_hooks "${T}" . > /dev/null
    run_affected_range "${T}" HEAD~1 HEAD src/scripts/shared-tool.sh
    assert_ran_full_suite "${status}" "${output}"
}

@test "run-bats with a deletion of a non-shell file in a range still narrows, reading it from the range's base" {
    printf 'no shebang\n' > "${T}/src/scripts/NOTES"
    commit_fixture_and_stage_removal "${T}" src/scripts/NOTES
    stage_edit "${T}" src/scripts/shared-tool.sh
    commit_without_hooks "${T}" . > /dev/null
    run_affected_range "${T}" HEAD~1 HEAD src/scripts/shared-tool.sh
    assert_ran_only "${status}" "${output}" marker-beta marker-gamma
}

@test "run-bats in a range run ignores a deletion staged outside the range" {
    commit_without_hooks "${T}" . > /dev/null
    stage_edit "${T}" src/scripts/shared-tool.sh
    commit_without_hooks "${T}" . > /dev/null
    git -C "${T}" rm --quiet -- src/scripts/alpha-tool.sh
    run_affected_range "${T}" HEAD~1 HEAD src/scripts/shared-tool.sh
    assert_ran_only "${status}" "${output}" marker-beta marker-gamma
}

@test "run-bats runs the full suite when the index cannot be read" {
    commit_without_hooks "${T}" . > /dev/null
    printf 'not an index' > "${T}/.git/index"
    run_affected "${T}" src/scripts/alpha-tool.sh
    assert_ran_full_suite "${status}" "${output}"
}

@test "run-bats with a staged deletion whose HEAD blob is missing runs the full suite" {
    printf 'no shebang\n' > "${T}/src/scripts/NOTES"
    commit_fixture_and_stage_removal "${T}" src/scripts/NOTES
    stage_edit "${T}" src/scripts/alpha-tool.sh
    local _oid
    _oid=$(git -C "${T}" rev-parse HEAD:src/scripts/NOTES)
    rm -f "${T}/.git/objects/${_oid:0:2}/${_oid:2}"
    run_affected "${T}" src/scripts/alpha-tool.sh
    assert_ran_full_suite "${status}" "${output}"
}

@test "run-bats with a staged deletion of a large non-shell file still narrows" {
    {
        printf 'no shebang\n'
        head -c 1048576 /dev/zero | tr '\000' 'x'
        printf '\n'
    } > "${T}/src/scripts/BIG"
    commit_fixture_and_stage_removal "${T}" src/scripts/BIG
    stage_edit "${T}" src/scripts/alpha-tool.sh
    run_affected "${T}" src/scripts/alpha-tool.sh
    assert_ran_only "${status}" "${output}" marker-alpha
}

@test "run-bats adds a test marked to run always to a narrowed run" {
    write_marker_test "${T}/test/delta.bats" marker-delta "run-bats: always"
    run_affected "${T}" src/scripts/alpha-tool.sh
    assert_ran_only "${status}" "${output}" marker-alpha marker-delta
}

@test "run-bats runs no test marked to run always when no file qualifies" {
    write_marker_test "${T}/test/delta.bats" marker-delta "run-bats: always"
    printf 'notes\n' > "${T}/README.md"
    run_affected "${T}" README.md
    assert_ran_only "${status}" "${output}"
}

@test "run-bats ignores a run-always mention that is not a whole comment line" {
    write_marker_test "${T}/test/delta.bats" marker-delta "see run-bats: always"
    run_affected "${T}" src/scripts/alpha-tool.sh
    assert_ran_only "${status}" "${output}" marker-alpha
}

@test "run-bats prints how many of the bats files a narrowed run selected" {
    run_affected "${T}" src/scripts/alpha-tool.sh
    assert_ran_only "${status}" "${output}" marker-alpha
    [[ "${output}" == *"run-bats: selected 1 of 9 bats files"* ]] ||
        fail_with_run_output "${status}" "${output}" "a selected 1 of 9 line"
}

@test "run-bats counts a test marked to run always among the selected bats files" {
    write_marker_test "${T}/test/delta.bats" marker-delta "run-bats: always"
    run_affected "${T}" src/scripts/alpha-tool.sh
    assert_ran_only "${status}" "${output}" marker-alpha marker-delta
    [[ "${output}" == *"run-bats: selected 2 of 9 bats files"* ]] ||
        fail_with_run_output "${status}" "${output}" "a selected 2 of 9 line"
}

@test "run-bats prints that a full run selected every bats file, counting those in subdirectories" {
    mkdir -p "${T}/test/nested"
    write_marker_test "${T}/test/nested/deep.bats" marker-deep "no references"
    run_affected "${T}"
    assert_ran_full_suite "${status}" "${output}"
    [[ "${output}" == *"ok "*" marker-deep"* ]] || fail_with_run_output "${status}" "${output}" "marker-deep run"
    [[ "${output}" == *"run-bats: selected 10 of 10 bats files"* ]] ||
        fail_with_run_output "${status}" "${output}" "a selected 10 of 10 line"
}

@test "run-bats prints no selection line when no passed file qualifies" {
    printf 'notes\n' > "${T}/README.md"
    run_affected "${T}" README.md
    assert_ran_only "${status}" "${output}"
    [[ "${output}" != *"run-bats: selected"* ]] || fail_with_run_output "${status}" "${output}" "no selection line"
}

@test "run-bats clears inherited GIT_* variables so fixtures cannot write to the caller's repository" {
    local _sentinel="${BATS_TEST_TMPDIR}/sentinel" _before _after
    git init --quiet "${_sentinel}"
    printf '#!/usr/bin/env bats\n@test "marker-leak" {\n  git config sentinel.leak yes\n  git symbolic-ref HEAD refs/heads/leaked\n}\n' > "${T}/test/leak.bats"
    _before="$(cat "${_sentinel}/.git/config" "${_sentinel}/.git/HEAD"; find "${_sentinel}/.git/refs" | sort)"
    run_isolated "${T}" "${TEST_PATH}" env GIT_DIR="${_sentinel}/.git" GIT_INDEX_FILE="${_sentinel}/.git/index" \
        "${REPO_DIR}/src/scripts/run-bats" test/leak.bats
    _after="$(cat "${_sentinel}/.git/config" "${_sentinel}/.git/HEAD"; find "${_sentinel}/.git/refs" | sort)"
    [ "${_before}" = "${_after}" ] || fail_with_run_output "${status}" "${output}" "sentinel repository unchanged"
}
