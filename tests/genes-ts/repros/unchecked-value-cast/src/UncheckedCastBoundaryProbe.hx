#if macro
import genes.TypeReferenceCollector;
import genes.ts.TsBoundaryPlan;
import genes.ts.TsBoundaryPlan.TsBoundaryRelation;
import haxe.macro.Context;
import haxe.macro.Expr;
import haxe.macro.Type;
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

    // Rest -> Array invariance and ReadOnlyArray covariance
    final restChildExpr = Context.typeExpr(macro(null : haxe.Rest<UncheckedCastProbe.ChildTarget>));
    final restParentExpr = Context.typeExpr(macro(null : haxe.Rest<UncheckedCastProbe.ParentTarget>));
    final readOnlyParentType = Context.typeof(macro(null : haxe.ds.ReadOnlyArray<UncheckedCastProbe.ParentTarget>));
    final readOnlyChildType = Context.typeof(macro(null : haxe.ds.ReadOnlyArray<UncheckedCastProbe.ChildTarget>));
    final readOnlyParentExpr = Context.typeExpr(macro(null : haxe.ds.ReadOnlyArray<UncheckedCastProbe.ParentTarget>));
    if (TsBoundaryPlan.isUncheckedCastCompatible(arrayParentType,
      restChildExpr))
      Context.error("Rest<ChildTarget> must not be covariantly assignable to mutable Array<ParentTarget>",
        Context.currentPos());
    if (!TsBoundaryPlan.isUncheckedCastCompatible(arrayParentType,
      restParentExpr))
      Context.error("Exact Rest<ParentTarget> must remain assignable to Array<ParentTarget>",
        Context.currentPos());
    if (!TsBoundaryPlan.isUncheckedCastCompatible(readOnlyParentType,
      readOnlyChildExpr))
      Context.error("ReadOnlyArray<ChildTarget> must be covariantly assignable to ReadOnlyArray<ParentTarget>",
        Context.currentPos());
    if (TsBoundaryPlan.isUncheckedCastCompatible(readOnlyChildType,
      readOnlyParentExpr))
      Context.error("ReadOnlyArray<ParentTarget> must not downcast to ReadOnlyArray<ChildTarget>",
        Context.currentPos());

    // P1: @:ts.type("unknown") abstract OpaqueString(String) must never peel
    // to String via isCompilerAbstractRepresentationCast (even when non-null).
    final stringType = Context.typeof(macro("" : String));
    final opaqueExpr = Context.typeExpr(macro(null : UncheckedCastProbe.OpaqueString));
    if (TsBoundaryPlan.isUncheckedCastCompatible(stringType, opaqueExpr))
      Context.error("@:ts.type(\"unknown\") abstract OpaqueString(String) must not be assignable to String",
        Context.currentPos());

    // P2: Colliding sibling-module private typedefs and same-module @:native
    // twins (including `@:native("String")`) must not pollute generation-local
    // caches or alias in identity checks, even with positive path whitelists.
    final modADynamicExpr = Context.typeExpr(macro colliding.ModA.dynamicHidden);
    final modBIntExpr = Context.typeExpr(macro colliding.ModB.intHidden);
    final publicIntBarExpr = Context.typeExpr(macro colliding.ModA.publicIntBar);
    final aliasDynamicBarExpr = Context.typeExpr(macro colliding.ModB.aliasDynamicBar);
    final modADynamicType = modADynamicExpr.t;
    final modBIntType = modBIntExpr.t;
    final nativeUnknownExpr = Context.typeExpr(macro colliding.ModA.nativeUnknown);
    final nativePlainExpr = Context.typeExpr(macro colliding.ModA.nativePlain);
    final nativeStringUnknownExpr = Context.typeExpr(macro colliding.ModA.nativeStringUnknown);
    final probeClassType = Context.typeof(macro(null : UncheckedCastProbe));
    // Intentionally omit `aliasDynamicBarExpr.t` (Haxe 4.3.7 import-alias
    // `DefType`s are omitted from `onAfterTyping` and `api.types`) while
    // listing public `colliding.Bar = Int` (`publicIntBarExpr.t`).
    final unwrapped = genes.incremental.ModuleFingerprint.unwrapTypes([
      stringType,
      probeClassType,
      modADynamicType,
      modBIntType,
      publicIntBarExpr.t,
      nativeUnknownExpr.t,
      nativePlainExpr.t,
      nativeStringUnknownExpr.t
    ]);
    TsBoundaryPlan.startGeneration(unwrapped);
    if (!TsBoundaryPlan.isUniqueClassPath("UncheckedCastProbe", false))
      Context.error("Expected unique public root class UncheckedCastProbe to enter positive whitelist",
        Context.currentPos());
    if (TsBoundaryPlan.isUniqueClassPath("String", false))
      Context.error("Expected String to be excluded from positive whitelist when @:native(\"String\") exists",
        Context.currentPos());
    if (TsBoundaryPlan.isUniqueClassPath("SameNativeTwin", false))
      Context.error("Expected @:native(\"SameNativeTwin\") to be excluded from positive whitelist",
        Context.currentPos());
    if (TsBoundaryPlan.isUncheckedCastCompatible(targetClass,
      modADynamicExpr) != expectDynamicCompatible)
      Context.error("colliding.ModA private Dynamic typedef must match Dynamic assignability",
        Context.currentPos());
    if (TsBoundaryPlan.isUncheckedCastCompatible(targetClass, modBIntExpr))
      Context.error("colliding.ModB private Int typedef must not inherit ModA Dynamic cache entry",
        Context.currentPos());
    if (TsBoundaryPlan.isUncheckedCastCompatible(modBIntType,
      modADynamicExpr) != expectDynamicCompatible)
      Context.error("ModA Dynamic typedef vs ModB Int typedef must match Dynamic assignability",
        Context.currentPos());
    if (TsBoundaryPlan.isUncheckedCastCompatible(targetClass, publicIntBarExpr))
      Context.error("Public colliding.Bar (Int) must not be assignable to targetClass",
        Context.currentPos());
    if (TsBoundaryPlan.isUncheckedCastCompatible(targetClass,
      aliasDynamicBarExpr) != expectDynamicCompatible)
      Context.error("Import alias `Bar` (Dynamic) must not inherit public colliding.Bar (Int) cache entry",
        Context.currentPos());
    if (TsBoundaryPlan.compareTypes(publicIntBarExpr.t,
      aliasDynamicBarExpr.t) != Incompatible)
      Context.error("Public colliding.Bar (Int) and import alias Bar (Dynamic) must remain Incompatible",
        Context.currentPos());
    // Also verify reverse cache-fill order (alias queried before public Bar).
    TsBoundaryPlan.startGeneration(unwrapped);
    if (TsBoundaryPlan.isUncheckedCastCompatible(targetClass,
      aliasDynamicBarExpr) != expectDynamicCompatible)
      Context.error("Import alias `Bar` (Dynamic) must match Dynamic assignability on fresh cache",
        Context.currentPos());
    if (TsBoundaryPlan.isUncheckedCastCompatible(targetClass, publicIntBarExpr))
      Context.error("Public colliding.Bar (Int) must not inherit import alias Bar (Dynamic) cache entry",
        Context.currentPos());
    if (TsBoundaryPlan.isUncheckedCastCompatible(nativePlainExpr.t,
      nativeUnknownExpr))
      Context.error("@:native(\"SameNativeTwin\") @:ts.type(\"unknown\") must not alias plain twin",
        Context.currentPos());
    if (TsBoundaryPlan.isUncheckedCastCompatible(stringType,
      nativeStringUnknownExpr))
      Context.error("@:native(\"String\") @:ts.type(\"unknown\") must not alias built-in String",
        Context.currentPos());
    if (TsBoundaryPlan.compareTypes(stringType,
      nativeStringUnknownExpr.t) != Incompatible)
      Context.error("@:native(\"String\") @:ts.type(\"unknown\") must remain Incompatible with String in compareTypes",
        Context.currentPos());
    TsBoundaryPlan.resetGeneration();

    // P3: Unbound TMono must fail closed in compareTypes (never Identical).
    final unboundMono = Type.TMono({
      get: () -> null,
      toString: () -> "Unknown<0>"
    });
    if (TsBoundaryPlan.compareTypes(unboundMono, unboundMono) != Incompatible)
      Context.error("Unbound TMono compared to itself must remain Incompatible in compareBoundaryTypes",
        Context.currentPos());

    // P2: TypeReferenceCollector must terminate on cyclic inline TAnonymous
    // through Array<Self> and collect leaf imports past depth 64 in deep
    // EitherType chains without truncation.
    final pos = Context.currentPos();
    final crossTargetType = Context.typeof(macro(null : UncheckedCastCrossModule.CrossTarget));
    final arrayClassRef = switch Context.typeof(macro([] : Array<Int>)) {
      case TInst(r, _): r;
      default:
        Context.error("Expected Array<Int> to be TInst", pos);
        null;
    };
    final templateFields = switch Context.typeof(macro({
      self: ([] : Array<Int>),
      marker: (null : UncheckedCastCrossModule.CrossTarget)
    })) {
      case TAnonymous(r): r.get().fields;
      default:
        Context.error("Expected template anonymous structure", pos);
        [];
    };
    final cyclicFields: Array<ClassField> = [];
    final cyclicAnon: AnonType = {fields: cyclicFields, status: AClosed};
    final cyclicRef: Ref<AnonType> = {
      get: () -> cyclicAnon,
      toString: () -> "{self: Array<Self>, marker: CrossTarget}"
    };
    final cyclicType = Type.TAnonymous(cyclicRef);
    for (field in templateFields) {
      if (field.name == "self") {
        cyclicFields.push({
          name: field.name,
          type: Type.TInst(arrayClassRef, [cyclicType]),
          isPublic: field.isPublic,
          isExtern: field.isExtern,
          isFinal: field.isFinal,
          isAbstract: field.isAbstract,
          params: field.params,
          meta: field.meta,
          kind: field.kind,
          expr: field.expr,
          pos: field.pos,
          doc: field.doc,
          overloads: field.overloads
        });
      } else {
        cyclicFields.push(field);
      }
    }
    var sawCyclicCrossTarget = false;
    final cyclicCollector = new TypeReferenceCollector((mt, _, _) -> {
      switch mt {
        case TClassDecl(r) if (r.get().name == "CrossTarget"):
          sawCyclicCrossTarget = true;
        default:
      }
    });
    cyclicCollector.collect(cyclicType, "probe.cyclic-anon", pos);
    if (!sawCyclicCrossTarget)
      Context.error("TypeReferenceCollector failed to collect sibling import from cyclic inline TAnonymous",
        pos);

    final eitherRef = switch Context.typeof(macro(null : haxe.extern.EitherType<Int,
      String>)) {
      case TAbstract(r, _): r;
      default:
        Context.error("Expected EitherType to be TAbstract", pos);
        null;
    };
    final nullRef = switch Context.typeof(macro(null : Null<Int>)) {
      case TAbstract(r, _): r;
      default:
        Context.error("Expected Null<Int> to be TAbstract", pos);
        null;
    };
    var deepChain: Type = Type.TAbstract(nullRef, [crossTargetType]);
    for (_ in 0...70)
      deepChain = Type.TAbstract(eitherRef, [intType, deepChain]);
    var sawDeepCrossTarget = false;
    final deepCollector = new TypeReferenceCollector((mt, _, _) -> {
      switch mt {
        case TClassDecl(r) if (r.get().name == "CrossTarget"):
          sawDeepCrossTarget = true;
        default:
      }
    });
    deepCollector.collect(deepChain, "probe.deep-either", pos);
    if (!sawDeepCrossTarget)
      Context.error("TypeReferenceCollector truncated CrossTarget import inside 70-deep EitherType chain",
        pos);

    // Identical @:ts.type / @:jsRequire externs and fail-closed soundness guards.
    final tsWidgetAType = Context.typeof(macro(null : UncheckedCastProbe.TsTypeWidgetA));
    final tsWidgetAExpr = Context.typeExpr(macro(null : UncheckedCastProbe.TsTypeWidgetA));
    final tsWidgetBType = Context.typeof(macro(null : UncheckedCastProbe.TsTypeWidgetB));
    final tsWidgetAbstractType = Context.typeof(macro(null : UncheckedCastProbe.TsTypeWidgetAbstract));
    final jsReqWithTsWidgetExpr = Context.typeExpr(macro(null : UncheckedCastProbe.JsRequireWithTsTypeWidget));
    final jsReqWidgetType = Context.typeof(macro(null : UncheckedCastProbe.JsRequireWidgetA));
    final jsReqWidgetExpr = Context.typeExpr(macro(null : UncheckedCastProbe.JsRequireWidgetA));
    final crossJsReqWidgetType = Context.typeof(macro(null : UncheckedCastCrossModule.CrossJsRequireWidget));
    final crossJsReqOtherType = Context.typeof(macro(null : UncheckedCastCrossModule.CrossJsRequireOtherWidget));
    final crossTsWidgetTypedefExpr = Context.typeExpr(macro(null : UncheckedCastCrossModule.CrossTsTypeWidgetTypedef));
    final jsReqNsHandleExpr = Context.typeExpr(macro(null : UncheckedCastProbe.JsRequireNsHandle));
    final tsNsHandleType = Context.typeof(macro(null : UncheckedCastProbe.TsTypeNsHandle));
    final typeofWidgetAExpr = Context.typeExpr(macro(null : UncheckedCastProbe.TypeofWidgetA));
    final typeofWidgetAType = Context.typeof(macro(null : UncheckedCastProbe.TypeofWidgetA));
    final typeofWidgetBType = Context.typeof(macro(null : UncheckedCastProbe.TypeofWidgetB));
    final tsBoxAStrExpr = Context.typeExpr(macro(null : UncheckedCastProbe.TsTypeBoxA<String>));
    final tsBoxBStrType = Context.typeof(macro(null : UncheckedCastProbe.TsTypeBoxB<String>));
    final tsBoxAChildExpr = Context.typeExpr(macro(null : UncheckedCastProbe.TsTypeBoxA<UncheckedCastProbe.ChildTarget>));
    final tsBoxBParentType = Context.typeof(macro(null : UncheckedCastProbe.TsTypeBoxB<UncheckedCastProbe.ParentTarget>));
    final tsOtherWidgetType = Context.typeof(macro(null : UncheckedCastProbe.TsTypeOtherWidget));
    final tsOtherPkgWidgetType = Context.typeof(macro(null : UncheckedCastProbe.TsTypeOtherPkgWidget));
    final nullTsWidgetAExpr = Context.typeExpr(macro(null : Null<UncheckedCastProbe.TsTypeWidgetA>));
    final nullTsWidgetBType = Context.typeof(macro(null : Null<UncheckedCastProbe.TsTypeWidgetB>));
    final instanceTypeWidgetExpr = Context.typeExpr(macro(null : UncheckedCastProbe.InstanceTypeWidget));
    final uniqueSymAExpr = Context.typeExpr(macro(null : UncheckedCastProbe.UniqueSymA));
    final uniqueSymBType = Context.typeof(macro(null : UncheckedCastProbe.UniqueSymB));
    final thisAExpr = Context.typeExpr(macro(null : UncheckedCastProbe.PolymorphicThisA));
    final thisBType = Context.typeof(macro(null : UncheckedCastProbe.PolymorphicThisB));
    final probeLocalTypedefType = Context.typeof(macro(null : colliding.ModA.ScopedAliasA));
    final crossLocalTypedefExpr = Context.typeExpr(macro(null : colliding.ModB.ScopedAliasB));

    if (!TsBoundaryPlan.isUncheckedCastCompatible(tsWidgetBType, tsWidgetAExpr))
      Context.error("Identical @:ts.type import externs (single vs double quotes) must be compatible",
        pos);
    if (!TsBoundaryPlan.isUncheckedCastCompatible(tsWidgetAbstractType,
      tsWidgetAExpr))
      Context.error("Extern class and abstract with identical @:ts.type must be compatible",
        pos);
    if (!TsBoundaryPlan.isUncheckedCastCompatible(tsWidgetAType,
      jsReqWithTsWidgetExpr))
      Context.error("@:jsRequire + @:ts.type must resolve through its @:ts.type override",
        pos);
    if (!TsBoundaryPlan.isUncheckedCastCompatible(tsWidgetAType,
      jsReqWidgetExpr))
      Context.error("@:jsRequire named export must match @:ts.type import of same package/symbol",
        pos);
    if (!TsBoundaryPlan.isUncheckedCastCompatible(jsReqWidgetType,
      tsWidgetAExpr))
      Context.error("@:ts.type import must match @:jsRequire named export of same package/symbol",
        pos);
    if (!TsBoundaryPlan.isUncheckedCastCompatible(crossJsReqWidgetType,
      jsReqWidgetExpr))
      Context.error("Two cross-module @:jsRequire externs for the same package/symbol must be compatible",
        pos);
    if (!TsBoundaryPlan.isUncheckedCastCompatible(tsNsHandleType,
      jsReqNsHandleExpr))
      Context.error("@:jsRequire nested namespace export must match @:ts.type import",
        pos);
    if (!TsBoundaryPlan.isUncheckedCastCompatible(tsWidgetAType,
      crossTsWidgetTypedefExpr))
      Context.error("Cross-module non-relative import @:ts.type typedef must match extern with same import type",
        pos);
    if (!TsBoundaryPlan.isUncheckedCastCompatible(typeofWidgetBType,
      typeofWidgetAExpr))
      Context.error("Identical typeof @:ts.type externs must be compatible",
        pos);
    if (!TsBoundaryPlan.isUncheckedCastCompatible(tsBoxBStrType, tsBoxAStrExpr))
      Context.error("Identical generic @:ts.type externs with matching type args must be compatible",
        pos);
    if (!TsBoundaryPlan.isUncheckedCastCompatible(nullTsWidgetBType,
      tsWidgetAExpr))
      Context.error("Non-null @:ts.type extern must upcast to Null<identical @:ts.type extern>",
        pos);

    if (TsBoundaryPlan.isUncheckedCastCompatible(tsOtherWidgetType,
      tsWidgetAExpr))
      Context.error("Distinct @:ts.type export names must fail closed", pos);
    if (TsBoundaryPlan.isUncheckedCastCompatible(tsOtherPkgWidgetType,
      tsWidgetAExpr))
      Context.error("Distinct @:ts.type package names must fail closed", pos);
    if (TsBoundaryPlan.isUncheckedCastCompatible(crossJsReqOtherType,
      jsReqWithTsWidgetExpr))
      Context.error("@:jsRequire + @:ts.type override must not match unoverridden @:jsRequire target",
        pos);
    if (TsBoundaryPlan.isUncheckedCastCompatible(tsWidgetBType,
      nullTsWidgetAExpr))
      Context.error("Null<@:ts.type extern> must not elide cast to non-null @:ts.type extern",
        pos);
    if (TsBoundaryPlan.isUncheckedCastCompatible(typeofWidgetAType,
      jsReqWidgetExpr))
      Context.error("@:jsRequire instance type must not match typeof @:ts.type",
        pos);
    if (TsBoundaryPlan.isUncheckedCastCompatible(tsWidgetAType,
      instanceTypeWidgetExpr))
      Context.error("@:ts.instanceType extern must not match @:ts.type import",
        pos);
    if (TsBoundaryPlan.isUncheckedCastCompatible(tsBoxBParentType,
      tsBoxAChildExpr))
      Context.error("Generic @:ts.type template must keep invariant parameter checking",
        pos);
    if (TsBoundaryPlan.isUncheckedCastCompatible(uniqueSymBType,
      uniqueSymAExpr))
      Context.error("@:ts.type(\"unique symbol\") must fail closed across declarations",
        pos);
    if (TsBoundaryPlan.isUncheckedCastCompatible(thisBType, thisAExpr))
      Context.error("@:ts.type(\"this\") must fail closed across declarations",
        pos);
    if (TsBoundaryPlan.isUncheckedCastCompatible(probeLocalTypedefType,
      crossLocalTypedefExpr))
      Context.error("Cross-module typedefs with non-import @:ts.type must fail closed",
        pos);

    // R1 P2-1 / P2-2 fail-closed soundness checks.
    final inlineLocalAExpr = Context.typeExpr(macro(null : colliding.subA.LocalScopeA.InlineLocalRefA));
    final inlineLocalBType = Context.typeof(macro(null : colliding.subB.LocalScopeB.InlineLocalRefB));
    final relImportAExpr = Context.typeExpr(macro(null : colliding.subA.LocalScopeA.RelativeImportRefA));
    final relImportBType = Context.typeof(macro(null : colliding.subB.LocalScopeB.RelativeImportRefB));
    final rootImportAExpr = Context.typeExpr(macro(null : colliding.subA.LocalScopeA.RootImportRefA));
    final rootImportBType = Context.typeof(macro(null : colliding.subB.LocalScopeB.RootImportRefB));
    final externBackedAliasExpr = Context.typeExpr(macro(null : UncheckedCastProbe.ExternBackedOverriddenAlias));
    final eitherBackedAliasExpr = Context.typeExpr(macro(null : UncheckedCastProbe.EitherBackedOverriddenAlias));
    final externBackedUnknownType = Context.typeof(macro(null : UncheckedCastProbe.ExternBackedUnknownAlias));
    final genericEitherUnknownType = Context.typeof(macro(null : UncheckedCastProbe.GenericEitherUnknownAlias<String,
      Int>));
    final stringSourceExpr = Context.typeExpr(macro("plain" : String));
    final boolSourceExpr = Context.typeExpr(macro(true : Bool));
    final rawArrayStrIntExpr = Context.typeExpr(macro(null : UncheckedCastProbe.RawArrayA<haxe.extern.EitherType<String,
      Int>>));
    final rawArrayIntStrType = Context.typeof(macro(null : UncheckedCastProbe.RawArrayB<haxe.extern.EitherType<Int,
      String>>));
    final rawArrayStrExpr = Context.typeExpr(macro(null : UncheckedCastProbe.RawArrayA<String>));
    final rawArrayStrType = Context.typeof(macro(null : UncheckedCastProbe.RawArrayB<String>));
    final boxStrIntExpr = Context.typeExpr(macro(null : UncheckedCastProbe.TsTypeBoxA<haxe.extern.EitherType<String,
      Int>>));
    final boxIntStrType = Context.typeof(macro(null : UncheckedCastProbe.TsTypeBoxB<haxe.extern.EitherType<Int,
      String>>));

    if (TsBoundaryPlan.isUncheckedCastCompatible(inlineLocalBType,
      inlineLocalAExpr))
      Context.error("Cross-module inline @:ts.type with unqualified local identifier must fail closed",
        pos);
    if (TsBoundaryPlan.isUncheckedCastCompatible(relImportBType,
      relImportAExpr))
      Context.error("Relative import('./...') @:ts.type must fail closed across Route 2",
        pos);
    if (TsBoundaryPlan.isUncheckedCastCompatible(rootImportBType,
      rootImportAExpr))
      Context.error("Root import('/...') @:ts.type must fail closed across Route 2",
        pos);
    if (TsBoundaryPlan.isUncheckedCastCompatible(tsWidgetAType,
      externBackedAliasExpr))
      Context.error("Extern-backed typedef with ignored @:ts.type must fail closed",
        pos);
    if (TsBoundaryPlan.isUncheckedCastCompatible(tsWidgetAType,
      eitherBackedAliasExpr))
      Context.error("EitherType-backed typedef with @:ts.type must fail closed",
        pos);
    if (TsBoundaryPlan.isUncheckedCastCompatible(externBackedUnknownType,
      stringSourceExpr))
      Context.error("Extern-backed typedef with ignored @:ts.type(\"unknown\") must not be treated as unknown",
        pos);
    if (TsBoundaryPlan.isUncheckedCastCompatible(genericEitherUnknownType,
      boolSourceExpr))
      Context.error("Generic EitherType typedef with ignored @:ts.type(\"unknown\") must not be treated as unknown",
        pos);
    if (TsBoundaryPlan.isUncheckedCastCompatible(rawArrayIntStrType,
      rawArrayStrIntExpr))
      Context.error("Unparenthesized $0[] template with swapped EitherType union must fail closed",
        pos);
    if (!TsBoundaryPlan.isUncheckedCastCompatible(rawArrayStrType,
      rawArrayStrExpr))
      Context.error("Unparenthesized $0[] template with exact atomic String arg must remain compatible",
        pos);
    if (!TsBoundaryPlan.isUncheckedCastCompatible(boxIntStrType, boxStrIntExpr))
      Context.error("Safely delimited Box<$0> template with swapped EitherType union must remain compatible",
        pos);

    return macro null;
  }
}
