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

HXX now takes the type of such a `null` from the prop. The rule is the one for a
`null` that is the whole prop value, so a field that does not accept `null` is
an error, and the error points at that `null`.

In `["a", null]` the type of the `null` is not open, because Haxe takes it from
the neighbour. HXX leaves such a `null` alone, as before.

`src/NestedNull.hx` covers objects, objects inside objects, lists, conditional
values, a React node, a generic component, and a generic function that uses one.
`check.mjs` builds TSX and classic JavaScript, checks the TSX with each supported
TypeScript version, and compares the HTML of both outputs.

The rejected cases are in `tests/genes-ts/snapshot/react/negative/Negative.hx`
under `hxx_negative_nested_null_*` and `hxx_negative_style_null`.

## Limits

The type of a `null` can be `Null<T>`, where `T` is the type parameter of a
generic component. That `null` is still rejected in three cases. A typed local variable works in each.

- The prop that fixes the type parameter comes later. Props are checked in the
  order in which they are written.
- Only the same object fixes it, as in `pair={{value: null, item: "a"}}`.
- The HXX is in an `inline` function with type parameters of its own. Haxe copies
  the HXX into the caller, where those parameters have other types.
