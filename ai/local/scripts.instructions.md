<!-- Locally Maintained -->
# Script Management Rules

[← Local index](index.md)

This file covers the rules for adding and removing scripts in this repository.

## When adding a new script

1. Create the script in the `src/scripts/` directory.
2. Add `"$SCRIPTS_DIR/<script-name>" \` to the file list of the `make_executable` call in `install`.
3. If the hook calls it, verify it's referenced correctly in `src/hooks/pre-commit` or `src/hooks/pre-push`.

## When removing or inlining a script

1. Delete (or inline) the script file from `src/scripts/`.
2. Remove the corresponding `"$SCRIPTS_DIR/<script-name>" \` line from the file list of the `make_executable` call in `install`.
3. Remove or update any calls to it in `src/hooks/pre-commit` or `src/hooks/pre-push`.

## Invariant to maintain

The file list of the `make_executable` call in `install` must contain exactly these files, and nothing else:

- Every executable entry point in `src/scripts/` (a script called by a hook or directly by a user), listed as `$SCRIPTS_DIR/<name>`.
- Every hook in `src/hooks/` (`pre-commit` and `pre-push`), listed as `$HOOKS_DIR/<name>`.
- Every root-level executable other than `install` itself (e.g. `check-setup`, `acceptance-test`), listed as `$REPO_DIR/<name>`. `install` is left out because it is the script that applies the list.

`install` is the only step that guarantees these files carry the executable bit, so a file missing from the list fails to run wherever that bit was lost, and a file in the list that is not an entry point (such as a sourced library under `src/scripts/lib/`) is made executable for no reason.

A `--system` install makes each listed file `a+rx`, judged from its mode bits rather than `test -x`, because a plain `+x` is masked by the umask the checkout was made under and `test -x` only answers for the caller. It then checks that other users can traverse every directory from `src/hooks` up to `/` and read `src/hooks` and `src/scripts`, and dies naming the nearest directory that fails. It never changes a directory's mode, because opening one up could widen access to a user's home.

Before committing any change that adds, removes, or renames a script, hook or root-level executable, verify the `make_executable` file list is consistent with the actual contents of `src/scripts/`, `src/hooks/` and the repository root.

## `language: system` wrappers invoked by bare name need no PATH symlink

Wrapper scripts referenced by a `language: system` hook in `src/.pre-commit-config.yaml` by bare command name (e.g. `entry: run-eslint`) are resolved by pre-commit through `PATH`. `src/hooks/pre-commit` prepends `$SCRIPTS_DIR` to `PATH` and exports it before anything else runs, and every supported run (a commit, and `pre-commit-check`, which calls the hook with `--all-files`) goes through that hook. Every bare-name wrapper therefore resolves to the copy shipped alongside the hook without any symlink.

When adding a new `language: system` wrapper that is invoked by bare name (MANDATORY):

1. Add it to the file list of the `make_executable` call in `install` (see *When adding a new script*), because pre-commit can only run it if it is executable.
2. Do not add a symlink line for it to `install`, because the hook already puts it on `PATH`.
3. Do not add it to any list of wrappers in a consuming container image (e.g. `credfeto-orchestrator`'s `development-full` / `development-agent`). Those images run `src/scripts/verify-install`, which reads every `language: system` hook from `src/.pre-commit-config.yaml` itself.

## Every `language: system` hook must resolve (MANDATORY)

`src/scripts/verify-install` fails, naming the hook, when the first word of a `language: system` hook's `entry` is not an executable file on `PATH` with `src/scripts` searched first; an entry containing `/` is not checked. `install` runs it last and dies when it fails, and the acceptance-test workflow runs `install` without ignoring its exit status, so the check gates CI. Never make a missing tool or wrapper pass it: remove or rename a wrapper in the same change as every hook entry that names it, and install every tool a hook entry names in `install-deps-arch` and `install-deps-debian`.

A per-user install links the `run-*` wrappers already listed in the *Symlink system-hook wrappers onto PATH* block of `install` into `$HOME/.local/bin`; the hook does not need these links, which is why a new wrapper gets none (step 2 above). A `--system` install must create no wrapper links, because `src/hooks/pre-commit` prepends its own `src/scripts` to `PATH` for every user who commits through it.

`composite-action-lint` is not shipped in `src/scripts/`, so the hook cannot put it on `PATH`. A per-user install symlinks it from the Go bin directory into `$HOME/.local/bin`; a `--system` install must copy it (with `sudo install -m 0755`) into the system bin directory (`/usr/local/bin` by default) rather than symlink it, because a link into the installing user's home directory is unreadable for every other user.

## pipx packages are always installed shared (MANDATORY)

`install-deps-arch` and `install-deps-debian` install every pipx package through `pipx_ensure` in `lib/common.sh`, which runs pipx as root with `PIPX_HOME=/opt/pipx`, `PIPX_BIN_DIR=/usr/local/bin` and `PIPX_MAN_DIR=/usr/local/share/man` under `umask 022`, then runs `chmod -R a+rX /opt/pipx`. The rules that follow from this:

1. Never call `pipx install` / `pipx upgrade` directly from an install script, and never install a pipx package into the caller's `~/.local/bin`, because a `--system` install serves every account and a per-user copy is unreachable for all of them but one.
2. Use the env-var form, not `pipx --global`, because older pipx releases (e.g. the one in Ubuntu 22.04) do not support `--global`.
3. Never skip the shared install because the command is already on `PATH`, because that copy may be a per-user one; re-running the script must leave every account able to run the tool with no manual step.
4. Keep the `umask 022` and the `chmod -R a+rX`, because sudo keeps the caller's umask and pipx keeps an existing venv's modes, so only the `chmod` repairs a venv an earlier run created unreadable.
5. When adding a pipx-installed tool, check it in `check-setup` with `pipx_tool_usable` rather than `has`, so `check-setup --system` fails a copy that only resolves under `$HOME`, or a shared venv other users cannot read, and gives the shared install command (`shared_pipx_hint`) as the fix.

## npm packages are always installed shared (MANDATORY)

`install-deps-arch` and `install-deps-debian` install every npm package through `install_npm_globals` in `lib/common.sh`, which runs `npm install --global --prefix /usr/local --engine-strict --ignore-scripts` as root under `umask 022`, then runs `chmod -R a+rX /usr/local/lib/node_modules`. The Node.js runtime is shared too: the `pacman` `nodejs` and `npm` packages on Arch, and on Debian / Ubuntu the latest nodejs.org LTS tarball, checksum-verified and unpacked into `/usr/local` by `install_shared_node`. The rules that follow from this:

1. Never call `npm install --global` directly from an install script, and never install an npm package into the caller's nvm Node under `$HOME`, because a `--system` install serves every account and a per-user copy is unreachable for all of them but one.
2. Never gate the shared install on `node` being on `PATH`, or skip it because the command already resolves, because that copy may be nvm's under `$HOME`; re-running the script must leave every account able to run the tool with no manual step.
3. Keep the `umask 022` and the `chmod -R a+rX`, because sudo keeps the caller's umask, so only the `chmod` repairs a tree an earlier run created unreadable.
4. Keep `--ignore-scripts`, because package scripts would run as root, and `--engine-strict`, so a node too old for a package fails the install instead of leaving a linter that only fails when a hook runs it.
5. Never take Node.js from the Debian / Ubuntu `nodejs` package, because it is older than the linters' `engines` allow, and never link to an nvm Node, because other users cannot read `$HOME`.
6. When adding an npm-installed tool, check it in `check-setup` with `npm_tool_usable` rather than `has`, so `check-setup --system` fails a copy that only resolves under `$HOME`, a shared package other users cannot read, or a tool whose `node` other users cannot run, and gives the shared install command (`shared_npm_hint`) as the fix.

## dotnet tools and actionlint are installed shared (MANDATORY)

`install-deps-arch` and `install-deps-debian` install `cscleanup` through `install_cscleanup` in `lib/common.sh`, which installs it twice: into the `$HOME`-scoped tool manifest (`install_home_dotnet_tool`), so `dotnet cscleanup` keeps working, and shared for every account (`install_shared_dotnet_tool`), as root with `--tool-path /opt/dotnet-tools` under `umask 022`, then `chmod -R a+rX /opt/dotnet-tools`, plus an exec wrapper in `/usr/local/bin`. They install `actionlint` through `install_shared_actionlint`, which downloads the latest release tarball, verifies it against the release's checksums file and installs it to `/usr/local/bin` with `sudo install -m 0755`. The rules that follow from this:

1. Never install a dotnet tool for the hooks only into `$HOME` (a manifest or `~/.dotnet/tools`), and never install `actionlint` with `go install` into `$HOME`, because a `--system` install serves every account and a per-user copy is unreachable for all of them but one.
2. Never skip the shared install because the command already resolves, because that copy may be a per-user one; skip `actionlint` only when `/usr/local/bin/actionlint` is already the latest release and a real file, not a link.
3. Keep the `umask 022` and the `chmod -R a+rX`, because sudo keeps the caller's umask, so only the `chmod` repairs a tool path an earlier run created unreadable.
4. Run `dotnet` under sudo by its full path, because sudo's `secure_path` may not contain the caller's SDK.
5. The `/usr/local/bin` wrapper is a local exception to the rule against putting dotnet tools on `PATH`: it is an `exec` script, not a symlink, so the tool's own apphost resolves its files from `/opt/dotnet-tools`, and the hooks still reach the tool through `src/scripts/lib/dotnet-tool.sh`, whose `shared` method runs `/opt/dotnet-tools/<command>` when no per-user copy is found.
6. Never drop the checksum verification of a downloaded release, and never install from a download whose checksum line is missing.
7. When adding a shared dotnet tool, check it in `check-setup` with `shared_dotnet_tool_usable`, and a shared release binary with `shared_tool_usable`, rather than `has`, so `check-setup --system` fails a copy that only resolves under `$HOME`, or a shared copy other users cannot run, and points to `./install-deps-arch` or `./install-deps-debian` (`shared_install_deps_hint`) as the fix.
8. Install every dotnet tool with `dotnet tool install --allow-roll-forward`, and update the shared copy with that same command rather than `dotnet tool update`, which has no `--allow-roll-forward` and reinstalls the tool without it, because a tool installed with roll-forward runs on a newer .NET runtime for every caller when the runtime it targets is absent. Never set `DOTNET_ROLL_FORWARD` in a hook or script to make a tool run: it only helps that one caller and hides an install that lacks roll-forward.

## Purpose of `--all-files` mode (MANDATORY)

`hooks/pre-commit --all-files` (invoked via the `pre-commit-check` wrapper) exists to detect, and wherever a fixer script exists for the problem silently *fix*, every issue across the whole tracked tree, with no commit in progress. It is the supported way to get a trustworthy "everything in the repo is clean" signal, e.g. as the mandatory pre-work baseline check before starting a task (see `ai/global/git.instructions.md`'s "Pre-Work Baseline Check"). A false "all checks passed" result from `--all-files` defeats that purpose for every consumer of this repo's hooks, so this is treated as a correctness bug, not a nice-to-have, whenever it happens.

**Corollary for script authors (MANDATORY):** any script that derives its own file list from git state (`git diff --cached`, `git status`, etc.) instead of taking it from the caller must recognise `--all-files` mode (accept it as `$1`, or otherwise have it threaded through) and switch to `git ls-files`, filtered the same way as its staged-mode list, when it is set. A script that unconditionally re-derives `git diff --cached` internally will silently no-op in `--all-files` mode whenever nothing happens to be staged, even though `hooks/pre-commit` itself correctly decided the category should run. This is not a hypothetical: `check-changelog`, the .NET formatter, and `clean-package-lock-registry` all shipped with exactly this bug, since none of them looked at the mode `hooks/pre-commit` had already resolved into `CHECK_FILES`, so all three silently skipped their real work under `--all-files` with an empty stage. See `hooks/pre-commit`'s `MODE_ARG` for the pattern that threads the mode down to a called script. Enforced by `test/mode-arg-convention.bats`, which fails if any script under `src/scripts/` (other than `lib/mode-arg.sh` itself) calls `git diff --cached` or `git status` directly.

## Fixer scripts: staging and exit-code convention (MANDATORY)

A "fixer" script can modify files to correct a problem (e.g. `buildtest`'s formatter step in `lib/dotnet-format.sh`, `clean-package-lock-registry`), distinct from a pure validator that only reports problems and never writes (e.g. `run-eslint`, `run-stylelint`, neither of which pass `--fix`-style flags today).

Every fixer script must:

1. **Re-stage any file it modifies**, with `git add <file>`, before returning; the fix must land in the commit currently being built, not be left as an unstaged working-tree change.
2. **Exit 0 whenever the fix step itself succeeded**, regardless of whether any file was actually changed. Do not invent a distinct "success, and I changed something" exit code; there is no standard non-zero code reserved for this, and none should be added.
3. **Exit non-zero only on genuine failure** (the fixing tool itself errored, or a required dependency is missing). On this path, do not stage anything.

A caller that needs to know whether a fixer changed anything (for example, to tell a human/agent "some files were auto-fixed; re-add and re-run") must determine this itself by comparing repo state before and after the fixer ran (`git status --short` / `git diff --cached --name-only`), not by inspecting the fixer's exit code.

`lib/dotnet-format.sh` (`format_dotnet_sources`, called by `buildtest`) and `clean-package-lock-registry` are the reference implementations of this convention.

A fixer may also validate what it cannot fix, and exit non-zero for that, as an exception to rule 3 above: anything it did fix stays re-staged even though it exits non-zero. `clean-package-lock-registry` rewrites (and re-stages) the one private registry it can map safely, `https://npm.markridgwell.com/`, then checks every target `package-lock.json` and exits 1, naming each file and host, when any `http(s)` `resolved` URL still points at a host other than `registry.npmjs.org`. It checks every lock file before exiting so one run reports all of them, and ignores non-`http(s)` values (`git+ssh://`, `file:`), which are not registry URLs. Another registry host is never rewritten, because its tarballs may differ from the public registry's; the lock file must be regenerated against `https://registry.npmjs.org/` instead.
