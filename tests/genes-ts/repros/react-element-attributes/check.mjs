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

const leftOutMembers = ["charCode", "identifiedTouch", "keyCode", "locale", "persist", "target", "view", "which"];

/** Handlers that get a more general event in HXX. */
const generalHandlers = ["onInput: SyntheticEvent", "onSubmit: SyntheticEvent"];

/** The members of each event of @types/react, the event of each handler, and the modifier keys. */
function reactEvents(names) {
  const file = path.join(fixture, "out/events.ts");
  writeFileSync(file, `import type * as React from "react";
export type Events = {${names.map((name) => `${name}: React.${name}`).join("; ")}};
export type Elements = React.JSX.IntrinsicElements;
export type Key = React.ModifierKey;
`);
  const program = ts.createProgram([file], {
    strict: true, noEmit: true, types: [],
    module: ts.ModuleKind.NodeNext, moduleResolution: ts.ModuleResolutionKind.NodeNext
  });
  const checker = program.getTypeChecker();
  const [events, elements, key] = program.getSourceFile(file).statements.filter(ts.isTypeAliasDeclaration);
  return {
    members: new Map(checker.getTypeAtLocation(events).getProperties().map((event) =>
      [event.name, checker.getTypeOfSymbolAtLocation(event, events).getProperties().map((member) => member.name)
        .filter((name) => !/^(\d+|__@.*)$/.test(name))])),
    handlers: new Map(checker.getTypeAtLocation(elements).getProperties().flatMap((tag) =>
      checker.getTypeOfSymbolAtLocation(tag, elements).getProperties().flatMap((prop) => {
        const handler = /^(\w+)EventHandler\b/.exec(prop.declarations[0].type?.getText() ?? "");
        return handler ? [[`${tag.name} ${prop.name}`, handler[1] === "React" ? "SyntheticEvent" : `${handler[1]}Event`]] : [];
      }))),
    keys: checker.getTypeAtLocation(key).types.map((type) => type.value)
  };
}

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
const listed = JSON.parse(readFileSync(path.join(fixture, "out/attributes.json"), "utf8"));
const accepted = new Map(listed.tags.map(({ tag, names }) => [tag, new Set(names)]));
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

const { members, handlers, keys } = reactEvents(listed.events.map(({ name }) => name));
const difference = (left, right) => left.filter((name) => !right.includes(name)).sort();
const unknown = new Set();
for (const event of listed.events) {
  const names = difference(members.get(event.name), event.members);
  names.forEach((name) => unknown.add(name));
  if (event.name.endsWith("Event"))
    assert.equal(names.includes("target"), event.name === "SyntheticEvent", `target of ${event.name}`);
  else
    assert.ok(!names.includes("target"), `target of ${event.name}`);
  assert.deepEqual(difference(event.members, members.get(event.name)), [], `React knows each member of ${event.name}`);
}
assert.deepEqual([...unknown].sort(), leftOutMembers, "HXX knows each member of each event of React");
const otherHandlers = listed.handlers.filter(({ tag, name, event }) => handlers.get(`${tag} ${name}`) !== event);
assert.deepEqual([...new Set(otherHandlers.map(({ name, event }) => `${name}: ${event}`))].sort(), generalHandlers,
  "each handler gets the event that React gives it");
assert.deepEqual(listed.keys.sort(), keys.sort(), "HXX knows each modifier key of React");
assert.deepEqual(listed.keyChecks.map(([name, type]) => `${name}: ${type}`).sort(),
  ["DragEvent", "KeyboardEvent", "MouseEvent", "PointerEvent", "TouchEvent", "WheelEvent"]
    .map((name) => `${name}: (key : genes.react.ModifierKey) -> Bool`),
  "getModifierState accepts only a modifier key");

for (const output of ["tsx", "element"]) {
  run("haxe", [`${relative}/build-${output}.hxml`]);
  runTypeScriptMatrix(["-p", `${relative}/tsconfig.${output}.json`]);
}
const printed = readFileSync(path.join(fixture, "out/tsx/SharedAttributes.tsx"), "utf8");
assert.match(printed, /, key: import\('react'\)\.ModifierKey\)/, "a modifier key has the type of React");
assert.match(printed, /static firstFinger\(.*\): import\('react'\)\.Touch \| null \{/, "a finger can be missing");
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
