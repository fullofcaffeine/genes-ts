# Editor display-protocol evidence

An editor asks the Haxe compiler about one cursor position at a time: hover,
go-to-definition, and completion. This fixture checks the answers inside HXX
markup and for names that Genes' build macros process.

`src/display_protocol/Main.hx` holds a component, markup with an attribute
expression, a typed callback, nested markup inside a callback, a local
variable used as a tag, and a tag `<Meter>` that names the module-level
function of `Meter.hx` in the same package without an import, plus plain
Haxe with a method parameter, a local function, a default value, a catch
variable, and an `@:async` function.
For prop names, it uses one tag of each kind that HXX checks: the function
component `Badge`, the module-level function `Meter`, the component class `Group` (React's `Fragment` with
`@:genes.jsxComponentProps`), the intrinsic `div`, and the generic component
`Pick`. `key` on `Group` is a prop name that the props type does not
declare, so requests on it must answer nothing.
Definition answers must select the declared name, not the whole
declaration. `build.hxml` compiles it to TSX and
`build-classic.hxml` to classic JavaScript.

`yarn test:display-protocol` compiles both builds, then sends each question as
one cold `haxe <build> --display <json>` call. It then starts one compilation
server, builds through it, and asks a subset again, as an editor does; the
server is stopped afterwards. `Plain.hx` has no markup and checks that its
requests keep Haxe's fast path. Each answer is compared exactly:
the kind, name, type, documentation, and range of a hover; the range of a
definition; and the names and kinds of completion items, with the text that a
chosen prop name replaces. Some questions send an unsaved editor
buffer, for example an unfinished tag name `<Bad|`. A normal build with
`-D display_protocol_unknown_tag` must still fail with Haxe's
`Unknown identifier : Bad`, and one with `-D display_protocol_empty_section`
must still fail with ``Empty `{}` expression in jsx()``.

The questions name text markers in the source. Keep the marked text when you
edit `Main.hx`, or update `scripts/test-display-protocol.ts` with it.

See the "Editor support" section of `docs/typescript-target/REACT_HXX.md`.
