# iDocs: Swift-Native Apple Documentation CLI

iDocs is a high-performance Swift CLI for resolving structured Apple API documentation evidence, querying Apple's documentation, rendering Markdown output, and listing technology catalogs.

The repository also contains project-scoped benchmark assets for external MCP services. Those assets exist only for comparison and validation; the shipped product runtime is CLI-only.

## Features

- **Resolve Docs**: Structured, agent-facing Apple API resolution through `framework`, `symbol`, `type`, and `member` intent fields.
- **Fetch Doc**: Get high-quality Markdown evidence for any canonical documentation path.
- **Search Docs**: Explore Apple's documentation catalog with natural-language, typo, or broad discovery queries.
- **Xcode Local Docs**: Access documentation already downloaded by Xcode (supports offline mode).
- **Browse Technologies**: Explore Apple's framework and technology catalog.
- **Intelligent Caching**: Layered memory and disk caching for maximum performance.
- **Deterministic Source Chain**: `resolve` verifies candidates through `fetch`; `fetch` and `search` use `cache/local(Xcode) -> apple -> sosumi` fallbacks.

## Installation

### Install with Homebrew

Requirements:
- macOS 13.0+
- Apple Silicon (`arm64`)

```bash
brew install rbbtsn0w/tap/idocs
idocs --help
```

