import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { mkdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { fileURLToPath, pathToFileURL } from "node:url";
import path from "node:path";
import { renderToStaticMarkup } from "react-dom/server";
import { runTypeScriptMatrix } from "../toolchains.mjs";

const fixture = path.dirname(fileURLToPath(import.meta.url));
const root = path.resolve(fixture, "../../../..");
const relative = path.relative(root, fixture);
const run = (command, args) =>
  execFileSync(command, args, { cwd: root, stdio: "inherit" });

rmSync(path.join(fixture, "out"), { recursive: true, force: true });
run(process.execPath, ["scripts/dist/generate-css-properties.js", "--check"]);

// One style object uses every property, and a second one gives a number to
// every property that takes one. Haxe and React must both accept both objects.
const schema = readFileSync(path.join(root, "src/genes/react/CSSProperties.hx"), "utf8");
const fields = [...schema.matchAll(/@:optional var (\w+): (\w+);/g)];
const numeric = fields.filter(([, , type]) => type === "NumberLike");
assert.ok(fields.length > numeric.length && numeric.length > 0, "the schema must have both kinds of property");
const style = (entries, value) => entries.map(([, name]) => `      ${name}: ${value}`).join(",\n");
mkdirSync(path.join(fixture, "out/src"), { recursive: true });
writeFileSync(path.join(fixture, "out/src/EveryProperty.hx"), `import genes.react.Element;

@:keep
class EveryProperty {
  public static function text(): Element
    return <div style={{
${style(fields, '"inherit"')}
    }} />;

  public static function numbers(): Element
    return <div style={{
${style(numeric, "1")}
    }} />;
}
`);

run("haxe", [`${relative}/build-tsx.hxml`]);
run("haxe", [`${relative}/build-classic.hxml`]);
const card = readFileSync(path.join(fixture, "out/tsx/CssCard.tsx"), "utf8");
assert.ok(card.includes('"boxShadow": "0 1px 2px rgba(0, 0, 0, 0.2)"'), "TSX keeps the authored style object");
assert.ok(!card.includes(" as "), "a checked style needs no assertion");

runTypeScriptMatrix(["-p", `${relative}/tsconfig.json`]);
for (const output of ["runtime", "classic"]) {
  const { CssCard } = await import(pathToFileURL(path.join(fixture, "out", output, "CssCard.js")).href);
  assert.equal(renderToStaticMarkup(CssCard.card(320)),
    '<div style="box-shadow:0 1px 2px rgba(0, 0, 0, 0.2);cursor:pointer;line-height:1.5;font-weight:600;'
    + "white-space:nowrap;inset:0;top:1rem;grid-column:1 / -1;aspect-ratio:16 / 9;"
    + 'display:-webkit-box;-webkit-box-orient:vertical;-webkit-line-clamp:2;overflow:hidden;'
    + 'width:320px">card</div>', output);
  assert.equal(renderToStaticMarkup(CssCard.former()),
    '<p style="color:red;opacity:0.5;z-index:2;margin-top:4px">text</p>', output);
  assert.equal(renderToStaticMarkup(CssCard.framed()),
    '<div style="line-height:2;cursor:pointer"><img width="40" alt=""/></div>', output);
  assert.equal(renderToStaticMarkup(CssCard.generic()), "<p>box</p>", output);
}
console.log(`React CSS properties: ${fields.length} accepted by Haxe and React, ${numeric.length} of them with numbers.`);
