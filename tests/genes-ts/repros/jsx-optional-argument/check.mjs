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
const source = readFileSync(path.join(fixture, "out/typescript/OptionalArgumentProbe.tsx"), "utf8");
const method = (name) => {
  const start = source.indexOf(`static ${name}(`);
  assert.notEqual(start, -1, `${name} is in the output`);
  return source.slice(start, source.indexOf("\n\t}", start));
};
for (const [name, count] of [["argument", 1], ["constructed", 1], ["handler", 2], ["child", 1], ["receiver", 1], ["outside", 2], ["literalReceiver", 3]])
  assert.equal(method(name).match(/ \?\? null\)/g)?.length, count, `${name} gives null and not undefined`);
assert.match(method("parts"), /items=\{\[\(props\.count \?\? null\)\]\}/, "an array element gives null");
assert.match(method("parts"), /open=\{\[props\.exact\]\}/, "an element that cannot be null keeps undefined");
assert.match(method("parts"), /"count": \(props\.count \?\? null\), "width": props\.exact/, "each field of an object follows its own type");
assert.match(method("host"), /"color": theme\.accent\}/, "a field of a host type stays undefined");
assert.match(method("typedLiteral"), /"color": \(props\.name \?\? undefined\)/, "a typed literal gives undefined");
assert.match(method("direct"), /\? 0 : props\.count\}/, "a direct attribute keeps the value of React");

run("haxe", [`${relative}/build-classic.hxml`]);
const results = [`${relative}/out/runtime/index.js`, `${relative}/out/classic/index.js`]
  .map((file) => run(process.execPath, [file]).split(": ").slice(1).join(": ").trim());
const badges = (text, twice, parts) => [`<b title="${text}">no function</b>`, `<b title="${text}">no function</b>`,
  `<b title="function">${twice}</b>`, `<i>${text}</i>`, parts, `<b title="direct">no function</b>`];
const expected = ["count 3", "none", "none", '<s style="color:red"></s>', "<s></s>", "<s></s>", "<s></s>", '<s style="color:red"></s>', "<s></s>", ...badges("count 2", "count 2count 2", `<u title="count 2">count 2count 41</u>`), ...badges("none", "nonenone", `<u title="none">nonenone1</u>`)].join(" ");
assert.deepEqual(results, [expected, expected], "both outputs render the same text");
console.log("Optional fields inside JSX values: strict TypeScript and both runtimes passed.");
