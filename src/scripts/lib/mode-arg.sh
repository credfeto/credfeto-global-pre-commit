#! /bin/sh
# Shared helper sourced by check-changelog, buildtest, run-bats,
# clean-package-lock-registry, check-filenames,
# check-lowercase-extensions and check-no-em-dashes (and by hooks/pre-commit
# itself). Not intended
# to be run directly. Depends on the caller already defining die().
#
# Implements the shared `[--all-files]` convention: a script that derives its
# own file list from git must select every tracked file (git ls-files)
# instead of only staged ones (git diff --cached) when running in all-files
# mode, or it silently reverts to a no-op there whenever nothing happens to
# be staged. See ai/local/scripts.instructions.md's "Purpose of --all-files
# mode" section for the full rationale.

# Sets MODE to "commit" (default) or "all-files" from $1, dying via the
# caller's die() on any other argument.
parse_all_files_mode_arg() {
    MODE=commit
    case "${1:-}" in
        "") ;;
        --all-files) MODE="all-files" ;;
        *) die "unknown argument: $1 (supported: --all-files)" ;;
    esac
}

# Prints the files matching the extended grep pattern $1 from the current
# MODE's target set: every tracked file in all-files mode, staged
# non-deleted files only otherwise. Requires MODE to already be set (see
# parse_all_files_mode_arg above).
#
# --diff-filter=d (exclusion-based) rather than an inclusion list like ACM:
# an inclusion list silently drops any status letter someone forgot to
# enumerate -- that is exactly how a rename with edited content (status R,
# not M) was excluded and let rename+edit-only commits skip hooks/pre-commit's
# own checks (see its STAGED variable, fixed for the identical reason).
#
# Both git calls run with `-C "$(git rev-parse --show-toplevel)"` so their
# output is always repo-root-relative, regardless of the caller's own cwd:
# `git ls-files` alone prints paths relative to the *current directory*,
# while `git diff --name-only` alone prints paths relative to the *repo
# root* -- an asymmetry that would otherwise make the all-files and commit
# branches return differently-rooted paths when invoked from a subdirectory.
#
# Both lists are read and filtered NUL-separated (git -z, grep -z), so $1 is
# matched against each whole, unquoted name, then printed one per line for
# callers, since sh has no arrays to hold a NUL-separated list. Line-separated
# git output C-quotes any name holding a double quote, a backslash or a
# control character, and by default (core.quotePath) any non-ASCII byte too,
# and $1 would then be matched against the quoted form ("scr\303\255pt.sh",
# quotes included) and silently miss the file. A name containing a newline
# still prints as two lines; check-filenames rejects such names, using
# git_target_files_z below.
git_target_files() {
    # git_target_files_z runs in a pipeline subshell below, where its own
    # failure would be lost behind tr's exit status.
    git rev-parse --show-toplevel > /dev/null || return 1
    git_target_files_z "$1" | tr '\000' '\n'
}

# As git_target_files, but each name is NUL-terminated rather than printed
# one per line, so a name containing a newline stays one entry. Succeeds when
# no name matches, failing only when grep itself does.
git_target_files_z() {
    _mode_arg_repo_root=$(git rev-parse --show-toplevel) || return 1
    if [ "$MODE" = "all-files" ]; then
        git -C "$_mode_arg_repo_root" ls-files -z
    else
        git -C "$_mode_arg_repo_root" diff --cached --name-only --diff-filter=d -z
    fi | { grep -zE "$1" || [ $? -eq 1 ]; }
}

# Prints the status letter and repo-root-relative path of every file a change
# touches, each NUL-terminated (status, then path), failing when git does
# (for example, an unreadable index). With no arguments the change is the
# index against HEAD, a commit's; with <base> <to> it is the range from
# commit <base> to <to>. --no-renames reports a rename as a deletion (D) of
# its old name plus an addition (A) of its new one, so a caller sees every
# name that no longer exists after the change. Output stays NUL-terminated
# because callers here are bash, which can read it verbatim (read -d ''); a
# name containing a newline is therefore supported.
#
# Independent of MODE: there is no change to report in all-files mode, so a
# caller uses this only when narrowing work to the files a change touches.
git_change_name_status() {
    _mode_arg_repo_root=$(git rev-parse --show-toplevel) || return 1
    if [ "$#" -eq 0 ]; then
        git -C "$_mode_arg_repo_root" diff --cached --name-status --no-renames -z
    else
        git -C "$_mode_arg_repo_root" diff --name-status --no-renames -z "$1" "$2" --
    fi
}

# Prints the staged change to the repo-root-relative <file> as a patch with
# no context lines, so each "+" line after a hunk header is a line the commit
# adds, numbered from the header's "+start". The name is matched literally,
# never as a glob. Text is diffed whatever git or .gitattributes would call
# binary, and no textconv, external diff or colour applies, so the patch is
# the raw staged bytes. --no-renames diffs a renamed file as a deletion plus
# an addition, so every line of it counts as added under its new name.
#
# Independent of MODE: there is no change to diff in all-files mode.
git_staged_file_patch() {
    _mode_arg_repo_root=$(git rev-parse --show-toplevel) || return 1
    git -C "$_mode_arg_repo_root" diff --cached --no-renames --unified=0 --text \
        --no-color --no-ext-diff --no-textconv -- ":(literal)$1"
}
