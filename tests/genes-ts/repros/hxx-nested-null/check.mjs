import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { readFileSync, rmSync } from "node:fs";
import { fileURLToPath, pathToFileURL } from "node:url";
import path from "node:path";
import { renderToStaticMarkup } from "react-dom/server";
import { runTypeScriptMatrix } from "../toolchains.mjs";

const fixture = path.dirname(fileURLToPath(import.meta.url));
const root = path.resolve(fixture, "../../../..");
const relative = path.relative(root, fixture);

rmSync(path.join(fixture, "out"), { recursive: true, force: true });
for (const profile of ["tsx", "classic"])
  execFileSync("haxe", [`${relative}/build-${profile}.hxml`], { cwd: root, stdio: "inherit" });

const source = readFileSync(path.join(fixture, "out/tsx/NestedNull.tsx"), "utf8");
assert.ok(source.includes('details={{"note": null, "ratio": 1.5}}'), "TSX keeps the authored object");
assert.ok(source.includes('"row": {"tip": null, "count": 1}'), "TSX keeps the nested object");

runTypeScriptMatrix(["-p", `${relative}/tsconfig.json`]);
for (const output of ["runtime", "classic"]) {
  const { NestedNull } = await import(pathToFileURL(path.join(fixture, "out", output, "NestedNull.js")).href);
  const html = (element) => renderToStaticMarkup(element);
  assert.equal(html(NestedNull.object()), "<p>no note 1.5</p>", output);
  assert.equal(html(NestedNull.deep()), "<p>n 2.5</p>", output);
  assert.equal(html(NestedNull.choice(false)), "<p>no note 2.5</p>", output);
  assert.equal(html(NestedNull.list()), "<p>no tip1 1</p>", output);
  assert.equal(html(NestedNull.mixedList()), "<p>no tip1,tip2 3</p>", output);
  assert.equal(html(NestedNull.slot()), "<p>label</p>", output);
  assert.equal(html(NestedNull.generic()), "<p>empty</p>", output);
  assert.equal(html(NestedNull.genericAround(1)), "<p>empty</p>", output);
  assert.equal(html(NestedNull.genericList()), "<p>2</p>", output);
  assert.equal(html(NestedNull.genericListAround(1)), "<p>2</p>", output);
}
console.log("HXX nested null: both outputs, strict TypeScript and rendered HTML passed.");
