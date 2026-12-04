/**
 * Proves that editor requests answer inside HXX markup and find parameters.
 *
 * Why: an editor (for example VS Code with the Haxe extension) asks the Haxe
 * compiler about one cursor position through the display protocol: hover,
 * go-to-definition, and completion. Genes runs macros on every module, and
 * those macros decide what the compiler can still see. Inside inline markup,
 * hover and definition used to fail with "jsx() expects a string literal",
 * completion listed every compiler metadata name, an unfinished tag name
 * failed as an unknown identifier, and go-to-definition on any function
 * parameter answered `[null]`.
 *
 * What: each question below is one cold `haxe build.hxml --display <json>`
 * call against `tests/display-protocol`. Every answer is compared exactly:
 * the kind, name, and type of a hover item; the source range of a hover and
 * of a definition; and the names and kinds of completion items. A substring
 * match on the answer would also accept a hover on the markup literal
 * itself, so none is used. A normal build of the same source must compile,
 * and a normal build with an unknown tag must still fail with Haxe's error.
 *
 * How: a question names a unique marker in the source and the cursor offset
 * inside it; the expected source range names a marker and the target text
 * inside it, and is converted to the protocol's zero-based line and
 * character. Questions with `edit` send an unsaved editor buffer
 * (`contents`). Independent questions run a few at a time; display requests
 * write no output, so they cannot disturb each other.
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

const scriptDirectory = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = path.resolve(scriptDirectory, "../..");
const sourceFile = "tests/display-protocol/src/display_protocol/Main.hx";
const typescriptBuild = "tests/display-protocol/build.hxml";
const classicBuild = "tests/display-protocol/build-classic.hxml";
const savedSource = readFileSync(path.join(repoRoot, sourceFile), "utf8");

type Method = "display/hover" | "display/definition" | "display/completion";

type Position = { readonly line: number; readonly character: number };
type Range = { readonly start: Position; readonly end: Position };

/** An unsaved editor buffer: `from` replaced by `to` in the saved file. */
type Edit = { readonly from: string; readonly to: string };

type Question = {
  readonly name: string;
  readonly method: Method;
  readonly hxml?: string;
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

function bufferFor(edit: Edit | undefined): string {
  if (edit === undefined)
    return savedSource;
  strictEqual(savedSource.split(edit.from).length, 2,
    `edit text must occur once: ${edit.from}`);
  return savedSource.replace(edit.from, edit.to);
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

function expectHover(kind: string, name: string, type: string,
    marker: string, target: string) {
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

function expectDefinition(marker: string, target: string) {
  return (result: unknown): void => {
    const locations = array(result, "definition result");
    strictEqual(locations.length, 1,
      `one definition expected: ${JSON.stringify(result)}`);
    const location = object(locations[0], "definition location");
    ok(String(location.file).endsWith(sourceFile),
      `definition file: ${String(location.file)}`);
    deepStrictEqual(location.range, rangeOf(savedSource, marker, target),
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

const questions: ReadonlyArray<Question> = [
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
    cursor: 8,
    check: expectNoAnswer
  },
  {
    name: "hover on a prop name (not answered yet)",
    method: "display/hover",
    marker: "<Badge label={greeting} />",
    cursor: 9,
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
    name: "classic: definition of a local variable used as a tag",
    method: "display/definition",
    hxml: classicBuild,
    marker: "<Card label=\"aliased\" />",
    cursor: 2,
    check: expectDefinition("final Card = Badge", "Card")
  }
];

function ask(question: Question): Promise<unknown> {
  const source = bufferFor(question.edit);
  const offset = uniqueIndex(source, question.marker) + question.cursor;
  const request = {
    jsonrpc: "2.0",
    id: 1,
    method: question.method,
    params: {
      file: sourceFile,
      offset,
      wasAutoTriggered: false,
      ...(question.edit === undefined ? {} : { contents: source })
    }
  };
  const hxml = question.hxml ?? typescriptBuild;
  return new Promise((resolve, reject) => {
    execFile("haxe", [hxml, "--display", JSON.stringify(request)],
      { cwd: repoRoot, encoding: "utf8", maxBuffer: 64 * 1024 * 1024 },
      (error, stdout, stderr) => {
        const output = `${stdout}${stderr}`.trim();
        if (error !== null) {
          reject(new Error(`${question.name}: haxe failed:\n${output}`));
          return;
        }
        try {
          const response = object(JSON.parse(output), "response");
          ok(response.error === undefined,
            `protocol error: ${JSON.stringify(response.error)}`);
          resolve(object(response.result, "response result").result);
        } catch (failure) {
          reject(new Error(`${question.name}: ${String(failure)}\n${output}`));
        }
      });
  });
}

async function askAll(): Promise<void> {
  const failures: string[] = [];
  let next = 0;
  const workerCount = Math.max(1, Math.min(4, availableParallelism() - 1));
  async function worker(): Promise<void> {
    while (next < questions.length) {
      const question = questions[next++];
      try {
        question.check(await ask(question), bufferFor(question.edit));
      } catch (failure) {
        failures.push(`${question.name}: ${failure instanceof Error
          ? failure.message
          : String(failure)}`);
      }
    }
  }
  await Promise.all(Array.from({ length: workerCount }, () => worker()));
  strictEqual(failures.length, 0,
    `${failures.length} display question(s) failed:\n${failures.join("\n\n")}`);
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

// The display-only tag path must not hide a real error from a normal build.
const unknownTag = compile(typescriptBuild, ["display_protocol_unknown_tag"]);
strictEqual(unknownTag.status === 0, false,
  "a normal build with an unknown tag must fail");
ok(`${unknownTag.stdout}${unknownTag.stderr}`.includes("Unknown identifier : Bad"),
  `a normal build must report the unknown tag:\n${unknownTag.stdout}${unknownTag.stderr}`);

await askAll();

console.log(`display-protocol:ok (${questions.length} exact display answers; `
  + "genes-ts and classic builds; unknown tag still fails a normal build)");
