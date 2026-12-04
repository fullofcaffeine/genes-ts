# Editor display-protocol evidence

An editor asks the Haxe compiler about one cursor position at a time: hover,
go-to-definition, and completion. This fixture checks the answers inside HXX
markup and for names that Genes' build macros process.

`src/display_protocol/Main.hx` holds a component, markup with an attribute
expression, a typed callback, nested markup inside a callback, and a local
variable used as a tag, plus plain Haxe with a method parameter, a local
function, a default value, a catch variable, and an `@:async` function.
Definition answers must select the declared name, not the whole
declaration. `build.hxml` compiles it to TSX and
`build-classic.hxml` to classic JavaScript.

`yarn test:display-protocol` compiles both builds, then sends each question as
one cold `haxe <build> --display <json>` call and compares the exact answer:
the kind, name, type, and range of a hover; the range of a definition; and the
names and kinds of completion items. Some questions send an unsaved editor
buffer, for example an unfinished tag name `<Bad|`. A normal build with
`-D display_protocol_unknown_tag` must still fail with Haxe's
`Unknown identifier : Bad`.

The questions name text markers in the source. Keep the marked text when you
edit `Main.hx`, or update `scripts/test-display-protocol.ts` with it.

See the "Editor support" section of `docs/typescript-target/REACT_HXX.md`.
