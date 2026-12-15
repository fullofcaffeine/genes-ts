#if macro
import genes.ts.TsBoundaryPlan;
import haxe.macro.Context;
import haxe.macro.Expr;
#end

/** Checks the unchecked-cast compatibility relation directly in macro context. */
class UncheckedCastBoundaryProbe {
  public static macro function validate(): Expr {
    final targetClass = Context.typeof(macro(null : UncheckedCastProbe.UncheckedCastTarget));
    final parentClass = Context.typeof(macro(null : UncheckedCastProbe.ParentTarget));
    final childClass = Context.typeof(macro(null : UncheckedCastProbe.ChildTarget));
    final intType = Context.typeof(macro(0 : Int));
    final floatType = Context.typeof(macro(0.0 : Float));

    final stringExpr = Context.typeExpr(macro("hello" : String));
    if (TsBoundaryPlan.isUncheckedCastCompatible(targetClass, stringExpr))
      Context.error("String must not be compatible with unrelated class target",
        Context.currentPos());
    if (TsBoundaryPlan.isUncheckedCastCompatible(intType, stringExpr))
      Context.error("String must not be compatible with Int target",
        Context.currentPos());

    final parentExpr = Context.typeExpr(macro(null : UncheckedCastProbe.ParentTarget));
    if (TsBoundaryPlan.isUncheckedCastCompatible(childClass, parentExpr))
      Context.error("ParentTarget must not be compatible with ChildTarget downcast",
        Context.currentPos());

    final childExpr = Context.typeExpr(macro(null : UncheckedCastProbe.ChildTarget));
    if (!TsBoundaryPlan.isUncheckedCastCompatible(parentClass, childExpr))
      Context.error("ChildTarget must remain assignable to ParentTarget upcast",
        Context.currentPos());

    final intExpr = Context.typeExpr(macro(42 : Int));
    if (!TsBoundaryPlan.isUncheckedCastCompatible(floatType, intExpr))
      Context.error("Int must remain assignable to Float in TypeScript",
        Context.currentPos());

    final dynamicExpr = Context.typeExpr(macro(null : Dynamic));
    if (!TsBoundaryPlan.isUncheckedCastCompatible(targetClass, dynamicExpr))
      Context.error("Dynamic must remain assignable without an unchecked cast",
        Context.currentPos());

    return macro null;
  }
}
