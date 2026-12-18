import assert from "node:assert/strict";
import { execFileSync, spawnSync } from "node:child_process";
import {
  existsSync,
  mkdirSync,
  mkdtempSync,
  realpathSync,
  rmSync,
  symlinkSync,
  writeFileSync,
} from "node:fs";
import os from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";
import {
  buildBundledLockfile,
  collectBundledDependencyInventory,
  npmRegistryTarballUrl,
} from "./bundled-dependencies.js";
import { ensureOsvScanner, environmentWithoutGit, trackedLockfiles } from "./osv-scan.js";

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const repoRoot = path.resolve(__dirname, "../..");

function writeManifest(dir: string, manifest: Record<string, unknown>): void {
  mkdirSync(dir, { recursive: true });
  writeFileSync(path.join(dir, "package.json"), `${JSON.stringify(manifest, null, 2)}\n`, "utf8");
}

/**
 * The scan must read every lockfile that Git tracks. A hand-written list once
 * left out `tooling/package-lock.json`, so its known advisories stayed hidden
 * while the required check passed.
 */
function testEveryTrackedLockfileIsScanned(): void {
  assert(
    trackedLockfiles(repoRoot).includes("tooling/package-lock.json"),
    "the tooling package's lockfile must be scanned"
  );

  const fixtureRoot = mkdtempSync(path.join(os.tmpdir(), "genes-lockfiles-"));
  const git = (...args: string[]) =>
    execFileSync("git", args, { cwd: fixtureRoot, env: environmentWithoutGit() });
  try {
    git("init", "--quiet");
    assert.throws(
      () => trackedLockfiles(fixtureRoot),
      /no tracked lockfile/,
      "must fail closed when there is nothing to scan"
    );

    for (const dir of ["", "nested/package", "untracked"]) {
      mkdirSync(path.join(fixtureRoot, dir), { recursive: true });
      writeFileSync(path.join(fixtureRoot, dir, "package-lock.json"), "{}\n", "utf8");
    }
    writeFileSync(path.join(fixtureRoot, "yarn.lock"), "", "utf8");
    git("add", "package-lock.json", "yarn.lock", "nested/package/package-lock.json");
    assert.deepEqual(trackedLockfiles(fixtureRoot), [
      "nested/package/package-lock.json",
      "package-lock.json",
      "yarn.lock",
    ]);

    writeFileSync(path.join(fixtureRoot, "bun.lockb"), "", "utf8");
    git("add", "bun.lockb");
    assert.throws(
      () => trackedLockfiles(fixtureRoot),
      /cannot read bun\.lockb/,
      "must fail closed on a lockfile that the scanner cannot read"
    );
  } finally {
    rmSync(fixtureRoot, { recursive: true, force: true });
  }
}

