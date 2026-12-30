#!/usr/bin/env bats
# Acceptance tests for the --system path of install: the system git config it
# writes through sudo must end up readable by every user even when the caller's
# umask is restrictive, because sudo keeps that umask, and one an earlier
# install left unreadable must be repaired before the dependency step, which
# runs git as the user. Only read bits are added, so other mode bits an admin
# chose are kept. Also covers making the listed files executable (readable and
# executable by all users, with a sudo retry, for --system, so a checkout made
# under umask 027 works for every user), dying under --system when other users
# cannot read the hooks or scripts directory or traverse a directory above the
# hooks, and linking or copying the wrappers and
# composite-action-lint for each install mode, refusing a cross-scope install
# or dying when the other scope's config cannot be read, running
# verify-install after check-setup and dying when it fails, and guards that
# install-deps-arch never calls an AUR helper or makepkg, since everything it
# installs comes from pacman repos or releases.
#
# Never runs the real installer or real sudo: install is copied into a temp
# tree with stub dependency/setup scripts, and sudo and git are fakes on PATH
# that write to a temp stand-in for the system config. The stand-in's
# directory name holds a double quote, a backslash and a space, so a path that
# is quoted or has its backslashes interpreted on the way back from git fails.
# The host's distro never matters: a stand-in os-release names Arch.

load test_helper

bats_require_minimum_version 1.5.0

setup() {
    STAGE="${BATS_TEST_TMPDIR}/stage"
    FAKE_BIN="${BATS_TEST_TMPDIR}/bin"
    FAKE_ETC_DIR="${BATS_TEST_TMPDIR}/etc \"dir\"\\x"
    mkdir -p "${STAGE}" "${BATS_TEST_TMPDIR}/home" "${FAKE_ETC_DIR}"

    cp "${REPO_DIR}/install" "${STAGE}/install"
    cp -R "${REPO_DIR}/src" "${STAGE}/src"
    local _stub
    # Sort order: alphabetical, ascending, case-insensitive
    for _stub in acceptance-test check-setup; do
        printf '#!/bin/sh\nexit 0\n' > "${STAGE}/${_stub}"
        chmod +x "${STAGE}/${_stub}"
    done
    write_fake_verify_install
    # The real dependency step can run git as the user (the nvm installer on
    # Debian), so the stub does too and records that git worked.
    # Sort order: alphabetical, ascending, case-insensitive
    for _stub in install-deps-arch install-deps-debian; do
        cat > "${STAGE}/${_stub}" <<'EOF'
#!/bin/sh
git config --get user.name > /dev/null
[ $? -le 1 ] || exit 1
: > "$FAKE_DEPS_RAN_MARKER"
EOF
        chmod +x "${STAGE}/${_stub}"
    done
    # Opened to every user whatever the runner's umask, so only a test that
    # narrows a mode sees a checkout other users cannot use.
    chmod -R a+rX "${STAGE}"
    # The walk up from the hooks directory stops at the stage, because bats'
    # own temp directories above it are private to the runner.
    export SYSTEM_TRAVERSAL_TOP_TEST_OVERRIDE="${STAGE}"

    write_fake_sudo "${FAKE_BIN}"

    # Logs each call, marked root when run through the fake sudo, and with
    # FAKE_CHMOD_FAIL set refuses every non-root call as chmod does on a file
    # the caller does not own; otherwise hands over to the real chmod.
    export FAKE_REAL_CHMOD
    FAKE_REAL_CHMOD="$(command -v chmod)"
    cat > "${FAKE_BIN}/chmod" <<'EOF'
#!/bin/sh
_caller=user
[ -z "${FAKE_SUDO_AS_ROOT:-}" ] || _caller=root
[ -z "${FAKE_CHMOD_LOG:-}" ] || printf '%s %s\n' "$_caller" "$*" >> "$FAKE_CHMOD_LOG"
if [ -n "${FAKE_CHMOD_FAIL:-}" ] && [ -z "${FAKE_SUDO_AS_ROOT:-}" ]; then
    printf "chmod: changing permissions of '%s': Operation not permitted\n" "$2" >&2
    exit 1
fi
exec "$FAKE_REAL_CHMOD" "$@"
EOF
    chmod +x "${FAKE_BIN}/chmod"

    # Models how real git reads the system config: the test user owns the
    # stand-in, so a non-root read is judged by its "other" read bit, as it
    # would be for a root-owned file. var GIT_CONFIG_SYSTEM prints the path
    # whether or not the file exists, as git 2.42+ does, or with
    # FAKE_GIT_FAIL_VAR set rejects the variable with exit 129, as older git
    # does. The other scope's core.hooksPath is unset unless
    # FAKE_GIT_OTHER_SCOPE_STATUS gives the exit status of reading it, with
    # FAKE_GIT_OTHER_SCOPE_VALUE printed when that status is 0 and
    # FAKE_GIT_OTHER_SCOPE_STDERR printed to stderr when set, as real git
    # warns about a config it cannot open.
    cat > "${FAKE_BIN}/git" <<'EOF'
#!/bin/sh
system_config_unreadable() {
    [ -e "$FAKE_SYSTEM_GITCONFIG" ] && [ -z "${FAKE_SUDO_AS_ROOT:-}" ] || return 1
    case "$(stat -c %a "$FAKE_SYSTEM_GITCONFIG")" in
        *[4-7]) return 1 ;;
    esac
    printf "fatal: unable to access '%s': Permission denied\n" "$FAKE_SYSTEM_GITCONFIG" >&2
}
case "$*" in
    "config --global --get core.hooksPath" | "config --system --get core.hooksPath")
        _status="${FAKE_GIT_OTHER_SCOPE_STATUS:-1}"
        [ -z "${FAKE_GIT_OTHER_SCOPE_STDERR:-}" ] || printf '%s\n' "$FAKE_GIT_OTHER_SCOPE_STDERR" >&2
        [ "$_status" -ne 0 ] || printf '%s\n' "$FAKE_GIT_OTHER_SCOPE_VALUE"
        exit "$_status"
        ;;
    "config --global core.hooksPath "*)
        ;;
    "config --get user.name")
        ! system_config_unreadable || exit 128
        exit 1
        ;;
    "config --system --list")
        [ -e "$FAKE_SYSTEM_GITCONFIG" ] || exit 128
        ! system_config_unreadable || exit 128
        cat "$FAKE_SYSTEM_GITCONFIG"
        ;;
    "-C / var GIT_CONFIG_SYSTEM")
        if [ -n "${FAKE_GIT_FAIL_VAR:-}" ]; then
            printf 'usage: git var (-l | <variable>)\n' >&2
            exit 129
        fi
        printf '%s\n' "$FAKE_SYSTEM_GITCONFIG"
        ;;
    "config --system core.hooksPath "*)
        [ -z "${FAKE_GIT_FAIL_WRITE:-}" ] || exit 1
        printf '[core]\n\thooksPath = %s\n' "$4" > "$FAKE_SYSTEM_GITCONFIG"
        ;;
    *)
        printf 'fake git: unexpected arguments: %s\n' "$*" >&2
        exit 2
        ;;
