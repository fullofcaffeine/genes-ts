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
    final expectDynamicCompatible = !(Context.defined("genes.ts")
      && Context.defined("genes.ts.dynamic_unknown"));
    if (TsBoundaryPlan.isUncheckedCastCompatible(targetClass,
      dynamicExpr) != expectDynamicCompatible)
      Context.error("Dynamic compatibility must match genes.ts.dynamic_unknown mode",
        Context.currentPos());

    final dynamicAccessExpr = Context.typeExpr(macro(null : haxe.DynamicAccess<String>));
    if (TsBoundaryPlan.isUncheckedCastCompatible(targetClass,
      dynamicAccessExpr))
      Context.error("DynamicAccess<String> must not be compatible with unrelated class target",
        Context.currentPos());

    final eitherExpr = Context.typeExpr(macro(null : haxe.extern.EitherType<String,
      Int>));
    if (TsBoundaryPlan.isUncheckedCastCompatible(targetClass, eitherExpr))
      Context.error("EitherType<String, Int> must not be compatible with unrelated class target",
        Context.currentPos());

    final parentHandlerType = Context.typeof(macro(null : UncheckedCastProbe.ContravariantHandler<UncheckedCastProbe.ParentTarget>));
    final childHandlerExpr = Context.typeExpr(macro(null : UncheckedCastProbe.ContravariantHandler<UncheckedCastProbe.ChildTarget>));
    if (TsBoundaryPlan.isUncheckedCastCompatible(parentHandlerType,
      childHandlerExpr))
      Context.error("ContravariantHandler<ChildTarget> must not be treated as covariantly assignable to ContravariantHandler<ParentTarget>",
        Context.currentPos());

    final optionalFnType = Context.typeof(macro(null : (String, ?Int) -> Void));
    final requiredFnExpr = Context.typeExpr(macro(null : (String,
      Int) -> Void));
    if (TsBoundaryPlan.isUncheckedCastCompatible(optionalFnType,
      requiredFnExpr))
      Context.error("(String, Int) -> Void must not be assignable to (String, ?Int) -> Void",
        Context.currentPos());

    return macro null;
  }
}