function testSyntheticInventoryAndLockfile(): void {
  const missingRoot = mkdtempSync(path.join(os.tmpdir(), "genes-bundled-missing-"));
  try {
    assert.throws(
      () => collectBundledDependencyInventory(missingRoot),
      /node_modules is missing/,
      "must fail closed when node_modules is absent"
    );
  } finally {
    rmSync(missingRoot, { recursive: true, force: true });
  }

  const fixtureRoot = mkdtempSync(path.join(os.tmpdir(), "genes-bundled-fixture-"));
  try {
    // 1. Ordinary non-bundler package with Yarn-nested non-hoisted dependency:
    //    must NOT be reported as bundled because Yarn tracks it in yarn.lock.
    writeManifest(path.join(fixtureRoot, "node_modules/regular-pkg"), {
      name: "regular-pkg",
      version: "1.0.0",
    });
    writeManifest(path.join(fixtureRoot, "node_modules/regular-pkg/node_modules/nested-regular"), {
      name: "nested-regular",
      version: "2.0.0",
    });

    // 2. Top-level array bundleDependencies with direct, scoped, and transitive bundled copies.
    writeManifest(path.join(fixtureRoot, "node_modules/cli-bundler"), {
      name: "cli-bundler",
      version: "3.1.0",
      bundleDependencies: ["inner-a", "@scope/inner-b"],
    });
    writeManifest(path.join(fixtureRoot, "node_modules/cli-bundler/node_modules/inner-a"), {
      name: "inner-a",
      version: "1.2.3",
    });
    writeManifest(
      path.join(fixtureRoot, "node_modules/cli-bundler/node_modules/inner-a/node_modules/deep-c"),
      {
        name: "deep-c",
        version: "0.4.5",
      }
    );
    writeManifest(path.join(fixtureRoot, "node_modules/cli-bundler/node_modules/@scope/inner-b"), {
      name: "@scope/inner-b",
      version: "4.0.0",
    });

    // 3. Nested package declaring empty bundleDependencies alongside legacy boolean `bundledDependencies: true`.
    writeManifest(
      path.join(fixtureRoot, "node_modules/regular-pkg/node_modules/bool-bundler"),
      {
        name: "bool-bundler",
        version: "0.9.0",
        dependencies: { "flag-dep": "1.0.0" },
        bundleDependencies: [],
        bundledDependencies: true,
      }
    );
    writeManifest(
      path.join(
        fixtureRoot,
        "node_modules/regular-pkg/node_modules/bool-bundler/node_modules/flag-dep"
      ),
      {
        name: "flag-dep",
        version: "1.0.0",
      }
    );

    // 4. Symlink loop inside bundler node_modules must be skipped safely.
    try {
      symlinkSync(
        path.join(fixtureRoot, "node_modules/cli-bundler"),
        path.join(fixtureRoot, "node_modules/cli-bundler/node_modules/self-link"),
        process.platform === "win32" ? "junction" : "dir"
      );
    } catch {
      // Skip symlink cycle check only if the host OS disallows symlink creation.
    }

    const inventory = collectBundledDependencyInventory(fixtureRoot);
    assert.deepEqual(
      inventory.bundlers.map((b) => `${b.name}@${b.version}:${b.path}`),
      [
        "cli-bundler@3.1.0:node_modules/cli-bundler",
        "bool-bundler@0.9.0:node_modules/regular-pkg/node_modules/bool-bundler",
      ]
    );
    assert.deepEqual(
      inventory.packages.map((p) => `${p.bundlerName}@${p.bundlerVersion} -> ${p.name}@${p.version} (${p.installPath})`),
      [
        "cli-bundler@3.1.0 -> @scope/inner-b@4.0.0 (node_modules/cli-bundler/node_modules/@scope/inner-b)",
        "cli-bundler@3.1.0 -> inner-a@1.2.3 (node_modules/cli-bundler/node_modules/inner-a)",
        "cli-bundler@3.1.0 -> deep-c@0.4.5 (node_modules/cli-bundler/node_modules/inner-a/node_modules/deep-c)",
        "bool-bundler@0.9.0 -> flag-dep@1.0.0 (node_modules/regular-pkg/node_modules/bool-bundler/node_modules/flag-dep)",
      ]
    );
    assert.equal(
      npmRegistryTarballUrl("@scope/inner-b", "4.0.0"),
      "https://registry.npmjs.org/@scope/inner-b/-/inner-b-4.0.0.tgz"
    );

    const lockfile = buildBundledLockfile(inventory);
    assert.equal(lockfile.lockfileVersion, 3);
    assert.deepEqual(
      lockfile.packages["node_modules/cli-bundler/node_modules/@scope/inner-b"],
      {
        name: "@scope/inner-b",
        version: "4.0.0",
        resolved: "https://registry.npmjs.org/@scope/inner-b/-/inner-b-4.0.0.tgz",
      }
    );
    assert.equal(
      "node_modules/regular-pkg/node_modules/nested-regular" in lockfile.packages,
      false,
      "ordinary Yarn-nested dependencies belong to yarn.lock, not bundled inventory"
    );
  } finally {
    rmSync(fixtureRoot, { recursive: true, force: true });
  }

  // Fail closed on malformed bundled package manifest.
  const badRoot = mkdtempSync(path.join(os.tmpdir(), "genes-bundled-bad-"));
  try {
    writeManifest(path.join(badRoot, "node_modules/broken-bundler"), {
      name: "broken-bundler",
      version: "1.0.0",
      bundleDependencies: ["nameless"],
    });
    writeManifest(path.join(badRoot, "node_modules/broken-bundler/node_modules/nameless"), {
      version: "1.0.0",
    });
    assert.throws(
      () => collectBundledDependencyInventory(badRoot),
      /missing a valid string "name"/
    );
  } finally {
    rmSync(badRoot, { recursive: true, force: true });
  }
}

