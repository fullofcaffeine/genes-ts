# Security (genes-ts)

## Secret scanning (local + CI)

This repo runs a secrets scan using **gitleaks** (pinned version):

- Locally: `yarn test:secrets`
- In CI: GitHub Actions job `secrets` (runs on every push/PR)

Why gitleaks (vs GitGuardian)?
- Works without requiring a hosted account or repository-level secret for scanning.
- Easy to run locally with the exact same version as CI.

### What is scanned

The scan runs against the git repository (commit history + current tree). In CI,
the workflow checks out with `fetch-depth: 0` so history is available.

### Pre-commit boundary

CI can prevent a leaked credential from merging, but it cannot prevent the
commit or branch from reaching GitHub in the first place. Install the local,
repository-owned pre-commit boundary once per clone:

```bash
yarn haxelib install formatter 1.18.0 --quiet
yarn hooks:install
```

The hook performs two ordered operations:

1. It runs haxe-formatter on complete staged `.hx` files and re-stages the
   formatted result. If a staged Haxe file also contains unstaged edits, the
   hook stops before changing either the index or working file; stage the full
   file or temporarily stash those edits.
2. It scans the resulting Git index with the same pinned gitleaks executable
   used by `yarn test:secrets`.

The shared scanner owner verifies the downloaded gitleaks 8.18.2 release
archive against its pinned upstream SHA-256 before caching the executable. A
missing or mismatched archive fails closed.

This is deliberately a staged-snapshot scan: unrelated working files do not
participate in the commit and are not inspected. The required CI command still
scans complete repository history after push, so the two checks are
complementary rather than interchangeable.

The installer does not run during `yarn install`; changing Git hooks is an
explicit contributor action. It asks Beads to install/update its managed
section, then writes only a separately marked Genes section. Beads upgrades
preserve that section. Do not hand-edit `.git/hooks/pre-commit`.

Use these checks when changing hook, formatter, or scanner behavior:

```bash
yarn test:precommit-hook
yarn test:secrets
```

`test:precommit-hook` uses a disposable repository and linked worktree to prove
installation idempotence, Beads coexistence, staged Haxe formatting, partial
staging preservation, secret rejection, and fail-closed missing prerequisites.
`git commit --no-verify` bypasses every local hook; it is an emergency escape
hatch, not a substitute for either command.

### Handling false positives

If a detection is a false positive, prefer fixing it by:
1) removing the suspicious-looking value, or
2) rewriting test fixtures to avoid “secret-like” strings.

If you must ignore a finding, use gitleaks’ ignore mechanisms (baseline or
ignore file) and document why. Keep ignores narrow and reviewed.

## Dependency vulnerability scanning (local + CI)

This repo runs a dependency vulnerability scan using **OSV-Scanner** (pinned
version):

- Locally: `yarn test:vulns`
- In CI: GitHub Actions job `vulns` (runs on every push/PR)

The command runs two distinct OSV scans plus native dependency checks:

1. **Lockfile scan (`.osv-scanner.toml`)**: scans every dependency lockfile
   that Git tracks. Today these are the main `yarn.lock`,
   `tooling/package-lock.json` and
   `tests/css-module-companions/provider/package-lock.json`. The scan asks Git
   for the list, so a new lockfile is scanned as soon as it is added.
   The CSS Modules tracer uses a separate package only to run a real pinned CSS
   processor and loader in tests; keeping its lockfile in the same
   vulnerability check prevents that test-only dependency tree from becoming an
   unreviewed gap.
2. **Installed bundled-dependency scan (`.osv-scanner.bundled.toml`)**:
   lockfile-only scans cannot observe physical packages shipped inside a
   tarball's `bundleDependencies` / `bundledDependencies` directory, and Yarn
   `resolutions` do not rewrite bundled copies. A passing lockfile scan alone
   is therefore **not** whole-installed-tree clearance. Pass 2 of
   `scripts/osv-scan.ts` walks installed `node_modules`, enumerates every
   bundler and every physical bundled package with its exact repository-relative
   path and version, synthesizes a temporary npm lockfile v3 containing registry
   `resolved` URLs so OSV-Scanner queries every entry, and scans that bundled
   inventory separately from the root lockfiles.

