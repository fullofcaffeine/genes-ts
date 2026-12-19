import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { readFileSync, rmSync } from "node:fs";
import { fileURLToPath } from "node:url";
import path from "node:path";
import sourceMap from "source-map";
import { runTypeScriptMatrix } from "../toolchains.mjs";

const fixture = path.dirname(fileURLToPath(import.meta.url));
const root = path.resolve(fixture, "../../../..");
const relative = path.relative(root, fixture);
const run = (command, args) =>
  execFileSync(command, args, { cwd: root, encoding: "utf8" });
const read = (file) => readFileSync(path.join(fixture, file), "utf8");
const lineOf = (text, needle) => {
  const offset = text.indexOf(needle);
  assert.notEqual(offset, -1, `the text contains ${needle}`);
  const before = text.slice(0, offset).split("\n");
  return { line: before.length, column: before.at(-1).length };
};

rmSync(path.join(fixture, "out"), { recursive: true, force: true });
run("haxe", [`${relative}/build-ts.hxml`]);
runTypeScriptMatrix(["-p", `${relative}/tsconfig.json`]);
run("haxe", [`${relative}/build-classic.hxml`]);

const authored = read("src/DynamicImportProbe.hx");
for (const output of ["out/typescript/DynamicImportProbe.tsx", "out/classic/DynamicImportProbe.js"]) {
  const source = read(output);
  for (const name of ["Shouter", "useTwoModules", "loadWords"])
    assert.match(source, new RegExp(`^(?:export )?function ${name}\\(`, "m"), `${output}: ${name} is a module function`);
  assert.doesNotMatch(source, /^import .*lazy\//m, `${output}: no module is loaded at the start`);
  assert.match(source, /import\("\.\/lazy\/Words\.js"\)/, `${output}: the module is loaded later`);

  const map = new sourceMap.SourceMapConsumer(JSON.parse(read(`${output}.map`)));
  for (const [generated, original] of [
    ['import("./lazy/Words.js").then', "Genes.dynamicImport(Words -> {"],
    ["Words.shout(props.text)", "Words.shout(props.text)"]
  ]) {
    const found = map.originalPositionFor(lineOf(source, generated));
    assert.equal(found.line, lineOf(authored, original).line, `${output}: ${generated} points to its Haxe line`);
  }
}

const results = ["runtime", "classic"].map((folder) =>
  run(process.execPath, [`${relative}/out/${folder}/index.js`]).split(": ").slice(1).join(": ").trim());
const expected = "<button>a</button> <p>b</p> A B4 C";
assert.deepEqual(results, [expected, expected], "both outputs load the modules");
console.log("Dynamic imports in React functions: strict TypeScript and both runtimes passed.");
