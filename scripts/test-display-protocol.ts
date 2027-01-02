/**
 * Proves that editor requests answer inside HXX markup and find parameters.
 *
 * Why: an editor (for example VS Code with the Haxe extension) asks the Haxe
 * compiler about one cursor position through the display protocol: hover,
 * go-to-definition, and completion. Genes runs macros on every module, and
 * those macros decide what the compiler can still see. Inside inline markup,
 * hover and definition used to fail with "jsx() expects a string literal",
 * completion listed every compiler metadata name, an unfinished tag name
 * failed as an unknown identifier, go-to-definition on any function
 * parameter answered `[null]`, and every request on a prop name (`label` in
 * `<Badge label={x} />`) answered nothing.
 *
 * What: each question below is one `haxe build.hxml --display <json>` call
 * against `tests/display-protocol`, first in cold processes and then, for a
 * subset, through a compilation server (`haxe --wait`) after a normal build,
 * which is how editors run Haxe. Every answer is compared exactly:
 * the kind, name, and type of a hover item; the source range of a hover and
 * of a definition; and the names and kinds of completion items. A substring
 * match on the answer would also accept a hover on the markup literal
 * itself, so none is used. A normal build of the same source must compile,
 * and normal builds with an unknown tag or an empty `{}` section must still
 * fail with their errors.
 *
 * How: a question names a unique marker in the source and the cursor offset
 * inside it; the expected source range names a marker and the target text
 * inside it, and is converted to the protocol's zero-based line and
 * character. Questions with `edit` send an unsaved editor buffer
 * (`contents`). Independent cold questions run a few at a time; display
 * requests write no output, so they cannot disturb each other. The server
 * questions run in order on one owned server, which is stopped afterwards
 * even when a question fails.
 *
 * See also: `docs/typescript-target/REACT_HXX.md#editor-support` and
 * `src/genes/react/internal/HxxDisplay.hx`.
 */
import { deepStrictEqual, ok, strictEqual } from "node:assert";
import { execFile, spawnSync } from "node:child_process";
import { readFileSync } from "node:fs";
import { availableParallelism } from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";
import {
  OwnedHaxeCompilerServer,
  selectedHaxeCompiler
} from "./compiler-server-lifecycle.js";

const scriptDirectory = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = path.resolve(scriptDirectory, "../..");
const sourceFile = "tests/display-protocol/src/display_protocol/Main.hx";
const plainFile = "tests/display-protocol/src/display_protocol/Plain.hx";
const meterFile = "tests/display-protocol/src/display_protocol/Meter.hx";
const reactPropsFile = "src/genes/react/ReactProps.hx";
const typescriptBuild = "tests/display-protocol/build.hxml";
const classicBuild = "tests/display-protocol/build-classic.hxml";

function saved(file: string): string {
  return readFileSync(path.join(repoRoot, file), "utf8");
}

type Method = "display/hover" | "display/definition" | "display/completion";

type Position = { readonly line: number; readonly character: number };
type Range = { readonly start: Position; readonly end: Position };

/** An unsaved editor buffer: `from` replaced by `to` in the saved file. */
type Edit = { readonly from: string; readonly to: string };

type Question = {
  readonly name: string;
  readonly method: Method;
  readonly hxml?: string;
  /** The source file of the cursor; `Main.hx` when omitted. */
  readonly file?: string;
  /** Unique text around the cursor, in the buffer that the question sends. */
  readonly marker: string;
  /** Cursor offset inside `marker`. */
  readonly cursor: number;
  readonly edit?: Edit;
  readonly check: (result: unknown, source: string) => void;
};

type JsonObject = { readonly [key: string]: unknown };

function object(value: unknown, label: string): JsonObject {
  ok(typeof value === "object" && value !== null && !Array.isArray(value),
    `${label} is not an object: ${JSON.stringify(value)}`);
  return value as JsonObject;
}

function array(value: unknown, label: string): ReadonlyArray<unknown> {
  ok(Array.isArray(value), `${label} is not an array: ${JSON.stringify(value)}`);
  return value;
}

function bufferFor(question: Question): string {
  const source = saved(question.file ?? sourceFile);
  const edit = question.edit;
  if (edit === undefined)
    return source;
  strictEqual(source.split(edit.from).length, 2,
    `edit text must occur once: ${edit.from}`);
  return source.replace(edit.from, edit.to);
}