esac
EOF
    chmod +x "${FAKE_BIN}/git"

    # Stands in for the host's go, which is often on TEST_PATH, so no test
    # depends on the host's Go bin directory. Its GOPATH has no tools until a
    # test adds one. GOBIN is unset unless a test sets FAKE_GOBIN, and every
    # go env call fails when FAKE_GO_ENV_FAIL is set.
    export FAKE_GOPATH="${BATS_TEST_TMPDIR}/gopath"
    mkdir -p "${FAKE_GOPATH}/bin"
    cat > "${FAKE_BIN}/go" <<'EOF'
#!/bin/sh
[ -z "${FAKE_GO_ENV_FAIL:-}" ] || exit 1
case "$*" in
    "env GOBIN") printf '%s\n' "${FAKE_GOBIN:-}" ;;
    "env GOPATH") printf '%s\n' "$FAKE_GOPATH" ;;
    *) exit 2 ;;
esac
EOF
    chmod +x "${FAKE_BIN}/go"

    # Every install sees this, so a --system install never writes into the
    # real /usr/local/bin.
    export SYSTEM_BIN_DIR_TEST_OVERRIDE="${BATS_TEST_TMPDIR}/system-bin"
    mkdir -p "${SYSTEM_BIN_DIR_TEST_OVERRIDE}"

    FAKE_OS_RELEASE="${BATS_TEST_TMPDIR}/os-release"
    printf 'ID=arch\n' > "${FAKE_OS_RELEASE}"

    export FAKE_SYSTEM_GITCONFIG="${FAKE_ETC_DIR}/gitconfig"
    export FAKE_DEPS_RAN_MARKER="${BATS_TEST_TMPDIR}/deps-ran"
}

# Stands in for verify-install, so no test depends on the host's tools. It
# appends its name to FAKE_ORDER_LOG when that is set, and exits with
# FAKE_VERIFY_INSTALL_STATUS (0 by default), naming a problem when that is not 0.
write_fake_verify_install() {
    cat > "${STAGE}/src/scripts/verify-install" <<'EOF'
#!/bin/sh
[ -z "${FAKE_ORDER_LOG:-}" ] || printf 'verify-install\n' >> "$FAKE_ORDER_LOG"
_status="${FAKE_VERIFY_INSTALL_STATUS:-0}"
[ "$_status" -eq 0 ] || printf '  hook fake: fake-tool not found on PATH\n' >&2
exit "$_status"
EOF
    chmod +x "${STAGE}/src/scripts/verify-install"
}

# run_system_install [NAME=value ...]
# Each NAME=value is set in the installer's environment, so a test can make a
# fake fail without exporting into its own shell.
run_system_install() {
    umask 027
    run_installer --system "$@"
}

# run_user_install [NAME=value ...]
# As run_system_install, without --system.
run_user_install() {
    run_installer "" "$@"
}

# run_installer FLAG [NAME=value ...]
# Runs the staged install in the fake environment, passing FLAG when it is
# not empty.
run_installer() {
    local _flag="$1"
    shift
    run env HOME="${BATS_TEST_TMPDIR}/home" PATH="${FAKE_BIN}:${TEST_PATH}" \
        OS_RELEASE_TEST_OVERRIDE="${FAKE_OS_RELEASE}" "$@" "${STAGE}/install" ${_flag:+"${_flag}"}
}

# Writes the stand-in system config with the given content and mode.
write_system_config() {
    printf '%s' "$1" > "${FAKE_SYSTEM_GITCONFIG}"
    chmod "$2" "${FAKE_SYSTEM_GITCONFIG}"
}

system_config_mode() {
    stat -c %a "${FAKE_SYSTEM_GITCONFIG}"
}

system_config_has_hooks_path() {
    grep -Fq "hooksPath = ${STAGE}/src/hooks" "${FAKE_SYSTEM_GITCONFIG}"
}

