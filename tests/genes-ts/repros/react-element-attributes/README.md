# The attributes and events of HTML elements

HXX checks each attribute before it prints any TypeScript. Many elements had
only the attributes that all elements share, so valid React code was rejected:

```haxe
<time dateTime="2026-12-19">today</time>
// GTS-HXX-PROP-001: <time> does not declare a `dateTime` property.
```

Now each element accepts the attributes that React declares for it. `area`,
`base` and `canvas` are new. The ref of a `canvas` has the type of the canvas.

All elements also accept React's shared attributes, such as `inert` and
`inputMode`, and its events, such as `onPaste` and `onPointerMove`. Each event has
its own members: `event.metaKey` in a key handler was rejected before.

## What HXX leaves out

- Attributes and elements that are obsolete or not in the HTML standard, such as
  `cellPadding` on `table`, `frameBorder` on `iframe`, and `center`. Use CSS.
  `type` on `style` and `charSet` on `script` still work in browsers, but they
  have no effect.
- `default` on `track`, because `default` is a keyword in Haxe.
- Attributes and events that browsers no longer support or that React keeps for
  old code, such as `contextMenu`, `onKeyPress` and `onDragExit`.
- RDFa attributes on every element, such as `about` and `typeof`. `meta` accepts
  `property`.
- `popoverTarget` on elements other than `button` and `input`.
- The `…Capture` handlers, such as `onClickCapture`.
- `onResize` on `video`.
- `webview` and `noindex`, which are not HTML elements.
- Members of events that are obsolete, such as `keyCode`, or that do nothing in
  React 19, such as `persist`. `target` is missing only on `SyntheticEvent`,
  because Haxe does not let `ChangeEvent` give it a more exact type.

The complete list is in `check.mjs`.

## What the check does

1. It compares the tags, the attributes, the event of each handler and the
   members of each event with `@types/react`. A new React version that adds one
   makes the check fail. Then add it, or add it to the list with a reason.
2. It builds one use of each attribute as TSX, as `createElement` calls and as
   classic JavaScript. Strict TypeScript accepts the first two, and all three
   render the same markup.
3. It makes sure that a wrong type, an attribute of another element, an obsolete
   attribute, and a ref or a handler for another element are still rejected.
4. It checks the types of all bundled tags, also of those that it does not use.
   An ordinary build reads only the types of its own tags, to stay fast.

Run `yarn build:scripts`, then
`node tests/genes-ts/repros/react-element-attributes/check.mjs` with the
repository Haxe toolchain on `PATH`. The main TypeScript acceptance harness also
runs this fixture.
