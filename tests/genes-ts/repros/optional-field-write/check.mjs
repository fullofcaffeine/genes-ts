import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { rmSync } from "node:fs";
import { fileURLToPath } from "node:url";
import path from "node:path";
import { runTypeScriptMatrix } from "../toolchains.mjs";

const fixture = path.dirname(fileURLToPath(import.meta.url));
const root = path.resolve(fixture, "../../../..");
const relative = path.relative(root, fixture);
const run = (command, args) =>
  execFileSync(command, args, { cwd: root, encoding: "utf8" });
const result = (file) =>
  run(process.execPath, [`${relative}/${file}`]).split(": ").slice(1).join(": ").trim().split(", ");

rmSync(path.join(fixture, "out"), { recursive: true, force: true });
run("haxe", [`${relative}/build-ts.hxml`]);
runTypeScriptMatrix(["-p", `${relative}/tsconfig.json`]);
run("haxe", [`${relative}/build-classic.hxml`]);

const missing = "color=undefined";
const expected = [missing, "color=new", missing, missing, "color=red", missing, "color=new", missing, missing,
  "color=old&size=undefined", "color=old&size=2", "color=old&line=undefined", "color=old&line=thin", "color=old",
  missing, missing, missing, "color=red", "color=new", "color=old&plain=null", "undefined"];
assert.deepEqual(result("out/runtime/index.js"), expected, "a marked field never stores null");
assert.equal(result("out/classic/index.js").length, expected.length, "the JavaScript output runs");
console.log("Writes to marked optional fields: strict TypeScript and both runtimes passed.");
