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

    // genes-34iy: linear-time 20-deep nested EitherType chain (no O(2^k) blowup)
    final deepParentEitherType = Context.typeof(macro(null : UncheckedCastProbe.DeepEither20<UncheckedCastProbe.ParentTarget>));
    final deepChildEitherExpr = Context.typeExpr(macro(null : UncheckedCastProbe.DeepEither20<UncheckedCastProbe.ChildTarget>));
    final deepChildEitherType = Context.typeof(macro(null : UncheckedCastProbe.DeepEither20<UncheckedCastProbe.ChildTarget>));
    final deepParentEitherExpr = Context.typeExpr(macro(null : UncheckedCastProbe.DeepEither20<UncheckedCastProbe.ParentTarget>));
    final deepStart = haxe.Timer.stamp();
    if (!TsBoundaryPlan.isUncheckedCastCompatible(deepParentEitherType,
      deepChildEitherExpr))
      Context.error("20-deep nested EitherType<ChildTarget, ...> must be covariantly assignable to EitherType<ParentTarget, ...>",
        Context.currentPos());
    if (TsBoundaryPlan.isUncheckedCastCompatible(deepChildEitherType,
      deepParentEitherExpr))
      Context.error("20-deep nested EitherType<ParentTarget, ...> must not downcast to EitherType<ChildTarget, ...>",
        Context.currentPos());
    final deepElapsed = haxe.Timer.stamp() - deepStart;
    if (deepElapsed > 2.0)
      Context.error('20-deep nested EitherType assignability took ${deepElapsed}s (expected linear time)',
        Context.currentPos());

    // EitherType covariance, reordering, reassociation, and subset checks
    final eitherParentIntType = Context.typeof(macro(null : haxe.extern.EitherType<UncheckedCastProbe.ParentTarget,
      Int>));
    final eitherChildIntExpr = Context.typeExpr(macro(null : haxe.extern.EitherType<UncheckedCastProbe.ChildTarget,
      Int>));
    final eitherChildIntType = Context.typeof(macro(null : haxe.extern.EitherType<UncheckedCastProbe.ChildTarget,
      Int>));
    final eitherParentIntExpr = Context.typeExpr(macro(null : haxe.extern.EitherType<UncheckedCastProbe.ParentTarget,
      Int>));
    if (!TsBoundaryPlan.isUncheckedCastCompatible(eitherParentIntType,
      eitherChildIntExpr))
      Context.error("EitherType<ChildTarget, Int> must be covariantly assignable to EitherType<ParentTarget, Int>",
        Context.currentPos());
    if (TsBoundaryPlan.isUncheckedCastCompatible(eitherChildIntType,
      eitherParentIntExpr))
      Context.error("EitherType<ParentTarget, Int> must not be assignable to EitherType<ChildTarget, Int>",
        Context.currentPos());
    final eitherIntStrExpr = Context.typeExpr(macro(null : haxe.extern.EitherType<Int,
      String>));
    final eitherStrIntType = Context.typeof(macro(null : haxe.extern.EitherType<String,
      Int>));
    if (!TsBoundaryPlan.isUncheckedCastCompatible(eitherStrIntType,
      eitherIntStrExpr))
      Context.error("EitherType<Int, String> must be assignable to reordered EitherType<String, Int>",
        Context.currentPos());
    final nestedRightExpr = Context.typeExpr(macro(null : haxe.extern.EitherType<Int,
      haxe.extern.EitherType<String, Bool>>));
    final nestedLeftType = Context.typeof(macro(null : haxe.extern.EitherType<haxe.extern.EitherType<Bool,
      Int>, String>));
    if (!TsBoundaryPlan.isUncheckedCastCompatible(nestedLeftType,
      nestedRightExpr))
      Context.error("Reassociated nested EitherType unions must be assignable",
        Context.currentPos());
    final eitherStrBoolExpr = Context.typeExpr(macro(null : haxe.extern.EitherType<String,
      Bool>));
    if (TsBoundaryPlan.isUncheckedCastCompatible(eitherStrIntType,
      eitherStrBoolExpr))
      Context.error("EitherType<String, Bool> must not be assignable to EitherType<String, Int>",
        Context.currentPos());

    // OneOf2 / OneOf3 / OneOf4 covariance, subset, and negative downcast checks
    final oneOf2ParentType = Context.typeof(macro(null : genes.react.OneOf2<UncheckedCastProbe.ParentTarget,
      String>));
    final oneOf2ChildExpr = Context.typeExpr(macro(null : genes.react.OneOf2<UncheckedCastProbe.ChildTarget,
      String>));
    final oneOf2ChildType = Context.typeof(macro(null : genes.react.OneOf2<UncheckedCastProbe.ChildTarget,
      String>));
    final oneOf2ParentExpr = Context.typeExpr(macro(null : genes.react.OneOf2<UncheckedCastProbe.ParentTarget,
      String>));
    if (!TsBoundaryPlan.isUncheckedCastCompatible(oneOf2ParentType,
      oneOf2ChildExpr))
      Context.error("OneOf2<ChildTarget, String> must be covariantly assignable to OneOf2<ParentTarget, String>",
        Context.currentPos());
    if (TsBoundaryPlan.isUncheckedCastCompatible(oneOf2ChildType,
      oneOf2ParentExpr))
      Context.error("OneOf2<ParentTarget, String> must not downcast to OneOf2<ChildTarget, String>",
        Context.currentPos());

    final oneOf3ParentType = Context.typeof(macro(null : genes.react.OneOf3<UncheckedCastProbe.ParentTarget,
      Float, String>));
    final oneOf3ChildExpr = Context.typeExpr(macro(null : genes.react.OneOf3<UncheckedCastProbe.ChildTarget,
      Int, String>));
    final oneOf3ChildType = Context.typeof(macro(null : genes.react.OneOf3<UncheckedCastProbe.ChildTarget,
      Int, String>));
    final oneOf3ParentExpr = Context.typeExpr(macro(null : genes.react.OneOf3<UncheckedCastProbe.ParentTarget,
      Int, String>));
    if (!TsBoundaryPlan.isUncheckedCastCompatible(oneOf3ParentType,
      oneOf3ChildExpr))
      Context.error("OneOf3<ChildTarget, Int, String> must be covariantly assignable to OneOf3<ParentTarget, Float, String>",
        Context.currentPos());
    if (TsBoundaryPlan.isUncheckedCastCompatible(oneOf3ChildType,
      oneOf3ParentExpr))
      Context.error("OneOf3<ParentTarget, Int, String> must not downcast to OneOf3<ChildTarget, Int, String>",
        Context.currentPos());
    if (!TsBoundaryPlan.isUncheckedCastCompatible(oneOf3ParentType,
      oneOf2ChildExpr))
      Context.error("OneOf2<ChildTarget, String> must be assignable to superset OneOf3<ParentTarget, Float, String>",
        Context.currentPos());
    if (TsBoundaryPlan.isUncheckedCastCompatible(oneOf2ParentType,
      oneOf3ParentExpr))
      Context.error("OneOf3<ParentTarget, Int, String> must not be assignable to narrower OneOf2<ParentTarget, String>",
        Context.currentPos());

    final oneOf4ParentType = Context.typeof(macro(null : genes.react.OneOf4<UncheckedCastProbe.ParentTarget,
      Float, String, Bool>));
    final oneOf4ChildExpr = Context.typeExpr(macro(null : genes.react.OneOf4<UncheckedCastProbe.ChildTarget,
      Int, String, Bool>));
    final oneOf4ChildType = Context.typeof(macro(null : genes.react.OneOf4<UncheckedCastProbe.ChildTarget,
      Int, String, Bool>));
    final oneOf4ParentExpr = Context.typeExpr(macro(null : genes.react.OneOf4<UncheckedCastProbe.ParentTarget,
      Int, String, Bool>));
    if (!TsBoundaryPlan.isUncheckedCastCompatible(oneOf4ParentType,
      oneOf4ChildExpr))
      Context.error("OneOf4<ChildTarget, Int, String, Bool> must be covariantly assignable to OneOf4<ParentTarget, Float, String, Bool>",
        Context.currentPos());
    if (TsBoundaryPlan.isUncheckedCastCompatible(oneOf4ChildType,
      oneOf4ParentExpr))
      Context.error("OneOf4<ParentTarget, Int, String, Bool> must not downcast to OneOf4<ChildTarget, Int, String, Bool>",
        Context.currentPos());

    // DependencyList<T> covariance & ReadOnlyArray<T> covariance
    final depsParentType = Context.typeof(macro(null : genes.react.DependencyList<UncheckedCastProbe.ParentTarget>));
    final depsChildExpr = Context.typeExpr(macro(null : genes.react.DependencyList<UncheckedCastProbe.ChildTarget>));
    final depsChildType = Context.typeof(macro(null : genes.react.DependencyList<UncheckedCastProbe.ChildTarget>));
    final depsParentExpr = Context.typeExpr(macro(null : genes.react.DependencyList<UncheckedCastProbe.ParentTarget>));
    final arrayChildExpr = Context.typeExpr(macro(null : Array<UncheckedCastProbe.ChildTarget>));
    final arrayParentExpr = Context.typeExpr(macro(null : Array<UncheckedCastProbe.ParentTarget>));
    if (!TsBoundaryPlan.isUncheckedCastCompatible(depsParentType,
      depsChildExpr))
      Context.error("DependencyList<ChildTarget> must be covariantly assignable to DependencyList<ParentTarget>",
        Context.currentPos());
    if (!TsBoundaryPlan.isUncheckedCastCompatible(depsParentType,
      arrayChildExpr))
      Context.error("Array<ChildTarget> must be covariantly assignable to DependencyList<ParentTarget>",
        Context.currentPos());
    if (TsBoundaryPlan.isUncheckedCastCompatible(depsChildType, depsParentExpr))
      Context.error("DependencyList<ParentTarget> must not downcast to DependencyList<ChildTarget>",
        Context.currentPos());
    if (TsBoundaryPlan.isUncheckedCastCompatible(depsChildType,
      arrayParentExpr))
      Context.error("Array<ParentTarget> must not downcast to DependencyList<ChildTarget>",
        Context.currentPos());

    // Mutable Array<T> MUST stay strictly invariant (negative tests)
    final arrayParentType = Context.typeof(macro(null : Array<UncheckedCastProbe.ParentTarget>));
    final arrayNullStringType = Context.typeof(macro(null : Array<Null<String>>));
    final arrayStringExpr = Context.typeExpr(macro(null : Array<String>));
    final readOnlyChildExpr = Context.typeExpr(macro(null : haxe.ds.ReadOnlyArray<UncheckedCastProbe.ChildTarget>));
    if (TsBoundaryPlan.isUncheckedCastCompatible(arrayParentType,
      arrayChildExpr))
      Context.error("Mutable Array<ChildTarget> must remain invariant and not match Array<ParentTarget>",
        Context.currentPos());
    if (TsBoundaryPlan.isUncheckedCastCompatible(arrayNullStringType,
      arrayStringExpr))
      Context.error("Mutable Array<String> must remain invariant and not match Array<Null<String>>",
        Context.currentPos());
    if (TsBoundaryPlan.isUncheckedCastCompatible(arrayParentType,
      depsChildExpr))
      Context.error("DependencyList<ChildTarget> must not be assignable to mutable Array<ParentTarget>",
        Context.currentPos());
    if (TsBoundaryPlan.isUncheckedCastCompatible(arrayParentType,
      readOnlyChildExpr))
      Context.error("ReadOnlyArray<ChildTarget> must not be assignable to mutable Array<ParentTarget>",
        Context.currentPos());
    if (!TsBoundaryPlan.isUncheckedCastCompatible(arrayParentType,
      arrayParentExpr))
      Context.error("Exact mutable Array<ParentTarget> must remain assignable to Array<ParentTarget>",
        Context.currentPos());

    return macro null;
  }
}