The Homebrew formula is published to [RbBtSn0w/homebrew-tap](https://github.com/RbBtSn0w/homebrew-tap) from the `publish-homebrew` job after the GitHub Release assets and both registries are verified. The job mints a short-lived tap token from the shared release-bot GitHub App using `RELEASE_BOT_APP_ID` and `RELEASE_BOT_PRIVATE_KEY`. Development integrates directly into `main`; [scheduled publication and activation](docs/release/single-trunk.md) use one verified candidate and remain disabled until explicitly enabled.

### Install from npm

Requirements:
- macOS 13.0+
- Apple Silicon (`arm64`)
- Node.js 20+

Normal users only need:

```bash
npm install -g @rbbtsn0w/idocs --allow-scripts=@rbbtsn0w/idocs
idocs --help
```

With npm 12, the flag permits only iDocs to run its native-download `postinstall`;
other packages remain blocked. For npm 11 or earlier, omit the flag. The wrapper
downloads the matching CLI bundle from GitHub Releases during `postinstall`.
If install fails, treat it as a packaging problem and inspect the npm output.

### Build from source (development)

Prerequisites:
- macOS 13.0+
- Xcode 15.0+
- [Tuist](https://tuist.io) at the version in `.tuist-version`

Setup and build:
1. Clone the repository and select its pinned Tuist version:
   ```bash
   tuist_bin_dir="$(./scripts/install-tuist.sh)"
   export PATH="$tuist_bin_dir:$PATH"
   ```
2. Resolve dependencies:
   ```bash
   tuist install
   ```
3. Build through Tuist:
   ```bash
   tuist build
   ```
4. Generate project when you need Xcode:
   ```bash
   tuist generate --no-open
   ```

The binary will be located in the build directory.

### Local npm development

Link the locally built binary into the npm wrapper:

```bash
./scripts/tuist-silent.sh build iDocs
npm --prefix npm run link-local
npm --prefix npm link
idocs --help
```

Local tgz smoke test:

```bash
TMP_DIR="$(mktemp -d)"
npm --prefix "$TMP_DIR" init -y
TGZ_FILE="$(cd npm && npm pack --silent)"
npm --prefix "$TMP_DIR" i "$(pwd)/npm/$TGZ_FILE"
IDOCS_LOCAL_BINARY="${PWD}/.deriveddata/Build/Products/Debug/idocs" \
  npm --prefix "$TMP_DIR/node_modules/@rbbtsn0w/idocs" run link-local
"$TMP_DIR/node_modules/.bin/idocs" --help
```

If you intentionally want a wrapper-only install for local debugging, opt out of fail-fast explicitly:

```bash
IDOCS_NPM_STRICT_INSTALL=0 npm install -g @rbbtsn0w/idocs --allow-scripts=@rbbtsn0w/idocs
```

Unified E2E validation (link + pack paths):

```bash
./scripts/e2e-cli.sh offline
```

Live E2E validation (network-dependent, non-deterministic):

```bash
./scripts/e2e-cli.sh live
```

Release packaging for GitHub Releases:

```bash
./scripts/release-package.sh
```

### Silent CLI Workflow (No Xcode IDE)

Use the helper script to run build/test/run quietly from terminal:

```bash
./scripts/tuist-silent.sh build iDocs
./scripts/tuist-silent.sh run idocs --help
./scripts/tuist-silent.sh test
./scripts/tuist-silent.sh test iDocsAdapterTests
./scripts/tuist-silent.sh test-all
```

Notes:
- This workflow wraps `xcodebuild` directly and prints only summary lines on success.
- `./scripts/tuist-silent.sh test` runs the full default suite (`iDocsTests` + `iDocsAdapterTests`).
- If `iDocs.xcworkspace` is missing, it attempts `tuist generate --no-open` automatically.
- It does not require opening Xcode IDE.
- On failures, it prints recent logs for quick diagnostics.
- `./scripts/tuist-silent.sh test` and benchmark scripts should run serially unless you set a separate `IDOCS_DERIVED_DATA_PATH`, otherwise Xcode may lock `build.db`.

## Usage

### CLI
```bash
idocs --help
```

### Subcommands
```bash
idocs search "SwiftUI"
idocs resolve --framework SwiftUI --symbol NavigationSplitView --json
idocs resolve --framework AppKit --type NSWindow --member toolbarStyle --member-kind property --json
idocs fetch "/documentation/swiftui/view"
idocs list
```

Notes:
- `resolve` is the P0 AI-agent-facing entry point for structured Apple API evidence.
- `resolve` output includes `canonical_path`, `confidence`, `verified_by_fetch`, `evidence`, `candidates`, `resolve_diagnostics`, and `fetch_diagnostics`.
- `fetch` remains the canonical evidence authority for known documentation paths.
- `search` is for exploration and candidate discovery, not the primary structured correctness path.
- Search output includes source markers like `{source: apple}`.
- Empty search output includes structured diagnostics when fallback stages miss or fail.
- JSON search output includes `search_diagnostics` with stage `reason` and `hint` fields.
- Fetch output includes a source header like `[source: local|apple|sosumi|cache]`.
- From a source checkout, run the same commands with `./scripts/tuist-silent.sh run idocs`. An optional `--` after the scheme separates the CLI arguments, as in `./scripts/tuist-silent.sh run idocs -- resolve --framework SwiftUI --symbol NavigationSplitView --json`.
- Agent and benchmark workflows can override cache or usage-log locations with `IDOCS_CACHE_PATH` and `IDOCS_USAGE_LOG_PATH`.

## Testing

Default tests (offline, no external network):

```bash
tuist test iDocs --inspect-mode local --no-upload --no-selective-testing -- -destination 'platform=macOS,name=My Mac'
./scripts/tuist-silent.sh test
```

Scoped runs:

```bash
./scripts/tuist-silent.sh test iDocsTests
./scripts/tuist-silent.sh test iDocsAdapterTests
```

Integration tests (explicitly enabled):

```bash
IDOCS_INTEGRATION_TESTS=1 ./scripts/tuist-silent.sh test
```

Notes:
- Default tests do not access external networks
- Default tests cover both CLI and Adapter test targets
- Integration tests validate live endpoints and may fail if services are unavailable
- Tuist owns the project graph through `Project.swift`; `Tuist/Package.swift` is only the third-party SwiftPM dependency entry point for `.external(...)` dependencies.
- Tuist test commands should run headlessly with the shared `iDocs` scheme, local inspect mode, `--no-upload`, `--no-selective-testing`, and an explicit macOS destination.
- SDK repositories are the case that should expose a root `Package.swift` as their SwiftPM release contract.

## Quality Gates

```bash
./scripts/arch-gate.sh
./scripts/coverage-gate.sh 60
./scripts/e2e-cli.sh offline
./scripts/benchmark/check-local-cli-latency.sh
```

Notes:
- `arch-gate.sh` checks dependency direction, the async adapter boundary, and retrieval capabilities against the code.
- `coverage-gate.sh` runs `xcodebuild` with coverage and evaluates average line coverage for `iDocsKit`, `iDocsAdapter`, and `iDocsApp`.
- `check-local-cli-latency.sh` runs a local binary directly, records usage JSONL in an isolated cache/log location, and fails if the current p50/p95 thresholds regress.
- `check-local-cli-latency.sh` honors `IDOCS_LATENCY_SAMPLES`, `IDOCS_LATENCY_COMMAND_TIMEOUT_SECONDS`, `IDOCS_LATENCY_KEEP_ARTIFACTS`, `IDOCS_LATENCY_CACHE_DIR`, and `IDOCS_LATENCY_USAGE_LOG` for local diagnostics.

## Design References

- [Documentation retrieval and evidence](docs/rfcs/documentation-retrieval.md)
- [Apple DocC ingestion and search](docs/rfcs/apple-docc-ingestion.md)
- [Documentation benchmark evidence](docs/rfcs/benchmark-evidence.md)

## License
MIT

## Community

- Code of Conduct: [CODE_OF_CONDUCT.md](./CODE_OF_CONDUCT.md)
- Contributing Guide: [CONTRIBUTING.md](./CONTRIBUTING.md)
- Security Policy: [SECURITY.md](./SECURITY.md)