function testRepositoryBundledInventoryAndSelection(): void {
  const inventory = collectBundledDependencyInventory(repoRoot);
  assert.deepEqual(
    inventory.bundlers.map((b) => `${b.name}@${b.version}`),
    ["npm@11.21.3"],
    "installed bundlers changed; audit any new bundled package and update the reviewed disposition"
  );

  const npmBundler = inventory.bundlers[0];
  assert.ok(npmBundler.bundledPackages.length > 0, "npm must contain enumerated bundled packages");

  const versionByPath = new Map(
    npmBundler.bundledPackages.map((entry) => [entry.installPath, `${entry.name}@${entry.version}`])
  );
  // Patched bundled dependencies remediated by upgrading npm to 11.21.3 (genes-3k5k):
  assert.equal(versionByPath.get("node_modules/npm/node_modules/undici"), "undici@6.29.1");
  assert.equal(
    versionByPath.get("node_modules/npm/node_modules/brace-expansion"),
    "brace-expansion@5.0.12"
  );
  assert.equal(versionByPath.get("node_modules/npm/node_modules/ip-address"), "ip-address@10.7.5");

  // Upstream-tracked remaining bundled dependencies (genes-x6hg):
  assert.equal(versionByPath.get("node_modules/npm/node_modules/tar"), "tar@7.5.22");
  assert.equal(versionByPath.get("node_modules/npm/node_modules/minimatch"), "minimatch@10.2.5");
  assert.equal(versionByPath.get("node_modules/npm/node_modules/glob"), "glob@13.0.6");

  // Make Yarn's `node_modules/.bin/npm` execution boundary explicit and verified.
  const binNpmPath = path.join(
    repoRoot,
    "node_modules",
    ".bin",
    process.platform === "win32" ? "npm.cmd" : "npm"
  );
  assert.equal(existsSync(binNpmPath), true, `expected Yarn bin shim at ${binNpmPath}`);
  if (process.platform !== "win32") {
    const resolvedBin = realpathSync(binNpmPath);
    const expectedTarget = realpathSync(
      path.join(repoRoot, "node_modules", "npm", "bin", "npm-cli.js")
    );
    assert.equal(
      resolvedBin,
      expectedTarget,
      "node_modules/.bin/npm must resolve to the audited installed npm@11.21.3 CLI"
    );
  }
}

function parseAffectedPackages(osvJsonStdout: string): Map<string, string[]> {
  const parsed = JSON.parse(osvJsonStdout) as {
    readonly results?: ReadonlyArray<{
      readonly packages?: ReadonlyArray<{
        readonly package?: { readonly name?: string; readonly version?: string };
        readonly vulnerabilities?: ReadonlyArray<{ readonly id?: string }>;
      }>;
    }>;
  };
  const affected = new Map<string, string[]>();
  for (const result of parsed.results ?? []) {
    for (const pkg of result.packages ?? []) {
      const key = `${pkg.package?.name ?? ""}@${pkg.package?.version ?? ""}`;
      const ids = (pkg.vulnerabilities ?? [])
        .map((v) => v.id ?? "")
        .filter((id) => id.length > 0);
      affected.set(key, ids);
    }
  }
  return affected;
}