function uniqueIndex(source: string, marker: string): number {
  const index = source.indexOf(marker);
  ok(index >= 0, `marker not found: ${marker}`);
  strictEqual(source.indexOf(marker, index + 1), -1,
    `marker is not unique: ${marker}`);
  return index;
}

/**
 * The display protocol counts offsets in Unicode code points, and lines and
 * characters from zero. The fixture is ASCII, so string indexes are code
 * points; this assertion keeps that assumption honest.
 */
function positionAt(source: string, offset: number): Position {
  ok(/^[\x00-\x7f]*$/.test(source), "the display fixture must stay ASCII");
  const before = source.slice(0, offset);
  const lines = before.split("\n");
  return { line: lines.length - 1, character: lines[lines.length - 1].length };
}

/** The range of `target` inside the unique `marker` of `source`. */
function rangeOf(source: string, marker: string, target: string): Range {
  const inMarker = marker.indexOf(target);
  ok(inMarker >= 0, `${target} is not inside ${marker}`);
  const start = uniqueIndex(source, marker) + inMarker;
  return {
    start: positionAt(source, start),
    end: positionAt(source, start + target.length)
  };
}

/** A range given by offsets inside the unique `marker`. */
type MarkerRange = {
  readonly marker: string;
  readonly start: number;
  readonly end: number;
};

function rangeAt(source: string, at: MarkerRange): Range {
  const base = uniqueIndex(source, at.marker);
  return {
    start: positionAt(source, base + at.start),
    end: positionAt(source, base + at.end)
  };
}

function typePath(type: unknown): string {
  const args = object(object(type, "type").args, "type.args");
  const pathRecord = object(args.path, "type.args.path");
  const pack = array(pathRecord.pack, "type path pack") as ReadonlyArray<string>;
  const name = String(pathRecord.typeName);
  const params = array(args.params ?? [], "type params");
  const qualified = [...pack, name].join(".");
  return params.length === 0
    ? qualified
    : `${qualified}<${params.map((param) => typePath(param)).join(", ")}>`;
}

/**
 * Checks a hover answer. `doc`, when given, is the field's documentation
 * without its surrounding spaces; `null` requires a field without one.
 */
function expectHover(kind: string, name: string, type: string,
    marker: string, target: string, doc?: string | null) {
  return (result: unknown, source: string): void => {
    const hover = object(result, "hover result");
    deepStrictEqual(hover.range, rangeOf(source, marker, target),
      "hover range");
    const item = object(hover.item, "hover item");
    strictEqual(item.kind, kind, "hover item kind");
    const args = object(item.args, "hover item args");
    if (kind === "ClassField") {
      const field = object(args.field, "hover field");
      strictEqual(field.name, name, "hover field name");
      strictEqual(fieldTypeText(field.type), type, "hover field type");
      if (doc !== undefined)
        strictEqual(typeof field.doc === "string" ? field.doc.trim() : null,
          doc, "hover field doc");
    } else {
      strictEqual(args.name, name, "hover local name");
      strictEqual(typePath(args.type), type, "hover local type");
    }
  };
}

/** Prints a function type as `(name:Type) -> Result`, or a path type. */
function fieldTypeText(type: unknown): string {
  const record = object(type, "field type");
  if (record.kind !== "TFun")
    return typePath(type);
  const args = object(record.args, "function type args");
  const parameters = array(args.args, "function parameters").map((entry) => {
    const parameter = object(entry, "function parameter");
    return `${String(parameter.name)}:${typePath(parameter.t)}`;
  });
  return `(${parameters.join(", ")}) -> ${typePath(args.ret)}`;
}

function expectDefinition(marker: string, target: string,
    file = sourceFile) {
  return (result: unknown): void => {
    const locations = array(result, "definition result");
    strictEqual(locations.length, 1,
      `one definition expected: ${JSON.stringify(result)}`);
    const location = object(locations[0], "definition location");
    ok(String(location.file).endsWith(file),
      `definition file: ${String(location.file)}`);
    deepStrictEqual(location.range, rangeOf(saved(file), marker, target),
      "definition range");
  };
}

/** Haxe's `CompletionModeKind`: 0 is field access, 2 is toplevel. */
const FIELD_COMPLETION = 0;
const TOPLEVEL_COMPLETION = 2;

