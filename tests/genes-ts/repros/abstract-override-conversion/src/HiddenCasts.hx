import Types;

/**
 * Casts that Genes cannot see, because the typed tree has the position of the
 * call and not the position of the cast. The plain value is printed, so
 * TypeScript reports each value that it cannot prove.
 */
class HiddenCasts {
  static function main() {}

  @:keep static function inlineFunction(id: String): Href
    return Routes.of(id);

  @:keep static function inlineMethod(route: Routes): Href
    return route.href();

  /** The cast is the receiver of the call. It is not a cast of the result. */
  @:keep static function castReceiver(route: Routes): Href
    return (cast route : Routes).href();

  /** Haxe checks this cast at run time and then calls `WrongFlag.fromFlag`. */
  @:keep static function checkedCast(value: Dynamic): WrongFlag
    return cast(value, Bool);

  @:keep static function checkedCastInParentheses(value: Dynamic): WrongFlag
    return (cast(value, Bool));

  @:keep static function checkedChoice(first: Bool, value: Dynamic): WrongFlag
    return cast(first ? value : null, Bool);

  /** The cast gives a `Bool`. Haxe then converts it. */
  @:keep static function castToFromType(value: Int): WrongFlag
    return (cast value : Bool);

  @:keep static function castToFromTypeTwice(value: Int): WrongFlag
    return ((cast value : Bool) : WrongFlag);

  @:keep static function valuePosition(value: String): Href
    return CastMacros.valuePosition(value);

  @:keep static function callPosition(value: String): Href
    return CastMacros.callPosition(value);
}

@:ts.type("`/x/${string}`")
abstract WrongFlag(String) {
  inline function new(value: String)
    this = value;

  @:from static inline function fromFlag(flag: Bool): WrongFlag
    return new WrongFlag(flag ? "/x/yes" : "/y/no");
}
