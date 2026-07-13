#!/usr/bin/env bash
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TODO="$ROOT/bin/todo"
TEMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/tuxedo-project-todo.XXXXXX")"
TEMP_DIR="$(cd "$TEMP_DIR" && pwd -P)"
FAKE_BIN="$TEMP_DIR/fake-bin"
PROJECT="$TEMP_DIR/project"
CALLS="$TEMP_DIR/calls"
OVERLAP="$TEMP_DIR/overlap"
INTERACTIVE="$TEMP_DIR/interactive"
PASSED=0
FAILED=0

cleanup() { rm -rf "$TEMP_DIR"; }
trap cleanup EXIT
pass() { printf 'ok - %s\n' "$1"; PASSED=$((PASSED + 1)); }
fail() { printf 'not ok - %s\n' "$1"; FAILED=$((FAILED + 1)); }

mkdir -p "$FAKE_BIN" "$PROJECT"
cat >"$FAKE_BIN/tuxedo" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '%s|%s|%s|%s\n' "$TODO_DIR" "$TODO_FILE" "$DONE_FILE" "$*" >>"$TUXEDO_TEST_CALLS"
[[ "${1:-}" != fail ]] || exit 23
if [[ "$#" -eq 0 ]]; then
    owner_pid=""
    if [[ -r "$TODO_DIR/.agent-write-lock/pid" ]]; then
        IFS= read -r owner_pid <"$TODO_DIR/.agent-write-lock/pid" || true
    fi
    if [[ "$owner_pid" =~ ^[0-9]+$ ]] && kill -0 "$owner_pid" 2>/dev/null; then
        printf 'locked\n' >"$TUXEDO_TEST_INTERACTIVE"
        exit 0
    fi
    printf 'unlocked\n' >"$TUXEDO_TEST_INTERACTIVE"
    exit 42
fi
if [[ "${1:-}" == add ]]; then
    critical="$TODO_DIR/.test-critical"
    if ! mkdir "$critical" 2>/dev/null; then
        printf 'overlap\n' >>"$TUXEDO_TEST_OVERLAP"
        exit 41
    fi
    sleep 0.05
    printf '%s\n' "${2:-missing}" >>"$TODO_FILE"
    rmdir "$critical"
fi
EOF
chmod +x "$FAKE_BIN/tuxedo"
cd "$PROJECT"

run_todo() {
    HOME="$TEMP_DIR/home" PATH="$FAKE_BIN:/usr/bin:/bin" \
        TUXEDO_TEST_CALLS="$CALLS" TUXEDO_TEST_OVERLAP="$OVERLAP" \
        TUXEDO_TEST_INTERACTIVE="$INTERACTIVE" \
        "$TODO" "$@"
}

if TODO_DIR=/wrong TODO_FILE=/wrong/todo.txt DONE_FILE=/wrong/done.txt \
    run_todo ls --json \
    && [[ "$(tail -n 1 "$CALLS")" == "$PROJECT|$PROJECT/todo.txt|$PROJECT/done.txt|ls --json" ]] \
    && [[ -f todo.txt && -f done.txt ]]; then
    pass "wrapper pins Tuxedo to cwd ledgers"
else
    fail "wrapper pins Tuxedo to cwd ledgers"
fi

rm -f "$INTERACTIVE"
if run_todo >/dev/null \
    && [[ "$(<"$INTERACTIVE")" == locked ]] \
    && [[ ! -d .agent-write-lock ]]; then
    pass "interactive Tuxedo runs inside the serialized lock"
else
    fail "interactive Tuxedo runs inside the serialized lock"
fi

for index in 1 2 3 4 5 6; do
    run_todo add "task-$index" &
done
wait
if [[ "$(grep -c '^task-' todo.txt)" == 6 && ! -e "$OVERLAP" ]]; then
    pass "parallel mutations are serialized"
else
    fail "parallel mutations are serialized"
fi

status=0
run_todo fail >/dev/null 2>&1 || status=$?
if [[ "$status" == 23 && ! -d .agent-write-lock ]]; then
    pass "failures propagate and release the lock"
else
    fail "failures propagate and release the lock"
fi

mkdir .agent-write-lock
printf '999999999\n' >.agent-write-lock/pid
if run_todo ls >/dev/null && [[ ! -d .agent-write-lock ]]; then
    pass "stale agent locks are recovered"
else
    fail "stale agent locks are recovered"
fi

mkdir .agent-write-lock
if TODO_LOCK_ATTEMPTS=20 TODO_LOCK_INIT_GRACE_ATTEMPTS=2 TODO_LOCK_SLEEP_SECS=0.001 \
    run_todo ls >/dev/null && [[ ! -d .agent-write-lock ]]; then
    pass "stale locks with a missing pid are recovered after the initialization grace"