@test "system install creates the system git config world-readable under umask 027" {
    run_system_install

    [ "${status}" -eq 0 ]
    [ -e "${FAKE_DEPS_RAN_MARKER}" ]
    [ "$(system_config_mode)" = "644" ]
    system_config_has_hooks_path
}

@test "system install repairs an unreadable system git config before the dependency step runs git" {
    write_system_config 'stale' 0640

    run_system_install

    [ "${status}" -eq 0 ]
    [ -e "${FAKE_DEPS_RAN_MARKER}" ]
    [ "$(system_config_mode)" = "644" ]
    system_config_has_hooks_path
}

@test "system install repairs an unreadable system git config that has no entries" {
    write_system_config '[core]
' 0640

    run_system_install

    [ "${status}" -eq 0 ]
    [ -e "${FAKE_DEPS_RAN_MARKER}" ]
    [ "$(system_config_mode)" = "644" ]
    system_config_has_hooks_path
}

@test "system install only adds read bits, keeping a group-writable mode an admin chose" {
    write_system_config 'stale' 0660

    run_system_install

    [ "${status}" -eq 0 ]
    [ -e "${FAKE_DEPS_RAN_MARKER}" ]
    [ "$(system_config_mode)" = "664" ]
    system_config_has_hooks_path
}

@test "system install dies before the dependency step when an unreadable system git config cannot be repaired" {
    write_system_config 'stale' 0640

    run_system_install FAKE_SUDO_FAIL_COMMAND=chmod

    [ "${status}" -eq 1 ]
    [[ "${output}" == *"Failed to make the system git config (${FAKE_SYSTEM_GITCONFIG}) world-readable"* ]]
    [ ! -e "${FAKE_DEPS_RAN_MARKER}" ]
    [ "$(cat "${FAKE_SYSTEM_GITCONFIG}")" = "stale" ]
}

@test "system install repairs an unreadable, empty system git config" {
    write_system_config '' 0640

    run_system_install

    [ "${status}" -eq 0 ]
    [ -e "${FAKE_DEPS_RAN_MARKER}" ]
    [ "$(system_config_mode)" = "644" ]
    system_config_has_hooks_path
}

@test "system install skips the repair before the dependency step when the system git config is missing" {
    local _sudo_log="${BATS_TEST_TMPDIR}/sudo.log"

    run_system_install FAKE_SUDO_LOG="${_sudo_log}"

    [ "${status}" -eq 0 ]
    [ -e "${FAKE_DEPS_RAN_MARKER}" ]
    grep -Fxq "test -e ${FAKE_SYSTEM_GITCONFIG}" "${_sudo_log}"
    # Only the chmod after writing the config, none for the missing file.
    [ "$(grep -c '^chmod ' "${_sudo_log}")" -eq 1 ]
    [ "$(system_config_mode)" = "644" ]
}

@test "system install falls back to the distro location when git cannot report the system git config path" {
    write_system_config 'stale' 0640

    run_system_install FAKE_GIT_FAIL_VAR=1 \
        SYSTEM_GIT_CONFIG_FALLBACK_TEST_OVERRIDE="${FAKE_SYSTEM_GITCONFIG}"

    [ "${status}" -eq 0 ]
    [ -e "${FAKE_DEPS_RAN_MARKER}" ]
    [ "$(system_config_mode)" = "644" ]
    system_config_has_hooks_path
}

@test "system install's fallback location is /etc/gitconfig" {
    # The fake sudo refuses every chmod, so /etc/gitconfig is never changed;
    # the install dies at whichever repair reaches it first.
    run_system_install FAKE_GIT_FAIL_VAR=1 FAKE_SUDO_FAIL_COMMAND=chmod

    [ "${status}" -eq 1 ]
    [[ "${output}" == *"Failed to make the system git config (/etc/gitconfig) world-readable"* ]]
}

@test "system install dies before the dependency step when sudo fails to locate an unreadable system git config" {
    write_system_config 'stale' 0640

    run_system_install FAKE_SUDO_FAIL_COMMAND=true

    [ "${status}" -eq 1 ]
    [[ "${output}" == *"Failed to run sudo to locate the system git config"* ]]
    [ ! -e "${FAKE_DEPS_RAN_MARKER}" ]
    [ "$(system_config_mode)" = "640" ]
}

@test "system install dies when writing the system git config fails" {
    run_system_install FAKE_GIT_FAIL_WRITE=1

    [ "${status}" -eq 1 ]
    [[ "${output}" == *"Failed to set core.hooksPath in the system git config"* ]]
}

@test "system install dies when sudo fails to locate the system git config after writing it" {
    write_system_config 'stale' 0644

    run_system_install FAKE_SUDO_FAIL_COMMAND=true

    [ "${status}" -eq 1 ]
    [ -e "${FAKE_DEPS_RAN_MARKER}" ]
    system_config_has_hooks_path
    [[ "${output}" == *"Failed to run sudo to locate the system git config"* ]]
}

@test "system install dies when making the system git config world-readable fails" {
    run_system_install FAKE_SUDO_FAIL_COMMAND=chmod

    [ "${status}" -eq 1 ]
    [[ "${output}" == *"Failed to make the system git config (${FAKE_SYSTEM_GITCONFIG}) world-readable"* ]]
}

