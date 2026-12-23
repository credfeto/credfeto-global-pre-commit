#!/usr/bin/env bats
# Acceptance tests for src/scripts/check-lowercase-extensions and its step in
# src/hooks/pre-commit: file extensions must be lower case.

load test_helper

CHECK_LOWERCASE_EXTENSIONS="${REPO_DIR}/src/scripts/check-lowercase-extensions"

# run_check <cwd> [--all-files]
# Runs check-lowercase-extensions from <cwd>. Sets $status and $output.
run_check() {
    run_script_check "${CHECK_LOWERCASE_EXTENSIONS}" "$@"
}

# run_script_check <script> <cwd> [--all-files]
# Runs <script> from <cwd>. Sets $status and $output.
run_script_check() {
    run sh -c 'cd "$1" && shift && sh "$@"' _ "$2" "$1" "${@:3}"
}

# make_allow_listed_check <extensions>
# Copies the check, with lib/mode-arg.sh beside it, into the test's temporary
# directory with ALLOWED_EXTENSIONS set to <extensions> in place of whatever
# list it holds, and prints the copy's path. Fails when the script has no
# ALLOWED_EXTENSIONS line to replace.
make_allow_listed_check() {
    local _dir="${BATS_TEST_TMPDIR}/allow-listed-scripts"
    mkdir -p "${_dir}/lib"
    cp "${REPO_DIR}/src/scripts/lib/mode-arg.sh" "${_dir}/lib/mode-arg.sh"
    sed "s/^ALLOWED_EXTENSIONS=\"[^\"]*\"\$/ALLOWED_EXTENSIONS=\"$1\"/" \
        "${CHECK_LOWERCASE_EXTENSIONS}" > "${_dir}/check-lowercase-extensions"
    grep -qxF "ALLOWED_EXTENSIONS=\"$1\"" "${_dir}/check-lowercase-extensions" \
        || fail_test "check-lowercase-extensions has no ALLOWED_EXTENSIONS line to replace"
    printf '%s' "${_dir}/check-lowercase-extensions"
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

# ── src/scripts/check-lowercase-extensions ───────────────────────────────────

@test "check-lowercase-extensions rejects staged files with upper-case extensions and names them" {
    local T
    T="$(make_repo feature/lowercase-extensions-staged)"
    mkdir -p "${T}/sub" "${T}/src"
    printf 'hello\n' > "${T}/Foo.CS"
    printf 'hello\n' > "${T}/src/Foo.CsProj"
    printf 'hello\n' > "${T}/plain.txt"
    git -C "${T}" add -- Foo.CS src/Foo.CsProj plain.txt
    # Run from a subdirectory: the names must still be repo-root-relative.
    run_check "${T}/sub"
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"File extensions must be lower case"* ]]
    [[ "${output}" == *"  Foo.CS"* ]]
    [[ "${output}" == *"  src/Foo.CsProj"* ]]
    [[ "${output}" != *"plain.txt"* ]]
}

@test "check-lowercase-extensions passes lower-case, extensionless, dot-file and multi-dot names" {
    local T
    T="$(make_repo feature/lowercase-extensions-pass)"
    mkdir -p "${T}/Src.Dir"
    printf 'hello\n' > "${T}/Foo.cs"
    printf 'hello\n' > "${T}/Makefile"
    printf 'hello\n' > "${T}/.Rprofile"
    printf 'hello\n' > "${T}/appsettings.Development.json"
    printf 'hello\n' > "${T}/Src.Dir/README"
    printf 'hello\n' > "${T}/trailing."
    git -C "${T}" add -- Foo.cs Makefile .Rprofile appsettings.Development.json Src.Dir/README trailing.
    run_check "${T}"
    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
}

@test "check-lowercase-extensions checks the extension of a dot-file that has one" {
    local T
    T="$(make_repo feature/lowercase-extensions-dot-file)"
    printf 'hello\n' > "${T}/.env.Local"
    git -C "${T}" add -- .env.Local
    run_check "${T}"
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"  .env.Local"* ]]
}

@test "check-lowercase-extensions rejects a Dockerfile with an upper-case suffix" {
    local T
    T="$(make_repo feature/lowercase-extensions-dockerfile)"
    printf 'FROM scratch\n' > "${T}/Dockerfile.Production"
    git -C "${T}" add -- Dockerfile.Production
    run_check "${T}"
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"  Dockerfile.Production"* ]]
}

