import { deepStrictEqual, ok, strictEqual } from "node:assert";
import { execFileSync } from "node:child_process";
import { copyFileSync, mkdirSync, readFileSync, rmSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { SourceMapConsumer, type RawSourceMap } from "source-map";
import { runGeneratedTypeScriptMatrix } from "./toolchains.js";

// A Haxe local must not hide an import binding of its own module. See
// tests/import-local-collision/README.md for the cases and the naming rule.

const scriptRoot = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = path.resolve(scriptRoot, "../..");
const fixtureRoot = path.join(repoRoot, "tests/import-local-collision");
// Reviewed by hand from store-module.js and ImportCollision.hx; Genes does not
// produce this value.
const expectedTranscript =
  "s-1|LL!|outer:L|La|Lb|plain|Linner|L|otherx|Lx|Ly|Lx|D|localx"
    + "|outer:D|closure:D|value:G|D|both:D|plain|Dinner";

function run(command: string, args: ReadonlyArray<string>): void {
  execFileSync(command, [...args], { cwd: repoRoot, stdio: "inherit" });
}

function read(relativeFile: string): string {
  return readFileSync(path.join(fixtureRoot, relativeFile), "utf8");
}

/** Places the ESM stand-in next to one generated `ImportCollision` module. */
function installStoreModule(relativeDirectory: string,
    withDeclaration: boolean): void {
  const target = path.join(fixtureRoot, relativeDirectory);
  mkdirSync(target, { recursive: true });
  const files = withDeclaration
    ? ["store-module.js", "store-module.d.ts"]
    : ["store-module.js"];
  for (const file of files)
    copyFileSync(path.join(fixtureRoot, "support", file),
      path.join(target, file));
}

function transcript(relativeFile: string): string {
  return execFileSync(process.execPath, [path.join(fixtureRoot, relativeFile)], {
    cwd: repoRoot,
    encoding: "utf8"
  }).trim();
}

function sourceLine(source: string, needle: string): number {
  const offset = source.indexOf(needle);
  ok(offset !== -1, `source contains ${needle}`);
  return source.slice(0, offset).split("\n").length;
}

function generatedPoint(
  source: string,
  needle: string
): { line: number; column: number } {
  const offset = source.indexOf(needle);
  ok(offset !== -1, `generated source contains ${needle}`);
  const lines = source.slice(0, offset).split("\n");
  return { line: lines.length, column: lines.at(-1)?.length ?? 0 };
}

rmSync(path.join(fixtureRoot, "out"), { recursive: true, force: true });
run("haxe", ["tests/import-local-collision/build-ts.hxml"]);
installStoreModule("out/ts/src-gen/importlocal", true);
runGeneratedTypeScriptMatrix(
  "tests/import-local-collision/tsconfig.generated.json"
);
installStoreModule("out/ts/dist/importlocal", false);
run("haxe", ["tests/import-local-collision/build-classic.hxml"]);
installStoreModule("out/classic/importlocal", false);

deepStrictEqual(
  [
    transcript("out/ts/dist/index.js"),
    transcript("out/classic/index.js")
  ],
  [expectedTranscript, expectedTranscript],
  "TypeScript and classic JavaScript reach the imports instead of a local in its temporal dead zone"
);

type Profile = {
  readonly file: string;
  readonly map: string;
  readonly direct: string;
  readonly directValue: string;
  readonly type: (name: string) => string;
};

const profiles: ReadonlyArray<Profile> = [
  {
    file: "out/ts/src-gen/importlocal/ImportCollision.ts",
    map: "out/ts/src-gen/importlocal/ImportCollision.ts.map",
    direct: "out/ts/src-gen/importlocal/Direct.ts",
    directValue: "out/ts/src-gen/importlocal/DirectValue.ts",
    type: (name) => `: ${name}`
  },
  {
    file: "out/classic/importlocal/ImportCollision.js",
    map: "out/classic/importlocal/ImportCollision.js.map",
    direct: "out/classic/importlocal/Direct.js",
    directValue: "out/classic/importlocal/DirectValue.js",
    type: () => ""
  }
];

const haxeSource = read("src/importlocal/ImportCollision.hx");

for (const profile of profiles) {
  const source = read(profile.file);
  const declare = (name: string, type: string, value: string) =>
    `const ${name}${profile.type(type)} = ${value};`;

  ok(
    source.startsWith('import {jar, label} from "./store-module.js"\n'),
    `${profile.file} keeps the package's export names in one unaliased import`
  );
  for (const [name, type, value] of [
    // read(): the async local and its own initializer.
    ["jar_1", "Jar", "await jar()"],
    // nested(): the outer local, then the closure's own local.
    ["label_1", "string", "label()"],
    ["label_1", "string", 'label() + "!"'],
    // closureOnly(): the import is read only by the closure.
    ["label_1", "string", '"outer:"'],
    // several(): two colliding locals of one function.
    ["label_1", "string", 'label() + "a"'],
    ["label_2", "string", 'label() + "b"'],
    // Negative controls keep the Haxe name.
    ["label", "string", '"plain"'],
    ["label", "string", '"inner"'],
    // laterSuffix(), earlierSuffix(), closureSuffix(), enclosingSuffix():
    // the rename skips `label_1`, which another local of the same member
    // function declares, and that local keeps its Haxe name.
    ["label_2", "string", '"other"'],
    ["label_1", "string", '"x"'],
    ["label_2", "string", "label()"],
    ["label_1", "string", '"y"']
  ] as const)
    ok(
      source.includes(declare(name, type, value)),
      `${profile.file} declares ${declare(name, type, value)}`
    );
  strictEqual(
    source.split("return label_2 + label_1;").length - 1,
    4,
    `${profile.file} reads both the renamed local and the authored label_1`
  );
  const direct = read(profile.direct);
  ok(
    direct.includes(declare("direct_2", "string", '"local"'))
      && direct.includes(declare("direct_1", "string", '"x"'))
      && direct.includes("return direct_2 + direct_1;"),
    `${profile.direct} renames a local named like a same-module function past an authored suffix`
  );
  for (const [name, value] of [
    // closureOnly(), closureLocal(): only a closure calls the same-module
    // function that the local encloses.
    ["direct_1", '"outer:"'],
    ["direct_1", '"closure:"'],
    // directAndClosure(): the function reads `direct` itself and from a
    // closure.
    ["direct_1", '"both:"'],
    // noRead() and siblingLocal() are negative controls.
    ["direct", '"plain"'],
    ["direct", '"inner"']
  ] as const)
    ok(
      direct.includes(declare(name, "string", value)),
      `${profile.direct} declares ${declare(name, "string", value)}`
    );
  strictEqual(
    direct.split("return direct_1 + inner();").length - 1,
    3,
    `${profile.direct} reads the renamed local beside the closure that calls direct()`
  );
  const directValue = read(profile.directValue);
  ok(
    directValue.includes(declare("greeting_1", "string", '"value:"'))
      && directValue.includes("return greeting_1 + inner();"),
    `${profile.directValue} renames a local that hides a module value read only by a closure`
  );
  ok(
    source.includes("return jar_1.get(\"session\");")
      && source.includes("return label();"),
    `${profile.file} reads the renamed local and the import separately`
  );
  // The class hxdoc quotes the broken form, so read code lines only.
  const code = source.split("\n")
    .filter((line) => !/^\s*(\*|\/)/.test(line));
  ok(
    !code.some((line) => /const (jar|label)(: \w+)? = (await )?\1\(/.test(line)),
    `${profile.file} has no local that hides the import it calls`
  );

  // The renamed local still maps to the Haxe declaration that created it.
  const map = new SourceMapConsumer(
    JSON.parse(read(profile.map)) as RawSourceMap
  );
  const original = map.originalPositionFor(
    generatedPoint(source, "jar_1")
  );
  ok(
    original.source?.endsWith("src/importlocal/ImportCollision.hx"),
    `${profile.map} maps the renamed local to the authored Haxe file`
  );
  strictEqual(
    original.line,
    sourceLine(haxeSource, "final jar = await(Store.jar());"),
    `${profile.map} maps the renamed local to its Haxe declaration line`
  );
}

process.stdout.write(
  "import-local-collision:ok "
    + "(TS5/6/7 + classic runtime + names + negatives + maps)\n"
);
