#!/usr/bin/env bats
# Linter-specific acceptance tests for check-zone-files: staged BIND zone
# files are checked with named-checkzone (when installed) and, per directory,
# with the vendored check-zone-names linter (and its zone_files.py module);
# *.db files that are not zone files are ignored.
#
# Invoked via `pre-commit run` directly (as linters-msbuild.bats does) with a
# project-level config scoped to this hook alone, whose entry is the script's
# absolute path. PATH holds only a stand-in named-checkzone (when a test wants
# one) and links to the host tools the hook and pre-commit run, so a host
# named-checkzone never decides a result.

load test_helper

bats_require_minimum_version 1.5.0

CHECK_ZONE_FILES_CONFIG="repos:
  - repo: local
    hooks:
      - id: check-zone-files
        name: check-zone-files
        entry: ${REPO_DIR}/src/scripts/check-zone-files
        language: system
        files: \\.db\$
        require_serial: true
"

# shellcheck disable=SC2016 # $TTL and $ORIGIN are zone file directives, not expansions
LAN_HEADER='$TTL 3600
@       IN SOA  ns.lan. hostmaster.lan. ( 1 3600 600 86400 3600 )
@       IN NS   ns.lan.
ns      IN A    192.0.2.1
'

# shellcheck disable=SC2016 # $TTL and $ORIGIN are zone file directives, not expansions
DNS_LAN_ZONE='$ORIGIN dns.lan.
$TTL 3600
@       IN SOA  ns.lan. hostmaster.lan. ( 1 3600 600 86400 3600 )
@       IN NS   ns.lan.
dns-06  IN A    192.0.2.6
'

setup() {
    require_tools pre-commit python3 git
    STUB_DIR="${BATS_TEST_TMPDIR}/stubs"
    TOOLS_DIR="${BATS_TEST_TMPDIR}/tools"
    CHECKZONE_LOG="${BATS_TEST_TMPDIR}/named-checkzone.log"
    mkdir -p "${STUB_DIR}" "${TOOLS_DIR}"
    # Sorted alphabetically.
    local _tool
    for _tool in awk basename cat cut dirname env git grep head ln mkdir mktemp pre-commit python3 rm sed sh tr wc; do
        link_host_tool "${_tool}" "${TOOLS_DIR}" || return 1
    done
}

# write_checkzone [exit status] [output]
# Writes a stand-in named-checkzone that logs its arguments to CHECKZONE_LOG,
# prints [output] and exits with [exit status] (default 0).
write_checkzone() {
    local _out="${BATS_TEST_TMPDIR}/named-checkzone.out"
    printf '%s\n' "${2:-}" > "${_out}"
    write_tool "${STUB_DIR}" named-checkzone "printf '%s\\n' \"\$*\" >> '${CHECKZONE_LOG}'
cat '${_out}'
exit ${1:-0}"
}

# new_zone_repo
# Creates a repo holding the scoped config and an empty zones directory, and
# prints its path.
new_zone_repo() {
    local _t
    _t="$(make_repo feature/zone-files-test)"
    printf '%s' "${CHECK_ZONE_FILES_CONFIG}" > "${_t}/.pre-commit-config.yaml"
    mkdir -p "${_t}/zones"
    git -C "${_t}" add .pre-commit-config.yaml
    printf '%s' "${_t}"
}

# run_zone_hook <repo dir> <file>...
# Stages the files and runs the hook on them. Sets $status/$output via run.
run_zone_hook() {
    local _t="$1"
    shift
    git -C "${_t}" add -- "$@"
    run_in_hook_env "${_t}" "${STUB_DIR}:${TOOLS_DIR}" \
        pre-commit run check-zone-files --config .pre-commit-config.yaml --files "$@"
}

@test "a parent zone and its sub-zone with a flat CNAME alias pass" {
    write_checkzone
    local T
    T="$(new_zone_repo)"
    printf '%sdns-06  IN CNAME dns-06.dns.lan.\n' "${LAN_HEADER}" > "${T}/zones/lan.db"
    printf '%s' "${DNS_LAN_ZONE}" > "${T}/zones/dns.lan.db"

    run_zone_hook "${T}" zones/lan.db zones/dns.lan.db

    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
    grep -Fqx 'lan zones/lan.db' "${CHECKZONE_LOG}"
    grep -Fqx 'dns.lan zones/dns.lan.db' "${CHECKZONE_LOG}"
}

