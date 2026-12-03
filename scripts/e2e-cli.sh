#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

MODE="${1:-offline}"
if [[ "$MODE" != "offline" && "$MODE" != "live" ]]; then
  echo "Usage: $0 [offline|live]" >&2
  exit 1
fi

DERIVED_DATA_PATH="${IDOCS_DERIVED_DATA_PATH:-$HOME/Library/Developer/Xcode/DerivedData/iDocs-codex}"
IDOCS_LOCAL_BINARY_DEFAULT="$DERIVED_DATA_PATH/Build/Products/Debug/idocs"
PACKAGE_VERSION="$(node -p "JSON.parse(require('fs').readFileSync('npm/package.json','utf8')).version")"
TMP_DIRS=()

cleanup() {
  for d in "${TMP_DIRS[@]:-}"; do
    rm -rf "$d" 2>/dev/null || true
  done
}
trap cleanup EXIT

new_tmp_dir() {
  local d
  d="$(mktemp -d)"
  TMP_DIRS+=("$d")
  echo "$d"
}

assert_contains() {
  local haystack="$1"
  local needle="$2"
  local context="$3"
  if [[ "$haystack" != *"$needle"* ]]; then
    echo "[FAIL] $context: expected output to contain '$needle'" >&2
    echo "------ output ------" >&2
    echo "$haystack" >&2
    echo "--------------------" >&2
    exit 1
  fi
}

assert_equals() {
  local actual="$1"
  local expected="$2"
  local context="$3"
  if [[ "$actual" != "$expected" ]]; then
    echo "[FAIL] $context: expected '$expected', got '$actual'" >&2
    exit 1
  fi
}

assert_help_contract() {
  local output="$1"
  local context="$2"
  assert_contains "$output" "USAGE:" "$context"
  assert_contains "$output" "idocs" "$context"
  assert_contains "$output" "<subcommand>" "$context"
  assert_contains "$output" "-v, --version" "$context"
}

assert_search_observability_or_no_result() {
  local output="$1"
  local context="$2"
  if [[ "$output" == *"source:"* ]]; then
    return 0
  fi
  if [[ "$output" == *"No matching documentation found."* ]]; then
    return 0
  fi
  echo "[FAIL] $context: expected output to contain either 'source:' or 'No matching documentation found.'" >&2
  echo "------ output ------" >&2
  echo "$output" >&2
  echo "--------------------" >&2
  exit 1
}

assert_exit_zero() {
  local code="$1"
  local context="$2"
  if [[ "$code" -ne 0 ]]; then
    echo "[FAIL] $context: expected exit 0, got $code" >&2
    exit 1
  fi
}

assert_exit_nonzero() {
  local code="$1"
  local context="$2"
  if [[ "$code" -eq 0 ]]; then
    echo "[FAIL] $context: expected non-zero exit, got 0" >&2
    exit 1
  fi
}

RUN_CODE=""
RUN_OUTPUT=""
RUN_STDOUT=""
RUN_STDERR=""

run_cmd_capture() {
  local stdout_file stderr_file
  stdout_file="$(mktemp)"
  stderr_file="$(mktemp)"
  set +e
  "$@" >"$stdout_file" 2>"$stderr_file"
  RUN_CODE=$?
  set -e
  RUN_STDOUT="$(cat "$stdout_file")"
  RUN_STDERR="$(cat "$stderr_file")"
  RUN_OUTPUT="$(cat "$stdout_file" "$stderr_file")"
  rm -f "$stdout_file" "$stderr_file"
}

echo "[E2E] Mode: $MODE"
echo "[E2E] Build local CLI binary"
./scripts/tuist-silent.sh build iDocs >/dev/null

if [[ ! -x "$IDOCS_LOCAL_BINARY_DEFAULT" ]]; then
  echo "[FAIL] local binary not found: $IDOCS_LOCAL_BINARY_DEFAULT" >&2
  exit 1
fi

