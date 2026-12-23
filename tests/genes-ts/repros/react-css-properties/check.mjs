import assert from "node:assert/strict";
import { execFileSync, spawnSync } from "node:child_process";
import { existsSync, mkdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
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
assert.ok(!card.includes("unsafeCast"), "implicit union conversions emit no unsafeCast");
assert.ok(card.includes("(string | number | number)[]"),
  "Array<NumberLike> must parenthesize the inlined OneOf3 union before []");
assert.ok(card.includes("(string | number | string[])[]"),
  "Array<FormValue> must parenthesize the inlined OneOf3 union before []");
assert.ok(!existsSync(path.join(fixture, "out/tsx/genes/react/OneOf3.ts")),
  "OneOf3 emits no runtime TypeScript module");
assert.ok(!existsSync(path.join(fixture, "out/classic/genes/react/OneOf3.js")),
  "OneOf3 emits no runtime JavaScript module");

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
  assert.equal(renderToStaticMarkup(CssCard.outsideMarkup(240)),
    '<div style="position:absolute;width:100%;opacity:0.5;z-index:2" data-widths="3" data-forms="2" data-narrowed="ok" data-token="present">'
    + '<span style="position:absolute;width:240px;min-width:12rem;opacity:0.75">sized</span>'
    + '<span style="width:50%;min-width:240px">composed</span>'
    + '<img width="50%" height="24" alt=""/><img width="1.5" alt=""/>'
    + '<input value="ready"/><select multiple=""></select></div>', output);
  assert.deepEqual(CssCard.strictOutsideMarkup(160), {
    position: "relative",
    width: 160,
    opacity: 1
  }, output);
}

// Negative controls: OneOf3 rejects unrelated types and never silently unwraps via `to`.
// Note: Haxe stdlib `Any` defines `@:to extern inline function __promote<T>():T`
// so `Any` converts to every Haxe type (including `String`/`Int`); Genes's closed
// boundary type `genes.ts.Unknown` and arbitrary records must be rejected.
const negativeCases = [
  ["style-bool-width", "final s: genes.react.CSSProperties = {width: true};"],
  ["style-empty-obj", "final s: genes.react.CSSProperties = {width: {}};"],
  ["numberlike-bool", "final w: genes.react.ReactProps.NumberLike = true;"],
  ["numberlike-empty-obj", "final w: genes.react.ReactProps.NumberLike = {};"],
  ["struct-to-numberlike", "final o: {final x: Int;} = {x: 1}; final w: genes.react.ReactProps.NumberLike = o;"],
  ["unknown-to-numberlike", 'final u: genes.ts.Unknown = genes.ts.Unknown.fromBoundary("100%"); final w: genes.react.ReactProps.NumberLike = u;'],
  ["no-implicit-to", 'final w: genes.react.ReactProps.NumberLike = "100%"; final s: String = w;'],
  ["formvalue-int-array", "final v: genes.react.ReactProps.FormValue = [1];"],
  ["key-bool", "final k: genes.react.ReactProps.Key = true;"],
  ["style-position-number", "final s: genes.react.CSSProperties = {position: 120};"],
  ["style-typo-width", "final s: genes.react.CSSProperties = {widht: 120};"]
];
for (const [name, body] of negativeCases) {
  const dir = path.join(fixture, "out/neg", name);
  mkdirSync(dir, { recursive: true });
  writeFileSync(path.join(dir, "Main.hx"), `class Main { static function main() { ${body} } }\n`);
  const result = spawnSync("haxe", [
    "-lib", "genes-ts",
    "-cp", dir,
    "-main", "Main",
    "-js", path.join(dir, "out/index.tsx"),
    "-D", "genes.ts",
    "-D", "genes.ts.jsx_import_source=react"
  ], { cwd: root, encoding: "utf8" });
  assert.notEqual(result.status, 0, `${name} must fail Haxe type checking`);
}

// Strict TypeScript still rejects invalid CSS keyword literals outside markup.
{
  const dir = path.join(fixture, "out/neg/tsc-invalid-css-keyword");
  mkdirSync(dir, { recursive: true });
  writeFileSync(
    path.join(dir, "BadStyle.hx"),
    'import genes.react.CSSProperties;\nimport genes.react.Element;\n@:keep\nclass BadStyle {\n  public static function render(): Element {\n    final s: CSSProperties = {position: "absolut"};\n    return <div style={s} />;\n  }\n}\n'
  );
  const haxeResult = spawnSync("haxe", [
    "-lib", "genes-ts",
    "-cp", dir,
    "BadStyle",
    "-js", path.join(dir, "out/index.tsx"),
    "-D", "genes.ts",
    "-D", "genes.ts.jsx_import_source=react"
  ], { cwd: root, encoding: "utf8" });
  assert.equal(haxeResult.status, 0, `invalid CSS keyword fixture should reach tsc:\n${haxeResult.stderr}`);
  writeFileSync(
    path.join(dir, "tsconfig.json"),
    JSON.stringify({
      compilerOptions: {
        target: "ES2022",
        module: "NodeNext",
        moduleResolution: "NodeNext",
        strict: true,
        types: ["node", "react"],
        jsx: "react-jsx",
        noEmit: true,
        skipLibCheck: false
      },
      include: ["out/**/*.ts", "out/**/*.tsx"]
    }, null, 2)
  );
  const tscResult = spawnSync(
    process.execPath,
    [path.join(root, "scripts/run-typescript.mjs"), "apiBridge", "-p", path.join(dir, "tsconfig.json")],
    { cwd: root, encoding: "utf8" }
  );
  assert.notEqual(tscResult.status, 0, "strict tsc must reject invalid CSS keyword position: 'absolut'");
  const tscOutput = `${tscResult.stdout}\n${tscResult.stderr}`;
  assert.ok(
    /TS2(?:322|820)/u.test(tscOutput) && tscOutput.includes("not assignable to type"),
    `expected TS2322/TS2820 assignability error for invalid CSS keyword, got:\n${tscOutput}`
  );
}
console.log(`React CSS properties: ${fields.length} accepted by Haxe and React, ${numeric.length} of them with numbers.`);