@test "a zone file named-checkzone rejects is refused with its errors" {
    write_checkzone 1 "zones/lan.db:5: unknown RR type 'BAD'"
    local T
    T="$(new_zone_repo)"
    printf '%sbroken  IN BAD  192.0.2.9\n' "${LAN_HEADER}" > "${T}/zones/lan.db"

    run_zone_hook "${T}" zones/lan.db

    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"named-checkzone rejected zones/lan.db (zone lan)"* ]]
    [[ "${output}" == *"zones/lan.db:5: unknown RR type 'BAD'"* ]]
}

@test "a multi-label name in a parent zone is refused naming the sub-zone it belongs in" {
    write_checkzone
    local T
    T="$(new_zone_repo)"
    printf '%snas-01.storage IN A 192.0.2.2\n' "${LAN_HEADER}" > "${T}/zones/lan.db"

    run_zone_hook "${T}" zones/lan.db

    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"zones/lan.db:5: nas-01.storage.lan. is a multi-label name in the lan. zone; move it to the storage.lan. zone"* ]]
}

@test "a flat parent name for a sub-zone host that is not a CNAME is refused" {
    write_checkzone
    local T
    T="$(new_zone_repo)"
    printf '%sdns-06  IN A    192.0.2.6\n' "${LAN_HEADER}" > "${T}/zones/lan.db"
    printf '%s' "${DNS_LAN_ZONE}" > "${T}/zones/dns.lan.db"

    run_zone_hook "${T}" zones/lan.db zones/dns.lan.db

    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"zones/lan.db:5: dns-06.lan. has A but dns-06.dns.lan. is a host in zones/dns.lan.db"* ]]
}

@test "the zone name comes from \$ORIGIN, not the file name, when the file has one" {
    write_checkzone
    local T
    T="$(new_zone_repo)"
    printf '%sdns-06  IN A    192.0.2.6\n' "${LAN_HEADER}" > "${T}/zones/lan.db"
    printf '%s' "${DNS_LAN_ZONE}" > "${T}/zones/servers.db"

    run_zone_hook "${T}" zones/lan.db zones/servers.db

    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    grep -Fqx 'dns.lan zones/servers.db' "${CHECKZONE_LOG}"
    [[ "${output}" == *"dns-06.lan. has A but dns-06.dns.lan. is a host in zones/servers.db"* ]]
}

@test "the zone name comes from the file name when the file has no \$ORIGIN" {
    write_checkzone
    local T
    T="$(new_zone_repo)"
    # shellcheck disable=SC2016 # $TTL is a zone file directive, not an expansion
    printf '; example zone\n\n$TTL 3600\n@ IN SOA ns.example.com. hostmaster.example.com. ( 1 3600 600 86400 3600 )\n@ IN NS ns.example.com.\nns IN A 192.0.2.1\n' \
        > "${T}/zones/Example.COM.db"

    run_zone_hook "${T}" zones/Example.COM.db

    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
    grep -Fqx 'example.com zones/Example.COM.db' "${CHECKZONE_LOG}"
}

@test "the zone name comes from the file name when the file's path starts with a dash" {
    write_checkzone
    local T
    T="$(new_zone_repo)"
    mkdir -p "${T}/-x"
    # shellcheck disable=SC2016 # $TTL is a zone file directive, not an expansion
    printf '$TTL 3600\n@ IN SOA ns.example.com. hostmaster.example.com. ( 1 3600 600 86400 3600 )\n@ IN NS ns.example.com.\nns IN A 192.0.2.1\n' \
        > "${T}/-x/example.com.db"
    git -C "${T}" add -- -x/example.com.db

    # pre-commit's own --files would read the path as an option, so the hook
    # runs on every tracked file instead.
    run_in_hook_env "${T}" "${STUB_DIR}:${TOOLS_DIR}" \
        pre-commit run check-zone-files --config .pre-commit-config.yaml --all-files

    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
    grep -Fqx 'example.com -x/example.com.db' "${CHECKZONE_LOG}"
}

