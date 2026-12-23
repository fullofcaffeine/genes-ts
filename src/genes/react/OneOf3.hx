package genes.react;

/**
 * Closed three-way union for properties such as React's `key`, `NumberLike`,
 * and `FormValue`.
 *
 * Implicit `from` conversions let ordinary Haxe code construct union values
 * (such as `{width: "100%"}` for a typed `CSSProperties` value) without a
 * runtime wrapper, while omitting `to` keeps narrowing explicit. The HXX
 * checker reads the three generic members from `@:genes.jsxUnion`, and
 * `@:ts.type` preserves the matching TypeScript union.
 */
@:genes.jsxUnion
@:ts.type("$0 | $1 | $2")
abstract OneOf3<A, B, C>(Dynamic) from A from B from C {}