type CompletionItem = { readonly kind: string; readonly name: string };

function completionItems(result: unknown, mode: number): CompletionItem[] {
  const completion = object(result, "completion result");
  strictEqual(object(completion.mode, "completion mode").kind, mode,
    "completion mode");
  return array(completion.items, "completion items").map((entry) => {
    const item = object(entry, "completion item");
    const args = object(item.args ?? {}, "completion item args");
    const name = args.field === undefined
      ? args.name
      : object(args.field, "completion field").name;
    return { kind: String(item.kind), name: String(name) };
  });
}

function expectFieldCompletion(names: ReadonlyArray<string>) {
  return (result: unknown): void => {
    deepStrictEqual(completionItems(result, FIELD_COMPLETION),
      names.map((name) => ({ kind: "ClassField", name })));
  };
}

/**
 * Checks a completion of prop names: exactly the fields `names` of the props
 * type, and the text that the editor replaces when one is chosen. As for a
 * Haxe field name after a dot, that text runs from the start of the name to
 * the cursor, and is empty in a slot between attributes.
 */
function expectPropCompletion(names: ReadonlyArray<string>,
    replace: MarkerRange) {
  return (result: unknown, source: string): void => {
    expectFieldCompletion(names)(result);
    const completion = object(result, "completion result");
    deepStrictEqual(completion.replaceRange, rangeAt(source, replace),
      "completion replace range");
  };
}

/** Checks a field completion that lists at least the fields `names`. */
function expectFieldCompletionWith(names: ReadonlyArray<string>) {
  return (result: unknown): void => {
    const items = completionItems(result, FIELD_COMPLETION);
    ok(items.every((item) => item.kind === "ClassField"),
      `only fields expected: ${JSON.stringify(items)}`);
    for (const name of names)
      ok(items.some((item) => item.name === name),
        `field completion lacks ${name}`);
  };
}

function expectToplevelCompletion(required: ReadonlyArray<CompletionItem>) {
  return (result: unknown): void => {
    const items = completionItems(result, TOPLEVEL_COMPLETION);
    for (const item of required)
      ok(items.some((found) => found.kind === item.kind
        && found.name === item.name),
      `toplevel completion lacks ${item.kind} ${item.name}`);
    ok(items.every((found) => found.kind !== "Metadata"),
      "toplevel completion must not list metadata names");
  };
}

function expectNoAnswer(result: unknown): void {
  strictEqual(result, null, `no answer expected: ${JSON.stringify(result)}`);
}

