# Self-hosted CI runner (macOS)

Pulse's CI (`.github/workflows/ci.yml`) builds and runs the test suite on an
iOS Simulator, which requires macOS + Xcode. Instead of GitHub-hosted
`macos-*` runners we run the job on a **self-hosted runner on a trusted Mac**.

## ⚠️ This is only safe on a private repo

Self-hosted runners execute whatever a workflow tells them to. On a **public**
repo, anyone can open a pull request from a fork and have that PR's code run
**on your Mac** (credential theft, persistence, etc.). GitHub
[explicitly advises against](https://docs.github.com/en/actions/hosting-your-own-runners/managing-self-hosted-runners/about-self-hosted-runners#self-hosted-runner-security)
self-hosted runners on public repos.

**Keep `BAKERSLCB/Pulse` private** while a self-hosted runner is attached. On a
private repo only collaborators can trigger workflows, which removes the
fork-PR attack surface. If the repo ever needs to go public, detach the
self-hosted runner and switch `runs-on` back to a GitHub-hosted `macos-*`
image first (GitHub-hosted macOS minutes are free for public repos anyway).

## One-time machine setup

On the Mac that will run CI:

1. **Xcode** (full app, not just Command Line Tools) installed in
   `/Applications/Xcode.app`, and selected:
   ```bash
   sudo xcode-select -s /Applications/Xcode.app
   sudo xcodebuild -license accept
   ```
2. **An iPhone simulator runtime** installed (Xcode → Settings → Components, or
   it ships with Xcode). The build step auto-picks the first available iPhone.
3. **Homebrew** (the workflow installs XcodeGen via `brew` if it's missing):
   <https://brew.sh>.
4. If you use the **Intel (`osx-x64`)** runner package on an Apple Silicon Mac,
   install Rosetta: `softwareupdate --install-rosetta --agree-to-license`.
   Prefer the **`osx-arm64`** package on Apple Silicon (see below).

## Register the runner

Get a fresh registration token from
**Repo → Settings → Actions → Runners → New self-hosted runner** (tokens expire
about an hour after the page is generated). Then, in Terminal:

```bash
mkdir actions-runner && cd actions-runner

# Pick the package that matches your CPU:
#   Apple Silicon (M1/M2/M3/M4):  osx-arm64
#   Intel:                        osx-x64
curl -o actions-runner-osx-arm64-2.335.1.tar.gz -L \
  https://github.com/actions/runner/releases/download/v2.335.1/actions-runner-osx-arm64-2.335.1.tar.gz
tar xzf ./actions-runner-osx-arm64-2.335.1.tar.gz

# Use the token from the Settings → Runners page (not a stale one).
./config.sh --url https://github.com/BAKERSLCB/Pulse --token <FRESH_TOKEN>
```

Accept the default labels — they include `self-hosted` and `macOS`, which is
exactly what `runs-on: [self-hosted, macOS]` in `ci.yml` targets. (`--unattended`
skips the interactive prompts and just uses these defaults.)

### Running runners for more than one repo on the same Mac

Self-hosted runners are registered **per repository**, so a Mac that already
runs a runner for another repo is *not* automatically Pulse's runner. Register
Pulse's runner in its **own folder** so the two don't clobber each other:

```bash
mkdir actions-runner-pulse && cd actions-runner-pulse
# ...download + extract as above, then:
./config.sh --url https://github.com/BAKERSLCB/Pulse --token <FRESH_TOKEN> \
  --unattended --name pulse-mac
```

To avoid per-repo setup entirely, put the repos under a GitHub organization and
register the Mac once as an **org-level** runner instead.

## Run it as a service (recommended)

`./run.sh` only runs while that Terminal window is open. Install it as a
launchd service instead so it survives logout/reboot:

```bash
./svc.sh install
./svc.sh start
./svc.sh status
```

## Verify

The runner should show as **Idle** under Settings → Actions → Runners. The next
push or PR will run on it; if CI shows as *queued/pending*, the runner is just
offline or busy — bring it online and the job picks up automatically.

## Maintenance

```bash
./svc.sh stop          # stop the service
./svc.sh uninstall     # remove the launchd service
./config.sh remove --token <FRESH_TOKEN>   # deregister from the repo
```

To update the runner, stop the service and re-download the newer package (or
let it auto-update, which is on by default).
