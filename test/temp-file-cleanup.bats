#!/usr/bin/env bats
# Acceptance tests for the temporary files and directories that
# src/scripts/check-changelog, src/scripts/benchmark-test-affected,
# src/scripts/check-ignored-files, src/scripts/check-zone-files and
# src/scripts/buildtest create: each is
# removed when the script dies or is terminated part-way through (Ctrl-C, or
# a killed hook), not only when it finishes normally. dash runs no EXIT trap
# for a signal that kills it, so a script that only traps EXIT leaks them.
#
# Every run gets a dedicated, empty TMPDIR, which must still be empty
# afterwards. The scripts are terminated by a fake command on PATH that sends
# SIGTERM to the script's own PID (recorded before the script starts) once
# the temporary files exist.

load test_helper

bats_require_minimum_version 1.5.0

setup() {
    FAKE_BIN="${BATS_TEST_TMPDIR}/bin"
    SCRIPT_TMPDIR="${BATS_TEST_TMPDIR}/tmp"
    PID_FILE="${BATS_TEST_TMPDIR}/script.pid"
    mkdir -p "${FAKE_BIN}" "${SCRIPT_TMPDIR}"
}

# run_script <command> [arg ...]
# Runs <command> with the fakes first on PATH and TMPDIR set to the dedicated
# directory, recording its PID in PID_FILE before it starts (exec keeps the
# PID). Sets $status and $output via bats run.
run_script() {
    run sh -c 'printf "%s" "$$" > "$1"; shift; exec "$@"' _ "${PID_FILE}" \
        env -u CLAUDECODE PATH="${FAKE_BIN}:${TEST_PATH}" TMPDIR="${SCRIPT_TMPDIR}" "$@"
}

# write_terminating_tool <command>
# Writes a fake <command> that sends SIGTERM to the script whose PID is in
# PID_FILE, the first time it runs, then runs the host's real <command>.
write_terminating_tool() {
    local _real
    _real="$(type -P "$1")" || fail_test "write_terminating_tool: host tool '$1' not found on PATH" || return 1
    write_tool "${FAKE_BIN}" "$1" "if [ -e '${PID_FILE}' ]; then
    _pid=\$(cat '${PID_FILE}')
    rm -f '${PID_FILE}'
    kill -TERM \"\$_pid\"
fi
exec '${_real}' \"\$@\""
}

# terminate_script_command
# The fake command body that sends SIGTERM to the script whose PID is in
# PID_FILE, for fakes that stand in for a tool rather than wrapping it.
terminate_script_command() {
    # shellcheck disable=SC2016 # the $(cat ...) expands when the fake runs
    printf 'kill -TERM "$(cat %s)"' "'${PID_FILE}'"
}

script_temp_removed() {
    [ -z "$(ls -A "${SCRIPT_TMPDIR}")" ] || fail_test "left in TMPDIR: $(ls -A "${SCRIPT_TMPDIR}")"
}

# make_plain_repo
# Creates an empty git repository with no hooks and prints its path.
make_plain_repo() {
    local _t="${BATS_TEST_TMPDIR}/repo"
    mkdir -p "${_t}"
    git -C "${_t}" init --quiet
    printf '%s' "${_t}"
}

# ── src/scripts/check-ignored-files ──────────────────────────────────────────

@test "check-ignored-files removes its temporary file when terminated mid-run" {
    local T
    T="$(make_plain_repo)"
    printf 'hello\n' > "${T}/file.txt"
    git -C "${T}" add file.txt
    write_terminating_tool git

    cd "${T}" || return 1
    run_script sh "${REPO_DIR}/src/scripts/check-ignored-files"

    [ "${status}" -eq 143 ] || fail_with_run_output "${status}" "${output}" 143
    script_temp_removed
}

# ── src/scripts/benchmark-test-affected ──────────────────────────────────────

@test "benchmark-test-affected removes its temporary files when terminated mid-run" {
    local T
    T="$(make_plain_repo)"
    mkdir -p "${T}/src/Foo" "${T}/src/Foo.Benchmark.Tests"
    printf '<Project Sdk="Microsoft.NET.Sdk"></Project>\n' > "${T}/src/Foo/Foo.csproj"
    printf '<Project Sdk="Microsoft.NET.Sdk">\n  <ItemGroup>\n    <ProjectReference Include="..\\Foo\\Foo.csproj" />\n  </ItemGroup>\n</Project>\n' \
        > "${T}/src/Foo.Benchmark.Tests/Foo.Benchmark.Tests.csproj"
    printf 'class Foo { }\n' > "${T}/src/Foo/Foo.cs"
    git -C "${T}" add src
    # awk only runs once the temporary files exist.
    write_terminating_tool awk

    run_script sh "${REPO_DIR}/src/scripts/benchmark-test-affected" "${T}/src"

    [ "${status}" -eq 143 ] || fail_with_run_output "${status}" "${output}" 143
    script_temp_removed
}

