import { deepStrictEqual, match, ok } from "node:assert";
import {
  execFileSync,
  spawnSync,
  type ExecFileSyncOptions
} from "node:child_process";
import {
  cpSync,
  existsSync,
  mkdirSync,
  readFileSync,
  rmSync,
  writeFileSync
} from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { runDts2hxBridge } from "./dts2hx-bridge.js";
import { assertExportedSurfacePolicy } from "./exported-surface-policy.js";
import { runGeneratedTypeScriptMatrix } from "./toolchains.js";

const scriptDir = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = path.resolve(scriptDir, "../..");
const fixtureRoot = path.join(repoRoot, "tests/genes-ts/package-shapes");
const packageNames = [
  "genes-export-equals-fixture",
  "genes-namespace-secondary-fixture",
];
const expectedTranscript = {
  version: "fixture-1",
  label: "genes",
  closed: "closed:genes",
  secondaryLabel: "genes",
  secondaryClosed: "secondary:genes",
};

function run(
  command: string,
  args: ReadonlyArray<string>,
  options: ExecFileSyncOptions = {}
): void {
  execFileSync(command, [...args], {
    cwd: repoRoot,
    stdio: "inherit",
    ...options
  });
}

function capture(command: string, args: ReadonlyArray<string>): string {
  return execFileSync(command, [...args], {
    cwd: repoRoot,
    encoding: "utf8"
  });
}

/**
 * Installs the checked-in package declaration beside one generated profile.
 *
 * Why: the fixture must exercise real NodeNext package resolution and runtime
 * loading without downloading or depending on a mutable npm package.
 * What/How: copy the tiny `export =` package into the profile's isolated
 * `node_modules`; both TypeScript and Node then resolve the same package.json,
 * declarations, conditional exports, and runtime implementations.
 */
function installFixturePackage(profileRoot: string): void {
  for (const packageName of packageNames) {
    const destination = path.join(profileRoot, "node_modules", packageName);
    mkdirSync(path.dirname(destination), { recursive: true });
    cpSync(path.join(fixtureRoot, "packages", packageName), destination, {
      recursive: true
    });
  }
}

function parseTranscript(output: string, profile: string): unknown {
  const lines = output
    .split(/\r?\n/)
    .map((line) => line.trim())
    .filter((line) => line.length > 0);
  const last = lines.at(-1);
  if (last === undefined) {
    throw new Error(`${profile} produced no package-shape transcript`);
  }
  try {
    return JSON.parse(last);
  } catch (error: unknown) {
    const message = error instanceof Error ? error.message : String(error);
    throw new Error(`${profile} emitted invalid JSON: ${message}\n${output}`);
  }
}

function typeConsumer(importPath: string): string {
  return [
    `import {Main} from ${JSON.stringify(importPath)};`,
    'const host = new Main("genes");',
    "const label: string = host.driver.label;",
    "const closed: string = host.driver.close();",
    "const currentLabel: string = host.current().label;",
    "const processLabel: string = host.process.label;",
    "const processClosed: string = host.process.close();",
    "// @ts-expect-error the export-equals instance surface is closed and typed",
    "host.driver.nonexistentMember();",
    "// @ts-expect-error label is a string, not an unsafe or namespace-shaped value",
    "const invalid: number = host.driver.label;",
    "void label; void closed; void currentLabel; void processLabel; void processClosed; void invalid;",
    ""
  ].join("\n");
}

/** Proves invalid projection metadata stops compilation with a stable reason. */
function assertInvalidMetadataFailsClosed(): void {
  const outputPath = path.join(fixtureRoot, "out/invalid/index.ts");
  const result = spawnSync(
    "haxe",
    [
      "-lib", "genes-ts",
      "-cp", "tests/genes-ts/package-shapes/invalid",
      "-main", "MissingRequireMain",
      "-js", outputPath,
      "-D", "genes.ts",
      "-D", "no-deprecation-warnings",
      "-dce", "no"
    ],
    { cwd: repoRoot, encoding: "utf8" }
  );
  if (result.error !== undefined) {
    throw result.error;
  }
  ok(
    result.status !== 0,
    "invalid @:ts.instanceType metadata compiled successfully"
  );
  match(
    `${result.stdout}${result.stderr}`,
    /@:ts\.instanceType requires an external @:jsRequire binding/
  );
}

