import {deepStrictEqual, ok, strictEqual, throws} from "node:assert";
import React from "react";
import {EnumControl} from "./out/classic/react_hooks/EnumState.js";
import {renderToStaticMarkup} from "react-dom/server";
import {Counter} from "./out/classic/react_hooks/Main.js";
import {BlockEdit} from "./out/classic/react_hooks/GutenbergBlock.js";
import * as privateComponents from "./out/classic/react_hooks/PrivateComponent.js";
import {
  FallbackFormattedLabel,
  FormattedLabel
} from "./out/classic/react_hooks/CallableStateReplacement.js";
import {
  SignupPage,
  useBrowserVisitorCount,
  useInstantSignup
} from "./out/classic/react_hooks/Signup.js";

strictEqual(Object.hasOwn(privateComponents, "PrivateNote"), false,
  "private Haxe components are not public ESM bindings");
strictEqual(
  renderToStaticMarkup(React.createElement(privateComponents.PublicNote, {title: "Hidden helper"})),
  "<article>Hidden helper</article>",
  "public parent renders its private component and hook state through React"
);

strictEqual(
  renderToStaticMarkup(React.createElement(Counter, {initial: 3})),
  "<button> Count 3</button>",
  "projected component state renders through React"
);
strictEqual(
  renderToStaticMarkup(React.createElement(BlockEdit, {
    attributes: {title: "Projection"}
  })),
  '<button aria-pressed="false">Projection</button>',
  "projected Gutenberg-shaped state renders through React"
);


strictEqual(renderToStaticMarkup(React.createElement(EnumControl, {})),
  "<button>canvas</button>", "omitted enum prop uses the default");
strictEqual(renderToStaticMarkup(React.createElement(EnumControl, {initial: "document"})),
  "<button>document</button>", "explicit enum prop survives state initialization");
strictEqual(renderToStaticMarkup(React.createElement(EnumControl, {replacement: "document"})),
  "<button>document</button>", "React applies a typed state replacement");

// A function stored in State must be kept as the new value. If State.set
// passed it to React's dispatcher directly, React would call it as an updater
// with the previous formatter, and `replacementCalls` would hold a function.
const replacementCalls = [];
const bracket = (text) => {
  replacementCalls.push(text);
  return `[${text}]`;
};
strictEqual(
  renderToStaticMarkup(React.createElement(FormattedLabel, {
    label: "ready",
    initial: (text) => text,
    replacement: bracket
  })),
  "<output>[ready]</output>",
  "React stores a replacement function as the new State value"
);
deepStrictEqual(replacementCalls, ["ready"],
  "the stored function runs only as the formatter, never as an updater");

const fallbackReplacementCalls = [];
const angleBracket = (text) => {
  fallbackReplacementCalls.push(text);
  return `<${text}>`;
};
strictEqual(
  renderToStaticMarkup(React.createElement(FallbackFormattedLabel, {
    label: "fallback",
    initial: (text) => text,
    replacement: angleBracket
  })),
  "<output>&lt;fallback&gt;</output>",
  "whole-State fallback stores a replacement function into nullable State"
);
deepStrictEqual(fallbackReplacementCalls, ["fallback"],
  "whole-State fallback runs the stored function only as formatter, never as updater");

// useId, useSyncExternalStore, useActionState, and Suspense (Signup.hx).
const signup = renderToStaticMarkup(
  React.createElement(SignupPage, {greeting: "Hello"})
);
const labelFor = /<label for="([^"]+)">Email<\/label>/.exec(signup)?.[1];
const inputId = /<input id="([^"]+)" name="email"\/>/.exec(signup)?.[1];
ok(labelFor !== undefined && labelFor === inputId,
  "useId gives the label and the input one shared identifier");
ok(signup.includes("<p>Hello, 0 visitors</p>"),
  "ActionState.state reads the initial state; the server snapshot is used");
ok(signup.includes("<button>Join</button>"),
  "ActionState.pending is false before any action runs");
ok(!signup.includes("Loading the signup form"),
  "Suspense renders its children when nothing is loading");

/** A child that never finishes loading, so its boundary must show the fallback. */
function NeverReady() {
  React.use(new Promise(() => {}));
  return null;
}
const loading = renderToStaticMarkup(
  React.createElement(SignupPage, {greeting: "Hello"},
    React.createElement(NeverReady))
);
ok(loading.startsWith("<p>Loading the signup form</p>")
  && !loading.includes("<form"),
  "Suspense shows its fallback, in place of the form, while a child loads");

/** Reads the browser-only store Hook during server rendering. */
function BrowserVisitors() {
  return String(useBrowserVisitorCount());
}
throws(() => renderToStaticMarkup(React.createElement(BrowserVisitors)),
  /Missing getServerSnapshot/,
  "the two-argument form passes no server snapshot (not null) to React");

/** Reads the positions that ActionState names state, dispatch, and pending. */
function InstantSignup() {
  const [state, dispatch, pending] = useInstantSignup({
    accepted: 2,
    message: "Ready"
  });
  return `${state.message}:${state.accepted}:${typeof dispatch}:${pending}`;
}
strictEqual(renderToStaticMarkup(React.createElement(InstantSignup)),
  "Ready:2:function:false",
  "React returns [state, dispatch, pending] in the order ActionState reads");

console.log("React Hook and Suspense runtime evidence passed");
