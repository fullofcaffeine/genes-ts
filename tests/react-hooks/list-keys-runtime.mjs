/**
 * Asks React itself which generated lists lack keys.
 *
 * Why: `GTS-REACT-KEY-001` claims to report exactly the lists that React
 * warns about. React is the independent judge of that claim, so this script
 * renders the compiled fixtures with React's development build and reads the
 * warnings that React writes to `console.error`.
 *
 * What: `positive` renders every function of `ListKeys` (compiled with
 * `-D genes.react.list_keys=error`) and requires no key warning and the
 * expected markup.
 * `negative` renders every function of `ListKeysNegative` (compiled with
 * `-D genes.react.list_keys=off`) and requires one key warning for each.
 *
 * How: `renderToStaticMarkup` runs React's server renderer, which reports a
 * missing key in development mode. NODE_ENV is not `production` here, so
 * Node loads React's development build.
 */
import {deepStrictEqual, ok, strictEqual} from "node:assert";
import {renderToStaticMarkup} from "react-dom/server";

const mode = process.argv[2];
const keyWarning = /Each child in a list should have a unique "key" prop/;

/** Renders one fixture function and returns its markup and key warnings. */
function render(fixture, name) {
  const errors = [];
  const original = console.error;
  console.error = (...values) => errors.push(values.map(String).join(" "));
  try {
    const markup = renderToStaticMarkup(fixture[name]());
    return {markup, keyWarnings: errors.filter((value) => keyWarning.test(value))};
  } finally {
    console.error = original;
  }
}

if (mode === "positive") {
  const {ListKeys} = await import("./out/classic/react_hooks/ListKeys.js");
  const expected = {
    keyedMap: "<ul><li>Alpha</li><li>Beta</li></ul>",
    keyedMapBlockBody: "<ul><li>ALPHA</li><li>BETA</li></ul>",
    keyedArrayLiteral: "<ul><li>first</li><li>second</li></ul>",
    keyedPush: "<ul><li>start</li><li>next</li><li>Alpha</li><li>Beta</li></ul>",
    keyedComprehension: "<ul><li>Alpha</li><li>Beta</li></ul>",
    keyedFilteredComprehension: "<ul><li>alpha</li><li>beta</li></ul>",
    keyedNested: "<ul><li><ol><li>x</li><li>y</li></ol></li><li><ol><li>z</li></ol></li></ul>",
    keyedFragment: "<dl><dt>Alpha</dt><dd>a</dd><dt>Beta</dt><dd>b</dd></dl>",
    keyedComponent: "<div><span>Alpha</span><span>Beta</span></div>",
    keyedSpread: "<div><span>Alpha</span><span>Beta</span></div>",
    keyedConditional: "<ul><li>first</li><li>first</li><li>Beta</li></ul>",
    keyedLambdaMap: "<ul><li>Alpha</li><li>Beta</li></ul>",
    keyedMapWithIndex: "<ul><li>0</li><li>1</li></ul>",
    singleChild: "<div><span>only</span></div>",
    fixedChildren: "<ul><li>one</li><li>two</li></ul>",
    conditionalChild: "<div><b>yes</b></div>",
    localChild: "<p><em>local</em></p>",
    propertyElement: "<section><b>slot</b></section>",
    stringArrays: '<p class="first second">Alpha, Beta</p>'
  };
  for (const [name, markup] of Object.entries(expected)) {
    const result = render(ListKeys, name);
    strictEqual(result.markup, markup, `${name} renders its list through React`);
    deepStrictEqual(result.keyWarnings, [],
      `React reports no missing key for ${name}`);
  }
  console.log(`React list-key runtime evidence passed: ${Object.keys(expected).length} keyed or single-child cases, no React key warning`);
} else if (mode === "negative") {
  const {ListKeysNegative} = await import(
    "./out/list-keys-negative/react_hooks/ListKeysNegative.js"
  );
  const names = Object.getOwnPropertyNames(ListKeysNegative).filter((name) =>
    typeof ListKeysNegative[name] === "function"
    && /^[a-z]/.test(name) && name !== "main");
  ok(names.length > 0, "the negative fixture exports its cases");
  for (const name of names) {
    const result = render(ListKeysNegative, name);
    ok(result.keyWarnings.length > 0,
      `React also reports a missing key for ${name}`);
  }
  console.log(`React list-key runtime evidence passed: React warns for all ${names.length} unkeyed cases`);
  console.log(`cases: ${names.join(",")}`);
} else {
  throw new Error(`expected mode positive or negative, got ${mode}`);
}
