import { deepStrictEqual, ok, strictEqual } from "node:assert";
import { Buffer } from "node:buffer";
import { execFileSync, spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import {
  chmodSync,
  existsSync,
  mkdtempSync,
  mkdirSync,
  readFileSync,
  readdirSync,
  rmSync,
  statSync,
  symlinkSync,
  utimesSync,
  writeFileSync
} from "node:fs";
import { tmpdir } from "node:os";
import { fileURLToPath } from "node:url";
import path from "node:path";
import {
  OwnedHaxeCompilerServer,
  runBoundedProcess,
  selectedHaxeCompiler
} from "./compiler-server-lifecycle.js";

const scriptDir = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = path.resolve(scriptDir, "../..");
const fixtureRoot = path.join(repoRoot, "tests/output-transaction");
const writerFixtureRoot = path.join(repoRoot, "tests/writer");
const genesVersion = (
  JSON.parse(readFileSync(path.join(repoRoot, "haxelib.json"), "utf8")) as {
    readonly version: string;
  }
).version;

type Profile = {
  readonly id: "ts" | "classic";
  readonly hxml: string;
  readonly entrypoint: string;
  readonly implementation: string;
  readonly stale: ReadonlyArray<string>;
};

type OwnerScopeBuild = {
  readonly main: string;
  readonly output: string;
  readonly implementation: string;
  readonly genesTs: boolean;
};

type SourceSuffix = "ts" | "tsx" | "js" | "jsx" | "mjs";

const profiles: ReadonlyArray<Profile> = [
  {
    id: "ts",
    hxml: "tests/output-transaction/build-ts.hxml",
    entrypoint: "index.ts",
    implementation: "transaction/MarkerA.ts",
    stale: ["transaction/StaleMarker.ts", "transaction/StaleMarker.ts.map"]
  },
  {
    id: "classic",
    hxml: "tests/output-transaction/build-classic.hxml",
    entrypoint: "index.js",
    implementation: "transaction/MarkerA.js",
    stale: [
      "transaction/StaleMarker.js",
      "transaction/StaleMarker.js.map",
      "transaction/StaleMarker.d.ts",
      "transaction/StaleMarker.d.ts.map"
    ]
  }
];

/**
 * Runs a real compiler profile with optional private fault-injection defines.
 *
 * Why: a unit test of the filesystem helper cannot prove that every compiler
 * artifact actually uses it. These builds cover implementation modules,
 * source maps, TS support output, classic declarations, and the manifest.
 *
 * What/How: successful builds throw on any nonzero Haxe result. Expected
 * failures are captured separately so the harness can compare the complete
 * output tree before and after the compiler exits.
 */
function run(profile: Profile, defines: ReadonlyArray<string>): void {
  execFileSync("haxe", [
    profile.hxml,
    ...defines.flatMap((define) => ["-D", define])
  ], {
    cwd: repoRoot,
    stdio: "inherit"
  });
}

/** Returns the exact compiler arguments shared by owner-scope evidence. */
function ownerScopeBuildArgs(build: OwnerScopeBuild): string[] {
  return [
    "-lib",
    "genes-ts",
    "-cp",
    "tests/output-transaction/owner-src",
    "--main",
    build.main,
    "-js",
    build.output,
    ...(build.genesTs ? ["-D", "genes.ts"] : ["-D", "dts"]),
    "-D",
    "genes.unchanged_no_rewrite",
    "-D",
    "no-deprecation-warnings",
    "-D",
    "js-es=6",
    "-dce",
    "full",
    "-debug"
  ];
}

/** Builds one independently owned entrypoint into a shared output directory. */
function runOwnerScopeBuild(build: OwnerScopeBuild): void {
  execFileSync("haxe", ownerScopeBuildArgs(build), {
    cwd: repoRoot,
    stdio: "inherit"
  });
}

/** Runs an owner-scope build whose filesystem boundary must fail closed. */
function expectOwnerScopeFailure(
  build: OwnerScopeBuild,
  diagnostic: string
): void {
  const result = spawnSync("haxe", ownerScopeBuildArgs(build), {
    cwd: repoRoot,
    encoding: "utf8"
  });
  ok(result.status !== 0, `Expected ${build.output} to fail`);
  const output = `${result.stdout}${result.stderr}`;
  ok(
    output.includes(diagnostic),
    `Missing filesystem diagnostic ${diagnostic}\n${output}`
  );
}

function expectFailure(
  profile: Profile,
  defines: ReadonlyArray<string>,
  diagnostic: string
): void {
  const result = spawnSync("haxe", [
    profile.hxml,
    ...defines.flatMap((define) => ["-D", define])
  ], {
    cwd: repoRoot,
    encoding: "utf8"
  });
  ok(result.status !== 0, `${profile.id}: injected compiler failure succeeded`);
  const output = `${result.stdout}${result.stderr}`;
  ok(
    output.includes(diagnostic),
    `${profile.id}: missing injected diagnostic ${diagnostic}\n${output}`
  );
}

/** Executes the standalone buffered writer through the pinned Haxe compiler. */
function runBufferedWriter(file: string, payload: string): void {
  execFileSync("haxe", [
    "-cp",
    "src",
    "-cp",
    "tests/writer/src",
    "-D",
    "genes.unchanged_no_rewrite",
    "--run",
    "writerevidence.Main",
    file,
    payload
  ], {
    cwd: repoRoot,
    stdio: "inherit"
  });
}

/**
 * Proves the fallback writer catches comparison failures, not publication
 * failures, and keeps that boundary strongly typed in Haxe source.
 */
function assertBufferedWriterBoundary(): void {
  const writerSource = readFileSync(
    path.join(repoRoot, "src/genes/Writer.hx"),
    "utf8"
  );
  ok(
    !/catch\s*\([^)]*:\s*Dynamic\b/.test(writerSource),
    "Writer unchanged-file comparison must infer its exception type"
  );

  const outputRoot = path.join(writerFixtureRoot, "out");
  rmSync(outputRoot, { recursive: true, force: true });

  const output = path.join(outputRoot, "nested/artifact.txt");
  runBufferedWriter(output, "first");
  strictEqual(readFileSync(output, "utf8"), "first");

  const oldTime = new Date("2000-01-01T00:00:00.000Z");
  utimesSync(output, oldTime, oldTime);
  const unchangedTime = statSync(output).mtimeMs;
  runBufferedWriter(output, "first");
  strictEqual(
    statSync(output).mtimeMs,
    unchangedTime,
    "identical buffered output was rewritten"
  );

  runBufferedWriter(output, "second");
  strictEqual(readFileSync(output, "utf8"), "second");
  ok(
    statSync(output).mtimeMs > unchangedTime,
    "changed buffered output did not replace the old file"
  );

  // POSIX permissions provide a real comparison-read failure while leaving
  // the owner able to open the file for writing. Running the same payload then
  // distinguishes fallback publication from an accidental unchanged return.
  if (process.platform !== "win32" && process.getuid?.() !== 0) {
    writeFileSync(output, "comparison-fallback", "utf8");
    utimesSync(output, oldTime, oldTime);
    chmodSync(output, 0o200);
    try {
      runBufferedWriter(output, "comparison-fallback");
    } finally {
      chmodSync(output, 0o600);
    }
    strictEqual(readFileSync(output, "utf8"), "comparison-fallback");
    ok(
      statSync(output).mtimeMs > oldTime.getTime(),
      "comparison read failure did not fall through to publication"
    );
  }

  const blockingParent = path.join(outputRoot, "not-a-directory");
  writeFileSync(blockingParent, "user-owned-parent", "utf8");
  const failedWrite = spawnSync("haxe", [
    "-cp",
    "src",
    "-cp",
    "tests/writer/src",
    "-D",
    "genes.unchanged_no_rewrite",
    "--run",
    "writerevidence.Main",
    path.join(blockingParent, "artifact.txt"),
    "must-fail"
  ], {
    cwd: repoRoot,
    encoding: "utf8"
  });
  ok(failedWrite.status !== 0, "buffered writer swallowed a real write failure");
  strictEqual(readFileSync(blockingParent, "utf8"), "user-owned-parent");
}

function walkFiles(root: string): string[] {
  const files: string[] = [];
  function walk(directory: string): void {
    if (!existsSync(directory)) return;
    for (const entry of readdirSync(directory, { withFileTypes: true })) {
      const absolute = path.join(directory, entry.name);
      if (entry.isDirectory()) walk(absolute);
      else if (entry.isFile()) files.push(absolute);
    }
  }
  walk(root);
  return files.sort((left, right) => left.localeCompare(right));
}

/** Captures byte hashes, including the ownership manifest and user asset. */
function captureTree(root: string): Readonly<Record<string, string>> {
  const entries: Array<readonly [string, string]> = [];
  for (const absolute of walkFiles(root)) {
    const relative = path.relative(root, absolute).replaceAll("\\", "/");
    entries.push([
      relative,
      createHash("sha256").update(readFileSync(absolute)).digest("hex")
    ]);
  }
  return Object.fromEntries(entries);
}

/**
 * Proves every non-empty generated source has one canonical final newline.
 *
 * Maps and manifests are intentionally outside this contract. The compiler's
 * emitter writers own implementation and declaration source, including TSX,
 * JSX, MJS, and the synthetic module-function footer exercised below.
 */
function assertCanonicalSourceEofs(root: string, label: string): void {
  const sources = walkFiles(root).filter((absolute) =>
    /\.(?:[cm]?js|jsx|tsx?)$/.test(absolute)
  );
  ok(sources.length > 0, `${label}: no generated source artifacts found`);
  for (const absolute of sources) {
    const relative = path.relative(root, absolute).replaceAll("\\", "/");
    const content = readFileSync(absolute, "utf8");
    ok(content.length > 1, `${label}: empty source artifact: ${relative}`);
    ok(content.endsWith("\n"),
      `${label}: source has no final LF: ${relative}`);
    ok(!/[ \t\r\n]$/.test(content.slice(0, -1)),
      `${label}: source has trailing whitespace before its final LF: ${relative}`);
  }
}

/** Builds one map-free TS or classic source tree for exact EOF evidence. */
function runMapFreeSourceProfile(
  profile: Profile,
  suffix: SourceSuffix
): string {
  const outputRoot = path.join(
    fixtureRoot,
    "out",
    `eof-${suffix}-no-map`
  );
  const output = path.relative(
    repoRoot,
    path.join(outputRoot, `index.${suffix}`)
  ).replaceAll("\\", "/");
  execFileSync("haxe", [
    "-lib",
    "genes-ts",
    "-cp",
    "tests/output-transaction/src",
    "--main",
    "transaction.Main",
    "-js",
    output,
    "-D",
    profile.id === "ts" ? "genes.ts" : "dts",
    "-D",
    "genes.unchanged_no_rewrite",
    "-D",
    "no-deprecation-warnings",
    "-D",
    "js-es=6",
    "-dce",
    "full"
  ], {
    cwd: repoRoot,
    stdio: "inherit"
  });
  return outputRoot;
}

/**
 * Exercises extra emitter newlines without a later source-map footer.
 *
 * The ordinary transaction profiles cover map-enabled cold and warm builds.
 * These profiles keep the synthetic module-function footer at the physical
 * end of each source file, where the original blank-line defect appeared.
 */
function assertMapFreeSourceEofs(): void {
  for (const profile of profiles) {
    const suffixes: ReadonlyArray<SourceSuffix> = profile.id === "ts"
      ? ["ts", "tsx"]
      : ["js", "jsx", "mjs"];
    const warmSuffix: SourceSuffix = profile.id === "ts" ? "ts" : "js";
    for (const suffix of suffixes) {
      const outputRoot = path.join(
        fixtureRoot,
        "out",
        `eof-${suffix}-no-map`
      );
      rmSync(outputRoot, { recursive: true, force: true });
      runMapFreeSourceProfile(profile, suffix);
      assertCanonicalSourceEofs(outputRoot, `${suffix} no-map cold build`);

      const moduleSource = readFileSync(
        path.join(outputRoot, `transaction/CanonicalEof.${suffix}`),
        "utf8"
      );
      ok(moduleSource.includes("CanonicalEof_Fields_"),
        `${suffix}: reduced fixture did not emit the synthetic function footer`);
      ok(!walkFiles(outputRoot).some((absolute) => absolute.endsWith(".map")),
        `${suffix}: map-free profile emitted a source map`);

      // The ordinary TS and JS suffixes prove byte-stable warm publication.
      // Alternate suffixes use the same writer and need only prove their cold
      // source inventory because suffix selection is already tested elsewhere.
      if (suffix === warmSuffix) {
        const cold = captureTree(outputRoot);
        runMapFreeSourceProfile(profile, suffix);
        assertCanonicalSourceEofs(outputRoot, `${suffix} no-map warm build`);
        deepStrictEqual(
          captureTree(outputRoot),
          cold,
          `${suffix}: map-free warm build changed the output tree`
        );
      }
    }
  }
}

type OutputManifest = {
  readonly absolutePath: string;
  readonly owner: string;
  readonly paths: ReadonlyArray<string>;
};

const manifestHeader = "genes-output-manifest-v2";
const ownerPrefix = "owner-base64:";

function serializeManifest(
  owner: string,
  paths: ReadonlyArray<string>
): string {
  const encodedOwner = Buffer.from(owner, "utf8").toString("base64");
  return [manifestHeader, `${ownerPrefix}${encodedOwner}`, ...paths, ""].join("\n");
}

/** Reads every v2 owner without treating preserved legacy manifests as live. */
function outputManifests(outputRoot: string): OutputManifest[] {
  if (!existsSync(outputRoot)) return [];
  const result: OutputManifest[] = [];
  for (const entry of readdirSync(outputRoot).sort()) {
    if (!entry.startsWith(".genes-output-") || !entry.endsWith(".manifest")) {
      continue;
    }
    const absolutePath = path.join(outputRoot, entry);
    const lines = readFileSync(absolutePath, "utf8")
      .replaceAll("\r", "")
      .split("\n");
    if (lines[0] !== manifestHeader) continue;
    ok(
      lines[1]?.startsWith(ownerPrefix),
      `Missing exact owner identity in ${absolutePath}`
    );
    const owner = Buffer.from(lines[1].slice(ownerPrefix.length), "base64")
      .toString("utf8");
    result.push({
      absolutePath,
      owner,
      paths: lines.slice(2).filter((line) => line.length > 0)
    });
  }
  return result;
}

function outputManifest(outputRoot: string, owner: string): OutputManifest {
  const matches = outputManifests(outputRoot)
    .filter((manifest) => manifest.owner === owner);
  strictEqual(
    matches.length,
    1,
    `Expected one output manifest for ${owner}, found ${matches.length}`
  );
  return matches[0];
}

function manifestPaths(outputRoot: string, owner: string): ReadonlyArray<string> {
  return outputManifest(outputRoot, owner).paths;
}

function assertNoTransactionDebris(outputRoot: string): void {
  for (const absolute of walkFiles(outputRoot)) {
    const relative = path.relative(outputRoot, absolute).replaceAll("\\", "/");
    ok(!relative.split("/").some((segment) =>
      segment.startsWith(".genes-output-") && segment.endsWith(".stage")),
      `Transaction staging file leaked: ${relative}`);
  }
  const direct = existsSync(outputRoot)
    ? readdirSync(outputRoot)
    : [];
  ok(!direct.some((entry) =>
    entry.startsWith(".genes-output-") && entry.endsWith(".stage")),
    "Transaction staging directory leaked");
}

/**
 * Proves transaction identity is based on the exact configured entrypoint.
 *
 * Why: a readable stem alone maps punctuation variants to one owner and drops
 * the output extension. The second build can then treat the first build's
 * modules as stale even though the entrypoints are independent.
 *
 * What/How: each pair shares a directory but has disjoint source modules. We
 * build A, B, and A again, checking that neither owner changes or removes the
 * other's implementation. The first pair also leaves a legacy v1 manifest in
 * the exact lossy location; without an exact owner record, it must remain
 * untouched rather than being consumed as deletion authority.
 */
function assertIndependentEntrypointOwners(): void {
  const scopeRoot = path.join(fixtureRoot, "out/owner-scopes");
  rmSync(scopeRoot, { recursive: true, force: true });
  mkdirSync(scopeRoot, { recursive: true });

  const legacyManifest = path.join(
    scopeRoot,
    ".genes-output-entry_one.manifest"
  );
  const legacyOwned = path.join(scopeRoot, "legacy-owned.txt");
  const legacyManifestContents = [
    "genes-output-manifest-v1",
    "legacy-owned.txt",
    ""
  ].join("\n");
  writeFileSync(legacyManifest, legacyManifestContents, "utf8");
  writeFileSync(legacyOwned, "ambiguous-legacy-owner\n", "utf8");

  const punctuationPair: ReadonlyArray<OwnerScopeBuild> = [
    {
      main: "transactionowners.OwnerAt",
      output: "tests/output-transaction/out/owner-scopes/entry@one.ts",
      implementation: "transactionowners/OwnerAt.ts",
      genesTs: true
    },
    {
      main: "transactionowners.OwnerHash",
      output: "tests/output-transaction/out/owner-scopes/entry#one.ts",
      implementation: "transactionowners/OwnerHash.ts",
      genesTs: true
    }
  ];

  runOwnerScopeBuild(punctuationPair[0]);
  strictEqual(readFileSync(legacyManifest, "utf8"), legacyManifestContents);
  strictEqual(readFileSync(legacyOwned, "utf8"), "ambiguous-legacy-owner\n");
  runOwnerScopeBuild(punctuationPair[1]);
  deepStrictEqual(
    outputManifests(scopeRoot).map((manifest) => manifest.owner).sort(),
    ["entry#one.ts", "entry@one.ts"],
    "Punctuation-distinct entrypoints did not receive exact owner manifests"
  );
  for (const build of punctuationPair) {
    ok(
      existsSync(path.join(scopeRoot, build.implementation)),
      `Punctuation-colliding owner lost ${build.implementation}`
    );
  }
  const punctuationPublished = captureTree(scopeRoot);
  runOwnerScopeBuild(punctuationPair[0]);
  for (const build of punctuationPair) {
    ok(
      existsSync(path.join(scopeRoot, build.implementation)),
      `Punctuation-colliding rebuild lost ${build.implementation}`
    );
  }
  deepStrictEqual(
    captureTree(scopeRoot),
    punctuationPublished,
    "Rebuilding one punctuation-colliding owner changed the shared tree"
  );

  const extensionRoot = path.join(fixtureRoot, "out/extension-scopes");
  rmSync(extensionRoot, { recursive: true, force: true });
  const extensionPair: ReadonlyArray<OwnerScopeBuild> = [
    {
      main: "transactionowners.OwnerAt",
      output: "tests/output-transaction/out/extension-scopes/index.ts",
      implementation: "transactionowners/OwnerAt.ts",
      genesTs: true
    },
    {
      main: "transactionowners.OwnerHash",
      output: "tests/output-transaction/out/extension-scopes/index.js",
      implementation: "transactionowners/OwnerHash.js",
      genesTs: false
    }
  ];
  runOwnerScopeBuild(extensionPair[0]);
  runOwnerScopeBuild(extensionPair[1]);
  deepStrictEqual(
    outputManifests(extensionRoot).map((manifest) => manifest.owner).sort(),
    ["index.js", "index.ts"],
    "Extension-distinct entrypoints did not receive exact owner manifests"
  );
  for (const build of extensionPair) {
    ok(
      existsSync(path.join(extensionRoot, build.implementation)),
      `Extension-distinct owner lost ${build.implementation}`
    );
  }
  const extensionPublished = captureTree(extensionRoot);
  runOwnerScopeBuild(extensionPair[0]);
  deepStrictEqual(
    captureTree(extensionRoot),
    extensionPublished,
    "Rebuilding one extension-distinct owner changed the shared tree"
  );
}

/**
 * Proves a preplanted symbolic link cannot redirect publication or cleanup.
 *
 * Why: lexical `..` checks keep authored paths inside the output directory,
 * but a directory entry inside that root can still point somewhere else. If
 * the compiler follows it, a normal build can overwrite a user file or its
 * deterministic stage cleanup can recursively delete an unrelated directory.
 *
 * What/How: on POSIX hosts, one probe links a generated package directory to
 * an external casualty and a second links the exact private stage directory.
 * Both builds must fail before publication, preserve the casualty bytes, and
 * leave only the unowned link in the output root. Windows junction behavior is
 * intentionally a separate platform experiment rather than an inferred claim.
 */
function assertSymlinkContainment(): void {
  if (process.platform === "win32") return;

  const casualtyRoot = mkdtempSync(
    path.join(tmpdir(), "genes-output-transaction-symlink-")
  );
  const targetRoot = path.join(fixtureRoot, "out/symlink-target");
  const stageRoot = path.join(fixtureRoot, "out/symlink-stage");
  const diagnostic = "Genes output path traverses a symbolic link";

  function buildFor(outputRoot: string): OwnerScopeBuild {
    const output = path.relative(
      repoRoot,
      path.join(outputRoot, "index.ts")
    ).replaceAll("\\", "/");
    return {
      main: "transactionowners.OwnerAt",
      output,
      implementation: "transactionowners/OwnerAt.ts",
      genesTs: true
    };
  }

  try {
    const targetCasualty = path.join(casualtyRoot, "target");
    const targetFile = path.join(targetCasualty, "OwnerAt.ts");
    mkdirSync(targetCasualty, { recursive: true });
    writeFileSync(targetFile, "user-owned-target\n", "utf8");
    mkdirSync(targetRoot, { recursive: true });
    symlinkSync(
      targetCasualty,
      path.join(targetRoot, "transactionowners"),
      "dir"
    );

    expectOwnerScopeFailure(buildFor(targetRoot), diagnostic);
    strictEqual(readFileSync(targetFile, "utf8"), "user-owned-target\n");
    deepStrictEqual(readdirSync(targetRoot).sort(), ["transactionowners"]);

    const stageCasualty = path.join(casualtyRoot, "stage");
    const stageFile = path.join(stageCasualty, "do-not-delete.txt");
    mkdirSync(stageCasualty, { recursive: true });
    writeFileSync(stageFile, "user-owned-stage\n", "utf8");
    mkdirSync(stageRoot, { recursive: true });

    const owner = "index.ts";
    const readableOwner = owner
      .replace(/[^A-Za-z0-9_.-]/g, "_")
      .slice(0, 48) || "output";
    const ownerDigest = createHash("sha256").update(owner).digest("hex");
    const stageName = `.genes-output-${readableOwner}-${ownerDigest}.stage`;
    symlinkSync(stageCasualty, path.join(stageRoot, stageName), "dir");

    expectOwnerScopeFailure(buildFor(stageRoot), diagnostic);
    strictEqual(readFileSync(stageFile, "utf8"), "user-owned-stage\n");
    deepStrictEqual(readdirSync(stageRoot).sort(), [stageName]);
  } finally {
    rmSync(targetRoot, { recursive: true, force: true });
    rmSync(stageRoot, { recursive: true, force: true });
    rmSync(casualtyRoot, { recursive: true, force: true });
  }
}

rmSync(path.join(fixtureRoot, "out"), { recursive: true, force: true });
assertBufferedWriterBoundary();

for (const profile of profiles) {
  const outputRoot = path.join(fixtureRoot, "out", profile.id);
  const userAsset = path.join(outputRoot, "assets/user-owned.txt");
  const unownedLegacyMap = profile.id === "ts"
    ? path.join(outputRoot, "StdTypes.ts.map")
    : null;
  const unownedLegacyMapContents = "user-owned-legacy-map\n";
  const initialDefines = ["output_transaction_include_stale"];

  // A historical compiler filename is not proof of compiler ownership. This
  // sentinel deliberately exists before the first manifest, so a successful
  // build must preserve it and must not claim it in the new manifest.
  if (unownedLegacyMap !== null) {
    mkdirSync(path.dirname(unownedLegacyMap), { recursive: true });
    writeFileSync(unownedLegacyMap, unownedLegacyMapContents, "utf8");
  }

  run(profile, initialDefines);
  assertCanonicalSourceEofs(outputRoot, `${profile.id} mapped cold build`);
  const initialManifest = outputManifest(outputRoot, profile.entrypoint);
  const exactManifestContents = readFileSync(initialManifest.absolutePath, "utf8");

  // The digest makes accidental collisions impractical, while this exact
  // record catches corruption, copied manifests, and implementation mistakes
  // before any owned path can be treated as stale.
  writeFileSync(
    initialManifest.absolutePath,
    serializeManifest(`wrong-${profile.entrypoint}`, initialManifest.paths),
    "utf8"
  );
  const mismatchedTree = captureTree(outputRoot);
  expectFailure(
    profile,
    initialDefines,
    "Genes output manifest owner does not match"
  );
  deepStrictEqual(
    captureTree(outputRoot),
    mismatchedTree,
    `${profile.id}: owner mismatch changed the prior tree`
  );
  writeFileSync(initialManifest.absolutePath, exactManifestContents, "utf8");

  if (unownedLegacyMap !== null) {
    strictEqual(
      readFileSync(unownedLegacyMap, "utf8"),
      unownedLegacyMapContents,
      "ts: first build deleted an unowned historical source-map filename"
    );
    ok(
      !manifestPaths(outputRoot, profile.entrypoint).includes("StdTypes.ts.map"),
      "ts: manifest claimed the unowned historical source map"
    );

    // Model an older Genes build that did affirmatively own this path. Once
    // ownership appears in a recognized manifest, ordinary stale cleanup—not
    // the filename—must remove it on the next successful publication.
    writeFileSync(unownedLegacyMap, "genes-owned-legacy-map\n", "utf8");
    const previousOwned = [
      ...manifestPaths(outputRoot, profile.entrypoint),
      "StdTypes.ts.map"
    ].sort((left, right) => left.localeCompare(right));
    writeFileSync(
      outputManifest(outputRoot, profile.entrypoint).absolutePath,
      serializeManifest(profile.entrypoint, previousOwned),
      "utf8"
    );
  }
  mkdirSync(path.dirname(userAsset), { recursive: true });
  writeFileSync(userAsset, `user-owned-${profile.id}\n`, "utf8");
  for (const relative of profile.stale)
    ok(existsSync(path.join(outputRoot, relative)),
      `${profile.id}: initial build did not create ${relative}`);

  const initial = captureTree(outputRoot);
  const failedVariant = [
    "output_transaction_include_stale",
    "output_transaction_v2"
  ];

  expectFailure(
    profile,
    [...failedVariant, "genes.output_transaction_test_fail_before_commit"],
    "Genes output transaction test failure before publication"
  );
  deepStrictEqual(
    captureTree(outputRoot),
    initial,
    `${profile.id}: pre-publication failure changed the prior tree`
  );
  assertNoTransactionDebris(outputRoot);

  expectFailure(
    profile,
    [...failedVariant, "genes.output_transaction_test_fail_during_commit"],
    "Genes output transaction test failure during publication"
  );
  deepStrictEqual(
    captureTree(outputRoot),
    initial,
    `${profile.id}: publication rollback did not restore the prior tree`
  );
  assertNoTransactionDebris(outputRoot);

  run(profile, ["output_transaction_v2"]);
  const implementation = readFileSync(
    path.join(outputRoot, profile.implementation),
    "utf8"
  );
  ok(implementation.includes("published-v2-a"),
    `${profile.id}: successful transaction did not publish v2`);
  for (const relative of profile.stale)
    ok(!existsSync(path.join(outputRoot, relative)),
      `${profile.id}: stale owned path survived: ${relative}`);
  if (unownedLegacyMap !== null)
    ok(!existsSync(unownedLegacyMap),
      "ts: prior manifest-owned historical source map survived");
  strictEqual(readFileSync(userAsset, "utf8"), `user-owned-${profile.id}\n`);
  const owned = manifestPaths(outputRoot, profile.entrypoint);
  ok(owned.includes(profile.implementation),
    `${profile.id}: manifest omitted ${profile.implementation}`);
  ok(!owned.some((relative) => relative.includes("StaleMarker")),
    `${profile.id}: manifest retained the stale module`);
  assertNoTransactionDebris(outputRoot);

  const published = captureTree(outputRoot);
  run(profile, ["output_transaction_v2"]);
  assertCanonicalSourceEofs(outputRoot, `${profile.id} mapped warm build`);
  deepStrictEqual(
    captureTree(outputRoot),
    published,
    `${profile.id}: identical rebuild changed the output tree`
  );
  assertNoTransactionDebris(outputRoot);
}

/**
 * Proves that changing an authored call signature or closed enum branch and
 * rebuilding into the same output root never returns success with stale bytes
 * (`genes-6h21`).
 *
 * Covers cold CLI, plain warm compiler server, and Stage 3 warm reuse across
 * TypeScript and classic JavaScript profiles while preserving:
 * - compiler diagnostics and complete rollback on broken intermediate edits,
 * - byte-equivalence with a clean output root after the fix,
 * - mtime preservation on unchanged sibling files under `-D genes.unchanged_no_rewrite`,
 * - overwrite of stale disk bytes even when the v2 ownership manifest exists
 *   and Stage 3 replays cached module output.
 */
async function assertSourceEditSameRootInvalidation(): Promise<void> {
  const compiler = selectedHaxeCompiler(repoRoot);
  const suiteRoot = path.join(fixtureRoot, "out/source-edit-invalidation");
  rmSync(suiteRoot, { recursive: true, force: true });
  mkdirSync(suiteRoot, { recursive: true });
  const timeoutMs = 120_000;
  // Anchor scripted edits in the past so every fixture file stays <= Date.now()
  // while advancing by two whole seconds per edit (Haxe 4.3.7 checks file
  // mtimes at one-second granularity on plain warm servers).
  const editBaseSeconds = Math.floor(Date.now() / 1000) - 3600;
  let editStep = 0;

  const writeSourceWithFreshMtime = (
    srcRoot: string,
    relative: string,
    content: string
  ): void => {
    const file = path.join(srcRoot, relative);
    mkdirSync(path.dirname(file), { recursive: true });
    writeFileSync(file, content, "utf8");
    editStep += 1;
    const nextSeconds = editBaseSeconds + editStep * 2;
    utimesSync(file, nextSeconds, nextSeconds);
  };

  const writeV1 = (srcRoot: string): void => {
    writeSourceWithFreshMtime(
      srcRoot,
      "inval/Item.hx",
      "package inval;\nenum Item {\n  Alpha(name: String);\n  Beta(count: Int);\n}\n"
    );
    writeSourceWithFreshMtime(
      srcRoot,
      "inval/Helper.hx",
      "package inval;\nclass Helper {\n  public static function project(a: String, b: Int): String {\n"
        + "    return a + ':' + b;\n  }\n}\n"
    );
    writeSourceWithFreshMtime(
      srcRoot,
      "inval/Stable.hx",
      "package inval;\nclass Stable {\n  public static function label(): String {\n"
        + "    return 'stable';\n  }\n}\n"
    );
    writeSourceWithFreshMtime(
      srcRoot,
      "inval/Main.hx",
      "package inval;\nclass Main {\n  static function render(item: Item): String {\n"
        + "    return switch (item) {\n"
        + "      case Alpha(n): Helper.project(n, 1);\n"
        + "      case Beta(c): Helper.project('b', c);\n"
        + "    };\n  }\n"
        + "  static function main() {\n"
        + "    trace(render(Alpha('ok')) + ':' + Stable.label());\n  }\n}\n"
    );
  };

  const writeV2BrokenEnum = (srcRoot: string): void => {
    writeSourceWithFreshMtime(
      srcRoot,
      "inval/Item.hx",
      "package inval;\nenum Item {\n  Alpha(name: String);\n  Beta(count: Int);\n  Gamma(flag: Bool);\n}\n"
    );
  };

  const writeV2BrokenArity = (srcRoot: string): void => {
    writeSourceWithFreshMtime(
      srcRoot,
      "inval/Helper.hx",
      "package inval;\nclass Helper {\n  public static function project(a: String, b: Int, tag: String): String {\n"
        + "    return a + ':' + b + ':' + tag;\n  }\n}\n"
    );
  };

  const writeV2FixedMain = (srcRoot: string): void => {
    writeSourceWithFreshMtime(
      srcRoot,
      "inval/Main.hx",
      "package inval;\nclass Main {\n  static function render(item: Item): String {\n"
        + "    return switch (item) {\n"
        + "      case Alpha(n): Helper.project(n, 1, 'a');\n"
        + "      case Beta(c): Helper.project('b', c, 'b');\n"
        + "      case Gamma(f): Helper.project('g', f ? 1 : 0, 'g');\n"
        + "    };\n  }\n"
        + "  static function main() {\n"
        + "    trace(render(Gamma(true)) + ':' + Stable.label());\n  }\n}\n"
    );
  };

  const writeV3OptionalParamHelper = (srcRoot: string): void => {
    writeSourceWithFreshMtime(
      srcRoot,
      "inval/Helper.hx",
      "package inval;\nclass Helper {\n  public static function project(a: String, b: Int, tag: String, suffix: String = 'v3'): String {\n"
        + "    return a + ':' + b + ':' + tag + ':' + suffix;\n  }\n}\n"
    );
  };

  const baseProgramArgs = (
    srcRoot: string,
    outDir: string,
    profileId: "ts" | "classic"
  ): string[] => [
    "-cp",
    path.join(repoRoot, "src"),
    "-lib",
    "helder.set",
    "-D",
    `genes-ts=${genesVersion}`,
    "--macro",
    'haxe.macro.Compiler.nullSafety("genes", Loose, true)',
    "--macro",
    "genes.Generator.use()",
    "--macro",
    "genes.js.Async.enable()",
    "--macro",
    "genes.react.InlineMarkup.enable()",
    "--macro",
    "genes.react.ReactDiagnosticsMacro.install()",
    "--macro",
    "addMetadata('@:genes.disableNativeAccessors', 'haxe.Exception')",
    "-cp",
    srcRoot,
    "--main",
    "inval.Main",
    "-js",
    path.join(outDir, profileId === "ts" ? "index.ts" : "index.js"),
    ...(profileId === "ts" ? ["-D", "genes.ts"] : ["-D", "dts"]),
    "-D",
    "genes.unchanged_no_rewrite",
    "-D",
    "no-deprecation-warnings",
    "-D",
    "js-es=6",
    "-dce",
    "full"
  ];

  const inspectV2GeneratedOutput = (
    outDir: string,
    profileId: "ts" | "classic",
    label: string
  ): void => {
    const ext = profileId === "ts" ? "ts" : "js";
    const helperText = readFileSync(path.join(outDir, `inval/Helper.${ext}`), "utf8");
    const mainText = readFileSync(path.join(outDir, `inval/Main.${ext}`), "utf8");
    const itemText = readFileSync(path.join(outDir, `inval/Item.${ext}`), "utf8");
    ok(helperText.includes("tag"), `${label}: Helper.${ext} missing 3rd parameter 'tag'\n${helperText}`);
    ok(
      /Helper\.project\([^;]*,\s*["']g["']\)/.test(mainText),
      `${label}: Main.${ext} missing updated 3-arg Helper.project call\n${mainText}`
    );
    ok(
      mainText.includes("Item.Gamma"),
      `${label}: Main.${ext} missing Item.Gamma construction\n${mainText}`
    );
    ok(itemText.includes("Gamma"), `${label}: Item.${ext} missing Gamma constructor\n${itemText}`);
  };

  type LifecycleMode = "cold" | "warm-plain" | "warm-reuse";
  const cases: ReadonlyArray<{ readonly mode: LifecycleMode; readonly profileId: "ts" | "classic" }> = [
    { mode: "cold", profileId: "ts" },
    { mode: "cold", profileId: "classic" },
    { mode: "warm-plain", profileId: "ts" },
    { mode: "warm-plain", profileId: "classic" },
    { mode: "warm-reuse", profileId: "ts" }
  ];

  const server = await OwnedHaxeCompilerServer.start(repoRoot, compiler);
  try {
    for (const testCase of cases) {
      const label = `${testCase.mode}/${testCase.profileId}`;
      const caseRoot = path.join(suiteRoot, `${testCase.mode}-${testCase.profileId}`);
      const srcRoot = path.join(caseRoot, "src");
      const sameOut = path.join(caseRoot, "out-same");
      const cleanOut = path.join(caseRoot, "out-clean");
      const descriptor = path.join(caseRoot, "request.json");
      mkdirSync(caseRoot, { recursive: true });
      if (testCase.mode === "warm-reuse") {
        writeFileSync(
          descriptor,
          `${JSON.stringify({
            format: 1,
            programDigest: `6h21-${testCase.mode}-${testCase.profileId}`,
            kind: "full",
            afterTyping: "reuse",
            generation: "reuse"
          })}\n`,
          "utf8"
        );
      }

      const compileStep = async (outDir: string, stepLabel: string) => {
        const args = baseProgramArgs(srcRoot, outDir, testCase.profileId);
        if (testCase.mode === "cold") {
          return runBoundedProcess(compiler.binary, args, {
            cwd: repoRoot,
            timeoutMs,
            label: `${label} ${stepLabel}`
          });
        }
        const warmArgs = testCase.mode === "warm-reuse"
          ? [...args, "-D", `genes.dev_incremental=${descriptor}`]
          : args;
        return server.compile(warmArgs, `${label} ${stepLabel}`, timeoutMs, repoRoot);
      };

      // 1. Initial v1 build (2-arg Helper.project + 2-branch Item enum).
      writeV1(srcRoot);
      const v1 = await compileStep(sameOut, "v1");
      strictEqual(v1.code, 0, `${label} v1 failed\n${v1.stdout}\n${v1.stderr}`);
      const ext = testCase.profileId === "ts" ? "ts" : "js";
      const stableFile = path.join(sameOut, `inval/Stable.${ext}`);
      const stableDtsFile = testCase.profileId === "classic"
        ? path.join(sameOut, "inval/Stable.d.ts")
        : null;
      const mainFile = path.join(sameOut, `inval/Main.${ext}`);
      const v1MainBytes = readFileSync(mainFile, "utf8");
      const pinnedTime = new Date(Date.now() - 120_000);
      utimesSync(stableFile, pinnedTime, pinnedTime);
      const stableMtimeBefore = statSync(stableFile).mtimeMs;
      let stableDtsMtimeBefore: number | null = null;
      if (stableDtsFile !== null) {
        utimesSync(stableDtsFile, pinnedTime, pinnedTime);
        stableDtsMtimeBefore = statSync(stableDtsFile).mtimeMs;
      }
      const v1Tree = captureTree(sameOut);

      // 2. Add closed enum branch Gamma without updating switch -> must fail
      //    with Haxe's exhaustive-match diagnostic and roll back cleanly.
      writeV2BrokenEnum(srcRoot);
      const broken = await compileStep(sameOut, "v2-broken-enum");
      ok(broken.code !== 0, `${label}: broken enum build unexpectedly succeeded with stale output`);
      const brokenDiag = `${broken.stdout}\n${broken.stderr}`;
      ok(
        brokenDiag.includes("Unmatched patterns: Gamma"),
        `${label}: missing exhaustive-match diagnostic\n${brokenDiag}`
      );
      deepStrictEqual(
        captureTree(sameOut),
        v1Tree,
        `${label}: failed exhaustive-match compile mutated the prior output tree`
      );
      assertNoTransactionDebris(sameOut);

      // 2b. Change Helper.project arity (2 -> 3 args) while Main still passes
      //     2 args -> must fail with arity diagnostic and preserve rollback.
      writeV2BrokenArity(srcRoot);
      const brokenArity = await compileStep(sameOut, "v2-broken-arity");
      ok(brokenArity.code !== 0, `${label}: broken arity build unexpectedly succeeded with stale output`);
      const brokenArityDiag = `${brokenArity.stdout}\n${brokenArity.stderr}`;
      ok(
        brokenArityDiag.includes("Not enough arguments"),
        `${label}: missing arity diagnostic\n${brokenArityDiag}`
      );
      deepStrictEqual(
        captureTree(sameOut),
        v1Tree,
        `${label}: failed arity compile mutated the prior output tree`
      );
      assertNoTransactionDebris(sameOut);

      // 3. Update Main's switch and 3-arg call sites, then recompile to the
      //    SAME output root (keeping the existing ownership manifest).
      writeV2FixedMain(srcRoot);
      const v2 = await compileStep(sameOut, "v2-fixed");
      strictEqual(v2.code, 0, `${label} v2-fixed failed\n${v2.stdout}\n${v2.stderr}`);
      assertNoTransactionDebris(sameOut);
      assertCanonicalSourceEofs(sameOut, `${label} v2-fixed`);
      inspectV2GeneratedOutput(sameOut, testCase.profileId, `${label} v2-fixed`);
      strictEqual(
        statSync(stableFile).mtimeMs,
        stableMtimeBefore,
        `${label}: unchanged sibling file was rewritten under -D genes.unchanged_no_rewrite`
      );
      if (stableDtsFile !== null && stableDtsMtimeBefore !== null) {
        strictEqual(
          statSync(stableDtsFile).mtimeMs,
          stableDtsMtimeBefore,
          `${label}: unchanged sibling Stable.d.ts was rewritten under -D genes.unchanged_no_rewrite`
        );
      }
      if (testCase.mode === "warm-reuse") {
        const reportPath = `${descriptor}.report.json`;
        ok(existsSync(reportPath), `${label}: missing Stage 3 generation report ${reportPath}`);
        const v2Report = JSON.parse(readFileSync(reportPath, "utf8")) as {
          readonly result: string;
          readonly modules: ReadonlyArray<{ readonly module: string; readonly state: string }>;
        };
        const stateOf = (moduleName: string): string | undefined =>
          v2Report.modules.find((entry) => entry.module === moduleName)?.state;
        strictEqual(
          v2Report.result,
          "incremental",
          `${label}: expected Stage 3 incremental result on v2-fixed`
        );
        for (const editedModule of ["inval.Item", "inval.Helper", "inval.Main"]) {
          strictEqual(
            stateOf(editedModule),
            "dirty",
            `${label}: expected ${editedModule} to be rebuilt (dirty) on v2-fixed, got ${stateOf(editedModule)}`
          );
        }
        strictEqual(
          stateOf("inval.Stable"),
          "replayed",
          `${label}: expected untouched inval.Stable to replay on v2-fixed, got ${stateOf("inval.Stable")}`
        );
      }

      // 4. Clean build comparison: same-root output must be byte-equivalent.
      const clean = await runBoundedProcess(
        compiler.binary,
        baseProgramArgs(srcRoot, cleanOut, testCase.profileId),
        { cwd: repoRoot, timeoutMs, label: `${label} v2-clean` }
      );
      strictEqual(clean.code, 0, `${label} v2-clean failed\n${clean.stdout}\n${clean.stderr}`);
      const cleanTree = captureTree(cleanOut);
      deepStrictEqual(
        captureTree(sameOut),
        cleanTree,
        `${label}: same-root rebuild differs from clean build`
      );

      // 4b. Backwards-compatible callee signature edit (adding an optional
      //     default parameter to Helper.project without touching Main.hx) must
      //     update Helper and match a clean build on the same output root.
      writeV3OptionalParamHelper(srcRoot);
      const v3 = await compileStep(sameOut, "v3-optional-param-helper");
      strictEqual(v3.code, 0, `${label} v3-optional-param-helper failed\n${v3.stdout}\n${v3.stderr}`);
      const cleanOutV3 = path.join(caseRoot, "out-clean-v3");
      const cleanV3 = await runBoundedProcess(
        compiler.binary,
        baseProgramArgs(srcRoot, cleanOutV3, testCase.profileId),
        { cwd: repoRoot, timeoutMs, label: `${label} v3-clean` }
      );
      strictEqual(cleanV3.code, 0, `${label} v3-clean failed\n${cleanV3.stdout}\n${cleanV3.stderr}`);
      const cleanV3Tree = captureTree(cleanOutV3);
      deepStrictEqual(
        captureTree(sameOut),
        cleanV3Tree,
        `${label}: transitive optional-param edit diverged from clean build`
      );
      ok(
        readFileSync(path.join(sameOut, `inval/Helper.${ext}`), "utf8").includes("v3"),
        `${label}: Helper.${ext} missing v3 optional parameter default`
      );
      if (testCase.mode === "warm-reuse") {
        const reportPath = `${descriptor}.report.json`;
        const v3Report = JSON.parse(readFileSync(reportPath, "utf8")) as {
          readonly result: string;
          readonly modules: ReadonlyArray<{ readonly module: string; readonly state: string }>;
        };
        const stateOf = (moduleName: string): string | undefined =>
          v3Report.modules.find((entry) => entry.module === moduleName)?.state;
        strictEqual(
          stateOf("inval.Helper"),
          "dirty",
          `${label}: expected inval.Helper to be rebuilt (dirty) on v3 edit`
        );
        strictEqual(
          stateOf("inval.Main"),
          "dirty",
          `${label}: expected dependent inval.Main to be rebuilt (dirty) when Helper signature changed`
        );
        strictEqual(
          stateOf("inval.Stable"),
          "replayed",
          `${label}: expected untouched inval.Stable to replay on v3 edit`
        );
      }

      // 5. Externally revert Main on disk to stale v1 bytes while keeping the
      //    manifest and warm cache intact; recompiling must restore current v3
      //    bytes rather than trusting the existing manifest or cached files.
      writeFileSync(mainFile, v1MainBytes, "utf8");
      const restored = await compileStep(sameOut, "v3-after-stale-disk-overwrite");
      strictEqual(
        restored.code,
        0,
        `${label} v3-after-stale-disk-overwrite failed\n${restored.stdout}\n${restored.stderr}`
      );
      if (testCase.mode === "warm-reuse") {
        const reportPath = `${descriptor}.report.json`;
        ok(existsSync(reportPath), `${label}: missing Stage 3 generation report ${reportPath}`);
        const report = JSON.parse(readFileSync(reportPath, "utf8")) as {
          readonly result: string;
          readonly modules: ReadonlyArray<{ readonly module: string; readonly state: string }>;
        };
        strictEqual(
          report.result,
          "incremental",
          `${label}: expected Stage 3 incremental replay on stale-disk overwrite`
        );
        ok(
          report.modules.some((entry) => entry.module === "inval.Main" && entry.state === "replayed"),
          `${label}: expected inval.Main to replay from Stage 3 cache while OutputTransaction restored disk bytes`
        );
      }
      deepStrictEqual(
        captureTree(sameOut),
        cleanV3Tree,
        `${label}: stale on-disk bytes survived rebuild when ownership manifest remained`
      );

      // 6. Second unchanged rebuild preserves bytes and unchanged-file mtime.
      const repeated = await compileStep(sameOut, "v3-repeat");
      strictEqual(repeated.code, 0, `${label} v3-repeat failed\n${repeated.stdout}\n${repeated.stderr}`);
      deepStrictEqual(
        captureTree(sameOut),
        cleanV3Tree,
        `${label}: repeated unchanged rebuild diverged`
      );
      strictEqual(
        statSync(stableFile).mtimeMs,
        stableMtimeBefore,
        `${label}: repeated unchanged rebuild rewrote unchanged sibling file`
      );
      if (stableDtsFile !== null && stableDtsMtimeBefore !== null) {
        strictEqual(
          statSync(stableDtsFile).mtimeMs,
          stableDtsMtimeBefore,
          `${label}: repeated unchanged rebuild rewrote unchanged sibling Stable.d.ts`
        );
      }
    }
  } finally {
    await server.stop();
    rmSync(suiteRoot, { recursive: true, force: true });
  }
}

assertMapFreeSourceEofs();
assertIndependentEntrypointOwners();
assertSymlinkContainment();
await assertSourceEditSameRootInvalidation();

console.log("output-transaction:ok (canonical source EOFs + exact owners + writer boundary + TS/classic rollback + stale ownership + POSIX symlink containment + cold/warm source-edit invalidation)");