else
    fail "stale locks with a missing pid are recovered after the initialization grace"
fi

mkdir .agent-write-lock
printf 'not-a-pid\n' >.agent-write-lock/pid
if TODO_LOCK_ATTEMPTS=20 TODO_LOCK_INIT_GRACE_ATTEMPTS=2 TODO_LOCK_SLEEP_SECS=0.001 \
    run_todo ls >/dev/null && [[ ! -d .agent-write-lock ]]; then
    pass "stale locks with an invalid pid are recovered after the initialization grace"
else
    fail "stale locks with an invalid pid are recovered after the initialization grace"
fi

sleep 5 &
initializer_pid=$!
mkdir .agent-write-lock
mkdir ".agent-write-lock/.initializing.$initializer_pid"
lock_status=0
TODO_LOCK_ATTEMPTS=2 TODO_LOCK_INIT_GRACE_ATTEMPTS=1 TODO_LOCK_SLEEP_SECS=0.001 \
    run_todo ls >/dev/null 2>&1 || lock_status=$?
if [[ "$lock_status" -ne 0 ]] \
    && [[ -d ".agent-write-lock/.initializing.$initializer_pid" ]] \
    && kill -0 "$initializer_pid" 2>/dev/null; then
    pass "a live initialization marker is never stolen"
else
    fail "a live initialization marker is never stolen"
fi
kill "$initializer_pid" 2>/dev/null || true
wait "$initializer_pid" 2>/dev/null || true
rmdir ".agent-write-lock/.initializing.$initializer_pid"
rmdir .agent-write-lock

TEST_HOME="$TEMP_DIR/install-home"
TEST_INSTALL="$TEST_HOME/share/tuxedo-project-todo"
TEST_BIN="$TEST_HOME/bin"
run_install() {
    HOME="$1" INSTALL_DIR="$2" BIN_DIR="$3" "$ROOT/install.sh"
}

run_uninstall() {
    HOME="$1" INSTALL_DIR="$2" BIN_DIR="$3" "$ROOT/uninstall.sh"
}

if run_install "$TEST_HOME" "$TEST_INSTALL" "$TEST_BIN" >/dev/null \
    && [[ "$(readlink "$TEST_BIN/todo")" == "$TEST_INSTALL/todo" ]] \
    && [[ "$(readlink "$TEST_BIN/chezmoi-todo")" == "$TEST_INSTALL/todo" ]]; then
    pass "installer creates both command entrypoints"
else
    fail "installer creates both command entrypoints"
fi

printf 'keep\n' >"$TEST_INSTALL/local-note"
if run_install "$TEST_HOME" "$TEST_INSTALL" "$TEST_BIN" >/dev/null \
    && [[ "$(cat "$TEST_INSTALL/local-note")" == keep ]] \
    && [[ -x "$TEST_INSTALL/todo" ]]; then
    pass "owned reinstall is idempotent and preserves extra files"
else
    fail "owned reinstall is idempotent and preserves extra files"
fi

rm "$TEST_BIN/chezmoi-todo"
ln -s "$TEST_HOME/foreign-command" "$TEST_BIN/chezmoi-todo"
if run_uninstall "$TEST_HOME" "$TEST_INSTALL" "$TEST_BIN" >/dev/null \
    && [[ ! -e "$TEST_BIN/todo" ]] \
    && [[ -L "$TEST_BIN/chezmoi-todo" ]] \
    && [[ "$(readlink "$TEST_BIN/chezmoi-todo")" == "$TEST_HOME/foreign-command" ]] \
    && [[ -f "$TEST_INSTALL/local-note" ]] \
    && [[ ! -e "$TEST_INSTALL/todo" ]] \
    && [[ ! -e "$TEST_INSTALL/.tuxedo-project-todo-install" ]]; then
    pass "uninstaller removes owned paths and preserves replacements and extra files"
else
    fail "uninstaller removes owned paths and preserves replacements and extra files"
fi

CLEAN_HOME="$TEMP_DIR/clean-home"
CLEAN_INSTALL="$CLEAN_HOME/share/tuxedo-project-todo"
CLEAN_BIN="$CLEAN_HOME/bin"
if run_install "$CLEAN_HOME" "$CLEAN_INSTALL" "$CLEAN_BIN" >/dev/null \
    && run_uninstall "$CLEAN_HOME" "$CLEAN_INSTALL" "$CLEAN_BIN" >/dev/null \
    && run_uninstall "$CLEAN_HOME" "$CLEAN_INSTALL" "$CLEAN_BIN" >/dev/null \
    && [[ ! -e "$CLEAN_INSTALL" && ! -e "$CLEAN_BIN/todo" && ! -e "$CLEAN_BIN/chezmoi-todo" ]] \
    && [[ -f "$PROJECT/todo.txt" && -f "$PROJECT/done.txt" ]]; then
    pass "clean uninstall is idempotent and preserves project ledgers"