const authoredQuestions: ReadonlyArray<Question> = [
  // Request 1: hover and definition inside markup.
  {
    name: "hover on a component tag",
    method: "display/hover",
    marker: "<Badge label={greeting} />",
    cursor: 2,
    check: expectHover("ClassField", "Badge",
      "(props:display_protocol.BadgeProps) -> genes.react.Element",
      "<Badge label={greeting} />", "Badge")
  },
  {
    name: "definition of a component tag",
    method: "display/definition",
    marker: "<Badge label={greeting} />",
    cursor: 2,
    check: expectDefinition("static function Badge(", "Badge")
  },
  {
    name: "hover on a tag that names a module field of the package",
    method: "display/hover",
    marker: "<Meter level={1} />",
    cursor: 2,
    check: expectHover("ClassField", "Meter",
      "(props:display_protocol.MeterProps) -> genes.react.Element",
      "<Meter level={1} />", "Meter")
  },
  {
    name: "definition of a tag that names a module field of the package",
    method: "display/definition",
    marker: "<Meter level={1} />",
    cursor: 2,
    check: expectDefinition("function Meter(", "Meter", meterFile)
  },
  {
    name: "hover on an attribute value",
    method: "display/hover",
    marker: "label={greeting}",
    cursor: 9,
    check: expectHover("Local", "greeting", "String", "label={greeting}",
      "greeting")
  },
  {
    name: "definition of a child expression",
    method: "display/definition",
    marker: "{greeting}</button>",
    cursor: 3,
    check: expectDefinition("final greeting =", "greeting")
  },
  {
    name: "definition of a local variable used as a tag",
    method: "display/definition",
    marker: "<Card label=\"aliased\" />",
    cursor: 2,
    check: expectDefinition("final Card = Badge", "Card")
  },
  {
    name: "hover on a callback parameter in a callback body",
    method: "display/hover",
    marker: "event.preventDefault()",
    cursor: 2,
    check: expectHover("Local", "event",
      "genes.react.MouseEvent<js.html.ButtonElement>",
      "event.preventDefault()", "event")
  },
  {
    name: "definition of a callback parameter",
    method: "display/definition",
    marker: "event.preventDefault()",
    cursor: 2,
    check: expectDefinition("onClick={event ->", "event")
  },
  {
    name: "hover in markup nested in a callback",
    method: "display/hover",
    marker: "<li>{item}</li>",
    cursor: 6,
    check: expectHover("Local", "item", "String", "<li>{item}</li>", "item")
  },
  {
    name: "definition from markup nested in a callback",
    method: "display/definition",
    marker: "<li>{item}</li>",
    cursor: 6,
    check: expectDefinition("(item ->", "item")
  },
  {
    name: "hover on markup that is not a Haxe expression",
    method: "display/hover",
    marker: "<span className=\"badge\">",
    cursor: 19,
    check: expectNoAnswer
  },
  // Request 4: prop names answer from the props type of the tag.
  {
    name: "hover on a prop name of a function component",
    method: "display/hover",
    marker: "<Badge label={greeting} />",
    cursor: 9,
    check: expectHover("ClassField", "label", "String",
      "<Badge label={greeting} />", "label", "The text that the badge shows.")
  },
  {
    name: "definition of a prop name of a function component",
    method: "display/definition",
    marker: "<Badge label={greeting} />",
    cursor: 9,
    check: expectDefinition("final label: String;", "label")
  },
  {
    name: "completion inside a prop name of a function component",
    method: "display/completion",
    marker: "<Badge label={greeting} />",
    cursor: 9,
    check: expectPropCompletion(["label"],
      { marker: "<Badge label={greeting} />", start: 7, end: 9 })
  },
  {
    name: "completion of an unfinished prop name",
    method: "display/completion",
    edit: {
      from: "<Badge label={greeting} />",
      to: "<Badge la label={greeting} />"
    },
    marker: "<Badge la label={greeting} />",
    cursor: 9,
    check: expectPropCompletion(["label"],
      { marker: "<Badge la label={greeting} />", start: 7, end: 9 })
  },
  {
    name: "completion in an empty attribute slot",
    method: "display/completion",
    edit: {
      from: "<Badge label={greeting} />",
      to: "<Badge label={greeting}  />"
    },
    marker: "<Badge label={greeting}  />",
    cursor: 24,
    check: expectPropCompletion(["label"],
      { marker: "<Badge label={greeting}  />", start: 24, end: 24 })
  },
  {
    name: "completion in the slot after a boolean attribute",
    method: "display/completion",
    edit: {
      from: "<Badge label={greeting} />",
      to: "<Badge label  />"
    },
    marker: "<Badge label  />",
    cursor: 13,
    check: expectPropCompletion(["label"],
      { marker: "<Badge label  />", start: 13, end: 13 })
  },
  {
    name: "hover on a prop name of a module field of the package",
    method: "display/hover",
    marker: "<Meter level={1} />",
    cursor: 9,
    check: expectHover("ClassField", "level", "Int",
      "<Meter level={1} />", "level", null)
  },
  {
    name: "definition of a prop name of a module field of the package",
    method: "display/definition",
    marker: "<Meter level={1} />",
    cursor: 9,
    check: expectDefinition("final level: Int;", "level", meterFile)
  },
  {
    name: "completion inside a prop name of a module field of the package",
    method: "display/completion",
    marker: "<Meter level={1} />",
    cursor: 9,
    check: expectPropCompletion(["level"],
      { marker: "<Meter level={1} />", start: 7, end: 9 })
  },
  {
    name: "hover on a prop name of a component class",
    method: "display/hover",
    marker: "<Group key=\"greeting\" children={greeting} />",
    cursor: 24,
    check: expectHover("ClassField", "children", "genes.react.Node",
      "<Group key=\"greeting\" children={greeting} />", "children",
      "The content that the group holds.")
  },
  {
    name: "definition of a prop name of a component class",
    method: "display/definition",
    marker: "<Group key=\"greeting\" children={greeting} />",
    cursor: 24,
    check: expectDefinition("final children: Node;", "children")
  },
  {
    name: "completion inside a prop name of a component class",
    method: "display/completion",
    marker: "<Group key=\"greeting\" children={greeting} />",
    cursor: 24,
    check: expectPropCompletion(["children"], {
      marker: "<Group key=\"greeting\" children={greeting} />",
      start: 22,
      end: 24
    })
  },
  {
    name: "hover on a prop name of a generic component",
    method: "display/hover",
    marker: "<Pick options={items} />",
    cursor: 8,
    check: expectHover("ClassField", "options", "Array<String>",
      "<Pick options={items} />", "options", "The values to choose from.")
  },
  {
    name: "definition of a prop name of a generic component",
    method: "display/definition",
    marker: "<Pick options={items} />",
    cursor: 8,
    check: expectDefinition("final options: Array<T>;", "options")
  },
  {
    name: "completion inside a prop name of a generic component",
    method: "display/completion",
    marker: "<Pick options={items} />",
    cursor: 8,
    check: expectPropCompletion(["options"],
      { marker: "<Pick options={items} />", start: 6, end: 8 })
  },
  {
    name: "hover on a prop name of an intrinsic element",
    method: "display/hover",
    marker: "<div className=\"card\">",
    cursor: 7,
    check: expectHover("ClassField", "className", "Null<String>",
      "<div className=\"card\">", "className", null)
  },
  {
    name: "definition of a prop name of an intrinsic element",
    method: "display/definition",
    marker: "<div className=\"card\">",
    cursor: 7,
    check: expectDefinition("@:optional var className: String;", "className",
      reactPropsFile)
  },
  {
    name: "completion inside a prop name of an intrinsic element",
    method: "display/completion",
    marker: "<div className=\"card\">",
    cursor: 7,
    check: expectFieldCompletionWith(["className", "id", "onClick", "key"])
  },
  {
    name: "hover on a prop name that the props type does not declare",
    method: "display/hover",
    marker: "<Group key=\"greeting\" children={greeting} />",
    cursor: 8,
    check: expectNoAnswer
  },
  {
    name: "definition of a prop name that the props type does not declare",
    method: "display/definition",
    marker: "<Group key=\"greeting\" children={greeting} />",
    cursor: 8,
    check: expectNoAnswer
  },
  {
    name: "hover on an undeclared aria name of a component",
    method: "display/hover",
    marker: "<Badge label={greeting} aria-label={greeting} />",
    edit: {
      from: "<Badge label={greeting} />",
      to: "<Badge label={greeting} aria-label={greeting} />"
    },
    cursor: 28,
    check: expectNoAnswer
  },
  {
    name: "hover on the value of an undeclared aria name of a component",
    method: "display/hover",
    marker: "aria-label={greeting}",
    edit: {
      from: "<Badge label={greeting} />",
      to: "<Badge label={greeting} aria-label={greeting} />"
    },
    cursor: 14,
    check: expectHover("Local", "greeting", "String", "aria-label={greeting}",
      "greeting")
  },
  {
    name: "hover between attributes",
    method: "display/hover",
    marker: "<Badge label={greeting}  />",
    edit: {
      from: "<Badge label={greeting} />",
      to: "<Badge label={greeting}  />"
    },
    cursor: 24,
    check: expectNoAnswer
  },
  // Request 2: completion inside an element lists Haxe items, not metadata.
  {
    name: "field completion inside a field name",
    method: "display/completion",
    marker: "{props.label}",
    cursor: 9,
    check: expectFieldCompletion(["label"])
  },
  {
    name: "field completion after a typed dot",
    method: "display/completion",
    edit: { from: "{props.label}", to: "{props.}" },
    marker: "{props.}",
    cursor: 7,
    check: expectFieldCompletion(["label"])
  },
  {
    name: "toplevel completion at the start of a tag",
    method: "display/completion",
    marker: "<Badge label={greeting} />",
    cursor: 1,
    check: expectToplevelCompletion([
      { kind: "ClassField", name: "Badge" },
      { kind: "Local", name: "greeting" }
    ])
  },
  {
    name: "toplevel completion in an empty child section",
    method: "display/completion",
    edit: { from: "{greeting}</button>", to: "{}</button>" },
    marker: "{}</button>",
    cursor: 1,
    check: expectToplevelCompletion([{ kind: "Local", name: "greeting" }])
  },
  {
    name: "field completion on a callback parameter",
    method: "display/completion",
    edit: { from: "event.preventDefault()", to: "event." },
    marker: "{event -> event.}",
    cursor: 16,
    check: (result) => {
      const items = completionItems(result, FIELD_COMPLETION);
      ok(items.some((item) => item.kind === "ClassField"
        && item.name === "preventDefault"),
      `MouseEvent fields expected: ${JSON.stringify(items)}`);
    }
  },
  // Request 3: completion of an unfinished tag name.
  {
    name: "toplevel completion of an unfinished tag name",
    method: "display/completion",
    edit: { from: "<Badge label={greeting} />", to: "<Bad label={greeting} />" },
    marker: "<Bad label={greeting} />",
    cursor: 4,
    check: expectToplevelCompletion([{ kind: "ClassField", name: "Badge" }])
  },
  // Request 5: definition of parameters and other declared names.
  {
    name: "definition of a method parameter",
    method: "display/definition",
    marker: "argName.length",
    cursor: 2,
    check: expectDefinition("show(argName: String)", "argName")
  },
  {
    name: "definition of a local function parameter",
    method: "display/definition",
    marker: "localArg + argName",
    cursor: 2,
    check: expectDefinition("inner(localArg: Int)", "localArg")
  },
  {
    name: "definition of a parameter with a default value",
    method: "display/definition",
    marker: "return count;",
    cursor: 8,
    check: expectDefinition("withDefault(count: Int = 1)", "count")
  },
  {
    name: "definition of an async function parameter",
    method: "display/definition",
    marker: "Promise.resolve(delayedArg)",
    cursor: 17,
    check: expectDefinition("delayed(delayedArg: Int)", "delayedArg")
  },
  // Declared names keep their own range, as in plain Haxe.
  {
    name: "definition of a catch variable",
    method: "display/definition",
    marker: "return failure;",
    cursor: 8,
    check: expectDefinition("catch (failure:String)", "failure")
  },
  {
    name: "definition of a local variable in an async function",
    method: "display/definition",
    marker: "settled * 2",
    cursor: 1,
    check: expectDefinition("final settled =", "settled")
  },
  {
    name: "definition of a method that contains a local function",
    method: "display/definition",
    marker: "show(\"y\")",
    cursor: 1,
    check: expectDefinition("static function show(", "show")
  },
  {
    name: "definition of a module function whose body holds a lambda",
    method: "display/definition",
    marker: "findName([",
    cursor: 1,
    check: expectDefinition("function findName(", "findName")
  },
  {
    name: "definition of a method with a default value",
    method: "display/definition",
    marker: "withDefault() +",
    cursor: 1,
    check: expectDefinition("static function withDefault(", "withDefault")
  },
  {
    name: "definition of an async method",
    method: "display/definition",
    marker: "delayed(plain)",
    cursor: 1,
    check: expectDefinition("static function delayed(", "delayed")
  },
  {
    name: "definition of an object-literal key",
    method: "display/definition",
    marker: "label: \"direct\"",
    cursor: 2,
    check: expectDefinition("final label: String;", "label")
  },
  {
    name: "hover on an object-literal key",
    method: "display/hover",
    marker: "label: \"direct\"",
    cursor: 2,
    check: expectHover("ClassField", "label", "String", "label: \"direct\"",
      "label")
  },
  {
    name: "hover outside markup (control)",
    method: "display/hover",
    marker: "plain > show",
    cursor: 1,
    check: expectHover("Local", "plain", "Int", "plain > show", "plain")
  },
  // Classic JavaScript output runs the same macros.
  {
    name: "classic: hover on an attribute value",
    method: "display/hover",
    hxml: classicBuild,
    marker: "label={greeting}",
    cursor: 9,
    check: expectHover("Local", "greeting", "String", "label={greeting}",
      "greeting")
  },
  {
    name: "classic: definition of a method parameter",
    method: "display/definition",
    hxml: classicBuild,
    marker: "argName.length",
    cursor: 2,
    check: expectDefinition("show(argName: String)", "argName")
  },
  {
    name: "classic: definition of a catch variable",
    method: "display/definition",
    hxml: classicBuild,
    marker: "return failure;",
    cursor: 8,
    check: expectDefinition("catch (failure:String)", "failure")
  },
  {
    name: "classic: definition of a tag that names a module field of the package",
    method: "display/definition",
    hxml: classicBuild,
    marker: "<Meter level={1} />",
    cursor: 2,
    check: expectDefinition("function Meter(", "Meter", meterFile)
  },
  {
    name: "classic: definition of a local variable used as a tag",
    method: "display/definition",
    hxml: classicBuild,
    marker: "<Card label=\"aliased\" />",
    cursor: 2,
    check: expectDefinition("final Card = Badge", "Card")
  }
];