@test "system install runs no chmod on a listed file when every one is already readable and executable by all users" {
    local _chmod_log="${BATS_TEST_TMPDIR}/chmod.log"
    # Created empty so the no-match check below does not depend on some other
    # chmod call having written the log.
    : > "${_chmod_log}"

    run_system_install FAKE_CHMOD_LOG="${_chmod_log}" FAKE_CHMOD_FAIL=1

    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
    # Exit 1 is no match; a missing or unreadable log exits 2 and fails.
    run -1 grep -Eq -- ' (a\+rx|\+x) ' "${_chmod_log}"
    system_config_has_hooks_path
}

@test "system install retries a refused chmod a+rx with sudo and goes on to set core.hooksPath" {
    local _chmod_log="${BATS_TEST_TMPDIR}/chmod.log"
    local _sudo_log="${BATS_TEST_TMPDIR}/sudo.log"
    local _script="${STAGE}/src/scripts/run-bats"
    chmod a-x "${_script}"

    run_system_install FAKE_CHMOD_LOG="${_chmod_log}" FAKE_SUDO_LOG="${_sudo_log}" FAKE_CHMOD_FAIL=1

    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
    grep -Fxq "user a+rx ${_script}" "${_chmod_log}"
    grep -Fxq "root a+rx ${_script}" "${_chmod_log}"
    grep -Fxq "chmod a+rx ${_script}" "${_sudo_log}"
    # Only the file that was not executable is changed.
    [ "$(grep -c -- ' a+rx ' "${_chmod_log}")" -eq 2 ]
    [ "$(stat -c %a "${_script}")" = "755" ]
    system_config_has_hooks_path
}

@test "system install dies naming the file when the sudo chmod a+rx retry fails" {
    local _script="${STAGE}/src/scripts/run-bats"
    chmod a-x "${_script}"

    run_system_install FAKE_CHMOD_FAIL=1 FAKE_SUDO_FAIL_COMMAND=chmod

    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"Failed to make ${_script} readable and executable by all users, even with sudo"* ]]
    [ ! -e "${FAKE_DEPS_RAN_MARKER}" ]
    [ ! -e "${FAKE_SYSTEM_GITCONFIG}" ]
}

# Re-copies the stage's src under umask 027, as a checkout cloned under that
# umask is: 0750 directories and executables, 0640 other files.
restage_src_under_umask_027() {
    rm -rf "${STAGE}/src"
    (umask 027 && cp -R "${REPO_DIR}/src" "${STAGE}/src" && write_fake_verify_install)
}

# Opens the directories leading to the hooks and scripts to other users, as an
# admin would, leaving the files as the umask made them.
open_src_directories() {
    chmod o+rx "${STAGE}/src" "${STAGE}/src/hooks" "${STAGE}/src/scripts"
}

# Sort order: the order git runs the hooks for a commit and push
LISTED_HOOKS="pre-commit commit-msg pre-push"

@test "system install makes the hooks of a checkout made under umask 027 readable and executable by all users" {
    restage_src_under_umask_027
    open_src_directories
    [ "$(stat -c %a "${STAGE}/src/hooks/pre-commit")" = "750" ]

    run_system_install

    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
    local _hook
    for _hook in ${LISTED_HOOKS}; do
        [ "$(stat -c %a "${STAGE}/src/hooks/${_hook}")" = "755" ]
    done
    [ "$(stat -c %a "${STAGE}/src/scripts/run-bats")" = "755" ]
    [ "$(stat -c %a "${STAGE}/src/scripts/verify-install")" = "755" ]
    system_config_has_hooks_path
}

@test "system install dies naming the hooks directory of a checkout made under umask 027" {
    restage_src_under_umask_027

    run_system_install

    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"Other users cannot use the hooks: ${STAGE}/src/hooks is not readable and traversable by other users."* ]]
    [[ "${output}" == *"Fix it with: chmod o+rx ${STAGE}/src/hooks"* ]]
    [[ "${output}" == *"or clone this repository into a shared location such as /opt"* ]]
    [ ! -e "${FAKE_DEPS_RAN_MARKER}" ]
    [ ! -e "${FAKE_SYSTEM_GITCONFIG}" ]
}

@test "system install dies naming the hooks directory when other users cannot read it" {
    chmod o-r "${STAGE}/src/hooks"

    run_system_install

    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"${STAGE}/src/hooks is not readable and traversable by other users."* ]]
    [ ! -e "${FAKE_DEPS_RAN_MARKER}" ]
    [ ! -e "${FAKE_SYSTEM_GITCONFIG}" ]
}

@test "system install dies naming the scripts directory when other users cannot read it" {
    chmod o-r "${STAGE}/src/scripts"

    run_system_install

    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"${STAGE}/src/scripts is not readable and traversable by other users."* ]]
    [[ "${output}" == *"Fix it with: chmod o+rx ${STAGE}/src/scripts"* ]]
    [ ! -e "${FAKE_DEPS_RAN_MARKER}" ]
    [ ! -e "${FAKE_SYSTEM_GITCONFIG}" ]
}

@test "system install dies naming the non-traversable directory nearest the hooks" {
    chmod o-x "${STAGE}" "${STAGE}/src"

    run_system_install

    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"Other users cannot use the hooks: ${STAGE}/src is not traversable by other users."* ]]
    [[ "${output}" == *"Fix it with: chmod o+x ${STAGE}/src"* ]]
    [[ "${output}" != *"${STAGE} is not traversable"* ]]
    [ ! -e "${FAKE_DEPS_RAN_MARKER}" ]
    [ ! -e "${FAKE_SYSTEM_GITCONFIG}" ]
}