else
    fail "clean uninstall is idempotent and preserves project ledgers"
fi

COLLISION_HOME="$TEMP_DIR/collision-home"
COLLISION_INSTALL="$COLLISION_HOME/share/tuxedo-project-todo"
COLLISION_BIN="$COLLISION_HOME/bin"
mkdir -p "$COLLISION_BIN"
printf 'foreign command\n' >"$COLLISION_BIN/todo"
status=0
run_install "$COLLISION_HOME" "$COLLISION_INSTALL" "$COLLISION_BIN" >/dev/null 2>&1 || status=$?
if [[ "$status" -ne 0 ]] \
    && [[ "$(cat "$COLLISION_BIN/todo")" == "foreign command" ]] \
    && [[ ! -e "$COLLISION_INSTALL" && ! -e "$COLLISION_BIN/chezmoi-todo" ]]; then
    pass "installer refuses command collisions before changing state"
else
    fail "installer refuses command collisions before changing state"
fi

FOREIGN_HOME="$TEMP_DIR/foreign-home"
FOREIGN_INSTALL="$FOREIGN_HOME/share/tuxedo-project-todo"
FOREIGN_BIN="$FOREIGN_HOME/bin"
mkdir -p "$FOREIGN_INSTALL" "$FOREIGN_BIN"
printf 'keep\n' >"$FOREIGN_INSTALL/unowned"
ln -s "$FOREIGN_INSTALL/todo" "$FOREIGN_BIN/todo"
status=0
run_install "$FOREIGN_HOME" "$FOREIGN_INSTALL" "$FOREIGN_BIN" >/dev/null 2>&1 || status=$?
if [[ "$status" -ne 0 ]] \
    && [[ -f "$FOREIGN_INSTALL/unowned" && ! -e "$FOREIGN_INSTALL/todo" ]] \
    && [[ -L "$FOREIGN_BIN/todo" ]]; then
    pass "installer refuses a foreign install directory"
else
    fail "installer refuses a foreign install directory"
fi

status=0
run_uninstall "$FOREIGN_HOME" "$FOREIGN_INSTALL" "$FOREIGN_BIN" >/dev/null 2>&1 || status=$?
if [[ "$status" -ne 0 ]] \
    && [[ -f "$FOREIGN_INSTALL/unowned" ]] \
    && [[ -L "$FOREIGN_BIN/todo" ]]; then
    pass "uninstaller refuses a foreign install directory without partial removal"
else
    fail "uninstaller refuses a foreign install directory without partial removal"
fi

FAIL_HOME="$TEMP_DIR/failure-home"
FAIL_INSTALL="$FAIL_HOME/share/tuxedo-project-todo"
FAIL_COMMANDS="$FAIL_HOME/bin"
FAIL_TOOLS="$TEMP_DIR/failure-tools"
mkdir -p "$FAIL_TOOLS"
cat >"$FAIL_TOOLS/install" <<'EOF'
#!/usr/bin/env bash
exit 71
EOF
chmod +x "$FAIL_TOOLS/install"
status=0
HOME="$FAIL_HOME" INSTALL_DIR="$FAIL_INSTALL" BIN_DIR="$FAIL_COMMANDS" \
    PATH="$FAIL_TOOLS:/usr/bin:/bin" "$ROOT/install.sh" >/dev/null 2>&1 || status=$?
if [[ "$status" == 71 ]] \
    && [[ ! -e "$FAIL_INSTALL" && ! -e "$FAIL_COMMANDS" ]] \
    && run_install "$FAIL_HOME" "$FAIL_INSTALL" "$FAIL_COMMANDS" >/dev/null \
    && run_uninstall "$FAIL_HOME" "$FAIL_INSTALL" "$FAIL_COMMANDS" >/dev/null; then
    pass "a pre-commit install failure cleans up and is immediately retryable"
else
    fail "a pre-commit install failure cleans up and is immediately retryable"
fi