/**
 * Prop-name questions asked again of the classic JavaScript build. The HXX
 * macro builds the answers, and both builds run it.
 */
const classicPropNameQuestions: ReadonlyArray<Question> = [
  "hover on a prop name of a function component",
  "definition of a prop name of a component class",
  "completion inside a prop name of a generic component",
  "hover on a prop name of an intrinsic element",
  "completion in an empty attribute slot",
  "completion in the slot after a boolean attribute",
  "hover on a prop name that the props type does not declare"
].map((name) => {
  const found = authoredQuestions.find((candidate) => candidate.name === name);
  ok(found !== undefined, `no display question named ${name}`);
  return { ...found, name: `classic: ${name}`, hxml: classicBuild };
});

const questions: ReadonlyArray<Question> = [
  ...authoredQuestions,
  ...classicPropNameQuestions
];

/** The JSON-RPC request and command arguments for one question. */
function displayArgs(question: Question): string[] {
  const source = bufferFor(question);
  const offset = uniqueIndex(source, question.marker) + question.cursor;
  const request = {
    jsonrpc: "2.0",
    id: 1,
    method: question.method,
    params: {
      file: question.file ?? sourceFile,
      offset,
      wasAutoTriggered: false,
      ...(question.edit === undefined ? {} : { contents: source })
    }
  };
  return [question.hxml ?? typescriptBuild, "--display", JSON.stringify(request)];
}

