#!/usr/bin/env bash
#
# setup-mac-runner.sh — one-shot setup of a self-hosted GitHub Actions runner on
# THIS Mac for BAKERSLCB/Pulse CI. The `build-test` job in .github/workflows/ci.yml
# runs on `runs-on: [self-hosted, macOS]`; a macOS runner auto-applies the labels
# `self-hosted`, `macOS` and its arch, which is exactly what that requires.
#
# Prereqs on the Mac: Xcode (so `xcodebuild` works) and Homebrew (the workflow
# installs `xcodegen` via `brew`). Keep this Mac powered on with the runner service
# running — CI only fires while the runner is online.
#
# Usage:
#   1. Open https://github.com/BAKERSLCB/Pulse/settings/actions/runners/new and copy
#      the token shown after `--token` (a one-time value, valid ~1 hour).
#   2. ./scripts/setup-mac-runner.sh <TOKEN>
#
# Re-running is safe: it re-registers (--replace) and restarts the service.
#
set -euo pipefail

REPO_URL="https://github.com/BAKERSLCB/Pulse"
RUNNER_DIR="${HOME}/actions-runner-pulse"
TOKEN="${1:-}"

if [ -z "$TOKEN" ]; then
  echo "error: pass the registration token as the first argument." >&2
  echo "       grab it from ${REPO_URL}/settings/actions/runners/new" >&2
  exit 1
fi

# Soft prereq checks (warn, don't block).
command -v xcodebuild >/dev/null 2>&1 || echo "warning: xcodebuild not found — install Xcode or the job will fail." >&2
command -v brew       >/dev/null 2>&1 || echo "warning: brew not found — the workflow installs xcodegen via Homebrew." >&2

# Apple Silicon vs Intel.
case "$(uname -m)" in
  arm64)  ARCH=arm64 ;;
  x86_64) ARCH=x64 ;;
  *) echo "error: unsupported architecture $(uname -m)" >&2; exit 1 ;;
esac

# Resolve the latest actions/runner release (e.g. 2.330.0), stripped of the 'v'.
echo "Resolving latest actions/runner release..."
VERSION="$(curl -fsSL https://api.github.com/repos/actions/runner/releases/latest \
  | grep -oE '"tag_name": *"v[0-9.]+"' | grep -oE '[0-9]+(\.[0-9]+)+')"
[ -n "$VERSION" ] || { echo "error: could not resolve the latest runner version." >&2; exit 1; }
PKG="actions-runner-osx-${ARCH}-${VERSION}.tar.gz"

mkdir -p "$RUNNER_DIR"
cd "$RUNNER_DIR"

if [ ! -f "./config.sh" ]; then
  echo "Downloading runner ${VERSION} (${ARCH})..."
  curl -fsSL -o "$PKG" "https://github.com/actions/runner/releases/download/v${VERSION}/${PKG}"
  tar xzf "$PKG"
  rm -f "$PKG"
fi

# Register unattended. --replace lets you re-run this cleanly.
echo "Registering runner with ${REPO_URL}..."
./config.sh --unattended --url "$REPO_URL" --token "$TOKEN" --name "$(hostname -s)-pulse" --replace

# Run as a background service so it survives logout / reboot.
echo "Installing + starting the runner service..."
./svc.sh install 2>/dev/null || true
./svc.sh start
./svc.sh status || true

cat <<EOF

==> Runner installed and started.
    Verify it shows "Idle" (green) at: ${REPO_URL}/settings/actions/runners

Next:
  - The queued CI job on PR #62 should start within ~1 min and run ~25 min.
  - Security gate (this repo is public): Settings -> Actions -> General ->
    "Fork pull request workflows from outside collaborators" ->
    Require approval for all external contributors.
  - If a job fails instantly with 'brew: command not found' or
    'xcodegen: command not found', the service PATH is missing Homebrew. Fix:
        echo '/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin' > "${RUNNER_DIR}/.path"
        ( cd "${RUNNER_DIR}" && ./svc.sh stop && ./svc.sh start )
EOF
