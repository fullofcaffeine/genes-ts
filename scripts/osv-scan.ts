import { execFileSync, type ExecFileSyncOptions } from "node:child_process";
import { createHash } from "node:crypto";
import {
  chmodSync,
  createWriteStream,
  existsSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  rmSync,
  writeFileSync,
} from "node:fs";
import https from "node:https";
import os from "node:os";
import path from "node:path";
import { pipeline } from "node:stream/promises";
import { fileURLToPath, pathToFileURL } from "node:url";
import {
  buildBundledLockfile,
  collectBundledDependencyInventory,
} from "./bundled-dependencies.js";

// 2.7 identifies Git dependencies by repository and commit rather than the
// Yarn alias's npm version. Keep the native fork checks in test:vulns too.
const OSV_SCANNER_VERSION = "2.7.0";
// Official v2.7.0 release asset SHA-256 values.
const OSV_SCANNER_SHA256: Readonly<Record<string, string>> = {
  "osv-scanner_darwin_amd64": "e82c5df7ab0a42dff29a1cd0660711447b56b4c0483ff66ad8634df10fd81a45",
  "osv-scanner_darwin_arm64": "d4926ef8da134332543be276dff157e4c170f99ad91fc48e89448a8816bdf70b",
  "osv-scanner_linux_amd64": "160c6253e2922e9e0a6a9771c5c4c40a4b3c6090b34a3cdd5e80c96cc2e4218b",
  "osv-scanner_linux_arm64": "4061ef4c021ed3c47f203b818f337e351336cc5cd67c0274fc36bd1dfc728dd7",
  "osv-scanner_windows_amd64.exe": "9964ed64ec9a387391eb4cc006ad5c531154821aef29b793e02c448de4686438",
  "osv-scanner_windows_arm64.exe": "3e630381c1f1fd3c9c4d447e6ff2ef6c737083371722773db8337eead0f97962",
};

function verifyScanner(file: string, assetName: string): void {
  const expected = OSV_SCANNER_SHA256[assetName];
  const actual = createHash("sha256").update(readFileSync(file)).digest("hex");
  if (!expected || actual !== expected) {
    throw new Error(`OSV scanner checksum mismatch for ${assetName}; remove the invalid cache entry and retry`);
  }
}

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const repoRoot = path.resolve(__dirname, "../..");

function run(cmd: string, args: ReadonlyArray<string>, opts: ExecFileSyncOptions = {}): void {
  execFileSync(cmd, [...args], {
    cwd: repoRoot,
    stdio: "inherit",
    ...opts
  });
}

function download(url: string, dest: string): Promise<void> {
  return new Promise((resolve, reject) => {
    const req = https.get(url, (res) => {
      if (res.statusCode && res.statusCode >= 300 && res.statusCode < 400 && res.headers.location) {
        download(res.headers.location, dest).then(resolve, reject);
        res.resume();
        return;
      }

      if (res.statusCode !== 200) {
        reject(new Error(`Failed to download ${url}: HTTP ${res.statusCode ?? "?"}`));
        res.resume();
        return;
      }

      const file = createWriteStream(dest);
      pipeline(res, file).then(resolve, reject);
    });
    req.on("error", reject);
  });
}

type PlatformInfo = {
  assetName: string;
  binName: string;
};

function platformInfo(): PlatformInfo {
  const arch = (() => {
    switch (process.arch) {
      case "arm64":
        return "arm64";
      case "x64":
        return "amd64";
      default:
        throw new Error(`Unsupported CPU arch for osv-scanner: ${process.arch}`);
    }
  })();

  switch (process.platform) {
    case "darwin":
      return { assetName: `osv-scanner_darwin_${arch}`, binName: "osv-scanner" };
    case "linux":
      return { assetName: `osv-scanner_linux_${arch}`, binName: "osv-scanner" };
    case "win32":
      return { assetName: `osv-scanner_windows_${arch}.exe`, binName: "osv-scanner.exe" };
    default:
      throw new Error(`Unsupported platform for osv-scanner: ${process.platform}`);
  }
}

export async function ensureOsvScanner(): Promise<string> {
  const info = platformInfo();
  const cacheDir = path.join(
    os.homedir(),
    ".cache",
    "genes-ts",
    "osv-scanner",
    OSV_SCANNER_VERSION,
    `${process.platform}-${process.arch}`
  );
  mkdirSync(cacheDir, { recursive: true });

  const binPath = path.join(cacheDir, info.binName);
  if (existsSync(binPath)) {
    verifyScanner(binPath, info.assetName);
    return binPath;
  }

  const url = `https://github.com/google/osv-scanner/releases/download/v${OSV_SCANNER_VERSION}/${info.assetName}`;
  rmSync(binPath, { force: true });
  await download(url, binPath);

  if (!existsSync(binPath)) {
    throw new Error(`osv-scanner binary not found after download: ${binPath}`);
  }
  verifyScanner(binPath, info.assetName);

  try {
    chmodSync(binPath, 0o755);
  } catch {
    // Ignore chmod errors (e.g. Windows).
  }

  return binPath;
}