@test "system install checks every directory up to the top of the walk" {
    chmod o-x "${STAGE}"

    run_system_install

    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"Other users cannot use the hooks: ${STAGE} is not traversable by other users."* ]]
    [ ! -e "${FAKE_DEPS_RAN_MARKER}" ]
    [ ! -e "${FAKE_SYSTEM_GITCONFIG}" ]
}

@test "system install walks above the checkout towards / when no top is set" {
    chmod o-x "${BATS_TEST_TMPDIR}"

    run_system_install SYSTEM_TRAVERSAL_TOP_TEST_OVERRIDE=

    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"Other users cannot use the hooks: ${BATS_TEST_TMPDIR} is not traversable by other users."* ]]
    [ ! -e "${FAKE_DEPS_RAN_MARKER}" ]
    [ ! -e "${FAKE_SYSTEM_GITCONFIG}" ]
}

@test "per-user install keeps plain chmod +x and ignores directories other users cannot traverse" {
    local _chmod_log="${BATS_TEST_TMPDIR}/chmod.log"
    local _script="${STAGE}/src/scripts/run-bats"
    restage_src_under_umask_027
    chmod a-x "${_script}"

    umask 027
    run_user_install FAKE_CHMOD_LOG="${_chmod_log}"

    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
    [[ "${output}" != *"Other users cannot use the hooks"* ]]
    grep -Fxq "user +x ${_script}" "${_chmod_log}"
    # Exit 1 is no match; a missing or unreadable log exits 2 and fails.
    run -1 grep -q -- ' a+rx ' "${_chmod_log}"
    [ "$(stat -c %a "${_script}")" = "750" ]
    [ "$(stat -c %a "${STAGE}/src/hooks/pre-commit")" = "750" ]
    [ -e "${FAKE_DEPS_RAN_MARKER}" ]
}

@test "system install dies naming a listed file missing from the checkout without any chmod or sudo" {
    local _chmod_log="${BATS_TEST_TMPDIR}/chmod.log"
    local _sudo_log="${BATS_TEST_TMPDIR}/sudo.log"
    local _script="${STAGE}/src/scripts/run-bats"
    # Created empty so the emptiness check below does not depend on some other
    # chmod call having written the log.
    : > "${_chmod_log}"
    rm "${_script}"

    run_system_install FAKE_CHMOD_LOG="${_chmod_log}" FAKE_SUDO_LOG="${_sudo_log}" FAKE_CHMOD_FAIL=1

    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"${_script} is missing from the checkout"* ]]
    [[ "${output}" != *"even with sudo"* ]]
    [ ! -s "${_chmod_log}" ]
    [ ! -e "${_sudo_log}" ]
    [ ! -e "${FAKE_DEPS_RAN_MARKER}" ]
    [ ! -e "${FAKE_SYSTEM_GITCONFIG}" ]
}

@test "per-user install dies naming the file when chmod +x fails" {
    local _sudo_log="${BATS_TEST_TMPDIR}/sudo.log"
    local _script="${STAGE}/src/scripts/run-bats"
    chmod a-x "${_script}"

    run_user_install FAKE_CHMOD_FAIL=1 FAKE_SUDO_LOG="${_sudo_log}"

    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"Operation not permitted"* ]]
    [[ "${output}" == *"Failed to make ${_script} executable"* ]]
    [[ "${output}" != *"even with sudo"* ]]
    [ ! -e "${_sudo_log}" ]
    [ ! -e "${FAKE_DEPS_RAN_MARKER}" ]
}

@test "per-user install proceeds when no system core.hooksPath is set" {
    run_user_install FAKE_GIT_OTHER_SCOPE_STATUS=1

    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
    [[ "${output}" != *"Refusing to install"* ]]
    [ -e "${FAKE_DEPS_RAN_MARKER}" ]
}

@test "per-user install refuses when a system core.hooksPath is already set" {
    run_user_install FAKE_GIT_OTHER_SCOPE_STATUS=0 FAKE_GIT_OTHER_SCOPE_VALUE=/opt/hooks

    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"Refusing to install: a system core.hooksPath is already configured (/opt/hooks)."* ]]
    [[ "${output}" == *"Remove it first with: git config --system --unset core.hooksPath"* ]]
    [ ! -e "${FAKE_DEPS_RAN_MARKER}" ]
}

@test "per-user install dies naming the system git config when reading it exits with an error status" {
    run_user_install FAKE_GIT_OTHER_SCOPE_STATUS=128 GIT_CONFIG_SYSTEM= \
        SYSTEM_GIT_CONFIG_FALLBACK_TEST_OVERRIDE="${FAKE_SYSTEM_GITCONFIG}"

    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"Failed to read the system git config (${FAKE_SYSTEM_GITCONFIG}) to check for an existing core.hooksPath: git exited 128"* ]]
    [[ "${output}" == *"Make it readable with: sudo chmod 644 ${FAKE_SYSTEM_GITCONFIG}"* ]]
    [[ "${output}" != *"Refusing to install"* ]]
    [ ! -e "${FAKE_DEPS_RAN_MARKER}" ]
}

@test "per-user install dies with git's own error when reading the system git config fails" {
    local _error="fatal: unable to access '${FAKE_SYSTEM_GITCONFIG}': Permission denied"

    run_user_install FAKE_GIT_OTHER_SCOPE_STATUS=128 FAKE_GIT_OTHER_SCOPE_STDERR="${_error}" \
        GIT_CONFIG_SYSTEM= SYSTEM_GIT_CONFIG_FALLBACK_TEST_OVERRIDE="${FAKE_SYSTEM_GITCONFIG}"

    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"Failed to read the system git config (${FAKE_SYSTEM_GITCONFIG}) to check for an existing core.hooksPath: ${_error}"* ]]
    [[ "${output}" != *"git exited"* ]]
    [ ! -e "${FAKE_DEPS_RAN_MARKER}" ]
}