@test "check-lowercase-extensions passes an allow-listed extension only in its listed spelling" {
    local T _check
    T="$(make_repo feature/lowercase-extensions-allow-list)"
    _check="$(make_allow_listed_check 'eXample Other')"
    printf 'hello\n' > "${T}/listed.eXample"
    printf 'hello\n' > "${T}/upper.EXAMPLE"
    printf 'hello\n' > "${T}/title.Example"
    printf 'hello\n' > "${T}/lower.example"
    printf 'hello\n' > "${T}/second.other"
    git -C "${T}" add -- listed.eXample upper.EXAMPLE title.Example lower.example second.other
    run_script_check "${_check}" "${T}"
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"Listed extensions must use their listed spelling"* ]]
    [[ "${output}" == *"  upper.EXAMPLE (use .eXample)"* ]]
    [[ "${output}" == *"  title.Example (use .eXample)"* ]]
    [[ "${output}" == *"  lower.example (use .eXample)"* ]]
    [[ "${output}" == *"  second.other (use .Other)"* ]]
    [[ "${output}" != *"listed.eXample"* ]]
    [[ "${output}" != *"File extensions must be lower case"* ]]
}

@test "check-lowercase-extensions passes when every staged extension is allow-listed or lower case" {
    local T _check
    T="$(make_repo feature/lowercase-extensions-allow-list-pass)"
    _check="$(make_allow_listed_check 'eXample Other')"
    printf 'hello\n' > "${T}/listed.eXample"
    printf 'hello\n' > "${T}/second.Other"
    printf 'hello\n' > "${T}/plain.txt"
    git -C "${T}" add -- listed.eXample second.Other plain.txt
    run_script_check "${_check}" "${T}"
    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
}

@test "check-lowercase-extensions reports upper-case and wrong-spelling offenders under their own headings" {
    local T _check
    T="$(make_repo feature/lowercase-extensions-allow-list-headings)"
    _check="$(make_allow_listed_check 'eXample')"
    printf 'hello\n' > "${T}/file.TXT"
    printf 'hello\n' > "${T}/listed.example"
    git -C "${T}" add -- file.TXT listed.example
    run_script_check "${_check}" "${T}"
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"File extensions must be lower case; rename these files:"*"  file.TXT"*"Listed extensions must use their listed spelling; rename these files:"*"  listed.example (use .eXample)"* ]]
    [[ "${output}" != *"file.TXT (use"* ]]
}

@test "check-lowercase-extensions passes staged JetBrains DotSettings files" {
    local T
    T="$(make_repo feature/lowercase-extensions-dotsettings)"
    printf 'hello\n' > "${T}/Foo.sln.DotSettings"
    printf 'hello\n' > "${T}/Foo.slnx.DotSettings"
    printf 'hello\n' > "${T}/file.txt"
    git -C "${T}" add -- Foo.sln.DotSettings Foo.slnx.DotSettings file.txt
    run_check "${T}"
    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
}

@test "check-lowercase-extensions --all-files passes a tracked JetBrains DotSettings file" {
    local T
    T="$(make_repo feature/lowercase-extensions-dotsettings-all-files)"
    printf 'hello\n' > "${T}/Foo.slnx.DotSettings"
    commit_without_hooks "${T}" . > /dev/null
    run_check "${T}" --all-files
    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
}

@test "check-lowercase-extensions rejects each other spelling of DotSettings and names the required one" {
    local T _i _name
    # Sort order: unsorted; lower, mixed, upper, then title case
    local -a _spellings=(dotsettings dOtSeTtInGs DOTSETTINGS Dotsettings)
    T="$(make_repo feature/lowercase-extensions-dotsettings-spellings)"
    # A numbered stem per file, so no two names differ only in case.
    for _i in "${!_spellings[@]}"; do
        _name="Foo${_i}.slnx.${_spellings[_i]}"
        printf 'hello\n' > "${T}/${_name}"
        git -C "${T}" add -- "${_name}"
    done
    run_check "${T}"
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"Listed extensions must use their listed spelling"* ]] \
        || fail_test "no listed-spelling heading: ${output}"
    for _i in "${!_spellings[@]}"; do
        _name="Foo${_i}.slnx.${_spellings[_i]}"
        [[ "${output}" == *"  ${_name} (use .DotSettings)"* ]] \
            || fail_test "${_name} not reported with .DotSettings: ${output}"
    done
}

@test "check-lowercase-extensions --all-files rejects a tracked lower-case dotsettings file" {
    local T
    T="$(make_repo feature/lowercase-extensions-dotsettings-lower-all-files)"
    printf 'hello\n' > "${T}/Foo.slnx.dotsettings"
    commit_without_hooks "${T}" . > /dev/null
    run_check "${T}" --all-files
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"  Foo.slnx.dotsettings (use .DotSettings)"* ]]
}

@test "check-lowercase-extensions still rejects an upper-case extension that is not listed" {
    local T
    T="$(make_repo feature/lowercase-extensions-unlisted-upper)"
    printf 'hello\n' > "${T}/file.TXT"
    printf 'hello\n' > "${T}/file.txt"
    git -C "${T}" add -- file.TXT file.txt
    run_check "${T}"
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"File extensions must be lower case; rename these files:"* ]]
    [[ "${output}" == *"  file.TXT"* ]]
    [[ "${output}" != *"file.txt"* ]]
    [[ "${output}" != *"Listed extensions must use their listed spelling"* ]]
}

