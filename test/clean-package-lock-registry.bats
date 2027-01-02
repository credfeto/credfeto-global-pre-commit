#!/usr/bin/env bats
# Acceptance tests for src/scripts/clean-package-lock-registry: normalises a
# private npm registry URL in package-lock.json back to the public registry
# and re-stages the fix.

load test_helper

bats_require_minimum_version 1.5.0

SCRIPT="${REPO_DIR}/src/scripts/clean-package-lock-registry"

PRIVATE_LOCK='{
  "name": "example",
  "resolved": "https://npm.markridgwell.com/example/-/example-1.0.0.tgz"
}
'

@test "normalises a staged package-lock.json and re-stages it" {
    local T
    T="$(make_repo feature/clean-lock-staged-test)"
    printf '%s' "${PRIVATE_LOCK}" > "${T}/package-lock.json"
    git -C "${T}" add package-lock.json

    cd "${T}"
    run "${SCRIPT}"

    [ "${status}" -eq 0 ]
    grep -q "registry.npmjs.org" "${T}/package-lock.json"
    run ! grep -q "npm.markridgwell.com" "${T}/package-lock.json"
    run git -C "${T}" diff --cached --name-only
    [[ "${output}" == *"package-lock.json"* ]]
}

@test "normalises and re-stages a package-lock.json whose path starts with a dash" {
    local T
    T="$(make_repo feature/clean-lock-dash-path-test)"
    mkdir -p "${T}/-x"
    printf '%s' "${PRIVATE_LOCK}" > "${T}/-x/package-lock.json"
    git -C "${T}" add -- -x/package-lock.json

    cd "${T}"
    run "${SCRIPT}" < /dev/null

    [ "${status}" -eq 0 ]
    grep -q "registry.npmjs.org" "${T}/-x/package-lock.json"
    run ! grep -q "npm.markridgwell.com" "${T}/-x/package-lock.json"
    run git -C "${T}" show ":-x/package-lock.json"
    [[ "${output}" == *"registry.npmjs.org"* ]]
    [[ "${output}" != *"npm.markridgwell.com"* ]]
}

@test "default mode skips a tracked but unstaged package-lock.json" {
    local T
    T="$(make_repo feature/clean-lock-default-skips-test)"
    printf '%s' "${PRIVATE_LOCK}" > "${T}/package-lock.json"
    git -C "${T}" add package-lock.json
    git -C "${T}" commit --quiet --no-verify -m seed

    cd "${T}"
    run "${SCRIPT}"

    [ "${status}" -eq 0 ]
    grep -q "npm.markridgwell.com" "${T}/package-lock.json"
}

@test "all-files mode normalises and stages a tracked but unstaged package-lock.json" {
    local T
    T="$(make_repo feature/clean-lock-allfiles-test)"
    printf '%s' "${PRIVATE_LOCK}" > "${T}/package-lock.json"
    git -C "${T}" add package-lock.json
    git -C "${T}" commit --quiet --no-verify -m seed

    cd "${T}"
    run "${SCRIPT}" --all-files

    [ "${status}" -eq 0 ]
    grep -q "registry.npmjs.org" "${T}/package-lock.json"
    run ! grep -q "npm.markridgwell.com" "${T}/package-lock.json"
    run git -C "${T}" diff --cached --name-only
    [[ "${output}" == *"package-lock.json"* ]]
}

NPMJS_LOCK='{
  "name": "example",
  "resolved": "https://registry.npmjs.org/example/-/example-1.0.0.tgz"
}
'

HTTPS_MIRROR_LOCK='{
  "name": "example",
  "resolved": "https://registry.npmjs.org/example/-/example-1.0.0.tgz",
  "resolved": "https://npm.local:5555/other/-/other-1.0.0.tgz"
}
'

HTTP_MIRROR_LOCK='{
  "name": "example",
  "resolved": "http://npm.local:5554/other/-/other-1.0.0.tgz"
}
'

