#!/usr/bin/env bats
# Linter-specific acceptance tests.  Each linter pair verifies that an invalid
# file causes the hook to exit non-zero and a valid file allows it to pass.
# Tests for unavailable tools emit a SKIP message and return early.

load test_helper

CHECK_MERGE_CONFLICT_CONFIG='repos:
  - repo: local
    hooks:
      - id: check-merge-conflict
        name: check for merge conflicts
        entry: check-merge-conflict --assume-in-merge
        language: system
        types: [text]
'

CHECK_CASE_CONFLICT_CONFIG='repos:
  - repo: local
    hooks:
      - id: check-case-conflict
        name: check for case conflicts
        entry: check-case-conflict
        language: system
'

CHECK_ADDED_LARGE_FILES_CONFIG='repos:
  - repo: local
    hooks:
      - id: check-added-large-files
        name: check for added large files
        entry: check-added-large-files
        language: system
'

CHECK_SHEBANG_CONFIG='repos:
  - repo: local
    hooks:
      - id: check-shebang-scripts-are-executable
        name: check that scripts with shebangs are executable
        entry: check-shebang-scripts-are-executable
        language: system
        types: [text]
'

CHECK_EXECUTABLES_HAVE_SHEBANGS_CONFIG='repos:
  - repo: local
    hooks:
      - id: check-executables-have-shebangs
        name: check that executables have shebangs
        entry: check-executables-have-shebangs
        language: system
        types: [text, executable]
'

TRAILING_WHITESPACE_CONFIG='repos:
  - repo: local
    hooks:
      - id: trailing-whitespace
        name: trim trailing whitespace
        entry: trailing-whitespace-fixer
        language: system
        types: [text]
'

MIXED_LINE_ENDING_CONFIG='repos:
  - repo: local
    hooks:
      - id: mixed-line-ending
        name: mixed line ending
        entry: mixed-line-ending
        language: system
        types: [text]
'

END_OF_FILE_FIXER_CONFIG='repos:
  - repo: local
    hooks:
      - id: end-of-file-fixer
        name: fix end of files
        entry: end-of-file-fixer
        language: system
        types: [text]
'

# ── check-shebang-scripts-are-executable ─────────────────────────────────────

@test "non-executable file with shebang is rejected by check-shebang-scripts-are-executable" {
    require_tools check-shebang-scripts-are-executable pre-commit
    local T
    T="$(make_repo feature/non-executable-shebang-test)"
    printf '%s' "${CHECK_SHEBANG_CONFIG}" > "${T}/.pre-commit-config.yaml"
    printf '#!/bin/sh\necho hello\n' > "${T}/test.sh"
    git -C "${T}" add .pre-commit-config.yaml test.sh
    run_hook "${T}"
    assert_rejected_by check-shebang-scripts-are-executable "${status}" "${output}"
}

@test "executable file with shebang passes check-shebang-scripts-are-executable" {
    require_tools check-shebang-scripts-are-executable pre-commit
    local T
    T="$(make_repo feature/executable-shebang-test)"
    printf '%s' "${CHECK_SHEBANG_CONFIG}" > "${T}/.pre-commit-config.yaml"
    printf '#!/bin/sh\necho hello\n' > "${T}/test.sh"
    chmod +x "${T}/test.sh"
    git -C "${T}" add .pre-commit-config.yaml test.sh
    run_hook "${T}"
    [ "${status}" -eq 0 ]
}

# ── check-executables-have-shebangs ──────────────────────────────────────────

@test "executable file without shebang is rejected by check-executables-have-shebangs" {
    require_tools check-executables-have-shebangs pre-commit
    local T
    T="$(make_repo feature/executable-no-shebang-test)"
    printf '%s' "${CHECK_EXECUTABLES_HAVE_SHEBANGS_CONFIG}" > "${T}/.pre-commit-config.yaml"
    printf 'echo hello\n' > "${T}/run.sh"
    chmod +x "${T}/run.sh"
    git -C "${T}" add .pre-commit-config.yaml run.sh
    run_hook "${T}"
    assert_rejected_by check-executables-have-shebangs "${status}" "${output}"
}