echo "[E2E] Source checkout: forward subcommand and options"
run_cmd_capture "$IDOCS_LOCAL_BINARY_DEFAULT" resolve --help
assert_exit_zero "$RUN_CODE" "native resolve --help"
assert_contains "$RUN_STDOUT" "USAGE: idocs resolve" "native resolve help"
native_resolve_help="$RUN_STDOUT"
run_cmd_capture ./scripts/tuist-silent.sh run idocs resolve --help
assert_exit_zero "$RUN_CODE" "source checkout resolve --help without separator"
assert_equals "$RUN_STDOUT" "$native_resolve_help" "source checkout resolve help without separator"
run_cmd_capture ./scripts/tuist-silent.sh run idocs -- resolve --help
assert_exit_zero "$RUN_CODE" "source checkout resolve --help with separator"
assert_equals "$RUN_STDOUT" "$native_resolve_help" "source checkout resolve help with separator"

echo "[E2E] Path A: npm link flow"
TMP_PREFIX="$(new_tmp_dir)/npm-prefix"
mkdir -p "$TMP_PREFIX"
export npm_config_prefix="$TMP_PREFIX"
export PATH="$TMP_PREFIX/bin:$PATH"

npm --prefix npm run link-local >/dev/null
(cd npm && npm link >/dev/null)

if ! command -v idocs >/dev/null 2>&1; then
  echo "[FAIL] idocs not found on PATH after npm link" >&2
  exit 1
fi

run_cmd_capture idocs --help
assert_exit_zero "$RUN_CODE" "idocs --help (link flow)"
assert_help_contract "$RUN_OUTPUT" "idocs --help (link flow)"
run_cmd_capture idocs --version
assert_exit_zero "$RUN_CODE" "idocs --version (link flow)"
assert_equals "$RUN_OUTPUT" "$PACKAGE_VERSION" "idocs --version (link flow)"

echo "[E2E] Path A0: failed fetch-binary preserves existing linked binary"
run_cmd_capture env -u IDOCS_LOCAL_BINARY bash -c "cd \"$ROOT_DIR\" && IDOCS_RELEASE_BASE_URL='https://127.0.0.1:9/v{version}' npm --prefix npm run fetch-binary"
assert_exit_nonzero "$RUN_CODE" "npm run fetch-binary should fail when release asset is unavailable"

if [[ ! -x "$ROOT_DIR/npm/dist/idocs" ]]; then
  echo "[FAIL] linked binary should remain after failed fetch-binary" >&2
  exit 1
fi

run_cmd_capture idocs --help
assert_exit_zero "$RUN_CODE" "idocs --help after failed fetch-binary"
assert_help_contract "$RUN_OUTPUT" "idocs --help after failed fetch-binary"
run_cmd_capture idocs --version
assert_exit_zero "$RUN_CODE" "idocs --version after failed fetch-binary"
assert_equals "$RUN_OUTPUT" "$PACKAGE_VERSION" "idocs --version after failed fetch-binary"

