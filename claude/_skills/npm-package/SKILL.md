---
name: npm-package
description: Use when creating a new npm package or its repo, preparing a package for npmjs.com, or publishing and releasing one. Covers package.json fields, container build and test, a smoke test of the packed tarball, the first manual publish, the npm trusted publisher (npm trust), a release.yml that publishes with provenance and no token, and check.sh to audit repos.
---

# npm packages

Repo setup (settings, Dependabot, release-please, conventional commits) is the `new-repo` skill; the release.yml wiring, attestation and cosign are the `gh-release` skill. This one covers what is specific to npm.

```
~/.claude/skills/npm-package/check.sh [repo-path...]
```

Read-only, defaults to the current directory, exits 1 on any gap. Needs `jq`.

## 1. Before creating

- Is the name free: `npm view <name>` must fail with 404. Look at near names too; a name one letter off a popular package is refused or reads as typosquatting. A scoped name (`@scope/name`) needs `--access public` on the first publish.
- Do the `new-repo` steps first. Public repo: provenance needs a public repository, and `package.json` `repository` must match it exactly, case included.
- Publishing is outward-facing and needs the owner's login and 2FA: do not run `npm login`, `npm publish` or `npm trust` yourself. `npm publish --dry-run` needs no login and is fine to run.
- When the owner asks for the commands, give the whole sequence of section 4 in one code block, in order, with the real package name, repo and version filled in. Never leave a step as prose (the npmjs.com web UI, "then add the trusted publisher") when a command exists; if unsure of a flag, read `npm trust --help` and `npm trust github --help` first.

## 2. package.json

- `version`: `0.0.0`. release-please owns it from then on (manifest `".": "0.0.0"`, config `"initial-version": "0.1.0"`, `release-type: node`, `package-name`, `include-component-in-tag: false`, `bump-minor-pre-major: true`, changelog sections as in `new-repo`).
- `license`, `description`, `keywords`, `homepage`, `bugs`, `repository` (`{"type": "git", "url": "git+https://github.com/OWNER/REPO.git"}`).
- `type: module`; `exports` with `types` first, then `default`, plus `"./package.json"`; `main` and `types` for old resolvers; `sideEffects: false` for a library.
- `files`: a whitelist (`["dist"]`). Check with `npm pack --dry-run` that no tests, fixtures or scripts ship; LICENSE, README and package.json are added by npm.
- `engines.node`, and `publishConfig: {"access": "public"}`. `"provenance": true` there is optional when the workflow passes `--provenance`; if it is set, the hand publish in section 4 needs `--provenance=false`.
- `scripts.prepublishOnly`: `npm run build && npm test`, so a hand publish cannot ship a stale `dist/`.
- No runtime dependencies unless needed.

## 3. Build and test

Containers, as in the `docker` skill: a Makefile with `image`, `install` (`npm ci`), `lint`, `typecheck`, `test`, `check`, `build`, and a `smoke` target. Nothing needs node or npm on the host.

`smoke` installs the packed tarball into an empty project and runs a small script against the package name. It catches what unit tests cannot: a file missing from `files`, a wrong `exports` map, a type file not shipped. Run it in CI and in the release job.

A test that needs another implementation (a differential test) generates its fixtures with a pinned reference in a container, commits them, and CI regenerates and fails on a diff.

## 4. The first publish

npm's `npm trust` documentation lists "Package must exist" as a requirement, so a trusted publisher cannot be added before some version is on the registry. The first version is therefore published by hand, once, as `0.0.0` from a clean checkout of the default branch:

```
make build
mkdir pack
npm pack --pack-destination pack
npm publish ./pack/<name>-0.0.0.tgz --access public --provenance=false
```

- `./` before the path: without it npm reads `pack/x.tgz` as a GitHub `owner/repo`.
- `--provenance=false` only when `publishConfig` sets `provenance: true`; provenance needs a CI identity, which a hand publish does not have.
- Add `pack/` to `.gitignore`.