@test "executable file with shebang passes check-executables-have-shebangs" {
    require_tools check-executables-have-shebangs pre-commit
    local T
    T="$(make_repo feature/executable-with-shebang-test)"
    printf '%s' "${CHECK_EXECUTABLES_HAVE_SHEBANGS_CONFIG}" > "${T}/.pre-commit-config.yaml"
    printf '#!/bin/sh\necho hello\n' > "${T}/run.sh"
    chmod +x "${T}/run.sh"
    git -C "${T}" add .pre-commit-config.yaml run.sh
    run_hook "${T}"
    [ "${status}" -eq 0 ]
}

# ── trailing-whitespace ───────────────────────────────────────────────────────

@test "text file with trailing spaces is rejected by trailing-whitespace" {
    require_tools trailing-whitespace-fixer pre-commit
    local T
    T="$(make_repo feature/broken-trailing-whitespace-test)"
    printf '%s' "${TRAILING_WHITESPACE_CONFIG}" > "${T}/.pre-commit-config.yaml"
    printf 'hello   \nworld\n' > "${T}/bad.txt"
    git -C "${T}" add .pre-commit-config.yaml bad.txt
    run_hook "${T}"
    assert_rejected_by trailing-whitespace "${status}" "${output}"
}

@test "text file with no trailing whitespace passes trailing-whitespace" {
    require_tools trailing-whitespace-fixer pre-commit
    local T
    T="$(make_repo feature/valid-trailing-whitespace-test)"
    printf '%s' "${TRAILING_WHITESPACE_CONFIG}" > "${T}/.pre-commit-config.yaml"
    printf 'hello\nworld\n' > "${T}/clean.txt"
    git -C "${T}" add .pre-commit-config.yaml clean.txt
    run_hook "${T}"
    [ "${status}" -eq 0 ]
}

# ── mixed-line-ending ─────────────────────────────────────────────────────────

@test "file with mixed CRLF and LF line endings is rejected by mixed-line-ending" {
    require_tools mixed-line-ending pre-commit
    local T
    T="$(make_repo feature/broken-mixed-line-ending-test)"
    printf '%s' "${MIXED_LINE_ENDING_CONFIG}" > "${T}/.pre-commit-config.yaml"
    printf 'first line\r\nsecond line\n' > "${T}/bad.txt"
    git -C "${T}" add .pre-commit-config.yaml bad.txt
    run_hook "${T}"
    assert_rejected_by mixed-line-ending "${status}" "${output}"
}

@test "file with consistent LF-only line endings passes mixed-line-ending" {
    require_tools mixed-line-ending pre-commit
    local T
    T="$(make_repo feature/valid-mixed-line-ending-test)"
    printf '%s' "${MIXED_LINE_ENDING_CONFIG}" > "${T}/.pre-commit-config.yaml"
    printf 'first line\nsecond line\n' > "${T}/clean.txt"
    git -C "${T}" add .pre-commit-config.yaml clean.txt
    run_hook "${T}"
    [ "${status}" -eq 0 ]
}

# ── check-merge-conflict ──────────────────────────────────────────────────────

@test "text file with merge conflict markers is rejected by check-merge-conflict" {
    require_tools check-merge-conflict pre-commit
    local T
    T="$(make_repo feature/broken-merge-conflict-test)"
    printf '%s' "${CHECK_MERGE_CONFLICT_CONFIG}" > "${T}/.pre-commit-config.yaml"
    printf '<<<<<<< HEAD\nsome change\n=======\nother change\n>>>>>>> feature-branch\n' > "${T}/conflict.txt"
    git -C "${T}" add .pre-commit-config.yaml conflict.txt
    run_hook "${T}"
    assert_rejected_by check-merge-conflict "${status}" "${output}"
}