if [[ "$MODE" == "live" ]]; then
  run_cmd_capture idocs search "Combine Publisher"
  assert_exit_zero "$RUN_CODE" "idocs search (link flow)"
  assert_search_observability_or_no_result "$RUN_OUTPUT" "idocs search contract (link flow)"

  run_cmd_capture idocs fetch "/documentation/swiftui/view"
  assert_exit_zero "$RUN_CODE" "idocs fetch (link flow)"
  assert_contains "$RUN_OUTPUT" "[source:" "idocs fetch source observability (link flow)"
  assert_contains "$RUN_OUTPUT" "# View" "idocs fetch markdown content (link flow)"

  run_cmd_capture idocs list --category Frameworks
  assert_exit_zero "$RUN_CODE" "idocs list (link flow)"
  assert_contains "$RUN_OUTPUT" "/documentation/" "idocs list structured path output (link flow)"

  # Regression check for Issue #53: DocC list items and tables rendered without dropped content
  run_cmd_capture idocs fetch "/documentation/xcode-release-notes/xcode-27-release-notes"
  assert_exit_zero "$RUN_CODE" "idocs fetch release notes (link flow)"
  assert_contains "$RUN_OUTPUT" "- " "idocs fetch release notes renders bullet items (link flow)"
  assert_contains "$RUN_OUTPUT" "Localization" "idocs fetch release notes section heading (link flow)"

  run_cmd_capture idocs fetch "/documentation/xcode-release-notes/xcode-27-release-notes" --json
  assert_exit_zero "$RUN_CODE" "idocs fetch release notes --json (link flow)"
  if [[ "$RUN_OUTPUT" == *"content_blocks_not_array"* ]]; then
    echo "[FAIL] idocs fetch release notes contains content_blocks_not_array diagnostics" >&2
    exit 1
  fi

  # Regression check for Issue #54: guide article search recall, bounded count, deduplication, no stderr cancellation log
  run_cmd_capture idocs search "localizing your app using agents" --json
  assert_exit_zero "$RUN_CODE" "idocs search agents --json (link flow)"
  assert_contains "$RUN_OUTPUT" "localizing-your-app-using-agents" "idocs search recalls agent localization guide (link flow)"
  if [[ "$RUN_STDERR" == *"Attempt 1 failed with error: cancelled"* ]]; then
    echo "[FAIL] idocs search stderr contains cancelled log spam" >&2
    exit 1
  fi
  tech_count="$(echo "$RUN_STDOUT" | jq '[.results[]? | select(.id == "/documentation/technologies")] | length')"
  if [[ "$tech_count" -gt 1 ]]; then
    echo "[FAIL] idocs search has $tech_count duplicate /documentation/technologies entries" >&2
    exit 1
  fi
  results_count="$(echo "$RUN_STDOUT" | jq '.results | length')"
  if [[ "$results_count" -gt 50 ]]; then
    echo "[FAIL] idocs search results count $results_count exceeds bound 50" >&2
    exit 1
  fi

  # Regression check for Issue #54: String Catalog guide recall
  run_cmd_capture idocs search "String Catalog" --json
  assert_exit_zero "$RUN_CODE" "idocs search String Catalog --json (link flow)"
  assert_contains "$RUN_OUTPUT" "catalog" "idocs search String Catalog recalls catalog documentation (link flow)"
fi

echo "[E2E] Path B: npm pack + local install flow"
PACK_JSON="$(new_tmp_dir)/npm-pack.json"
(cd npm && npm pack --ignore-scripts --json) > "$PACK_JSON"
TGZ_FILE="$(node --input-type=module -e 'import {readFileSync} from "node:fs";import {parseNpmPack} from "./.github/release-train/npm-pack.mjs";process.stdout.write(parseNpmPack(readFileSync(process.argv[1],"utf8"),"@rbbtsn0w/idocs").filename)' "$PACK_JSON")"
if [[ -z "$TGZ_FILE" || ! -f "npm/$TGZ_FILE" ]]; then
  echo "[FAIL] npm pack did not produce expected tgz file" >&2
  exit 1
fi

echo "[E2E] Path B0: npm install fails fast when release asset cannot be downloaded"
initialize_npm_consumer() {
  node --input-type=module - "$1" "$ROOT_DIR/npm/$TGZ_FILE" <<'NODE'
import {writeFileSync} from 'node:fs';
import {join} from 'node:path';
const [directory, archive] = process.argv.slice(2);
writeFileSync(join(directory, 'package.json'), JSON.stringify({private: true, allowScripts: {[`file:${archive}`]: true}}));
NODE
}
TMP_FAIL_ROOT="$(new_tmp_dir)"
TMP_FAIL_APP_DIR="$TMP_FAIL_ROOT/app"
mkdir -p "$TMP_FAIL_APP_DIR"
initialize_npm_consumer "$TMP_FAIL_APP_DIR"

# This negative-path install must not inherit the CI job's IDOCS_LOCAL_BINARY,
# otherwise npm postinstall will skip the download and the assertion becomes invalid.
run_cmd_capture env -u IDOCS_LOCAL_BINARY bash -c "cd \"$TMP_FAIL_APP_DIR\" && IDOCS_RELEASE_BASE_URL='https://127.0.0.1:9/v{version}' npm i \"$ROOT_DIR/npm/$TGZ_FILE\""
assert_exit_nonzero "$RUN_CODE" "npm install should fail fast when release asset is unavailable"
assert_contains "$RUN_OUTPUT" "Binary download failed. npm/dist/idocs was not refreshed from the release asset." "npm install fail-fast message"

