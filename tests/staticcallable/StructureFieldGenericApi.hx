package tests.staticcallable;

/**
 * Package-neutral fixture for anonymous structure fields with their own type
 * parameters.
 *
 * A structure field such as `{function sel<U>(item: U): U;}` declares `U`
 * locally on `sel`, not on the enclosing static method. Genes must therefore:
 * - keep `U` / `W` out of the enclosing static's generic parameter list;
 * - preserve constraints on `sel`'s own `<W extends ...>` declaration in both
 *   TypeScript and classic `.d.ts` output;
 * - retain and import named types referenced by those constraints; and
 * - keep outer type parameters referenced inside a structure field's
 *   constraint bound on the enclosing static without defaulting them to
 *   `never`.
 */
@:keep
class StructureFieldGenericApi {
  /** Unconstrained generic structure field: must not leak `<U>` onto `call`. */
  public static function call(api: {function sel<U>(item: U): U;},
      n: Int): Int {
    return api.sel(n);
  }

  /** Structural constraint on a structure field's type parameter. */
  public static function wide(api: {function sel<W: {w: Int}>(item: W): Int;}): Int {
    return api.sel({w: 1});
  }

  /** Imported-type constraint on a structure field's type parameter. */
  public static function importedConstraint(api: {function sel<W: StaticConstraint<String>>(item: W): String;},
      value: StaticConstraint<String>): String {
    return api.sel(value);
  }

  /** Outer parameter referenced through a structure field's constraint. */
  public static function outerFromConstraint<Outer>(api: {function sel<W: StaticConstraint<Outer>>(item: W): Outer;},
      value: StaticConstraint<Outer>): Outer {
    return api.sel(value);
  }
}
