# Releasing Casket

`dev` is the default and only publishing branch. A push or PR builds and tests without publishing. Run **Release** on `dev` with `channel=stable`, `dry_run=true` to rehearse both architectures and generate the `packages` artifact. Dry runs use an unsigned distribution build; never ship these files manually.

```sh
gh workflow run release.yml --ref dev -f channel=stable -f bump=patch -f dry_run=true
```

A non-dry run signs the macOS CLI and submits it for notarization. The `dev` channel publishes only to Anomaly Release. Stable uses `0.1.0` initially and bumps the latest `vX.Y.Z` tag thereafter. Write `changelog/X.Y.Z.md` first. After Release verifies the downloads, stable mirrors go to:

- `@anomaly/casket` on npm. One tarball, both native binaries, no install scripts.
- `casket-sandbox-bin` on the AUR. The unrelated `casket` package already exists; both install `/usr/bin/casket`.
- `anomalyco/tap/casket` on Homebrew.
- A GitHub `vX.Y.Z` release after the package jobs succeed.

The stable manifest is `https://anoma.ly/release/casket/cli/stable.json`. `casket --version` identifies the build. If a mirror fails, inspect what is already published before retrying. Never republish an npm version or move an existing tag.

## Requirements for the first non-dry run

1. Anomaly Release must have the `casket` registry entry deployed. It authorizes the repository ID, `.github/workflows/release.yml`, `refs/heads/dev`, and environment `release`.
2. The reviewed `github/casket-release` role must be deployed for Apple signing/notarization and the AUR and Homebrew mirrors. The GitHub environment must allow only `dev`, with the non-secret `APPLE_NOTARY_KEY_ID` and `APPLE_NOTARY_ISSUER_ID` variables. No GitHub secrets or long-lived npm tokens.
3. An npm owner must reserve `@anomaly/casket` and bind its trusted publisher to `anomalyco/casket`, file `release.yml`, environment `release`, publish permission. After `npm login`, run `bash .github/release/bootstrap-npm.sh` interactively. It publishes only a `0.0.0` placeholder tagged `placeholder` if absent, lists existing trust, and asks npm to add the binding. Verify the result and run `npm logout`.

## Resume 0.1.0

The direct, AUR and Homebrew publications of 0.1.0 succeeded. Once npm trust is bound, use the following **instead of a new stable release**. It checks the pinned manifest digest from run 49421058611, publishes the original npm package and tags the original commit. This requires the original Actions artifact to be retained.

```sh
gh workflow run release.yml --ref dev -f channel=stable -f resume_010=true -f dry_run=false
```

## Toolchain

The private `toolchain-blood-0.0.2` prerelease holds the bootstrap bundle for the build job, not a Casket version. It contains the Linux Blood 0.0.2 compiler, upstream license, `std` at `06e35d0ed7106a829a53524be2e0b570153c9649` and a std-only workspace. The normalized tar before gzip matches the Thermite CI toolchain (`de9109ccf684e75223a49251c78e37771d189225cf5d4ca3186be6a7b8ec5939`). The build script pins the gzip digest and constructs a fresh standard store. Linux emits ARM64 LLVM IR; Apple Clang links it on macOS. The signing and publishing jobs verify artifact digests and do not run the payload.
