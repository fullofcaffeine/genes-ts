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
  [
    "text",
    "typed",
    "commented",
    "typeChecked",
    "typeCheckedText",
    "typeCheckedGeneric",
    "typeCheckedTwice",
    "doubleParentheses",
    "innerParentheses",
    ...Array(6).fill(0).map((_, index) =>
      ["regexParenthesis", "regexQuote", "regexComment"][index >> 1]),
    "stringOverride",
    "choice",
    "inlineCall",
    "fromMacro",
    "call",
    "from",
    "unrelated",
    "once"
  ],
  `Only a cast of the author may print an assertion:\n${conversions}`
);
assert.match(conversions, /return "\/x\/3";/);
assert.match(conversions, /Conversions\.metadata = \{"title": "Title", "robots": "noindex"\}/);
assert.deepEqual(
  read("typescript/Started.ts").match(/Started\.\w+ = .*/g),
  [
    "Started.constructed = this1;",
    "Started.casted = Register.unsafeCast<`/x/${string}`>(\"authored\");"
  ]
);
const hosted = read("typescript/Hosted.ts");
assert.match(hosted, /profile\("hours"\)/);
assert.deepEqual(
  assertedMethods(hosted),
  ["client", "castArgument", ...Array(6).fill("castFields")],
  `A value may print an assertion only for a cast of the author:\n${hosted}`
);
assert.doesNotMatch(
  hosted,
  /unsafeCast<[^(]*\| null/,
  "The assertion of a present value must not add null"
);
assert.deepEqual(
  assertedMethods(read("typescript/Types.ts")),
  ["_new", "checked", "unchecked", "of", "_new"],
  "Only constructor bodies and casts of the author may print an assertion"
);
runTypeScriptMatrix(["-p", `${relative}/tsconfig.json`]);

// Each method of these modules must have exactly one error. The define keeps the
// source positions of inlined code, where Genes can read the word `cast` of a
// method that is not printed.
const expectedErrors = {
  "WrongValues.ts": [
    ["constructed", "TS2322"],
    ["choice", "TS2322"],
    ["inlineMethod", "TS2322"],
    ["unproved", "TS2322"],
    ["dynamicValue", "TS2322"],
    ["generic", "TS2322"],
    ["argument", "TS2345"],
    ["level", "TS2322"],
    ["metadata", "TS2322"],
    ["host", "TS2769"],
    ["either", "TS2345"],
    ["field", "TS2322"],
    ["optionalField", "TS2322"],
    ["eitherField", "TS2322"]
  ],
  "HiddenCasts.ts": [
    ["inlineFunction", "TS2322"],
    ["inlineMethod", "TS2322"],
    ["castReceiver", "TS2322"],
    ["checkedCast", "TS2322"],
    ["checkedCastInParentheses", "TS2322"],
    ["checkedChoice", "TS2322"],
    ["castToFromType", "TS2322"],
    ["castToFromTypeTwice", "TS2322"],
    ["valuePosition", "TS2322"],
    ["callPosition", "TS2322"]
  ]
};
const checkErrors = (lane, expected = expectedErrors, tree = "wrong") => {
  const result = spawnSync(
    process.execPath,
    [
      "scripts/run-typescript.mjs",
      lane,
      "-p",
      `${relative}/${tree === "wrong" ? "tsconfig.wrong" : "tsconfig"}.json`,
      "--noEmit",
      "--pretty",
      "false"
    ],
    { cwd: root, encoding: "utf8" }
  );
  const output = `${result.stdout}${result.stderr}`;
  const errors = Object.fromEntries(Object.keys(expected).map((name) => [name, []]));
  for (const [, file, line, code] of output.matchAll(
    /^(\S+)\((\d+),\d+\): error (TS\d+)/gm
  )) {
    const name = path.basename(file);
    assert.ok(name in errors, output);
    const source = read(`${tree}/${name}`);
    const offset = source.split("\n").slice(0, Number(line)).join("\n").length;
    errors[name].push([methodAt(source, offset), code]);
  }
  assert.notEqual(result.status, 0, output);
  assert.deepEqual(errors, expected, `${lane}:\n${output}`);
};
run("haxe", [
  `${relative}/build-wrong.hxml`,
  "-D",
  "keep-inline-positions"
]);
checkErrors("current");
// In correct code, the define only hides the cast that a macro wrote.
run("haxe", [`${relative}/build.hxml`, "-D", "keep-inline-positions"]);
checkErrors(
  "current",
  { "Conversions.ts": [["fromMacro", "TS2375"]] },
  "typescript"
);
run("haxe", [`${relative}/build-wrong.hxml`]);
for (const lane of ["legacyFloor", "apiBridge", "current"]) checkErrors(lane);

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
  "a", "b", "f", "i", "jx", "k", "l", "n", "o", "p", "q", "r", "s", "/x/start", "authored", "m", "/x/g", "h", "c/end", "d", "e", "/x/1"
]);
console.log(
  "Abstract override conversions: plain values, author casts, rejected wrong values and both runtimes passed."
);
