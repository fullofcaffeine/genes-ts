import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { readFileSync, rmSync } from "node:fs";
import { fileURLToPath } from "node:url";
import path from "node:path";
import { runTypeScriptMatrix } from "../toolchains.mjs";

const fixture = path.dirname(fileURLToPath(import.meta.url));
const root = path.resolve(fixture, "../../../..");
const relative = path.relative(root, fixture);
const run = (command, args) =>
  execFileSync(command, args, { cwd: root, encoding: "utf8" });

rmSync(path.join(fixture, "out"), { recursive: true, force: true });
run("haxe", [`${relative}/build-ts.hxml`]);
runTypeScriptMatrix(["-p", `${relative}/tsconfig.json`]);
const source = readFileSync(path.join(fixture, "out/typescript/BrowserValueProbe.ts"), "utf8");
/** The types that the output states for the browser values of one method. */
const stated = (name) => {
  const start = source.search(new RegExp(`static ${name}\\(`));
  assert.notEqual(start, -1, `${name} is in the output`);
  const text = source.slice(start, source.indexOf("\n\t}\n", start));
  return [...text.matchAll(/unsafeCast<(.*?)>\(/g)].map((match) => match[1]);
};
const context = "CanvasRenderingContext2D";
for (const name of ["member", "local", "returned", "argument", "writtenCast", "writtenType", "constructed", "branch", "parts", "elements", "later", "assignedMember"])
  assert.deepEqual(stated(name).slice(0, 1), [context], `${name} states the type of the context`);
for (const name of ["nullable", "assigned"])
  assert.deepEqual(stated(name), [`${context} | null`], `${name} keeps null`);
assert.deepEqual(stated("webgl2"), ["WebGL2RenderingContext"]);
for (const name of ["fileText", "fileLength", "twoCasts"])
  assert.deepEqual(stated(name), ["string"], `${name} states the type of the field`);
assert.deepEqual(stated("restArguments"), ["string", "string"], "each value of a rest parameter states the type of one");
for (const name of ["dynamicLocal", "anyResult", "nullableAny", "rawCode", "compared", "written", "typed"])
  assert.deepEqual(stated(name), [], `${name} needs no type`);

run("haxe", [`${relative}/build-classic.hxml`]);
const results = [`${relative}/out/runtime/out/typescript/index.js`, `${relative}/out/classic/index.js`]
  .map((file) => run(process.execPath, [file]).split(": ").slice(1).join(": ").trim());
const expected = "1x1 2x2 3x3 4x4 5x5, 8, true, red, green, blue, true, true, data, file, 4, 2, file, file, file, f";
assert.deepEqual(results, [expected, expected], "both outputs give the same results");
console.log("Browser values that Haxe types as Dynamic: strict TypeScript and both runtimes passed.");
