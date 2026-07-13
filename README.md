# Tuxedo Project Todo

A small concurrency-safe wrapper that makes the current directory own its
`todo.txt` and `done.txt` files while delegating the task format and interface
to [Tuxedo](https://github.com/edouardpoitras/tuxedo).

```bash
todo
todo ls --json
todo add "(B) Build the next slice +project @agent"
todo do 1
```

With no arguments, `todo` opens Tuxedo's interactive interface. Arguments are
passed to its CLI with `TODO_DIR`, `TODO_FILE`, and `DONE_FILE` pinned to the
caller's working directory. Interactive and command invocations are serialized
through a project-local `.agent-write-lock`. Locks whose owner process is gone,
including locks interrupted before writing a valid PID, are recovered after a
short initialization grace period.

## Install

Requirements: Bash and `tuxedo` on `PATH`. The wrapper is tested against
Tuxedo 2026.6.3.

```bash
./install.sh
```

This installs the same implementation as both `todo` and `chezmoi-todo`, so
it works directly and through chezmoi's external command dispatch:

```bash
chezmoi todo ls --json
```

Override `INSTALL_DIR` or `BIN_DIR` with absolute paths as needed; relative
overrides are rejected before changing the filesystem. Remove only files owned
by the project with `./uninstall.sh`. Project `todo.txt` and `done.txt` ledgers
are always preserved.

The installer refuses an existing install directory unless it contains this
project's ownership marker, and it never overwrites unrelated commands in the
bin directory. Reinstalling an owned copy is idempotent. The uninstaller only
removes links that still point at the managed command; unexpected files inside
the install directory and commands replaced after installation are preserved.

## Test

```bash
bash tests/test.sh
```

Tests use a fake Tuxedo executable and an isolated project. They cover cwd
pinning, initialization, concurrent serialization, failure propagation,
stale-lock recovery, collision refusal, idempotent reinstall, and
ownership-safe removal. Lifecycle coverage includes interrupted installation,
malformed lock recovery, live initialization protection, and relative-path
rejection.
