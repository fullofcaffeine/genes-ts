package tests.staticcallable;

typedef FieldReturning<Outer> = {
  function sel<T>(item: T, fallback: Outer): Outer;
}

enum abstract FieldConstraintTone(String) {
  var Calm = "calm";
  var Loud = "loud";
}

typedef ToneConstraintApi = {
  function sel<W: {tone: FieldConstraintTone}>(item: W): FieldConstraintTone;
}

/**
 * Same-module enum sharing parameter name `T` with `FieldReturning.sel<T>`.
 * Proves position-qualified parameter keys keep `T` marked used on `Action<T>`.
 */
@:keep
enum StructureFieldAction<T> {
  Apply(api: { > FieldReturning<T>, tag: Int}, fallback: T);
}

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

  /** Ordinary Haxe optional generic structure field (`(<U>(...) => ...) | null`). */
  public static function optionalField(api: {@:optional function sel<U>(item: U): U;},
    n: Int): Int {
    final sel = api.sel;
    return sel == null ? n : sel(n);
  }

  /** `@:ts.optional` generic structure field (`(<U>(...) => ...) | undefined`). */
  public static function tsOptionalField(api: {@:ts.optional @:optional function sel<U>(item: U): U;},
      n: Int): Int {
    final sel = api.sel;
    return sel == null ? n : sel(n);
  }

  /**
   * Same-named outer `<T>` extended into a field that declares its own `<T>`.
   * The inner field parameter must rename to `<T_1>` so it does not capture
   * the outer `T` used for `fallback` and the return type.
   */
  public static function sameNameOuter<T>(api: { > FieldReturning<T>, tag: Int},
    fallback: T): T {
    return api.sel(1, fallback);
  }

  /** Runs a same-module enum carrying a same-named generic structure field. */
  public static function runAction<T>(action: StructureFieldAction<T>): T {
    return switch action {
      case Apply(api, fallback): api.sel(1, fallback);
    };
  }

  /** Enum abstract referenced inside a structure field's type-parameter constraint. */
  public static function enumAbstractConstraint(api: {function sel<W: {tone: FieldConstraintTone}>(item: W): FieldConstraintTone;}): FieldConstraintTone {
    return api.sel({tone: FieldConstraintTone.Calm});
  }

  /** Named typedef carrying an enum-abstract constraint on a generic structure field. */
  public static function typedefEnumAbstractConstraint(api: ToneConstraintApi): FieldConstraintTone {
    return api.sel({tone: FieldConstraintTone.Loud});
  }
}
