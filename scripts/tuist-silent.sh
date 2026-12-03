#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"
DERIVED_DATA_PATH="${IDOCS_DERIVED_DATA_PATH:-$HOME/Library/Developer/Xcode/DerivedData/iDocs-codex}"
TUIST_TEST_SCHEME="${IDOCS_TUIST_TEST_SCHEME:-iDocs}"
TUIST_TEST_DESTINATION="${IDOCS_TUIST_TEST_DESTINATION:-platform=macOS,name=My Mac}"

search_file() {
  local pattern="$1"
  local file="$2"
  if command -v rg >/dev/null 2>&1; then
    rg -n "$pattern" "$file"
  else
    grep -n -E "$pattern" "$file"
  fi
}

tuist_safe() {
  local tmp
  tmp="$(mktemp)"

  if "$@" >"$tmp" 2>&1; then
    cat "$tmp"
    rm -f "$tmp"
    return 0
  fi

  if search_file "recent-paths.json" "$tmp" >/dev/null 2>&1; then
    rm -f "$HOME/.local/state/tuist/recent-paths.json"
    mkdir -p "$HOME/.local/state/tuist"
    touch "$HOME/.local/state/tuist/recent-paths.json"
    sleep 1

    if "$@" >"$tmp" 2>&1; then
      cat "$tmp"
      rm -f "$tmp"
      return 0
    fi
  fi

  cat "$tmp" >&2
  rm -f "$tmp"
  return 1
}

ensure_workspace() {
  if [[ "${IDOCS_TUIST_FORCE_GENERATE:-0}" != "1" ]] && ! workspace_needs_regenerate; then
    return 0
  fi

  if tuist_safe tuist generate --no-open >/dev/null; then
    return 0
  fi

  echo "Error: 'tuist generate --no-open' failed before building the workspace." >&2
  return 1
}

workspace_needs_regenerate() {
  local workspace_ref="iDocs.xcworkspace/contents.xcworkspacedata"
  if [[ ! -e "$workspace_ref" ]]; then
    return 0
  fi

  local candidate
  for candidate in Project.swift Tuist.swift Tuist/Package.swift Tuist/Package.resolved .tuist-version; do
    if [[ -e "$candidate" && "$candidate" -nt "$workspace_ref" ]]; then
      return 0
    fi
  done

  return 1
}

tuist_supports_inspect_mode() {
  tuist test --help 2>&1 | grep -q -- "--inspect-mode"
}

run_xcodebuild_silent() {
  local tmp
  tmp="$(mktemp)"

  if xcodebuild -derivedDataPath "$DERIVED_DATA_PATH" "$@" >"$tmp" 2>&1; then
    if ! search_file "^\\*\\* (BUILD|TEST) SUCCEEDED \\*\\*$|^✔ Test run with .* passed.*$" "$tmp" | sed -E 's/^[0-9]+://'; then
      tail -n 20 "$tmp"
    fi
    rm -f "$tmp"
    return 0
  fi

  echo "xcodebuild failed; showing failure details:" >&2
  # Search for common failure patterns and show surrounding context
  if grep -E "✘|error:|fail:|failed" "$tmp" >/dev/null 2>&1; then
     grep -B 2 -A 10 -E "✘|error:|fail:|failed" "$tmp" | head -n 100 >&2
  else
     tail -n 120 "$tmp" >&2
  fi
  
  rm -f "$tmp"
  return 1
}

usage() {
  cat <<'EOF'
Usage:
  ./scripts/tuist-silent.sh build [scheme]
  ./scripts/tuist-silent.sh run [scheme] [--] [args...]
  ./scripts/tuist-silent.sh test [test-target]
  ./scripts/tuist-silent.sh test-all

Defaults:
  scheme = idocs
  test target = full default suite (`iDocsTests` + `iDocsAdapterTests`)

Examples:
  ./scripts/tuist-silent.sh build
  ./scripts/tuist-silent.sh run idocs --help
  ./scripts/tuist-silent.sh test
  ./scripts/tuist-silent.sh test iDocsAdapterTests
  ./scripts/tuist-silent.sh test-all
EOF
}

latest_binary() {
  local name="$1"
  if [[ -f "$DERIVED_DATA_PATH/Build/Products/Debug/$name" ]]; then
    echo "$DERIVED_DATA_PATH/Build/Products/Debug/$name"
    return 0
  fi
  find "$HOME/Library/Developer/Xcode/DerivedData" -path "*/Build/Products/Debug/$name" -type f 2>/dev/null | head -n 1
}