MIXED_PRIVATE_LOCK='{
  "name": "example",
  "resolved": "https://npm.markridgwell.com/example/-/example-1.0.0.tgz",
  "resolved": "https://npm.local:5555/other/-/other-1.0.0.tgz"
}
'

NON_HTTP_LOCK='{
  "name": "example",
  "resolved": "https://registry.npmjs.org/example/-/example-1.0.0.tgz",
  "resolved": "git+ssh://git@github.com/example/dep.git#abc123",
  "resolved": "file:../local-dep"
}
'

@test "passes a staged package-lock.json that only resolves from registry.npmjs.org" {
    local T
    T="$(make_repo feature/clean-lock-npmjs-only-test)"
    printf '%s' "${NPMJS_LOCK}" > "${T}/package-lock.json"
    git -C "${T}" add package-lock.json

    cd "${T}"
    run "${SCRIPT}"

    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
    [[ "${output}" != *"registry other than"* ]] || fail_with_run_output "${status}" "${output}" 0
}

@test "fails naming the file and host for an https mirror registry" {
    local T
    T="$(make_repo feature/clean-lock-https-mirror-test)"
    printf '%s' "${HTTPS_MIRROR_LOCK}" > "${T}/package-lock.json"
    git -C "${T}" add package-lock.json

    cd "${T}"
    run "${SCRIPT}"

    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"package-lock.json resolves packages from a registry other than registry.npmjs.org"* ]] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"  npm.local:5555"* ]] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" != *"  registry.npmjs.org"* ]] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"npm install --registry=https://registry.npmjs.org/"* ]] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"npm config delete registry"* ]] || fail_with_run_output "${status}" "${output}" 1
}

@test "fails naming the file and host for an http mirror registry" {
    local T
    T="$(make_repo feature/clean-lock-http-mirror-test)"
    printf '%s' "${HTTP_MIRROR_LOCK}" > "${T}/package-lock.json"
    git -C "${T}" add package-lock.json

    cd "${T}"
    run --separate-stderr "${SCRIPT}"

    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${stderr}" 1
    [[ "${stderr}" == *"package-lock.json resolves packages from a registry other than registry.npmjs.org"* ]] || fail_with_run_output "${status}" "${stderr}" 1
    [[ "${stderr}" == *"  npm.local:5554"* ]] || fail_with_run_output "${status}" "${stderr}" 1
    [[ "${stderr}" == *"npm install --registry=https://registry.npmjs.org/"* ]] || fail_with_run_output "${status}" "${stderr}" 1
    [[ "${output}" != *"npm.local"* ]] || fail_with_run_output "${status}" "${output}" 1
}

@test "lists each offending host once and matches spaces around the resolved colon" {
    local T
    T="$(make_repo feature/clean-lock-dedupe-test)"
    printf '%s' '{
  "resolved" : "http://npm.local:5554/a/-/a-1.0.0.tgz",
  "resolved":"http://npm.local:5554/b/-/b-1.0.0.tgz",
  "resolved":  "https://npm.other.example/c/-/c-1.0.0.tgz"
}
' > "${T}/package-lock.json"
    git -C "${T}" add package-lock.json

    cd "${T}"
    run "${SCRIPT}"

    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"  npm.other.example"* ]] || fail_with_run_output "${status}" "${output}" 1
    local count
    count=$(printf '%s\n' "${output}" | grep -c -x '  npm\.local:5554')
    [ "${count}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
}

@test "pre-commit hook fails the commit when a package-lock.json uses another registry" {
    local T
    T="$(make_repo feature/clean-lock-hook-test)"
    printf '%s' "${HTTP_MIRROR_LOCK}" > "${T}/package-lock.json"
    git -C "${T}" add package-lock.json

    run_hook "${T}"

    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"  npm.local:5554"* ]] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"clean-package-lock-registry"* ]] || fail_with_run_output "${status}" "${output}" 1
}

