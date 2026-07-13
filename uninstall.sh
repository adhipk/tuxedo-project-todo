#!/usr/bin/env bash
set -euo pipefail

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

[[ "$INSTALL_DIR" == /* ]] || die 'INSTALL_DIR must be an absolute path'
[[ "$BIN_DIR" == /* ]] || die 'BIN_DIR must be an absolute path'

if path_exists "$INSTALL_DIR" && ! install_is_owned; then
    die "refusing to remove foreign install directory: $INSTALL_DIR"
fi

for name in todo chezmoi-todo; do
    link="$BIN_DIR/$name"
    if [[ -L "$link" && "$(readlink "$link")" == "$INSTALL_DIR/todo" ]]; then
        rm "$link"
    fi
done

if install_is_owned; then
    if [[ -f "$INSTALL_DIR/todo" || -L "$INSTALL_DIR/todo" ]]; then
        rm -f "$INSTALL_DIR/todo"
    fi
    rm -f "$MARKER_PATH"

    if ! rmdir "$INSTALL_DIR" 2>/dev/null; then
        printf 'Preserved non-project files in %s\n' "$INSTALL_DIR"
    fi
fi

printf 'Removed tuxedo-project-todo managed files\n'
