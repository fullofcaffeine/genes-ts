import {deepStrictEqual, strictEqual} from "node:assert";
import React from "react";
import {EnumControl} from "./out/classic/react_hooks/EnumState.js";
import {renderToStaticMarkup} from "react-dom/server";
import {Counter} from "./out/classic/react_hooks/Main.js";
import {BlockEdit} from "./out/classic/react_hooks/GutenbergBlock.js";
import * as privateComponents from "./out/classic/react_hooks/PrivateComponent.js";
import {FormattedLabel} from "./out/classic/react_hooks/CallableStateReplacement.js";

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

console.log("React state projection runtime evidence passed");