Then add the trusted publisher (npm 11.15.0 or newer, 2FA on the account):

```
npm trust github <name> --file release.yml --repo OWNER/REPO --env npm --allow-publish
npm trust list <name>
```

- `--allow-publish` is required: without it the entry only allows `npm stage publish`, not the `npm publish` the workflow runs.
- npm matches the workflow file name and the environment. Renaming `release.yml` or the `npm` environment breaks publishing until the entry is updated.
- A new entry expires if it does not complete a publish within 2 days: merge the release PR soon after adding it.
- `npm trust revoke --id <id> <name>` removes an entry.

From the first release-please release on, CI publishes with provenance and no token.

What the owner gets, as one block with the names filled in (use the repo's own pack target instead of `npm pack` when it has one):

```
make build
mkdir -p pack
npm pack --pack-destination pack
npm login
npm publish ./pack/<name>-0.0.0.tgz --access public --provenance=false
npm trust github <name> --file release.yml --repo OWNER/REPO --env npm --allow-publish
npm trust list <name>
npm view <name> version
```

If a release tag already exists without published files, add the backfill line: `gh workflow run release.yml --repo OWNER/REPO -f tag=vX.Y.Z`.

## 5. release.yml

Wiring A or B from `gh-release`. Start from the `release.yml` of a sibling package that has already published, not from memory, and diff against it before the first run: a release run that fails costs a tag and a release. Every pinned action must exist (`check.sh` resolves them). npm-specific parts:

- Job: `environment: npm`, permissions `contents: write`, `id-token: write`, `attestations: write`. No `NPM_TOKEN` or `NODE_AUTH_TOKEN` secret anywhere.
- A step that fails when the tag does not equal `v` plus `package.json` version.
- `make image`, `make install`, `make check`, `make smoke` before anything is packed.
- `actions/setup-node` with `node-version: 24` and `registry-url: https://registry.npmjs.org`, then `npm install -g npm@^11.5.1`: trusted publishing needs npm 11.5.1 or newer and Node 22.14 or newer on a GitHub-hosted runner.
- Pack once: `npm pack --pack-destination release`, fail unless exactly one tarball, `sha256sum` into `SHA256SUMS`, attest, cosign sign (per `gh-release`). Export the path as `TARBALL=./release/<file>`.
- Upload the tarball, `SHA256SUMS` and bundles to the GitHub release first, then publish: `npm publish "$TARBALL" --provenance --access public`. The upload goes first so the attested file is on the release even when npm refuses.
- The `./` in `TARBALL` is required. Without it npm reads `release/x.tgz` as a GitHub `owner/repo`, runs `git ls-remote ssh://git@github.com/release/x.tgz.git` and fails with `Permission denied (publickey)` before it authenticates. `npm publish --dry-run` shows it locally.
- Skip the publish step when `npm view "<name>@<version>" version` succeeds, so a re-run after a hand publish still reaches the upload.
- Publish the packed tarball, not the working tree, so npm gets the bytes that were attested. Trusted publishing attaches provenance by itself.
- A `publish` boolean input (default true) lets `act` build and check without publishing; a real publish cannot run under `act` because there is no OIDC token.

## 6. Verify a release

- `npm view <name> version dist.integrity` shows the version live.
- The npm page shows a provenance badge for CI-published versions; the hand-published `0.0.0` has none.
- In a scratch project that depends on it, `npm audit signatures` verifies registry signatures and provenance.
- `gh attestation verify <tarball> --repo OWNER/REPO` and the cosign `verify-blob` line from `gh-release` on the release asset.
- `npm pack <name>@<version>` and `sha256sum` of the result against the release's `SHA256SUMS`: expected to match, since the same file is published.

## 7. After it is on npm

A project that carried a copy of the code in a workspace switches to the dependency and deletes the copy; the package's own repo keeps the tests.