Keeping `.osv-scanner.toml` (root lockfiles) and `.osv-scanner.bundled.toml`
(installed bundled packages) separate ensures that an upstream-blocked bundled
exception can never weaken root lockfile coverage. `scripts/test-bundled-dependencies.ts`
runs as part of `yarn test:vulns` to prove bundled enumeration, fail-closed
detection of unexpected bundlers, OSV rejection of vulnerable bundled copies,
and isolation between the two config files.

### The npm plugin of semantic-release is not installed

`semantic-release` always depends on `@semantic-release/npm`, and that plugin
brings in the complete `npm` program: about 150 packages, with their own
advisories for `tar`, `glob` and `minimatch`. This repository does not publish
to npm with semantic-release, so `release.config.cjs` does not name the plugin.

`resolutions` in `package.json` therefore installs the small package
`tools/unused-npm-plugin` in its place. It has no dependencies, and it throws an
error with an explanation if semantic-release ever loads it.
`scripts/test-release-dependencies.mjs` checks that the release configuration
loads, that the default plugin list fails with that error, and that `npm` is not
installed. `scripts/test-bundled-dependencies.ts` checks that no other installed
package bundles copies of its dependencies.

Some tests run the `npm` command, for example `test:css-module-companions` and
`scripts/test-tooling-package.ts`. They use the `npm` that comes with Node, so
its version depends on the Node version of the test run. The two tooling release
workflows first install the `npm` version that they pin. No lockfile here
contains this `npm`, so the two scans do not cover it. These tests install only
pinned packages and archives that the test itself packed.

### Exceptions / ignores

The `genes-mlv9` dependency repair selects the maintained braces source at
`bca44d5cf49c64d9f31fdc06ef9b09a13f9ac89d`. A native package resolution and the
lockfile own this selection.

The fork uses an exact Git URL and commit. OSV-Scanner 2.7.0 identifies this
source as a Git dependency; 2.3.2 incorrectly queried its Yarn alias as an
upstream npm release. The scanner checks every tracked lockfile, with no
advisory suppression. Its downloaded and cached executable must match the
pinned official release SHA-256. Git-source advisory coverage can be incomplete,
so the fork's native checks remain a required part of `yarn test:vulns`.

The braces fork limits nesting depth. Its changed package name does not prove
that it is safe. The release-dependency check resolves braces through the
installed semantic-release and commit-analyzer consumers. It runs the fork's
independent depth checks and checks release classification and notes. The existing
[CML repair explanation](https://github.com/fullofcaffeine/reflaxe.elixir/blob/main/caf/ReleaseDependencyRepair.hx)
records the fork rationale and exit criteria for its first compiler consumer.
That declaration does not install dependencies or prove Genes adoption.

OSV configuration lives in `.osv-scanner.toml` (lockfile scans) and
`.osv-scanner.bundled.toml` (installed bundled-dependency scans). Upgrade the
affected package
whenever a fixed release is compatible with the repository. An exception is
appropriate only when the reported vulnerable feature is provably outside the
repository's dependency usage and no compatible fixed release is available.

Prefer an `[[IgnoredVulns]]` entry for one advisory ID. This keeps OSV checking
the same package for every other current or future advisory. Use
`ignoreUntil = YYYY-MM-DD`, include the exact unused feature or unreachable
code path in `reason`, and create a Bead that owns removal before that date.

A `[[PackageOverrides]]` entry is broader because it can suppress every
vulnerability reported for a matching package. Use it only when the package as
a whole is outside the repository's executable or publication boundary. Such
an entry uses `effectiveUntil = YYYY-MM-DD` and must explain that boundary.

After adding or renewing either kind of exception, run:

```bash
yarn test:vulns
yarn test:ci
```

The scan output must name the filtered advisory and repeat the reason. This
makes a passing result reviewable: it shows which risk was excluded instead of
silently treating the entire dependency as safe.