/**
 * Proves two emitted declarations sharing a name in one Haxe module fail with
 * `GENES-DUPLICATE-EMITTED-NAME-001` and publish no output in both profiles,
 * while extern declarations sharing `@:native` remain accepted (genes-802d).
 */
function assertDuplicateEmittedNamesFailClosed(): void {
  const duplicateCases: ReadonlyArray<{
    readonly id: string;
    readonly module: string;
    readonly emitted: string;
    readonly first: string;
    readonly second: string;
  }> = [
    {
      id: "duplicate_classes",
      module: "DuplicateEmittedNameMain",
      emitted: "Twin",
      first: "class `First`",
      second: "class `Second`"
    },
    {
      id: "native_clashes_declared",
      module: "DuplicateEmittedNameMain",
      emitted: "Twin",
      first: "class `DuplicateEmittedNameMain.Twin`",
      second: "class `Alias`"
    },
    {
      id: "duplicate_enums",
      module: "DuplicateEmittedNameMain",
      emitted: "SharedEnum",
      first: "enum `FirstEnum`",
      second: "enum `SecondEnum`"
    },
    {
      id: "class_and_enum",
      module: "DuplicateEmittedNameMain",
      emitted: "SharedKind",
      first: "class `KindClass`",
      second: "enum `KindEnum`"
    },
    {
      id: "class_and_typedef",
      module: "DuplicateEmittedNameMain",
      emitted: "SharedAlias",
      first: "class `AliasClass`",
      second: "typedef `DuplicateEmittedNameMain.SharedAlias`"
    },
    {
      id: "abstract_and_class",
      module: "DuplicateEmittedNameMain",
      emitted: "Counter",
      first: "abstract `DuplicateEmittedNameMain.Counter`",
      second: "class `CounterAlias`"
    },
    {
      id: "late_reachability",
      module: "DuplicateLateModule",
      emitted: "LateTwin",
      first: "class `LateFirst`",
      second: "class `LateSecond`"
    }
  ];

  for (const profile of ["ts", "classic"] as const) {
    for (const duplicate of duplicateCases) {
      const outDir = path.join(
        fixtureRoot,
        `out/invalid-duplicate-${profile}-${duplicate.id}`
      );
      const outputPath = path.join(
        outDir,
        profile === "ts" ? "index.ts" : "index.js"
      );
      const result = spawnSync(
        "haxe",
        [
          "-lib", "genes-ts",
          "-cp", "tests/genes-ts/package-shapes/invalid",
          "-main", "DuplicateEmittedNameMain",
          "-js", outputPath,
          ...(profile === "ts" ? ["-D", "genes.ts"] : ["-D", "dts"]),
          "-D", `duplicate_case=${duplicate.id}`,
          "-D", "no-deprecation-warnings",
          "-D", "js-es=6",
          "-dce", "full"
        ],
        { cwd: repoRoot, encoding: "utf8" }
      );
      if (result.error !== undefined) {
        throw result.error;
      }
      const combined = `${result.stdout}${result.stderr}`;
      ok(
        result.status !== 0,
        `${profile}/${duplicate.id} must fail with GENES-DUPLICATE-EMITTED-NAME-001\n${combined}`
      );
      ok(
        combined.includes("GENES-DUPLICATE-EMITTED-NAME-001"),
        `${profile}/${duplicate.id} missing GENES-DUPLICATE-EMITTED-NAME-001:\n${combined}`
      );
      ok(
        combined.includes(`Module \`${duplicate.module}\``)
          && combined.includes(`same name \`${duplicate.emitted}\``),
        `${profile}/${duplicate.id} missing module/name context:\n${combined}`
      );
      ok(
        combined.includes(duplicate.first) && combined.includes(duplicate.second),
        `${profile}/${duplicate.id} missing declaration labels (${duplicate.first}, ${duplicate.second}):\n${combined}`
      );
      ok(
        !existsSync(outDir),
        `${profile}/${duplicate.id} published output directory after failing`
      );
    }

    for (const allowedCase of [
      "extern_twins_allowed",
      "abstract_then_impl_named_class_allowed",
      "impl_named_class_then_abstract_allowed"
    ] as const) {
      const allowedOut = path.join(
        fixtureRoot,
        `out/allowed-${allowedCase}-${profile}`,
        profile === "ts" ? "index.ts" : "index.js"
      );
      const allowed = spawnSync(
        "haxe",
        [
          "-lib", "genes-ts",
          "-cp", "tests/genes-ts/package-shapes/invalid",
          "-main", "DuplicateEmittedNameMain",
          "-js", allowedOut,
          ...(profile === "ts" ? ["-D", "genes.ts"] : ["-D", "dts"]),
          "-D", `duplicate_case=${allowedCase}`,
          "-D", "no-deprecation-warnings",
          "-D", "js-es=6",
          "-dce", "full"
        ],
        { cwd: repoRoot, encoding: "utf8" }
      );
      if (allowed.error !== undefined) {
        throw allowed.error;
      }
      ok(
        allowed.status === 0,
        `${profile}/${allowedCase} must succeed:\n${allowed.stdout}${allowed.stderr}`
      );
    }
  }
}

