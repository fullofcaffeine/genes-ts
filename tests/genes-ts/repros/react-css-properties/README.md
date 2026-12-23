# The full React style type in HXX

HXX checks a `style` object in Haxe, before any TypeScript exists. The type that
it used was a hand-written list of 39 properties. Ordinary styles failed,
although React accepts them:

```haxe
<div style={{boxShadow: "0 1px 2px rgba(0, 0, 0, 0.2)", color: "red"}}>card</div>
```

```text
[GTS-HXX-PROP-002] <div> property `style` expects `genes.react.CSSProperties`
but received `{ color : String, boxShadow : String }`.
```

`genes.react.CSSProperties` is now generated from `React.CSSProperties` in the
installed `@types/react`, which takes its property list from `csstype`. It has
every standard, SVG and vendor property that React declares. Deprecated ones are
included: TypeScript accepts them, and some are still needed. For example,
`WebkitLineClamp` has no effect without `WebkitBoxOrient`. The type stays closed:
there is no string key, no `Dynamic` and no cast.

A property that accepts any number in React takes `String`, `Int` or `Float`.
Each other property takes `String`. Haxe does not check the keywords of a
property. In `flexDirection: "colunm"` TypeScript finds the mistake, as before.

## Names that the type does not declare

HXX compares the names in an object literal with the names that the prop
declares, also in objects and lists inside the literal. A misspelled name gets an
error that names it.

This also rejects CSS custom properties such as `--accent`. They used to pass:
Haxe accepts `{"--accent": "red"}`, but it leaves the field out of the object's
type, because the name is not a Haxe identifier. The comparison of types could
not see it. React's type does not declare custom properties either. Set a fixed
value in a stylesheet and select it with `className`.

The rule applies to every prop that declares its fields, not only to `style`. It
skips a type parameter, because the literal itself gives that type its fields,
and a union such as `EitherType<Meta, String>`. It cannot see such a name when the
object comes from a variable.

## What the fixture checks

`check.mjs` first checks that the committed type matches the installed React
types. It then writes one style object that uses every property, and one that
gives a number to every property that takes one. Haxe must accept both, and so
must React's own types on all three TypeScript lanes. It also checks typed
`CSSProperties` values and functions built outside markup (combining keyword
and `NumberLike` properties), direct `NumberLike`, `Key`, and `FormValue`
values, wrapper-free TSX output with no `as` or `unsafeCast`, and negative
controls confirming that `OneOf3` rejects unrelated types and forbids implicit
unwrapping. Last, it renders the cards from the TSX output and from the classic
output and compares the HTML.

The rejected cases are in `tests/genes-ts/snapshot/react/negative/Negative.hx`:
a misspelled name, a number where CSS needs text, the Haxe name of a field that
`@:native` renames, and undeclared names in `style`, in an optional prop of a
component, in a nested object, in a list, and in one branch of a condition.

Run `yarn build:scripts`, then
`node tests/genes-ts/repros/react-css-properties/check.mjs`, with the repository
Haxe toolchain on `PATH`. `yarn test:genes-ts` also runs it.

After an update of `@types/react` or `csstype`, run `yarn generate:css-properties` and review
the change.
