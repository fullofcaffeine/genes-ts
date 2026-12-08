import { existsSync, lstatSync, readdirSync, readFileSync, realpathSync } from "node:fs";
import path from "node:path";

export interface BundledDependencyEntry {
  readonly bundlerName: string;
  readonly bundlerVersion: string;
  readonly bundlerPath: string;
  readonly name: string;
  readonly version: string;
  readonly installPath: string;
  readonly resolved: string;
}

export interface BundlerSummary {
  readonly name: string;
  readonly version: string;
  readonly path: string;
  readonly declaredBundleDependencies: ReadonlyArray<string>;
  readonly bundledPackages: ReadonlyArray<BundledDependencyEntry>;
}

export interface BundledDependencyInventory {
  readonly nodeModulesRoot: string;
  readonly bundlers: ReadonlyArray<BundlerSummary>;
  readonly packages: ReadonlyArray<BundledDependencyEntry>;
}

export interface BundledLockfilePackageEntry {
  readonly name: string;
  readonly version: string;
  readonly resolved: string;
}

export interface BundledLockfile {
  readonly name: string;
  readonly version: string;
  readonly lockfileVersion: 3;
  readonly packages: Readonly<Record<string, BundledLockfilePackageEntry | { readonly name: string; readonly version: string }>>;
}

interface PackageManifest {
  readonly name?: unknown;
  readonly version?: unknown;
  readonly dependencies?: unknown;
  readonly bundleDependencies?: unknown;
  readonly bundledDependencies?: unknown;
}

function compareStrings(left: string, right: string): number {
  return left < right ? -1 : left > right ? 1 : 0;
}

function toPosixRelative(root: string, target: string): string {
  return path.relative(root, target).split(path.sep).join("/");
}

function readPackageManifest(pkgDir: string): PackageManifest | null {
  const manifestPath = path.join(pkgDir, "package.json");
  if (!existsSync(manifestPath)) return null;
  let parsed: unknown;
  try {
    parsed = JSON.parse(readFileSync(manifestPath, "utf8"));
  } catch (error) {
    throw new Error(
      `Failed to parse ${manifestPath}: ${error instanceof Error ? error.message : String(error)}`
    );
  }
  if (typeof parsed !== "object" || parsed === null || Array.isArray(parsed)) {
    throw new Error(`Expected JSON object in ${manifestPath}`);
  }
  return parsed as PackageManifest;
}

function requirePackageIdentity(
  manifest: PackageManifest,
  pkgDir: string
): { readonly name: string; readonly version: string } {
  if (typeof manifest.name !== "string" || manifest.name.trim().length === 0) {
    throw new Error(`Package manifest at ${pkgDir} is missing a valid string "name"`);
  }
  if (typeof manifest.version !== "string" || manifest.version.trim().length === 0) {
    throw new Error(`Package manifest at ${pkgDir} is missing a valid string "version"`);
  }
  return { name: manifest.name.trim(), version: manifest.version.trim() };
}

function extractBundleField(
  raw: unknown,
  manifest: PackageManifest
): string[] {
  if (raw === undefined || raw === false || raw === null) {
    return [];
  }
  if (raw === true) {
    if (
      typeof manifest.dependencies === "object" &&
      manifest.dependencies !== null &&
      !Array.isArray(manifest.dependencies)
    ) {
      return Object.keys(manifest.dependencies);
    }
    return [];
  }
  if (!Array.isArray(raw)) {
    throw new Error(
      `Invalid bundleDependencies/bundledDependencies value in manifest for ${String(manifest.name ?? "<unknown>")}`
    );
  }
  const names: string[] = [];
  for (const item of raw) {
    if (typeof item !== "string" || item.trim().length === 0) {
      throw new Error(
        `Invalid bundled dependency entry in manifest for ${String(manifest.name ?? "<unknown>")}`
      );
    }
    names.push(item);
  }
  return names;
}

function extractDeclaredBundleDependencies(manifest: PackageManifest): string[] {
  const names = [
    ...extractBundleField(manifest.bundleDependencies, manifest),
    ...extractBundleField(manifest.bundledDependencies, manifest),
  ];
  return [...new Set(names)].sort(compareStrings);
}

/**
 * Synthesizes an npm registry tarball URL for a physical bundled package so
 * OSV-Scanner queries the npm ecosystem instead of skipping local-looking
 * lockfile entries that omit `resolved`.
 */
export function npmRegistryTarballUrl(name: string, version: string): string {
  const trimmedName = name.trim();
  const trimmedVersion = version.trim();
  if (trimmedName.length === 0) {
    throw new Error("Bundled package name must be non-empty");
  }
  if (trimmedVersion.length === 0) {
    throw new Error(`Bundled package ${trimmedName} version must be non-empty`);
  }
  const slashIndex = trimmedName.indexOf("/");
  const tarballBasename =
    slashIndex >= 0 ? trimmedName.slice(slashIndex + 1) : trimmedName;
  return `https://registry.npmjs.org/${trimmedName}/-/${tarballBasename}-${trimmedVersion}.tgz`;
}

