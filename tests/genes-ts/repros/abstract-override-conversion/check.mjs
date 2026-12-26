import assert from "node:assert/strict";
import { execFileSync, spawnSync } from "node:child_process";
import { readFileSync, rmSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { runTypeScriptMatrix } from "../toolchains.mjs";

// A value that enters an abstract with `@:ts.type` without a `cast` must be
// printed as it is, so that strict TypeScript checks it. An assertion belongs
// only to a `cast` of the author and to the constructor body of the abstract.

const fixture = path.dirname(fileURLToPath(import.meta.url));
const root = path.resolve(fixture, "../../../..");
const relative = path.relative(root, fixture);
const run = (command, args) =>
  execFileSync(command, args, { cwd: root, encoding: "utf8" });
const read = (file) => readFileSync(path.join(fixture, "out", file), "utf8");

/** The method in `source` that contains `offset`. */
const methodAt = (source, offset) =>
  [...source.slice(0, offset).matchAll(/^\tstatic (\w+)/gm)].at(-1)?.[1];
const assertedMethods = (source) =>
  [...source.matchAll(/unsafeCast</g)].map(({ index }) =>
    methodAt(source, index)
  );

rmSync(path.join(fixture, "out"), { recursive: true, force: true });
run("haxe", [`${relative}/build.hxml`]);

const conversions = read("typescript/Conversions.ts");
assert.deepEqual(
  assertedMethods(conversions),
  ["text", "typed", "call", "from", "unrelated", "once"],
  `Only a cast of the author may print an assertion:\n${conversions}`
);
assert.match(conversions, /return "\/x\/3";/);
assert.match(conversions, /Conversions\.metadata = \{"title": "Title", "robots": "noindex"\}/);
const hosted = read("typescript/Hosted.ts");
assert.match(hosted, /profile\("hours"\)/);
assert.deepEqual(
  assertedMethods(hosted),
  Array(6).fill("castFields"),
  `A field value may print an assertion only for a cast of the author:\n${hosted}`
);
assert.doesNotMatch(
  hosted,
  /unsafeCast<[^(]*\| null/,
  "The assertion of a present field value must not add null"
);
assert.deepEqual(
  assertedMethods(read("typescript/Types.ts")),
  ["_new", "checked", "unchecked", "of", "_new"],
  "Only constructor bodies and casts of the author may print an assertion"
);
runTypeScriptMatrix(["-p", `${relative}/tsconfig.json`]);

// Each method of WrongValues must have exactly one error.
run("haxe", [`${relative}/build-wrong.hxml`]);
const wrong = read("wrong/WrongValues.ts");
const lineStart = (line) =>
  wrong.split("\n").slice(0, line).join("\n").length;
for (const lane of ["legacyFloor", "apiBridge", "current"]) {
  const result = spawnSync(
    process.execPath,
    [
      "scripts/run-typescript.mjs",
      lane,
      "-p",
      `${relative}/tsconfig.wrong.json`,
      "--pretty",
      "false"
    ],
    { cwd: root, encoding: "utf8" }
  );
  const output = `${result.stdout}${result.stderr}`;
  const errors = [
    ...output.matchAll(/^(\S+)\((\d+),\d+\): error (TS\d+)/gm)
  ].map(([, file, line, code]) => [
    path.basename(file),
    methodAt(wrong, lineStart(Number(line))),
    code
  ]);
  assert.notEqual(result.status, 0, output);
  assert.deepEqual(
    errors,
    [
      ["constructed", "TS2322"],
      ["choice", "TS2322"],
      ["inlineMethod", "TS2322"],
      ["unproved", "TS2322"],
      ["generic", "TS2322"],
      ["argument", "TS2345"],
      ["level", "TS2322"],
      ["metadata", "TS2322"],
      ["host", "TS2769"],
      ["either", "TS2345"],
      ["field", "TS2322"],
      ["optionalField", "TS2322"],
      ["eitherField", "TS2322"]
    ].map(([method, code]) => ["WrongValues.ts", method, code]),
    `${lane} must reject each wrong value:\n${output}`
  );
}

run("haxe", [`${relative}/build-classic.hxml`]);
const typed = run(process.execPath, [
  `${relative}/out/runtime/out/typescript/index.js`
]);
const classic = run(process.execPath, [`${relative}/out/classic/index.js`]);
assert.equal(typed, classic, "Both output profiles must have the same values");
const observed = JSON.parse(typed);
assert.equal(observed.reads, 1, "A cast must evaluate its value once");
assert.equal(observed.same, true);
assert.deepEqual(observed.values, [
  "/x/1", "/x/2", "/x/3", "/x/yes", "/x/4", "/x/5", "/x/home",
  "a", "b", "c/end", "d", "e", "/x/1"
]);
console.log(
  "Abstract override conversions: plain values, author casts, rejected wrong values and both runtimes passed."
);
