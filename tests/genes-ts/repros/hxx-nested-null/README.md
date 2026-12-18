# `null` inside an inline prop object

HXX checks props in Haxe. Haxe types the object in
`details={{note: null, ratio: 1.5}}` before HXX compares it with the prop, so
the type of `note` is still open at that point. HXX rejects open types, so this
valid code failed:

```text
[GTS-HXX-TYPE-001] HXX values must have a resolved concrete Haxe type; received
`{ ratio : Float, note : Null<Unknown<0>> }`.
```

The author had to write a typed local variable, although the prop already
declares the type.

HXX now takes the type of a nested `null` from the prop. The rule is the one for
a `null` that is the whole prop value, so a field that does not accept `null`
is an error, and the error points at that `null`.

`src/NestedNull.hx` covers objects, objects inside objects, lists, conditional
values, a React node, and a generic component. `check.mjs` builds TSX and classic
JavaScript, checks the TSX with each supported TypeScript version, and compares
the HTML of both outputs.

The rejected cases are in `tests/genes-ts/snapshot/react/negative/Negative.hx`
under `hxx_negative_nested_null_*` and `hxx_negative_style_null`.

## Limit

Props are checked in the order in which they are written. In a generic
component, a `null` whose type is the type parameter is still rejected when the
prop that fixes the parameter comes later.
