import assert from "node:assert/strict";
import { execFileSync, spawnSync } from "node:child_process";
import { mkdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import path from "node:path";
import ts from "../../../../scripts/dist/typescript-api.js";
import { runTypeScriptMatrix } from "../toolchains.mjs";

const fixture = path.dirname(fileURLToPath(import.meta.url));
const root = path.resolve(fixture, "../../../..");
const relative = path.relative(root, fixture);
const run = (command, args) =>
  execFileSync(command, args, { cwd: root, encoding: "utf8" });

/** What HXX leaves out on purpose. README.md gives the reasons. */
const leftOutTags = ["big", "center", "keygen", "menuitem", "noindex", "param", "webview"];
const leftOut = {
  area: ["hrefLang", "media"],
  audio: ["mediaGroup"],
  col: ["width"],
  html: ["manifest"],
  iframe: ["allowTransparency", "frameBorder", "marginHeight", "marginWidth", "scrolling", "seamless"],
  link: ["charSet"],
  menu: ["type"],
  meter: ["form"],
  object: ["classID", "useMap", "wmode"],
  script: ["charSet"],
  style: ["scoped", "type"],
  table: ["align", "bgcolor", "border", "cellPadding", "cellSpacing", "frame", "rules", "summary", "width"],
  td: ["align", "height", "valign", "width"],
  th: ["align"],
  track: ["default"],
  video: ["mediaGroup", "onResize"]
};

const leftOutShared = [
  "about", "autoSave", "color", "content", "contextMenu", "datatype", "defaultChecked", "defaultValue", "inlist",
  "onDragExit", "onKeyPress", "popoverTarget", "popoverTargetAction", "prefix", "property", "radioGroup", "rel",
  "resource", "results", "rev", "security", "typeof", "unselectable", "vocab"
];

/** All attributes of each HTML element in @types/react, and those of this element only. */
function reactAttributes() {
  const shared = new Set(["Attributes", "AriaAttributes", "ClassAttributes", "DOMAttributes", "HTMLAttributes", "RefAttributes"]);
  const file = path.join(fixture, "out/elements.ts");
  writeFileSync(file, 'import type {JSX} from "react";\nexport type Elements = JSX.IntrinsicElements;\n');
  const program = ts.createProgram([file], {
    strict: true, noEmit: true, types: [],
    module: ts.ModuleKind.NodeNext, moduleResolution: ts.ModuleResolutionKind.NodeNext
  });
  const checker = program.getTypeChecker();
  const alias = program.getSourceFile(file).statements.find(ts.isTypeAliasDeclaration);
  return new Map(checker.getTypeAtLocation(alias).getProperties()
    .filter((tag) => tag.declarations[0].type.getText().includes("DetailedHTMLProps"))
    .map((tag) => {
      const props = checker.getTypeOfSymbolAtLocation(tag, alias).getProperties();
      const own = props.filter((prop) => !prop.name.endsWith("Capture")
        && prop.declarations.some((declaration) => !shared.has(declaration.parent.name?.text)));
      return [tag.name, { all: new Set(props.map((prop) => prop.name)), own: own.map((prop) => prop.name) }];
    }));
}

rmSync(path.join(fixture, "out"), { recursive: true, force: true });
mkdirSync(path.join(fixture, "out"));
run("haxe", ["-lib", "genes-ts", "-cp", `${relative}/src-coverage`, "-js", `${relative}/out/unused.js`, "--no-output",
  "--macro", `ListAttributes.write("${relative}/out/attributes.json")`]);
const accepted = new Map(JSON.parse(readFileSync(path.join(fixture, "out/attributes.json"), "utf8"))
  .map(({ tag, names }) => [tag, new Set(names)]));
const react = reactAttributes();
assert.deepEqual([...react.keys()].filter((tag) => !accepted.has(tag)).sort(), leftOutTags,
  "HXX knows each HTML element of React");
const missing = Object.fromEntries([...react].filter(([tag]) => accepted.has(tag))
  .map(([tag, { own }]) => [tag, own.filter((name) => !accepted.get(tag).has(name)).sort()])
  .filter(([, names]) => names.length > 0).sort());
assert.deepEqual(missing, leftOut, "HXX accepts each attribute that React declares for one element");
const shared = [...react.get("div").all].filter((name) => !accepted.get("div").has(name) && !name.startsWith("aria-"));
assert.deepEqual(shared.filter((name) => !(name.endsWith("Capture") && react.get("div").all.has(name.slice(0, -7)))).sort(), leftOutShared,
  "HXX accepts each attribute and event that React declares for all elements");
for (const [tag, { all }] of react)
  assert.deepEqual([...accepted.get(tag) ?? []].filter((name) => !all.has(name)), [], `React knows each attribute of <${tag}>`);

for (const output of ["tsx", "element"]) {
  run("haxe", [`${relative}/build-${output}.hxml`]);
  runTypeScriptMatrix(["-p", `${relative}/tsconfig.${output}.json`]);
}
// A build without a provider list reads only the types of its own tags. With a
// list, HXX checks each type, so this build checks all bundled ones.
run("haxe", [`${relative}/build-classic.hxml`, "-D", "genes.react.jsx_intrinsic_providers=genes.react.IntrinsicElements"]);
run("haxe", [`${relative}/build-classic.hxml`]);
const [tsx, element, classic] = ["tsx-runtime", "element-runtime", "classic"]
  .map((output) => run(process.execPath, [`${relative}/out/${output}/index.js`]));
assert.equal(element, tsx, "both TypeScript outputs render the same markup");
assert.equal(classic, tsx, "classic JavaScript renders the same markup");
for (const markup of ['<time dateTime="2026-12-19">', '<li value="2">', '<progress max="5" value="2">',
  '<fieldset disabled="" form="f" name="group">', '<canvas height="10" width="20">', '<track kind="captions"'])
  assert.ok(tsx.includes(markup), `the markup has ${markup}`);

for (const [define, message] of [
  ["wrong_type", /Rejected\.hx:\d+: .*GTS-HXX-PROP-002/],
  ["other_element", /Rejected\.hx:\d+: .*GTS-HXX-PROP-001.*<ul> does not declare a `start` property/],
  ["obsolete", /Rejected\.hx:\d+: .*GTS-HXX-PROP-001.*<table> does not declare a `cellPadding` property/],
  ["wrong_ref", /Rejected\.hx:\d+: .*GTS-HXX-PROP-002/],
  ["canvas_handler", /Rejected\.hx:\d+: .*GTS-HXX-PROP-002/],
  ["other_event", /Rejected\.hx:\d+: .*GTS-HXX-PROP-002/],
  ["too_exact", /Rejected\.hx:\d+: .*GTS-HXX-PROP-002/],
  ["other_target", /Rejected\.hx:\d+: .*GTS-HXX-PROP-002/],
  ["similar_event", /Rejected\.hx:\d+: .*GTS-HXX-PROP-002/]
]) {
  const result = spawnSync("haxe", ["-lib", "genes-ts", "-cp", `${relative}/src-rejected`, "-main", "Rejected",
    "-D", "genes.ts", "-D", define, "-js", `${relative}/out/rejected/index.tsx`], { cwd: root, encoding: "utf8" });
  assert.notEqual(result.status, 0, `${define} is rejected`);
  assert.match(result.stderr, message, define);
}
console.log("Attributes of each HTML element: React's types, strict TypeScript and three outputs agree.");