rmSync(path.join(fixtureRoot, "out"), { recursive: true, force: true });
assertInvalidMetadataFailsClosed();
assertDuplicateEmittedNamesFailClosed();

run("haxe", ["tests/genes-ts/package-shapes/build-ts.hxml"]);
const tsRoot = path.join(fixtureRoot, "out/ts");
installFixturePackage(tsRoot);
writeFileSync(
  path.join(tsRoot, "src-gen/consumer.ts"),
  typeConsumer("./package_shapes/Main.js")
);

const generatedTs = readFileSync(
  path.join(tsRoot, "src-gen/package_shapes/Main.ts"),
  "utf8"
);
match(
  generatedTs,
  /import ExportEqualsConstructor from "genes-export-equals-fixture"/
);
match(
  generatedTs,
  /driver: InstanceType<typeof ExportEqualsConstructor>/
);
match(
  generatedTs,
  /current\(\): InstanceType<typeof ExportEqualsConstructor>/
);
match(
  generatedTs,
  /import type \{NamespaceProcess\} from "genes-namespace-secondary-fixture"/
);
match(generatedTs, /process: NamespaceProcess/);
ok(
  !/import type \* as NamespaceProcess\b/.test(generatedTs),
  "a module namespace leaked into the secondary extern's type position"
);
ok(
  !/driver: ExportEqualsConstructor(?:\W|$)/.test(generatedTs),
  "export-equals constructor value leaked into a direct TS instance type"
);

assertExportedSurfacePolicy({
  repoRoot,
  tsconfigPath: "tests/genes-ts/package-shapes/tsconfig.ts.json",
  ownershipInventories: [{
    outputRoot: "tests/genes-ts/package-shapes/out/ts/src-gen",
    outputIdentity: "index.ts",
    classifications: [
      {
        file: "genes/Register.ts",
        disposition: "runtime-boundary",
        reason: "Haxe's reflection registry intentionally contains heterogeneous host values."
      }
    ]
  }],
  scope: "genes-ts-export-equals-package-shape"
});
runGeneratedTypeScriptMatrix(
  "tests/genes-ts/package-shapes/tsconfig.ts.json"
);
deepStrictEqual(
  parseTranscript(
    capture("node", ["tests/genes-ts/package-shapes/out/ts/dist/index.js"]),
    "ts-strict"
  ),
  expectedTranscript
);

run("haxe", ["tests/genes-ts/package-shapes/build-classic.hxml"]);
const classicRoot = path.join(fixtureRoot, "out/classic");
installFixturePackage(classicRoot);
writeFileSync(
  path.join(classicRoot, "consumer.ts"),
  typeConsumer("./src-gen/package_shapes/Main.js")
);

const classicDeclaration = readFileSync(
  path.join(classicRoot, "src-gen/package_shapes/Main.d.ts"),
  "utf8"
);
match(
  classicDeclaration,
  /driver: InstanceType<typeof ExportEqualsConstructor>/
);
match(
  classicDeclaration,
  /current\(\): InstanceType<typeof ExportEqualsConstructor>/
);
match(
  classicDeclaration,
  /import \{NamespaceProcess\} from "genes-namespace-secondary-fixture"/
);
match(classicDeclaration, /process: NamespaceProcess/);
runGeneratedTypeScriptMatrix(
  "tests/genes-ts/package-shapes/tsconfig.classic-consumer.json",
  { emit: false }
);
deepStrictEqual(
  parseTranscript(
    capture("node", ["tests/genes-ts/package-shapes/out/classic/src-gen/index.js"]),
    "classic-esm"
  ),
  expectedTranscript
);

runDts2hxBridge({ repoRoot, fixtureRoot });

console.log(
  "Package-shape interop checks passed " +
  "(manual const/namespace CJS + dts2hx ESM/subpath/conditional/CJS bridge)."
);