@test "check-lowercase-extensions passes a staged deletion of a file with an upper-case extension" {
    local T
    T="$(make_repo feature/lowercase-extensions-deletion)"
    printf 'hello\n' > "${T}/Foo.CS"
    printf 'hello\n' > "${T}/plain.txt"
    commit_without_hooks "${T}" . > /dev/null
    git -C "${T}" rm --quiet -- Foo.CS
    printf 'changed\n' > "${T}/plain.txt"
    git -C "${T}" add -- plain.txt
    run_check "${T}"
    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
}

@test "check-lowercase-extensions rejects a staged rename to an upper-case extension" {
    local T
    T="$(make_repo feature/lowercase-extensions-rename)"
    printf 'hello\n' > "${T}/Foo.cs"
    commit_without_hooks "${T}" . > /dev/null
    git -C "${T}" mv -- Foo.cs Foo.CS
    run_check "${T}"
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"  Foo.CS"* ]]
}

@test "check-lowercase-extensions ignores a tracked upper-case extension that is not staged" {
    local T
    T="$(make_repo feature/lowercase-extensions-unstaged)"
    printf 'hello\n' > "${T}/Foo.CS"
    commit_without_hooks "${T}" . > /dev/null
    printf 'hello\n' > "${T}/plain.txt"
    git -C "${T}" add -- plain.txt
    run_check "${T}"
    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
}

@test "check-lowercase-extensions --all-files rejects a tracked file with an upper-case extension" {
    local T
    T="$(make_repo feature/lowercase-extensions-all-files)"
    mkdir -p "${T}/dir"
    printf 'hello\n' > "${T}/dir/Bar.TXT"
    commit_without_hooks "${T}" . > /dev/null
    run_check "${T}" --all-files
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"  dir/Bar.TXT"* ]]
}

@test "check-lowercase-extensions --all-files passes when every tracked extension is lower case" {
    local T
    T="$(make_repo feature/lowercase-extensions-all-files-clean)"
    printf 'hello\n' > "${T}/plain.txt"
    commit_without_hooks "${T}" . > /dev/null
    run_check "${T}" --all-files
    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
}

@test "check-lowercase-extensions rejects an unknown argument" {
    local T
    T="$(make_repo feature/lowercase-extensions-bad-arg)"
    run_check "${T}" --bogus
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"unknown argument: --bogus"* ]]
}

# ── src/hooks/pre-commit ─────────────────────────────────────────────────────

@test "hook rejects a staged file with an upper-case extension" {
    local T
    T="$(make_empty_config_repo feature/lowercase-extensions-hook)"
    printf 'hello\n' > "${T}/Foo.TXT"
    git -C "${T}" add -- Foo.TXT
    run_hook "${T}"
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"  Foo.TXT"* ]]
    [[ "${output}" == *"file extensions must be lower case"* ]]
    [[ "${output}" == *"ALLOWED_EXTENSIONS"* ]]
}

@test "hook --all-files rejects a tracked file with an upper-case extension" {
    local T
    T="$(make_empty_config_repo feature/lowercase-extensions-hook-all-files)"
    printf 'hello\n' > "${T}/Foo.TXT"
    commit_without_hooks "${T}" Foo.TXT > /dev/null
    run_isolated "${T}" "${TEST_PATH}" sh "${HOOK}" --all-files
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"  Foo.TXT"* ]]
    [[ "${output}" == *"file extensions must be lower case"* ]]
}

@test "hook passes a commit that deletes a file with an upper-case extension" {
    local T
    T="$(make_empty_config_repo feature/lowercase-extensions-hook-deletion)"
    printf 'hello\n' > "${T}/Foo.TXT"
    printf 'hello\n' > "${T}/plain.txt"
    commit_without_hooks "${T}" . > /dev/null
    git -C "${T}" rm --quiet -- Foo.TXT
    printf 'changed\n' > "${T}/plain.txt"
    git -C "${T}" add -- plain.txt
    run_hook "${T}"
    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
}

@test "hook rejects a staged lower-case dotsettings file" {
    local T
    T="$(make_empty_config_repo feature/lowercase-extensions-hook-dotsettings-lower)"
    printf 'hello\n' > "${T}/Foo.slnx.dotsettings"
    git -C "${T}" add -- Foo.slnx.dotsettings
    run_hook "${T}"
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"  Foo.slnx.dotsettings (use .DotSettings)"* ]]
    [[ "${output}" == *"must use its listed spelling"* ]]
}

@test "hook passes a staged JetBrains DotSettings file" {
    local T
    T="$(make_empty_config_repo feature/lowercase-extensions-hook-dotsettings)"
    printf 'hello\n' > "${T}/Foo.slnx.DotSettings"
    git -C "${T}" add -- Foo.slnx.DotSettings
    run_hook "${T}"
    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
}
