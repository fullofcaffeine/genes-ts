package genes.react;

/** Compiler-only indexed storage used by the public tuple projection. */
@:genes.compilerInternal
private typedef Tuple3Storage<A, B, C> = {
  @:native("[0]")
  var first: A;

  @:native("[1]")
  var second: B;

  @:native("[2]")
  var third: C;
}

/**
 * Zero-runtime view of a mutable JavaScript three-element tuple.
 *
 * Why: some React Hooks, such as `useActionState`, return three values with
 * three different types. `Array<A | B | C>` would lose which type belongs to
 * which position.
 *
 * What: `first`, `second`, and `third` keep the exact element types, while
 * generated TypeScript receives `[A, B, C]`.
 *
 * How: this works like `Tuple2`. The abstract erases to the host tuple, and
 * computed `@:native` member names lower its inline accessors to `[0]`, `[1]`,
 * and `[2]`. No wrapper is allocated.
 */
@:ts.type("[$0, $1, $2]")
abstract Tuple3<A, B, C>(Tuple3Storage<A, B, C>) {
  public var first(get, set): A;
  public var second(get, set): B;
  public var third(get, set): C;

  inline function get_first(): A {
    return this.first;
  }

  inline function set_first(value: A): A {
    return this.first = value;
  }

  inline function get_second(): B {
    return this.second;
  }

  inline function set_second(value: B): B {
    return this.second = value;
  }

  inline function get_third(): C {
    return this.third;
  }

  inline function set_third(value: C): C {
    return this.third = value;
  }
}
