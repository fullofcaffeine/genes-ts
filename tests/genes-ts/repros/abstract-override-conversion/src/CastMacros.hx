import haxe.macro.Context;
import haxe.macro.Expr;

/** Macros that write a cast, with each position that a macro can give it. */
class CastMacros {
  public static macro function ownPosition(value: Expr): Expr
    return macro cast $value;

  public static macro function valuePosition(value: Expr): Expr
    return macro @:pos(value.pos) cast $value;

  public static macro function callPosition(value: Expr): Expr
    return macro @:pos(Context.currentPos()) (cast $value : Types.Href);
}