resolve_target() {
  local input="$1"
  case "$input" in
    idocs|iDocs)
      echo "iDocs:idocs"
      ;;
    *)
      echo "$input:$input"
      ;;
  esac
}

build_quiet() {
  local target_scheme="$1"
  ensure_workspace
  if run_xcodebuild_silent \
    build \
    -workspace iDocs.xcworkspace \
    -scheme "$target_scheme" \
    -destination "platform=macOS,arch=arm64"; then
    return 0
  fi

  IDOCS_TUIST_FORCE_GENERATE=1 ensure_workspace
  run_xcodebuild_silent \
    build \
    -workspace iDocs.xcworkspace \
    -scheme "$target_scheme" \
    -destination "platform=macOS,arch=arm64"
}

run_tuist_test_silent() {
  local test_target="$1"
  local tmp
  local -a inspect_mode_args=()
  tmp="$(mktemp)"

  rm -rf /var/tmp/test-session-systemlogs-*.logarchive 2>/dev/null || true

  if tuist_supports_inspect_mode; then
    inspect_mode_args=(--inspect-mode local)
  fi

  if tuist_safe env \
    GITHUB_WORKSPACE="${GITHUB_WORKSPACE:-}" \
    IDOCS_PROJECT_ROOT="${IDOCS_PROJECT_ROOT:-}" \
    IDOCS_LOCAL_BINARY="${IDOCS_LOCAL_BINARY:-}" \
    IDOCS_RETRY_DELAY_NS="${IDOCS_RETRY_DELAY_NS:-0}" \
    tuist test "$TUIST_TEST_SCHEME" \
      ${inspect_mode_args[@]+"${inspect_mode_args[@]}"} \
      --no-upload \
      --no-selective-testing \
      --test-targets "$test_target" \
      -- \
      -destination "$TUIST_TEST_DESTINATION" \
      -parallel-testing-enabled NO >"$tmp" 2>&1; then
    if ! search_file "^\\*\\* TEST SUCCEEDED \\*\\*$|^✔ Test run with .* passed.*$|passed after .* seconds" "$tmp" | sed -E 's/^[0-9]+://'; then
      tail -n 20 "$tmp"
    fi
    rm -f "$tmp"
    return 0
  fi

  echo "tuist test failed for $test_target; showing failure details:" >&2
  if grep -E "✘|error:|fail:|failed" "$tmp" >/dev/null 2>&1; then
     grep -B 2 -A 10 -E "✘|error:|fail:|failed" "$tmp" | head -n 100 >&2
  else
     tail -n 120 "$tmp" >&2
  fi

  rm -f "$tmp"
  return 1
}

run_test_target() {
  local test_target="$1"

  case "$test_target" in
    iDocsTests)
      run_tuist_test_silent iDocsTests
      ;;
    iDocsAdapterTests)
      run_tuist_test_silent iDocsAdapterTests
      ;;
    *)
      echo "Error: unsupported test target '$test_target' (supported: iDocsTests, iDocsAdapterTests)" >&2
      exit 1
      ;;
  esac
}

cmd="${1:-}"
scheme="${2:-idocs}"

case "$cmd" in
  build)
    IFS=':' read -r target_scheme _ <<<"$(resolve_target "$scheme")"
    build_quiet "$target_scheme"
    ;;
  run)
    shift || true
    scheme="${1:-idocs}"
    shift || true
    if [[ "${1:-}" == "--" ]]; then
      shift
    fi
    IFS=':' read -r target_scheme binary_name <<<"$(resolve_target "$scheme")"
    build_quiet "$target_scheme" >/dev/null
    bin="$(latest_binary "$binary_name")"
    if [[ -z "$bin" ]]; then
      echo "Error: built binary not found for scheme '$scheme'" >&2
      exit 1
    fi
    "$bin" "$@"
    ;;
  test)
    if [[ -n "${2:-}" ]]; then
      run_test_target "$2"
    else
      run_test_target iDocsTests
      run_test_target iDocsAdapterTests
    fi
    ;;
  test-all)
    run_test_target iDocsTests
    run_test_target iDocsAdapterTests
    ;;
  -h|--help|help)
    usage
    ;;
  *)
    usage
    exit 1
    ;;
esac
