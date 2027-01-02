# credfeto-global-pre-commit

Global git hooks that run automatically on every `git commit` across every
repository on the machine, with no per-repo setup required.

Used as the local enforcement layer alongside the
[GitHub API proxy](https://github.com/dnyw4l3n13/github-api-proxy), which
blocks the same operations at the API level.

---

## How global hooks work

Git supports a machine-wide hooks directory via `core.hooksPath` (git ≥ 2.9).
When set, git uses that directory for every repository instead of the
per-repo `.git/hooks/`. The `install` script sets this once and it applies
to all present and future clones.

The directory holds three hooks: `pre-commit` runs the checks, `commit-msg`
refuses a message holding an AI attribution footer (see
[No AI attribution footers](#no-ai-attribution-footers)) and adds the
[Pre-commit timings](#pre-commit-timings) trailer to the message, and
`pre-push` guards pushes (see [What is always blocked](#what-is-always-blocked)).

---

## Dependencies

Every hook uses `language: system` and calls a binary already on `PATH`.
Running `install` auto-detects the platform (Arch-based or Debian-based) and
calls the appropriate deps script automatically. You can also run them manually:

### Arch Linux

```sh
./install-deps-arch
```

Expects [Chaotic-AUR](https://aur.chaotic.cx/) to be configured as a `pacman`
repo, because some of the packages below are only available from it. No AUR
helper is needed and nothing is built with `makepkg`.

| Source | Packages |
| -------- | ---------- |
| `pacman` | `git`, `bats`, `go`, `pre-commit`, `shellcheck`, `yamllint`, `python-flake8`, `python-pylint`, `ansible-lint`, `libxml2`, `python-pipx`, `trivy`, `parallel`, `curl`, `nvm`, `nodejs`, `npm`, `sqlfluff`, `python-cfn-lint` |
| GitHub releases | `hadolint`, `dotenv-linter`, `trufflehog` (downloaded to `/usr/local/bin`) |
| GitHub releases (shared, see below) | `actionlint`, checksum-verified and installed to `/usr/local/bin` |
| `pipx` (shared, see below) | `pre-commit-hooks` (no AUR package exists), `zizmor` |
| `npm -g` (shared, see below) | `markdownlint-cli`, `eslint`, `stylelint`, `stylelint-config-standard` |
| `dotnet tool` (shared, see below) | `Credfeto.DotNet.Repo.Formatter` (`cscleanup`), skipped with a warning if `dotnet` is not on `PATH` |
| `go install` | `composite-action-lint` |

The `pacman` `nvm` package does not load nvm into the shell. The hook linters do not
need it, because they run on the shared `pacman` `nodejs`, but before `nvm` (and any
Node.js it installs) can be used for your own projects, source its init script from
your shell rc file (e.g. `~/.bashrc`) and open a new shell:

```sh
source /usr/share/nvm/init-nvm.sh
```

### Debian / Ubuntu

Tested on Ubuntu 22.04 LTS and Debian 12 (Bookworm).

```sh
./install-deps-debian
```

| Source | Packages |
| -------- | ---------- |
| `apt` | `git`, `bats`, `pre-commit`, `shellcheck`, `yamllint`, `flake8`, `python3-venv`, `libxml2-utils`, `curl`, `gpg`, `pipx`, `parallel`, `xz-utils` |
| `apt` (fallback: shared `pipx`) | `ansible-lint`, `python3-pylint` (`pylint` from `pipx`), installed via `pipx` on releases where the `apt` package is unavailable |
| GitHub releases | `hadolint`, `dotenv-linter`, `trufflehog`, `trivy` (downloaded to `/usr/local/bin`) |
| GitHub releases (shared, see below) | `actionlint`, checksum-verified and installed to `/usr/local/bin` |
| nodejs.org | Node.js (`node`, `npm`), the latest LTS tarball, checksum-verified and unpacked into `/usr/local` |
| `pipx` (shared, see below) | `pre-commit-hooks`, `sqlfluff`, `cfn-lint`, `zizmor` |
| `npm -g` (shared, see below) | `markdownlint-cli`, `eslint`, `stylelint`, `stylelint-config-standard` |
| `dotnet tool` (shared, see below) | `Credfeto.DotNet.Repo.Formatter` (`cscleanup`), skipped with a warning if `dotnet` is not on `PATH` |
| `go install` | `composite-action-lint`, skipped with a warning if `go` is not on `PATH` |

`nvm` is not in `apt`, so it is installed using nvm's official install script.
The `apt` `nodejs` is older than the npm linters support, so Node.js is installed from
nodejs.org instead; it is skipped only when `/usr/local/bin/node` is already the latest
LTS and a real file, not a link (e.g. into an nvm Node under `$HOME`).

### Notes applicable to both scripts

- Safe to run multiple times: each step is idempotent.
- The latest-release lookups for tools installed from GitHub releases (actionlint,
  hadolint, dotenv-linter, trufflehog and, on Debian / Ubuntu, trivy) use the GitHub
  API. When `GITHUB_TOKEN` (or, if that is unset or empty, `GH_TOKEN`) is set, it is
  sent as a bearer token, so the lookups are not held to the unauthenticated limit of
  60 requests an hour per IP address. Without a token they are sent unauthenticated.
  If GitHub rejects the token (HTTP 401, for example because it is stale or revoked),
  a warning is printed and the lookup is retried once without it.
- The .NET SDK is not installed: install it separately and the script will pick it up
  automatically.
- `cscleanup` is installed twice. The first copy is a local `dotnet` tool in the
  `$HOME`-scoped tool manifest (`~/.config/dotnet-tools.json` or `~/dotnet-tools.json`,
  whichever the SDK uses; one is created if neither exists), so it runs as
  `dotnet cscleanup` from any directory under `$HOME`. The second is a shared copy for
  every account: installed as root with `--tool-path /opt/dotnet-tools` under
  `umask 022`, after which `/opt/dotnet-tools` is made readable by all users
  (`chmod -R a+rX`), with a `/usr/local/bin/cscleanup` wrapper that runs it. The hooks
  use the shared copy when no per-user copy is found, which is what lets
  `./install --system` hooks run it for every user. A copy under `$HOME` does not stop
  the shared install.
- `actionlint` is downloaded from its GitHub release, verified against the release's
  checksums file, and installed to `/usr/local/bin` with mode `0755`. It is skipped only
  when `/usr/local/bin/actionlint` is already the latest release and a real file, not a
  link; a copy elsewhere (e.g. under `$HOME`) does not stop the shared install.
- `pipx` packages are installed once for every account, not per user: as root, with
  `PIPX_HOME=/opt/pipx`, `PIPX_BIN_DIR=/usr/local/bin` and
  `PIPX_MAN_DIR=/usr/local/share/man`, under `umask 022`, after which `/opt/pipx` is
  made readable by all users (`chmod -R a+rX`). This is what lets `./install --system`
  hooks run the `pre-commit-hooks` tools (`check-merge-conflict`, `end-of-file-fixer`,
  ...) for every user. A copy already in your own `~/.local/bin` is left alone and does
  not stop the shared install; re-running the script repairs a shared install that other
  users cannot read. To install one package by hand the same way:

  ```sh
  (umask 022 && sudo env PIPX_HOME=/opt/pipx PIPX_BIN_DIR=/usr/local/bin PIPX_MAN_DIR=/usr/local/share/man pipx install pre-commit-hooks) && sudo chmod -R a+rX /opt/pipx
  ```

- `npm -g` packages are also installed once for every account, never into an nvm Node
  under `$HOME`: as root, with `--prefix /usr/local`, under `umask 022`, after which
  `/usr/local/lib/node_modules` is made readable by all users (`chmod -R a+rX`). Their
  commands land in `/usr/local/bin` and run on the shared `node` (from `pacman` on Arch,
  from nodejs.org in `/usr/local` on Debian / Ubuntu). `--engine-strict` makes a `node`
  too old for a package fail the install, and `--ignore-scripts` stops package scripts
  running as root. Copies already in your own nvm Node are left alone and do not stop
  the shared install. To install one package by hand the same way:

  ```sh
  (umask 022 && sudo npm install --global --prefix /usr/local --engine-strict --ignore-scripts eslint) && sudo chmod -R a+rX /usr/local/lib/node_modules
  ```

---

## Install

```sh
git clone https://github.com/credfeto/credfeto-global-pre-commit.git ~/.global-hooks
cd ~/.global-hooks
./install
```

To install for every user on the machine instead, run `./install --system` (needs `sudo`).
Every other user then runs the hooks straight from this checkout, so every directory from
`/` down to `src/hooks` must be traversable by other users (`o+x`), and `src/hooks` and
`src/scripts` readable by them too (`o+rx`). `install --system` checks this and stops,
naming the directory nearest `src/hooks` that is not, without changing any directory itself. A clone
under a private home directory, or one made under a restrictive `umask` such as `027`,
usually fails this check: fix the named directory with the `chmod` the message prints, or clone into a
shared location such as `/opt` and run `./install --system` from there.

`install` will:

1. Make all hook and script files executable, changing only files that need it, so it also works from a read-only, root-owned copy
   - With `--system`: the files are made readable and executable by all users (`chmod a+rx`, retried with `sudo` when refused) rather than only `+x`, which a restrictive `umask` masks; then every directory from `src/hooks` up to `/` is checked as above
2. Auto-detect the platform and run `install-deps-arch` or `install-deps-debian`
3. Run `git config --global core.hooksPath <hooks-dir>` (`git config --system` with `--system`)
4. Symlink the `run-eslint`, `run-stylelint`, `run-bats`, and `run-pylint` wrapper scripts to `~/.local/bin` (not required for the hook, which puts `src/scripts` on `PATH` itself), remove a `run-psscriptanalyzer` symlink left there by an earlier install, and symlink `composite-action-lint` there too if it is built in the Go bin directory (`$(go env GOBIN)` when set, otherwise `bin` under the first `$(go env GOPATH)` entry; if `go env` fails, install warns and skips it)
   - With `--system`: no `run-*` links are created, and `composite-action-lint` is copied into `/usr/local/bin` with mode `0755` rather than linked, so every user can run it
5. Validate the `.pre-commit-config.yaml` schema (no managed environments to install, because every hook is `language: system`)
6. Print a status table of every check showing which are active and which need a system tool installed
   - With `--system`: a `pipx` tool (`pre-commit-hooks`, `sqlfluff`, `cfn-lint`, `pylint`, `ansible-lint`, `zizmor`) found only under `$HOME`, or whose shared `/opt/pipx` venv other users cannot read, is marked as failing, because other users cannot run it
   - With `--system`: an npm tool (`markdownlint`, `eslint`, `stylelint`) found only under `$HOME`, whose shared `/usr/local/lib/node_modules` package other users cannot read, or whose `node` is only under `$HOME` or not executable by other users, is marked as failing for the same reason
   - With `--system`: `pre-commit`, `yamllint`, `flake8`, `actionlint` and `cscleanup` found only under `$HOME`, or whose shared copy other users cannot run, are marked as failing for the same reason
7. Run `src/scripts/verify-install`, and fail when any `language: system` hook's command cannot run (see [Verify the install](#verify-the-install))

`pre-commit` must be installed for linting to run. Install it shared for every user with
`pipx`, as described above:

```sh
(umask 022 && sudo env PIPX_HOME=/opt/pipx PIPX_BIN_DIR=/usr/local/bin PIPX_MAN_DIR=/usr/local/share/man pipx install pre-commit) && sudo chmod -R a+rX /opt/pipx
```

### Why every hook is `language: system`

By default, pre-commit auto-installs each hook into its own managed environment
(a Python venv, a node_modules, etc.) on first run, typically 1-3 minutes
and ~150 MB on disk. That cost is a one-off on a developer workstation, but on
ephemeral containers (Docker / CI / agent spawns) it's paid on every fresh
spawn.

This config opts out of that model: every hook is declared `language: system`
and calls a binary already on `PATH`. Faster startup, smaller image, no
per-spawn redownloads, but you have to install the tools yourself. `install`
prints what's missing and exact install commands.

System tools required for full coverage: `pre-commit-hooks` (pip), `shellcheck`,
`yamllint`, `flake8`, `markdownlint`, `ansible-lint`, `hadolint`, `actionlint`,
`pylint`, `stylelint`, `dotenv-linter`, `eslint`, `xmllint`,
`trufflehog`, `trivy`, `sqlfluff`, `cfn-lint`, `zizmor`. `install` fails when a
`language: system` hook's command is missing (see
[Verify the install](#verify-the-install)).

Example output:

```text
Global pre-commit hooks installed.
Hooks directory: /home/user/.global-hooks/src/hooks

Check status:
  ✓ active   ✗ tool not installed (skipped)   - conditional on file type

Always-on:
  ✓  No merge commits
  ✓  No merge conflict markers
  ✓  No case sensitivity conflicts
  ✓  No ignored files tracked
  ✗  Secret scanning (trufflehog)        not installed; see install instructions below

Conditional (triggered by file type + tool availability):
  -  .NET build + test (*.cs/csproj/sln)  dotnet 10.0.203
  -  NPM tests (*.ts/tsx/js/jsx)          npm 10.9.7
  -  T-SQL lint: dotnet tsqllint (*.sql)  dotnet 10.0.203
  ✗  SQL style: sqlfluff (*.sql)          not installed
  ✗  CloudFormation: cfn-lint             not installed
  -  pre-commit framework                 delegated if .pre-commit-config.yaml present

To install missing tools:
  trufflehog:  curl -sSfL https://raw.githubusercontent.com/trufflesecurity/trufflehog/main/scripts/install.sh | sh -s -- -b /usr/local/bin
  sqlfluff:    (umask 022 && sudo env PIPX_HOME=/opt/pipx PIPX_BIN_DIR=/usr/local/bin PIPX_MAN_DIR=/usr/local/share/man pipx install sqlfluff) && sudo chmod -R a+rX /opt/pipx
  cfn-lint:    (umask 022 && sudo env PIPX_HOME=/opt/pipx PIPX_BIN_DIR=/usr/local/bin PIPX_MAN_DIR=/usr/local/share/man pipx install cfn-lint) && sudo chmod -R a+rX /opt/pipx
```

### Re-running after updates

```sh
cd ~/.global-hooks
git pull
./install
```

### Verify the install

```sh
git config --global core.hooksPath
# should print the hooks directory path
src/scripts/verify-install
# should print that every system hook command resolves to an executable
```

`src/scripts/verify-install` checks that every `language: system` hook in
`src/.pre-commit-config.yaml` can run: the first word of the hook's `entry` must
name an executable file on `PATH`, with `src/scripts` searched first, as the
hook does itself. An entry containing `/` is a path, not a command looked up on
`PATH`, so it is not checked. It lists every hook whose command is missing or
not executable and exits non-zero, so a missing tool, or a wrapper deleted
while a hook still names it, fails here rather than on the first commit that
triggers the hook. `install` runs it last and fails when it fails. Images and
installs that build on this repository run it instead of keeping their own list
of wrappers to check.

---

## Checks

### Always-on (every commit)

**Shell (run directly, before pre-commit):**

| Check | Script | What it catches |
| --- | --- | --- |
| No commits in reference clones | `scripts/check-reference-repo` | Blocks a commit when the repository's top level, with symlinks resolved, is the reference root or beneath it (see [What is always blocked](#what-is-always-blocked)). Skipped in `--all-files` mode |
| No merge commits | `scripts/check-merge-commits` | Blocks if `MERGE_HEAD` is present (rebase instead of merge) |
| Printable ASCII file names | `scripts/check-filenames` | Fails, naming each one, if a staged file (every tracked file in `--all-files` mode) has a name holding a control character (0x00-0x1F or 0x7F, including a newline or a tab) or a non-ASCII byte. Each name is printed escaped (`\n`, `\t`, `\r`, `\\`, otherwise `\ooo` octal), so a control character in it cannot reach the terminal. Staged deletions are not checked |
| Lower-case file extensions | `scripts/check-lowercase-extensions` | Fails, naming each one, if a staged file (every tracked file in `--all-files` mode) has an extension holding an upper-case letter, so the other scripts and hooks match extensions case-sensitively. The extension is the last `.`-segment of the base name once leading dots are stripped, so `appsettings.Development.json`, `Makefile` and `.Rprofile` pass. Each entry in the script's `ALLOWED_EXTENSIONS` (`DotSettings`, for JetBrains Rider and ReSharper solution settings) is the one required spelling of that extension: an extension matching an entry case-insensitively passes only when spelt exactly as listed, so `.DotSettings` passes but `.dotsettings` and `.DOTSETTINGS` fail. Staged deletions are not checked |
| No em or en dashes | `scripts/check-no-em-dashes` | Fails, giving `file:line` for each one, if a line the commit adds (any line of a tracked file in `--all-files` mode) holds an em dash (U+2014) or an en dash (U+2013). Mirrors the pull request `check-no-em-dashes` action: files under `ai/global/` are skipped, the root `CHANGELOG.md` is checked only above its first released heading, and files holding a NUL byte, symlinks and submodules are skipped. Commit mode reads the staged copy; a renamed file counts as all added. Matched as UTF-8 bytes, so the locale does not matter. Staged deletions are not checked |
| No ignored files tracked | `scripts/check-ignored-files` | Fails if a tracked file is matched by `.gitignore` rules |
| No `src/FunFair.props` outside funfair-tech | `scripts/check-funfair-props` | When the `origin` remote's owner is not `funfair-tech` (case-insensitive; skipped when there is no `origin`), `git rm`s a tracked `src/FunFair.props` (staging the removal) or deletes an untracked one, then fails so the commit can be re-run with the removal included. Under `git commit -a`, `-i` or `<paths>`, git discards index changes made by a failing hook, so the file is only deleted and the message gives the `git rm` command to stage it. Also runs in `--all-files` mode |
| Secret scanning | `scripts/check-secrets` | Runs `trufflehog --only-verified`; **skipped if not installed** |

**pre-commit hooks (tools from the `pre-commit-hooks` pip package, run as `language: system`):**

| Check | Hook ID | What it catches |
| --- | --- | --- |
| No merge conflict markers | `check-merge-conflict` | Scans staged files for `<<<<<<<` / `>>>>>>>` |
| No case sensitivity conflicts | `check-case-conflict` | Fails if two tracked files differ only by case |
| No large files | `check-added-large-files` | Blocks accidentally staged binaries/large assets |
| End-of-file newline | `end-of-file-fixer` | Ensures files end with a newline (auto-fixes) |
| No trailing whitespace | `trailing-whitespace` | Trims trailing whitespace (auto-fixes) |
| Consistent line endings | `mixed-line-ending` | Prevents CRLF/LF mix |
| Valid TOML | `check-toml` | Syntax-checks `*.toml` (`Cargo.toml`, `pyproject.toml`, etc.) |
| No private keys | `detect-private-key` | Pattern-matches common private key headers |
| Executables have shebangs | `check-executables-have-shebangs` | Catches executable files missing `#!` |
| Shebang scripts are `+x` | `check-shebang-scripts-are-executable` | Inverse: shebang files that aren't executable |

### Conditional (triggered by staged file types + tool availability)

| Trigger | Check | Command |
| --- | --- | --- |
| `pre-commit` on PATH, repo has `.pre-commit-config.yaml` | Run project pre-commit hooks (a `bats` hook runs last, in its own second pass, see [Bats test selection](#bats-test-selection-run-bats)) | `pre-commit run` |
| `pre-commit` on PATH, no project config | Run global linters (`.pre-commit-config.yaml`; its `bats` hook runs last, in its own second pass) | `pre-commit run --config <global>` |
| `*.cs / *.csproj / *.sln / *.slnx / *.props / *.targets / *.globalconfig / *.ruleset` | Benchmark project naming: a project whose `.cs` files use BenchmarkDotNet (`using BenchmarkDotNet…` or `[Benchmark]`, even when the package only comes in transitively) must be named `<Name>.Benchmark.Tests` and use that namespace, the only benchmark name `buildtest` keeps out of its main test run | `scripts/check-benchmark-project-names` |
| `*.cs / *.csproj / *.sln / *.slnx / *.props / *.targets` + `dotnet` on PATH | One solution restore, then `dotnet format --no-restore` on the staged `.cs` files and `cscleanup` (`Credfeto.DotNet.Repo.Formatter`) on the staged `.cs`/`.csproj` files (every tracked one in `--all-files` mode), re-staging what they change, then a full .NET build + test (integration tests and all benchmark test projects always excluded from the main run via a static filter; only the benchmark projects staged changes could affect are then run individually and sequentially, see `scripts/benchmark-test-affected`; that benchmark step is skipped for an AI agent's commit (`CLAUDECODE=1`), leaving the benchmarks to CI, and on a pre-release .NET SDK), reporting the slowest tests and build parts and each step's time (see [Slow tests and slow build parts](#slow-tests-and-slow-build-parts)) | `scripts/buildtest` |
| `*.ts / *.tsx / *.js / *.jsx` + `package.json` + `npm` on PATH | NPM tests | `npm run test:noe2e` (falls back to `npm test`) |
| `*.sql` + `dotnet` on PATH | T-SQL lint | `dotnet tsqllint .` |
| `*.sql` + `sqlfluff` on PATH | SQL style fix of staged `*.sql` files, re-staging only those (the commit is blocked if a staged `*.sql` file also has unstaged changes), then SQL style lint | `sqlfluff fix -- <staged *.sql files>`, then `sqlfluff lint .` |
| `*.yaml / *.yml / *.json / *.template` with a top-level `AWSTemplateFormatVersion` key + `cfn-lint` on PATH | CloudFormation lint | `cfn-lint <changed files>` |

All triggered checks must pass. Missing tools are skipped silently.
The commit is blocked on the first failure.

### Super-linter equivalent (`.pre-commit-config.yaml`)

Mirrors the super-linter `VALIDATE_*` configuration, run by `pre-commit` against
staged files only (equivalent to `VALIDATE_ALL_CODEBASE: false`).

Every hook is a `repo: local` hook declared `language: system`, so pre-commit
installs nothing itself and each tool must be on `PATH`:

| VALIDATE_* | Tool | File trigger |
| --- | --- | --- |
| `VALIDATE_JSON` / `VALIDATE_XML` / `VALIDATE_YAML` (syntax) | `check-json` / `check-xml` / `check-yaml` (from the `pre-commit-hooks` pip package) | `*.json` / `*.xml` / `*.yaml/yml` |
| `VALIDATE_BASH` | `shellcheck` (via `run-shellcheck`) | Shell scripts (by extension or shebang) |
| `VALIDATE_BASH` (shell libraries) | `shellcheck` (via `run-shellcheck-libraries` and `run-shellcheck`) | Extensionless text files whose first line is a `# shellcheck shell=...` directive |
| `VALIDATE_YAML` (style) | `yamllint` | `*.yaml/yml` |
| `VALIDATE_PYTHON` | `flake8` | `*.py` |
| `VALIDATE_MD` | `markdownlint` | `*.md` (except `CHANGELOG.md`) |
| `VALIDATE_ANSIBLE` | `ansible-lint` | Every commit (scans the project itself) |
| `VALIDATE_DOCKERFILE` + `VALIDATE_DOCKERFILE_HADOLINT` | `hadolint` | `Dockerfile*` |
| `VALIDATE_GITHUB_ACTIONS` | `actionlint` | `.github/workflows/*.yml/yaml` |
| `VALIDATE_GITHUB_ACTIONS` (composite actions) | `composite-action-lint` | `.github/actions/*.yml/yaml` |
| `VALIDATE_GITHUB_ACTIONS` (security) | `zizmor --offline` (via `run-zizmor`; adds `--config .github/linters/zizmor.yml` when that file exists) | `.github/workflows/*.yml/yaml`, `.github/actions/*/action.yml/yaml` |
| `VALIDATE_PYTHON_PYLINT` | `pylint` (via `run-pylint`) | `*.py` |
| `VALIDATE_CSS` | `stylelint` (via `run-stylelint`) | `*.css` (skips if no `package.json`) |
| `VALIDATE_ENV` | `dotenv-linter` | `.env` / `.env.*` |
| `VALIDATE_TYPESCRIPT_ES` | `eslint` (via `run-eslint`) | `*.ts/tsx/js/jsx` (skips if no eslint config) |
| `VALIDATE_XML` (full) | `xmllint` | `*.xml` |
| `VALIDATE_BATS` | `bats` (via `run-bats`, runs only the `test/` files the staged files affect) | Staged shell scripts and `src/.pre-commit-config.yaml`, when `test/` holds a `*.bats` file (see [Bats test selection](#bats-test-selection-run-bats)) |
| `VALIDATE_SQLFLUFF` | None | Handled by dedicated SQL check |
| `VALIDATE_CLOUDFORMATION` | None | Handled by dedicated CFN check |

Both shellcheck hooks follow every `source` they can resolve and lint the
sourced file as well, including files outside the repository such as
`/etc/profile`, so results can differ between machines. A script that sources
a system or third-party file it cannot fix should put
`# shellcheck source=/dev/null` on the line above that `source` to opt the file
out; `# shellcheck disable=SC1091` does not.

#### shellcheck memory and time caps

shellcheck can use unbounded memory on a pathological input (shellcheck 0.11
has been seen to reach several GB on one ~1 MB bats file), which on a shared
host ends with the OOM killer taking down an unrelated process. So both
shellcheck hooks, and actionlint's embedded shellcheck
(`-shellcheck=run-shellcheck`), run through `run-shellcheck`. It checks each
file in its own shellcheck process under `prlimit --as` (or `ulimit -v` in a
child `sh` when `prlimit` is not installed) and `timeout`:

| Variable | Default | Cap |
| --- | --- | --- |
| `SHELLCHECK_MEMORY_LIMIT_BYTES` | `6442450944` (6 GiB) | Address space per shellcheck process, in bytes |
| `SHELLCHECK_TIMEOUT_SECONDS` | `120` | Wall-clock time per shellcheck process; a process still running 10 s later is killed |

Setting either one to `0` disables that cap. A file that hits a cap fails the
hook with a message naming the file and the cap (for example
`run-shellcheck: big.bats: shellcheck exceeded the memory cap of 6442450944
bytes (SHELLCHECK_MEMORY_LIMIT_BYTES) and ran out of memory; the file was not
checked`), so it is never mistaken for a lint finding or a pass. Exit status
is `1` for lint findings and `2` when a file could not be checked. A
shellcheck that cannot be started at all (exit `126` or `127`, for example a
missing shared library) is reported as `shellcheck could not be started`. When
a memory cap is set, the message names it only as the thing to check if
`shellcheck --version` works, because a very small cap can also stop shellcheck
loading its libraries.

**Additional security checks** (not part of the Super-linter `VALIDATE_*` set, added independently; tool must be on PATH):

| Check | Tool | File trigger |
| --- | --- | --- |
| Dependency vulnerabilities | `trivy fs --scanners vuln` | `package-lock.json`, `packages.lock.json`, `go.sum`, `requirements*.txt`, `Gemfile.lock`, `poetry.lock`, `Pipfile.lock` |
| Compose volume mount mode typos (e.g. `:r` instead of `:ro`) | `check-compose-volumes` (bundled, no external tool) | `docker-compose*.yml/yaml`, `compose*.yml/yaml` |
| Backslash used as a path separator in MSBuild files | `check-msbuild-path-separator` (bundled, no external tool) | `*.props`, `*.targets`, `*.csproj`, `*.slnx` |
| BIND zone file syntax, and names that belong in a sub-zone | `check-zone-files`: `named-checkzone` (optional) plus the bundled `check-zone-names` linter (needs `python3`) | `*.db` whose first line that is not blank or a `;` comment is `$ORIGIN` or `$TTL` |

`check-zone-files` takes each zone's name from its `$ORIGIN`, or else from its
file name minus `.db`. `named-checkzone` (from `bind9-utils` on Debian, `bind`
on Arch) is optional and the install scripts do not install it: when it is not
on PATH the hook prints a notice, skips the syntax check and still runs
`check-zone-names`. That linter is vendored from
[credfeto-dns](https://github.com/credfeto/credfeto-dns) (`scripts/check-zone-names`
and `scripts/zone_files.py`; the commit is recorded in each file's header) and
checks the zone files staged in each directory together: forward-zone owners
are single labels, a parent-zone name for a sub-zone host is exactly one
CNAME to it, a CNAME name holds nothing else, and the `internal.` sink zone
holds only its SOA and NS records.

`trivy`'s secret scanner is deliberately not enabled, because it would duplicate the
verified-only `trufflehog` check above with noisier, unverified findings.

#### Bats test selection (`run-bats`)

This section is the authoritative description of which files trigger the bats
hook and which bats files `run-bats` then runs. The code lives in
`src/scripts/run-bats` (`_bats_file_qualifies`, `_bats_map_files`,
`_bats_map_direct`, `_bats_map_helper`, `_bats_naming_files`,
`_bats_map_naming_files`, `_bats_add_aliases`, `_bats_deletion_qualifies` and
the loop that calls them).

The bats hook has no file filter: pre-commit passes it every staged text file
and `run-bats` decides what to run. Running "the whole suite" below means
`bats --recursive test/`.

Because the bats hook is the slowest, the pre-commit hook runs it last. When
the pre-commit config in use (the project's own or the global one) has a hook
with `id: bats`, it first runs every other hook with `bats` added to `SKIP`
(keeping any hooks `SKIP` already names), and only if they all pass prints
`Running bats tests (second pass)...` and runs `pre-commit run bats`. A cheap
check such as a missing shebang, a wrong file mode or trailing whitespace
therefore fails the commit in seconds, before any bats test runs. The
`pre-commit` part of the [Pre-commit timings](#pre-commit-timings) trailer
still lists every hook once, with `bats` timed from the second pass. A config
without a bats hook runs in a single pass as before.

`run-bats` first exits 0 without running anything when `test/` (searched
recursively) holds no `*.bats` file, whatever its arguments. In a repository
without bats tests the hook therefore shows `Passed` rather than `Skipped`,
because it runs and exits at once without invoking `bats`.

A file **qualifies** when it is:

- named with a `.sh`, `.bash`, `.bats`, `.ksh` or `.dash` extension (so
  `test/test_helper.bash` qualifies, and so does a deleted file with one of
  these extensions);
- an existing file whose first line is a shebang naming `sh`, `bash`, `dash`,
  `ksh` or `busybox sh` in `/bin`, `/usr/bin` or `/usr/local/bin`, directly or
  through `env` or `env -S`;
- an existing file whose first line is a `# shellcheck shell=...` directive
  for `sh`, `bash`, `dash`, `ksh` or `busybox`; or
- `src/.pre-commit-config.yaml`.

Every other file (for example `README.md`) is ignored. A deleted file passed
by hand with no qualifying extension is ignored too, because there is no
first line left to read; staged deletions are handled separately, below.

`run-bats <file>...` maps each qualifying file to the bats files it affects
and runs only those. Paths are resolved relative to the repository root, so
an absolute path inside the repository maps like a relative one. Only a
path's directory is resolved, and only for an absolute path or one with an
empty, `.` or `..` component, so a symlink maps by its own path and basename,
not by its target's. Every qualifying file is mapped at once: one search finds
the naming files of all of them, and one finds the tests naming any of their
basenames. pre-commit passes only the path that changed, so every
symlink in the repository (tracked, or untracked and not ignored) that points
at a passed file is mapped as a changed file too: changing
`src/scripts/alpha-tool.sh` also runs the tests of a
`src/scripts/alias-tool.sh -> alpha-tool.sh`, since the symlink now behaves
differently. Such a symlink under `test/` therefore maps as a test helper
(below), and one that maps to no bats file runs the whole suite. A file
reached through a symlinked directory is not found, since git lists no path
below one:

- a `test/**/*.bats` file that exists runs itself;
- any other file under `test/`, such as a shared `*.bash` helper, is a **test
  helper** and runs every `.bats` file under `test/` that loads it with bats'
  `load`, directly or through other `test/**/*.bash` helpers that load it
  (searched recursively in the working tree, tracked or untracked, not
  ignored). A
  load line starts with `load` and names the helper, quoted or not, with or
  without a directory: a `.bash` helper matches by its basename with or
  without `.bash` (`load my_helper`, `load "my_helper"`,
  `load 'helpers/my_helper.bash'`), any other file only by its whole basename
  (`load tool.sh`). A longer name ending in the helper's, such as
  `load test_helper` for `test/helper.bash`, does not match. When no `.bats`
  file loads it, `run-bats` prints
  `run-bats: no .bats file loads <file>, running the whole suite` and runs
  the whole suite;
- any other file runs `test/<basename without its last extension>.bats` if
  that file exists, plus every `.bats` file under `test/` (searched
  recursively, in the working tree, so untracked tests count) whose text
  contains the file's basename (a test naming the repo-relative path contains
  the basename, so it matches too);
- such a file also runs, one level up, the tests of every **naming file**: a
  qualifying file anywhere in the repository (tracked or untracked, not
  ignored; symlinks are not read) other than itself whose text names its
  basename, such as a script that runs or sources it or
  `src/.pre-commit-config.yaml` naming it as a hook `entry:`. A naming file
  adds only its own test, `test/<basename without its last extension>.bats`,
  if that file exists (a `.bats` naming file under `test/` already contains
  the basename, so the rule above runs it), so
  changing `src/scripts/check-changelog` also runs `test/install.bats` and
  `test/precommit-timings.bats`, since `install` and
  `src/scripts/lib/precommit-timings.sh` name it. The tests that merely
  mention a naming file's basename are not added, and its own naming files are
  not followed: `src/hooks/pre-commit` and `install` name nearly every script,
  and most tests run the hook, so following them would run nearly the whole
  suite for any one-script change. A naming file that maps to nothing this
  way, such as `test/test_helper.bash`, `src/.pre-commit-config.yaml` or a
  script with no test of its own, adds nothing and never makes the whole
  suite run; CI's whole-suite run still covers what it reaches. The basename
  must stand alone, preceded by a line start, space, `/`, `=` or quote and
  followed by a line end, space, quote, `;` or `)`, so a line naming
  `lib/my-util.sh` does not make it a naming file of `util.sh`. A file that
  does not qualify, such as `README.md`, is never a naming file. A path built
  from variables (for example `. "$LIB_DIR/$name.sh"`) names no basename and
  is not found;
- the whole suite runs instead when any qualifying file passed to `run-bats`
  is one of:
  - a `.bats` file under `test/` that no longer exists (deleted or renamed);
  - a test helper under `test/` that no `.bats` file loads;
  - a `.bats` file outside `test/`;
  - `src/.pre-commit-config.yaml`;
  - a file outside the repository;
  - a file outside `test/` that maps to no bats file by its own
    `test/<basename without its last extension>.bats` or a test containing
    its basename (the "any other file" rule above);
  - a file whose naming files, or a test helper whose loading `.bats` files,
    cannot be searched for because `git grep` fails; `run-bats` leaves git's
    error visible and prints
    `run-bats: git grep failed (exit <status>), running the whole suite`.
    These searches run with `-c submodule.recurse=false`, since a user's
    `submodule.recurse=true` makes git refuse `--untracked`, and cover only
    the repository's own files.

A `.bats` file under `test/` that checks the repository as a whole, rather
than the scripts it names, can opt in to every narrowed run with a whole line
`# run-bats: always` (`test/mode-arg-convention.bats` does this, since it scans
every script under `src/scripts/`). `run-bats` adds such a file whenever it
runs a narrowed set of tests; it never makes a run start when no file
qualifies, and a whole-suite run includes it anyway.

pre-commit never passes a deleted file to a hook, so before mapping,
`run-bats <file>...` also reads the deletions of the change the passed files
come from (through `git_change_name_status` in
`src/scripts/lib/mode-arg.sh`, which runs `git diff --name-status
--no-renames`, so a rename counts as a deletion of its old name):

- on a `pre-commit run --from-ref A --to-ref B` run (which a `pre-push` hook
  runs too), pre-commit sets `PRE_COMMIT_FROM_REF` and `PRE_COMMIT_TO_REF`,
  and the change is the range from the merge base of `A` and `B` to `B`, the
  same range pre-commit took the files from; the index is not read;
- on any other run the change is the index against `HEAD`, and its deletions
  count only when every passed file is added or modified in the index, as on
  a commit. `pre-commit run --files` and `--all-files` pass files the index
  does not change, so a deletion left staged does not make them run the whole
  suite.

It then runs the whole suite instead, even when no passed file qualifies, if
any of those deletions:

- is under `test/`;
- has a qualifying extension or is `src/.pre-commit-config.yaml`; or
- had a qualifying first line before the change (in `HEAD`, or in the
  range's merge base), so a deleted extensionless script such as
  `src/scripts/run-bats` counts and a deleted `README.md` does not, or that
  content cannot be read (for example, a blob missing from a partial clone).

The whole suite also runs when the change cannot be read (for example, an
unreadable index). This check looks at the whole change, so when pre-commit
chunks the file list (see below) only one call makes the decision: the one
passed the change's designated file, the first file the change adds or
modifies that pre-commit passes to the hook (an existing regular file, not a
symlink, that is text by pre-commit's own test). Every other chunk is mapped
as usual, so a large rename commit runs the whole suite once rather than once
per chunk. On a `pre-commit run --files` run that passes only some of the
staged files, a deletion therefore counts only when the designated file is
among them.

When no passed file qualifies and no deletion triggers the whole suite,
`run-bats` exits 0 without running `bats`.

Other ways to run the whole suite:

- `RUN_BATS_FULL=1 run-bats <file>...` skips the mapping and runs the whole
  suite, provided at least one passed file qualifies (otherwise it still exits
  0 without running `bats`);
- `run-bats --all-files` runs the whole suite when any tracked file
  (`git ls-files`) qualifies, and otherwise exits 0;
- `run-bats` with no arguments runs the whole suite unconditionally.

`pre-commit run --all-files` passes every tracked text file rather than the
`--all-files` flag, so each file is mapped as above; every tracked `test/`
bats file still runs, because each maps to itself. pre-commit splits a very
long file list into chunks by argument length and calls `run-bats` once per
chunk, so each chunk is mapped on its own. A chunk holding no qualifying file
runs nothing, unless it holds the designated file of a change whose deletion
triggers the whole suite (see above), in which case that one chunk runs the
whole suite.

Whenever `run-bats` runs `bats`, it first prints one line saying how much of
the suite it selected, for example `run-bats: selected 3 of 42 bats files`.
The second number counts every `*.bats` file under `test/`, subdirectories
included (the files a whole-suite run runs), so a whole-suite run prints the
same number twice. Files added because they are marked `# run-bats: always`
count as selected. When nothing qualifies and `bats` does not run, no line is
printed.

Once the suite has finished, pass or fail, `run-bats` also prints a
`Slowest bats files` block after the `Slowest tests` block (see
[Slow tests and slow build parts](#slow-tests-and-slow-build-parts)): the
slowest files, slowest first, `SLOW_TEST_TOP` of them, each timed as the sum
of its own tests' times in the JUnit report. That sum is test time, not wall
time: with `--jobs` tests run in parallel, and a file's `setup_file` and
`teardown_file` are not included. The block is warning-only and never fails
the run; when the report is missing (for example, `bats` died before writing
it) it prints `Slowest bats files: no test results found` instead. Like the
`Slowest tests` block, both the selection line and this block are printed
again by the hook once pre-commit has passed, and a bats older than 1.5.0
prints the selection line but no block.

## Slow tests and slow build parts

`buildtest` and `run-bats` report where a commit's time goes. Every part of
this is warning-only: a slow test, a slow build part, a missing `python3` or
an unreadable report prints a `WARNING:` line, and the commit carries on.

- **Slowest tests (.NET).** `buildtest`'s test run writes a TRX file per test
  project into a temporary directory (`--report-xunit-trx`, xunit v3's own TRX
  report, so no extra package is needed). Once the tests finish, pass or fail,
  it prints a `Slowest tests` block listing the slowest tests, slowest first,
  then a `WARNING: slow test <name> <seconds>s` line for every test over the
  threshold.
- **Slowest tests (bats).** `run-bats` runs bats with `--timing`, so each TAP
  line shows how long its test took, and with a JUnit report in a temporary
  directory, from which it prints the same `Slowest tests` block (tests are
  named `<file>: <test>`), followed by a `Slowest bats files` block (see
  [Bats test selection](#bats-test-selection-run-bats)). pre-commit shows a
  passing hook's output only with `--verbose`, so the hook prints these blocks
  again once pre-commit has passed. A bats older than 1.5.0, which has no
  `--report-formatter`, runs as before without the blocks.
- **Slowest build parts.** `buildtest`'s build writes a detailed MSBuild file
  log to a temporary directory, with `PerformanceSummary`, `ShowTimestamp`
  and `-p:ReportAnalyzer=true`; the console output is unchanged. It then
  prints the slowest projects, targets, analyzers and source generators, and a
  `WARNING: slow build part: <project|target> <name> <seconds>s (<share>% of
  the build)` line for every project or target over either threshold. The
  share is of the build's elapsed time. A project's time is the time spent in
  its own targets, not the time it waits for the projects it references, and a
  target's time is summed over every project and parallel node, so its share
  can pass 100%. The solution's own targets, and the targets that only wait for
  other projects (`Build`, `ResolveProjectReferences` and any other target
  that runs the `MSBuild` or `CallTarget` task), are left out.
  Analyzer and generator times are summed over every project and listed, but
  not warned on.
- **Step timings.** `buildtest` ends every run, success or failure, with one
  line naming only the steps that ran, for example
  `buildtest timings: restore=12s format=31s cleanup=2s build=95s test=40s pack=20s total=230s`.
  `format` is `dotnet format`, `cleanup` is `cscleanup`, `test` includes the
  benchmark tests, `publish` appears when something was published, and `total`
  is the whole of `buildtest`, including the steps not listed.

The thresholds are read from the environment, so a repository or user can
tune them without editing the scripts. The names are the CI template's, so
local and CI runs behave alike:

| Variable | Default | Meaning |
| --- | --- | --- |
| `SLOW_TEST_THRESHOLD_SECONDS` | `2` | A test that takes longer gets a `WARNING: slow test` line |
| `SLOW_TEST_TOP` | `10` | How many of the slowest tests the `Slowest tests` block lists (`0` lists none, warnings still print), and how many bats files the `Slowest bats files` block lists |
| `SLOW_BUILD_SHARE_PERCENT` | `25` | A project or target taking a larger share of the build's elapsed time gets a `WARNING: slow build part` line. `CoreCompile` is exempt, because its time is summed over every project and parallel node; it is checked against the seconds threshold only |
| `SLOW_BUILD_THRESHOLD_SECONDS` | `30` | A project or target taking longer gets a `WARNING: slow build part` line |
| `SLOW_BUILD_SHARE_MIN_BUILD_SECONDS` | `60` | The share rule applies only to a build that took at least this long. Projects build in parallel, so in a fast build of a small solution every project is a large share of the elapsed time; the seconds threshold still applies to every build |

The build report lists the 5 slowest of each kind. A value that is not a
non-negative number is reported with a warning and the default is used.

---

## No AI attribution footers

The `commit-msg` hook runs `scripts/check-ai-attribution` on every commit
message before it adds anything to it, and refuses the commit, naming each
offending line, when a line is:

- a `Co-Authored-By:` trailer (any case) whose value names an AI assistant as
  a whole word: Claude, Anthropic, Copilot, ChatGPT, OpenAI, Codex, Gemini or
  Cursor (so an assistant's name or its `noreply` address);
- a "Generated with", "Generated by" or "Generated using" line for one of
  those tools, with or without a leading emoji or other symbols, a Markdown
  link around the tool name or a URL after it, for example
  `Generated with [Claude Code](https://claude.com/claude-code)`.

The message is never changed: remove the lines and commit again. Only the part
above a `git commit -v` scissors line is read, and comment lines are dropped
first, the way git drops them (including a custom `core.commentChar`). A human
`Co-Authored-By:` trailer, and an assistant named in ordinary prose, pass.
Commits made with `--no-verify` skip the hooks, so they are not checked.

---

## Pre-commit timings

Every commit that goes through the hooks records how long each pre-commit step
took, as one `Pre-commit-Timings` trailer at the end of the commit message, so
it is pushed with the commit and shows on GitHub. For example (one line in the
commit message):

```text
Pre-commit-Timings: total=312s check-identity=1s check-merge-commits=0s check-ignored-files=0s check-funfair-props=0s clean-package-lock-registry=0s pre-commit=14s(check-merge-conflict=0.05s,shellcheck=1.2s,run-bats=skipped) check-changelog=skipped check-benchmark-project-names=0s buildcheck=4s buildtest=290s(restore=40s,format=11s,cleanup=2s,build=120s,test=110s,publish=skipped,pack=skipped) npm-test=skipped tsqllint=skipped sqlfluff=skipped cfn-lint=skipped
```

The format is stable, so it can be parsed:

- Space-separated `name=value` pairs. `total` comes first and is the whole
  pre-commit hook. Every other step is listed every time, in the order the
  hook runs them.
- A value is a duration in seconds with an `s` suffix, or `skipped` when the
  step did not run. Scripted steps are timed in whole seconds; the pre-commit
  framework's hooks keep pre-commit's own precision, up to two decimal
  places with trailing zeros dropped (`0.3s`, `1.25s`, `0s`).
- A step with parts lists them in parentheses, comma-separated, in the same
  `name=value` form: `pre-commit` lists each hook id it ran, in run order (a
  hook id that runs more than once is listed once, with its times added), and
  `buildtest` lists its `restore`, `format` (`dotnet format`), `cleanup`
  (`cscleanup`), `build`, `test`, `publish` and `pack` phases.

The pre-commit hook writes the timings to
`$(git rev-parse --git-dir)/precommit-timings` when it passes, and the
`commit-msg` hook adds the trailer and deletes the file. Read the trailers
with:

```sh
git log --format='%h %(trailers:key=Pre-commit-Timings,valueonly)'
```

No trailer is added when:

- the hooks are skipped (`git commit --no-verify`);
- the pre-commit hook wrote no file, for example in `--all-files` mode;
- the file was left by an earlier commit that did not finish (it is deleted
  instead);
- the message is empty once comments are removed, so git still aborts the
  commit.

Amending a commit replaces its trailer rather than adding a second one. To
show passing hooks' output, the pre-commit framework now runs with `--verbose`
and its output is filtered back to the usual display, so a hook's
`Name....Passed` line appears when the hook finishes rather than its name
while it runs, and the output of a hook with `verbose: true` is shown only
when it fails.

---

## Baseline mode (`--all-files`)

Run the full check suite against the whole tracked tree, independent of
whatever is (or isn't) staged, with:

```sh
sh ~/.global-hooks/src/hooks/pre-commit --all-files
```

This is the supported way to get an "everything in the repo" signal, e.g. as
a pre-work baseline check before starting a task. Compared to the default
(no-argument) invocation:

| | Default (`pre-commit`) | `--all-files` |
| --- | --- | --- |
| File list checks run against | Staged files (`git diff --cached`) | Every tracked file (`git ls-files`) |
| Empty stage | Aborts (`nothing is staged`) | Runs normally |
| Branch guard (`main`/`master`) | Blocks | Skipped |
| Reference clone guard | Blocks | Skipped |
| Git identity/GPG check | Runs | Skipped |
| Merge-commit guard | Runs | Skipped |
| Ignored-file / `src/FunFair.props` / dotnet-tools.json / install-location / freshness guards | Runs | Runs (unchanged) |
| `pre-commit run` | Staged files only | `--all-files` |
| Changelog / .NET / NPM / SQL / CloudFormation category checks | Gated on staged files | Gated on tracked files |
| Step timings file for the `Pre-commit-Timings` trailer (see [Pre-commit timings](#pre-commit-timings)) | Written | Not written |

Auto-fixers (`sqlfluff fix`, the .NET formatter, `clean-package-lock-registry`,
and, in `--all-files` mode only, `check-changelog`'s `--lint --fix`) still
run and re-stage what they change, against the wider file list rather than
only what's staged: the point of `--all-files` is to detect *and fix* every
issue across the tracked tree with no commit in progress, not just to report
on it.

The protected/linter-config-file guards (blocking staged changes to
`.shellcheckrc`, `.ai-instructions`, `ai/global/`, `.github/linters/` and any
symlink into it, etc.) still key off whatever is staged, in both modes: they
guard commit *content*, not the tracked tree, so they are unaffected by
`--all-files`.

An unrecognised argument is rejected with a non-zero exit and an error
message; the default no-argument invocation is unaffected by this mode.

---

## What is always blocked

`pre-push` blocks a direct push to `main` or `master` in every repository.

Read-only reference clones are refreshed only by `git pull`, so a local commit
there would make the next pull diverge. `pre-commit` blocks every commit and
`pre-push` blocks every push in a repository whose top level is the reference
root or beneath it. The failure message names the rule and points to the
matching `~/work/personal/<repo>` checkout, where the change belongs. The
top level and the root are both resolved with `readlink -f` before they are
compared, so running from a subdirectory, through a symlinked checkout or
through a symlinked root does not get around the check. Pulls, fetches and
checkouts are unaffected.

| Variable | Default | Meaning |
| --- | --- | --- |
| `REFERENCE_REPO_ROOT` | `$HOME/work/reference` | Directory holding the read-only reference clones. The check is skipped when it does not exist |

---

## Installing optional tools

Use the provided dependency scripts (see [Dependencies](#dependencies) above).
They handle all system tools, install them idempotently, and are safe to re-run
after updates.

After installing any tool, re-run `./install` to see the updated status table.
Every hook is `language: system`, so hook tool versions are whatever is
installed on the system: update them through the dependency scripts or the
system package manager rather than `pre-commit autoupdate`.

---

## Scripts

| Script | Source |
| --- | --- |
| `scripts/buildtest` | Vendored from [credfeto/scripts: buildtest](https://github.com/credfeto/scripts/blob/main/development/buildtest), with a local formatter step (`scripts/lib/dotnet-format.sh`) between its restore and its build: `dotnet format --no-restore` on the staged `.cs` files, then `cscleanup` (`Credfeto.DotNet.Repo.Formatter`) on the staged `.cs`/`.csproj` files (every tracked one in `--all-files` mode), re-staging what they change; plus the local warning-only slowest tests and slowest build parts reports (`scripts/lib/slow-report.sh`) and its per-step timings line, also written to `$BUILDTEST_TIMINGS_FILE` when the pre-commit hook sets it, for the `buildtest` part of the [Pre-commit timings](#pre-commit-timings) trailer |
| `scripts/benchmark-test-affected` | Local addition, decides which benchmark test projects `buildtest`'s separate benchmark-only test step should run, from staged git changes alone (no `dotnet` required) |
| `scripts/check-benchmark-project-names` | Local addition, fails when a project containing BenchmarkDotNet benchmarks is not named `<Name>.Benchmark.Tests` or does not use that namespace (no `dotnet` required) |
| `scripts/latest-target-framework` | Local addition, prints a multi-targeted `.csproj`'s latest target framework moniker so `buildtest`'s benchmark test step can restrict itself to it (older frameworks are assumed to work); prints nothing for a single-targeted project (no `dotnet` required) |
| `scripts/buildcheck` | Vendored from [credfeto/scripts: buildcheck](https://github.com/credfeto/scripts/blob/main/development/buildcheck) |
| `scripts/check-ai-attribution` | Local addition, run by the `commit-msg` hook: fails, naming each line, when the commit message holds an AI assistant's `Co-Authored-By:` trailer or a "Generated with" line (see [No AI attribution footers](#no-ai-attribution-footers)) |
| `scripts/check-filenames` | Local addition, fails when a staged (or, with `--all-files`, tracked) file name holds a control character or a non-ASCII byte |
| `scripts/check-lowercase-extensions` | Local addition, fails when a staged (or, with `--all-files`, tracked) file's extension is not lower case and not in the script's `ALLOWED_EXTENSIONS`, or matches an `ALLOWED_EXTENSIONS` entry case-insensitively but is not spelt exactly as listed |
| `scripts/check-no-em-dashes` | Port of [check-no-em-dashes](https://github.com/funfair-tech/funfair-server-template/blob/main/.github/actions/check-no-em-dashes/action.yml) for the lines a commit adds (or, with `--all-files`, every tracked file) |
| `scripts/check-ignored-files` | Port of [check-no-ignored-files](https://github.com/funfair-tech/funfair-server-template/blob/main/.github/actions/check-no-ignored-files/action.yml) |
| `scripts/check-funfair-props` | Local addition, removes `src/FunFair.props` from repositories whose `origin` remote is not owned by `funfair-tech` |
| `scripts/check-reference-repo` | Local addition, fails when the repository is a read-only reference clone under `$REFERENCE_REPO_ROOT` (default `$HOME/work/reference`); run by both `pre-commit` and `pre-push` |
| `scripts/check-merge-commits` | Port of [check-no-merge-commits](https://github.com/funfair-tech/funfair-server-template/blob/main/.github/actions/check-no-merge-commits/action.yml) |
| `scripts/run-eslint` | Wrapper for eslint; skips silently if no `package.json` or eslint config |
| `scripts/run-stylelint` | Wrapper for stylelint; skips silently if no `package.json` |
| `scripts/run-shellcheck` | Wrapper for shellcheck that checks each file in its own shellcheck process under a memory and a time cap (see [shellcheck memory and time caps](#shellcheck-memory-and-time-caps)) |
| `scripts/run-shellcheck-libraries` | Wrapper for shellcheck that lints extensionless, shebang-less shell libraries whose first line is a `# shellcheck shell=...` directive, through `run-shellcheck` |
| `scripts/run-bats` | Wrapper for bats, runs the `test/` files the staged files affect, or the whole suite when they cannot be narrowed down (see [Bats test selection](#bats-test-selection-run-bats)), printing how many of the bats files it selected, then lists the slowest tests and the slowest bats files (see [Slow tests and slow build parts](#slow-tests-and-slow-build-parts)) |
| `scripts/verify-install` | Local addition, fails naming every `language: system` hook whose command is not an executable on `PATH` (with `src/scripts` searched first); `install` runs it last (see [Verify the install](#verify-the-install)) |
| `scripts/run-pylint` | Wrapper for pylint, runs it from a cached venv layered on the system pylint when the repo declares Python dependencies (`requirements.txt` or `pyproject.toml`) so the repo's own imports resolve, otherwise runs system pylint directly |
| `scripts/run-zizmor` | Wrapper for zizmor; always runs `--offline` so a GitHub token in the environment cannot switch on online audits, passes `--config .github/linters/zizmor.yml` when the repo has that file (zizmor does not look for its config there), and ends the options with `--` so a file name starting with `-` is never read as an option |
| `scripts/check-identity` | Local addition, fails when git has no `user.email`, `commit.gpgsign` is not `true`, `gpg` is missing, or `user.signingkey` is unset, not in the GPG keyring or not associated with `user.email`; the `pre-commit` hook runs it in commit mode only (not with `--all-files`) and treats a failure as blocked |
| `scripts/clean-package-lock-registry` | Local addition, auto-fixer that rewrites `https://npm.markridgwell.com/` to `https://registry.npmjs.org/` in the staged (or, with `--all-files`, tracked) `package-lock.json` files at any depth and re-stages them, then fails (exit 1) naming each lock file and host when any `http(s)` `resolved` URL still points at a registry other than `registry.npmjs.org` (for example a local mirror such as `http://npm.local:5554/`); non-`http(s)` values such as `git+ssh://` and `file:` are ignored. The fix is to delete `node_modules` and the lock file and run `npm install --registry=https://registry.npmjs.org/` (or `npm config delete registry` first). The `pre-commit` hook runs it on every run, before the linters |
| `scripts/check-changelog` | Local addition, lints the staged `CHANGELOG.md` files with `dotnet changelog --lint` (with `--all-files`, every tracked one with `--lint --fix`, re-staging what it fixes), and in a repository whose `origin` name contains `-template` also fails when `CHANGELOG.md` has any entries; the `pre-commit` hook runs it when a `CHANGELOG.md` changed and `dotnet` is installed |
| `scripts/check-compose-volumes` | Local addition, fails when a short-syntax compose volume entry (`SOURCE:TARGET:MODE`) has a mode Docker does not recognise, such as `:r` typed for `:ro`; run by the `check-compose-volumes` pre-commit framework hook on `docker-compose*.yml/yaml` and `compose*.yml/yaml` files (no external tool) |
| `scripts/check-msbuild-path-separator` | Local addition, fails when a backslash is used as a path separator outside XML comments in an MSBuild file, because it never resolves on Linux; run by the `check-msbuild-path-separator` pre-commit framework hook on `*.props`, `*.targets`, `*.csproj` and `*.slnx` files (no external tool; `.sln` is left out because its backslash paths are correct) |
| `scripts/check-zone-files` | Local addition, checks the staged BIND zone files (`*.db` whose first line that is not blank or a `;` comment is `$ORIGIN` or `$TTL`): each with `named-checkzone` when it is installed (skipped with a notice otherwise), then each directory's zone files together with `check-zone-names`; it also fails on an invalid zone name or two files defining the same zone; run by the `check-zone-files` pre-commit framework hook (needs `python3`) |
| `scripts/check-zone-names` | Vendored from credfeto/credfeto-dns `scripts/check-zone-names` (the commit is recorded in its header), fails when a zone holds a name that belongs in a sub-zone, a parent-zone name for a sub-zone host is anything but one CNAME to it, a CNAME name holds other records, or the `internal.` sink zone holds anything but its apex SOA and NS records; run only by `check-zone-files`, with `python3 -B --zones <dir>` |
| `scripts/zone_files.py` | Vendored from credfeto/credfeto-dns `scripts/zone_files.py` (the commit is recorded in its header), the zone file parser and command line plumbing `check-zone-names` imports; not run directly |
| `scripts/dacpac-only-solution` | Local addition, exits 0 when the given solution directory holds exactly one project (`.csproj`, `.fsproj` or `.vbproj`, ignoring `bin` and `obj`) and it is a `.csproj` using the `MSBuild.Sdk.SqlProj` SDK, otherwise 1; `buildtest` uses it to skip the test step for a solution that is only a DACPAC project, which has nothing testable (no `dotnet` required) |
| `scripts/lib/dotnet-tool.sh` | Local addition, finds and runs the dotnet tools the hook and `buildcheck`, `buildtest` and `check-changelog` use: from a local tool manifest found from the working directory (run as `dotnet <command>`), else a global install on `PATH` (run as `<command>`), else a global install in `$HOME/.dotnet/tools`, failing with a not installed error otherwise. The method found is exported as `DOTNET_TOOL_RUN_<COMMAND>` (the command upper-cased, other characters as `_`), so the scripts the hook runs reuse it without looking the tool up again |
| `scripts/lib/dotnet-format.sh` | Local addition, sourced by `buildtest`: runs `dotnet format` on the target `.cs` files (with `--no-restore` once `buildtest` has restored the solution), then `cscleanup` (`Credfeto.DotNet.Repo.Formatter`) on the target `.cs` and `.csproj` files, re-staging every file it targeted; the targets are the staged files, or every tracked one with `--all-files` |
| `scripts/lib/dotnet-sdk-check.sh` | Local addition, sourced by `buildtest` and `buildcheck`: fails early, listing the installed SDKs, when `global.json` pins a .NET SDK feature band that is not installed, and reports whether the resolved SDK is a pre-release build |
| `scripts/lib/mode-arg.sh` | Local addition, sourced by the `pre-commit` hook and by `buildtest`, `check-changelog`, `check-filenames`, `check-lowercase-extensions`, `check-no-em-dashes`, `clean-package-lock-registry` and `run-bats`: parses the shared `[--all-files]` argument and lists the target files, staged ones in commit mode or every tracked one with `--all-files` |
| `scripts/lib/precommit-timings.sh` | Local addition, sourced by the `pre-commit` and `commit-msg` hooks: times each step the `pre-commit` hook runs, writes the timings to the git directory on success, and the `commit-msg` hook adds them as the `Pre-commit-Timings` trailer (see [Pre-commit timings](#pre-commit-timings)) |
| `scripts/lib/slow-report.sh` | Local addition, sourced by `buildtest` and `run-bats`: the warning-only slowest tests and slowest build parts reports, which never fail the commit (see [Slow tests and slow build parts](#slow-tests-and-slow-build-parts)) |
| `scripts/lib/dash-file-args.sh` | Local addition, sourced by `run-eslint`, `run-pylint` and `run-stylelint`: prefixes `./` to each file argument starting with `-` in the wrapper's own arguments, so a file name starting with `-` is never read as the tool's option |
| `lib/common.sh` | Local addition, sourced by `install-deps-arch` and `install-deps-debian` and not run directly: the shared install helpers, covering the `die`, `success`, `info` and `warn` output helpers, architecture detection, GitHub release lookups and downloads (`github_latest_release_version`, `install_github_release`, the checksum-verified `install_shared_actionlint`), the shared `pipx` installs (`pipx_ensure`), the shared Node.js and npm global packages, `composite-action-lint`, and the local and shared `cscleanup` dotnet tool installs (see [Notes applicable to both scripts](#notes-applicable-to-both-scripts)) |

---

## Two-layer enforcement

| Layer | Mechanism | Blocks |
| --- | --- | --- |
| [GitHub API proxy](https://github.com/dnyw4l3n13/github-api-proxy) | HTTP 403 on git Data API / git-receive-pack / GraphQL git mutations | Programmatic commits via REST or GraphQL |
| These hooks (`core.hooksPath`) | exit 1 on pre-commit / pre-push | Local `git commit` and `git push` |