const LOCKFILE_NAMES = [
  "yarn.lock",
  "package-lock.json",
  "npm-shrinkwrap.json",
  "pnpm-lock.yaml",
  "bun.lock",
  "bun.lockb",
];

/**
 * The environment without Git's own variables.
 *
 * A Git hook sets `GIT_DIR` and others, and they win over the working
 * directory. Without them, `cwd` alone selects the repository, so a test
 * fixture cannot change the real one.
 */
export function environmentWithoutGit(): NodeJS.ProcessEnv {
  return Object.fromEntries(
    Object.entries(process.env).filter(([name]) => !name.startsWith("GIT_"))
  );
}

/**
 * Lists every dependency lockfile that Git tracks, relative to `root`.
 *
 * Git owns this list so that the lockfile of a new package is scanned as soon
 * as it is added. It throws when it finds none, because a scan of nothing
 * would pass, and when it finds Bun's binary format, which OSV-Scanner cannot
 * read.
 */
export function trackedLockfiles(root: string): string[] {
  const lockfiles = execFileSync(
    "git",
    ["ls-files", "-z", "--", ...LOCKFILE_NAMES.map((name) => `:(glob)**/${name}`)],
    { cwd: root, encoding: "utf8", env: environmentWithoutGit() }
  )
    .split("\0")
    .filter((file) => file !== "")
    .sort();
  if (lockfiles.length === 0) {
    throw new Error(`no tracked lockfile found in ${root}; there is nothing to scan`);
  }
  const unreadable = lockfiles.filter((file) => path.basename(file) === "bun.lockb");
  if (unreadable.length > 0) {
    throw new Error(`OSV-Scanner cannot read ${unreadable.join(", ")}; track the text format, bun.lock`);
  }
  return lockfiles;
}

export async function runRepositoryOsvScan(): Promise<void> {
  const osvScanner = await ensureOsvScanner();

  // 1. Scan every lockfile that the repository tracks. Lockfile scans do NOT
  // observe physical packages bundled inside tarballs (bundleDependencies), so
  // those are enumerated and scanned in pass 2 with their own scoped config.
  const configPath = path.join(repoRoot, ".osv-scanner.toml");
  const lockfiles = trackedLockfiles(repoRoot);
  console.log(`[osv-scan] Pass 1/2: lockfiles (${lockfiles.join(", ")})`);
  run(osvScanner, [
    "scan",
    ...lockfiles.flatMap((lockfile) => ["--lockfile", lockfile]),
    ...(existsSync(configPath) ? ["--config", configPath] : []),
  ]);

  // 2. Scan physical bundled dependencies installed under node_modules.
  const inventory = collectBundledDependencyInventory(repoRoot);
  const bundlerSummary =
    inventory.bundlers.length === 0
      ? "none"
      : inventory.bundlers
          .map((bundler) => `${bundler.name}@${bundler.version} (${bundler.bundledPackages.length} bundled)`)
          .join(", ");
  const uniquePackages = new Set(
    inventory.packages.map((entry) => `${entry.name}@${entry.version}`)
  ).size;
  console.log(
    `[osv-scan] Pass 2/2: installed bundled dependencies (${inventory.packages.length} physical package(s), ${uniquePackages} unique name@version across ${inventory.bundlers.length} bundler(s): ${bundlerSummary})`
  );

  if (inventory.packages.length === 0) {
    return;
  }

  const bundledConfigPath = path.join(repoRoot, ".osv-scanner.bundled.toml");
  const tempDir = mkdtempSync(path.join(os.tmpdir(), "genes-osv-bundled-"));
  try {
    const bundledLockfilePath = path.join(tempDir, "package-lock.json");
    writeFileSync(
      bundledLockfilePath,
      `${JSON.stringify(buildBundledLockfile(inventory), null, 2)}\n`,
      "utf8"
    );
    run(osvScanner, [
      "scan",
      "--lockfile",
      bundledLockfilePath,
      ...(existsSync(bundledConfigPath) ? ["--config", bundledConfigPath] : []),
    ]);
  } finally {
    rmSync(tempDir, { recursive: true, force: true });
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(path.resolve(process.argv[1])).href) {
  await runRepositoryOsvScan();
}
