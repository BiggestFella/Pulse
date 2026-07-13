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

# Pinned runner release + published SHA-256 checksums (BAK-233: no more
# unverified "latest"). To bump: pick the new version at
# https://github.com/actions/runner/releases, copy the osx-x64/osx-arm64
# SHA-256 values from its release notes, and update the three lines below.
VERSION="2.335.1"
SHA256_ARM64="e1a9bc7a3661e06fa0b129d15c2064fe65dc81a431001d8958a9db1409b73769"
SHA256_X64="b2fe57b2ae5b0bc1605f9fc0723c07eedf06167321d3478ce0440f15e5b0a010"

# Apple Silicon vs Intel.
case "$(uname -m)" in
  arm64)  ARCH=arm64; SHA256="$SHA256_ARM64" ;;
  x86_64) ARCH=x64;   SHA256="$SHA256_X64" ;;
  *) echo "error: unsupported architecture $(uname -m)" >&2; exit 1 ;;
esac

PKG="actions-runner-osx-${ARCH}-${VERSION}.tar.gz"

mkdir -p "$RUNNER_DIR"
cd "$RUNNER_DIR"

if [ ! -f "./config.sh" ]; then
  echo "Downloading runner ${VERSION} (${ARCH})..."
  curl -fsSL -o "$PKG" "https://github.com/actions/runner/releases/download/v${VERSION}/${PKG}"
  echo "${SHA256}  ${PKG}" | shasum -a 256 -c - \
    || { echo "error: SHA-256 mismatch for ${PKG} — refusing to install." >&2; rm -f "$PKG"; exit 1; }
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