@test "the same zone in two directories whose paths start with a dash is checked per directory" {
    write_checkzone
    local T _zone
    T="$(new_zone_repo)"
    mkdir -p "${T}/-x" "${T}/-y"
    # shellcheck disable=SC2016 # $TTL is a zone file directive, not an expansion
    _zone='$TTL 3600\n@ IN SOA ns.example.com. hostmaster.example.com. ( 1 3600 600 86400 3600 )\n@ IN NS ns.example.com.\nns IN A 192.0.2.1\n'
    # shellcheck disable=SC2059 # the zone text is the format, for its \n escapes
    printf "${_zone}" > "${T}/-x/example.com.db"
    # shellcheck disable=SC2059 # the zone text is the format, for its \n escapes
    printf "${_zone}" > "${T}/-y/example.com.db"
    git -C "${T}" add -- -x/example.com.db -y/example.com.db

    run_in_hook_env "${T}" "${STUB_DIR}:${TOOLS_DIR}" \
        pre-commit run check-zone-files --config .pre-commit-config.yaml --all-files

    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
    [[ "${output}" != *"Two BIND zone files define the same zone"* ]]
}

@test "two staged files for the same zone are refused naming both" {
    write_checkzone
    local T
    T="$(new_zone_repo)"
    printf '%s' "${DNS_LAN_ZONE}" > "${T}/zones/dns.lan.db"
    printf '%s' "${DNS_LAN_ZONE}" > "${T}/zones/servers.db"

    run_zone_hook "${T}" zones/dns.lan.db zones/servers.db

    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"zones/servers.db: zone dns.lan is also defined by zones/dns.lan.db"* ]]
}

@test "a *.db file that is not a zone file is ignored" {
    write_checkzone 1 "should not run"
    local T
    T="$(new_zone_repo)"
    printf 'SQLite format 3\000\001\002\377binary' > "${T}/zones/cache.db"

    run_zone_hook "${T}" zones/cache.db

    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
    [ ! -e "${CHECKZONE_LOG}" ]
}

@test "a zone file staged beside a non-zone *.db file is checked on its own" {
    write_checkzone
    local T
    T="$(new_zone_repo)"
    printf '%s' "${LAN_HEADER}" > "${T}/zones/lan.db"
    printf 'SQLite format 3\000\001\002\377binary' > "${T}/zones/cache.db"
    # An unstaged zone file in the same directory that would fail the linter.
    printf '%sbad.name IN A 192.0.2.3\n' "${LAN_HEADER}" > "${T}/zones/other.lan.db"

    run_zone_hook "${T}" zones/lan.db zones/cache.db

    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
    [ "$(wc -l < "${CHECKZONE_LOG}")" -eq 1 ]
    grep -Fqx 'lan zones/lan.db' "${CHECKZONE_LOG}"
}

@test "the syntax check is skipped with a notice when named-checkzone is not installed" {
    local T
    T="$(new_zone_repo)"
    printf '%sdns-06  IN CNAME dns-06.dns.lan.\n' "${LAN_HEADER}" > "${T}/zones/lan.db"
    printf '%s' "${DNS_LAN_ZONE}" > "${T}/zones/dns.lan.db"

    git -C "${T}" add zones
    # --verbose, because pre-commit shows a passing hook's output only then.
    run_in_hook_env "${T}" "${STUB_DIR}:${TOOLS_DIR}" \
        pre-commit run check-zone-files --config .pre-commit-config.yaml --verbose --files zones/lan.db zones/dns.lan.db

    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
    [[ "${output}" == *"named-checkzone not installed; skipping the BIND zone syntax check"* ]]
}

@test "the linter still refuses a misplaced name when named-checkzone is not installed" {
    local T
    T="$(new_zone_repo)"
    printf '%snas-01.storage IN A 192.0.2.2\n' "${LAN_HEADER}" > "${T}/zones/lan.db"

    run_zone_hook "${T}" zones/lan.db

    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"named-checkzone not installed"* ]]
    [[ "${output}" == *"nas-01.storage.lan. is a multi-label name"* ]]
}

@test "a real named-checkzone accepts a valid zone file" {
    require_tools named-checkzone
    link_host_tool named-checkzone "${STUB_DIR}"
    local T
    T="$(new_zone_repo)"
    printf '%s' "${DNS_LAN_ZONE}" > "${T}/zones/dns.lan.db"

    run_zone_hook "${T}" zones/dns.lan.db

    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
}
