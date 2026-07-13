#!/usr/bin/env bash
set -euo pipefail

SOURCE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
INSTALL_DIR="${INSTALL_DIR:-$HOME/.local/share/tuxedo-project-todo}"
BIN_DIR="${BIN_DIR:-$HOME/.local/bin}"
MARKER_NAME=".tuxedo-project-todo-install"
MARKER_VALUE="managed by tuxedo-project-todo"
MARKER_PATH="$INSTALL_DIR/$MARKER_NAME"

die() {
    printf 'tuxedo-project-todo: %s\n' "$1" >&2
    exit 1
}

path_exists() {
    [[ -e "$1" || -L "$1" ]]
}

install_is_owned() {
    [[ -d "$INSTALL_DIR" && ! -L "$INSTALL_DIR" ]] \
        && [[ -f "$MARKER_PATH" && ! -L "$MARKER_PATH" ]] \
        && [[ "$(<"$MARKER_PATH")" == "$MARKER_VALUE" ]]
}

link_is_owned() {
    [[ -L "$1" && "$(readlink "$1")" == "$INSTALL_DIR/todo" ]]
}

[[ "$INSTALL_DIR" == /* ]] || die 'INSTALL_DIR must be an absolute path'
[[ "$BIN_DIR" == /* ]] || die 'BIN_DIR must be an absolute path'

[[ -f "$SOURCE_DIR/bin/todo" ]] || die "source command is missing: $SOURCE_DIR/bin/todo"

if path_exists "$INSTALL_DIR"; then
    [[ -d "$INSTALL_DIR" && ! -L "$INSTALL_DIR" ]] \
        || die "install path exists but is not a real directory: $INSTALL_DIR"
    install_is_owned \
        || die "refusing to use foreign install directory: $INSTALL_DIR"

    if path_exists "$INSTALL_DIR/todo" \
        && [[ ! -f "$INSTALL_DIR/todo" || -L "$INSTALL_DIR/todo" ]]; then
        die "refusing to replace unexpected managed path: $INSTALL_DIR/todo"
    fi
fi

if path_exists "$BIN_DIR" && [[ ! -d "$BIN_DIR" ]]; then
    die "command path exists but is not a directory: $BIN_DIR"
fi

for name in todo chezmoi-todo; do
    link="$BIN_DIR/$name"
    if path_exists "$link" && ! link_is_owned "$link"; then
        die "refusing to replace existing command: $link"
    fi
done

marker_temp=""
command_temp=""
backup_dir=""
install_dir_created=false
bin_dir_created=false
marker_committed=false
command_committed=false
todo_link_created=false
chezmoi_link_created=false
cleanup() {
    local status=$?
    trap - EXIT
    set +e

    if [[ "$status" -ne 0 ]]; then
        if [[ "$todo_link_created" == true && -L "$BIN_DIR/todo" ]] \
            && [[ "$(readlink "$BIN_DIR/todo")" == "$INSTALL_DIR/todo" ]]; then
            rm -f "$BIN_DIR/todo"
        fi
        if [[ "$chezmoi_link_created" == true && -L "$BIN_DIR/chezmoi-todo" ]] \
            && [[ "$(readlink "$BIN_DIR/chezmoi-todo")" == "$INSTALL_DIR/todo" ]]; then
            rm -f "$BIN_DIR/chezmoi-todo"
        fi
        [[ "$command_committed" == false ]] || rm -f "$INSTALL_DIR/todo"
        [[ "$marker_committed" == false ]] || rm -f "$MARKER_PATH"
        if [[ -n "$backup_dir" && -d "$backup_dir" ]]; then
            [[ ! -f "$backup_dir/todo" ]] || mv "$backup_dir/todo" "$INSTALL_DIR/todo"
            [[ ! -f "$backup_dir/marker" ]] || mv "$backup_dir/marker" "$MARKER_PATH"
        fi
    fi

    [[ -z "$marker_temp" ]] || rm -f "$marker_temp"
    [[ -z "$command_temp" ]] || rm -f "$command_temp"
    if [[ -n "$backup_dir" && -d "$backup_dir" ]]; then
        rm -f "$backup_dir/todo" "$backup_dir/marker"
        rmdir "$backup_dir" 2>/dev/null || true
    fi
    if [[ "$status" -ne 0 ]]; then
        [[ "$install_dir_created" == false ]] || rmdir "$INSTALL_DIR" 2>/dev/null || true
        [[ "$bin_dir_created" == false ]] || rmdir "$BIN_DIR" 2>/dev/null || true
    fi
    exit "$status"
}
trap cleanup EXIT

if ! path_exists "$INSTALL_DIR"; then
    mkdir -p "$INSTALL_DIR"
    install_dir_created=true
fi
if ! path_exists "$BIN_DIR"; then
    mkdir -p "$BIN_DIR"
    bin_dir_created=true
fi

marker_temp="$(mktemp "$INSTALL_DIR/.marker.XXXXXX")"
command_temp="$(mktemp "$INSTALL_DIR/.todo.XXXXXX")"

printf '%s\n' "$MARKER_VALUE" >"$marker_temp"
chmod 0644 "$marker_temp"
install -m 0755 "$SOURCE_DIR/bin/todo" "$command_temp"
if [[ "$install_dir_created" == false ]]; then
    backup_dir="$(mktemp -d "$(dirname "$INSTALL_DIR")/.tuxedo-project-todo-backup.XXXXXX")"
    [[ ! -f "$INSTALL_DIR/todo" ]] || cp -p "$INSTALL_DIR/todo" "$backup_dir/todo"
    cp -p "$MARKER_PATH" "$backup_dir/marker"
fi
marker_committed=true
mv -f "$marker_temp" "$MARKER_PATH"
marker_temp=""
command_committed=true
mv -f "$command_temp" "$INSTALL_DIR/todo"
command_temp=""

if [[ ! -L "$BIN_DIR/todo" ]]; then
    todo_link_created=true
    ln -s "$INSTALL_DIR/todo" "$BIN_DIR/todo"
fi
if [[ ! -L "$BIN_DIR/chezmoi-todo" ]]; then
    chezmoi_link_created=true
    ln -s "$INSTALL_DIR/todo" "$BIN_DIR/chezmoi-todo"
fi
trap - EXIT
if [[ -n "$backup_dir" ]]; then
    rm -f "$backup_dir/todo" "$backup_dir/marker"
    rmdir "$backup_dir" 2>/dev/null || true
fi
printf 'Installed todo and chezmoi-todo in %s\n' "$BIN_DIR"