@test "a rewritten markridgwell registry passes the registry check" {
    local T
    T="$(make_repo feature/clean-lock-markridgwell-passes-test)"
    printf '%s' "${PRIVATE_LOCK}" > "${T}/package-lock.json"
    git -C "${T}" add package-lock.json

    cd "${T}"
    run "${SCRIPT}"

    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
    [[ "${output}" != *"registry other than"* ]] || fail_with_run_output "${status}" "${output}" 0
    run git -C "${T}" show ":package-lock.json"
    [[ "${output}" == *"https://registry.npmjs.org/example/"* ]] || fail_with_run_output "${status}" "${output}" 0
}

@test "rewrites markridgwell but still fails for another registry in the same file" {
    local T
    T="$(make_repo feature/clean-lock-mixed-test)"
    printf '%s' "${MIXED_PRIVATE_LOCK}" > "${T}/package-lock.json"
    git -C "${T}" add package-lock.json

    cd "${T}"
    run "${SCRIPT}"

    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"  npm.local:5555"* ]] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" != *"  npm.markridgwell.com"* ]] || fail_with_run_output "${status}" "${output}" 1
    run ! grep -q "npm.markridgwell.com" "${T}/package-lock.json"
}

@test "fails naming a nested package-lock.json and keeps checking the other lock files" {
    local T
    T="$(make_repo feature/clean-lock-nested-test)"
    mkdir -p "${T}/a/b" "${T}/c"
    printf '%s' "${HTTP_MIRROR_LOCK}" > "${T}/a/b/package-lock.json"
    printf '%s' "${HTTPS_MIRROR_LOCK}" > "${T}/c/package-lock.json"
    git -C "${T}" add a/b/package-lock.json c/package-lock.json

    cd "${T}"
    run "${SCRIPT}"

    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"a/b/package-lock.json resolves packages from a registry other than"* ]] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"c/package-lock.json resolves packages from a registry other than"* ]] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"  npm.local:5554"* ]] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"  npm.local:5555"* ]] || fail_with_run_output "${status}" "${output}" 1
}

@test "all-files mode fails for a tracked but unstaged package-lock.json on another registry" {
    local T
    T="$(make_repo feature/clean-lock-allfiles-mirror-test)"
    printf '%s' "${HTTP_MIRROR_LOCK}" > "${T}/package-lock.json"
    git -C "${T}" add package-lock.json
    git -C "${T}" commit --quiet --no-verify -m seed

    cd "${T}"
    run "${SCRIPT}"
    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0

    run "${SCRIPT}" --all-files
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"package-lock.json resolves packages from a registry other than"* ]] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"  npm.local:5554"* ]] || fail_with_run_output "${status}" "${output}" 1
}

@test "ignores git and file resolved values" {
    local T
    T="$(make_repo feature/clean-lock-non-http-test)"
    printf '%s' "${NON_HTTP_LOCK}" > "${T}/package-lock.json"
    git -C "${T}" add package-lock.json

    cd "${T}"
    run "${SCRIPT}"

    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
    [[ "${output}" != *"registry other than"* ]] || fail_with_run_output "${status}" "${output}" 0
}

@test "passes when no package-lock.json is staged" {
    local T
    T="$(make_repo feature/clean-lock-none-test)"
    printf 'x\n' > "${T}/other.txt"
    git -C "${T}" add other.txt

    cd "${T}"
    run "${SCRIPT}"

    [ "${status}" -eq 0 ] || fail_with_run_output "${status}" "${output}" 0
    [ -z "${output}" ] || fail_with_run_output "${status}" "${output}" 0
}

@test "clean-package-lock-registry rejects an unknown argument" {
    local T
    T="$(make_repo feature/clean-lock-unknown-arg-test)"
    cd "${T}"
    run "${SCRIPT}" --bogus
    [ "${status}" -eq 1 ] || fail_with_run_output "${status}" "${output}" 1
    [[ "${output}" == *"unknown argument: --bogus"* ]] || fail_with_run_output "${status}" "${output}" 1
}