async function testNegativeOsvDetectionAndConfigIsolation(): Promise<void> {
  const osvScanner = await ensureOsvScanner();
  const tempRoot = mkdtempSync(path.join(os.tmpdir(), "genes-bundled-osv-neg-"));
  try {
    // Negative proof 1: bundled vulnerable packages (the exact versions missed
    // in npm@11.18.0 under genes-3k5k) must fail OSV scanning even with
    // .osv-scanner.bundled.toml applied.
    const synthRepo = path.join(tempRoot, "synth-repo");
    writeManifest(path.join(synthRepo, "node_modules/synthetic-bundler"), {
      name: "synthetic-bundler",
      version: "1.0.0",
      bundleDependencies: ["undici", "brace-expansion"],
    });
    writeManifest(
      path.join(synthRepo, "node_modules/synthetic-bundler/node_modules/undici"),
      { name: "undici", version: "6.27.0" }
    );
    writeManifest(
      path.join(synthRepo, "node_modules/synthetic-bundler/node_modules/brace-expansion"),
      { name: "brace-expansion", version: "5.0.7" }
    );
    const bundledLockDir = path.join(tempRoot, "bundled-negative");
    mkdirSync(bundledLockDir, { recursive: true });
    const bundledLockPath = path.join(bundledLockDir, "package-lock.json");
    writeFileSync(
      bundledLockPath,
      `${JSON.stringify(buildBundledLockfile(collectBundledDependencyInventory(synthRepo)), null, 2)}\n`,
      "utf8"
    );

    const bundledResult = spawnSync(
      osvScanner,
      [
        "scan",
        "--lockfile",
        bundledLockPath,
        "--config",
        path.join(repoRoot, ".osv-scanner.bundled.toml"),
        "--format",
        "json",
      ],
      { cwd: repoRoot, encoding: "utf8" }
    );
    assert.ifError(bundledResult.error);
    assert.equal(
      bundledResult.status,
      1,
      `expected OSV scanner to reject vulnerable bundled packages; stderr=${bundledResult.stderr}`
    );
    const bundledAffected = parseAffectedPackages(bundledResult.stdout);
    assert.ok(
      (bundledAffected.get("undici@6.27.0")?.length ?? 0) > 0,
      "bundled scan must report advisories for undici@6.27.0"
    );
    assert.ok(
      (bundledAffected.get("brace-expansion@5.0.7")?.length ?? 0) > 0,
      "bundled scan must report advisories for brace-expansion@5.0.7"
    );

    // Negative proof 2: root .osv-scanner.toml must NOT suppress bundled-only
    // advisories (tar@7.5.22 GHSA-ph3c-p786-j4rp, glob@13.0.6, minimatch@10.2.5).
    const rootIsolationLockDir = path.join(tempRoot, "root-isolation");
    mkdirSync(rootIsolationLockDir, { recursive: true });
    const rootIsolationLockPath = path.join(rootIsolationLockDir, "package-lock.json");
    writeFileSync(
      rootIsolationLockPath,
      `${JSON.stringify(
        {
          name: "root-isolation-probe",
          version: "0.0.0",
          lockfileVersion: 3,
          packages: {
            "": { name: "root-isolation-probe", version: "0.0.0" },
            "node_modules/tar": {
              name: "tar",
              version: "7.5.22",
              resolved: npmRegistryTarballUrl("tar", "7.5.22"),
            },
            "node_modules/glob": {
              name: "glob",
              version: "13.0.6",
              resolved: npmRegistryTarballUrl("glob", "13.0.6"),
            },
            "node_modules/minimatch": {
              name: "minimatch",
              version: "10.2.5",
              resolved: npmRegistryTarballUrl("minimatch", "10.2.5"),
            },
          },
        },
        null,
        2
      )}\n`,
      "utf8"
    );
    const rootResult = spawnSync(
      osvScanner,
      [
        "scan",
        "--lockfile",
        rootIsolationLockPath,
        "--config",
        path.join(repoRoot, ".osv-scanner.toml"),
        "--format",
        "json",
      ],
      { cwd: repoRoot, encoding: "utf8" }
    );
    assert.ifError(rootResult.error);
    assert.equal(
      rootResult.status,
      1,
      `root .osv-scanner.toml must NOT suppress bundled-only advisories; stderr=${rootResult.stderr}`
    );
    const rootAffected = parseAffectedPackages(rootResult.stdout);
    assert.ok(
      rootAffected.get("tar@7.5.22")?.includes("GHSA-ph3c-p786-j4rp"),
      "root .osv-scanner.toml must still reject GHSA-ph3c-p786-j4rp on tar@7.5.22"
    );
    assert.ok(
      (rootAffected.get("glob@13.0.6")?.length ?? 0) > 0,
      "root .osv-scanner.toml must still reject advisories on glob@13.0.6"
    );
    assert.ok(
      (rootAffected.get("minimatch@10.2.5")?.length ?? 0) > 0,
      "root .osv-scanner.toml must still reject advisories on minimatch@10.2.5"
    );
  } finally {
    rmSync(tempRoot, { recursive: true, force: true });
  }
}

testEveryTrackedLockfileIsScanned();
testSyntheticInventoryAndLockfile();
testRepositoryBundledInventoryAndSelection();
await testNegativeOsvDetectionAndConfigIsolation();
console.log(
  "Dependency scanner tests passed: every tracked lockfile, synthetic enumeration, npm@11.21.3 bundled provenance & CLI selection, OSV negative detection, and root/bundled config isolation."
);