@test "clean text file passes check-merge-conflict" {
    require_tools check-merge-conflict pre-commit
    local T
    T="$(make_repo feature/valid-merge-conflict-test)"
    printf '%s' "${CHECK_MERGE_CONFLICT_CONFIG}" > "${T}/.pre-commit-config.yaml"
    printf 'This file has no merge conflict markers.\n' > "${T}/clean.txt"
    git -C "${T}" add .pre-commit-config.yaml clean.txt
    run_hook "${T}"
    [ "${status}" -eq 0 ]
}

# ── check-case-conflict ───────────────────────────────────────────────────────

@test "files differing only in case are rejected by check-case-conflict" {
    require_tools check-case-conflict pre-commit
    local T
    T="$(make_repo feature/broken-case-conflict-test)"
    printf '%s' "${CHECK_CASE_CONFLICT_CONFIG}" > "${T}/.pre-commit-config.yaml"
    printf 'upper case name\n' > "${T}/File.txt"
    printf 'lower case name\n' > "${T}/file.txt"
    git -C "${T}" add .pre-commit-config.yaml File.txt file.txt
    run_hook "${T}"
    assert_rejected_by check-case-conflict "${status}" "${output}"
}

@test "files with distinct names pass check-case-conflict" {
    require_tools check-case-conflict pre-commit
    local T
    T="$(make_repo feature/valid-case-conflict-test)"
    printf '%s' "${CHECK_CASE_CONFLICT_CONFIG}" > "${T}/.pre-commit-config.yaml"
    printf 'first file\n' > "${T}/alpha.txt"
    printf 'second file\n' > "${T}/beta.txt"
    git -C "${T}" add .pre-commit-config.yaml alpha.txt beta.txt
    run_hook "${T}"
    [ "${status}" -eq 0 ]
}

# ── check-added-large-files ───────────────────────────────────────────────────

@test "file exceeding 500 KB size threshold is rejected by check-added-large-files" {
    require_tools check-added-large-files pre-commit
    local T
    T="$(make_repo feature/large-file-fail-test)"
    printf '%s' "${CHECK_ADDED_LARGE_FILES_CONFIG}" > "${T}/.pre-commit-config.yaml"
    dd if=/dev/zero of="${T}/big.bin" bs=1024 count=600 2>/dev/null
    git -C "${T}" add .pre-commit-config.yaml big.bin
    run_hook "${T}"
    assert_rejected_by check-added-large-files "${status}" "${output}"
}

@test "small file well under 500 KB passes check-added-large-files" {
    require_tools check-added-large-files pre-commit
    local T
    T="$(make_repo feature/large-file-pass-test)"
    printf '%s' "${CHECK_ADDED_LARGE_FILES_CONFIG}" > "${T}/.pre-commit-config.yaml"
    printf 'small file content\n' > "${T}/small.txt"
    git -C "${T}" add .pre-commit-config.yaml small.txt
    run_hook "${T}"
    [ "${status}" -eq 0 ]
}

# ── end-of-file-fixer ─────────────────────────────────────────────────────────

@test "text file missing trailing newline is rejected by end-of-file-fixer" {
    require_tools end-of-file-fixer pre-commit
    local T
    T="$(make_repo feature/broken-eof-test)"
    printf '%s' "${END_OF_FILE_FIXER_CONFIG}" > "${T}/.pre-commit-config.yaml"
    printf 'no newline at end' > "${T}/bad.txt"
    git -C "${T}" add .pre-commit-config.yaml bad.txt
    run_hook "${T}"
    assert_rejected_by end-of-file-fixer "${status}" "${output}"
}

@test "text file with trailing newline passes end-of-file-fixer" {
    require_tools end-of-file-fixer pre-commit
    local T
    T="$(make_repo feature/valid-eof-test)"
    printf '%s' "${END_OF_FILE_FIXER_CONFIG}" > "${T}/.pre-commit-config.yaml"
    printf 'content with trailing newline\n' > "${T}/clean.txt"
    git -C "${T}" add .pre-commit-config.yaml clean.txt
    run_hook "${T}"
    [ "${status}" -eq 0 ]
}
