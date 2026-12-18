import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { readFileSync, rmSync } from "node:fs";
import { fileURLToPath } from "node:url";
import path from "node:path";
import { runTypeScriptMatrix } from "../toolchains.mjs";

const fixture = path.dirname(fileURLToPath(import.meta.url));
const root = path.resolve(fixture, "../../../..");
const relative = path.relative(root, fixture);
// The limit turns a compiler that does not finish into a failure.
const run = (command, args) =>
  execFileSync(command, args, { cwd: root, stdio: "inherit", timeout: 600_000 });
const read = file => readFileSync(path.join(fixture, "out", file), "utf8");

/** Returns one generated static method, so each check names its own path. */
function methodSource(text, name) {
  const start = text.search(new RegExp(`\\tstatic ${name}[(<]`));
  assert.ok(start >= 0, `Missing generated method ${name}`);
  const end = text.indexOf("\n\t}", start);
  assert.ok(end >= 0, `Missing end of generated method ${name}`);
  return text.slice(start, end);
}

rmSync(path.join(fixture, "out"), { recursive: true, force: true });
run("haxe", [`${relative}/build-ts.hxml`]);
run("haxe", [`${relative}/build-classic.hxml`]);
const source = read("typescript/ReadOnlyArrays.ts");
const declarations = read("classic/ReadOnlyArrays.d.ts");

// Both outputs print the same types. `readonly` binds less tightly than `[]`,
// so an inner read-only list needs parentheses.
for (const [profile, text] of [["TypeScript", source], ["classic", declarations]])
  for (const fragment of [
    "export type Names = readonly string[]",
    "items: readonly string[]",
    "nested: readonly (readonly number[])[]",
    "rows: (readonly number[])[]",
    "views: readonly number[][]",
    "maybe: readonly string[] | null",
    "sparse: readonly (string | null)[]",
    "callbacks: readonly ((value: number) => string)[]",
    "tagLists: (readonly string[])[]",
    "frozenTagLists: readonly (readonly string[])[]",
    "unknownLists: (readonly unknown[])[]",
    "static restTags(...lists: (readonly string[])[]): number",
    "static boundedSum<T extends readonly number[]>(values: T): number",
    "constructor(members: readonly string[])",
    "static first(values: readonly string[]): string",
    "static generic<T>(values: readonly T[]): T | null",
    // Control: an ordinary array keeps its type.
    "static append(values: string[]): string[]",
  ])
    assert.ok(text.includes(fragment), `${profile} output must contain ${fragment}`);

// Haxe inlines a read-only list onto the plain array that it wraps. That step
// stays an erased assertion, not a call.
for (const [method, fragments] of [
  ["loop", ["const _g1_1: number[] = (values as number[]);"]],
  ["iterator", ["new ArrayIterator((values as string[]))"]],
  ["viaLambda", ["Register.getIterator(values)"]],
  ["explicitCast", [
    "const writable: string[] = (values as string[]);",
    '(values as string[]).push("inline");',
    '(values as string[])[0] = "first";',
    "Register.bind((values as string[]), (values as string[]).push)",
  ]],
  ["explicitNestedCast", ["return (values as number[][]);"]],
  ["sameParameterName", [" as unknown as Lists)"]],
  ["nullableWrite", ['(values as string[]).push("nullable");']],
  // TypeScript rejects a direct assertion from these types, so `unknown` is between.
  ["boundedSum", ["(values as unknown as number[])"]],
  ["explicitPageCast", ["return (page as unknown as WritablePage);"]],
  ["explicitPageWrite", ['(page as unknown as WritablePage).rows.push("row");']],
  ["explicitSamePage", ["return (page as unknown as WritablePage) == other;"]],
  ["explicitBookCast", ["return (book as unknown as WritableBook);"]],
  ["explicitFunctionCast", ["return (map as unknown as ((arg0: number[]) => number[]));"]],
  ["explicitEitherCast", ["return (value as unknown as string[]);"]],
  ["explicitMapCast", ["(values as unknown as Map__1<string, number[]>)"]],
  ["explicitConditional", ["(((first) ? left : right) as string[])"]],
  ["explicitResizeAndInsert", [
    "(values as string[]).length = 1;",
    '(values as string[]).splice(0, 0, "inserted");',
  ]],
  ["explicitChoice", ["(mode == 0) ? (values as string[]) : []"]],
  ["explicitNestedWrites", [
    "(values as number[][])[0]!.push(4);",
    "(values as number[][])[0]![0] = 5;",
    "(values as number[][]).slice(0)",
  ]],
]) {
  const body = methodSource(source, method);
  for (const fragment of fragments)
    assert.ok(body.includes(fragment), `${method} must contain ${fragment}:\n${body}`);
}
// A `try` that is used as one value returns the cast from a small function.
assert.ok(source.includes("return (ReadOnlyArrays.SHARED as string[])"),
  "a cast inside a value block must keep its assertion");
// Reads that `readonly T[]` also offers need no assertion.
for (const method of ["first", "fromArray", "iterable", "members", "append", "methodValue", "isLeaf", "explicitTreeCast", "explicitGrowingCast"])
  assert.ok(!methodSource(source, method).includes(" as "),
    `${method} must not contain an assertion:\n${methodSource(source, method)}`);
assert.ok(!source.includes("unsafeCast<readonly"), "read-only lists need no runtime helper");

// The assertion can be the only place that names an imported element type.
assert.ok(read("typescript/DirectoryReader.ts").includes('import type {Member} from "./Member.js"'),
  "a type that only an assertion names must be imported");

// A cast to an object type prints the name of that type, not its fields.
const writer = read("typescript/DirectoryWriter.ts");
assert.ok(writer.includes("(Directory.frozen as unknown as WritableDirectory).items = [];"), writer);
assert.ok(!writer.includes("{Member}"), "a module that does not print Member must not import it");

// Reads print no assertion, so they must not import its type either.
assert.ok(!read("typescript/DirectorySize.ts").includes("import type"),
  "a module that only reads a list must not import its element type");

// Classic JavaScript has no types, so nothing may change there.
const classicLoop = methodSource(read("classic/ReadOnlyArrays.js"), "loop");
assert.match(classicLoop, /const _g1\w* = values;/, classicLoop);
assert.ok(!read("classic/genes/Register.js").includes("static isArray("),
  "the TypeScript guard must not reach the classic runtime");

runTypeScriptMatrix(["-p", `${relative}/tsconfig.json`]);
runTypeScriptMatrix(["-p", `${relative}/tsconfig.consumer.json`]);
runTypeScriptMatrix(["-p", `${relative}/tsconfig.classic-consumer.json`]);
run(process.execPath, [`${relative}/runtime.mjs`, `${relative}/out/runtime/out/typescript`]);
run(process.execPath, [`${relative}/runtime.mjs`, `${relative}/out/classic`]);
console.log("Read-only arrays: output shape, strict consumers and both runtimes passed.");