@test "per-user install dies when git only warns that it cannot read the system git config" {
    local _warning="warning: unable to access '${FAKE_SYSTEM_GITCONFIG}': Permission denied"

    run_user_install FAKE_GIT_OTHER_SCOPE_STATUS=1 FAKE_GIT_OTHER_SCOPE_STDERR="${_warning}" \
        GIT_CONFIG_SYSTEM= SYSTEM_GIT_CONFIG_FALLBACK_TEST_OVERRIDE="${FAKE_SYSTEM_GITCONFIG}"

    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"Failed to read the system git config (${FAKE_SYSTEM_GITCONFIG}) to check for an existing core.hooksPath: ${_warning}"* ]]
    [[ "${output}" == *"Make it readable with: sudo chmod 644 ${FAKE_SYSTEM_GITCONFIG}"* ]]
    [ ! -e "${FAKE_DEPS_RAN_MARKER}" ]
}

@test "per-user install names the GIT_CONFIG_SYSTEM file when the system git config cannot be read" {
    local _config="${BATS_TEST_TMPDIR}/custom system gitconfig"

    run_user_install FAKE_GIT_OTHER_SCOPE_STATUS=128 GIT_CONFIG_SYSTEM="${_config}"

    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"Failed to read the system git config (${_config})"* ]]
    [[ "${output}" == *"Make it readable with: sudo chmod 644 ${_config}"* ]]
}

@test "system install refuses when a global core.hooksPath is already set" {
    run_system_install FAKE_GIT_OTHER_SCOPE_STATUS=0 FAKE_GIT_OTHER_SCOPE_VALUE=/opt/hooks

    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"Refusing to install: a global core.hooksPath is already configured (/opt/hooks)."* ]]
    [[ "${output}" == *"Remove it first with: git config --global --unset core.hooksPath"* ]]
    [ ! -e "${FAKE_DEPS_RAN_MARKER}" ]
    [ ! -e "${FAKE_SYSTEM_GITCONFIG}" ]
}

@test "system install dies naming the global git config when it cannot be read" {
    local _config="${BATS_TEST_TMPDIR}/home/.gitconfig"

    run_system_install FAKE_GIT_OTHER_SCOPE_STATUS=128 GIT_CONFIG_GLOBAL=

    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"Failed to read the global git config (${_config}) to check for an existing core.hooksPath: git exited 128"* ]]
    [[ "${output}" == *"Make it readable with: sudo chmod 644 ${_config}"* ]]
    [[ "${output}" != *"Refusing to install"* ]]
    [ ! -e "${FAKE_DEPS_RAN_MARKER}" ]
    [ ! -e "${FAKE_SYSTEM_GITCONFIG}" ]
}

# Sort order: the order install links the wrappers in
WRAPPER_LINKS="run-eslint run-stylelint run-bats run-pylint"