function listImmediatePackageDirs(nodeModulesDir: string): string[] {
  if (!existsSync(nodeModulesDir)) return [];
  const stat = lstatSync(nodeModulesDir);
  if (!stat.isDirectory() || stat.isSymbolicLink()) return [];

  const packageDirs: string[] = [];
  const entries = readdirSync(nodeModulesDir, { withFileTypes: true }).sort((a, b) =>
    compareStrings(a.name, b.name)
  );
  for (const entry of entries) {
    if (entry.name === ".bin" || entry.name === ".cache" || entry.name.startsWith(".")) {
      continue;
    }
    const full = path.join(nodeModulesDir, entry.name);
    if (entry.isSymbolicLink() || !entry.isDirectory()) {
      continue;
    }
    if (entry.name.startsWith("@")) {
      const scopedEntries = readdirSync(full, { withFileTypes: true }).sort((a, b) =>
        compareStrings(a.name, b.name)
      );
      for (const scoped of scopedEntries) {
        if (scoped.isSymbolicLink() || !scoped.isDirectory()) {
          continue;
        }
        packageDirs.push(path.join(full, scoped.name));
      }
    } else {
      packageDirs.push(full);
    }
  }
  return packageDirs;
}

function collectPhysicalNestedPackages(
  repoRoot: string,
  bundler: { readonly name: string; readonly version: string; readonly path: string },
  nodeModulesDir: string,
  visitedRealDirs: Set<string>,
  out: BundledDependencyEntry[]
): void {
  if (!existsSync(nodeModulesDir)) return;
  const realDir = realpathSync(nodeModulesDir);
  if (visitedRealDirs.has(realDir)) return;
  visitedRealDirs.add(realDir);

  for (const pkgDir of listImmediatePackageDirs(nodeModulesDir)) {
    const manifest = readPackageManifest(pkgDir);
    if (manifest === null) continue;
    const identity = requirePackageIdentity(manifest, pkgDir);
    out.push({
      bundlerName: bundler.name,
      bundlerVersion: bundler.version,
      bundlerPath: bundler.path,
      name: identity.name,
      version: identity.version,
      installPath: toPosixRelative(repoRoot, pkgDir),
      resolved: npmRegistryTarballUrl(identity.name, identity.version),
    });
    const nestedNodeModules = path.join(pkgDir, "node_modules");
    if (existsSync(nestedNodeModules)) {
      collectPhysicalNestedPackages(repoRoot, bundler, nestedNodeModules, visitedRealDirs, out);
    }
  }
}

/**
 * Enumerates every installed package under `<repoRoot>/node_modules` that
 * declares `bundleDependencies` / `bundledDependencies`, along with every
 * physical package shipped inside each bundler's nested `node_modules` tree.
 *
 * Lockfile-only OSV scans cannot see these physical copies because package
 * managers unpack them verbatim from the bundler's tarball without recording
 * or rewriting them in `yarn.lock`.
 */
export function collectBundledDependencyInventory(repoRoot: string): BundledDependencyInventory {
  const nodeModulesRoot = path.join(repoRoot, "node_modules");
  if (!existsSync(nodeModulesRoot) || !lstatSync(nodeModulesRoot).isDirectory()) {
    throw new Error(
      `node_modules is missing at ${nodeModulesRoot}; run yarn install before scanning bundled dependencies`
    );
  }

  const bundlers: BundlerSummary[] = [];
  const allPackages: BundledDependencyEntry[] = [];
  const visitedOuterNodeModules = new Set<string>();

  function walkNodeModules(dir: string): void {
    const realDir = realpathSync(dir);
    if (visitedOuterNodeModules.has(realDir)) return;
    visitedOuterNodeModules.add(realDir);

    for (const pkgDir of listImmediatePackageDirs(dir)) {
      const manifest = readPackageManifest(pkgDir);
      if (manifest === null) continue;
      const declared = extractDeclaredBundleDependencies(manifest);
      const nestedNodeModules = path.join(pkgDir, "node_modules");

      if (declared.length > 0) {
        const identity = requirePackageIdentity(manifest, pkgDir);
        const bundlerPath = toPosixRelative(repoRoot, pkgDir);
        const bundledPackages: BundledDependencyEntry[] = [];
        collectPhysicalNestedPackages(
          repoRoot,
          { name: identity.name, version: identity.version, path: bundlerPath },
          nestedNodeModules,
          new Set<string>(),
          bundledPackages
        );
        bundledPackages.sort((left, right) => compareStrings(left.installPath, right.installPath));
        bundlers.push({
          name: identity.name,
          version: identity.version,
          path: bundlerPath,
          declaredBundleDependencies: declared,
          bundledPackages,
        });
        allPackages.push(...bundledPackages);
      } else if (existsSync(nestedNodeModules)) {
        walkNodeModules(nestedNodeModules);
      }
    }
  }

  walkNodeModules(nodeModulesRoot);
  bundlers.sort((left, right) => compareStrings(left.path, right.path));
  allPackages.sort((left, right) => compareStrings(left.installPath, right.installPath));

  return {
    nodeModulesRoot,
    bundlers,
    packages: allPackages,
  };
}

/**
 * Builds an npm lockfile v3 payload representing every physical bundled
 * package discovered under `node_modules`, preserving each package's exact
 * repository-relative install path and setting `resolved` so OSV-Scanner
 * queries OSV for every bundled entry.
 */
export function buildBundledLockfile(inventory: BundledDependencyInventory): BundledLockfile {
  const packages: Record<
    string,
    BundledLockfilePackageEntry | { readonly name: string; readonly version: string }
  > = {
    "": {
      name: "genes-ts-bundled-dependency-inventory",
      version: "0.0.0",
    },
  };

  for (const entry of inventory.packages) {
    packages[entry.installPath] = {
      name: entry.name,
      version: entry.version,
      resolved: entry.resolved,
    };
  }

  return {
    name: "genes-ts-bundled-dependency-inventory",
    version: "0.0.0",
    lockfileVersion: 3,
    packages,
  };
}
