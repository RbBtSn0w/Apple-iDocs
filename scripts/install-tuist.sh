#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

VERSION="${1:-$(< .tuist-version)}"
INSTALL_ROOT="${IDOCS_TUIST_ROOT:-$ROOT_DIR/.tools/tuist}"
VERSION_DIR="$INSTALL_ROOT/$VERSION"
BIN_DIR="$INSTALL_ROOT/bin"
ARCHIVE_PATH="$INSTALL_ROOT/tuist-$VERSION.zip"

mkdir -p "$VERSION_DIR" "$BIN_DIR"

verify_version() {
  local output status
  output="$("$VERSION_DIR/tuist" version)" || {
    status=$?
    if [[ -n "$output" ]]; then
      printf '%s\n' "$output" >&2
    fi
    printf 'Error: Tuist %s version check failed (exit %s)\n' "$VERSION" "$status" >&2
    return "$status"
  }
  if [[ "$(printf '%s' "$output" | tr -d '[:space:]')" == "$VERSION" ]]; then
    return 0
  fi
  printf 'Error: expected Tuist %s, got %s\n' "$VERSION" "$output" >&2
  return 1
}

if [[ ! -x "$VERSION_DIR/tuist" ]] || ! verify_version; then
  curl -fsSL "https://github.com/tuist/tuist/releases/download/${VERSION}/tuist.zip" -o "$ARCHIVE_PATH"
  rm -rf "${VERSION_DIR:?}"/*
  unzip -q "$ARCHIVE_PATH" -d "$VERSION_DIR"
  chmod +x "$VERSION_DIR/tuist"
  verify_version
fi

ln -sf "../$VERSION/tuist" "$BIN_DIR/tuist"
echo "$BIN_DIR"