function answerOf(question: Question, output: string): unknown {
  try {
    const response = object(JSON.parse(output), "response");
    ok(response.error === undefined,
      `protocol error: ${JSON.stringify(response.error)}`);
    return object(response.result, "response result").result;
  } catch (failure) {
    throw new Error(`${question.name}: ${String(failure)}\n${output}`);
  }
}

/**
 * Asks one question in a new `haxe` process, or through the compilation
 * server at `connect`. Display answers can be megabytes (a toplevel
 * completion lists every type), so the client output is read in full here
 * rather than through the server helper's bounded log.
 */
function ask(question: Question,
    connect?: { binary: string, port: number }): Promise<unknown> {
  const command = connect?.binary ?? "haxe";
  const args = connect === undefined
    ? displayArgs(question)
    : ["--connect", `127.0.0.1:${connect.port}`, ...displayArgs(question)];
  return new Promise((resolve, reject) => {
    execFile(command, args,
      { cwd: repoRoot, encoding: "utf8", maxBuffer: 64 * 1024 * 1024 },
      (error, stdout, stderr) => {
        const output = `${stdout}${stderr}`.trim();
        if (error !== null) {
          reject(new Error(`${question.name}: haxe failed:\n${output}`));
          return;
        }
        try {
          resolve(answerOf(question, output));
        } catch (failure) {
          reject(failure);
        }
      });
  });
}