# Prints a PATH holding the fakes and only the host tools the installer and
# its stubs need, so go is missing even when the host keeps it in /usr/bin.
path_without_go() {
    local _dir="${BATS_TEST_TMPDIR}/no-go-bin"
    local _tool
    mkdir -p "${_dir}"
    for _tool in "${FAKE_BIN}"/*; do
        [ "$(basename "${_tool}")" = go ] || ln -s "${_tool}" "${_dir}/"
    done
    # Sort order: alphabetical, ascending, case-insensitive
    for _tool in cat cut dirname find grep install ln mkdir stat tr true; do
        link_host_tool "${_tool}" "${_dir}" || return 1
    done
    printf '%s' "${_dir}"
}

add_fake_composite_action_lint() {
    printf '#!/bin/sh\nexit 0\n' > "${FAKE_GOPATH}/bin/composite-action-lint"
    chmod 0700 "${FAKE_GOPATH}/bin/composite-action-lint"
}

@test "system install links no wrappers into the user's bin directory" {
    run_system_install

    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
    local _link
    for _link in ${WRAPPER_LINKS}; do
        [ ! -e "${BATS_TEST_TMPDIR}/home/.local/bin/${_link}" ]
        [ ! -L "${BATS_TEST_TMPDIR}/home/.local/bin/${_link}" ]
    done
}

@test "per-user install links the wrappers into the user's bin directory" {
    run_user_install

    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
    local _link
    for _link in ${WRAPPER_LINKS}; do
        [ "$(readlink "${BATS_TEST_TMPDIR}/home/.local/bin/${_link}")" = "${STAGE}/src/scripts/${_link}" ]
    done
}

@test "per-user install removes a stale run-psscriptanalyzer link from the user's bin directory" {
    local _stale="${BATS_TEST_TMPDIR}/home/.local/bin/run-psscriptanalyzer"
    mkdir -p "$(dirname "${_stale}")"
    ln -s "${STAGE}/src/scripts/run-psscriptanalyzer" "${_stale}"

    run_user_install

    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
    [ ! -L "${_stale}" ]
    [ ! -e "${_stale}" ]
}

@test "per-user install leaves a regular run-psscriptanalyzer file in the user's bin directory alone" {
    local _file="${BATS_TEST_TMPDIR}/home/.local/bin/run-psscriptanalyzer"
    mkdir -p "$(dirname "${_file}")"
    printf '#!/bin/sh\n' > "${_file}"

    run_user_install

    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
    [ -f "${_file}" ]
    [ ! -L "${_file}" ]
}

@test "per-user install removes a stale run-formatter link from the user's bin directory" {
    local _stale="${BATS_TEST_TMPDIR}/home/.local/bin/run-formatter"
    mkdir -p "$(dirname "${_stale}")"
    ln -s "${STAGE}/src/scripts/run-formatter" "${_stale}"

    run_user_install

    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
    [ ! -L "${_stale}" ]
    [ ! -e "${_stale}" ]
}

@test "per-user install leaves a regular run-formatter file in the user's bin directory alone" {
    local _file="${BATS_TEST_TMPDIR}/home/.local/bin/run-formatter"
    mkdir -p "$(dirname "${_file}")"
    printf '#!/bin/sh\n' > "${_file}"

    run_user_install

    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
    [ -f "${_file}" ]
    [ ! -L "${_file}" ]
}

@test "per-user install links composite-action-lint into the user's bin directory" {
    add_fake_composite_action_lint

    run_user_install

    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
    [ "$(readlink "${BATS_TEST_TMPDIR}/home/.local/bin/composite-action-lint")" = "${FAKE_GOPATH}/bin/composite-action-lint" ]
}

@test "per-user install links composite-action-lint from GOBIN when it is set" {
    local _gobin="${BATS_TEST_TMPDIR}/gobin"
    mkdir -p "${_gobin}"
    printf '#!/bin/sh\nexit 0\n' > "${_gobin}/composite-action-lint"
    chmod 0700 "${_gobin}/composite-action-lint"
    add_fake_composite_action_lint

    run_user_install FAKE_GOBIN="${_gobin}"

    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
    [ "$(readlink "${BATS_TEST_TMPDIR}/home/.local/bin/composite-action-lint")" = "${_gobin}/composite-action-lint" ]
}

@test "per-user install links composite-action-lint from the first GOPATH entry" {
    add_fake_composite_action_lint

    run_user_install FAKE_GOPATH="${FAKE_GOPATH}:${BATS_TEST_TMPDIR}/second-gopath"

    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
    [ "$(readlink "${BATS_TEST_TMPDIR}/home/.local/bin/composite-action-lint")" = "${FAKE_GOPATH}/bin/composite-action-lint" ]
}

@test "per-user install warns and carries on to check-setup when go env fails" {
    local _check_setup_marker="${BATS_TEST_TMPDIR}/check-setup.ran"
    add_fake_composite_action_lint
    printf '#!/bin/sh\n: > "%s"\n' "${_check_setup_marker}" > "${STAGE}/check-setup"

    run_user_install FAKE_GO_ENV_FAIL=1

    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
    [[ "${output}" == *"warning: Could not find Go's bin directory with go env; skipping composite-action-lint"* ]]
    [ ! -e "${BATS_TEST_TMPDIR}/home/.local/bin/composite-action-lint" ]
    [ ! -L "${BATS_TEST_TMPDIR}/home/.local/bin/composite-action-lint" ]
    [ -e "${_check_setup_marker}" ]
}

@test "per-user install warns and links nothing when go env reports neither GOBIN nor GOPATH" {
    add_fake_composite_action_lint

    run_user_install FAKE_GOPATH=

    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
    [[ "${output}" == *"warning: Could not find Go's bin directory with go env; skipping composite-action-lint"* ]]
    [ ! -e "${BATS_TEST_TMPDIR}/home/.local/bin/composite-action-lint" ]
    [ ! -L "${BATS_TEST_TMPDIR}/home/.local/bin/composite-action-lint" ]
}

@test "system install warns and installs nothing when go env fails" {
    local _sudo_log="${BATS_TEST_TMPDIR}/sudo.log"
    : > "${_sudo_log}"
    add_fake_composite_action_lint

    run_system_install FAKE_SUDO_LOG="${_sudo_log}" FAKE_GO_ENV_FAIL=1

    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
    [[ "${output}" == *"warning: Could not find Go's bin directory with go env; skipping composite-action-lint"* ]]
    system_config_has_hooks_path
    # Exit 1 is no match; a missing or unreadable log exits 2 and fails.
    run -1 grep -q '^install ' "${_sudo_log}"
    [ -z "$(ls -A "${SYSTEM_BIN_DIR_TEST_OVERRIDE}")" ]
}

@test "system install copies composite-action-lint into the system bin directory with mode 0755" {
    local _sudo_log="${BATS_TEST_TMPDIR}/sudo.log"
    local _target="${SYSTEM_BIN_DIR_TEST_OVERRIDE}/composite-action-lint"
    add_fake_composite_action_lint

    run_system_install FAKE_SUDO_LOG="${_sudo_log}"

    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
    grep -Fxq "install -m 0755 ${FAKE_GOPATH}/bin/composite-action-lint ${_target}" "${_sudo_log}"
    [ ! -L "${_target}" ]
    [ "$(stat -c %a "${_target}")" = "755" ]
    [ ! -e "${BATS_TEST_TMPDIR}/home/.local/bin/composite-action-lint" ]
}

@test "system install installs nothing when go has no composite-action-lint" {
    local _sudo_log="${BATS_TEST_TMPDIR}/sudo.log"
    # Created empty so the no-match check below does not depend on some other
    # sudo call having written the log.
    : > "${_sudo_log}"

    run_system_install FAKE_SUDO_LOG="${_sudo_log}"

    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
    # Exit 1 is no match; a missing or unreadable log exits 2 and fails.
    run -1 grep -q '^install ' "${_sudo_log}"
    [ -z "$(ls -A "${SYSTEM_BIN_DIR_TEST_OVERRIDE}")" ]
}

@test "system install installs nothing and succeeds when go is missing" {
    local _sudo_log="${BATS_TEST_TMPDIR}/sudo.log"
    # Created empty so the no-match check below does not depend on some other
    # sudo call having written the log.
    : > "${_sudo_log}"
    add_fake_composite_action_lint

    # Assigned on its own so a missing host tool fails the test here; inside
    # the run_system_install arguments its exit status would be ignored, and
    # declared separately because `local` would mask that status too.
    local _path_without_go
    _path_without_go="$(path_without_go)"

    run_system_install FAKE_SUDO_LOG="${_sudo_log}" PATH="${_path_without_go}"

    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
    system_config_has_hooks_path
    # Exit 1 is no match; a missing or unreadable log exits 2 and fails.
    run -1 grep -q '^install ' "${_sudo_log}"
    [ -z "$(ls -A "${SYSTEM_BIN_DIR_TEST_OVERRIDE}")" ]
}

@test "system install warns naming composite-action-lint and carries on to check-setup when the sudo install fails" {
    local _check_setup_marker="${BATS_TEST_TMPDIR}/check-setup.ran"
    add_fake_composite_action_lint
    printf '#!/bin/sh\n: > "%s"\n' "${_check_setup_marker}" > "${STAGE}/check-setup"

    run_system_install FAKE_SUDO_FAIL_COMMAND=install

    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
    [[ "${output}" == *"warning: Failed to install ${FAKE_GOPATH}/bin/composite-action-lint into ${SYSTEM_BIN_DIR_TEST_OVERRIDE}"* ]]
    [ ! -e "${SYSTEM_BIN_DIR_TEST_OVERRIDE}/composite-action-lint" ]
    system_config_has_hooks_path
    [ -e "${_check_setup_marker}" ]
}

@test "per-user install runs verify-install after check-setup" {
    local _order_log="${BATS_TEST_TMPDIR}/order.log"
    cat > "${STAGE}/check-setup" <<'EOF'
#!/bin/sh
printf 'check-setup\n' >> "$FAKE_ORDER_LOG"
EOF

    run_user_install FAKE_ORDER_LOG="${_order_log}"

    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
    [ "$(cat "${_order_log}")" = "check-setup
verify-install" ]
}

@test "per-user install dies naming the hooks that cannot run when verify-install fails" {
    run_user_install FAKE_VERIFY_INSTALL_STATUS=1

    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"hook fake: fake-tool not found on PATH"* ]]
    [[ "${output}" == *"✗ Some pre-commit hooks cannot run; install the tools listed above and re-run install"* ]]
}

@test "system install dies naming the hooks that cannot run when verify-install fails" {
    run_system_install FAKE_VERIFY_INSTALL_STATUS=1

    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"hook fake: fake-tool not found on PATH"* ]]
    [[ "${output}" == *"✗ Some pre-commit hooks cannot run; install the tools listed above and re-run install"* ]]
    system_config_has_hooks_path
}

@test "system install skips the dependency step on an unrecognised distro" {
    printf 'ID=fedora\n' > "${FAKE_OS_RELEASE}"

    run_system_install

    [ "${status}" -eq 0 ]
    [[ "${output}" == *"→ Platform not recognised: skipping dependency install."* ]]
    [[ "${output}" == *"Run ./install-deps-arch or ./install-deps-debian manually."* ]]
    [ ! -e "${FAKE_DEPS_RAN_MARKER}" ]
    [ "$(system_config_mode)" = "644" ]
}

@test "system install runs install-deps-arch on an Arch-based distro" {
    # Only the Arch step may record that it ran.
    printf '#!/bin/sh\nexit 1\n' > "${STAGE}/install-deps-debian"

    run_system_install

    [ "${status}" -eq 0 ]
    [[ "${output}" == *"→ Detected Arch-based Linux: running install-deps-arch..."* ]]
    [ -e "${FAKE_DEPS_RAN_MARKER}" ]
}

@test "system install runs install-deps-debian on a Debian-based distro" {
    printf 'ID=ubuntu\nID_LIKE=debian\n' > "${FAKE_OS_RELEASE}"
    # Only the Debian step may record that it ran.
    printf '#!/bin/sh\nexit 1\n' > "${STAGE}/install-deps-arch"

    run_system_install

    [ "${status}" -eq 0 ]
    [[ "${output}" == *"→ Detected Debian-based Linux: running install-deps-debian..."* ]]
    [ -e "${FAKE_DEPS_RAN_MARKER}" ]
}

# Comment lines are dropped first, so prose naming these tools is not a call.
non_comment_lines() {
    grep -v '^[[:space:]]*#' "$1"
}

@test "install-deps-arch never invokes an AUR helper or makepkg" {
    local _code
    _code="$(non_comment_lines "${REPO_DIR}/install-deps-arch")"

    [ -n "${_code}" ]
    run grep -Ew 'paru|yay|makepkg' <<< "${_code}"
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
}

@test "install lists every executable entry point in src/scripts for make_executable" {
    local _file _name
    for _file in "${REPO_DIR}"/src/scripts/*; do
        [ -f "${_file}" ] && [ -x "${_file}" ] || continue
        _name="$(basename "${_file}")"
        run grep -F "\"\$SCRIPTS_DIR/${_name}\"" "${REPO_DIR}/install"
        [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
    done
}
