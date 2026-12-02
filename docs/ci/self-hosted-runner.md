# Pulse macOS runners

## Simulator tests

Pull requests and pushes to `main` run the iOS build, unit tests and UI tests on GitHub’s standard `macos-26` runner. The workflow selects Xcode 26.5, boots an available iPhone matching its simulator SDK, and uses `Secrets.example.xcconfig` with the mock repositories. Database migration checks run on Ubuntu. [CI workflow](../../.github/workflows/ci.yml)

For a queued test, open the `build-test` job in GitHub Actions. Its requested runner label should be `macos-26`. The workflow pins Xcode through `DEVELOPER_DIR`. When updating the pin, check that the image includes both the Xcode release and its iOS simulator runtime. [GitHub macOS image inventory](https://github.com/actions/runner-images/blob/main/images/macos/macos-26-arm64-Readme.md)

## Physical iPhone installs

For public Pulse, open the generated project in Xcode on a paired Mac, select the phone as the destination, and run the Pulse scheme.

Maintainers using a private device repository can set `PULSE_DEVICE_REPO` to its `owner/name` and use the runner setup script. It verifies the repository is private before registration. The separate device workflow accepts a manual dispatch or the `deploy-device` label on a pull request from that private repository. A Mac registered to a public repository could also receive jobs defined in other pull requests. [Device workflow](../../.github/workflows/deploy-device.yml) · [GitHub Actions security guidance](https://docs.github.com/en/actions/reference/security/secure-use#hardening-for-self-hosted-runners)