function failureText(question: Question, failure: unknown): string {
  return `${question.name}: ${failure instanceof Error
    ? failure.message
    : String(failure)}`;
}

async function askAllCold(): Promise<void> {
  const failures: string[] = [];
  let next = 0;
  const workerCount = Math.max(1, Math.min(4, availableParallelism() - 1));
  async function worker(): Promise<void> {
    while (next < questions.length) {
      const question = questions[next++];
      try {
        question.check(await ask(question), bufferFor(question));
      } catch (failure) {
        failures.push(failureText(question, failure));
      }
    }
  }
  await Promise.all(Array.from({ length: workerCount }, () => worker()));
  strictEqual(failures.length, 0,
    `${failures.length} display question(s) failed:\n${failures.join("\n\n")}`);
}

function question(name: string): Question {
  const found = questions.find((candidate) => candidate.name === name);
  ok(found !== undefined, `no display question named ${name}`);
  return found;
}

/**
 * Questions for a compilation server that has already built the fixture.
 *
 * On a server, Haxe keeps the typed module of each built file and, for an
 * editor request, types only the field under the cursor again from its
 * unprocessed syntax (`DisplayTexpr.check_display_file`), without build
 * macros. Inside markup, that used to fail with "Markup literals must be
 * processed by a macro". `Plain.hx` holds no markup and must keep that fast
 * path.
 */