LINK_FAIL_HOME="$TEMP_DIR/link-fail-home"
LINK_FAIL_INSTALL="$LINK_FAIL_HOME/share/tuxedo-project-todo"
LINK_FAIL_BIN="$LINK_FAIL_HOME/bin"
LINK_FAIL_TOOLS="$TEMP_DIR/link-fail-tools"
mkdir -p "$LINK_FAIL_TOOLS"
cat >"$LINK_FAIL_TOOLS/ln" <<'EOF'
#!/usr/bin/env bash
if [[ "${3:-}" == */chezmoi-todo ]]; then
    exit 72
fi
exec /bin/ln "$@"
EOF
chmod +x "$LINK_FAIL_TOOLS/ln"
status=0
HOME="$LINK_FAIL_HOME" INSTALL_DIR="$LINK_FAIL_INSTALL" BIN_DIR="$LINK_FAIL_BIN" \
    PATH="$LINK_FAIL_TOOLS:/usr/bin:/bin" "$ROOT/install.sh" >/dev/null 2>&1 || status=$?
if [[ "$status" == 72 ]] \
    && [[ ! -e "$LINK_FAIL_INSTALL" && ! -e "$LINK_FAIL_BIN" ]] \
    && run_install "$LINK_FAIL_HOME" "$LINK_FAIL_INSTALL" "$LINK_FAIL_BIN" >/dev/null \
    && [[ -L "$LINK_FAIL_BIN/todo" && -L "$LINK_FAIL_BIN/chezmoi-todo" ]]; then
    pass "a second-link failure rolls back both entrypoints and remains retryable"
else
    fail "a second-link failure rolls back both entrypoints and remains retryable"
fi

RELATIVE_CWD="$TEMP_DIR/relative-cwd"
RELATIVE_HOME="$TEMP_DIR/relative-home"
RELATIVE_INSTALL="$RELATIVE_HOME/share/tuxedo-project-todo"
RELATIVE_BIN="$RELATIVE_HOME/bin"
mkdir -p "$RELATIVE_CWD"

status=0
relative_install_output="$(cd "$RELATIVE_CWD" && HOME="$RELATIVE_HOME" INSTALL_DIR=relative-install BIN_DIR="$RELATIVE_BIN" "$ROOT/install.sh" 2>&1)" || status=$?
relative_install_status="$status"
status=0
relative_bin_output="$(cd "$RELATIVE_CWD" && HOME="$RELATIVE_HOME" INSTALL_DIR="$RELATIVE_INSTALL" BIN_DIR=relative-bin "$ROOT/install.sh" 2>&1)" || status=$?
relative_bin_status="$status"

run_install "$RELATIVE_HOME" "$RELATIVE_INSTALL" "$RELATIVE_BIN" >/dev/null
status=0
relative_uninstall_output="$(cd "$RELATIVE_CWD" && HOME="$RELATIVE_HOME" INSTALL_DIR=relative-install BIN_DIR="$RELATIVE_BIN" "$ROOT/uninstall.sh" 2>&1)" || status=$?
relative_uninstall_status="$status"
status=0
relative_uninstall_bin_output="$(cd "$RELATIVE_CWD" && HOME="$RELATIVE_HOME" INSTALL_DIR="$RELATIVE_INSTALL" BIN_DIR=relative-bin "$ROOT/uninstall.sh" 2>&1)" || status=$?
relative_uninstall_bin_status="$status"

if [[ "$relative_install_status" -ne 0 && "$relative_bin_status" -ne 0 ]] \
    && [[ "$relative_uninstall_status" -ne 0 && "$relative_uninstall_bin_status" -ne 0 ]] \
    && [[ "$relative_install_output" == *"INSTALL_DIR must be an absolute path"* ]] \
    && [[ "$relative_bin_output" == *"BIN_DIR must be an absolute path"* ]] \
    && [[ "$relative_uninstall_output" == *"INSTALL_DIR must be an absolute path"* ]] \
    && [[ "$relative_uninstall_bin_output" == *"BIN_DIR must be an absolute path"* ]] \
    && [[ ! -e "$RELATIVE_CWD/relative-install" && ! -e "$RELATIVE_CWD/relative-bin" ]] \
    && [[ -L "$RELATIVE_BIN/todo" && -L "$RELATIVE_BIN/chezmoi-todo" ]] \
    && [[ -f "$RELATIVE_INSTALL/.tuxedo-project-todo-install" ]]; then
    pass "install and uninstall reject each relative override before mutation"
else
    fail "install and uninstall reject each relative override before mutation"
fi
run_uninstall "$RELATIVE_HOME" "$RELATIVE_INSTALL" "$RELATIVE_BIN" >/dev/null

printf 'Results: %s passed, %s failed\n' "$PASSED" "$FAILED"
exit "$FAILED"