echo "[E2E] Path B1: wrapper-only install prints end-user recovery guidance"
TMP_WRAPPER_ROOT="$(new_tmp_dir)"
TMP_WRAPPER_APP_DIR="$TMP_WRAPPER_ROOT/app"
mkdir -p "$TMP_WRAPPER_APP_DIR"
initialize_npm_consumer "$TMP_WRAPPER_APP_DIR"
run_cmd_capture env -u IDOCS_LOCAL_BINARY bash -c "cd \"$TMP_WRAPPER_APP_DIR\" && IDOCS_NPM_STRICT_INSTALL=0 IDOCS_RELEASE_BASE_URL='https://127.0.0.1:9/v{version}' npm i \"$ROOT_DIR/npm/$TGZ_FILE\""
assert_exit_zero "$RUN_CODE" "wrapper-only npm install should succeed when strict install is disabled"

WRAPPER_BIN="$TMP_WRAPPER_APP_DIR/node_modules/.bin/idocs"
if [[ ! -x "$WRAPPER_BIN" ]]; then
  echo "[FAIL] wrapper-only idocs shim missing: $WRAPPER_BIN" >&2
  exit 1
fi

run_cmd_capture "$WRAPPER_BIN" --help
assert_exit_nonzero "$RUN_CODE" "wrapper-only idocs --help should fail without downloaded binary"
assert_contains "$RUN_OUTPUT" "Reinstall @rbbtsn0w/idocs so postinstall can download the matching release asset." "wrapper-only user recovery guidance"
assert_contains "$RUN_OUTPUT" "--allow-scripts=@rbbtsn0w/idocs" "npm 12 package-scoped script guidance"
assert_contains "$RUN_OUTPUT" "For local repository development only, run npm --prefix npm run link-local." "wrapper-only development guidance"

TMP_INSTALL_ROOT="$(new_tmp_dir)"
TMP_APP_DIR="$TMP_INSTALL_ROOT/app"
mkdir -p "$TMP_APP_DIR"
initialize_npm_consumer "$TMP_APP_DIR"
(cd "$TMP_APP_DIR" && IDOCS_LOCAL_BINARY="$IDOCS_LOCAL_BINARY_DEFAULT" npm i "$ROOT_DIR/npm/$TGZ_FILE" >/dev/null)

IDOCS_LOCAL_BINARY="$IDOCS_LOCAL_BINARY_DEFAULT" \
  npm --prefix "$TMP_APP_DIR/node_modules/@rbbtsn0w/idocs" run link-local >/dev/null

BIN="$TMP_APP_DIR/node_modules/.bin/idocs"
if [[ ! -x "$BIN" ]]; then
  echo "[FAIL] installed idocs binary shim missing: $BIN" >&2
  exit 1
fi

run_cmd_capture "$BIN" --help
assert_exit_zero "$RUN_CODE" "idocs --help (pack flow)"
assert_help_contract "$RUN_OUTPUT" "idocs --help (pack flow)"
run_cmd_capture "$BIN" --version
assert_exit_zero "$RUN_CODE" "idocs --version (pack flow)"
assert_equals "$RUN_OUTPUT" "$PACKAGE_VERSION" "idocs --version (pack flow)"

if [[ "$MODE" == "live" ]]; then
  run_cmd_capture "$BIN" search "SwiftUI"
  assert_exit_zero "$RUN_CODE" "idocs search (pack flow)"
  assert_search_observability_or_no_result "$RUN_OUTPUT" "idocs search contract (pack flow)"

  run_cmd_capture "$BIN" search "localizing your app using agents" --json
  assert_exit_zero "$RUN_CODE" "idocs search agents (pack flow)"
  assert_contains "$RUN_OUTPUT" "localizing-your-app-using-agents" "idocs search recalls agent localization guide (pack flow)"

  run_cmd_capture "$BIN" fetch "/documentation/xcode-release-notes/xcode-27-release-notes"
  assert_exit_zero "$RUN_CODE" "idocs fetch release notes (pack flow)"
  assert_contains "$RUN_OUTPUT" "- " "idocs fetch release notes renders bullet items (pack flow)"
fi

echo "[PASS] E2E CLI checks completed (mode: $MODE)."