const warmQuestions: ReadonlyArray<Question> = [
  question("hover on an attribute value"),
  question("definition of a component tag"),
  question("definition of a tag that names a module field of the package"),
  question("field completion inside a field name"),
  question("toplevel completion of an unfinished tag name"),
  question("definition of a local variable used as a tag"),
  question("hover on a callback parameter in a callback body"),
  question("definition of an object-literal key"),
  question("definition of a module function whose body holds a lambda"),
  question("hover on a prop name of a function component"),
  question("definition of a prop name of a component class"),
  question("completion inside a prop name of a generic component"),
  question("hover on a prop name of an intrinsic element"),
  question("completion in an empty attribute slot"),
  question("definition of a prop name that the props type does not declare"),
  {
    name: "definition in a file without markup",
    method: "display/definition",
    file: plainFile,
    marker: "plainArg * 2",
    cursor: 2,
    check: expectDefinition("twice(plainArg: Int)", "plainArg", plainFile)
  }
];

async function askWarm(connect: { binary: string, port: number },
    label: string, asked: ReadonlyArray<Question>): Promise<string[]> {
  const failures: string[] = [];
  for (const entry of asked) {
    try {
      entry.check(await ask(entry, connect), bufferFor(entry));
    } catch (failure) {
      failures.push(`${label} ${failureText(entry, failure)}`);
    }
  }
  return failures;
}

/**
 * Builds the fixture through one owned compilation server, then asks the
 * warm questions; repeats one question after a `--no-output` build, the
 * other way editors build. The server is always stopped.
 */
async function askAllWarm(): Promise<void> {
  const compiler = selectedHaxeCompiler(repoRoot);
  const server = await OwnedHaxeCompilerServer.start(repoRoot, compiler);
  server.installSignalCleanup();
  const connect = { binary: compiler.binary, port: server.port };
  try {
    const build = await server.compile([typescriptBuild], "warm build",
      300_000);
    strictEqual(build.code, 0,
      `warm build failed:\n${build.stdout}${build.stderr}\n${server.logs}`);
    const failures = await askWarm(connect, "warm:", warmQuestions);
    const noOutput = await server.compile([typescriptBuild, "--no-output"],
      "warm --no-output build", 300_000);
    strictEqual(noOutput.code, 0,
      `warm --no-output build failed:\n${noOutput.stdout}${noOutput.stderr}`);
    failures.push(...await askWarm(connect, "warm after --no-output:",
      [question("hover on an attribute value")]));
    strictEqual(failures.length, 0,
      `${failures.length} warm display question(s) failed:\n`
      + failures.join("\n\n"));
  } finally {
    await server.stop();
  }
}

function compile(hxml: string, defines: ReadonlyArray<string> = []) {
  return spawnSync("haxe", [hxml, ...defines.flatMap((define) => ["-D", define])],
    { cwd: repoRoot, encoding: "utf8" });
}

for (const hxml of [typescriptBuild, classicBuild]) {
  const build = compile(hxml);
  strictEqual(build.status, 0,
    `${hxml} must compile normally:\n${build.stdout}${build.stderr}`);
}

// The display-only paths must not hide a real error from a normal build.
for (const [define, message] of [
  ["display_protocol_unknown_tag", "Unknown identifier : Bad"],
  ["display_protocol_empty_section", "Empty `{}` expression in jsx()"]
] as const) {
  const failing = compile(typescriptBuild, [define]);
  const output = `${failing.stdout}${failing.stderr}`;
  strictEqual(failing.status === 0, false,
    `a normal build with -D ${define} must fail`);
  ok(output.includes(message),
    `a normal build with -D ${define} must report ${message}:\n${output}`);
}

await askAllCold();
await askAllWarm();

console.log(`display-protocol:ok (${questions.length} exact cold answers and `
  + `${warmQuestions.length + 1} through a compilation server; genes-ts and `
  + "classic builds; unknown tag and empty section still fail a normal build)");
