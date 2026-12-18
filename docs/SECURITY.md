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

### Bundled `npm` CLI coverage and execution boundary

The only installed package in `node_modules` that declares
`bundleDependencies` is transitive `npm@11.21.3` (pulled via
`semantic-release -> @semantic-release/npm -> npm`). Keep scan evidence and
execution reachability distinct:

- **Release publication boundary**: `genes-ts` ships zero runtime npm
  dependencies and `release.config.cjs` excludes `@semantic-release/npm`
  (verified by `scripts/test-release-dependencies.mjs`).
- **Test execution boundary**: when Yarn runs repository scripts, Yarn prepends
  `node_modules/.bin` to `PATH`, so commands that invoke `npm`
  (`test:css-module-companions`, `scripts/test-tooling-package.ts`,
  `tooling/src/session-test.ts`, and the `classic-baseline` acceptance gate)
  execute `node_modules/.bin/npm` (`npm@11.21.3`, which is newer than Node
  26.1.0's built-in `npm@11.13.0`). Do not claim that tests never execute `npm`.
- **Remediation and remaining disposition**: pinning `npm@11.21.3` resolves the
  bundled `undici` (`6.29.1`), `brace-expansion` (`5.0.12`), and `ip-address`
  (`10.7.5`) advisories tracked by `genes-3k5k`. Even the latest upstream
  `npm@12.2.3` still bundles `tar@7.5.22`, `glob@13.0.6`, and
  `minimatch@10.2.5`; those remaining bundled advisories carry narrow,
  time-bounded entries in `.osv-scanner.bundled.toml` owned by `genes-x6hg`
  (due before `2026-12-31`), reflecting that test invocations only run
  `npm ci --ignore-scripts` and `npm install --ignore-scripts` against pinned
  lockfile/registry dependencies, `npm install --no-audit --no-fund --package-lock=false <tarball>`
  against the locally packed dependency-free `@genes-ts/tooling` archive, and
  `npm run`, `npm pack`, `npm exec`, and `npm test` on repository-controlled
  fixtures and manifests.

### Exceptions / ignores

The `genes-mlv9` dependency repair selects the maintained braces source at
`bca44d5cf49c64d9f31fdc06ef9b09a13f9ac89d` and upstream
`http-cache-semantics` 4.3.0. Native package resolutions and the lockfile own
these selections. The two expired advisory exceptions are removed.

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

The cache upgrade does not change the disputed `max-stale` implementation.
The dependency check instead verifies the actual make-fetch-happen consumer's
private cache mode at construction and revalidation. A passing scanner does
not establish safety for a shared-cache deployment. Changes to the consumer
or cache mode require a new assessment.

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
