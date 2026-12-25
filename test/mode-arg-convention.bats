#!/usr/bin/env bats
# Enforces the MANDATORY "Corollary for script authors" in
# ai/local/scripts.instructions.md's "Purpose of --all-files mode" section:
# any script under src/scripts/ that derives its own file list from git
# state must go through src/scripts/lib/mode-arg.sh's git_target_files(),
# not call `git diff --cached`/`--staged` or `git status` directly, or it
# silently reverts to a no-op under --all-files mode whenever nothing is
# staged (the exact bug fixed by issue #232).
#
# Scoped to src/scripts/ only, and enforced here as a bats test rather than
# a src/.pre-commit-config.yaml hook: that config also serves as the global
# fallback config for any consumer repo lacking its own (see
# hooks/pre-commit's `pre-commit run --config "$REPO_DIR/.pre-commit-config.yaml"`),
# so a hook entry targeting src/scripts/* there would incorrectly fire
# against any unrelated repo that happens to have a directory of that name.
#
# This is a static, line-by-line scan, not a shell parser: it cannot see a
# call routed through a variable/wrapper/alias, an accepted, known limitation
# of a lightweight text-based guard.
#
# It scans every script under src/scripts, not one a change names, so
# run-bats adds it to every narrowed run:
# run-bats: always

load test_helper

FORBIDDEN_GIT_PATTERN='git[[:space:]]+.*(diff[[:space:]]+.*--(cached|staged)|status)'

# _find_direct_git_state_calls <dir>
# Prints every grep-style "path:line:content" hit under <dir> whose code,
# once its comment is stripped, still calls a forbidden git command.
_find_direct_git_state_calls() {
    # grep only preselects candidate lines; awk decides. A "no output" grep
    # exit status (1) would be indistinguishable from a genuine zero-violations
    # pass, so the final verdict comes from awk, which always exits 0 when it
    # runs to completion, so no `|| true` is needed here.
    grep -rnE "${FORBIDDEN_GIT_PATTERN}" "$1" \
        | awk -F: -v pattern="${FORBIDDEN_GIT_PATTERN}" -v sq="'" '
            # A "#" starts a comment only outside quotes and at the start of
            # the line or after whitespace, so "${#files[@]}" and "a # b" in
            # quotes stay code, as they do in the shell.
            function strip_comment(s,    i, c, prev, in_single, in_double) {
                prev = " "
                in_single = 0
                in_double = 0
                for (i = 1; i <= length(s); i++) {
                    c = substr(s, i, 1)
                    if (in_single) {
                        if (c == sq) in_single = 0
                    } else if (c == "\\") {
                        i++
                        c = "\\"
                    } else if (in_double) {
                        if (c == "\"") in_double = 0
                    } else if (c == sq) {
                        in_single = 1
                    } else if (c == "\"") {
                        in_double = 1
                    } else if (c == "#" && (prev == " " || prev == "\t")) {
                        return substr(s, 1, i - 1)
                    }
                    prev = c
                }
                return s
            }
            $1 ~ /\/lib\/mode-arg\.sh$/ { next }
            # benchmark-test-affected deliberately does not take --all-files:
            # it fails open on an empty stage (runs every benchmark, the
            # opposite failure mode of the bug fixed in issue #232), an
            # intentional, reviewed exception rather than an instance of it.
            $1 ~ /\/benchmark-test-affected$/ { next }
            {
                content = $0
                sub(/^[^:]*:[0-9]+:/, "", content)
                if (strip_comment(content) ~ pattern) print
            }
        '
}

# _write_fixture_script <name> <line>...
# Writes the given lines as a script named <name> in the fixture directory.
_write_fixture_script() {
    local _name="$1"
    shift
    mkdir -p "${BATS_TEST_TMPDIR}/scripts"
    printf '%s\n' '#!/usr/bin/env bash' "$@" > "${BATS_TEST_TMPDIR}/scripts/${_name}"
}

@test "no script under src/scripts (other than lib/mode-arg.sh) calls git diff --cached/--staged or git status directly" {
    [ -d "${REPO_DIR}/src/scripts" ] || fail_test "src/scripts directory not found under REPO_DIR (${REPO_DIR})"

    local _hits
    _hits=$(_find_direct_git_state_calls "${REPO_DIR}/src/scripts")
    if [ -n "${_hits}" ]; then
        printf 'Found direct git status/diff --cached usage outside lib/mode-arg.sh:\n%s\n' "${_hits}" >&2
        return 1
    fi
}

@test "a forbidden git command followed by a trailing comment is reported" {
    _write_fixture_script staged-files 'git diff --cached --name-only   # list staged files'

    local _hits
    _hits=$(_find_direct_git_state_calls "${BATS_TEST_TMPDIR}/scripts")

    [ "${_hits}" = "${BATS_TEST_TMPDIR}/scripts/staged-files:2:git diff --cached --name-only   # list staged files" ] \
        || fail_test "unexpected hits: ${_hits}"
}

@test "a forbidden git command that appears only inside a comment is ignored" {
    _write_fixture_script commented \
        '# git diff --cached --name-only' \
        '    # git status --porcelain' \
        'echo done   # never call git status here' \
        'echo done	# nor git diff --staged' \
        'git status'

    local _hits
    _hits=$(_find_direct_git_state_calls "${BATS_TEST_TMPDIR}/scripts")

    [ "${_hits}" = "${BATS_TEST_TMPDIR}/scripts/commented:6:git status" ] \
        || fail_test "unexpected hits: ${_hits}"
}

@test "a hash inside quotes or not preceded by whitespace does not hide a forbidden git command" {
    _write_fixture_script quoted-hash \
        'x="a # b"; git status' \
        "y='c # d'; git status" \
        "n=\${#files[@]}; git status" \
        'z=e\ #f; git status'

    local _hits _expected
    _hits=$(_find_direct_git_state_calls "${BATS_TEST_TMPDIR}/scripts")
    _expected=$(printf '%s\n' \
        "${BATS_TEST_TMPDIR}/scripts/quoted-hash:2:x=\"a # b\"; git status" \
        "${BATS_TEST_TMPDIR}/scripts/quoted-hash:3:y='c # d'; git status" \
        "${BATS_TEST_TMPDIR}/scripts/quoted-hash:4:n=\${#files[@]}; git status" \
        "${BATS_TEST_TMPDIR}/scripts/quoted-hash:5:z=e\\ #f; git status")

    [ "${_hits}" = "${_expected}" ] || fail_test "unexpected hits: ${_hits}"
}

@test "lib/mode-arg.sh and benchmark-test-affected are exempt from the scan" {
    mkdir -p "${BATS_TEST_TMPDIR}/scripts/lib"
    printf '%s\n' 'git status' > "${BATS_TEST_TMPDIR}/scripts/lib/mode-arg.sh"
    _write_fixture_script benchmark-test-affected 'git diff --cached --name-only'
    _write_fixture_script other 'git status'

    local _hits
    _hits=$(_find_direct_git_state_calls "${BATS_TEST_TMPDIR}/scripts")

    [ "${_hits}" = "${BATS_TEST_TMPDIR}/scripts/other:2:git status" ] \
        || fail_test "unexpected hits: ${_hits}"
}