# ── src/scripts/check-zone-files ─────────────────────────────────────────────

@test "check-zone-files removes its working directory when terminated mid-run" {
    local T="${BATS_TEST_TMPDIR}/zones"
    mkdir -p "${T}"
    # shellcheck disable=SC2016 # $TTL is a zone file directive, not an expansion
    printf '$TTL 3600\n@ IN SOA ns.lan. hostmaster.lan. ( 1 3600 600 86400 3600 )\n' > "${T}/lan.db"
    # awk only runs once the working directory exists.
    write_terminating_tool awk

    run_script sh "${REPO_DIR}/src/scripts/check-zone-files" "${T}/lan.db"

    [ "${status}" -eq 143 ] || fail_with_run_output "${status}" "${output}" 143
    script_temp_removed
}

# ── src/scripts/check-changelog ──────────────────────────────────────────────

@test "check-changelog removes its reference changelog directory when terminated mid-run" {
    local T
    T="$(make_plain_repo)"
    git -C "${T}" remote add origin "git@github.com:credfeto/cs-template.git"
    printf '# Changelog\n' > "${T}/CHANGELOG.md"
    git -C "${T}" add CHANGELOG.md
    # A fake dotnet that reports the changelog tool installed, passes the lint
    # and terminates the script on the first reference changelog call, which
    # only runs once the reference directory exists.
    write_tool "${FAKE_BIN}" dotnet "if [ \"\$1\" = tool ] && [ \"\$2\" = list ]; then
    printf 'Package Id               Version  Commands   Manifest\n'
    printf 'credfeto.changelog.cmd   1.0.0    changelog  /fake\n'
    exit 0
fi
case \" \$* \" in
    *' -a '*) $(terminate_script_command) ;;
esac
exit 0"

    cd "${T}" || return 1
    run_script sh "${REPO_DIR}/src/scripts/check-changelog"

    [ "${status}" -eq 143 ] || fail_with_run_output "${status}" "${output}" 143
    script_temp_removed
}

# ── src/scripts/buildtest ────────────────────────────────────────────────────

# setup_publish_repo
# Creates a repo whose solution has one publishable project, with a source
# file staged, and a fake dotnet that reports a stable SDK, lists cscleanup
# as an installed tool and succeeds, except that `dotnet publish` runs
# $FAKE_DOTNET_PUBLISH (when set) and returns its status. Prints the repo
# path.
setup_publish_repo() {
    local _t
    _t="$(make_plain_repo)"
    mkdir -p "${_t}/src/Foo"
    printf '<Solution></Solution>\n' > "${_t}/src/Foo.slnx"
    printf '<Project Sdk="Microsoft.NET.Sdk">\n  <PropertyGroup>\n    <TargetFramework>net10.0</TargetFramework>\n    <IsPublishable>true</IsPublishable>\n  </PropertyGroup>\n</Project>\n' \
        > "${_t}/src/Foo/Foo.csproj"
    printf 'class Foo { }\n' > "${_t}/src/Foo/Foo.cs"
    git -C "${_t}" add src
    write_tool "${FAKE_BIN}" dotnet "case \"\$1\" in
    --version) printf '10.0.100\\n' ;;
    tool)
        printf 'Package Id                        Version      Commands\\n'
        printf 'credfeto.dotnet.repo.formatter    1.0.0        cscleanup\\n'
        ;;
    publish) [ -z \"\${FAKE_DOTNET_PUBLISH:-}\" ] || eval \"\$FAKE_DOTNET_PUBLISH\" ;;
esac"
    printf '%s' "${_t}"
}

@test "buildtest removes its publish output and report directories when publishing fails" {
    local T
    T="$(setup_publish_repo)"

    cd "${T}" || return 1
    run_script FAKE_DOTNET_PUBLISH="exit 1" CLAUDECODE=1 sh "${REPO_DIR}/src/scripts/buildtest"

    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"Publish failed: ./Foo/Foo.csproj (framework: net10.0)"* ]]
    script_temp_removed
}

@test "buildtest removes its publish output and report directories when terminated mid-publish" {
    local T
    T="$(setup_publish_repo)"

    cd "${T}" || return 1
    run_script FAKE_DOTNET_PUBLISH="$(terminate_script_command)" CLAUDECODE=1 sh "${REPO_DIR}/src/scripts/buildtest"

    [ "${status}" -eq 143 ] || fail_with_run_output "${status}" "${output}" 143
    script_temp_removed
}

@test "buildtest removes each publish output directory once that publish succeeds" {
    local T
    T="$(setup_publish_repo)"

    cd "${T}" || return 1
    run_script CLAUDECODE=1 sh "${REPO_DIR}/src/scripts/buildtest"

    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
    [[ "${output}" == *"Publishing..."* ]]
    script_temp_removed
}
