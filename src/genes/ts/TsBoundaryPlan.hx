package genes.ts;

#if macro
import genes.Dependencies;
import genes.ExternTypeContract;
import genes.IdentifierPolicy;
import genes.Module;
import genes.NullishContract;
import genes.TypedExprMap;
import genes.LocalBindingPlan;
import genes.util.TypeUtil;
import haxe.ds.ObjectMap;
import haxe.macro.Context;
import haxe.macro.Expr.Position;
import haxe.macro.Type;
import haxe.macro.TypeTools;

using StringTools;
using haxe.macro.TypedExprTools;

/**
 * How two compiler-known Haxe types differ at one value boundary.
 *
 * A boundary is a place where a value enters a declared destination, such as
 * an argument entering a function parameter or an expression entering a
 * return type. This relation is deliberately smaller than either Haxe's or
 * TypeScript's complete assignment rules. `NullabilityOnly` means every
 * corresponding part of both types is identical except for one or more Haxe
 * `Null<...>` wrappers. Any other difference makes the relation incompatible.
 */
enum TsBoundaryRelation {
  Identical;
  NullabilityOnly;
  Incompatible;
}

/**
 * Reviewed value destinations in Haxe's typed abstract syntax tree (AST).
 *
 * The typed AST is the compiler's structured program after Haxe has resolved
 * names and checked types. These site names let the plan identify the exact
 * parent slot without depending on generated TypeScript text.
 */
enum abstract TsBoundarySite(String) to String {
  var ReturnValue = "return-value";
  var VariableInitializer = "variable-initializer";
  var AssignmentRhs = "assignment-rhs";
  var CallArgument = "call-argument";
  var ConstructorArgument = "constructor-argument";
  var EnumConstructorArgument = "enum-constructor-argument";
  var EnumPayloadRead = "enum-payload-read";
  var RuntimeGuardedBinding = "runtime-guarded-binding";
  var UncheckedCast = "unchecked-cast";
}

/**
 * TypeScript-only projection for one Haxe runtime byte-cache read.
 *
 * The host declarations keep these properties optional because an arbitrary
 * JavaScript buffer has not necessarily passed through `haxe.io.Bytes`.
 * Haxe's JS runtime nevertheless has two narrower read contracts:
 *
 * - `hxBytes` is a nullable cached `Bytes` wrapper, so JavaScript `undefined`
 *   must first become Haxe `null` and then cross the typed boundary.
 * - `bufferValue` is read from the private storage of a typed `haxe.io.Bytes`
 *   instance, after the runtime has initialized it. TypeScript needs a
 *   presence assertion and the exact Haxe destination because Haxe writes an
 *   ArrayBuffer while hxnodejs writes a Uint8Array subclass.
 *
 * The optional `bytes` cache is intentionally not bridged. `Bytes.fastGet`
 * is normally inlined before Genes sees the typed AST, so an arbitrary
 * same-named native-buffer read cannot be proven to come from that API.
 */
enum TsRuntimeByteCacheReadAction {
  NullableWrapper(target: Type);
  InitializedValueAs(target: Type);
}

class TsRuntimeByteCacheRead {
  public final expression: TypedExpr;
  public final action: TsRuntimeByteCacheReadAction;
  public final pos: Position;

  public function new(expression: TypedExpr,
      action: TsRuntimeByteCacheReadAction) {
    this.expression = expression;
    this.action = action;
    this.pos = expression.pos;
  }
}

/**
 * One Haxe-accepted value boundary that needs an explicit TypeScript type.
 *
 * The emitted `Register.unsafeCast<T>(value)` is an identity assertion: it
 * returns the same JavaScript value without converting or validating it at
 * runtime. Its only job is to tell TypeScript about the narrow conversion that
 * Haxe already accepted.
 */
class TsValueBridge {
  public final parent: TypedExpr;
  public final site: TsBoundarySite;
  public final source: TypedExpr;
  public final target: Type;
  public final capturedSourceTarget: Bool;
  public final pos: Position;

  public function new(parent: TypedExpr, site: TsBoundarySite,
      source: TypedExpr, target: Type, capturedSourceTarget = false) {
    this.parent = parent;
    this.site = site;
    this.source = source;
    this.target = target;
    this.capturedSourceTarget = capturedSourceTarget;
    this.pos = source.pos;
  }
}

/**
 * One function literal assigned to an opaque native-host callback property.
 *
 * Haxe's generated WebIDL externs use `haxe.Constraints.Function` when they do
 * not describe a callback's parameters. TypeScript's host declarations can be
 * more specific. The assignment therefore uses the property's own TypeScript
 * type as the authority instead of inventing that host signature in Genes.
 */
class TsHostCallbackBridge {
  public final parent: TypedExpr;
  public final target: TypedExpr;
  public final source: TypedExpr;
  public final pos: Position;

  public function new(parent: TypedExpr, target: TypedExpr, source: TypedExpr) {
    this.parent = parent;
    this.target = target;
    this.source = source;
    this.pos = source.pos;
  }
}

/**
 * One typed local initialized after Haxe's opaque runtime type guard.
 *
 * Haxe lowers some typed catch arms to `Boot.__instanceof(raw, Target)` and
 * then initializes the catch variable from `raw`. TypeScript sees the helper
 * as an ordinary Boolean function, so it cannot recover the guarded type. The
 * bridge records Haxe's exact raw-local identity and target while the original
 * branch structure is still available.
 */
class TsRuntimeGuardBridge {
  public final source: TypedExpr;
  public final target: Type;
  public final pos: Position;

  public function new(source: TypedExpr, target: Type, pos: Position) {
    this.source = source;
    this.target = target;
    this.pos = pos;
  }
}

/** One enum-constructor argument that needs the identity assertion above. */
class TsEnumArgumentBridge {
  public final index: Int;
  public final source: TypedExpr;
  public final target: Type;
  public final capturedSourceType: Bool;

  public function new(index: Int, source: TypedExpr, target: Type,
      capturedSourceType = false) {
    this.index = index;
    this.source = source;
    this.target = target;
    this.capturedSourceType = capturedSourceType;
  }
}

/**
 * One argument of an ordinary function call that needs an exact identity
 * assertion. `index` is its zero-based position in the call.
 */
class TsCallArgumentBridge {
  public final index: Int;
  public final source: TypedExpr;
  public final target: Type;
  public final preserveObjectExpectedType: Bool;

  public function new(index: Int, source: TypedExpr, target: Type,
      preserveObjectExpectedType = false) {
    this.index = index;
    this.source = source;
    this.target = target;
    this.preserveObjectExpectedType = preserveObjectExpectedType;
  }
}

/**
 * Planned argument types and assertions for one ordinary function call.
 *
 * Haxe has already accepted the call. This decision records only the narrow
 * case where the argument and parameter differ entirely by `Null` wrappers.
 * It is not a second, partial implementation of Haxe type checking.
 */
class TsCallDecision {
  public final call: TypedExpr;
  public final callee: TypedExpr;
  public final argumentTypes: Array<Type>;
  public final bridges: Array<TsCallArgumentBridge>;
  public final pos: Position;

  public function new(call: TypedExpr, callee: TypedExpr,
      argumentTypes: Array<Type>, bridges: Array<TsCallArgumentBridge>) {
    this.call = call;
    this.callee = callee;
    this.argumentTypes = argumentTypes.copy();
    this.bridges = bridges.copy();
    this.pos = call.pos;
  }

  public function bridgeAt(index: Int): Null<TsCallArgumentBridge> {
    for (bridge in bridges)
      if (bridge.index == index)
        return bridge;
    return null;
  }
}

/**
 * Planned argument types and assertions for one class construction.
 */
class TsConstructorDecision {
  public final expression: TypedExpr;
  public final argumentTypes: Array<Type>;
  public final bridges: Array<TsCallArgumentBridge>;
  public final pos: Position;

  public function new(expression: TypedExpr, argumentTypes: Array<Type>,
      bridges: Array<TsCallArgumentBridge>) {
    this.expression = expression;
    this.argumentTypes = argumentTypes.copy();
    this.bridges = bridges.copy();
    this.pos = expression.pos;
  }

  public function bridgeAt(index: Int): Null<TsCallArgumentBridge> {
    for (bridge in bridges)
      if (bridge.index == index)
        return bridge;
    return null;
  }
}

/**
 * One destination-driven enum-constructor application.
 *
 * In Haxe, the variable, return, or argument receiving an enum constructor can
 * determine generic types that do not appear in the constructor payload.
 * `parameters` records those destination-supplied enum types, `argumentTypes`
 * records the resulting constructor parameter types, and `bridges` contains
 * only Haxe-accepted identity conversions that strict TypeScript cannot infer
 * or assign.
 */
class TsEnumCallDecision {
  public final call: TypedExpr;
  public final callee: TypedExpr;
  public final parameters: Array<Type>;
  public final capturedSourceParameters: Bool;
  public final argumentTypes: Array<Type>;
  public final bridges: Array<TsEnumArgumentBridge>;
  public final pos: Position;

  public function new(call: TypedExpr, callee: TypedExpr,
      parameters: Array<Type>, argumentTypes: Array<Type>,
      bridges: Array<TsEnumArgumentBridge>, capturedSourceParameters = false) {
    this.call = call;
    this.callee = callee;
    this.parameters = parameters.copy();
    this.capturedSourceParameters = capturedSourceParameters;
    this.argumentTypes = argumentTypes.copy();
    this.bridges = bridges.copy();
    this.pos = call.pos;
  }

  public function bridgeAt(index: Int): Null<TsEnumArgumentBridge> {
    for (bridge in bridges)
      if (bridge.index == index)
        return bridge;
    return null;
  }

  /** Every type the TypeScript emitter may print for this decision. */
  public function referencedTypes(): Array<Type> {
    final result = parameters.copy();
    for (argument in argumentTypes)
      result.push(argument);
    for (bridge in bridges)
      result.push(bridge.target);
    return result;
  }
}

/**
 * One generic enum constructor used as a function value.
 *
 * Haxe can use the receiving function type to determine enum parameters that
 * do not occur in a constructor's payload. TypeScript otherwise sees a bare
 * generic function and infers each missing parameter as `never`. `parameters`
 * records the exact destination-supplied application that the emitter writes
 * as a TypeScript instantiation expression such as `Choice.Left<A, B>`.
 */
class TsEnumReferenceDecision {
  public final expression: TypedExpr;
  public final parameters: Array<Type>;
  public final pos: Position;

  public function new(expression: TypedExpr, parameters: Array<Type>) {
    this.expression = expression;
    this.parameters = parameters.copy();
    this.pos = expression.pos;
  }
}

/**
 * One enum payload read whose Haxe pattern match was erased before emission.
 *
 * Haxe can prove that generic parameters make every constructor except one
 * impossible and reduce the match to `TEnumParameter(receiver, constructor,
 * payloadIndex)`. TypeScript still sees the receiver's complete emitted union,
 * so it needs the exact constructor view before the payload property exists.
 *
 * An ordinary emitted `_hx_index` switch receives no decision: TypeScript
 * already narrows that discriminated union and a cast there would be noise.
 */
class TsEnumPayloadReadDecision {
  public final expression: TypedExpr;
  public final receiver: TypedExpr;
  public final owner: Ref<EnumType>;
  public final constructor: EnumField;
  public final parameters: Array<Type>;
  public final payloadName: String;
  public final capturedSourceParameters: Bool;
  public final pos: Position;

  public function new(expression: TypedExpr, receiver: TypedExpr,
      owner: Ref<EnumType>, constructor: EnumField, parameters: Array<Type>,
      payloadName: String, capturedSourceParameters = false) {
    this.expression = expression;
    this.receiver = receiver;
    this.owner = owner;
    this.constructor = constructor;
    this.parameters = parameters.copy();
    this.payloadName = payloadName;
    this.capturedSourceParameters = capturedSourceParameters;
    this.pos = expression.pos;
  }

  /** Exact enum application printed by the constructor-specific assertion. */
  public function referencedType(): Type {
    return TEnum(owner, parameters);
  }
}

/** One type dependency introduced solely by a planned TypeScript boundary. */
typedef TsBoundaryReference = {
  final type: Type;
  final pos: Position;
  final rule: String;
}

/**
 * One single-argument non-null `Promise.resolve(value)` call whose Haxe
 * optional-argument `Null<T>` wrapper is elided directly to `inner` with
 * contextual target type `expected`.
 *
 * When `explicitUnknownTypeArg` is true, emission prints
 * `Promise.resolve<unknown>(inner)` instead of wrapping `inner` in
 * `Register.unsafeCast<unknown>(...)`, preserving the exact `Promise<unknown>`
 * result type even in uncontextualized or multi-argument generic call sites.
 */
typedef TsElidedPromiseResolve = {
  final inner: TypedExpr;
  final expected: Type;
  final explicitUnknownTypeArg: Bool;
}

/**
 * Immutable TypeScript-only decisions built from Haxe's checked program.
 *
 * Why: Haxe and strict TypeScript disagree at a small set of otherwise valid
 * value boundaries, especially when `Null<T>` appears inside a generic type.
 * A generated assertion can mention an imported type, so Genes must know every
 * assertion target before it chooses and freezes import bindings.
 *
 * What: this plan records the exact original expression, destination type, and
 * reviewed proof for each supported boundary. It stores Haxe compiler `Type`
 * values rather than already-printed TypeScript names.
 *
 * How: dependency planning first collects `referencedTypes()`. Expression
 * emission later looks up a decision by the same typed-AST object and only
 * prints that immutable decision. The emitter may not infer a new assertion
 * target or explicit generic argument after imports have been allocated.
 */
class TsBoundaryPlan {
  final enumCalls: ObjectMap<TypedExpr, TsEnumCallDecision>;
  final enumDecisions: Array<TsEnumCallDecision>;
  final enumReferences: ObjectMap<TypedExpr, TsEnumReferenceDecision>;
  final enumReferenceDecisions: Array<TsEnumReferenceDecision>;
  final enumPayloadReads: ObjectMap<TypedExpr, TsEnumPayloadReadDecision>;
  final enumPayloadReadDecisions: Array<TsEnumPayloadReadDecision>;
  final calls: ObjectMap<TypedExpr, TsCallDecision>;
  final callDecisions: Array<TsCallDecision>;
  final constructors: ObjectMap<TypedExpr, TsConstructorDecision>;
  final constructorDecisions: Array<TsConstructorDecision>;
  final returnBridges: ObjectMap<TypedExpr, TsValueBridge>;
  final initializerBridges: ObjectMap<TypedExpr, TsValueBridge>;
  final assignmentBridges: ObjectMap<TypedExpr, TsValueBridge>;
  final uncheckedCastBridges: ObjectMap<TypedExpr, TsValueBridge>;
  final hostCallbackBridges: ObjectMap<TypedExpr, TsHostCallbackBridge>;
  final runtimeGuardBridges: ObjectMap<TypedExpr, TsRuntimeGuardBridge>;
  final runtimeGuardDecisions: Array<TsRuntimeGuardBridge>;
  final runtimeByteCacheReads: ObjectMap<TypedExpr, TsRuntimeByteCacheRead>;
  final runtimeByteCacheReadDecisions: Array<TsRuntimeByteCacheRead>;
  final retaggedLocalReads: ObjectMap<TypedExpr, Bool>;
  final inferredLocalIds: Map<Int, Bool>;
  final elidedPromiseResolves: ObjectMap<TypedExpr, TsElidedPromiseResolve>;
  final valueBridges: Array<TsValueBridge>;

  public static function build(module: Module): TsBoundaryPlan {
    return new TsBoundaryPlanBuilder().build(module);
  }

  /**
   * Exposes the deliberately narrow proof relation to compiler-owned macro
   * fixtures. Production planning and tests therefore exercise the same
   * fail-closed comparison instead of duplicating it.
   */
  public static function compareTypes(expected: Type,
      actual: Type): TsBoundaryRelation {
    return TsBoundaryPlanBuilder.compareBoundaryTypes(expected, actual);
  }

  /**
   * Reports whether two compiler types have the same declaration structure.
   *
   * Unlike `compareTypes`, this relation does not project a class through a
   * parent/interface or an ordinary abstract through its representation. It is
   * the fail-closed proof used for enum constructors passed as functions.
   */
  public static function hasExactTypeIdentity(expected: Type,
      actual: Type): Bool {
    return TsBoundaryPlanBuilder.compareExactTypes(expected, actual);
  }

  /**
   * Whether TypeScript directly accepts this outer absence widening (and,
   * when `allowJsxUnion` is true, widening into a closed `@:genes.jsxUnion`
   * union abstract).
   */
  public static function acceptsTopLevelWidening(expected: Type, actual: Type,
      allowJsxUnion = true): Bool {
    return TsBoundaryPlanBuilder.isTypeScriptAcceptedTopLevelWidening(expected,
      actual, 0, allowJsxUnion);
  }

  /**
   * Whether `source` already satisfies the non-null `Promise.resolve` value
   * target `expected` without an unsafe assertion.
   *
   * Why: Haxe's `Promise.resolve(?value: T): Promise<T>` wraps non-null values
   * in an erased `TCast` to `Null<T>` because `?value` is optional. When `T`
   * contains an anonymous structure (inline record, object literal, typedef
   * alias, or `Array<{...}>`), emitting `Register.unsafeCast<T | null>(...)`
   * widens TypeScript's inferred `Promise<T>` to `Promise<T | null>`. This
   * narrow check verifies exact structural identity (plus omitted `@:optional`
   * fields for `TObjectDecl`) and fails closed on `Dynamic`, unresolved
   * monomorphs, excess fields, or nullability mismatches.
   */
  public static function matchesNonNullPromiseValue(expected: Type,
      source: TypedExpr): Bool {
    if (TsBoundaryPlanBuilder.isLiteralBearingSource(source)
      && TsBoundaryPlanBuilder.containsLiteralSensitiveTarget(expected, 0))
      return false;
    final allowOmittedOptional = switch source.expr {
      case TObjectDecl(_): true;
      default: false;
    };
    return TsBoundaryPlanBuilder.matchesSameShape(expected, source.t,
      allowOmittedOptional, 0);
  }

  /**
   * Whether `source` already satisfies `expected` in strict TypeScript without
   * emitting an unchecked cast assertion.
   *
   * Compiler-owned macro fixtures call this directly so tests exercise the
   * exact same fail-closed relation used to plan `Register.unsafeCast<T>(...)`
   * for unchecked value casts (`TCast(inner, null)`).
   */
  public static function isUncheckedCastCompatible(expected: Type,
      source: TypedExpr): Bool {
    return TsBoundaryPlanBuilder.isTypeScriptAssignable(expected, source);
  }

  /**
   * Whether one exact typed node carries the complete enum-payload proof.
   *
   * Compiler-owned macro fixtures use this to exercise the production
   * recognizer with invalid slots, unrelated same-named constructors, and
   * dynamic receivers. Control-flow suppression remains a separate planning
   * step because the same valid node needs no assertion inside a visible
   * TypeScript discriminant switch.
   */
  public static function hasExactEnumPayloadEvidence(expression: TypedExpr): Bool {
    return TsBoundaryPlanBuilder.enumPayloadEvidence(expression) != null;
  }

  /**
   * Starts generation-local plain-primitive type-property caches and optional
   * collision-free positive path whitelists.
   *
   * Holds only `String -> Bool` answers for the active generation (never Haxe
   * typed AST or `Type` objects) and is cleared on every `Generator.use()`
   * via `resetGeneration()`.
   */
  public static function startGeneration(?unwrapped: Array<genes.incremental.ModuleFingerprint.UnwrappedDeclaration>,
      preserveUniquePaths = false): Void {
    TsBoundaryPlanBuilder.startGeneration(unwrapped, preserveUniquePaths);
  }

  /** Clears generation-local caches before a new compiler-server request. */
  public static function resetGeneration(): Void {
    TsBoundaryPlanBuilder.resetGeneration();
  }

  /**
   * Updates the active positive whitelists if a fallback `Context.getModule` /
   * `Context.getType` lookup loads a declaration during generation.
   */
  public static function observeFallbackType(type: Type): Void {
    TsBoundaryPlanBuilder.observeFallbackType(type);
  }

  /**
   * Whether `path` is proven unique among `ClassType` declarations in the
   * active generation and cannot collide with a `KTypeParameter` (requires
   * `hasParams` for single-dot `pkg.Type` paths that could syntactically match
   * method type parameters `method.T`).
   */
  public static inline function isUniqueClassPath(path: String,
      hasParams: Bool): Bool {
    return TsBoundaryPlanBuilder.isUniqueClassPath(path, hasParams);
  }

  /**
   * Whether `path` is proven unique among named `ClassType` declarations in
   * the active generation (safe for positions like `FStatic(owner, _)` that
   * can never hold a `KTypeParameter`).
   */
  public static inline function isUniqueNamedClassPath(path: String): Bool {
    return TsBoundaryPlanBuilder.isUniqueNamedClassPath(path);
  }

  /**
   * Generation-cached check for whether a whitelisted `TInst` implements
   * `haxe.Constraints.IMap`, used by `TsNarrowingPlan.callEffects` to skip
   * `field.get()` on non-map receivers.
   */
  public static function cachedIsMapClass(path: String, ref: Ref<ClassType>,
      hasParams: Bool): Bool {
    return TsBoundaryPlanBuilder.cachedIsMapClass(path, ref, hasParams);
  }

  /** Generation-cached check for whether a 0-arg `TType` resolves to an `IMap`, keyed by collision-free `declarationCacheKey`. */
  public static function cachedIsMapTypedef(ref: Ref<DefType>): Bool {
    return TsBoundaryPlanBuilder.cachedIsMapTypedef(ref);
  }

  /**
   * Whether this is Haxe's exact lowered caught-value unwrap sequence.
   *
   * Both boundary planning and local TypeScript annotation consume this one
   * typed-AST predicate. Keeping the recognition here prevents the emitter
   * from accepting a broader dynamic initializer than the guarded-binding
   * proof.
   */
  public static function isLoweredCatchUnwrap(expression: TypedExpr): Bool {
    return TsBoundaryPlanBuilder.isExceptionCaughtUnwrap(expression);
  }

  public function new(enumCalls: ObjectMap<TypedExpr, TsEnumCallDecision>,
      enumDecisions: Array<TsEnumCallDecision>,
      enumReferences: ObjectMap<TypedExpr, TsEnumReferenceDecision>,
      enumReferenceDecisions: Array<TsEnumReferenceDecision>,
      enumPayloadReads: ObjectMap<TypedExpr, TsEnumPayloadReadDecision>,
      enumPayloadReadDecisions: Array<TsEnumPayloadReadDecision>,
      calls: ObjectMap<TypedExpr, TsCallDecision>,
      callDecisions: Array<TsCallDecision>,
      constructors: ObjectMap<TypedExpr, TsConstructorDecision>,
      constructorDecisions: Array<TsConstructorDecision>,
      returnBridges: ObjectMap<TypedExpr, TsValueBridge>,
      initializerBridges: ObjectMap<TypedExpr, TsValueBridge>,
      assignmentBridges: ObjectMap<TypedExpr, TsValueBridge>,
      uncheckedCastBridges: ObjectMap<TypedExpr, TsValueBridge>,
      hostCallbackBridges: ObjectMap<TypedExpr, TsHostCallbackBridge>,
      runtimeGuardBridges: ObjectMap<TypedExpr, TsRuntimeGuardBridge>,
      runtimeGuardDecisions: Array<TsRuntimeGuardBridge>,
      runtimeByteCacheReads: ObjectMap<TypedExpr, TsRuntimeByteCacheRead>,
      runtimeByteCacheReadDecisions: Array<TsRuntimeByteCacheRead>,
      retaggedLocalReads: ObjectMap<TypedExpr, Bool>,
      elidedPromiseResolves: ObjectMap<TypedExpr, TsElidedPromiseResolve>,
      valueBridges: Array<TsValueBridge>, inferredLocalIds: Map<Int, Bool>) {
    this.enumCalls = enumCalls;
    this.enumDecisions = enumDecisions.copy();
    this.enumReferences = enumReferences;
    this.enumReferenceDecisions = enumReferenceDecisions.copy();
    this.enumPayloadReads = enumPayloadReads;
    this.enumPayloadReadDecisions = enumPayloadReadDecisions.copy();
    this.calls = calls;
    this.callDecisions = callDecisions.copy();
    this.constructors = constructors;
    this.constructorDecisions = constructorDecisions.copy();
    this.returnBridges = returnBridges;
    this.initializerBridges = initializerBridges;
    this.assignmentBridges = assignmentBridges;
    this.uncheckedCastBridges = uncheckedCastBridges;
    this.hostCallbackBridges = hostCallbackBridges;
    this.runtimeGuardBridges = runtimeGuardBridges;
    this.runtimeGuardDecisions = runtimeGuardDecisions.copy();
    this.runtimeByteCacheReads = runtimeByteCacheReads;
    this.runtimeByteCacheReadDecisions = runtimeByteCacheReadDecisions.copy();
    this.retaggedLocalReads = retaggedLocalReads;
    this.elidedPromiseResolves = elidedPromiseResolves;
    this.valueBridges = valueBridges.copy();
    this.inferredLocalIds = inferredLocalIds;
  }

  /**
   * Whether an unchanged local must be declared without its type.
   *
   * Why: for `new Href("/x/1")` Haxe can make a temporary local of type
   * `String`. With the annotation `string`, TypeScript forgets the literal and
   * rejects the correct value where the local enters `Href`.
   */
  public function infersLocalType(local: TVar): Bool {
    return inferredLocalIds.exists(local.id);
  }

  /** Returns the decision for this exact typed callee occurrence. */
  public function enumCall(callee: TypedExpr): Null<TsEnumCallDecision> {
    return enumCalls.get(callee);
  }

  /** Returns the decision for this exact enum-constructor function value. */
  public function enumReference(expression: TypedExpr): Null<TsEnumReferenceDecision> {
    return enumReferences.get(expression);
  }

  /** Returns the decision for this exact compiler-owned payload read. */
  public function enumPayloadRead(expression: TypedExpr): Null<TsEnumPayloadReadDecision> {
    return enumPayloadReads.get(expression);
  }

  /** Returns the decision for this exact ordinary typed callee occurrence. */
  public function call(callee: TypedExpr): Null<TsCallDecision> {
    return calls.get(callee);
  }

  /** Returns the decision for this exact typed `new` expression. */
  public function constructor(expression: TypedExpr): Null<TsConstructorDecision> {
    return constructors.get(expression);
  }

  /** Returns the bridge for this exact typed `TReturn` occurrence. */
  public function returnBridge(expression: TypedExpr): Null<TsValueBridge> {
    return returnBridges.get(expression);
  }

  /** Returns a bridge keyed by the exact initializer expression. */
  public function initializerBridge(initializer: TypedExpr): Null<TsValueBridge> {
    return initializerBridges.get(initializer);
  }

  /** Returns the bridge for this exact typed assignment expression. */
  public function assignmentBridge(expression: TypedExpr): Null<TsValueBridge> {
    return assignmentBridges.get(expression);
  }

  /**
   * Returns the planned identity assertion for this exact unchecked cast
   * (`TCast(inner, null)`) when its source is not directly assignable to the
   * target in strict TypeScript.
   */
  public function uncheckedCastBridge(expression: TypedExpr): Null<TsValueBridge> {
    return uncheckedCastBridges.get(expression);
  }

  /** Returns the exact native-host callback decision for this assignment. */
  public function hostCallbackBridge(expression: TypedExpr): Null<TsHostCallbackBridge> {
    return hostCallbackBridges.get(expression);
  }

  /** Returns the opaque-guard decision for this exact local initializer. */
  public function runtimeGuardBridge(initializer: TypedExpr): Null<TsRuntimeGuardBridge> {
    return runtimeGuardBridges.get(initializer);
  }

  /** Returns the exact Haxe runtime byte-cache decision for this field read. */
  public function runtimeByteCacheRead(expression: TypedExpr): Null<TsRuntimeByteCacheRead> {
    return runtimeByteCacheReads.get(expression);
  }

  /**
   * Whether Haxe retagged this exact read of a nullable local as non-null.
   *
   * The local declaration deliberately stays nullable. Only this original
   * typed-AST read may receive TypeScript's compile-time-only `!` assertion.
   */
  public function localReadNeedsNonNullAssertion(expression: TypedExpr): Bool {
    return retaggedLocalReads.exists(expression);
  }

  /**
   * Returns the planned elision for a single-argument non-null
   * `Promise.resolve(value)` call whose Haxe optional-argument `Null<T>` cast
   * is redundant in TypeScript.
   */
  public function elidedPromiseResolve(callee: TypedExpr): Null<TsElidedPromiseResolve> {
    return elidedPromiseResolves.get(callee);
  }

  /** Every planned type reference, in deterministic source order. */
  public function referencedTypes(): Array<TsBoundaryReference> {
    final result = new Array<TsBoundaryReference>();
    for (decision in enumDecisions)
      for (type in decision.referencedTypes())
        result.push({
          type: type,
          pos: decision.pos,
          rule: "enum-call"
        });
    for (decision in enumReferenceDecisions)
      for (type in decision.parameters)
        result.push({
          type: type,
          pos: decision.pos,
          rule: "enum-reference"
        });
    for (decision in enumPayloadReadDecisions)
      result.push({
        type: decision.referencedType(),
        pos: decision.pos,
        rule: EnumPayloadRead
      });
    for (decision in callDecisions)
      for (bridge in decision.bridges)
        result.push({
          type: bridge.target,
          pos: bridge.source.pos,
          rule: CallArgument
        });
    for (decision in constructorDecisions)
      for (bridge in decision.bridges)
        result.push({
          type: bridge.target,
          pos: bridge.source.pos,
          rule: ConstructorArgument
        });
    for (bridge in valueBridges)
      result.push({
        type: bridge.target,
        pos: bridge.pos,
        rule: bridge.site
      });
    for (bridge in runtimeGuardDecisions)
      result.push({
        type: bridge.target,
        pos: bridge.pos,
        rule: RuntimeGuardedBinding
      });
    for (decision in runtimeByteCacheReadDecisions)
      switch decision.action {
        case NullableWrapper(target):
          result.push({
            type: target,
            pos: decision.pos,
            rule: "runtime-byte-cache-read"
          });
        case InitializedValueAs(target):
          result.push({
            type: target,
            pos: decision.pos,
            rule: "runtime-byte-cache-read"
          });
      }
    return result;
  }
}

private class TsBoundaryPlanBuilder {
  static inline final MAX_TYPE_DEPTH = 64;

  final enumCalls = new ObjectMap<TypedExpr, TsEnumCallDecision>();
  final enumDecisions = new Array<TsEnumCallDecision>();
  final enumReferences = new ObjectMap<TypedExpr, TsEnumReferenceDecision>();
  final enumReferenceDecisions = new Array<TsEnumReferenceDecision>();
  final enumPayloadReads = new ObjectMap<TypedExpr,
    TsEnumPayloadReadDecision>();
  final enumPayloadReadDecisions = new Array<TsEnumPayloadReadDecision>();
  final calls = new ObjectMap<TypedExpr, TsCallDecision>();
  final callDecisions = new Array<TsCallDecision>();
  final constructors = new ObjectMap<TypedExpr, TsConstructorDecision>();
  final constructorDecisions = new Array<TsConstructorDecision>();
  final returnBridges = new ObjectMap<TypedExpr, TsValueBridge>();
  final initializerBridges = new ObjectMap<TypedExpr, TsValueBridge>();
  final assignmentBridges = new ObjectMap<TypedExpr, TsValueBridge>();
  final uncheckedCastBridges = new ObjectMap<TypedExpr, TsValueBridge>();
  final hostCallbackBridges = new ObjectMap<TypedExpr, TsHostCallbackBridge>();
  final runtimeGuardBridges = new ObjectMap<TypedExpr, TsRuntimeGuardBridge>();
  final runtimeGuardDecisions = new Array<TsRuntimeGuardBridge>();
  final runtimeByteCacheReads = new ObjectMap<TypedExpr,
    TsRuntimeByteCacheRead>();
  final runtimeByteCacheReadDecisions = new Array<TsRuntimeByteCacheRead>();
  final retaggedLocalReads = new ObjectMap<TypedExpr, Bool>();
  final elidedPromiseResolves = new ObjectMap<TypedExpr,
    TsElidedPromiseResolve>();
  final prototypeBackedLocals = new Map<Int, Type>();
  // Haxe lowering can clone TVar wrapper objects. The compiler-assigned id is
  // the stable, function-local identity also used by Genes' name/flow plans.
  final exceptionUnwrapLocals = new Map<Int, Bool>();
  final valueBridges = new Array<TsValueBridge>();
  final activeEnumNarrowings = new Array<{
    receiver: String,
    owner: Ref<EnumType>,
    constructorIndex: Int
  }>();
  var currentModule: Null<Module>;
  var narrowingPlan: Null<TsNarrowingPlan>;
  var localBindingPlan: Null<LocalBindingPlan>;
  var currentOwnerModule: Null<String>;
  var currentOwnerName: Null<String>;
  var currentFieldName: Null<String>;

  /** True while the walked code belongs to an abstract. */
  var inAbstractImplementation = false;

  /** The expression of the field that is walked now. */
  var currentFieldExpression: Null<TypedExpr> = null;

  /**
   * The locals of the last field that `carriesLiteralOnce` read. One walk
   * answers for each local of that field.
   */
  var literalLocalsField: Null<TypedExpr> = null;

  var literalLocals: Map<Int, Int> = [];

  /**
   * The casts that are the whole value of a field in an object literal or of an
   * optional argument. Their assertion adds `null` only for a nullable value.
   */
  final presentCasts = new TypedExprMap<Bool>();

  /** See `TsBoundaryPlan.infersLocalType`. */
  final inferredLocalIds: Map<Int, Bool> = [];

  /** The last source file that `isAuthoredCast` read, and its text. */
  var castSourceFile: Null<String> = null;

  var castSourceText: Null<String> = null;
  var currentMethodFunction: Null<TypedExpr> = null;
  var currentFunctionHasControlFlow: Bool = true;
  var currentFunctionParamIds: Null<Map<Int, Bool>> = null;
  // Key the captured contract by the exact outer function, never by traversal
  // position. A nested callback must not inherit its enclosing method's return.
  final functionSourceReturns = new ObjectMap<TypedExpr, Type>();

  static var genAnyTarget: Null<Map<String, Bool>> = null;
  static var genUnknownType: Null<Map<String, Bool>> = null;
  static var genClosedEnumAbstract: Null<Map<String, Bool>> = null;
  static var genExactUnionOverride: Null<Map<String, Bool>> = null;
  static var genNoDynamicIndex: Null<Map<String, Bool>> = null;
  static var genNoThenable: Null<Map<String, Bool>> = null;
  static var genIsMapType: Null<Map<String, Bool>> = null;

  // Positive whitelists of collision-free public non-`@:native` paths in this
  // generation. Only `String -> Bool` primitives (zero AST/Type refs).
  // `genUniqueClassPath` maps path -> true when zero-param safe (0 dots or
  // >=2 lowercase package segments, impossible for any `KTypeParameter`), or
  // false when 1 dot (safe only when `params.length > 0` or `FStatic`).
  static var genUniqueClassPath: Null<Map<String, Bool>> = null;
  static var genUniqueEnumPath: Null<Map<String, Bool>> = null;
  static var genUniqueAbstractPath: Null<Map<String, Bool>> = null;

  public static function startGeneration(?unwrapped: Array<genes.incremental.ModuleFingerprint.UnwrappedDeclaration>,
      preserveUniquePaths = false): Void {
    clearAnswerCaches();
    if (preserveUniquePaths && genUniqueClassPath != null)
      return;
    if (unwrapped == null) {
      genUniqueClassPath = null;
      genUniqueEnumPath = null;
      genUniqueAbstractPath = null;
      return;
    }
    final inv = genes.TypedModuleInventory.uniquePathTables();
    final classes = copyStringMap(inv == null ? null : inv.classes);
    final enums = copyStringMap(inv == null ? null : inv.enums);
    final abstracts = copyStringMap(inv == null ? null : inv.abstracts);
    for (decl in unwrapped) {
      switch decl {
        case UDClass(cls):
          genes.TypedModuleInventory.recordUniquePath(classes, cls,
            cls.kind.match(KTypeParameter(_)));
        case UDEnum(enm):
          genes.TypedModuleInventory.recordUniquePath(enums, enm, false);
        case UDAbstract(abs):
          genes.TypedModuleInventory.recordUniquePath(abstracts, abs, false);
        case UDTypedef(_) | UDOther:
      }
    }
    final uniqueClasses = new Map<String, Bool>();
    for (path => key in classes)
      if (key != '')
        uniqueClasses.set(path, isZeroParamSafeClassPath(path));
    genUniqueClassPath = uniqueClasses;
    genUniqueEnumPath = toBoolWhitelist(enums);
    genUniqueAbstractPath = toBoolWhitelist(abstracts);
  }

  public static function resetGeneration(): Void {
    genAnyTarget = null;
    genUnknownType = null;
    genClosedEnumAbstract = null;
    genExactUnionOverride = null;
    genNoDynamicIndex = null;
    genNoThenable = null;
    genIsMapType = null;
    genUniqueClassPath = null;
    genUniqueEnumPath = null;
    genUniqueAbstractPath = null;
  }

  static function clearAnswerCaches(): Void {
    genAnyTarget = new Map();
    genUnknownType = new Map();
    genClosedEnumAbstract = new Map();
    genExactUnionOverride = new Map();
    genNoDynamicIndex = new Map();
    genNoThenable = new Map();
    genIsMapType = new Map();
  }

  public static function observeFallbackType(type: Type): Void {
    if (genUniqueClassPath == null)
      return;
    var invalidated = false;
    inline function removeBase(whitelist: Null<Map<String, Bool>>,
        base: BaseType): Void {
      if (whitelist == null)
        return;
      final path = base.pack.length == 0 ? base.name : base.pack.join('.')
        + '.'
        + base.name;
      if (whitelist.remove(path))
        invalidated = true;
      for (target in genes.TypedModuleInventory.nativeMetaTargets(base.meta))
        if (whitelist.remove(target))
          invalidated = true;
    }
    switch type {
      case TInst(ref, _):
        removeBase(genUniqueClassPath, ref.get());
      case TEnum(ref, _):
        removeBase(genUniqueEnumPath, ref.get());
      case TAbstract(ref, _):
        removeBase(genUniqueAbstractPath, ref.get());
      default:
    }
    if (invalidated && genAnyTarget != null)
      clearAnswerCaches();
  }

  static function copyStringMap(source: Null<Map<String, String>>): Map<String,
    String> {
    final copy = new Map<String, String>();
    if (source != null)
      for (k => v in source)
        copy.set(k, v);
    return copy;
  }

  static function toBoolWhitelist(source: Map<String, String>): Map<String,
    Bool> {
    final result = new Map<String, Bool>();
    for (path => key in source)
      if (key != '')
        result.set(path, true);
    return result;
  }

  static function isZeroParamSafeClassPath(path: String): Bool {
    final firstDot = path.indexOf('.');
    if (firstDot == -1)
      return true;
    final lastDot = path.lastIndexOf('.');
    if (firstDot == lastDot)
      return false;
    var start = 0;
    while (start < lastDot) {
      final code = path.charCodeAt(start);
      if (code == null || code < 'a'.code || code > 'z'.code)
        return false;
      final nextDot = path.indexOf('.', start);
      if (nextDot == -1 || nextDot >= lastDot)
        break;
      start = nextDot + 1;
    }
    return true;
  }

  public static inline function isUniqueClassPath(path: String,
      hasParams: Bool): Bool {
    final safeZero = genUniqueClassPath == null ? null : genUniqueClassPath.get(path);
    return safeZero != null && (hasParams || safeZero);
  }

  public static inline function isUniqueNamedClassPath(path: String): Bool {
    return genUniqueClassPath != null && genUniqueClassPath.exists(path);
  }

  public static inline function isUniqueEnumPath(path: String): Bool {
    return genUniqueEnumPath != null && genUniqueEnumPath.exists(path);
  }

  public static inline function isUniqueAbstractPath(path: String): Bool {
    return genUniqueAbstractPath != null && genUniqueAbstractPath.exists(path);
  }

  public static function cachedIsMapClass(path: String, ref: Ref<ClassType>,
      hasParams: Bool): Bool {
    final cache = genIsMapType;
    if (cache != null && isUniqueClassPath(path, hasParams)) {
      final key = 'I:' + path;
      final cached = cache.get(key);
      if (cached != null)
        return cached;
      final cls = ref.get();
      final result = classImplementsIMap(cls, new Map());
      cache.set(key, result);
      return result;
    }
    return classImplementsIMap(ref.get(), new Map());
  }

  public static function cachedIsMapTypedef(ref: Ref<DefType>): Bool {
    final cache = genIsMapType;
    if (cache != null) {
      final def = ref.get();
      final key = 'T:' + declarationCacheKey(def);
      final cached = cache.get(key);
      if (cached != null)
        return cached;
      final result = TsNarrowingPlan.mapValueType(def.type) != null;
      cache.set(key, result);
      return result;
    }
    return TsNarrowingPlan.mapValueType(ref.get().type) != null;
  }

  static function classImplementsIMap(classType: ClassType,
      seen: Map<String, Bool>): Bool {
    final id = declarationCacheKey(classType);
    if (seen.exists(id))
      return false;
    if (classType.module == "haxe.Constraints" && classType.name == "IMap")
      return true;
    seen.set(id, true);
    for (iface in classType.interfaces)
      if (classImplementsIMap(iface.t.get(), seen))
        return true;
    return classType.superClass != null
      && classImplementsIMap(classType.superClass.t.get(), seen);
  }

  public function new() {}

  inline function getLocalBindingPlan(): Null<LocalBindingPlan> {
    if (localBindingPlan == null && currentModule != null)
      localBindingPlan = currentModule.localBindingPlan;
    return localBindingPlan;
  }

  public function build(module: Module): TsBoundaryPlan {
    currentModule = module;
    narrowingPlan = module.tsNarrowingPlan;
    localBindingPlan = null;
    for (member in module.members) {
      switch member {
        case MClass(classType, _, fields):
          currentOwnerModule = classType.module;
          currentOwnerName = classType.name;
          inAbstractImplementation = classType.kind.match(KAbstractImpl(_));
          for (field in fields) {
            currentFieldName = field.name;
            final signature = SignatureCache.getSig(classType, field.isStatic,
              field.name);
            if (field.expr != null && signature != null
              && signature.retSourceType != null) {
              switch field.expr.expr {
                case TFunction(_): functionSourceReturns.set(field.expr,
                    signature.retSourceType);
                default:
              }
            }
            final fieldSourceType = SignatureCache.getFieldSourceType(classType,
              field.isStatic, field.name);
            final fieldExpected = NullishContract.forProperty(field.type,
              field.meta)
              .emittedType;
            final fieldSourceExpected = fieldSourceType == null ? null : NullishContract.forProperty(fieldSourceType,
              field.meta)
              .emittedType;
            currentMethodFunction = field.expr != null
              && field.expr.expr.match(TFunction(_)) ? field.expr : null;
            currentFieldExpression = field.expr;
            visit(field.expr, fieldExpected, null, null, fieldSourceExpected);
            currentFieldExpression = null;
            currentMethodFunction = null;
          }
          currentFieldName = null;
          if (classType.init != null) {
            currentFieldExpression = classType.init;
            visit(classType.init, classType.init.t, null);
            currentFieldExpression = null;
          }
          currentOwnerModule = null;
          currentOwnerName = null;
          inAbstractImplementation = false;
        case MMain(expression):
          currentOwnerModule = null;
          currentOwnerName = null;
          currentFieldName = null;
          visit(expression, expression.t, null);
        case MEnum(_, _) | MType(_, _):
      }
    }
    return new TsBoundaryPlan(enumCalls, enumDecisions, enumReferences,
      enumReferenceDecisions, enumPayloadReads, enumPayloadReadDecisions,
      calls, callDecisions, constructors, constructorDecisions, returnBridges,
      initializerBridges, assignmentBridges, uncheckedCastBridges,
      hostCallbackBridges, runtimeGuardBridges, runtimeGuardDecisions,
      runtimeByteCacheReads, runtimeByteCacheReadDecisions,
      retaggedLocalReads, elidedPromiseResolves, valueBridges,
      inferredLocalIds);
  }

  /**
   * Walks typed values with the exact destination supplied by their parent.
   *
   * A `TypedExpr` is one expression node in Haxe's already type-checked AST.
   * This is not a lowering or rewriting pass: it preserves those original node
   * identities and records decisions only for the reviewed parent slots.
   */
  function visit(expression: Null<TypedExpr>, expected: Null<Type>,
      currentReturn: Null<Type>, ?sourceReturn: Type, ?sourceExpected: Type,
      alreadyBridged = false, forWriteTarget = false, ?anonOwner: DefType,
      ?anonPath: String): Void {
    if (expression == null)
      return;
    switch expression.expr {
      case TConst(_) | TTypeExpr(_) | TIdent(_) | TBreak | TContinue:
        return;
      case TLocal(variable):
        planRetaggedLocalRead(expression, variable);
      case TField(_, FEnum(_, _)):
        planEnumReference(expression, expected);
      case TEnumParameter(receiver, constructor, _):
        planEnumPayloadRead(expression, receiver, constructor);
        visit(receiver, null, currentReturn, sourceReturn);
      case TFunction(fn):
        final prevHasControlFlow = currentFunctionHasControlFlow;
        final prevParamIds = currentFunctionParamIds;
        if (expression == currentMethodFunction) {
          currentFunctionHasControlFlow = functionBodyHasControlFlow(fn.expr);
          if (!currentFunctionHasControlFlow) {
            final paramIds = new Map<Int, Bool>();
            for (arg in fn.args)
              paramIds.set(arg.v.id, true);
            currentFunctionParamIds = paramIds;
          } else {
            currentFunctionParamIds = null;
          }
        } else {
          // Nested closures or non-method function expressions may capture
          // outer narrowed bindings or infer narrower parameter types.
          currentFunctionHasControlFlow = true;
          currentFunctionParamIds = null;
        }
        visit(fn.expr, null, fn.t, functionSourceReturns.get(expression));
        currentFunctionHasControlFlow = prevHasControlFlow;
        currentFunctionParamIds = prevParamIds;
      case TReturn(value):
        if (value != null) {
          if (!planPrototypeBackedReturn(expression, value, currentReturn))
            planValueBridge(expression, ReturnValue, value, currentReturn,
              returnBridges, null, sourceReturn);
          visit(value, currentReturn, currentReturn, sourceReturn,
            sourceReturn, returnBridges.exists(expression));
        }
      case TVar(variable, initializer):
        if (initializer != null) {
          if (isExceptionCaughtUnwrap(initializer))
            exceptionUnwrapLocals.set(variable.id, true);
          final prototypeTarget = isCurrentField("js.node.buffer.Buffer",
            "Helper",
            "bytesOfBuffer") ? prototypeCreatedType(initializer) : null;
          if (prototypeTarget != null)
            prototypeBackedLocals.set(variable.id, prototypeTarget);
          planValueBridge(expression, VariableInitializer, initializer,
            variable.t, initializerBridges, initializer);
          final initializerHandled = initializerBridges.exists(initializer)
            || runtimeGuardBridges.exists(initializer);
          final localSourceType = exprConsumesExpected(initializer) ? capturedLocalSourceType(variable) : null;
          visit(initializer, variable.t, currentReturn, sourceReturn,
            localSourceType, initializerHandled);
        }
      case TBinop(OpAssign, left, right):
        if (!planHostCallbackBridge(expression, left, right))
          planValueBridge(expression, AssignmentRhs, right, left.t,
            assignmentBridges);
        visit(left, null, currentReturn, sourceReturn, null, false, true);
        final assignmentHandled = assignmentBridges.exists(expression)
          || hostCallbackBridges.exists(expression);
        final rightSourceExpected = exprConsumesExpected(right) ? capturedExpressionSourceType(left) : null;
        final rightExpected = exprConsumesExpected(right) ? emittedWriteTargetType(left) : null;
        visit(right, rightExpected, currentReturn, sourceReturn,
          rightSourceExpected, assignmentHandled);
      case TBinop(OpAssignOp(_), left, right):
        visit(left, null, currentReturn, sourceReturn, null, false, true);
        visit(right, left.t, currentReturn, sourceReturn);
      case TUnop(OpIncrement | OpDecrement, _, target):
        visit(target, null, currentReturn, sourceReturn, null, false, true);
      case TCall(callee, arguments):
        final supportsArgs = supportsPlannedArgumentEmission(callee);
        final formal = supportsArgs ? callableArguments(callee.t) : null;
        if (!planEnumCall(expression, callee, arguments, expected,
          sourceExpected))
          planCallWithFormal(expression, callee, arguments, expected,
            supportsArgs, formal);
        visit(callee, null, currentReturn, sourceReturn);
        if (arguments.length > 0) {
          final enumDecision = enumCalls.get(callee);
          final callDecision = calls.get(callee);
          final elidedPromise = elidedPromiseResolves.get(callee);
          var calleeSigLoaded = false;
          var calleeSig: Null<SignatureCache.CachedSig> = null;
          var noOptUntil = -2;
          for (index in 0...arguments.length) {
            if (elidedPromise != null && index == 0) {
              // `TsModuleEmitter` prints `elidedPromise.inner` directly with
              // `elidedPromise.expected`, skipping outer erased `TCast` wrappers
              // on `arguments[0]`. Walk that same inner node so peeled wrappers
              // never register unemitted `uncheckedCastBridge` or `Register` uses.
              visit(elidedPromise.inner, elidedPromise.expected,
                currentReturn, sourceReturn);
              continue;
            }
            final argument = arguments[index];
            switch argument.expr {
              case TConst(_) | TTypeExpr(_) | TIdent(_):
                continue;
              case TLocal(variable):
                planRetaggedLocalRead(argument, variable);
                continue;
              default:
            }
            final argumentHandled = (enumDecision != null
              && enumDecision.bridgeAt(index) != null)
              || (callDecision != null && callDecision.bridgeAt(index) != null);
            if (!exprConsumesExpected(argument)) {
              visit(argument, null, currentReturn, sourceReturn, null,
                argumentHandled);
              continue;
            }
            if (noOptUntil == -2 && formal != null)
              noOptUntil = computeNoOptUntil(formal);
            final argExpected = formalArgumentExpectedTypeFast(formal, index,
              noOptUntil);
            if (!calleeSigLoaded && supportsArgs) {
              calleeSigLoaded = true;
              calleeSig = cachedSignatureForCallee(callee);
            }
            final rawArgSource = calleeSig != null
              && index < calleeSig.args.length ? calleeSig.args[index].sourceType : null;
            final ownerAppliedSource = rawArgSource == null ? null : applyCalleeOwnerTypeParams(callee,
              rawArgSource);
            final argSourceExpected = ownerAppliedSource == null ? null : normalizeFormalArgSourceTypeFast(formal,
              index, noOptUntil,
              instantiateCapturedArgSourceType(ownerAppliedSource,
                argExpected));
            if (formal != null && index < formal.length && formal[index].opt)
              markPresentCasts(argument);
            visit(argument, argExpected, currentReturn, sourceReturn,
              argSourceExpected, argumentHandled);
          }
        }
      case TNew(owner, parameters, arguments):
        final formal = constructorArguments(owner.get(), parameters);
        planConstructor(expression, arguments, formal);
        final ctorSig = SignatureCache.getSig(owner.get(), false, "new");
        final constructorDecision = constructors.get(expression);
        for (index in 0...arguments.length) {
          final argumentHandled = constructorDecision != null
            && constructorDecision.bridgeAt(index) != null;
          final argExpected = formalArgumentExpectedType(formal, index);
          final rawArgSource = ctorSig != null
            && index < ctorSig.args.length ? ctorSig.args[index].sourceType : null;
          final ownerAppliedSource = rawArgSource == null ? null : TypeTools.applyTypeParameters(rawArgSource,
            owner.get()
            .params, parameters);
          final argSourceExpected = normalizeFormalArgSourceType(formal,
            index,
            instantiateCapturedArgSourceType(ownerAppliedSource, argExpected));
          if (formal != null && index < formal.length && formal[index].opt)
            markPresentCasts(arguments[index]);
          visit(arguments[index], argExpected, currentReturn, sourceReturn,
            argSourceExpected, argumentHandled);
        }
      case TIf(condition, thenValue, elseValue):
        visit(condition, null, currentReturn, sourceReturn);
        final guard = opaqueRuntimeGuard(condition);
        if (guard != null)
          planImmediateRuntimeGuardedBinding(thenValue, guard.raw,
            guard.target, thenValue.pos);
        visit(thenValue, expected, currentReturn, sourceReturn, sourceExpected);
        if (elseValue != null)
          visit(elseValue, expected, currentReturn, sourceReturn,
            sourceExpected);
      case TSwitch(condition, cases, defaultValue):
        visit(condition, null, currentReturn, sourceReturn);
        for (entry in cases) {
          for (value in entry.values)
            visit(value, null, currentReturn, sourceReturn);
          final previousNarrowingCount = activeEnumNarrowings.length;
          addEnumSwitchNarrowings(condition, entry.values);
          visit(entry.expr, expected, currentReturn, sourceReturn,
            sourceExpected);
          activeEnumNarrowings.resize(previousNarrowingCount);
        }
        if (defaultValue != null)
          visit(defaultValue, expected, currentReturn, sourceReturn,
            sourceExpected);
      case TTry(body, catches):
        visit(body, expected, currentReturn, sourceReturn, sourceExpected);
        for (entry in catches)
          visit(entry.expr, expected, currentReturn, sourceReturn,
            sourceExpected);
      case TBlock(values):
        for (index in 0...values.length)
          visit(values[index], index == values.length - 1 ? expected : null,
            currentReturn, sourceReturn,
            index == values.length - 1 ? sourceExpected : null);
      case TParenthesis(inner) | TMeta(_, inner):
        visit(inner, expected, currentReturn, sourceReturn, sourceExpected,
          alreadyBridged, forWriteTarget);
      case TCast(inner, null):
        if (!alreadyBridged
          && planUncheckedCast(expression, inner, expected, sourceExpected))
          visit(erasedCastSource(inner), null, currentReturn, sourceReturn);
        else
          visit(inner, expected, currentReturn, sourceReturn, sourceExpected,
            alreadyBridged, forWriteTarget);
      case TArrayDecl(values):
        final element = arrayElement(expected);
        final elementSource = arrayElement(sourceExpected);
        for (value in values)
          visit(value, element, currentReturn, sourceReturn, elementSource);
      case TObjectDecl(fields):
        var anyNeedsExpected = false;
        for (field in fields)
          if (exprConsumesExpected(field.expr)) {
            anyNeedsExpected = true;
            break;
          }
        if (!anyNeedsExpected) {
          for (field in fields) {
            switch field.expr.expr {
              case TConst(_) | TTypeExpr(_) | TIdent(_):
              case TLocal(variable):
                planRetaggedLocalRead(field.expr, variable);
              default:
                visit(field.expr, null, currentReturn, sourceReturn);
            }
          }
        } else {
          final objectType = expected != null ? expected : expression.t;
          final ownerType = sourceExpected != null ? sourceExpected : objectType;
          final directOwner = extractTypedefOwner(ownerType);
          final effOwner = directOwner != null ? directOwner : anonOwner;
          final effPath = directOwner != null ? '' : (anonPath ?? '');
          final objectFieldsMap = resolveAnonymousFieldMap(objectType);
          final sourceFieldsMap = sourceExpected == null ? null : resolveAnonymousFieldMap(sourceExpected);
          final ownerFieldsMap = sourceExpected != null ? sourceFieldsMap : objectFieldsMap;
          for (field in fields) {
            switch field.expr.expr {
              case TConst(_) | TTypeExpr(_) | TIdent(_):
                continue;
              case TLocal(variable):
                planRetaggedLocalRead(field.expr, variable);
                continue;
              default:
            }
            if (!exprConsumesExpected(field.expr)) {
              visit(field.expr, null, currentReturn, sourceReturn);
              continue;
            }
            final nextPath = joinAnonPath(effPath, field.name);
            final expectedField = if (objectFieldsMap != null) {
              final classField = objectFieldsMap.get(field.name);
              classField == null ? null : (classField.meta.has(':optional') ? NullishContract.forField(classField)
                .emittedType : classField.type);
            } else {
              emittedAnonymousFieldType(objectType, field.name);
            };
            final sourceField = if (sourceExpected != null) {
              final direct = if (sourceFieldsMap != null) {
                final classField = sourceFieldsMap.get(field.name);
                classField == null ? null : (classField.meta.has(':optional') ? NullishContract.forField(classField)
                  .emittedType : classField.type);
              } else {
                emittedAnonymousFieldType(sourceExpected, field.name);
              };
              if (direct != null)
                direct
              else
                lookupCapturedAnonFieldSource(ownerFieldsMap, field.name,
                  effOwner, nextPath);
            } else {
              lookupCapturedAnonFieldSource(ownerFieldsMap, field.name,
                effOwner, nextPath);
            };
            markPresentCasts(field.expr);
            visit(field.expr, expectedField, currentReturn, sourceReturn,
              sourceField, false, false, effOwner, nextPath);
          }
        }
      case TField(receiver, field):
        planRuntimeByteCacheRead(expression, receiver, field, expected);
        final receiverAlreadySatisfiesField = !forWriteTarget
          && isRedundantFieldReceiverCast(expression, receiver, field);
        visit(receiver, null, currentReturn, sourceReturn, null,
          receiverAlreadySatisfiesField);
      case TArray(receiver, index):
        final receiverAlreadySatisfiesIndex = !forWriteTarget
          && isRedundantDynamicIndexReceiverCast(receiver, index);
        visit(receiver, null, currentReturn, sourceReturn, null,
          receiverAlreadySatisfiesIndex);
        visit(index, null, currentReturn, sourceReturn);
      case TBinop(_, left, right):
        visit(left, null, currentReturn, sourceReturn);
        visit(right, null, currentReturn, sourceReturn);
      case TUnop(_, _, target):
        visit(target, null, currentReturn, sourceReturn);
      case TEnumIndex(receiver):
        visit(receiver, null, currentReturn, sourceReturn);
      default:
        genes.incremental.RequestMeasure.plannerNode();
        expression.iter(child -> visit(child, null, currentReturn,
          sourceReturn));
    }
  }

  /**
   * Plans an exact constructor view for a payload read left without a switch.
   *
   * The authorization comes entirely from Haxe's final typed tree:
   *
   * - `TEnumParameter` names the exact constructor and payload slot;
   * - the receiver retains the exact applied enum type;
   * - the result retains the exact payload type.
   *
   * A captured signature for that same receiver local may preserve closed
   * abstract arguments erased by lowering; it does not authorize the read.
   *
   * Strings, generated property names, and TypeScript diagnostics contribute
   * no authority. Constructor-local generic parameters are initially rejected
   * because their exact application is not represented by the enum receiver.
   */
  function planEnumPayloadRead(expression: TypedExpr, receiver: TypedExpr,
      constructor: EnumField): Void {
    final decision = enumPayloadEvidence(expression);
    if (decision == null)
      return;
    if (hasActiveEnumNarrowing(receiver, decision.owner, constructor.index))
      return;

    enumPayloadReads.set(expression, decision);
    enumPayloadReadDecisions.push(decision);
  }

  /**
   * Validates the exact compiler-owned facts without consulting source text.
   *
   * The constructor's checked function result authenticates its enum owner.
   * This matters because another enum may legally define a same-named
   * constructor at the same numeric index.
   */
  public static function enumPayloadEvidence(expression: TypedExpr): Null<TsEnumPayloadReadDecision> {
    final parts = switch expression.expr {
      case TEnumParameter(receiver, constructor, payloadIndex):
        {
          receiver: receiver,
          constructor: constructor,
          payloadIndex: payloadIndex
        };
      default:
        return null;
    };
    final application = exactEnumApplication(parts.receiver.t);
    if (application == null
      || parts.constructor.params.length > 0
      || !compareExactTypes(parts.receiver.t, parts.receiver.t)
      || !compareExactTypes(expression.t, expression.t))
      return null;

    final constructorOwner = enumConstructorOwner(parts.constructor.type);
    if (constructorOwner == null
      || !sameBaseIdentity(constructorOwner.get(), application.owner.get()))
      return null;
    final declared = application.owner.get()
      .constructs.get(parts.constructor.name);
    if (declared == null || declared.index != parts.constructor.index)
      return null;
    final appliedConstructor = TypeTools.applyTypeParameters(declared.type,
      application.owner.get().params, application.parameters);
    final payload = switch appliedConstructor {
      case TFun(arguments, _)
        if (parts.payloadIndex >= 0 && parts.payloadIndex < arguments.length):
        arguments[parts.payloadIndex];
      default:
        return null;
    };
    if (!compareExactTypes(payload.t, expression.t))
      return null;
    // The lowered tree proves the constructor read. The same local's checked
    // source signature can additionally retain closed abstract arguments that
    // JS lowering erased. Keep those arguments in the existing variant view
    // so its payload agrees with the source-typed destination local.
    final sourceType = switch parts.receiver.expr {
      case TLocal(variable): SignatureCache.getLocalSourceType(variable);
      default: null;
    };
    final sourceApplication = sourceType == null ? null : exactEnumApplication(sourceType);
    final retainSource = sourceApplication != null
      && sameBaseIdentity(sourceApplication.owner.get(),
        application.owner.get());
    return new TsEnumPayloadReadDecision(expression, parts.receiver,
      application.owner, parts.constructor,
      retainSource ? sourceApplication.parameters : application.parameters,
      payload.name, retainSource);
  }

  static function enumConstructorOwner(type: Type): Null<Ref<EnumType>> {
    return switch resolveExact(type) {
      case TFun(_, result):
        final application = exactEnumApplication(result);
        application == null ? null : application.owner;
      default:
        null;
    }
  }

  /**
   * Records the exact discriminant facts TypeScript can see in one switch arm.
   *
   * Haxe lowers an ordinary enum match to a switch over
   * `receiver._hx_index`. Matching the same stable receiver and constructor
   * index lets native TypeScript control flow own the payload access.
   */
  function addEnumSwitchNarrowings(condition: TypedExpr,
      values: Array<TypedExpr>): Void {
    final receiver = enumIndexReceiver(condition);
    if (receiver == null)
      return;
    final key = stableEnumReceiverKey(receiver);
    final application = exactEnumApplication(receiver.t);
    if (key == null || application == null)
      return;
    for (value in values) {
      final index = enumCaseIndex(value);
      if (index != null)
        activeEnumNarrowings.push({
          receiver: key,
          owner: application.owner,
          constructorIndex: index
        });
    }
  }

  function hasActiveEnumNarrowing(receiver: TypedExpr, owner: Ref<EnumType>,
      constructorIndex: Int): Bool {
    final key = stableEnumReceiverKey(receiver);
    if (key == null)
      return false;
    for (fact in activeEnumNarrowings)
      if (fact.receiver == key
        && sameBaseIdentity(fact.owner.get(), owner.get())
        && fact.constructorIndex == constructorIndex)
        return true;
    return false;
  }

  static function exactEnumApplication(type: Type): Null<{
    owner: Ref<EnumType>,
    parameters: Array<Type>
  }> {
    return switch resolveExact(type) {
      case TEnum(owner, parameters):
        {owner: owner, parameters: parameters};
      default:
        null;
    }
  }

  static function enumIndexReceiver(expression: TypedExpr): Null<TypedExpr> {
    return switch erasedCastSource(expression).expr {
      case TEnumIndex(receiver): receiver;
      default: null;
    }
  }

  static function enumCaseIndex(expression: TypedExpr): Null<Int> {
    return switch erasedCastSource(expression).expr {
      case TConst(TInt(value)): value;
      default: null;
    }
  }

  /**
   * Stable, evaluation-free identity for the receiver forms Haxe uses in an
   * emitted enum switch. Unknown or effectful shapes fail closed.
   */
  static function stableEnumReceiverKey(expression: TypedExpr): Null<String> {
    return switch erasedCastSource(expression).expr {
      case TLocal(variable):
        'local:' + variable.id;
      case TConst(TThis):
        "this";
      case TField(receiver, field):
        final parent = stableEnumReceiverKey(receiver);
        parent == null ? null : '$parent.' + stableFieldKey(field);
      default:
        null;
    }
  }

  static function stableFieldKey(field: FieldAccess): String {
    return switch field {
      case FInstance(owner, _, reference):
        final type = owner.get();
        'instance:' + type.module + '.' + type.name + ':' + reference.get()
          .name;
      case FStatic(owner, reference):
        final type = owner.get();
        'static:' + type.module + '.' + type.name + ':' + reference.get().name;
      case FAnon(reference):
        'anonymous:' + reference.get().name;
      case FDynamic(name):
        'dynamic:$name';
      case FClosure(owner, reference):
        final ownerName = if (owner == null) "anonymous"; else {
          final value = owner.c.get();
          '' + value.module + '.' + value.name;
        };
        'closure:$ownerName:' + reference.get().name;
      case FEnum(owner, enumField):
        final type = owner.get();
        'enum:' + type.module + '.' + type.name + ':' + enumField.name;
    }
  }

  /**
   * Preserves a non-null fact attached to one read of a nullable local.
   *
   * Why: inline expansion can introduce a temporary to evaluate a receiver
   * once before evaluating a side-effectful argument. Haxe keeps the
   * temporary's declaration nullable, but its checked AST can retag the exact
   * later `TLocal` read as the non-null payload type. TypeScript sees only the
   * nullable declaration and otherwise reports that the temporary may be
   * `null`.
   *
   * For example, Haxe can lower this:
   *
   * ```haxe
   * receiver.push(build(value));
   * ```
   *
   * into the equivalent typed sequence:
   *
   * ```haxe
   * var temporary:Null<Receiver> = receiver;
   * var built = build(value);
   * temporary.push(built); // this read is typed as Receiver
   * ```
   *
   * What: record only that exact read node. The emitted declaration remains
   * `Receiver | null`; assignment targets and other reads do not inherit the
   * decision.
   *
   * How: require an ordinary Haxe `Null<T>` declaration, a read that no longer
   * permits null, and exact type identity between the read and the declaration
   * after removing only its outer Haxe `Null`. Dynamic, Unknown,
   * Undefinable, and unresolved types fail closed. Existing flow facts also
   * take precedence so Genes does not print a redundant assertion.
   */
  function planRetaggedLocalRead(expression: TypedExpr, variable: TVar): Void {
    if (variable.t == expression.t)
      return;
    final declared = NullishContract.forType(variable.t);
    if (!declared.haxeAllowsNull || declared.preservesUndefined
      || declared.dynamicBoundary)
      return;
    final read = NullishContract.forType(expression.t);
    if (read.haxeAllowsNull
      || read.preservesUndefined
      || read.dynamicBoundary
      || !compareExactTypes(expression.t,
        NullishContract.stripHaxeNull(variable.t))
      || isKnownNonNull(expression))
      return;

    retaggedLocalReads.set(expression, true);
  }

  /**
   * Plans the two private cache reads whose runtime provenance survives in
   * the typed AST produced from Haxe's JS `Bytes` implementation.
   *
   * Why: the ambient declarations must keep the fields optional for arbitrary
   * native buffers, but Haxe's untyped standard-library code carries a
   * stronger contract at specific reads. A nullable `hxBytes` lookup observes
   * an absent JavaScript property as Haxe `null`; a `bufferValue` read from a
   * typed `Bytes` object's private storage follows its initialized backing
   * buffer. The third cache, `bytes`, is declared but deliberately not planned
   * because normal inlining erases the `Bytes.fastGet` call identity.
   *
   * How: require the original untyped `FDynamic` access, the exact property
   * name, and the compiler-owned API that establishes its meaning.
   * `hxBytes` is limited to Haxe's `Bytes.ofData`; `bufferValue` must be read
   * from the exact private storage field of a typed `haxe.io.Bytes` instance.
   * A same-named read from a fresh native buffer has no proof and therefore
   * receives no decision.
   */
  function planRuntimeByteCacheRead(expression: TypedExpr,
      receiver: TypedExpr, field: FieldAccess, expected: Null<Type>): Void {
    final name = switch field {
      case FDynamic(value): value;
      default: return;
    };

    final action: Null<TsRuntimeByteCacheReadAction> = switch name {
      case "hxBytes"
        if (isCurrentField("haxe.io.Bytes", "Bytes", "ofData")
          && isArrayBufferStorage(receiver.t)):
        if (expected != null && isNullableHaxeBytes(expected))
          NullableWrapper(expected) else null;
      case "bufferValue"
        if (isUint8ArrayStorage(receiver.t)
          && isHaxeBytesStorageField(receiver)):
        final target = expected == null ? expression.t : expected;
        if (isExactArrayBuffer(target)) InitializedValueAs(target) else null;
      default:
        null;
    };
    if (action == null)
      return;

    final decision = new TsRuntimeByteCacheRead(expression, action);
    runtimeByteCacheReads.set(expression, decision);
    runtimeByteCacheReadDecisions.push(decision);
  }

  static function isNullableHaxeBytes(type: Type): Bool {
    final contract = NullishContract.forType(type);
    if (!contract.haxeAllowsNull || contract.preservesUndefined)
      return false;
    return isExactHaxeBytes(NullishContract.stripHaxeNull(type));
  }

  static function isExactHaxeBytes(type: Type): Bool {
    return switch resolve(type) {
      case TInst(_.get() => {module: "haxe.io.Bytes", name: "Bytes"}, []):
        true;
      default:
        false;
    }
  }

  static function isArrayBufferStorage(type: Type): Bool {
    return isClassOrSubclass(type, "js.lib.ArrayBuffer", "ArrayBuffer");
  }

  static function isExactArrayBuffer(type: Type): Bool {
    return switch resolve(type) {
      case TInst(_.get() => {
        module: "js.lib.ArrayBuffer",
        name: "ArrayBuffer"
      }, []):
        true;
      default:
        false;
    }
  }

  static function isUint8ArrayStorage(type: Type): Bool {
    return isClassOrSubclass(type, "js.lib.Uint8Array", "Uint8Array");
  }

  function isCurrentField(module: String, owner: String, field: String): Bool {
    return currentOwnerModule == module && currentOwnerName == owner
      && currentFieldName == field;
  }

  static function isHaxeBytesStorageField(expression: TypedExpr): Bool {
    return switch erasedCastSource(expression).expr {
      case TField(_,
        FInstance(_.get() => {module: "haxe.io.Bytes", name: "Bytes"}, _,
          _.get() => field)):
        TypeUtil.classFieldName(field) == "b";
      default:
        false;
    }
  }

  static function isClassOrSubclass(type: Type, module: String, name: String,
      depth = 0): Bool {
    if (depth > MAX_TYPE_DEPTH)
      return false;
    return switch type {
      case TType(_, _) | TLazy(_):
        isClassOrSubclass(Context.follow(type), module, name, depth + 1);
      case TMono(reference) if (reference.get() != null):
        isClassOrSubclass(reference.get(), module, name, depth + 1);
      case TInst(reference, _):
        final owner = reference.get();
        if (owner.module == module && owner.name == name) true; else
          if (owner.superClass != null) {
          final parentType = TInst(owner.superClass.t, owner.superClass.params);
          isClassOrSubclass(parentType, module, name, depth + 1);
        } else false;
      default:
        false;
    }
  }

  /**
   * Bridges a local created from the exact prototype of its return class.
   *
   * hxnodejs constructs a zero-copy `Bytes` wrapper with
   * `Object.create(Bytes.prototype)`, fills its storage fields, then returns
   * that same local. JavaScript therefore has the correct runtime prototype,
   * but TypeScript sees only the anonymous fields assigned afterward. This
   * proof records the identity assertion only when the created prototype and
   * declared return type are exactly `haxe.io.Bytes`. Other
   * `Object.create(Target.prototype)` patterns remain outside this
   * byte-runtime compatibility rule.
   */
  function planPrototypeBackedReturn(parent: TypedExpr, source: TypedExpr,
      target: Null<Type>): Bool {
    if (target == null)
      return false;
    final local = switch erasedCastSource(source).expr {
      case TLocal(variable): variable;
      default: return false;
    };
    final prototypeType = prototypeBackedLocals.get(local.id);
    if (prototypeType == null || !compareExactTypes(target, prototypeType))
      return false;
    final lbp = getLocalBindingPlan();
    if (lbp == null || lbp.isReassigned(local))
      return false;

    final bridge = new TsValueBridge(parent, ReturnValue, source, target);
    returnBridges.set(parent, bridge);
    valueBridges.push(bridge);
    return true;
  }

  static function prototypeCreatedType(expression: TypedExpr): Null<Type> {
    return switch erasedCastSource(expression).expr {
      case TCall(callee, [prototype]) if (isObjectCreate(callee)):
        final target = prototypeOwnerType(prototype);
        if (target != null && isExactHaxeBytes(target)) target else null;
      default:
        null;
    }
  }

  static function isObjectCreate(callee: TypedExpr): Bool {
    return switch erasedCastSource(callee).expr {
      case TField(_,
        FStatic(_.get() => {module: "js.lib.Object", name: "Object"},
          _.get() => field)):
        TypeUtil.classFieldName(field) == "create";
      default:
        false;
    }
  }

  static function prototypeOwnerType(expression: TypedExpr): Null<Type> {
    return switch erasedCastSource(expression).expr {
      case TField(owner, field) if (TypeUtil.fieldName(field) == "prototype"):
        switch erasedCastSource(owner).expr {
          case TTypeExpr(moduleType = TClassDecl(_)):
            DependencyPlan.moduleTypeToType(moduleType);
          default:
            null;
        }
      default:
        null;
    }
  }

  /**
   * Plans an enum constructor that Haxe has accepted as a function value.
   *
   * The expected callable's result selects the enum application. Requiring the
   * constructor's complete checked function type to match that expected
   * callable keeps this rule deliberately narrow: optionality differences,
   * function variance, nullability bridges, unresolved types, and unrelated
   * callable conversions remain visible to TypeScript.
   */
  function planEnumReference(expression: TypedExpr,
      expected: Null<Type>): Void {
    final expectedCallable = callableArgumentsAndReturn(expected);
    if (expectedCallable == null)
      return;
    final application = TypeUtil.enumConstructorApplication(expression,
      expectedCallable.result);
    if (application == null || !compareExactTypes(expected, expression.t))
      return;

    final decision = new TsEnumReferenceDecision(expression,
      application.parameters);
    enumReferences.set(expression, decision);
    enumReferenceDecisions.push(decision);
  }

  function planEnumCall(call: TypedExpr, callee: TypedExpr,
      arguments: Array<TypedExpr>, expected: Null<Type>,
      sourceExpected: Null<Type>): Bool {
    switch erasedCastSource(callee).expr {
      case TField(_, FEnum(_, _)):
      default:
        return false;
    }
    final destination = expected == null ? call.t : expected;
    final application = TypeUtil.enumConstructorApplication(callee,
      destination);
    if (application == null)
      return false;
    // Source return signatures retain closed enum domains erased by full DCE.
    // Recover only this same constructor's destination application. Lowered
    // argument types below remain the authority for nullability conversions.
    final sourceApplication = sourceExpected == null ? null : TypeUtil.enumConstructorApplication(callee,
      sourceExpected);
    final parameters = sourceApplication == null ? application.parameters : sourceApplication.parameters;
    // Keep the established `never` inference path for explicit null literals.
    // This first boundary-plan slice owns destination-driven non-null payloads.
    if (Lambda.exists(arguments, TypeUtil.isNullConstant))
      return true;

    // Keep nullability evidence on the lowered call, but render an admitted
    // bridge with the same source signature as the constructor declaration.
    // Erasure can otherwise turn a closed enum payload into `string` here.
    final sourceSignatureArguments = switch erasedCastSource(callee).expr {
      case TField(_, FEnum(owner, field)):
        final sourceType = SignatureCache.getEnumConstructorSourceType(owner.get(),
          field);
        sourceType == null ? null : callableArguments(haxe.macro.TypeTools.applyTypeParameters(sourceType,
          owner.get()
          .params, parameters));
      default: null;
    };
    // A generic constructor such as Value<T>(value:T) has no enum abstract
    // in its own signature. Its captured destination supplies that argument.
    final sourceArguments = sourceSignatureArguments != null ? [for (argument in sourceSignatureArguments) argument.t] : (sourceApplication == null ? null : sourceApplication.argumentTypes);
    final bridges = new Array<TsEnumArgumentBridge>();
    for (index in 0...arguments.length) {
      if (index >= application.argumentTypes.length)
        break;
      final target = application.argumentTypes[index];
      final source = erasedCastSource(arguments[index]);
      final relation = compareBoundaryTypes(target, source.t);
      final targetParameter = typeParameterIdentity(target);
      final sourceParameter = typeParameterIdentity(source.t);
      if ((relation == NullabilityOnly && !isKnownNonNull(arguments[index]))
        || (targetParameter != null && targetParameter != sourceParameter)) {
        if (!isTypeScriptAcceptedTopLevelWidening(target, source.t))
          bridges.push(new TsEnumArgumentBridge(index,
            source, sourceArguments != null && index < sourceArguments.length ? sourceArguments[index] : target, sourceArguments != null
            && index < sourceArguments.length));
      }
    }

    final decision = new TsEnumCallDecision(call, callee, parameters,
      application.argumentTypes, bridges, sourceApplication != null);
    enumCalls.set(callee, decision);
    enumDecisions.push(decision);
    return true;
  }

  /**
   * Plans nullability-only conversions for an ordinary function call.
   *
   * Compiler intrinsics and calls whose callee is itself a call keep their
   * specialized lowering paths. Planning them here could replace syntax such
   * as `js.Syntax.code(...)` with an ordinary TypeScript function call.
   */
  function planCallWithFormal(call: TypedExpr, callee: TypedExpr,
      arguments: Array<TypedExpr>, expected: Null<Type>, supportsArgs: Bool,
      formal: Null<Array<{
      name: String,
      opt: Bool,
      t: Type
    }>>): Void {
    if (!supportsArgs || formal == null)
      return;

    if (planNonNullPromiseResolveCall(call, callee, arguments, formal,
      expected))
      return;

    var bridges: Null<Array<TsCallArgumentBridge>> = null;
    final count = arguments.length < formal.length ? arguments.length : formal.length;
    for (index in 0...count) {
      final source = erasedCastSource(arguments[index]);
      final target = formal[index].t;
      if (compareBoundaryTypes(target, source.t) == NullabilityOnly
        && !isTypeScriptAcceptedTopLevelWidening(target, source.t)
        && !isKnownNonNull(arguments[index])
        && !isPresentOverrideEntry(arguments[index], source, target)) {
        if (bridges == null)
          bridges = [];
        bridges.push(new TsCallArgumentBridge(index, source, target));
      }
    }
    if (bridges == null)
      return;

    final resolvedArguments = [for (argument in formal) argument.t];
    final decision = new TsCallDecision(call, callee, resolvedArguments,
      bridges);
    calls.set(callee, decision);
    callDecisions.push(decision);
    }

  /**
   * Plans a single-argument non-null `Promise.resolve(value)` call.
   *
   * Why: Haxe's `Promise.resolve(?value: T): Promise<T>` marks `value` optional,
   * so Haxe wraps non-null values in an erased `TCast` to `Null<T>` (or unifies
   * against `Null<T>`). Left unstripped, `Register.unsafeCast<T | null>(...)`
   * widens TypeScript's inferred `Promise<T>` to `Promise<T | null>`.
   *
   * What/How: keep both outcomes inside the boundary plan so `DependencyPlan`
   * and `LexicalBindingUsePlan` remain the single authority for every emitted
   * `import type` and `Register` binding:
   * - When the value already matches `strippedTarget` without literal-widening
   *   loss, record an elision (`elidedPromiseResolves`) so emission prints
   *   `Promise.resolve(inner)` directly with `strippedTarget` as expected type.
   * - Otherwise, record a `TsCallDecision` with a non-null
   *   `TsCallArgumentBridge` to `strippedTarget` so cross-module target types
   *   are automatically reserved before writers open.
   */
  function planNonNullPromiseResolveCall(call: TypedExpr, callee: TypedExpr,
      arguments: Array<TypedExpr>, formal: Array<{
      name: String,
      opt: Bool,
      t: Type
    }>, expected: Null<Type>): Bool {
    if (!TypeUtil.isJsPromiseResolveCallee(callee) || arguments.length != 1
      || formal.length < 1)
      return false;

    final callValueType = TypeUtil.jsPromiseValueType(call.t);
    if (callValueType == null
      || NullishContract.forType(callValueType).haxeAllowsNull)
      return false;

    final expectedValueType = expected == null ? null : TypeUtil.jsPromiseValueType(expected);
    if (expectedValueType != null
      && NullishContract.forType(expectedValueType).haxeAllowsNull)
      return false;

    final inner = erasedCastSource(arguments[0]);
    final castExpr = explicitErasedCast(arguments[0]);
    final castTarget = if (castExpr != null
      && NullishContract.forType(castExpr.t).haxeAllowsNull) {
      final candidate = NullishContract.stripHaxeNull(castExpr.t);
      if (!isAnyTarget(candidate)
        && !TypeUtil.isJsPromiseThenableType(candidate))
        candidate
      else
        null;
    } else {
      null;
    };
    final preferredExpected = if (expectedValueType != null
      && !isAnyTarget(expectedValueType)
      && !TypeUtil.isJsPromiseThenableType(expectedValueType))
      expectedValueType else null;
    final strippedTarget = preferredExpected != null ? preferredExpected : (castTarget != null ? castTarget : callValueType);
    if (TypeUtil.isJsPromiseThenableType(strippedTarget))
      return false;

    final targetIsUnknown = isUnknownType(strippedTarget);
    if (!targetIsUnknown
      && (TypeUtil.isNullConstant(arguments[0])
        || TypeUtil.isJsPromiseThenableType(inner.t)
        || TypeUtil.jsPromiseValueType(inner.t) != null))
      return false;

    final literalWideningRisk = isLiteralBearingSource(inner)
      && containsLiteralSensitiveTarget(strippedTarget, 0);
    final innerNullish = NullishContract.forType(inner.t);
    final strippedNullish = NullishContract.forType(strippedTarget);
    final matchesUndefinableWidening = strippedNullish.explicitUndefined
      && !innerNullish.haxeAllowsNull
      && !innerNullish.explicitUndefined
      && switch resolveProjectionShell(strippedTarget) {
        case TAbstract(_, [expectedValue]):
          matchesSameShape(expectedValue, inner.t, false, 0);
        default:
          false;
      };
    final skipCast = isAnyTarget(strippedTarget)
      || targetIsUnknown
      || (!literalWideningRisk
        && (TsBoundaryPlan.matchesNonNullPromiseValue(strippedTarget, inner)
          || matchesUndefinableWidening
          || (innerNullish.haxeAllowsNull
            && isKnownNonNull(arguments[0])
            && matchesSameShape(strippedTarget,
              NullishContract.stripHaxeNull(inner.t), false, 0))));

    if (skipCast) {
      elidedPromiseResolves.set(callee, {
        inner: inner,
        expected: strippedTarget,
        explicitUnknownTypeArg: targetIsUnknown
        && !hasDirectUnknownTsType(inner)
      });
      return true;
    }

    final bridge = new TsCallArgumentBridge(0, inner, strippedTarget,
      inner.expr.match(TObjectDecl(_)));
    final decision = new TsCallDecision(call, callee, [strippedTarget],
      [bridge]);
    calls.set(callee, decision);
    callDecisions.push(decision);
    return true;
    }

  /**
   * Reports whether a method body contains any control-flow branch, loop,
   * short-circuit, assignment, raw `js.Syntax` statement, or TS assertion call
   * that could trigger TypeScript control-flow narrowing on `unknown` bindings.
   */
  static function functionBodyHasControlFlow(expr: TypedExpr): Bool {
    var found = false;
    function walk(node: TypedExpr): Void {
      if (found)
        return;
      switch node.expr {
        case TFunction(_):
          // Nested closures are checked separately and always fail closed.
          return;
        case TIf(_, _, _) | TSwitch(_, _, _) | TWhile(_, _, _) |
          TFor(_, _, _) | TTry(_, _) | TThrow(_):
          found = true;
          return;
        case TBinop(OpBoolAnd | OpBoolOr | OpNullCoal | OpAssign | OpAssignOp(_),
          _, _):
          found = true;
          return;
        case TCall(callee, _):
          if (!supportsPlannedArgumentEmission(callee)) {
            found = true;
            return;
          }
          switch unwrapSyntax(callee).expr {
            case TField(_, FStatic(_, cf) | FInstance(_, _, cf)):
              final field = cf.get();
              final retOverride = TypeUtil.stringMetadata(field.meta,
                ":ts.returnType") ?? TypeUtil.stringMetadata(field.meta,
                  ":genes.returnType");
              if (retOverride != null
                && StringTools.startsWith(StringTools.trim(retOverride),
                  "asserts")) {
                found = true;
                return;
              }
            default:
          }
          node.iter(walk);
        default:
          node.iter(walk);
      }
    }
    walk(expr);
    return found;
  }

  /**
   * Returns true only when `expr` is emitted as a TypeScript reference whose
   * own static type is provably `unknown` without needing `<unknown>` on
   * `Promise.resolve`.
   *
   * Fails closed (keeping `Promise.resolve<unknown>(...)`) for literals,
   * composite expressions, raw-syntax calls, locals or fields inside any
   * method with control-flow narrowing, `TVar` locals (which may omit `: unknown`
   * under `ExplicitTypeArguments`), optional fields normalized with `?? null`,
   * getters/parameterized-class fields, and callable `FVar` fields or
   * `@:ts.type`-overridden call targets.
   */
  function hasDirectUnknownTsType(expr: TypedExpr): Bool {
    if (!isUnknownType(expr.t) || isKnownNonNull(expr))
      return false;
    return switch unwrapSyntax(expr).expr {
      case TLocal(variable):
        if (currentFunctionHasControlFlow
          || currentFunctionParamIds == null
          || !currentFunctionParamIds.exists(variable.id)) false else {
          final varOverride = TypeUtil.stringMetadata(variable.meta,
            ":ts.type") ?? TypeUtil.stringMetadata(variable.meta,
              ":genes.type");
          varOverride == null ? isUnknownType(variable.t) : varOverride == "unknown";
        };
      case TField(target, FInstance(cls, _, cf)):
        if (currentFunctionHasControlFlow) false else {
          final cl = cls.get();
          final field = cf.get();
          final targetNullish = NullishContract.forType(target.t);
          if (cl.isExtern
            || cl.params.length > 0
            || extractTypeOverrideInfo(target.t) != null
            || targetNullish.haxeAllowsNull
            || targetNullish.explicitUndefined
            || !field.kind.match(FVar(AccNormal | AccNo, _))
            || NullishContract.forField(field).mayBeOmitted)
            false
          else {
            final fieldOverride = TypeUtil.stringMetadata(field.meta,
              ":ts.type") ?? TypeUtil.stringMetadata(field.meta, ":genes.type");
            fieldOverride == null ? (isUnknownType(field.type)
              && isUnknownType(expr.t)) : fieldOverride == "unknown";
          }
        };
      case TField(_, FStatic(cls, cf)):
        if (currentFunctionHasControlFlow) false else {
          final cl = cls.get();
          final field = cf.get();
          if (cl.isExtern
            || cl.params.length > 0
            || !field.kind.match(FVar(AccNormal | AccNo, _))
            || NullishContract.forField(field).mayBeOmitted)
            false
          else {
            final fieldOverride = TypeUtil.stringMetadata(field.meta,
              ":ts.type") ?? TypeUtil.stringMetadata(field.meta, ":genes.type");
            fieldOverride == null ? (isUnknownType(field.type)
              && isUnknownType(expr.t)) : fieldOverride == "unknown";
          }
        };
      case TField(target, FAnon(cf)):
        if (currentFunctionHasControlFlow) false else {
          final field = cf.get();
          final targetNullish = NullishContract.forType(target.t);
          if (extractTypeOverrideInfo(target.t) != null
            || targetNullish.haxeAllowsNull
            || targetNullish.explicitUndefined
            || !field.kind.match(FVar(AccNormal | AccNo, _))
            || NullishContract.forField(field).mayBeOmitted)
            false
          else {
            final fieldOverride = TypeUtil.stringMetadata(field.meta,
              ":ts.type") ?? TypeUtil.stringMetadata(field.meta, ":genes.type");
            fieldOverride == null ? (isUnknownType(field.type)
              && isUnknownType(expr.t)) : fieldOverride == "unknown";
          }
        };
      case TCall(callee, _):
        if (!supportsPlannedArgumentEmission(callee)) false else
          switch unwrapSyntax(callee).expr {
          case TField(target, FInstance(cls, _, cf)):
            final cl = cls.get();
            final field = cf.get();
            final targetNullish = NullishContract.forType(target.t);
            if (cl.isExtern
              || cl.params.length > 0
              || field.params.length > 0
              || !field.kind.match(FMethod(MethNormal | MethInline))
              || extractTypeOverrideInfo(target.t) != null
              || targetNullish.haxeAllowsNull
              || targetNullish.explicitUndefined
              || TypeUtil.stringMetadata(field.meta, ":ts.type") != null
              || TypeUtil.stringMetadata(field.meta,
                ":genes.type") != null) false else {
              final retOverride = TypeUtil.stringMetadata(field.meta,
                ":ts.returnType") ?? TypeUtil.stringMetadata(field.meta,
                  ":genes.returnType");
              if (retOverride != null)
                retOverride == "unknown"
              else
                switch resolve(field.type) {
                  case TFun(_, ret): isUnknownType(ret);
                  default: false;
                };
            }
          case TField(_, FStatic(cls, cf)):
            final cl = cls.get();
            final field = cf.get();
            if (cl.isExtern
              || cl.params.length > 0
              || field.params.length > 0
              || !field.kind.match(FMethod(MethNormal | MethInline))
              || TypeUtil.stringMetadata(field.meta, ":ts.type") != null
              || TypeUtil.stringMetadata(field.meta,
                ":genes.type") != null) false else {
              final retOverride = TypeUtil.stringMetadata(field.meta,
                ":ts.returnType") ?? TypeUtil.stringMetadata(field.meta,
                  ":genes.returnType");
              if (retOverride != null)
                retOverride == "unknown"
              else
                switch resolve(field.type) {
                  case TFun(_, ret): isUnknownType(ret);
                  default: false;
                };
            }
          default:
            false;
        };
      default:
        false;
    };
  }

  /**
   * Tells if a value that cannot be null enters a type with `@:ts.type` through
   * a cast node. Then only the node decides if an assertion is necessary. The
   * representation differs from the nullable argument type by `Null` alone, but
   * that does not ask for an assertion.
   */
  static function isPresentOverrideEntry(argument: TypedExpr,
      source: TypedExpr, target: Type): Bool {
    return explicitErasedCast(argument) != null
      && !NullishContract.allowsNull(source.t) && hasOverrideEntry(target);
  }

  function markPresentCasts(value: TypedExpr): Void {
    switch value.expr {
      case TCast(inner, null):
        presentCasts.set(value, true);
        markPresentCasts(inner);
      case TParenthesis(inner) | TMeta(_, inner):
        markPresentCasts(inner);
      default:
    }
  }

  static function explicitErasedCast(expression: TypedExpr): Null<TypedExpr> {
    return switch expression.expr {
      case TCast(_, null): expression;
      case TParenthesis(inner) | TMeta(_, inner): explicitErasedCast(inner);
      default: null;
    };
  }

  static function callableArgumentsAndReturn(type: Null<Type>): Null<{
    arguments: Array<{name: String, opt: Bool, t: Type}>,
    result: Type
  }> {
    if (type == null)
      return null;
    return switch resolveBoundaryShell(type) {
      case TFun(arguments, result):
        {arguments: arguments, result: result};
      default:
        null;
    }
  }

  function planValueBridge(parent: TypedExpr, site: TsBoundarySite,
      source: TypedExpr, target: Null<Type>,
      index: ObjectMap<TypedExpr, TsValueBridge>, ?key: TypedExpr,
      ?sourceTarget: Type): Void {
    if (target == null
      || compareBoundaryTypes(target, source.t) != NullabilityOnly
      || isTypeScriptAcceptedTopLevelWidening(target, source.t)
      || isKnownNonNull(source))
      return;
    final useCaptured = sourceTarget != null && !isAnyTarget(sourceTarget);
    final bridge = new TsValueBridge(parent, site, source,
      useCaptured ? sourceTarget : target, useCaptured);
    index.set(key == null ? parent : key, bridge);
    valueBridges.push(bridge);
  }

  /**
   * Plans a typed runtime identity assertion (`Register.unsafeCast<T>(source)`)
   * for an unchecked Haxe cast (`TCast(inner, null)`) whose source is not
   * directly assignable to the destination in strict TypeScript.
   *
   * Why: `ExprEmitter.emitValue` erases `TCast(inner, null)` to preserve
   * classic JavaScript semantics. In TypeScript output, erasing an unchecked
   * cast from a non-`Dynamic` source to an unrelated type produces invalid
   * strict TypeScript (such as assigning `string` to an unrelated class).
   *
   * What/How: plan the exact target type here before dependency planning and
   * lexical binding-use planning run. `DependencyPlanBuilder` then reserves
   * any cross-module `import type`, `LexicalBindingUsePlan` registers
   * `Register` on the exact `TCast` expression in `TypeScriptProfileOnly`, and
   * classic JavaScript remains unchanged.
   */
  function planUncheckedCast(expression: TypedExpr, inner: TypedExpr,
      expected: Null<Type>, ?sourceExpected: Type): Bool {
    final source = erasedCastSource(inner);
    if (isStatementOnlyExpression(source) || TypeUtil.isNullConstant(source))
      return false;
    switch source.expr {
      case TTypeExpr(_):
        return false;
      case TField(receiver, _) if (isAnyTarget(receiver.t)):
        return false;
      default:
    }
    if (isAnyTarget(source.t))
      return false;

    var fromSourceExpected = false;
    var target = if (sourceExpected != null && !isAnyTarget(sourceExpected)) {
      fromSourceExpected = true;
      sourceExpected;
    } else if (!isAnyTarget(expression.t)
      && (expected == null
        || expected == expression.t
        || isAnyTarget(expected)
        || isVoidType(expected)
        || isUnknownType(expected)
        || isTypeScriptTypeAssignable(expected, expression.t, false, 0))) {
      expression.t;
    } else if (expected != null && !isAnyTarget(expected)) {
      expected;
    } else null;
    if (target == null || isVoidType(target) || isUnknownType(target))
      return false;

    if (isTypeScriptAssignable(target, source))
      return false;
    if (!NullishContract.allowsNull(target)
      && NullishContract.allowsNull(source.t) && isKnownNonNull(inner)) {
      final nonNullSourceType = stripAllHaxeNull(source.t);
      if (isCompilerAbstractRepresentationCast(target, source,
        nonNullSourceType)
        || isTypeScriptTypeAssignable(target, nonNullSourceType,
          source.expr.match(TObjectDecl(_)), 0, objectDeclFields(source)))
        return false;
    }
    if (leavesOverrideCheckToTypeScript(expression, source, target))
      return false;
    // Haxe types an optional place as `Null<T>`, but TypeScript can declare it
    // as `T | undefined`. An assertion of a present value must not add `null`.
    if (presentCasts.exists(expression)
      && !NullishContract.allowsNull(source.t))
      target = stripAllHaxeNull(target);

    final capturedSourceTarget = fromSourceExpected
      || containsCapturedClosedEnumAbstract(target);
    final bridge = new TsValueBridge(expression, UncheckedCast, source,
      target, capturedSourceTarget);
    uncheckedCastBridges.set(expression, bridge);
    valueBridges.push(bridge);
    return true;
  }

  /**
   * Returns true when a value that enters a type with `@:ts.type` must be
   * printed without an assertion, so that TypeScript checks it.
   *
   * Why: Genes cannot read the text of an override, so the value looks
   * unrelated to the abstract. An assertion there hides a wrong value from
   * TypeScript, and an override such as `string` widens a literal that a host
   * function needs. Example: `new Href("/x/1")`, where `Href` is an abstract
   * over `String` with a template string type, prints `"/x/1"`.
   *
   * What: Haxe already accepted the value as the representation of the
   * abstract, by one of its `from` types, or as a member of an `EitherType`.
   * The assertion stays when
   *
   * - the author wrote `cast` at this place. This is an explicit unchecked
   *   cast. A `cast` inside an inline method does not count at the place of
   *   the call, because there TypeScript can check the argument;
   * - this is the printed constructor of the abstract, and the value is not
   *   written there. Example: `this = v` with `v: string`. The author has no
   *   cast to write there, and no caller can make this body valid;
   * - TypeScript cannot accept the value for a reason that Haxe allows: it can
   *   be null or undefined, or its type is `unknown`.
   */
  function leavesOverrideCheckToTypeScript(expression: TypedExpr,
      source: TypedExpr, target: Type): Bool {
    final presentTarget = stripAllHaxeNull(target);
    final presentSource = stripAllHaxeNull(source.t);
    if (!hasOverrideEntry(presentTarget))
      return false;
    if (isUnknownType(presentSource)
      || NullishContract.forType(presentSource).explicitUndefined
      || (NullishContract.allowsNull(source.t)
        && !NullishContract.allowsNull(target) && !isKnownNonNull(source)))
      return false;
    final isPlainString = baseTypeOverrideOf(presentTarget) == 'string'
      && isHaxeStringType(presentSource);
    if ((!isPlainString && !isAcceptedWithoutCast(presentTarget, presentSource))
      || isAuthoredCast(expression, source))
      return false;
    if (isPlainString)
      return true;
    return switch source.expr {
      case TLocal(_) | TField(_, _) | TArray(_, _) | TCall(_, _)
        if (inAbstractImplementation && currentFieldName == '_new'):
        false;
      case TLocal(local):
        if (isPrimitiveType(presentSource) && carriesLiteralOnce(local))
          inferredLocalIds.set(local.id, true);
        true;
      default:
        true;
    }
  }

  static function isPrimitiveType(type: Type): Bool {
    return isHaxeStringType(type) || switch resolve(type) {
      case TAbstract(reference, []): reference.get()
          .module == 'StdTypes' && ['Int', 'Float', 'Bool'].contains(reference.get()
          .name);
      default: false;
    }}

  /**
   * Tells if this local only carries a literal, or a choice between literals,
   * to one place. A second read, such as a comparison, needs the declared type.
   * A `Dynamic` value needs it too: without the type, TypeScript infers `any`
   * and checks nothing.
   */
  function carriesLiteralOnce(local: TVar): Bool {
    if (currentFieldExpression == null)
      return false;
    if (literalLocalsField != currentFieldExpression) {
      literalLocalsField = currentFieldExpression;
      literalLocals = literalLocalsOf(currentFieldExpression);
    }
    return literalLocals.get(local.id) == 1;
  }

  /** The number of reads of each local that starts with a literal. */
  static function literalLocalsOf(field: TypedExpr): Map<Int, Int> {
    final reads = new Map<Int, Int>();
    function visitUse(expression: TypedExpr): Void
      switch expression.expr {
        case TLocal(local) if (reads.exists(local.id)):
          reads.set(local.id, reads.get(local.id) + 1);
        case TVar(local, value) if (value != null && isLiteralChoice(value)):
          reads.set(local.id, 0);
          visitUse(value);
        default:
          expression.iter(visitUse);
      }
    visitUse(field);
    return reads;
  }

  static function isLiteralChoice(value: TypedExpr): Bool {
    final source = erasedCastSource(value);
    return switch source.expr {
      case TConst(TString(_) | TInt(_) | TFloat(_) | TBool(_)): true;
      case TUnop(OpNeg, false, inner): isLiteralChoice(inner);
      case TIf(_, first, second): second != null && isLiteralChoice(first) && isLiteralChoice(second);
      default: false;
    }
  }

  /**
   * Tells if a value can enter `target` through a type with `@:ts.type`: the
   * type itself, the type that an alias names, or a member of an `EitherType`.
   */
  static function hasOverrideEntry(target: Type, depth = 0): Bool {
    final shell = depth > MAX_TYPE_DEPTH ? null : resolveBoundaryShell(stripAllHaxeNull(target));
    return switch shell {
      case null: false;
      case TAbstract(_, _) | TType(_, _) if (hasTypeOverrideShell(shell)):
        true;
      case TType(reference, applied):
        hasOverrideEntry(typedefBody(reference.get(), applied), depth + 1);
      default: final members = unionMembersOf(shell); members != null && Lambda.exists(members,
          member -> hasOverrideEntry(member, depth
          + 1));
    }
  }

  /**
   * Tells if Haxe accepts `source` for `target`, as the representation of an
   * abstract, by one of its `from` types, or by a normal conversion.
   */
  static function isAcceptedWithoutCast(target: Type, source: Type,
      depth = 0): Bool {
    final shell = depth > MAX_TYPE_DEPTH ? null : resolveBoundaryShell(stripAllHaxeNull(target));
    return switch shell {
      case null: false;
      case TType(reference, applied):
        isAcceptedWithoutCast(typedefBody(reference.get(), applied), source,
          depth + 1);
      case TAbstract(reference, applied):
        final members = unionMembersOf(shell);
        members != null ? Lambda.exists(members,
          member -> isAcceptedWithoutCast(member, source,
            depth + 1)) : entersAbstract(reference.get(), applied, source);
      default:
        TypeTools.unify(source, shell);
    }
  }

  static function typedefBody(definition: DefType, applied: Array<Type>): Type
    return TypeTools.applyTypeParameters(definition.type, definition.params,
      applied);

  static function entersAbstract(abstractType: AbstractType,
      parameters: Array<Type>, source: Type): Bool {
    inline function apply(type: Type): Type
      return TypeTools.applyTypeParameters(type, abstractType.params,
        parameters);
    final accepted = [apply(abstractType.type)];
    for (conversion in abstractType.from)
      if (conversion.field == null)
        accepted.push(apply(conversion.t));
    // An abstract over the same representation is accepted too, as in a method
    // that turns a route URL into its path.
    var candidate = source;
    for (_ in 0...8) {
      for (type in accepted)
        if (TypeTools.unify(candidate, type))
          return true;
      switch resolveProjectionShell(candidate) {
        case TAbstract(reference, applied)
          if (!reference.get().meta.has(':coreType')):
          final inner = reference.get();
          candidate = TypeTools.applyTypeParameters(inner.type, inner.params,
            applied);
        default:
          return false;
      }
    }
    return false;
  }

  /**
   * Tells if the author wrote `cast` for this node, in the field that is
   * printed.
   *
   * Why: the typed tree has the same node for `cast value` and for a conversion
   * that Haxe inserts. Only the position differs. Haxe gives an inserted
   * conversion the position of the value, and it gives each node of an inlined
   * body the position of the call.
   *
   * With `-D keep-inline-positions`, a node of an inlined body keeps its own
   * position. A `cast` there is outside the printed field, so it does not
   * count. A `cast` that a macro wrote is outside the field too, and it counts
   * only without that define.
   *
   * How: a position counts characters. Text that cannot be read counts as an
   * authored cast, because then the assertion keeps the output valid.
   */
  function isAuthoredCast(expression: TypedExpr, value: TypedExpr): Bool {
    final position = Context.getPosInfos(expression.pos);
    if (Context.defined('keep-inline-positions')
      && !isInsideCurrentField(position))
      return false;
    if (castSourceFile != position.file) {
      castSourceFile = position.file;
      castSourceText = try sys.io.File.getContent(position.file)
      catch (_:haxe.Exception) null;
    }
    if (castSourceText == null)
      return true;
    final text = castSourceText.substring(position.min, position.max);
    final valuePosition = Context.getPosInfos(value.pos);
    return
      isWholeCast(text, valuePosition.file == position.file && valuePosition.min == position.min);
  }

  /**
   * Tells if the whole text is one unchecked `cast`, which can be in
   * parentheses. Example: `(cast value : Href)`. These texts are different:
   *
   * - `(cast value : Route).href()`: the cast is only the receiver of a call;
   * - `cast(value, Bool)`: Haxe checks this cast at run time. A conversion of
   *   its result is not a cast.
   * - `(cast value : Bool)` before an inline `@:from` method. The conversion is
   *   not a cast. Its value starts together with the parentheses
   *   (`sameStart`). In `(cast value : Href)` the value starts later.
   */
  static function isWholeCast(text: String, sameStart: Bool): Bool {
    if (sameStart && text.fastCodeAt(0) == '('.code)
      return false;
    var depth = 0;
    var castDepth = -1;
    // The comma of `cast(value, Bool)` is directly in the parentheses, and no
    // type check (`:`) comes before it. A `?` takes the next `:`.
    var choices = 0;
    var hasTypeCheck = false;
    var previous = '';
    var argumentDepth = -1;
    for (part in sourceTokens(text)) {
      if (depth < castDepth && part != ')') {
        // In `((cast value) : Href)`, the type check belongs to the cast.
        if (part != ':')
          return false;
        castDepth = depth;
      }
      switch part {
        case '(' | '[' | '{':
          depth++;
          if (previous == 'cast' && castDepth == depth - 1 && part == '(')
            argumentDepth = depth;
        case ')' | ']' | '}':
          depth--;
          if (depth < argumentDepth)
            argumentDepth = -1;
        case 'cast' if (castDepth < 0):
          castDepth = depth;
        case '?' if (depth == argumentDepth):
          choices++;
        case ':' if (depth == argumentDepth):
          if (choices > 0)
            choices--
          else
            hasTypeCheck = true;
        case ',' if (sameStart && depth == argumentDepth && !hasTypeCheck):
          return false;
        default:
          if (castDepth < 0)
            return false;
      }
      previous = part;
    }
    return castDepth >= 0;
  }

  /** The tokens of Haxe source text, without spaces and comments. */
  static function sourceTokens(text: String): Array<String> {
    final token = ~/^(?:\s+|\/\/[^\n]*|\/\*(?:(?!\*\/)[\s\S])*\*\/|"(?:[^"\\]|\\[\s\S])*"|'(?:[^'\\]|\\[\s\S])*'|~\/(?:[^\\\/]|\\[\s\S])*\/|\w+|\?[?.]|[\s\S])/;
    final tokens = [];
    var rest = text;
    while (rest.length > 0 && token.match(rest)) {
      final part = token.matched(0);
      rest = token.matchedRight();
      if (!part.isSpace(0) && !part.startsWith('//') && !part.startsWith('/*'))
        tokens.push(part);
    }
    return tokens;
  }

  function isInsideCurrentField(position: {file: String, min: Int, max: Int}): Bool {
    if (currentFieldExpression == null)
      return false;
    final field = Context.getPosInfos(currentFieldExpression.pos);
    return position.file == field.file && position.min >= field.min
      && position.max <= field.max;
  }

  static inline function exprConsumesExpected(expression: TypedExpr): Bool {
    return switch expression.expr {
      case TConst(_) | TLocal(_) | TTypeExpr(_) | TIdent(_) | TFunction(_) |
        TBinop(_, _, _) | TUnop(_, _, _) | TNew(_, _, _) | TArray(_, _) |
        TEnumParameter(_, _, _):
        false;
      case TField(_,
        FInstance(_, _, _) | FStatic(_, _) | FAnon(_) | FClosure(_, _)):
        false;
      default:
        true;
    };
  }

  static function resolveAnonymousFieldMap(type: Type): Null<Map<String,
    ClassField>> {
    final resolved = resolve(type);
    if (resolved == null)
      return null;
    return switch resolved {
      case TAnonymous(anonRef):
        final map = new Map<String, ClassField>();
        for (field in anonRef.get().fields)
          map.set(field.name, field);
        map;
      default:
        null;
    };
  }

  static function lookupCapturedAnonFieldSource(ownerFieldsMap: Null<Map<String,
    ClassField>>, fieldName: String,
      owner: Null<DefType>, fieldPath: String): Null<Type> {
    if (ownerFieldsMap == null)
      return null;
    final field = ownerFieldsMap.get(fieldName);
    if (field == null)
      return null;
    final captured = SignatureCache.getAnonFieldSourceType(field.pos, owner,
      fieldPath);
    return normalizeCapturedFieldSourceType(captured, field);
  }

  static function computeNoOptUntil(formal: Array<{
    name: String,
    opt: Bool,
    t: Type
  }>): Int {
    var hasOpt = false;
    for (arg in formal)
      if (arg.opt) {
        hasOpt = true;
        break;
      }
    return hasOpt ? TypeUtil.lastRequiredParameterIndex(formal) : formal.length;
  }

  static function formalArgumentExpectedTypeFast(formal: Null<Array<{
    name: String,
    opt: Bool,
    t: Type
  }>>, index: Int,
      noOptUntil: Int): Null<Type> {
    if (formal == null || formal.length == 0)
      return null;
    if (index < formal.length) {
      final arg = formal[index];
      final restElem = restElementType(arg.t);
      if (restElem != null)
        return restElem;
      final effectiveOpt = arg.opt && index > noOptUntil;
      return effectiveOpt ? NullishContract.forParameter(arg.t, true)
        .emittedType : arg.t;
    }
    return restElementType(formal[formal.length - 1].t);
  }

  static function normalizeFormalArgSourceTypeFast(formal: Null<Array<{
    name: String,
    opt: Bool,
    t: Type
  }>>, index: Int,
      noOptUntil: Int, sourceType: Null<Type>): Null<Type> {
    if (sourceType == null)
      return null;
    final unwrapped = unwrapRestElementType(sourceType);
    if (unwrapped == null || formal == null || index >= formal.length)
      return unwrapped;
    final arg = formal[index];
    if (restElementType(arg.t) != null)
      return unwrapped;
    final effectiveOpt = arg.opt && index > noOptUntil;
    return effectiveOpt ? NullishContract.forParameter(unwrapped, true)
      .emittedType : unwrapped;
  }

  static function isStatementOnlyExpression(expression: TypedExpr): Bool {
    return switch expression.expr {
      case TVar(_, _) | TFor(_, _, _) | TWhile(_, _, _) | TReturn(_) |
        TBreak | TContinue:
        true;
      case TBlock(expressions): expressions.length == 0 || isStatementOnlyExpression(expressions[expressions.length
          - 1]);
      default:
        false;
    };
  }

  static function capturedLocalSourceType(variable: TVar): Null<Type> {
    return
      SignatureCache.getLocalSourceType(variable) ?? SignatureCache.getDirectEnumLocalSourceType(variable);
  }

  static function emittedWriteTargetType(left: TypedExpr): Type {
    return switch unwrapSyntax(left).expr {
      case TField(_,
        FAnon(fieldRef) | FInstance(_, _, fieldRef) | FStatic(_, fieldRef)):
        final contract = NullishContract.forField(fieldRef.get());
        (contract.normalizeNullWriteToUndefined || contract.explicitUndefined) ? NullishContract.stripHaxeNull(left.t) : left.t;
      default:
        left.t;
    };
  }

  static function emittedAnonymousFieldType(objectType: Type,
      fieldName: String): Null<Type> {
    final resolved = resolve(objectType);
    if (resolved != null) {
      switch resolved {
        case TAnonymous(anonRef):
          for (field in anonRef.get().fields)
            if (field.name == fieldName)
              return NullishContract.forField(field).emittedType;
        default:
      }
    }
    return TypeUtil.anonymousFieldType(objectType, fieldName);
  }

  static function capturedExpressionSourceType(expression: TypedExpr): Null<Type> {
    return switch unwrapSyntax(expression).expr {
      case TLocal(variable):
        capturedLocalSourceType(variable);
      case TField(_, FStatic(ownerRef, fieldRef)):
        final field = fieldRef.get();
        final captured = SignatureCache.getFieldSourceType(ownerRef.get(),
          true, field.name);
        normalizeCapturedFieldSourceType(captured, field);
      case TField(_, FInstance(ownerRef, ownerParams, fieldRef)):
        final owner = ownerRef.get();
        final field = fieldRef.get();
        final captured = SignatureCache.getFieldSourceType(owner, false,
          field.name);
        final applied = captured == null ? null : TypeTools.applyTypeParameters(captured,
          owner.params, ownerParams);
        normalizeCapturedFieldSourceType(applied, field);
      case TField(receiver, FAnon(fieldRef)):
        final field = fieldRef.get();
        final anonOwner = resolveAnonFieldAccess(receiver, field.name);
        final captured = SignatureCache.getAnonFieldSourceType(field.pos,
          anonOwner != null ? anonOwner.owner : null,
          anonOwner != null ? anonOwner.fieldPath : field.name);
        normalizeCapturedFieldSourceType(captured, field);
      default:
        null;
    };
  }

  static inline function joinAnonPath(prefix: Null<String>,
      fieldName: String): String {
    return (prefix == null || prefix.length == 0) ? fieldName : prefix
      + '.'
      + fieldName;
  }

  static function resolveAnonFieldAccess(receiver: TypedExpr,
      fieldName: String): Null<{
      owner: DefType,
      fieldPath: String
    }> {
    final path = [fieldName];
    var current = receiver;
    var depth = 0;
    while (depth < MAX_TYPE_DEPTH) {
      depth++;
      while (true) {
        switch current.expr {
          case TParenthesis(inner) | TMeta(_, inner):
            current = inner;
          default:
            break;
        }
      }
      final owner = extractTypedefOwner(current.t);
      if (owner != null) {
        path.reverse();
        return {owner: owner, fieldPath: path.join('.')};
      }
      switch current.expr {
        case TCast(inner, null) if (isNullabilityOnlyCast(current.t, inner.t)):
          current = inner;
        case TField(next, FAnon(parentRef)):
          path.push(parentRef.get().name);
          current = next;
        default:
          return null;
      }
    }
    return null;
    }

  static function isNullabilityOnlyCast(target: Type, source: Type,
      depth = 0): Bool {
    if (depth > MAX_TYPE_DEPTH)
      return false;
    if (TsBoundaryPlan.compareTypes(target, source) != Incompatible)
      return true;
    final unwrappedTarget = stripAllHaxeNull(resolveProjectionShell(target) ?? target);
    final unwrappedSource = stripAllHaxeNull(resolveProjectionShell(source) ?? source);
    return switch [unwrappedTarget, unwrappedSource] {
      case [TAnonymous(targetRef), TAnonymous(sourceRef)]:
        if (targetRef == sourceRef) true else {
          final targetFields = targetRef.get().fields;
          final sourceFields = sourceRef.get().fields;
          if (targetFields.length != sourceFields.length)
            false
          else {
            final sourceByName = new Map<String, ClassField>();
            for (field in sourceFields)
              sourceByName.set(field.name, field);
            var ok = true;
            for (field in targetFields) {
              final other = sourceByName.get(field.name);
              if (other == null
                || !isNullabilityOnlyCast(field.type, other.type, depth + 1)) {
                ok = false;
                break;
              }
            }
            ok;
          }
        }
      default:
        false;
    };
  }

  static function normalizeCapturedFieldSourceType(captured: Null<Type>,
      field: ClassField): Null<Type> {
    if (captured == null)
      return null;
    final contract = NullishContract.forField(field);
    return (contract.normalizeNullWriteToUndefined
      || contract.explicitUndefined) ? NullishContract.stripHaxeNull(captured) : captured;
  }

  static function cachedSignatureForCallee(callee: TypedExpr): Null<SignatureCache.CachedSig> {
    return switch unwrapSyntax(callee).expr {
      case TField(_, FStatic(ownerRef, fieldRef)):
        SignatureCache.getSig(ownerRef.get(), true, fieldRef.get().name);
      case TField(_, FInstance(ownerRef, _, fieldRef)):
        SignatureCache.getSig(ownerRef.get(), false, fieldRef.get().name);
      default:
        null;
    };
  }

  static function applyCalleeOwnerTypeParams(callee: TypedExpr,
      sourceType: Type): Type {
    return switch unwrapSyntax(callee).expr {
      case TField(_, FInstance(ownerRef, ownerParams, _)):
        TypeTools.applyTypeParameters(sourceType, ownerRef.get().params,
          ownerParams);
      default:
        sourceType;
    };
  }

  static function formalArgumentExpectedType(formal: Null<Array<{
    name: String,
    opt: Bool,
    t: Type
  }>>, index: Int): Null<Type> {
    if (formal == null || formal.length == 0)
      return null;
    if (index < formal.length) {
      final arg = formal[index];
      final restElem = restElementType(arg.t);
      if (restElem != null)
        return restElem;
      final noOptUntil = TypeUtil.lastRequiredParameterIndex(formal);
      final effectiveOpt = arg.opt && index > noOptUntil;
      return NullishContract.forParameter(arg.t, effectiveOpt).emittedType;
    }
    return restElementType(formal[formal.length - 1].t);
  }

  static function normalizeFormalArgSourceType(formal: Null<Array<{
    name: String,
    opt: Bool,
    t: Type
  }>>, index: Int,
      sourceType: Null<Type>): Null<Type> {
    if (sourceType == null)
      return null;
    final unwrapped = unwrapRestElementType(sourceType);
    if (unwrapped == null || formal == null || index >= formal.length)
      return unwrapped;
    final arg = formal[index];
    if (restElementType(arg.t) != null)
      return unwrapped;
    final noOptUntil = TypeUtil.lastRequiredParameterIndex(formal);
    final effectiveOpt = arg.opt && index > noOptUntil;
    return NullishContract.forParameter(unwrapped, effectiveOpt).emittedType;
  }

  /**
   * Structurally substitutes declaration-level method `KTypeParameter`s in a
   * `SignatureCache` captured argument type from the call site's instantiated
   * formal parameter type. Fails closed (`null`) if any foreign type parameter
   * remains uninstantiated so callers never emit undeclared generic names.
   */
  static function instantiateCapturedArgSourceType(captured: Null<Type>,
      instantiatedExpected: Null<Type>): Null<Type> {
    if (captured == null)
      return null;
    final unwrappedCaptured = unwrapRestElementType(captured);
    if (unwrappedCaptured == null)
      return null;
    final allowedIds = new Map<String, Bool>();
    if (instantiatedExpected != null)
      collectTypeParameterIdentities(instantiatedExpected, allowedIds, 0);
    if (!hasForeignTypeParameter(unwrappedCaptured, allowedIds, 0))
      return unwrappedCaptured;
    if (instantiatedExpected == null)
      return null;
    final bindings = new Map<String, Type>();
    if (!collectTypeParameterBindings(unwrappedCaptured, instantiatedExpected,
      bindings, 0))
      return null;
    final substituted = substituteTypeParametersByIdentity(unwrappedCaptured,
      bindings, 0);
    return hasForeignTypeParameter(substituted, allowedIds,
      0) ? null : substituted;
  }

  static function collectTypeParameterIdentities(type: Type,
      out: Map<String, Bool>, depth: Int): Void {
    if (depth > MAX_TYPE_DEPTH)
      return;
    switch type {
      case TInst(ref, []) if (ref.get().kind.match(KTypeParameter(_))):
        final id = typeParameterIdentity(type);
        if (id != null)
          out.set(id, true);
      case TInst(_, params) | TEnum(_, params) | TType(_, params) |
        TAbstract(_, params):
        for (param in params)
          collectTypeParameterIdentities(param, out, depth + 1);
      case TFun(args, ret):
        for (arg in args)
          collectTypeParameterIdentities(arg.t, out, depth + 1);
        collectTypeParameterIdentities(ret, out, depth + 1);
      case TAnonymous(anonRef):
        for (field in anonRef.get().fields)
          collectTypeParameterIdentities(field.type, out, depth + 1);
      case TDynamic(elem) if (elem != null):
        collectTypeParameterIdentities(elem, out, depth + 1);
      case TMono(ref) if (ref.get() != null):
        collectTypeParameterIdentities(ref.get(), out, depth + 1);
      case TLazy(resolveFn):
        collectTypeParameterIdentities(resolveFn(), out, depth + 1);
      default:
    }
  }

  static function hasForeignTypeParameter(type: Type,
      allowedIds: Map<String, Bool>, depth: Int): Bool {
    if (depth > MAX_TYPE_DEPTH)
      return true;
    return switch type {
      case TInst(ref, []) if (ref.get()
        .kind.match(KTypeParameter(_))): final id = typeParameterIdentity(type); id == null || !allowedIds.exists(id);
      case TInst(_, params) | TEnum(_, params) | TType(_, params) |
        TAbstract(_, params):
        var found = false;
        for (param in params)
          if (hasForeignTypeParameter(param, allowedIds, depth + 1)) {
            found = true;
            break;
          }
        found;
      case TFun(args, ret):
        var found = hasForeignTypeParameter(ret, allowedIds, depth + 1);
        if (!found) {
          for (arg in args)
            if (hasForeignTypeParameter(arg.t, allowedIds, depth + 1)) {
              found = true;
              break;
            }
        }
        found;
      case TAnonymous(anonRef):
        var found = false;
        for (field in anonRef.get().fields)
          if (hasForeignTypeParameter(field.type, allowedIds, depth + 1)) {
            found = true;
            break;
          }
        found;
      case TDynamic(elem) if (elem != null):
        hasForeignTypeParameter(elem, allowedIds, depth + 1);
      case TMono(ref) if (ref.get() != null):
        hasForeignTypeParameter(ref.get(), allowedIds, depth + 1);
      case TLazy(resolveFn):
        hasForeignTypeParameter(resolveFn(), allowedIds, depth + 1);
      default:
        false;
    };
  }

  static function collectTypeParameterBindings(pattern: Type, concrete: Type,
      bindings: Map<String, Type>, depth: Int): Bool {
    if (depth > MAX_TYPE_DEPTH)
      return false;
    switch pattern {
      case TLazy(resolveFn):
        return collectTypeParameterBindings(resolveFn(), concrete, bindings,
          depth + 1);
      case TMono(ref) if (ref.get() != null):
        return collectTypeParameterBindings(ref.get(), concrete, bindings,
          depth + 1);
      default:
    }
    switch concrete {
      case TLazy(resolveFn):
        return collectTypeParameterBindings(pattern, resolveFn(), bindings,
          depth + 1);
      case TMono(ref) if (ref.get() != null):
        return collectTypeParameterBindings(pattern, ref.get(), bindings,
          depth + 1);
      default:
    }
    switch pattern {
      case TInst(ref, []) if (ref.get().kind.match(KTypeParameter(_))):
        final id = typeParameterIdentity(pattern);
        if (id == null)
          return false;
        if (bindings.exists(id)) {
          final prev = bindings.get(id);
          return compareExactTypes(prev, concrete)
            || (isTypeScriptTypeAssignable(prev, concrete, false, 0)
              && isTypeScriptTypeAssignable(concrete, prev, false, 0));
        }
        bindings.set(id, concrete);
        return true;
      default:
    }
    final patternNull = nullableInner(pattern);
    final concreteNull = nullableInner(concrete);
    if (patternNull != null || concreteNull != null) {
      return
        collectTypeParameterBindings(patternNull != null ? patternNull : pattern,
        concreteNull != null ? concreteNull : concrete, bindings, depth
        + 1);
    }
    return switch [pattern, concrete] {
      case [TInst(pRef, pParams), TInst(cRef, cParams)]
        if (sameClassIdentity(pRef, cRef) && pParams.length == cParams.length):
        matchBindingArrays(pParams, cParams, bindings, depth + 1);
      case [TEnum(pRef, pParams), TEnum(cRef, cParams)]
        if (sameBaseIdentity(pRef.get(), cRef.get())
          && pParams.length == cParams.length):
        matchBindingArrays(pParams, cParams, bindings, depth + 1);
      case [TType(pRef, pParams), TType(cRef, cParams)]
        if (sameBaseIdentity(pRef.get(), cRef.get())
          && pParams.length == cParams.length):
        matchBindingArrays(pParams, cParams, bindings, depth + 1);
      case [TAbstract(pRef, pParams), TAbstract(cRef, cParams)]
        if (sameBaseIdentity(pRef.get(), cRef.get())
          && pParams.length == cParams.length):
        matchBindingArrays(pParams, cParams, bindings, depth + 1);
      case [TAnonymous(pRef), TAnonymous(cRef)]:
        final concreteByName = new Map<String, Type>();
        for (field in cRef.get().fields)
          concreteByName.set(field.name, field.type);
        var ok = true;
        for (field in pRef.get().fields) {
          final concreteField = concreteByName.get(field.name);
          if (concreteField != null
            && !collectTypeParameterBindings(field.type, concreteField,
              bindings, depth + 1)) {
            ok = false;
            break;
          }
        }
        ok;
      case [TFun(pArgs, pRet), TFun(cArgs, cRet)]
        if (pArgs.length == cArgs.length):
        var ok = collectTypeParameterBindings(pRet, cRet, bindings, depth + 1);
        if (ok) {
          for (i in 0...pArgs.length) {
            if (!collectTypeParameterBindings(pArgs[i].t, cArgs[i].t,
              bindings, depth + 1)) {
              ok = false;
              break;
            }
          }
        }
        ok;
      case [TDynamic(pElem), TDynamic(cElem)]
        if (pElem != null && cElem != null):
        collectTypeParameterBindings(pElem, cElem, bindings, depth + 1);
      case [TType(pRef, pParams), _]:
        final def = pRef.get();
        collectTypeParameterBindings(TypeTools.applyTypeParameters(def.type,
          def.params, pParams),
          concrete, bindings, depth
          + 1);
      case [_, TType(cRef, cParams)]:
        final def = cRef.get();
        collectTypeParameterBindings(pattern,
          TypeTools.applyTypeParameters(def.type, def.params, cParams),
          bindings, depth + 1);
      default:
        true;
    };
  }

  static function matchBindingArrays(patterns: Array<Type>,
      concretes: Array<Type>, bindings: Map<String, Type>, depth: Int): Bool {
    for (i in 0...patterns.length)
      if (!collectTypeParameterBindings(patterns[i], concretes[i], bindings,
        depth))
        return false;
    return true;
  }

  static function substituteTypeParametersByIdentity(type: Type,
      bindings: Map<String, Type>, depth: Int): Type {
    if (depth > MAX_TYPE_DEPTH)
      return type;
    return switch type {
      case TInst(ref, []) if (ref.get()
        .kind.match(KTypeParameter(_))): final id = typeParameterIdentity(type); id != null && bindings.exists(id) ? bindings.get(id) : type;
      case TLazy(resolveFn):
        substituteTypeParametersByIdentity(resolveFn(), bindings, depth + 1);
      case TMono(ref) if (ref.get() != null):
        substituteTypeParametersByIdentity(ref.get(), bindings, depth + 1);
      default:
        TypeTools.map(type,
          inner -> substituteTypeParametersByIdentity(inner, bindings,
            depth + 1));
    };
  }

  static function unwrapRestElementType(type: Null<Type>): Null<Type> {
    if (type == null)
      return null;
    final elem = restElementType(type);
    return elem != null ? elem : type;
  }

  static function restElementType(type: Type): Null<Type> {
    switch type {
      case TAbstract(abRef, [elem]):
        final path = abRef.toString();
        if (path == "haxe.Rest" || path == "haxe.extern.Rest")
          return elem;
        if (!StringTools.endsWith(path, ".Rest"))
          return null;
      case TInst(_, _) | TEnum(_, _) | TFun(_, _) | TAnonymous(_) | TDynamic(_):
        return null;
      default:
    }
    final shell = resolveProjectionShell(type);
    if (shell == null)
      return null;
    return switch shell {
      case TAbstract(abRef, [elem])
        if ((abRef.get().pack.join(".") == "haxe.extern"
          || abRef.get().pack.join(".") == "haxe")
          && abRef.get().name == "Rest"):
        elem;
      default:
        null;
    };
  }

  static function anonymousFieldSourceType(objectType: Type,
      sourceExpected: Null<Type>, fieldName: String, ?inheritedOwner: DefType,
      ?inheritedPath: String): Null<Type> {
    if (sourceExpected != null) {
      final direct = emittedAnonymousFieldType(sourceExpected, fieldName);
      if (direct != null)
        return direct;
    }
    final ownerSource = sourceExpected != null ? sourceExpected : objectType;
    final directOwner = extractTypedefOwner(ownerSource);
    final owner = directOwner != null ? directOwner : inheritedOwner;
    final fieldPath = joinAnonPath(directOwner != null ? '' : inheritedPath,
      fieldName);
    final resolved = resolve(ownerSource);
    return switch resolved {
      case TAnonymous(anonRef):
        for (field in anonRef.get().fields)
          if (field.name == fieldName) {
            final captured = SignatureCache.getAnonFieldSourceType(field.pos,
              owner, fieldPath);
            return normalizeCapturedFieldSourceType(captured, field);
          }
        null;
      default:
        null;
    };
  }

  static function containsCapturedClosedEnumAbstract(type: Type,
      depth = 0): Bool {
    if (depth > MAX_TYPE_DEPTH)
      return false;
    return switch type {
      case TAbstract(abRef, params):
        final ab = abRef.get();
        if (SignatureCache.getEnumAbstractTsType(ab) != null) true else {
          var found = false;
          for (param in params)
            if (containsCapturedClosedEnumAbstract(param, depth + 1)) {
              found = true;
              break;
            }
          found;
        }
      case TInst(_, params) | TEnum(_, params) | TType(_, params):
        var found = false;
        for (param in params)
          if (containsCapturedClosedEnumAbstract(param, depth + 1)) {
            found = true;
            break;
          }
        found;
      case TFun(args, ret):
        var found = containsCapturedClosedEnumAbstract(ret, depth + 1);
        if (!found) {
          for (arg in args)
            if (containsCapturedClosedEnumAbstract(arg.t, depth + 1)) {
              found = true;
              break;
            }
        }
        found;
      case TDynamic(elem) if (elem != null):
        containsCapturedClosedEnumAbstract(elem, depth + 1);
      case TAnonymous(anonRef):
        var found = false;
        for (field in anonRef.get().fields)
          if (containsCapturedClosedEnumAbstract(field.type, depth + 1)) {
            found = true;
            break;
          }
        found;
      case TMono(ref) if (ref.get() != null):
        containsCapturedClosedEnumAbstract(ref.get(), depth + 1);
      case TLazy(resolveFn):
        containsCapturedClosedEnumAbstract(resolveFn(), depth + 1);
      default:
        false;
    };
  }

  /**
   * Returns true when `receiver` is an unchecked downcast (`TCast(inner, null)`)
   * whose underlying TypeScript receiver type is already a supertype or
   * implemented interface of the accessed class and exposes the same member
   * with a TypeScript-assignable type.
   *
   * This avoids emitting `Register.unsafeCast<StringMap<V>>(map).get(k)` for
   * compiler-inserted `@:multiType` abstract dispatches such as `Map<K, V>`
   * (emitted as `IMap<K, V>`) while still keeping casts that access subclass-
   * only or narrowed-return members.
   */
  function isRedundantFieldReceiverCast(fieldExpr: TypedExpr,
      receiver: TypedExpr, field: FieldAccess): Bool {
    final isUncheckedCastReceiver = switch unwrapSyntax(receiver).expr {
      case TCast(_, null): true;
      default: false;
    };
    if (!isUncheckedCastReceiver)
      return false;

    final targetField = switch field {
      case FInstance(_, _, fieldRef):
        fieldRef.get();
      case FClosure(owner, fieldRef) if (owner != null):
        fieldRef.get();
      case FAnon(fieldRef):
        if (isRedundantNativeStringMethodReceiverCast(fieldExpr, receiver,
          fieldRef.get()))
          return true;
        null;
      default:
        null;
    };
    if (targetField == null)
      return false;
    if (targetField.meta.has(":ts.type") || targetField.meta.has(":genes.type"))
      return false;

    final receiverClass = resolveClassOrInterface(receiver.t);
    if (receiverClass == null)
      return false;

    final source = erasedCastSource(receiver);
    final sourceNullish = NullishContract.forType(source.t);
    if (sourceNullish.explicitUndefined || sourceNullish.unknownBoundary)
      return false;
    if (sourceNullish.haxeAllowsNull && !isKnownNonNull(receiver))
      return false;
    final nonNullSourceType = sourceNullish.haxeAllowsNull ? stripAllHaxeNull(source.t) : source.t;
    final sourceClass = resolveClassOrInterface(nonNullSourceType);
    if (sourceClass == null)
      return false;

    final isSupertype = sameClassIdentity(receiverClass.ref, sourceClass.ref)
      || projectClassParameters(receiverClass.ref, receiverClass.params,
        sourceClass.ref, new ObjectMap(), 0) != null;
    if (!isSupertype)
      return false;

    final sourceFields = new Map<String, {meta: MetaAccess, type: Type}>();
    collectClassInstanceFields(sourceClass.ref, sourceClass.params,
      sourceFields, new ObjectMap(), 0);
    final key = TypeUtil.classFieldName(targetField);
    final sourceEntry = sourceFields.get(key);
    if (sourceEntry == null)
      return false;
    if (sourceEntry.meta.has(":ts.type") || sourceEntry.meta.has(":genes.type"))
      return false;

    return switch [resolve(fieldExpr.t), resolve(sourceEntry.type)] {
      case [TFun(expectedArgs, expectedRet), TFun(sourceArgs, sourceRet)]:
        isRedundantCallableMember(expectedArgs, expectedRet, sourceArgs,
          sourceRet);
      default:
        isTypeScriptTypeAssignable(fieldExpr.t, sourceEntry.type, false, 0);
    };
  }

  /**
   * Returns true for Haxe's inlined native JavaScript `String` method casts on
   * a non-null `String` receiver:
   * - `-D js-es=6` `StringTools.startsWith` / `StringTools.endsWith` ->
   *   `(cast s).startsWith(prefix)` / `(cast s).endsWith(suffix)` matching TS's
   *   `(searchString: string, position?: number) => boolean`;
   * - `StringTools.fastCodeAt` / `StringTools.unsafeCodeAt` ->
   *   `(cast s).charCodeAt(index)` matching TS's `(index: number) => number`.
   *
   * Why: Haxe's `String.charCodeAt` returns `Null<Int>` (and lowers through
   * `HxOverrides.cca`), so `StringTools.fastCodeAt` / `unsafeCodeAt` cast `s`
   * to a structural `{ charCodeAt: Int -> Int }` view. TypeScript's built-in
   * `string.charCodeAt(index: number): number` already satisfies that exact
   * signature when the receiver is a non-null `String`, so no
   * `Register.unsafeCast` wrapper is needed.
   */
  function isRedundantNativeStringMethodReceiverCast(fieldExpr: TypedExpr,
      receiver: TypedExpr, targetField: ClassField): Bool {
    if (targetField.meta.has(":ts.type") || targetField.meta.has(":genes.type"))
      return false;
    final methodName = TypeUtil.classFieldName(targetField);
    final isPrefixSuffix = methodName == "startsWith"
      || methodName == "endsWith";
    final isCharCodeAt = methodName == "charCodeAt";
    if (!isPrefixSuffix && !isCharCodeAt)
      return false;
    final source = erasedCastSource(receiver);
    final sourceNullish = NullishContract.forType(source.t);
    if (sourceNullish.explicitUndefined || sourceNullish.unknownBoundary)
      return false;
    if (sourceNullish.haxeAllowsNull && !isKnownNonNull(receiver))
      return false;
    final nonNullSourceType = sourceNullish.haxeAllowsNull ? stripAllHaxeNull(source.t) : source.t;
    final sourceShell = resolveProjectionShell(nonNullSourceType);
    if (sourceShell == null || hasTypeOverrideShell(sourceShell))
      return false;
    final sourceResolved = resolve(sourceShell);
    final isStringReceiver = sourceResolved != null && switch sourceResolved {
      case TInst(_.get() => {pack: [], name: "String"}, _): true;
      default: false;
    };
    if (!isStringReceiver)
      return false;
    return switch resolve(fieldExpr.t) {
      case TFun(args, ret) if (args.length == 1 && !args[0].opt):
        final argNullish = NullishContract.forType(args[0].t);
        final retNullish = NullishContract.forType(ret);
        if (argNullish.haxeAllowsNull || argNullish.explicitUndefined
          || argNullish.unknownBoundary || retNullish.haxeAllowsNull
          || retNullish.explicitUndefined || retNullish.unknownBoundary)
          false else {
          final argShell = resolveProjectionShell(args[0].t);
          final retShell = resolveProjectionShell(ret);
          if (argShell == null
            || retShell == null
            || hasTypeOverrideShell(argShell)
            || hasTypeOverrideShell(retShell))
            false
          else {
            final argResolved = resolve(argShell);
            final retResolved = resolve(retShell);
            if (argResolved == null || retResolved == null)
              false
            else if (isPrefixSuffix) {
              final argIsString = switch argResolved {
                case TInst(_.get() => {pack: [], name: "String"}, _): true;
                default: false;
              };
              final retIsBool = switch retResolved {
                case TAbstract(_.get() => {pack: [], name: "Bool"}, _): true;
                default: false;
              };
              argIsString
              && retIsBool;
            } else {
              isHaxeNumberType(argResolved) && isHaxeNumberType(retResolved);
            }
          }
        }
      default:
        false;
    };
  }

  /**
   * Returns true when a call written against `expectedArgs -> expectedRet`
   * (on a subclass/implementor) also typechecks with the exact same arity and
   * argument/return compatibility on the supertype/interface signature
   * `sourceArgs -> sourceRet`.
   */
  static function isRedundantCallableMember(expectedArgs: Array<{
    name: String,
    opt: Bool,
    t: Type
  }>, expectedRet: Type, sourceArgs: Array<{
    name: String,
    opt: Bool,
    t: Type
  }>, sourceRet: Type): Bool {
    if (sourceArgs.length < expectedArgs.length)
      return false;
    if (!isVoidType(expectedRet)
      && !isTypeScriptTypeAssignable(expectedRet, sourceRet, false, 0))
      return false;
    final expectedNoOptUntil = TypeUtil.lastRequiredParameterIndex(expectedArgs);
    final sourceNoOptUntil = TypeUtil.lastRequiredParameterIndex(sourceArgs);
    for (index in 0...expectedArgs.length) {
      final expectedOpt = expectedArgs[index].opt && index > expectedNoOptUntil;
      final sourceOpt = sourceArgs[index].opt && index > sourceNoOptUntil;
      if (expectedOpt && !sourceOpt)
        return false;
      final expectedParamType = NullishContract.forParameter(expectedArgs[index].t,
        expectedOpt)
        .emittedType;
      final sourceParamType = NullishContract.forParameter(sourceArgs[index].t,
        sourceOpt)
        .emittedType;
      if (!isTypeScriptTypeAssignable(sourceParamType, expectedParamType,
        false, 0))
        return false;
    }
    for (index in expectedArgs.length...sourceArgs.length) {
      if (!(sourceArgs[index].opt && index > sourceNoOptUntil))
        return false;
    }
    return true;
  }

  static function unwrapSyntax(expression: TypedExpr): TypedExpr {
    return switch expression.expr {
      case TParenthesis(inner) | TMeta(_, inner):
        unwrapSyntax(inner);
      default:
        expression;
    };
  }

  static function stripAllHaxeNull(type: Type, depth = 0): Type {
    if (depth > MAX_TYPE_DEPTH)
      return type;
    if (!NullishContract.forType(type).haxeAllowsNull)
      return type;
    final stripped = NullishContract.stripHaxeNull(type);
    return stripped == type ? type : stripAllHaxeNull(stripped, depth + 1);
  }

  static function resolveClassOrInterface(type: Type,
      depth = 0): Null<{ref: Ref<ClassType>, params: Array<Type>}> {
    if (depth > MAX_TYPE_DEPTH)
      return null;
    final shell = resolveProjectionShell(type, depth);
    if (shell == null)
      return null;
    return switch shell {
      case TInst(ref, params):
        {ref: ref, params: params};
      case TAbstract(abRef, params)
        if (isTransparentPlainAbstract(abRef.get())):
        resolveClassOrInterface(TypeTools.applyTypeParameters(abRef.get()
          .type, abRef.get().params, params),
          depth
          + 1);
      case TType(defRef, params) if (!hasBaseTypeOverride(defRef.get())):
        resolveClassOrInterface(TypeTools.applyTypeParameters(defRef.get()
          .type, defRef.get().params, params),
          depth
          + 1);
      default:
        null;
    };
  }

  /**
   * Returns true when strict TypeScript directly accepts `source` at a
   * destination typed as `expected` without an unchecked identity cast.
   */
  public static function isTypeScriptAssignable(expected: Type,
      source: TypedExpr, ?expectedOwner: DefType, ?expectedPath: String): Bool {
    if (expectedOwner == null
      && (expectedPath == null || expectedPath.length == 0)
      && isExactSameType(expected, source.t, 0))
      return true;
    if (isAnyTarget(expected) || isAnyTarget(source.t))
      return true;
    if (isUnknownType(expected))
      return true;
    if (isUnknownType(source.t))
      return false;
    if (isCompilerAbstractRepresentationCast(expected, source, source.t))
      return true;
    switch source.expr {
      case TArrayDecl([]) if (arrayElement(expected) != null):
        return true;
      case TObjectDecl([]) if (unwrapDynamicIndexType(expected) != null):
        return true;
      default:
    }
    return checkTypeScriptTypeAssignable(expected, source.t,
      source.expr.match(TObjectDecl(_)), 0, objectDeclFields(source),
      expectedOwner, expectedPath, null, null, new TsAssignabilityState(),
      true);
  }

  /**
   * Recognizes compiler-inserted `TCast(expr, null)` nodes created by Haxe's
   * own abstract lowering:
   * - projecting an abstract `this` to its declared underlying representation
   *   inside inlined abstract methods (`Undefinable.orNull`, `UnknownRecord`,
   *   `UnknownArray`, bridge abstracts);
   * - inlining a closed `@:enum abstract` constant (`TConst`) whose literal
   *   value belongs to the abstract's emitted literal union.
   */
  static function isCompilerAbstractRepresentationCast(expected: Type,
      source: TypedExpr, actualType: Type): Bool {
    if (isUnknownType(actualType))
      return false;
    final canBeAbstract = switch actualType {
      case TInst(_, _) | TEnum(_, _) | TFun(_, _) | TAnonymous(_) | TDynamic(_):
        false;
      case TAbstract(abRef, []): final path = abRef.toString(); path != "Int" && path != "Float" && path != "Bool" && path != "Void";
      default:
        true;
    };
    if (canBeAbstract) {
      var currentActual = NullishContract.allowsNull(expected) ? stripAllHaxeNull(actualType) : actualType;
      var repDepth = 0;
      while (repDepth < 8) {
        final actualShell = resolveProjectionShell(currentActual);
        if (actualShell == null)
          break;
        switch actualShell {
          case TAbstract(abRef, params):
            final ab = abRef.get();
            if (ab.meta.has(":coreType"))
              break;
            final underlying = TypeTools.applyTypeParameters(ab.type,
              ab.params, params);
            if (isAnyTarget(underlying) || isUnknownType(underlying))
              break;
            if (isTypeScriptTypeAssignable(expected, underlying, false, 0))
              return true;
            currentActual = underlying;
            repDepth++;
          default:
            break;
        }
      }
    }
    switch source.expr {
      case TConst(c = (TString(_) | TInt(_) | TFloat(_) | TBool(_))):
        final expectedCouldBeEnumAbstract = switch expected {
          case TInst(_, _) | TEnum(_, _) | TFun(_, _) | TAnonymous(_) |
            TDynamic(_):
            false;
          case TAbstract(abRef, []): final path = abRef.toString(); path != "Int" && path != "Float" && path != "Bool" && path != "Void";
          default:
            true;
        };
        if (expectedCouldBeEnumAbstract) {
          var unwrappedExpected = stripAllHaxeNull(expected);
          final undefInner = unwrapUndefinable(unwrappedExpected);
          if (undefInner != null)
            unwrappedExpected = stripAllHaxeNull(undefInner);
          final expectedShell = resolveProjectionShell(unwrappedExpected);
          if (expectedShell != null) {
            switch expectedShell {
              case TAbstract(abRef, params) if (isClosedEnumAbstractRef(abRef)):
                final ab = abRef.get();
                final underlying = TypeTools.applyTypeParameters(ab.type,
                  ab.params, params);
                if (isTypeScriptTypeAssignable(underlying, actualType, false, 0)
                  && closedEnumAbstractContainsConstant(ab, c)) return true;
              default:
            }
          }
        }
      default:
    }
    return false;
  }

  static function closedEnumAbstractContainsConstant(ab: AbstractType,
      c: TConstant): Bool {
    final overrideType = TypeUtil.stringMetadata(ab.meta,
      ":ts.type") ?? TypeUtil.stringMetadata(ab.meta, ":genes.type");
    if (overrideType != null)
      return literalUnionTextContainsConstant(overrideType, c);
    final rendered = switch c {
      case TString(s): haxe.Json.stringify(s);
      case TInt(i): Std.string(i);
      case TFloat(f): f;
      case TBool(b): b ? "true" : "false";
      default: return false;
    };
    final liveValues = genes.dts.TypeEmitter.enumAbstractLiteralUnion(ab);
    if (liveValues != null)
      return liveValues.indexOf(rendered) >= 0;
    final cached = SignatureCache.getEnumAbstractTsType(ab);
    if (cached == null)
      return false;
    return literalUnionTextContainsConstant(cached, c);
  }

  /**
   * Reports whether a rendered TypeScript literal union (either emitted by
   * `TypeEmitter` with double quotes or authored in `@:ts.type` with single
   * quotes) contains the exact constant `c`.
   */
  static function literalUnionTextContainsConstant(unionText: String,
      c: TConstant): Bool {
    var start = 0;
    var quote = 0;
    var index = 0;
    while (index <= unionText.length) {
      final atEnd = index == unionText.length;
      final code = atEnd ? 0 : StringTools.fastCodeAt(unionText, index);
      if (!atEnd && quote != 0) {
        if (code == '\\'.code && index + 1 < unionText.length) {
          index += 2;
          continue;
        }
        if (code == quote)
          quote = 0;
        index++;
        continue;
      }
      if (!atEnd && (code == '\''.code || code == '"'.code)) {
        quote = code;
        index++;
        continue;
      }
      if (atEnd || code == '|'.code) {
        final arm = StringTools.trim(unionText.substr(start, index - start));
        if (tsLiteralArmMatchesConstant(arm, c))
          return true;
        start = index + 1;
      }
      index++;
    }
    return false;
  }

  static function tsLiteralArmMatchesConstant(arm: String, c: TConstant): Bool {
    return switch c {
      case TString(s): tsStringLiteralEquals(arm, s);
      case TInt(i): arm == Std.string(i);
      case TFloat(f): arm == f;
      case TBool(b): arm == (b ? "true" : "false");
      default: false;
    };
  }

  static function tsStringLiteralEquals(arm: String, expected: String): Bool {
    if (arm.length < 2)
      return false;
    final quote = StringTools.fastCodeAt(arm, 0);
    if ((quote != '\''.code && quote != '"'.code)
      || StringTools.fastCodeAt(arm, arm.length - 1) != quote)
      return false;
    if (quote == '"'.code && arm == haxe.Json.stringify(expected))
      return true;
    final buf = new StringBuf();
    var index = 1;
    final end = arm.length - 1;
    while (index < end) {
      final code = StringTools.fastCodeAt(arm, index);
      if (code == quote)
        return false;
      if (code == '\\'.code) {
        if (index + 1 >= end)
          return false;
        final escaped = StringTools.fastCodeAt(arm, index + 1);
        switch escaped {
          case '\\'.code:
            buf.addChar('\\'.code);
          case '\''.code:
            buf.addChar('\''.code);
          case '"'.code:
            buf.addChar('"'.code);
          case 'n'.code:
            buf.addChar('\n'.code);
          case 'r'.code:
            buf.addChar('\r'.code);
          case 't'.code:
            buf.addChar('\t'.code);
          case 'b'.code:
            buf.addChar(8);
          case 'f'.code:
            buf.addChar(12);
          case '0'.code:
            buf.addChar(0);
          default:
            return false;
        }
        index += 2;
      } else {
        buf.addChar(code);
        index++;
      }
    }
    return buf.toString() == expected;
  }

  /**
   * Returns true when `receiver` is an unchecked abstract-lowering cast
   * (`TCast(inner, null)`) to `Dynamic<T>` inside a read-only string-keyed
   * index lookup (such as Haxe's inlined `DynamicAccess<T>.get(key)` ->
   * `this[key]`) on a non-null `@:ts.type` alias of `DynamicAccess<T>` whose
   * TypeScript override is itself a string-indexed record (`Record<string, ...>`,
   * `Readonly<Record<string, ...>>`, or `Partial<Record<string, ...>>`).
   */
  static function isRedundantDynamicIndexReceiverCast(receiver: TypedExpr,
      index: TypedExpr): Bool {
    final inner = switch unwrapSyntax(receiver).expr {
      case TCast(innerExpr, null): innerExpr;
      default: return false;
    };
    final expectedElem = unwrapDynamicIndexType(receiver.t);
    if (expectedElem == null)
      return false;
    final indexShell = resolveProjectionShell(index.t);
    final isStringIndex = indexShell != null && switch indexShell {
      case TInst(_.get() => {pack: [], name: "String"}, _): true;
      default: false;
    };
    if (!isStringIndex)
      return false;
    final source = erasedCastSource(inner);
    if (NullishContract.forType(source.t).haxeAllowsNull)
      return false;
    final actualElem = unwrapDynamicIndexType(source.t, 0, true);
    if (actualElem == null
      || !isTypeScriptTypeAssignable(expectedElem, actualElem, false, 0)
      || !isTypeScriptTypeAssignable(actualElem, expectedElem, false, 0))
      return false;
    final overrideType = baseTypeOverrideOf(source.t);
    return overrideType != null && isStringIndexedRecordOverride(overrideType);
  }

  static function baseTypeOverrideOf(type: Type, depth = 0): Null<String> {
    if (depth > MAX_TYPE_DEPTH)
      return null;
    return switch type {
      case TMono(reference) if (reference.get() != null):
        baseTypeOverrideOf(reference.get(), depth + 1);
      case TLazy(resolveFn):
        baseTypeOverrideOf(resolveFn(), depth + 1);
      case TType(defRef, params):
        final def = defRef.get();
        final direct = TypeUtil.stringMetadata(def.meta,
          ":ts.type") ?? TypeUtil.stringMetadata(def.meta, ":genes.type");
        if (direct != null) direct else
          baseTypeOverrideOf(TypeTools.applyTypeParameters(def.type,
            def.params, params),
          depth
          + 1);
      case TAbstract(abRef, _):
        final ab = abRef.get();
        TypeUtil.stringMetadata(ab.meta,
          ":ts.type") ?? TypeUtil.stringMetadata(ab.meta, ":genes.type");
      default:
        null;
    };
  }

  static function unwrapGenericOverride(text: String,
      name: String): Null<String> {
    final prefix = name + "<";
    if (!StringTools.startsWith(text, prefix)
      || !StringTools.endsWith(text, ">"))
      return null;
    var depth = 0;
    for (i in (prefix.length - 1)...text.length) {
      final code = StringTools.fastCodeAt(text, i);
      if (code == '<'.code) {
        depth++;
      } else if (code == '>'.code) {
        depth--;
        if (depth < 0)
          return null;
        if (depth == 0)
          return i == text.length
            - 1 ? StringTools.trim(text.substr(prefix.length,
              text.length - prefix.length - 1)) : null;
      }
    }
    return null;
  }

  static function isStringIndexedRecordOverride(overrideType: String): Bool {
    var current = StringTools.trim(overrideType);
    var depth = 0;
    while (depth < 4) {
      final unwrappedReadonly = unwrapGenericOverride(current, "Readonly");
      if (unwrappedReadonly != null) {
        current = unwrappedReadonly;
        depth++;
        continue;
      }
      final unwrappedPartial = unwrapGenericOverride(current, "Partial");
      if (unwrappedPartial != null) {
        current = unwrappedPartial;
        depth++;
        continue;
      }
      break;
    }
    final args = unwrapGenericOverride(current, "Record");
    if (args == null)
      return false;
    var angle = 0;
    var paren = 0;
    var brace = 0;
    var bracket = 0;
    for (i in 0...args.length) {
      switch StringTools.fastCodeAt(args, i) {
        case '<'.code:
          angle++;
        case '>'.code:
          if (angle == 0)
            return false;
          angle--;
        case '('.code:
          paren++;
        case ')'.code:
          if (paren == 0)
            return false;
          paren--;
        case '{'.code:
          brace++;
        case '}'.code:
          if (brace == 0)
            return false;
          brace--;
        case '['.code:
          bracket++;
        case ']'.code:
          if (bracket == 0)
            return false;
          bracket--;
        case ','.code
          if (angle == 0 && paren == 0 && brace == 0 && bracket == 0):
          return StringTools.trim(args.substr(0, i)) == "string";
        default:
      }
    }
    return false;
  }

  static function objectDeclFields(expression: TypedExpr): Null<Map<String,
    TypedExpr>> {
    return switch expression.expr {
      case TObjectDecl(fields):
        final map = new Map<String, TypedExpr>();
        for (field in fields)
          map.set(field.name, field.expr);
        map;
      default:
        null;
    };
  }

  static inline final MAX_ASSIGNABILITY_STEPS = 4096;
  static inline final MAX_UNION_ARMS = 256;

  static function isTypeScriptTypeAssignable(expected: Type, actual: Type,
      allowOmittedOptional: Bool, depth: Int,
      ?literalFields: Map<String, TypedExpr>, ?expectedOwner: DefType,
      ?expectedPath: String, ?actualOwner: DefType, ?actualPath: String,
      ?state: TsAssignabilityState): Bool {
    final activeState = state != null ? state : new TsAssignabilityState();
    return checkTypeScriptTypeAssignable(expected, actual,
      allowOmittedOptional, depth, literalFields, expectedOwner, expectedPath,
      actualOwner, actualPath, activeState);
  }

  static function checkTypeScriptTypeAssignable(expected: Type, actual: Type,
      allowOmittedOptional: Bool, depth: Int,
      literalFields: Null<Map<String, TypedExpr>>,
      expectedOwner: Null<DefType>, expectedPath: Null<String>,
      actualOwner: Null<DefType>, actualPath: Null<String>,
      state: TsAssignabilityState, skipAnyUnknown = false): Bool {
    if (depth > MAX_TYPE_DEPTH) {
      state.tainted = true;
      return false;
    }
    if (++state.steps > MAX_ASSIGNABILITY_STEPS) {
      state.tainted = true;
      return false;
    }
    if (literalFields == null
      && expectedOwner == actualOwner
      && (expectedPath ?? '') == (actualPath ?? '')
        && isExactSameType(expected, actual, 0))
      return true;

    final canMemoize = literalFields == null
      && !allowOmittedOptional
      && expectedOwner == null
      && actualOwner == null
      && (expectedPath == null || expectedPath.length == 0)
      && (actualPath == null || actualPath.length == 0);
    final pairKey = (canMemoize && (depth > 0 || state.steps > 2)) ? state.pairKey(expected,
      actual) : null;
    if (pairKey != null) {
      final cached = state.memo.get(pairKey);
      if (cached != null)
        return cached;
      if (state.active.exists(pairKey)) {
        state.tainted = true;
        return false;
      }
      state.active.set(pairKey, true);
    }

    final savedTainted = state.tainted;
    state.tainted = false;
    final result = computeTypeScriptTypeAssignable(expected, actual,
      allowOmittedOptional, depth, literalFields, expectedOwner, expectedPath,
      actualOwner, actualPath, state, skipAnyUnknown);
    final subtreeTainted = state.tainted;
    state.tainted = savedTainted || subtreeTainted;
    if (pairKey != null) {
      state.active.remove(pairKey);
      if (!subtreeTainted)
        state.memo.set(pairKey, result);
    }
    return result;
  }

  static function computeTypeScriptTypeAssignable(expected: Type,
      actual: Type, allowOmittedOptional: Bool, depth: Int,
      literalFields: Null<Map<String, TypedExpr>>,
      expectedOwner: Null<DefType>, expectedPath: Null<String>,
      actualOwner: Null<DefType>, actualPath: Null<String>,
      state: TsAssignabilityState, skipAnyUnknown = false): Bool {
    if (!skipAnyUnknown) {
      if (isAnyTarget(expected) || isAnyTarget(actual))
        return true;
      if (isUnknownType(expected))
        return true;
      if (isUnknownType(actual))
        return false;
    }

    final expectedDynamicElem = unwrapDynamicIndexType(expected);
    final actualDynamicElem = unwrapDynamicIndexType(actual);
    if (expectedDynamicElem != null || actualDynamicElem != null) {
      if (expectedDynamicElem != null && isAnyTarget(expectedDynamicElem)
        && unwrapDynamicIndexType(actual, 0, true) != null)
        return true;
      return expectedDynamicElem != null
        && actualDynamicElem != null
        && checkTypeScriptTypeAssignable(expectedDynamicElem,
          actualDynamicElem, false, depth + 1, null, null, null, null, null,
          state)
        && checkTypeScriptTypeAssignable(actualDynamicElem,
          expectedDynamicElem, false, depth + 1, null, null, null, null, null,
          state);
    }

    final expectedNullish = NullishContract.classifyType(expected);
    final actualNullish = NullishContract.classifyType(actual);
    if (expectedNullish.unknownBoundary)
      return true;
    if (actualNullish.unknownBoundary)
      return false;

    final expectedShell = resolveProjectionShell(expected);
    final actualShell = resolveProjectionShell(actual);
    final expectedUnion = expectedShell == null ? null : unionMembersOf(expectedShell);
    final actualUnion = actualShell == null ? null : unionMembersOf(actualShell);

    // Split source unions before target unions so `A | B <: C | D` checks
    // every arm of `A | B` against the full target `C | D` (and handles
    // `EitherType<Null<A>, B> <: Null<EitherType<A, B>>`).
    if (actualUnion != null) {
      if (expectedUnion != null
        && sameUnionShellIdentity(expectedShell, actualShell)
        && assignableParameters(expectedUnion, actualUnion, depth, state))
        return true;
      final actualArms = new Array<Type>();
      if (!flattenUnionArms(actualShell, actualArms, new Map(), 0)) {
        state.tainted = true;
        return false;
      }
      if (expectedUnion != null) {
        final expectedArms = new Array<Type>();
        if (!flattenUnionArms(expectedShell, expectedArms, new Map(), 0)) {
          state.tainted = true;
          return false;
        }
        for (actualArm in actualArms) {
          var matched = false;
          for (expectedArm in expectedArms) {
            if (checkTypeScriptTypeAssignable(expectedArm, actualArm, false,
              depth + 1, null, null, null, null, null, state)) {
              matched = true;
              break;
            }
          }
          if (!matched)
            return false;
        }
        return true;
      }
      for (actualArm in actualArms)
        if (!checkTypeScriptTypeAssignable(expected, actualArm, false,
          depth + 1, null, expectedOwner, expectedPath, null, null, state))
          return false;
      return true;
    }

    if (expectedNullish.haxeAllowsNull) {
      final expectedNonNull = stripAllHaxeNull(expected);
      final actualNonNull = actualNullish.haxeAllowsNull ? stripAllHaxeNull(actual) : actual;
      return checkTypeScriptTypeAssignable(expectedNonNull, actualNonNull,
        allowOmittedOptional, depth + 1, literalFields, expectedOwner,
        expectedPath, actualOwner, actualPath, state);
    }

    if (expectedNullish.explicitUndefined) {
      if (actualNullish.haxeAllowsNull)
        return false;
      final expectedInner = unwrapUndefinable(expected);
      final actualInner = actualNullish.explicitUndefined ? unwrapUndefinable(actual) : actual;
      return expectedInner != null
        && actualInner != null
        && checkTypeScriptTypeAssignable(expectedInner, actualInner,
          allowOmittedOptional, depth + 1, literalFields, expectedOwner,
          expectedPath, actualOwner, actualPath, state);
    }

    if (expectedUnion != null) {
      final expectedArms = new Array<Type>();
      if (!flattenUnionArms(expectedShell, expectedArms, new Map(), 0)) {
        state.tainted = true;
        return false;
      }
      for (expectedArm in expectedArms)
        if (checkTypeScriptTypeAssignable(expectedArm, actual,
          allowOmittedOptional, depth + 1, literalFields, null, null,
          actualOwner, actualPath, state))
          return true;
      return false;
    }

    if (actualNullish.haxeAllowsNull || actualNullish.explicitUndefined)
      return false;

    if (expectedShell == null || actualShell == null)
      return false;

    switch [expectedShell, actualShell] {
      case [TType(expectedRef,
        expectedParameters), TType(actualRef, actualParameters)]
        if (sameBaseIdentity(expectedRef.get(), actualRef.get())):
        return typeParametersAssignable(expectedRef.get(), expectedParameters,
          actualParameters, depth + 1, state);
      case [
        TAbstract(expectedRef, expectedParameters),
        TAbstract(actualRef, actualParameters)
      ] if (sameBaseIdentity(expectedRef.get(), actualRef.get())):
        return typeParametersAssignable(expectedRef.get(), expectedParameters,
          actualParameters, depth + 1, state);
      default:
    }

    if (sameExplicitTypeOverride(expectedShell, actualShell, depth, state,
      false))
      return true;

    if (hasTypeOverrideShell(expectedShell)
      || hasTypeOverrideShell(actualShell))
      return false;

    switch expectedShell {
      case TAbstract(expectedRef, _) if (isClosedEnumAbstractRef(expectedRef)):
        return false;
      default:
    }
    switch actualShell {
      case TAbstract(actualRef, actualParameters)
        if (isClosedEnumAbstractRef(actualRef)):
        final ab = actualRef.get();
        return checkTypeScriptTypeAssignable(expected,
          TypeTools.applyTypeParameters(ab.type, ab.params, actualParameters),
          false, depth + 1, null, expectedOwner, expectedPath, null, null,
          state);
      default:
    }

    final directExpectedOwner = extractTypedefOwner(expected);
    final effExpectedOwner = directExpectedOwner != null ? directExpectedOwner : expectedOwner;
    final effExpectedPath = directExpectedOwner != null ? '' : (expectedPath ?? '');
    final directActualOwner = extractTypedefOwner(actual);
    final effActualOwner = directActualOwner != null ? directActualOwner : actualOwner;
    final effActualPath = directActualOwner != null ? '' : (actualPath ?? '');
    final expectedResolved = resolve(expectedShell);
    final actualResolved = resolve(actualShell);
    if (expectedResolved == null || actualResolved == null)
      return false;

    if (isHaxeNumberType(expectedResolved) && isHaxeNumberType(actualResolved))
      return true;

    final expectedPromise = jsPromiseValueType(expectedResolved);
    final actualPromise = jsPromiseValueType(actualResolved);
    if (expectedPromise != null && actualPromise != null)
      return checkTypeScriptTypeAssignable(expectedPromise, actualPromise,
        false, depth + 1, null, null, null, null, null, state);

    final expectedThenable = jsThenableValueType(expected);
    if (expectedThenable != null) {
      if (actualPromise != null)
        return checkTypeScriptTypeAssignable(expectedThenable, actualPromise,
          false, depth + 1, null, null, null, null, null, state);
      final actualThenable = jsThenableValueType(actual);
      if (actualThenable != null)
        return checkTypeScriptTypeAssignable(expectedThenable, actualThenable,
          false, depth + 1, null, null, null, null, null, state);
    }

    return switch [expectedResolved, actualResolved] {
      case [TInst(expectedRef,
        expectedParameters), TInst(actualRef, actualParameters)]:
        if (sameClassIdentity(expectedRef,
          actualRef)) typeParametersAssignable(expectedRef.get(),
            expectedParameters, actualParameters, depth + 1, state) else {
          final projected = projectClassParameters(actualRef,
            actualParameters, expectedRef, new ObjectMap(), depth + 1);
          projected != null && typeParametersAssignable(expectedRef.get(),
            expectedParameters, projected, depth + 1, state)
          ;
        }
      case [TEnum(expectedRef,
        expectedParameters), TEnum(actualRef, actualParameters)]
        if (sameBaseIdentity(expectedRef.get(), actualRef.get())):
        typeParametersAssignable(expectedRef.get(), expectedParameters,
          actualParameters, depth + 1, state);
      case [
        TAbstract(expectedRef, expectedParameters),
        TAbstract(actualRef, actualParameters)
      ] if (sameBaseIdentity(expectedRef.get(), actualRef.get())):
        typeParametersAssignable(expectedRef.get(), expectedParameters,
          actualParameters, depth + 1, state);
      case [TAbstract(expectedRef, _), TFun(_, _)]
        if (expectedRef.get().module == "haxe.Constraints"
          && expectedRef.get().name == "Function"):
        true;
      case [TAbstract(expectedRef, _), TAnonymous(actualRef)]
        if (expectedRef.get().pack.length == 0
          && (expectedRef.get().name == "Class"
            || expectedRef.get().name == "Enum")):
        switch actualRef.get().status {
          case AClassStatics(_) | AEnumStatics(_): true;
          default: false;
        };
      case [TAbstract(expectedRef,
        [expectedElement]), TInst(actualRef, [actualElement])]
        if (isReadOnlyArrayLikeAbstract(expectedRef.get())
          && actualRef.get()
            .pack.length == 0 && actualRef.get().name == "Array"):
        checkTypeScriptTypeAssignable(expectedElement, actualElement, false,
          depth + 1, null, null, null, null, null, state);
      case [TAbstract(expectedRef,
        [expectedElement]), TAbstract(actualRef, [actualElement])]
        if (isReadOnlyArrayLikeAbstract(expectedRef.get())
          && isReadOnlyArrayLikeAbstract(actualRef.get())):
        checkTypeScriptTypeAssignable(expectedElement, actualElement, false,
          depth + 1, null, null, null, null, null, state);
      case [TInst(expectedRef,
        [expectedElement]), TAbstract(actualRef, [actualElement])]
        if (expectedRef.get().pack.length == 0
          && expectedRef.get().name == "Array"
          && (actualRef.get().pack.join(".") == "haxe.extern"
            || actualRef.get().pack.join(".") == "haxe")
          && actualRef.get().name == "Rest"):
        invariantParameters([expectedElement], [actualElement], depth, state);
      case [TAbstract(expectedRef, expectedParameters), _]
        if (isTransparentPlainAbstract(expectedRef.get())):
        checkTypeScriptTypeAssignable(TypeTools.applyTypeParameters(expectedRef.get()
          .type, expectedRef.get().params, expectedParameters),
          actualResolved, allowOmittedOptional, depth
          + 1, literalFields,
          null, null, effActualOwner, effActualPath, state);
      case [_, TAbstract(actualRef, actualParameters)]
        if (isTransparentPlainAbstract(actualRef.get())):
        checkTypeScriptTypeAssignable(expectedResolved,
          TypeTools.applyTypeParameters(actualRef.get().type,
            actualRef.get().params, actualParameters),
          false, depth + 1, null, effExpectedOwner, effExpectedPath, null,
          null, state);
      case [TAnonymous(expectedRef), _]
        if (expectedRef.get().fields.length == 0):
        true;
      case [TAnonymous(expectedRef), TAnonymous(actualRef)]:
        matchesAnonymousAssignable(expectedRef.get(), effExpectedOwner,
          effExpectedPath, actualRef.get(), effActualOwner, effActualPath,
          allowOmittedOptional, depth + 1, literalFields, state);
      case [TAnonymous(expectedRef), TInst(actualRef, actualParameters)]:
        matchesClassToAnonymous(expectedRef.get(), effExpectedOwner,
          effExpectedPath, actualRef, actualParameters, depth + 1, state);
      case [TFun(expectedArgs, expectedRet), TFun(actualArgs, actualRet)]:
        if (actualArgs.length > expectedArgs.length) false else {
          var ok = isVoidType(expectedRet)
            || checkTypeScriptTypeAssignable(expectedRet, actualRet, false,
              depth + 1, null, null, null, null, null, state);
          if (ok) {
            final expectedNoOptUntil = TypeUtil.lastRequiredParameterIndex(expectedArgs);
            final actualNoOptUntil = TypeUtil.lastRequiredParameterIndex(actualArgs);
            for (index in 0...actualArgs.length) {
              final expectedOpt = expectedArgs[index].opt
                && index > expectedNoOptUntil;
              final actualOpt = actualArgs[index].opt
                && index > actualNoOptUntil;
              if (expectedOpt && !actualOpt) {
                ok = false;
                break;
              }
              final expectedParamType = NullishContract.forParameter(expectedArgs[index].t,
                expectedOpt)
                .emittedType;
              final actualParamType = NullishContract.forParameter(actualArgs[index].t,
                actualOpt)
                .emittedType;
              if (!checkTypeScriptTypeAssignable(actualParamType,
                expectedParamType, false, depth + 1, null, null, null, null,
                null, state)) {
                ok = false;
                break;
              }
            }
          }
          ok;
        }
      default:
        false;
    };
  }

  static function isExactSameType(expected: Type, actual: Type,
      depth: Int): Bool {
    if (depth > MAX_TYPE_DEPTH)
      return false;
    return switch [expected, actual] {
      case [TLazy(f), _]:
        isExactSameType(f(), actual, depth + 1);
      case [_, TLazy(f)]:
        isExactSameType(expected, f(), depth + 1);
      case [TMono(r1), TMono(r2)]: final v1 = r1.get(); final v2 = r2.get(); v1 != null && v2 != null && isExactSameType(v1,
          v2, depth
          + 1);
      case [TMono(r1), _]: final v1 = r1.get(); v1 != null && isExactSameType(v1,
          actual, depth
          + 1);
      case [_, TMono(r2)]: final v2 = r2.get(); v2 != null && isExactSameType(expected,
          v2, depth
          + 1);
      case [TAbstract(r1, p1), TAbstract(r2, p2)]:
        if (p1.length != p2.length) false else (r1 == r2 || {
          final path1 = r1.toString();
          path1 == r2.toString() && (isUniqueAbstractPath(path1)
            || sameDeclarationIdentity(r1.get(), r2.get()));
        }) && isExactSameTypeArray(p1, p2, depth + 1);
      case [TInst(r1, p1), TInst(r2, p2)]:
        if (p1.length != p2.length) false else (r1 == r2 || {
          final path1 = r1.toString();
          path1 == r2.toString() && (isUniqueClassPath(path1, p1.length > 0)
            || sameClassIdentity(r1, r2));
        }) && isExactSameTypeArray(p1, p2, depth + 1);
      case [TEnum(r1, p1), TEnum(r2, p2)]:
        if (p1.length != p2.length) false else (r1 == r2 || {
          final path1 = r1.toString();
          path1 == r2.toString() && (isUniqueEnumPath(path1)
            || sameDeclarationIdentity(r1.get(), r2.get()));
        }) && isExactSameTypeArray(p1, p2, depth + 1);
      case [TType(r1, p1), TType(r2, p2)]:
        if (p1.length != p2.length) false else (r1 == r2
          || (r1.toString() == r2.toString()
            && sameDeclarationIdentity(r1.get(), r2.get())))
          && isExactSameTypeArray(p1, p2, depth + 1);
      case [TFun(a1, ret1), TFun(a2, ret2)] if (a1.length == a2.length):
        if (!isExactSameType(ret1, ret2, depth + 1)) false else {
          var ok = true;
          for (i in 0...a1.length) {
            if (a1[i].opt != a2[i].opt
              || !isExactSameType(a1[i].t, a2[i].t, depth + 1)) {
              ok = false;
              break;
            }
          }
          ok;
        }
      default:
        false;
    };
  }

  static function isExactSameTypeArray(left: Array<Type>, right: Array<Type>,
      depth: Int): Bool {
    if (left.length != right.length)
      return false;
    if (left == right) {
      for (item in left)
        if (!isExactSameType(item, item, depth))
          return false;
      return true;
    }
    for (i in 0...left.length)
      if (!isExactSameType(left[i], right[i], depth))
        return false;
    return true;
  }

  static function unionMembersOf(shell: Type): Null<Array<Type>> {
    return switch shell {
      case TAbstract(ref, params)
        if (params.length == 2 && ref.toString() == "haxe.extern.EitherType"):
        params;
      default:
        jsxUnionMembers(shell);
    };
  }

  static function sameUnionShellIdentity(left: Type, right: Type): Bool {
    return switch [left, right] {
      case [TAbstract(r1, p1), TAbstract(r2, p2)]: p1.length == p2.length && (r1 == r2
          || {
            final path1 = r1.toString();
            path1 == r2.toString()
          && (isUniqueAbstractPath(path1)
            || sameDeclarationIdentity(r1.get(), r2.get()));
          });
      case [TInst(r1, p1), TInst(r2, p2)]: p1.length == p2.length && (r1 == r2
          || {
            final path1 = r1.toString();
            (path1 == r2.toString() && isUniqueClassPath(path1, p1.length > 0))
          || sameClassIdentity(r1, r2);
          });
      default:
        false;
    };
  }

  static function flattenUnionArms(type: Type, out: Array<Type>,
      seen: Map<String, Bool>, depth: Int): Bool {
    if (depth > MAX_TYPE_DEPTH || out.length >= MAX_UNION_ARMS)
      return false;
    final shell = resolveProjectionShell(type);
    if (shell == null)
      return false;
    final members = unionMembersOf(shell);
    if (members == null) {
      out.push(type);
      return out.length <= MAX_UNION_ARMS;
    }
    final aliasKey = switch type {
      case TType(ref, []): 'T:' + declarationCacheKey(ref.get());
      default: null;
    };
    if (aliasKey != null) {
      if (seen.exists(aliasKey))
        return false;
      seen.set(aliasKey, true);
    }
    for (member in members)
      if (!flattenUnionArms(member, out, seen, depth + 1)) {
        if (aliasKey != null)
          seen.remove(aliasKey);
        return false;
      }
    if (aliasKey != null)
      seen.remove(aliasKey);
    return true;
  }

  static function isReadOnlyArrayLikeAbstract(ab: AbstractType): Bool {
    final pack = ab.pack.join(".");
    if (pack == "haxe.ds" && ab.name == "ReadOnlyArray")
      return true;
    if (pack == "genes.react" && ab.name == "DependencyList")
      return true;
    if ((pack == "haxe.extern" || pack == "haxe") && ab.name == "Rest")
      return true;
    return false;
  }

  static function matchesAnonymousAssignable(expectedAnon: AnonType,
      expectedOwner: Null<DefType>, expectedPath: String,
      actualAnon: AnonType, actualOwner: Null<DefType>, actualPath: String,
      allowOmittedOptional: Bool, depth: Int,
      literalFields: Null<Map<String, TypedExpr>>,
      state: TsAssignabilityState): Bool {
    if (!isStructuralAnonymous(expectedAnon.status)
      || !isStructuralAnonymous(actualAnon.status))
      return false;
    final actualByName = if (actualAnon.fields.length == 0) null else {
      final map = new Map<String, ClassField>();
      if (allowOmittedOptional) {
        for (field in actualAnon.fields)
          map.set(field.name, field);
      } else {
        for (field in actualAnon.fields)
          map.set(TypeUtil.classFieldName(field), field);
      }
      map;
    };
    var matchedActual = 0;
    for (expectedField in expectedAnon.fields) {
      if (hasAuthoredTypeOverride(expectedField))
        return false;
      final actualField = actualByName == null ? null : actualByName.get(allowOmittedOptional ? expectedField.name : TypeUtil.classFieldName(expectedField));
      if (actualField == null) {
        if (expectedField.meta.has(':optional'))
          continue;
        if (expectedField.name == 'toString'
          && isObjectPrototypeToStringType(NullishContract.forField(expectedField)
            .emittedType))
          continue;
        return false;
      }
      matchedActual++;
      if (hasAuthoredTypeOverride(actualField))
        return false;
      final expectedContract = NullishContract.forField(expectedField);
      final actualContract = NullishContract.forField(actualField);
      if (expectedContract.unknownBoundary != actualContract.unknownBoundary
        || expectedContract.dynamicBoundary != actualContract.dynamicBoundary)
        return false;
      if (!expectedContract.mayBeOmitted && actualContract.mayBeOmitted)
        return false;
      if (expectedContract.normalizeNullWriteToUndefined
        && actualContract.emittedAllowsNull)
        return false;
      if (expectedContract.explicitUndefined != actualContract.explicitUndefined)
        return false;
      final literalValue = literalFields == null ? null : literalFields.get(expectedField.name);
      final literalSource = literalValue == null ? null : erasedCastSource(literalValue);
      var expectedFieldType = expectedContract.emittedType;
      var actualFieldType = actualContract.emittedType;
      final expectedFieldPath = joinAnonPath(expectedPath, expectedField.name);
      final actualFieldPath = joinAnonPath(actualPath, actualField.name);
      if (Context.defined('genes.ts')) {
        final expectedCachedTs = SignatureCache.getAnonFieldTsType(expectedField.pos,
          expectedOwner, expectedFieldPath);
        final actualCachedTs = SignatureCache.getAnonFieldTsType(actualField.pos,
          actualOwner, actualFieldPath);
        final literalMatchesCachedEnum = literalSource != null
          && switch literalSource.expr {
            case TConst(TString(_) | TInt(_) | TFloat(_) | TBool(_)): true;
            default: false;
          };
        if (expectedCachedTs != null && expectedCachedTs != actualCachedTs
          && !literalMatchesCachedEnum)
          return false;
        final expectedCachedSource = SignatureCache.getAnonFieldSourceType(expectedField.pos,
          expectedOwner, expectedFieldPath);
        if (expectedCachedSource != null) {
          expectedFieldType = (expectedContract.normalizeNullWriteToUndefined
            || expectedContract.explicitUndefined) ? NullishContract.stripHaxeNull(expectedCachedSource) : expectedCachedSource;
        }
        final actualCachedSource = SignatureCache.getAnonFieldSourceType(actualField.pos,
          actualOwner, actualFieldPath);
        if (actualCachedSource != null) {
          actualFieldType = (actualContract.normalizeNullWriteToUndefined
            || actualContract.explicitUndefined) ? NullishContract.stripHaxeNull(actualCachedSource) : actualCachedSource;
        }
      }
      final fieldMatched = if (literalSource != null)
        isTypeScriptAssignable(expectedFieldType, literalSource, expectedOwner,
        expectedFieldPath) else
        checkTypeScriptTypeAssignable(expectedFieldType, actualFieldType,
          false, depth
        + 1, null,
        expectedOwner, expectedFieldPath, actualOwner, actualFieldPath,
        state);
      if (!fieldMatched)
        return false;
    }
    return !allowOmittedOptional || matchedActual == actualAnon.fields.length;
  }

  static function matchesClassToAnonymous(expectedAnon: AnonType,
      expectedOwner: Null<DefType>, expectedPath: String,
      actualRef: Ref<ClassType>, actualParameters: Array<Type>, depth: Int,
      state: TsAssignabilityState): Bool {
    if (!isStructuralAnonymous(expectedAnon.status))
      return false;
    final classFields = new Map<String, {meta: MetaAccess, type: Type}>();
    collectClassInstanceFields(actualRef, actualParameters, classFields,
      new ObjectMap(), 0);
    final nativeErrorBase = inheritsNativeError(actualRef, new ObjectMap(), 0);
    for (expectedField in expectedAnon.fields) {
      if (hasAuthoredTypeOverride(expectedField))
        return false;
      final actualEntry = classFields.get(TypeUtil.classFieldName(expectedField));
      if (actualEntry == null) {
        if (expectedField.meta.has(':optional'))
          continue;
        if (nativeErrorBase
          && (expectedField.name == 'message' || expectedField.name == 'name')
          && isHaxeStringType(NullishContract.forField(expectedField)
            .emittedType))
          continue;
        return false;
      }
      if (actualEntry.meta.has(":ts.type")
        || actualEntry.meta.has(":genes.type"))
        return false;
      final expectedContract = NullishContract.forField(expectedField);
      var expectedFieldType = expectedContract.emittedType;
      final expectedFieldPath = joinAnonPath(expectedPath, expectedField.name);
      if (Context.defined('genes.ts')) {
        if (SignatureCache.getAnonFieldTsType(expectedField.pos,
          expectedOwner, expectedFieldPath) != null)
          return false;
        final expectedCachedSource = SignatureCache.getAnonFieldSourceType(expectedField.pos,
          expectedOwner, expectedFieldPath);
        if (expectedCachedSource != null) {
          expectedFieldType = (expectedContract.normalizeNullWriteToUndefined
            || expectedContract.explicitUndefined) ? NullishContract.stripHaxeNull(expectedCachedSource) : expectedCachedSource;
        }
      }
      final isArrayZeroArgSlice = actualRef.get().pack.length == 0
        && actualRef.get().name == "Array" && expectedField.name == "slice"
        && switch resolve(expectedFieldType) {
          case TFun([], ret):
            checkTypeScriptTypeAssignable(ret,
              TInst(actualRef, actualParameters), false, depth + 1, null,
              null, null, null, null, state);
          default:
            false;
        };
      if (!isArrayZeroArgSlice
        && !checkTypeScriptTypeAssignable(expectedFieldType, actualEntry.type,
          false, depth + 1, null, expectedOwner, expectedFieldPath, null,
          null, state))
        return false;
    }
    return true;
  }

  static function collectClassInstanceFields(ownerRef: Ref<ClassType>,
      ownerParameters: Array<Type>, result: Map<String, {
      meta: MetaAccess,
      type: Type
    }>,
      seen: ObjectMap<ClassType, Bool>, depth: Int): Void {
    if (depth > MAX_TYPE_DEPTH)
      return;
    final owner = ownerRef.get();
    if (seen.exists(owner))
      return;
    seen.set(owner, true);
    for (field in owner.fields.get()) {
      if (!owner.isInterface && !field.isPublic)
        continue;
      final key = TypeUtil.classFieldName(field);
      if (!result.exists(key))
        result.set(key, {
          meta: field.meta,
          type: TypeTools.applyTypeParameters(field.type, owner.params,
            ownerParameters)
        });
    }
    if (owner.isExtern || owner.isInterface) {
      final surface = genes.PublicSurface.forClass(owner);
      for (member in surface.declaredInstanceMembers) {
        final key = TypeUtil.stringMetadata(member.meta,
          ':native') ?? member.name;
        if (!result.exists(key))
          result.set(key, {
            meta: member.meta,
            type: TypeTools.applyTypeParameters(member.type, owner.params,
              ownerParameters)
          });
      }
    }
    if (owner.superClass != null) {
      final relation = owner.superClass;
      final params = [
        for (parameter in relation.params)
          TypeTools.applyTypeParameters(parameter, owner.params,
            ownerParameters)
      ];
      collectClassInstanceFields(relation.t, params, result, seen, depth + 1);
    }
    if (owner.isInterface) {
      for (relation in owner.interfaces) {
        final params = [
          for (parameter in relation.params)
            TypeTools.applyTypeParameters(parameter, owner.params,
              ownerParameters)
        ];
        collectClassInstanceFields(relation.t, params, result, seen, depth + 1);
      }
    }
  }

  static function typeParametersAssignable(owner: BaseType,
      expected: Array<Type>, actual: Array<Type>, depth: Int,
      state: TsAssignabilityState): Bool {
    return isCovariantContainerType(owner) ? assignableParameters(expected,
      actual, depth,
      state) : invariantParameters(expected, actual, depth, state);
  }

  static function isCovariantContainerType(owner: BaseType): Bool {
    if (owner.pack.length == 0
      && (owner.name == "Iterator"
        || owner.name == "Iterable"
        || owner.name == "KeyValueIterator"
        || owner.name == "KeyValueIterable"))
      return true;
    final pack = owner.pack.join(".");
    if (pack == "js.lib"
      && (owner.name == "Promise" || owner.name == "Thenable"
        || owner.name == "ThenableStruct" || owner.name == "AsyncIterator"
        || owner.name == "AsyncIterable"))
      return true;
    if (owner.module == "js.lib.Promise" && owner.name == "Promise")
      return true;
    if (pack == "haxe.ds" && owner.name == "ReadOnlyArray")
      return true;
    if (pack == "genes.react" && owner.name == "DependencyList")
      return true;
    if ((pack == "haxe.extern" || pack == "haxe") && owner.name == "Rest")
      return true;
    if (pack == "haxe.extern" && owner.name == "EitherType")
      return true;
    if (owner.meta.has(":genes.jsxUnion")
      && isExactUnionTypeOverride(owner.meta, owner.params.length))
      return true;
    return false;
  }

  static function assignableParameters(expected: Array<Type>,
      actual: Array<Type>, depth: Int, state: TsAssignabilityState): Bool {
    if (expected.length != actual.length)
      return false;
    for (index in 0...expected.length)
      if (!checkTypeScriptTypeAssignable(expected[index], actual[index],
        false, depth + 1, null, null, null, null, null, state))
        return false;
    return true;
  }

  static function invariantParameters(expected: Array<Type>,
      actual: Array<Type>, depth: Int, state: TsAssignabilityState): Bool {
    if (expected.length != actual.length)
      return false;
    for (index in 0...expected.length)
      if (!checkTypeScriptTypeAssignable(expected[index], actual[index],
        false, depth + 1, null, null, null, null, null, state)
        || !checkTypeScriptTypeAssignable(actual[index], expected[index],
          false, depth + 1, null, null, null, null, null, state))
        return false;
    return true;
  }

  static function unwrapUndefinable(type: Type, depth = 0): Null<Type> {
    if (depth > MAX_TYPE_DEPTH)
      return null;
    final shell = resolveProjectionShell(type, depth);
    if (shell == null)
      return null;
    return switch shell {
      case TAbstract(ref, [inner])
        if (ref.get().module == "genes.ts.Undefinable"
          && ref.get().name == "Undefinable"):
        inner;
      default:
        null;
    };
  }

  static function jsPromiseValueType(type: Type): Null<Type> {
    return TypeUtil.jsPromiseValueType(type);
  }

  static function jsThenableValueType(type: Type, depth = 0): Null<Type> {
    if (depth > MAX_TYPE_DEPTH)
      return null;
    switch type {
      case TInst(_, _) | TEnum(_, _) | TFun(_, _) | TAnonymous(_) | TDynamic(_):
        return null;
      case TAbstract(ref, params):
        if (params.length != 1 || ref.toString() != "js.lib.Thenable")
          return null;
      default:
    }
    final shell = resolveBoundaryShell(type);
    if (shell == null)
      return null;
    return switch shell {
      case TAbstract(ref, [inner])
        if (ref.toString() == "js.lib.Thenable"
          && ref.get().pack.join(".") == "js.lib"
          && ref.get().name == "Thenable"):
        inner;
      case TType(ref, [inner])
        if (ref.toString() == "js.lib.ThenableStruct"
          && ref.get().pack.join(".") == "js.lib"
          && ref.get().name == "ThenableStruct"):
        inner;
      case TType(ref, params):
        final def = ref.get();
        final cache = depth == 0 && params.length == 0 ? genNoThenable : null;
        final cacheKey = cache != null ? declarationCacheKey(def) : null;
        if (cacheKey != null && cache.exists(cacheKey))
          return null;
        final result = jsThenableValueType(TypeTools.applyTypeParameters(def.type,
          def.params, params),
          depth
          + 1);
        if (result == null && cacheKey != null)
          cache.set(cacheKey, true);
        result;
      default:
        null;
    };
  }

  static function inheritsNativeError(ownerRef: Ref<ClassType>,
      seen: ObjectMap<ClassType, Bool>, depth: Int): Bool {
    if (depth > MAX_TYPE_DEPTH)
      return false;
    final owner = ownerRef.get();
    if (seen.exists(owner))
      return false;
    seen.set(owner, true);
    if (owner.isExtern
      && TypeUtil.stringMetadata(owner.meta, ':native') == 'Error')
      return true;
    return owner.superClass != null
      && inheritsNativeError(owner.superClass.t, seen, depth + 1);
  }

  static function isHaxeStringType(type: Type): Bool {
    final resolved = resolve(type);
    return resolved != null && switch resolved {
      case TInst(ref, [])
        if (ref.get().pack.length == 0 && ref.get().name == 'String'):
        true;
      default:
        false;
    };
  }

  static function isObjectPrototypeToStringType(type: Type): Bool {
    final resolved = resolve(type);
    return resolved != null && switch resolved {
      case TAbstract(ref, _)
        if (ref.get().module == "haxe.Constraints"
          && ref.get().name == "Function"):
        true;
      case TInst(ref, [])
        if ((ref.get().module == "js.lib.Function"
          || ref.get().pack.join(".") == "js.lib")
          && ref.get().name == "Function"):
        true;
      case TFun([], ret):
        isHaxeStringType(ret);
      default:
        false;
    };
  }

  static function isHaxeNumberType(type: Type): Bool {
    return switch type {
      case TAbstract(ref, []): final path = ref.toString(); path == "Int" || path == "Float";
      default:
        false;
    };
  }

  static function isVoidType(type: Type): Bool {
    switch type {
      case TAbstract(ref, []):
        return ref.toString() == "Void";
      case TInst(_, _) | TEnum(_, _) | TFun(_, _) | TAnonymous(_) | TDynamic(_):
        return false;
      default:
    }
    final resolved = resolve(type);
    return resolved != null && switch resolved {
      case TAbstract(ref, []):
        ref.toString() == "Void";
      default:
        false;
    };
  }

  static function isStructuralAnonymous(status: AnonStatus): Bool {
    return switch status {
      case AClosed | AConst | AExtend(_) | AOpened:
        true;
      default:
        false;
    };
  }

  static function resolveProjectionShell(type: Type, depth = 0): Null<Type> {
    if (depth > MAX_TYPE_DEPTH)
      return null;
    final shell = resolveBoundaryShell(type);
    if (shell == null)
      return null;
    return switch shell {
      case TType(defRef, params):
        final def = defRef.get();
        if (hasBaseTypeOverride(def)) shell else {
          final body = resolveBoundaryShell(TypeTools.applyTypeParameters(def.type,
            def.params, params));
          if (body == null)
            null
          else
            switch body {
              case TType(_, _) | TAbstract(_, _):
                resolveProjectionShell(body, depth + 1);
              default:
                shell;
            }
        }
      default:
        shell;
    };
  }

  static function extractTypedefOwner(type: Type, depth = 0): Null<DefType> {
    if (depth > MAX_TYPE_DEPTH)
      return null;
    final shell = resolveBoundaryShell(type);
    if (shell == null)
      return null;
    final innerNull = nullableInner(shell);
    if (innerNull != null)
      return extractTypedefOwner(innerNull, depth + 1);
    return switch shell {
      case TType(defRef, params):
        final def = defRef.get();
        final body = resolveBoundaryShell(TypeTools.applyTypeParameters(def.type,
          def.params, params));
        if (body == null) null else {
          final bodyNull = nullableInner(body);
          final target = bodyNull != null ? bodyNull : body;
          switch target {
            case TType(_, _):
              extractTypedefOwner(target, depth + 1);
            case TAnonymous(_):
              def;
            default:
              null;
          }
        }
      default:
        null;
    };
  }

  static function hasTypeOverrideShell(shell: Type): Bool {
    return switch shell {
      case TType(defRef, _):
        hasBaseTypeOverride(defRef.get());
      case TAbstract(abRef, _):
        hasBaseTypeOverride(abRef.get());
      default:
        false;
    };
  }

  static function hasBaseTypeOverride(type: BaseType): Bool {
    return type.meta.has(":ts.type") || type.meta.has(":genes.type");
  }

  /**
   * Proves when two distinct Haxe declarations emit the exact same TypeScript
   * type via `@:ts.type` / `@:genes.type` or an external named `@:jsRequire`
   * export, so casting between them is a strict-TypeScript no-op.
   *
   * Why: separate Haxe bindings (for example an extern class and an abstract,
   * or a `@:jsRequire("pkg", "Widget")` extern and an
   * `@:ts.type("import('pkg').Widget")` extern) often describe the exact same
   * external TypeScript symbol. Wrapping a cast between them in
   * `Register.unsafeCast<T>(x)` adds redundant runtime and type-cast noise.
   *
   * What/How:
   * - Route 1 matches canonical non-relative external package-member types
   *   (`import('pkg').Symbol` / `import("pkg").Ns.Symbol` and `@:jsRequire`
   *   named exports without `@:ts.instanceType` or special printer projections),
   *   always respecting `@:ts.type` precedence over `@:jsRequire`.
   * - Route 2 matches exact identical trimmed `@:ts.type` / `@:genes.type`
   *   templates that are module-scope-independent (rejecting relative/root
   *   `import('./...')` / `import('/...')` specifiers, unqualified file-local
   *   identifiers, and non-reflexive `unique symbol`/`this` overrides),
   *   requiring same-module scope for non-inline typedef overrides, failing
   *   closed on special-emitted typedefs whose `@:ts.type` is bypassed by
   *   `TypeEmitter`/`TsModuleEmitter`, requiring symmetric invariant parameter
   *   equality (both directions of `matchesSameShape` when `requireSameShape`
   *   is true) for every referenced `$0`/`$1` placeholder, and requiring exact
   *   atomic type arguments when a placeholder is not safely delimited.
   * - Nullability and `Undefinable` mismatches are already rejected by callers
   *   before this helper runs, and distinct symbols, packages, `typeof` vs
   *   instance types, and `@:ts.instanceType` bindings all fail closed.
   */
  static function sameExplicitTypeOverride(expectedShell: Type,
      actualShell: Type, depth: Int, state: Null<TsAssignabilityState>,
      requireSameShape: Bool): Bool {
    if (depth > MAX_TYPE_DEPTH)
      return false;
    final expectedUnwrapped = unwrapExternTypedefShell(expectedShell, 0);
    final actualUnwrapped = unwrapExternTypedefShell(actualShell, 0);

    final expectedPkg = extractExternalPackageType(expectedUnwrapped);
    final actualPkg = extractExternalPackageType(actualUnwrapped);
    if (expectedPkg != null && actualPkg != null) {
      if (expectedPkg.pkg != actualPkg.pkg
        || expectedPkg.members.length != actualPkg.members.length
        || expectedPkg.params.length != actualPkg.params.length)
        return false;
      for (index in 0...expectedPkg.members.length)
        if (expectedPkg.members[index] != actualPkg.members[index])
          return false;
      if (expectedPkg.params.length == 0)
        return true;
      if (requireSameShape)
        return matchesSameShapeParameters(expectedPkg.params,
          actualPkg.params, depth + 1)
          && matchesSameShapeParameters(actualPkg.params, expectedPkg.params,
            depth + 1);
      return state != null
        && invariantParameters(expectedPkg.params, actualPkg.params,
          depth + 1, state);
    }

    final expectedOverride = extractTypeOverrideInfo(expectedUnwrapped);
    final actualOverride = extractTypeOverrideInfo(actualUnwrapped);
    if (expectedOverride == null || actualOverride == null)
      return false;
    if (expectedOverride.text.length == 0
      || expectedOverride.text != actualOverride.text)
      return false;
    if (isNonReflexiveOverride(expectedOverride.text))
      return false;
    if ((!expectedOverride.inlineAtUseSite || !actualOverride.inlineAtUseSite)
      && expectedOverride.module != actualOverride.module)
      return false;
    if (!isModuleScopeIndependentTsTemplate(expectedOverride.text))
      return false;

    final expectedUses = collectOverridePlaceholderUses(expectedOverride.text,
      expectedOverride.params.length);
    if (expectedUses == null)
      return false;
    final actualUses = collectOverridePlaceholderUses(actualOverride.text,
      actualOverride.params.length);
    if (actualUses == null)
      return false;
    if (expectedUses.length == 0)
      return true;
    for (use in expectedUses) {
      final expectedParam = expectedOverride.params[use.index];
      final actualParam = actualOverride.params[use.index];
      if (!use.safelyDelimited
        && (isCompoundTemplateArgType(expectedParam, 0)
          || isCompoundTemplateArgType(actualParam, 0)
          || !isExactSameType(expectedParam, actualParam, 0)))
        return false;
      if (requireSameShape) {
        if (!matchesSameShape(expectedParam, actualParam, false, depth + 1)
          || !matchesSameShape(actualParam, expectedParam, false, depth + 1))
          return false;
      } else {
        if (state == null
          || !checkTypeScriptTypeAssignable(expectedParam, actualParam, false,
            depth + 1, null, null, null, null, null, state)
          || !checkTypeScriptTypeAssignable(actualParam, expectedParam, false,
            depth + 1, null, null, null, null, null, state))
          return false;
      }
    }
    return true;
  }

  static function unwrapExternTypedefShell(shell: Type, depth: Int): Type {
    if (depth > MAX_TYPE_DEPTH)
      return shell;
    return switch shell {
      case TType(defRef, params):
        final def = defRef.get();
        if (hasBaseTypeOverride(def)) shell else {
          final body = resolveBoundaryShell(TypeTools.applyTypeParameters(def.type,
            def.params, params));
          if (body == null)
            shell
          else
            switch body {
              case TInst(clRef, _) if (clRef.get().isExtern):
                body;
              case TType(_, _):
                unwrapExternTypedefShell(body, depth + 1);
              default:
                shell;
            }
        }
      default:
        shell;
    };
  }

  static function extractTypeOverrideInfo(shell: Type): Null<{
    text: String,
    params: Array<Type>,
    module: String,
    inlineAtUseSite: Bool
  }> {
    return switch shell {
      case TInst(clRef, params):
        final path = clRef.toString();
        if (isUniqueClassPath(path, params.length > 0)
          && (path == "String" || path == "Array"))
          return null;
        final cl = clRef.get();
        if (ExternTypeContract.usesImportedInstanceType(cl))
          return null;
        final overrideText = TypeUtil.stringMetadata(cl.meta,
          ":ts.type") ?? TypeUtil.stringMetadata(cl.meta, ":genes.type");
        overrideText == null ? null : {
          text: StringTools.trim(overrideText),
          params: params,
          module: cl.module,
          inlineAtUseSite: true
        };
      case TAbstract(abRef, params):
        final path = abRef.toString();
        if (path == "Int"
          || path == "Float"
          || path == "Bool"
          || path == "Void"
          || path == "Null")
          return null;
        final ab = abRef.get();
        final overrideText = TypeUtil.stringMetadata(ab.meta,
          ":ts.type") ?? TypeUtil.stringMetadata(ab.meta, ":genes.type");
        overrideText == null ? null : {
          text: StringTools.trim(overrideText),
          params: params,
          module: ab.module,
          inlineAtUseSite: true
        };
      case TType(defRef, params):
        // Typedef declarations emit `export type Name = <override>` without
        // `$0` placeholder substitution, so generic typedef overrides stay
        // fail-closed across distinct declarations. Also fail closed whenever
        // `TypeEmitter` or `TsModuleEmitter` takes a special-case branch that
        // bypasses `def`'s `@:ts.type` declaration.
        if (params.length > 0)
          return null;
        final def = defRef.get();
        if (isSpecialEmittedTypedef(def))
          return null;
        final overrideText = TypeUtil.stringMetadata(def.meta,
          ":ts.type") ?? TypeUtil.stringMetadata(def.meta, ":genes.type");
        overrideText == null ? null : {
          text: StringTools.trim(overrideText),
          params: [],
          module: def.module,
          inlineAtUseSite: false
        };
      default:
        null;
    };
  }

  static function extractExternalPackageType(shell: Type): Null<{
    pkg: String,
    members: Array<String>,
    params: Array<Type>
  }> {
    final overrideInfo = extractTypeOverrideInfo(shell);
    if (overrideInfo != null) {
      // `@:ts.type` / `@:genes.type` takes precedence over `@:jsRequire` in
      // `TypeEmitter`, so never fall back to `@:jsRequire` once an override
      // is present.
      if (overrideInfo.params.length != 0)
        return null;
      final parsed = parseNonRelativeImportMemberType(overrideInfo.text);
      return parsed == null ? null : {
        pkg: parsed.pkg,
        members: parsed.members,
        params: []
      };
    }
    return switch shell {
      case TInst(clRef, params):
        final path = clRef.toString();
        if (isUniqueClassPath(path, params.length > 0)
          && (path == "String" || path == "Array"))
          return null;
        final cl = clRef.get();
        if (!cl.isExtern
          || ExternTypeContract.usesImportedInstanceType(cl)
          || !cl.meta.has(":jsRequire")
          || isSpecialEmittedClassType(cl))
          return null;
        final dep = Dependencies.makeDependency(cl);
        if (dep == null
          || !dep.external
          || dep.type != DName
          || dep.importAttributeType != null)
          return null;
        if (dep.path == "buffer" && dep.name == "Buffer"
          && dep.memberPath.length == 0)
          return null;
        if (dep.path.length == 0 || StringTools.startsWith(dep.path, ".")
          || StringTools.startsWith(dep.path, "/"))
          return null;
        if (!IdentifierPolicy.isAsciiIdentifier(dep.name))
          return null;
        for (segment in dep.memberPath)
          if (!IdentifierPolicy.isAsciiIdentifier(segment))
            return null;
        {
          pkg: dep.path,
          members: [dep.name].concat(dep.memberPath),
          params: params
        };
      default:
        null;
    };
  }

  static function isSpecialEmittedTypedef(def: DefType): Bool {
    if (genes.CompilerInternal.isType(def.meta)
      && genes.CompilerInternal.isSemanticOnlyType(def.meta))
      return true;
    if (def.name.indexOf('<') > -1)
      return true;
    if (def.module != null && StringTools.startsWith(def.module, 'haxe.macro'))
      return true;
    if (def.pack.length == 0 && def.name == "Null")
      return true;
    if (def.name == "Rest"
      && (def.pack.join(".") == "haxe.extern" || def.pack.join(".") == "haxe"))
      return true;
    if (def.module == "js.node.Fs" && def.name == "FsPath")
      return true;
    if (def.name == "RegExpMatch")
      return true;
    if (def.module == "js.lib.Iterator"
      && (def.name == "Iterator" || def.name == "AsyncIterator"
        || def.name == "IteratorStep"))
      return true;
    if (def.module == "js.lib.Promise"
      && (def.name == "PromiseSettleOutcome" || def.name == "ThenableStruct"))
      return true;
    if ((def.module == "js.html.HeadersIterator"
      && def.name == "HeadersIterator")
      || (def.module == "js.html.URLSearchParamsIterator"
        && def.name == "URLSearchParamsIterator")
      || (def.module == "js.html.FormDataIterator"
        && def.name == "FormDataIterator"))
      return true;
    if (def.module == "js.lib.Object" && def.name == "ObjectPropertyDescriptor")
      return true;
    return switch def.type {
      case TInst(_.get() => {isExtern: true}, _):
        true;
      case TAbstract(_.get() => {pack: ["haxe", "extern"], name: "EitherType"},
        _):
        true;
      default:
        false;
    };
  }

  static function isSpecialEmittedClassType(cl: ClassType): Bool {
    if (cl.name.indexOf('<') > -1 || cl.kind.match(KTypeParameter(_)))
      return true;
    if (cl.module != null && StringTools.startsWith(cl.module, 'haxe.macro'))
      return true;
    if (cl.module == "js.node.Fs" && cl.name == "FsPath")
      return true;
    if (TypeUtil.nativeName(cl.meta) == "RegExp" || cl.name == "RegExpMatch")
      return true;
    if (cl.pack.length == 0 && (cl.name == "String" || cl.name == "Array"))
      return true;
    if (cl.module == "js.lib.Symbol" && cl.name == "Symbol")
      return true;
    if (cl.module == "js.lib.Set" && cl.name == "Set")
      return true;
    if (cl.module == "js.lib.Map" && cl.name == "Map")
      return true;
    if (cl.module == "js.lib.Promise" && cl.name == "Promise")
      return true;
    if (cl.module == "js.lib.Iterator"
      && (cl.name == "Iterator" || cl.name == "AsyncIterator"))
      return true;
    return false;
  }

  static inline function isAsciiSpace(code: Int): Bool {
    return code == ' '.code
      || code == '\t'.code
      || code == '\n'.code
      || code == '\r'.code;
  }

  static function parseNonRelativeImportMemberType(text: String): Null<{
    pkg: String,
    members: Array<String>
  }> {
    final trimmed = StringTools.trim(text);
    if (!StringTools.startsWith(trimmed, "import("))
      return null;
    var index = 7;
    final length = trimmed.length;
    while (index < length
      && isAsciiSpace(StringTools.fastCodeAt(trimmed, index)))
      index++;
    if (index >= length)
      return null;
    final quote = StringTools.fastCodeAt(trimmed, index);
    if (quote != '\''.code && quote != '"'.code)
      return null;
    index++;
    final pkgStart = index;
    var pkgEnd = -1;
    while (index < length) {
      final code = StringTools.fastCodeAt(trimmed, index);
      if (code == '\\'.code || code == '\n'.code || code == '\r'.code)
        return null;
      if (code == quote) {
        pkgEnd = index;
        index++;
        break;
      }
      index++;
    }
    if (pkgEnd <= pkgStart)
      return null;
    final pkg = trimmed.substr(pkgStart, pkgEnd - pkgStart);
    if (StringTools.startsWith(pkg, ".") || StringTools.startsWith(pkg, "/"))
      return null;
    while (index < length
      && isAsciiSpace(StringTools.fastCodeAt(trimmed, index)))
      index++;
    if (index + 1 >= length
      || StringTools.fastCodeAt(trimmed, index) != ')'.code
      || StringTools.fastCodeAt(trimmed, index + 1) != '.'.code)
      return null;
    final memberText = trimmed.substr(index + 2);
    if (memberText.length == 0)
      return null;
    final members = memberText.split(".");
    for (segment in members)
      if (!IdentifierPolicy.isAsciiIdentifier(segment))
        return null;
    return {pkg: pkg, members: members};
  }

  /**
   * Reports whether a `@:ts.type` / `@:genes.type` template resolves to the
   * exact same TypeScript type regardless of which module prints it.
   *
   * Rejects relative/root `import('./...')` / `import('/...')` specifiers,
   * unqualified file-local identifiers, comments, template literals, and
   * conditional/receiver-scoped keywords (`extends`, `infer`, `this`, `unique`).
   * Permits non-relative `import('pkg')`, `.member` accesses on valid owners,
   * `$n` type-parameter placeholders, string/number literals, object/parameter
   * labels (`prop:` / `prop?:`), and standard TypeScript keywords/primitives/
   * built-in utility types.
   */
  static function isModuleScopeIndependentTsTemplate(text: String): Bool {
    final len = text.length;
    if (len == 0)
      return false;
    // prevKind: 0 = Other, 1 = LabelPrefix ({ ; , ( [ ... readonly), 2 = MemberOwner
    var prevKind = 0;
    var index = 0;
    while (index < len) {
      final code = StringTools.fastCodeAt(text, index);
      if (isAsciiSpace(code)) {
        index++;
        continue;
      }
      if (code == '\''.code || code == '"'.code) {
        final quote = code;
        index++;
        var closed = false;
        while (index < len) {
          final ch = StringTools.fastCodeAt(text, index);
          if (ch == '\n'.code || ch == '\r'.code)
            return false;
          if (ch == '\\'.code) {
            if (index + 1 >= len)
              return false;
            index += 2;
            continue;
          }
          if (ch == quote) {
            index++;
            closed = true;
            break;
          }
          index++;
        }
        if (!closed)
          return false;
        prevKind = 0;
        continue;
      }
      if (code >= '0'.code && code <= '9'.code) {
        index++;
        while (index < len) {
          final ch = StringTools.fastCodeAt(text, index);
          if ((ch >= '0'.code && ch <= '9'.code)
            || (ch >= 'a'.code && ch <= 'z'.code)
            || (ch >= 'A'.code && ch <= 'Z'.code) || ch == '.'.code
            || ch == '_'.code)
            index++;
          else
            break;
        }
        prevKind = 0;
        continue;
      }
      if (code == '$'.code) {
        if (index + 1 >= len)
          return false;
        final next = StringTools.fastCodeAt(text, index + 1);
        if (next < '0'.code || next > '9'.code)
          return false;
        index += 2;
        while (index < len) {
          final ch = StringTools.fastCodeAt(text, index);
          if (ch >= '0'.code && ch <= '9'.code)
            index++;
          else
            break;
        }
        if (index < len && isTsIdentPart(StringTools.fastCodeAt(text, index)))
          return false;
        prevKind = 2;
        continue;
      }
      if (code == '.'.code) {
        if (index + 2 < len
          && StringTools.fastCodeAt(text, index + 1) == '.'.code
          && StringTools.fastCodeAt(text, index + 2) == '.'.code) {
          index += 3;
          prevKind = 1;
          continue;
        }
        if (prevKind != 2)
          return false;
        index++;
        while (index < len && isAsciiSpace(StringTools.fastCodeAt(text, index)))
          index++;
        if (index >= len
          || !isTsIdentStart(StringTools.fastCodeAt(text, index)))
          return false;
        index++;
        while (index < len
          && isTsIdentPart(StringTools.fastCodeAt(text, index)))
          index++;
        prevKind = 2;
        continue;
      }
      if (isTsIdentStart(code)) {
        final start = index;
        index++;
        while (index < len
          && isTsIdentPart(StringTools.fastCodeAt(text, index)))
          index++;
        final word = text.substr(start, index - start);
        var look = index;
        while (look < len && isAsciiSpace(StringTools.fastCodeAt(text, look)))
          look++;
        if (word == "import" && look < len
          && StringTools.fastCodeAt(text, look) == '('.code) {
          final afterImport = skipNonRelativeImportCall(text, look);
          if (afterImport < 0)
            return false;
          index = afterImport;
          prevKind = 2;
          continue;
        }
        final followedByLabelColon = look < len
          && (StringTools.fastCodeAt(text, look) == ':'.code
            || (StringTools.fastCodeAt(text, look) == '?'.code
              && look + 1 < len
              && StringTools.fastCodeAt(text, look + 1) == ':'.code));
        if (prevKind == 1 && followedByLabelColon) {
          prevKind = 0;
          continue;
        }
        if (word == "readonly") {
          continue;
        }
        if (isScopeIndependentTsOperatorKeyword(word)) {
          prevKind = 0;
          continue;
        }
        if (isScopeIndependentTsBuiltinType(word)) {
          prevKind = 2;
          continue;
        }
        return false;
      }
      if (code == '='.code) {
        if (index + 1 >= len
          || StringTools.fastCodeAt(text, index + 1) != '>'.code)
          return false;
        index += 2;
        prevKind = 0;
        continue;
      }
      if (code == '{'.code
        || code == ';'.code
        || code == ','.code
        || code == '('.code
        || code == '['.code) {
        index++;
        prevKind = 1;
        continue;
      }
      if (code == ')'.code || code == ']'.code) {
        index++;
        prevKind = 2;
        continue;
      }
      if (code == '}'.code || code == '<'.code || code == '>'.code
        || code == '|'.code || code == '&'.code || code == ':'.code
        || code == '?'.code || code == '-'.code || code == '+'.code) {
        index++;
        prevKind = 0;
        continue;
      }
      return false;
    }
    return true;
  }

  static function skipNonRelativeImportCall(text: String,
      openParenIndex: Int): Int {
    final len = text.length;
    var index = openParenIndex + 1;
    while (index < len && isAsciiSpace(StringTools.fastCodeAt(text, index)))
      index++;
    if (index >= len)
      return -1;
    final quote = StringTools.fastCodeAt(text, index);
    if (quote != '\''.code && quote != '"'.code)
      return -1;
    index++;
    final pkgStart = index;
    var pkgEnd = -1;
    while (index < len) {
      final ch = StringTools.fastCodeAt(text, index);
      if (ch == '\\'.code || ch == '\n'.code || ch == '\r'.code)
        return -1;
      if (ch == quote) {
        pkgEnd = index;
        index++;
        break;
      }
      index++;
    }
    if (pkgEnd <= pkgStart)
      return -1;
    final pkg = text.substr(pkgStart, pkgEnd - pkgStart);
    if (StringTools.startsWith(pkg, ".") || StringTools.startsWith(pkg, "/"))
      return -1;
    while (index < len && isAsciiSpace(StringTools.fastCodeAt(text, index)))
      index++;
    if (index >= len || StringTools.fastCodeAt(text, index) != ')'.code)
      return -1;
    return index + 1;
  }

  static inline function isTsIdentStart(code: Int): Bool {
    return (code >= 'a'.code && code <= 'z'.code)
      || (code >= 'A'.code && code <= 'Z'.code) || code == '_'.code;
  }

  static inline function isTsIdentPart(code: Int): Bool {
    return isTsIdentStart(code) || (code >= '0'.code && code <= '9'.code)
      || code == '$'.code;
  }

  static function isScopeIndependentTsOperatorKeyword(word: String): Bool {
    return switch word {
      case "typeof" | "keyof" | "new":
        true;
      default:
        false;
    };
  }

  static function isScopeIndependentTsBuiltinType(word: String): Bool {
    return switch word {
      case "string" | "number" | "boolean" | "symbol" | "bigint" | "void" |
        "never" | "unknown" | "any" | "null" | "undefined" | "object" |
        "true" | "false" | "globalThis" | "Readonly" | "Partial" |
        "Required" | "Pick" | "Omit" | "Record" | "Exclude" | "Extract" |
        "NonNullable" | "Parameters" | "ConstructorParameters" |
        "ReturnType" | "InstanceType" | "Awaited" | "ReadonlyArray" |
        "ReadonlyMap" | "ReadonlySet" | "Array" | "Map" | "Set" | "WeakMap" |
        "WeakSet" | "Promise" | "PromiseLike" | "ArrayLike" | "Date" |
        "RegExp" | "Error" | "Function" | "Uint8Array" | "ArrayBuffer" |
        "ArrayBufferView" | "DataView" | "PropertyKey" | "Iterable" |
        "IterableIterator" | "AsyncIterable" | "AsyncIterableIterator" |
        "AsyncIterator" | "Iterator" | "IteratorResult":
        true;
      default:
        false;
    };
  }

  static function isNonReflexiveOverride(text: String): Bool {
    if (text == "this")
      return true;
    if (!StringTools.startsWith(text, "unique") || text.length <= 6)
      return false;
    if (!isAsciiSpace(StringTools.fastCodeAt(text, 6)))
      return false;
    return StringTools.trim(text.substr(6)) == "symbol";
  }

  static function collectOverridePlaceholderUses(template: String,
      paramCount: Int): Null<Array<{
      index: Int,
      safelyDelimited: Bool
    }>> {
    final uses = new Array<{index: Int, safelyDelimited: Bool}>();
    var i = 0;
    while (i < template.length) {
      final idx = template.indexOf("$", i);
      if (idx == -1)
        break;
      if (idx + 1 < template.length
        && StringTools.fastCodeAt(template, idx + 1) == '$'.code) {
        i = idx + 2;
        continue;
      }
      var j = idx + 1;
      while (j < template.length) {
        final c = StringTools.fastCodeAt(template, j);
        if (c < '0'.code || c > '9'.code)
          break;
        j++;
      }
      if (j == idx + 1) {
        i = idx + 1;
        continue;
      }
      final n = Std.parseInt(template.substr(idx + 1, j - (idx + 1)));
      if (n == null || n < 0 || n >= paramCount)
        return null;
      final leftDelim = prevNonSpaceChar(template, idx);
      final rightDelim = nextNonSpaceChar(template, j);
      final delimited = isSafePlaceholderLeftDelim(leftDelim)
        && isSafePlaceholderRightDelim(rightDelim);
      var existing: Null<{index: Int, safelyDelimited: Bool}> = null;
      for (entry in uses)
        if (entry.index == n) {
          existing = entry;
          break;
        }
      if (existing != null)
        existing.safelyDelimited = existing.safelyDelimited && delimited;
      else
        uses.push({index: n, safelyDelimited: delimited});
      i = j;
    }
    return uses;
    }

  static function prevNonSpaceChar(text: String, beforeIndex: Int): Int {
    var cursor = beforeIndex - 1;
    while (cursor >= 0) {
      final ch = StringTools.fastCodeAt(text, cursor);
      if (!isAsciiSpace(ch))
        return ch;
      cursor--;
    }
    return -1;
  }

  static function nextNonSpaceChar(text: String, fromIndex: Int): Int {
    var cursor = fromIndex;
    while (cursor < text.length) {
      final ch = StringTools.fastCodeAt(text, cursor);
      if (!isAsciiSpace(ch))
        return ch;
      cursor++;
    }
    return -1;
  }

  static inline function isSafePlaceholderLeftDelim(code: Int): Bool {
    return code == '<'.code
      || code == '('.code
      || code == '['.code
      || code == ','.code
      || code == ':'.code;
  }

  static inline function isSafePlaceholderRightDelim(code: Int): Bool {
    return code == '>'.code
      || code == ')'.code
      || code == ']'.code
      || code == ','.code
      || code == ';'.code
      || code == '}'.code;
  }

  /**
   * Reports whether `TypeEmitter` can print `type` as a compound TypeScript
   * union, intersection, or function type that would bind asymmetrically when
   * substituted unparenthesized into a `@:ts.type` template such as `$0[]`.
   */
  static function isCompoundTemplateArgType(type: Type, depth: Int): Bool {
    if (depth > MAX_TYPE_DEPTH)
      return true;
    final nullish = NullishContract.classifyType(type);
    if (nullish.haxeAllowsNull || nullish.explicitUndefined)
      return true;
    final shell = resolveProjectionShell(type, depth);
    if (shell == null)
      return true;
    if (unionMembersOf(shell) != null || hasTypeOverrideShell(shell))
      return true;
    return switch shell {
      case TFun(_, _):
        true;
      case TInst(clRef, _): final cl = clRef.get(); hasBaseTypeOverride(cl) || TypeUtil.nativeName(cl.meta) == "RegExp" || cl.name == "RegExpMatch";
      case TAbstract(abRef, params):
        if (isClosedEnumAbstractRef(abRef)) true else {
          final ab = abRef.get();
          if (hasBaseTypeOverride(ab))
            true
          else if (isTransparentPlainAbstract(ab))
            isCompoundTemplateArgType(TypeTools.applyTypeParameters(ab.type,
              ab.params, params),
              depth
              + 1)
          else
            false;
        }
      case TType(defRef, params):
        final def = defRef.get();
        if (hasBaseTypeOverride(def) || def.name == "RegExpMatch") true else
          isCompoundTemplateArgType(TypeTools.applyTypeParameters(def.type,
            def.params, params),
          depth
          + 1);
      default:
        false;
    };
  }

  static function isClosedEnumAbstractRef(abRef: Ref<AbstractType>): Bool {
    final path = abRef.toString();
    if (path == "Int" || path == "Float" || path == "Bool"
      || path == "Void" || path == "Null"
      || path == "haxe.extern.EitherType" || path == "js.lib.Symbol")
      return false;
    final cache = genClosedEnumAbstract;
    if (cache != null && isUniqueAbstractPath(path)) {
      final cached = cache.get(path);
      if (cached != null)
        return cached;
      final value = isClosedEnumAbstract(abRef.get());
      cache.set(path, value);
      return value;
    }
    final ab = abRef.get();
    if (cache != null) {
      final key = declarationCacheKey(ab);
      final cached = cache.get(key);
      if (cached != null)
        return cached;
      final value = isClosedEnumAbstract(ab);
      cache.set(key, value);
      return value;
    }
    return isClosedEnumAbstract(ab);
  }

  static function isClosedEnumAbstract(ab: AbstractType): Bool {
    if (!ab.meta.has(':enum'))
      return false;
    if (SignatureCache.getEnumAbstractTsType(ab) != null)
      return true;
    return genes.dts.TypeEmitter.enumAbstractLiteralUnion(ab) != null;
  }

  static function isTransparentPlainAbstract(ab: AbstractType): Bool {
    return !ab.meta.has(":coreType")
      && !(ab.pack.length == 0 && ab.name == "Null")
      && !hasBaseTypeOverride(ab)
      && !isClosedEnumAbstract(ab)
      && !(ab.module == "genes.ts.Undefinable" && ab.name == "Undefinable")
      && !(ab.module == "genes.ts.Unknown" && ab.name == "Unknown");
  }

  static function isDynamicUnknownMode(): Bool {
    return Context.defined('genes.ts')
      && Context.defined('genes.ts.dynamic_unknown');
  }

  static function isUnknownType(type: Type, depth = 0): Bool {
    if (depth > MAX_TYPE_DEPTH)
      return false;
    switch type {
      case TAbstract(abRef, []):
        final path = abRef.toString();
        if (path == "Int"
          || path == "Float"
          || path == "Bool"
          || path == "Void")
          return false;
        if (path == "genes.ts.Unknown")
          return true;
        if (depth == 0 && genUnknownType != null && isUniqueAbstractPath(path)) {
          final cached = genUnknownType.get('A:' + path);
          if (cached != null)
            return cached;
        }
      case TEnum(_, _) | TFun(_, _) | TAnonymous(_):
        return false;
      case TInst(clRef, params):
        final path = clRef.toString();
        if (isUniqueClassPath(path, params.length > 0)) {
          if (path == "String" || path == "Array")
            return false;
          final cache = genUnknownType;
          if (cache != null) {
            final key = 'I:' + path;
            final cached = cache.get(key);
            if (cached != null)
              return cached;
            final cl = clRef.get();
            final result = if (ExternTypeContract.usesImportedInstanceType(cl))
              false else {
              final overrideType = TypeUtil.stringMetadata(cl.meta,
                ":ts.type") ?? TypeUtil.stringMetadata(cl.meta, ":genes.type");
              overrideType == "unknown";
            };
            cache.set(key, result);
            return result;
          }
        }
        final cl = clRef.get();
        if (ExternTypeContract.usesImportedInstanceType(cl))
          return false;
        final overrideType = TypeUtil.stringMetadata(cl.meta,
          ":ts.type") ?? TypeUtil.stringMetadata(cl.meta, ":genes.type");
        return overrideType == "unknown";
      case TType(defRef, params):
        final def = defRef.get();
        final cache = depth == 0 && params.length == 0 ? genUnknownType : null;
        final cacheKey = cache != null ? 'T:' + declarationCacheKey(def) : null;
        if (cacheKey != null) {
          final cached = cache.get(cacheKey);
          if (cached != null)
            return cached;
        }
        final overrideType = if (isSpecialEmittedTypedef(def)) null else
          TypeUtil.stringMetadata(def.meta,
          ":ts.type") ?? TypeUtil.stringMetadata(def.meta, ":genes.type");
        final result = if (overrideType != null) overrideType == "unknown" else
          isUnknownType(TypeTools.applyTypeParameters(def.type, def.params,
            params),
          depth
          + 1);
        if (cacheKey != null)
          cache.set(cacheKey, result);
        return result;
      default:
    }
    if (NullishContract.classifyType(type).unknownBoundary)
      return true;
    return switch type {
      case TDynamic(null):
        isDynamicUnknownMode();
      case TMono(reference) if (reference.get() != null):
        isUnknownType(reference.get(), depth + 1);
      case TLazy(resolveFn):
        isUnknownType(resolveFn(), depth + 1);
      case TAbstract(abRef, params):
        final path = abRef.toString();
        if (path == "Null" && params.length == 1)
          return isUnknownType(params[0], depth + 1);
        if (path == "js.lib.Symbol" || path == "haxe.Rest"
          || path == "haxe.extern.Rest")
          return false;
        if (path == "haxe.extern.EitherType" && params.length == 2)
          return isUnknownType(params[0], depth + 1)
            || isUnknownType(params[1], depth + 1);
        final cache = depth == 0 && params.length == 0 ? genUnknownType : null;
        var cacheKey: Null<String> = null;
        if (cache != null && isUniqueAbstractPath(path)) {
          cacheKey = 'A:' + path;
          final cached = cache.get(cacheKey);
          if (cached != null)
            return cached;
        }
        final ab = abRef.get();
        if (cache != null && cacheKey == null) {
          cacheKey = 'A:' + declarationCacheKey(ab);
          final cached = cache.get(cacheKey);
          if (cached != null)
            return cached;
        }
        final overrideType = TypeUtil.stringMetadata(ab.meta,
          ":ts.type") ?? TypeUtil.stringMetadata(ab.meta, ":genes.type");
        final result = if (overrideType != null) overrideType == "unknown" else
          if (ab.meta.has(":coreType")
          || isClosedEnumAbstract(ab)) false else
            isUnknownType(TypeTools.applyTypeParameters(ab.type, ab.params,
              params),
          depth
          + 1);
        if (cacheKey != null)
          cache.set(cacheKey, result);
        result;
      default:
        false;
    };
  }

  static function unwrapDynamicIndexType(type: Type, depth = 0,
      followOverriddenTypedef = false): Null<Type> {
    if (depth > MAX_TYPE_DEPTH)
      return null;
    return switch type {
      case TDynamic(elem) if (elem != null):
        elem;
      case TMono(reference) if (reference.get() != null):
        unwrapDynamicIndexType(reference.get(), depth + 1,
          followOverriddenTypedef);
      case TLazy(resolveFn):
        unwrapDynamicIndexType(resolveFn(), depth + 1, followOverriddenTypedef);
      case TType(defRef, params):
        final def = defRef.get();
        final cache = (depth == 0 && params.length == 0
          && !followOverriddenTypedef) ? genNoDynamicIndex : null;
        final cacheKey = cache != null ? declarationCacheKey(def) : null;
        if (cacheKey != null && cache.exists(cacheKey))
          return null;
        final result = if (followOverriddenTypedef || !hasBaseTypeOverride(def))
          unwrapDynamicIndexType(TypeTools.applyTypeParameters(def.type,
            def.params, params),
          depth
          + 1, followOverriddenTypedef) else null;
        if (result == null && cacheKey != null)
          cache.set(cacheKey, true);
        result;
      case TAbstract(abRef, params):
        final path = abRef.toString();
        if (path == "Int" || path == "Float" || path == "Bool"
          || path == "Void" || path == "Null"
          || path == "haxe.extern.EitherType"
          || path == "genes.react.OneOf2" || path == "genes.react.OneOf3"
          || path == "genes.react.OneOf4" || path == "js.lib.Symbol"
          || path == "haxe.Rest" || path == "haxe.extern.Rest")
          return null;
        final ab = abRef.get();
        if (isTransparentPlainAbstract(ab))
          unwrapDynamicIndexType(TypeTools.applyTypeParameters(ab.type,
            ab.params, params),
          depth
          + 1, followOverriddenTypedef) else null;
      default:
        null;
    };
  }

  static function isAnyTarget(type: Type, depth = 0): Bool {
    if (depth > MAX_TYPE_DEPTH)
      return false;
    return switch type {
      case TDynamic(null):
        !isDynamicUnknownMode();
      case TDynamic(_):
        false;
      case TMono(reference):
        final inner = reference.get();
        inner == null ? true : isAnyTarget(inner, depth + 1);
      case TLazy(resolveFn):
        isAnyTarget(resolveFn(), depth + 1);
      case TInst(clRef, params):
        final path = clRef.toString();
        if (isUniqueClassPath(path, params.length > 0)) {
          if (path == "String" || path == "Array")
            return false;
          final cache = genAnyTarget;
          if (cache != null) {
            final key = 'I:' + path;
            final cached = cache.get(key);
            if (cached != null)
              return cached;
            final cl = clRef.get();
            final overrideType = TypeUtil.stringMetadata(cl.meta,
              ":ts.type") ?? TypeUtil.stringMetadata(cl.meta, ":genes.type");
            final result = if (overrideType != null) overrideType == "any" else
              cl.name.indexOf('<') > -1
              || (cl.module != null
                && StringTools.startsWith(cl.module, 'haxe.macro'));
            cache.set(key, result);
            return result;
          }
        }
        final cl = clRef.get();
        final overrideType = TypeUtil.stringMetadata(cl.meta,
          ":ts.type") ?? TypeUtil.stringMetadata(cl.meta, ":genes.type");
        if (overrideType != null) overrideType == "any" else
          cl.name.indexOf('<') > -1
          || (cl.module != null
            && StringTools.startsWith(cl.module, 'haxe.macro'));
      case TEnum(etRef, _):
        final path = etRef.toString();
        if (isUniqueEnumPath(path)) StringTools.startsWith(path,
          'haxe.macro.') else {
          final et = etRef.get();
          et.module != null && StringTools.startsWith(et.module, 'haxe.macro')
          ;
        };
      case TType(defRef, params):
        final def = defRef.get();
        final cache = depth == 0 && params.length == 0 ? genAnyTarget : null;
        final cacheKey = cache != null ? 'T:' + declarationCacheKey(def) : null;
        if (cacheKey != null) {
          final cached = cache.get(cacheKey);
          if (cached != null)
            return cached;
        }
        final overrideType = TypeUtil.stringMetadata(def.meta,
          ":ts.type") ?? TypeUtil.stringMetadata(def.meta, ":genes.type");
        final result = if (overrideType != null) overrideType == "any" else
          isAnyTarget(TypeTools.applyTypeParameters(def.type, def.params,
            params),
          depth
          + 1);
        if (cacheKey != null)
          cache.set(cacheKey, result);
        result;
      case TAbstract(abRef, params):
        final path = abRef.toString();
        if (path == "Int" || path == "Float" || path == "Bool"
          || path == "Void" || path == "js.lib.Symbol"
          || path == "haxe.Rest" || path == "haxe.extern.Rest")
          return false;
        if (path == "Null" && params.length == 1)
          return isAnyTarget(params[0], depth + 1);
        if (path == "haxe.extern.EitherType" && params.length == 2)
          return isAnyTarget(params[0], depth + 1)
            || isAnyTarget(params[1], depth + 1);
        final cache = depth == 0 && params.length == 0 ? genAnyTarget : null;
        var cacheKey: Null<String> = null;
        if (cache != null && isUniqueAbstractPath(path)) {
          cacheKey = 'A:' + path;
          final cached = cache.get(cacheKey);
          if (cached != null)
            return cached;
        }
        final ab = abRef.get();
        if (cache != null && cacheKey == null) {
          cacheKey = 'A:' + declarationCacheKey(ab);
          final cached = cache.get(cacheKey);
          if (cached != null)
            return cached;
        }
        final overrideType = TypeUtil.stringMetadata(ab.meta,
          ":ts.type") ?? TypeUtil.stringMetadata(ab.meta, ":genes.type");
        final result = if (overrideType != null) overrideType == "any" else
          if (ab.meta.has(":coreType")) true else if (isClosedEnumAbstract(ab))
            false else isAnyTarget(TypeTools.applyTypeParameters(ab.type,
            ab.params, params), depth
          + 1);
        if (cacheKey != null)
          cache.set(cacheKey, result);
        result;
      case TAnonymous(anonRef):
        for (field in anonRef.get().fields)
          if (StringTools.startsWith(field.name, "__")
            || StringTools.startsWith(field.name, "_hx_"))
            return true;
        false;
      default:
        false;
    };
  }

  /**
   * Plans an assignment to an opaque callback slot on a JavaScript host extern.
   *
   * The left side must be a stable local field such as `reader.onerror`.
   * TypeScript permits that entity name in a type query (`typeof
   * reader.onerror`) without evaluating `reader` again. Restricting the rule to
   * exact `js.*` native extern ownership and Haxe's opaque Function constraint
   * keeps ordinary user properties and concrete callback signatures out.
   *
   * A local has two relevant types here. Its declaration records every value
   * the binding may hold, while one typed occurrence may be retagged after
   * Haxe inlines a call. Both must already exclude null: a non-null assertion
   * is legal in value code (`reader!.onerror`) but cannot appear in the bare
   * entity name required by a TypeScript type query.
   */
  function planHostCallbackBridge(parent: TypedExpr, target: TypedExpr,
      value: TypedExpr): Bool {
    final source = erasedCastSource(value);
    if (!source.expr.match(TFunction(_)))
      return false;
    return switch target.expr {
      case TField(receiver = {expr: TLocal(_)}, FInstance(owner, _, field)):
        if (isNativeJavaScriptHostExtern(owner.get())
          && isOpaqueHaxeFunction(field.get().type)
          && isBareTypeQueryReceiver(receiver)
          && !hasAuthoredTypeOverride(field.get())) {
          hostCallbackBridges.set(parent,
            new TsHostCallbackBridge(parent, target, source));
          true;
        } else false;
      default:
        false;
    }
  }

  static function isNativeJavaScriptHostExtern(owner: ClassType): Bool {
    return
      owner.isExtern // `@:native` can rewrite `ClassType.pack` to the runtime path. The
      // canonical Haxe module remains the stable source identity.
      && StringTools.startsWith(owner.module, "js.")
      && owner.meta.has(":native")
      && !owner.meta.has(":jsRequire");
  }

  static function isOpaqueHaxeFunction(type: Type): Bool {
    return switch resolveBoundaryShell(type) {
      case TAbstract(reference, _): final abstractType = reference.get(); abstractType.module == "haxe.Constraints" && abstractType.name == "Function";
      default:
        false;
    }
  }

  static function isBareTypeQueryReceiver(receiver: TypedExpr): Bool {
    return switch receiver.expr {
      case TLocal(variable): isBareTypeQueryReceiverType(receiver.t) && isBareTypeQueryReceiverType(variable.t);
      default:
        false;
    }
  }

  static function isBareTypeQueryReceiverType(type: Type): Bool {
    final contract = NullishContract.forType(type);
    return !contract.emittedAllowsNull
      && !contract.preservesUndefined
      && !contract.unknownBoundary
      && !contract.dynamicBoundary;
  }

  static function hasAuthoredTypeOverride(field: ClassField): Bool {
    return field.meta.has(":ts.type") || field.meta.has(":genes.type");
  }

  /**
   * Recognizes Haxe's lowered typed-catch guard from compiler identities.
   *
   * Why: `js.Boot.__instanceof` returns only `Bool` in its TypeScript surface,
   * so TypeScript cannot narrow the checked value. Haxe nevertheless emits the
   * helper after unwrapping a caught value and uses its true branch as the
   * authority for the typed catch variable.
   *
   * What/How: require the exact `js.Boot.__instanceof` field, an exact local
   * previously initialized by `haxe.Exception.caught(...).unwrap()`, and a
   * class or enum type expression. Printed helper names, arbitrary Boolean
   * predicates, and ordinary dynamic locals do not qualify.
   */
  function opaqueRuntimeGuard(condition: TypedExpr): Null<{
    raw: TVar,
    target: Type
  }> {
    return switch erasedCastSource(condition).expr {
      case TCall(callee, [rawExpression, targetExpression]):
        final moduleType = runtimeGuardTarget(targetExpression);
        switch erasedCastSource(rawExpression).expr {
          case TLocal(raw):
            if (isBootInstanceof(callee)
              && exceptionUnwrapLocals.exists(raw.id) && moduleType != null) {
                raw: raw,
                target: DependencyPlan.moduleTypeToType(moduleType)
              } else null;
          default:
            null;
        }
      default:
        null;
    }
  }

  /**
   * Extracts only the class/enum value passed as a runtime guard target.
   *
   * Haxe casts that type expression to `Dynamic` because
   * `Boot.__instanceof` accepts a dynamic second argument. Unwrapping is safe
   * only after proving the innermost expression is still an exact type value;
   * this helper must never be reused to erase ordinary value casts.
   */
  static function runtimeGuardTarget(expression: TypedExpr): Null<ModuleType> {
    return switch expression.expr {
      case TTypeExpr(moduleType = TClassDecl(_) | TEnumDecl(_)):
        moduleType;
      case TCast(inner, _) | TParenthesis(inner) | TMeta(_, inner):
        runtimeGuardTarget(inner);
      default:
        null;
    }
  }

  static function isBootInstanceof(callee: TypedExpr): Bool {
    switch erasedCastSource(callee).expr {
      case TField(_, FStatic(owner, field)):
        final ownerType = owner.get();
        final fieldName = field.get().name;
        return ownerType.module == "js.Boot" && ownerType.name == "Boot"
          && fieldName == "__instanceof";
      default:
        return false;
    }
  }

  public static function isExceptionCaughtUnwrap(expression: TypedExpr): Bool {
    return switch erasedCastSource(expression).expr {
      case TCall(unwrapCallee, []) if (isExceptionUnwrapCallee(unwrapCallee)):
        true;
      default:
        false;
    }
  }

  static function isExceptionUnwrapCallee(callee: TypedExpr): Bool {
    return switch erasedCastSource(callee).expr {
      case TField(receiver,
        FInstance(_, _, field) | FStatic(_, field) | FAnon(field)): isExceptionCaughtCall(receiver) && TypeUtil.classFieldName(field.get()) == "unwrap";
      default:
        false;
    }
  }

  static function isExceptionCaughtCall(expression: TypedExpr): Bool {
    return switch erasedCastSource(expression).expr {
      case TCall(caughtCallee, [_]):
        switch erasedCastSource(caughtCallee).expr {
          case TField(_, FStatic(ownerRef, fieldRef))
            if (fieldRef.toString() == "caught"
              && ownerRef.toString() == "haxe.Exception"
              && ownerRef.get().module == "haxe.Exception"
              && ownerRef.get().name == "Exception"
              && fieldRef.get().name == "caught"):
            true;
          default:
            false;
        }
      default:
        false;
    }
  }

  /**
   * Plans only Haxe's immediate lowered binding in the guard's true branch.
   *
   * Why: walking arbitrary later statements would require a complete
   * side-effect analysis. A closure can capture and replace the guarded local,
   * then be called before a later binding without exposing a direct assignment
   * at that call site. Treating the later binding as still guarded would hide a
   * real strict-TypeScript error behind an unsound assertion.
   *
   * What/How: Haxe's typed-catch lowering places the typed local first in the
   * successful branch. Follow only transparent block/metadata wrappers to that
   * first expression, require the exact guarded raw local and target type, and
   * stop. User-authored statements, nested functions, writes, calls, and
   * branches before a binding therefore fail closed.
   */
  function planImmediateRuntimeGuardedBinding(expression: TypedExpr,
      raw: TVar, target: Type, guardPos: Position): Void {
    switch expression.expr {
      case TVar(variable, initializer):
        if (initializer != null) {
          final source = runtimeGuardedSource(initializer, raw);
          if (source != null
            && compareBoundaryTypes(variable.t, target) == Identical) {
            final bridge = new TsRuntimeGuardBridge(source, target, guardPos);
            runtimeGuardBridges.set(initializer, bridge);
            runtimeGuardDecisions.push(bridge);
          }
        }
      case TBlock(expressions):
        if (expressions.length > 0)
          planImmediateRuntimeGuardedBinding(expressions[0], raw, target,
            guardPos);
      case TParenthesis(inner) | TMeta(_, inner):
        planImmediateRuntimeGuardedBinding(inner, raw, target, guardPos);
      default:
    }
  }

  /**
   * Returns the guarded raw local beneath Haxe's typed-catch cast.
   *
   * The cast is compiler-authored evidence about the catch variable, but
   * emitting it directly does not help TypeScript because the source remains
   * broad. This unwrapping is confined to the already-proved guard branch and
   * requires the exact guarded `TVar`; arbitrary casts never enter the plan.
   */
  static function runtimeGuardedSource(expression: TypedExpr,
      raw: TVar): Null<TypedExpr> {
    return switch expression.expr {
      case TLocal(candidate) if (candidate.id == raw.id):
        expression;
      case TCast(inner, _) | TParenthesis(inner) | TMeta(_, inner):
        runtimeGuardedSource(inner, raw);
      default:
        null;
    }
  }

  function planConstructor(expression: TypedExpr, arguments: Array<TypedExpr>,
      formal: Null<Array<{
      name: String,
      opt: Bool,
      t: Type
    }>>): Void {
    if (formal == null)
      return;
    final bridges = new Array<TsCallArgumentBridge>();
    final count = arguments.length < formal.length ? arguments.length : formal.length;
    for (index in 0...count) {
      final source = erasedCastSource(arguments[index]);
      if (compareBoundaryTypes(formal[index].t, source.t) == NullabilityOnly
        && !isTypeScriptAcceptedTopLevelWidening(formal[index].t, source.t)
        && !isKnownNonNull(arguments[index])
        && !isPresentOverrideEntry(arguments[index], source, formal[index].t)) {
        bridges.push(new TsCallArgumentBridge(index, source, formal[index].t));
      }
    }
    if (bridges.length == 0)
      return;
    final decision = new TsConstructorDecision(expression,
      [for (argument in formal) argument.t], bridges);
    constructors.set(expression, decision);
    constructorDecisions.push(decision);
    }

  function isKnownNonNull(source: TypedExpr): Bool {
    if (narrowingPlan == null)
      return false;
    if (narrowingPlan.isKnownNonNull(source)
      || narrowingPlan.isKnownNonNullConditional(source)
      || narrowingPlan.isKnownNonNullConditionalRead(source))
      return true;
    final unwrapped = erasedCastSource(source);
    if (unwrapped != source
      && (narrowingPlan.isKnownNonNull(unwrapped)
        || narrowingPlan.isKnownNonNullConditionalRead(unwrapped)))
      return true;
    return switch unwrapped.expr {
      case TIf(_, thenExpr, elseExpr) if (elseExpr != null): isBranchKnownNonNull(thenExpr) && isBranchKnownNonNull(elseExpr);
      default:
        false;
    };
  }

  function isBranchKnownNonNull(branch: TypedExpr): Bool {
    final unwrapped = erasedCastSource(branch);
    return !NullishContract.forType(unwrapped.t).haxeAllowsNull
      || isKnownNonNull(branch);
  }

  /**
   * Returns true when TypeScript already accepts this outer widening without
   * a `Register.unsafeCast`.
   *
   * Supported widenings:
   * - `T` assigns directly to `T | null` (`Null<T>`), and adding another outer
   *   Haxe `Null<...>` wrapper does not add a new TypeScript union member;
   * - `Undefinable<T>` emits `T | undefined`, which accepts a value only when
   *   that value is already accepted into `T` (and does not drop `null`);
   * - `unknown` (`genes.ts.Unknown`, `@:ts.type("unknown")`, or `Dynamic`
   *   under `-D genes.ts.dynamic_unknown`) accepts every TypeScript value,
   *   including `null`, `undefined`, and `T | null`;
   * - when `allowJsxUnion` is true, closed `@:genes.jsxUnion` abstracts whose
   *   `@:ts.type` prints the exact union `$0 | $1 | ...` accept any value
   *   already accepted into one of their union arms.
   *
   * Abstract types carrying `@:ts.type` or `@:genes.type` are never peeled to
   * their backing primitive on either side; `@:enum` abstracts inside a
   * `@:genes.jsxUnion` arm also require exact abstract identity (while direct
   * outer `Null<EnumAbstract>` keeps `compareBoundaryTypes` because Haxe folds
   * inline enum-abstract literals like `ReviewState.Approved` to `String`
   * constants inside `TCast(..., null)`). Non-null named record `TType` shells
   * are preserved when stripping outer `Null<...>` wrappers so `[TType, TType]`
   * matching works.
   *
   * Nested generic changes are different: `Box<T>` may not assign to
   * `Box<T | null>` when `Box` both accepts and returns `T`.
   */
  public static function isTypeScriptAcceptedTopLevelWidening(expected: Type,
      actual: Type, depth = 0, allowJsxUnion = true): Bool {
    if (depth > MAX_TYPE_DEPTH)
      return false;
    final expectedNullish = NullishContract.forType(expected);
    final actualNullish = NullishContract.forType(actual);
    if (expectedNullish.unknownBoundary || isUnknownType(expected))
      return true;
    if (actualNullish.preservesUndefined && !expectedNullish.preservesUndefined)
      return false;

    final expectedPromiseValue = TypeUtil.jsPromiseValueType(expected);
    final actualPromiseValue = TypeUtil.jsPromiseValueType(actual);
    if (expectedPromiseValue != null
      && actualPromiseValue != null
      && isTypeScriptAcceptedTopLevelWidening(expectedPromiseValue,
        actualPromiseValue, depth + 1, allowJsxUnion))
      return true;

    final expectedStripped = stripOuterNullShell(expected);
    final actualStripped = stripOuterNullShell(actual);
    final expectedShell = expectedStripped.inner;
    final actualShell = actualStripped.inner;
    if (expectedShell == null || actualShell == null)
      return false;
    final expectedHadNull = expectedStripped.hadNull;
    final actualHadNull = actualStripped.hadNull;

    final expectedResolved = resolve(expectedShell);
    final actualResolved = resolve(actualShell);
    if (expectedResolved == null || actualResolved == null)
      return false;

    final expectedUndefinable = undefinableInner(expectedResolved);
    if (expectedUndefinable != null) {
      if (actualHadNull && !expectedHadNull && !expectedNullish.haxeAllowsNull)
        return false;
      final actualUndefinable = undefinableInner(actualResolved);
      final candidate = if (actualUndefinable != null) {
        actualUndefinable;
      } else if (actualHadNull && !expectedHadNull) {
        actual;
      } else {
        actualShell;
      }
      return matchesWideningPayload(expectedUndefinable, candidate)
        || isTypeScriptAcceptedTopLevelWidening(expectedUndefinable,
          candidate, depth + 1, allowJsxUnion);
    }

    if (expectedHadNull && matchesWideningPayload(expectedShell, actualShell))
      return true;

    // Closed `@:genes.jsxUnion` abstracts whose `@:ts.type` prints the exact
    // union of their type parameters (`$0 | $1 | ...`) accept their own
    // members directly in TypeScript without a `Register.unsafeCast`.
    final unionMembers = allowJsxUnion ? jsxUnionMembers(expectedResolved) : null;
    if (unionMembers != null) {
      final candidate = actualHadNull
        && !expectedHadNull ? actual : actualShell;
      if (matchesWideningPayload(expectedShell, candidate))
        return true;
      final actualNeedsExact = hasAbstractTypeOverride(candidate)
        || hasAbstractTypeOverride(actualShell);
      for (member in unionMembers) {
        final memberResolved = resolve(member);
        if (memberResolved != null && jsxUnionMembers(memberResolved) != null) {
          if (isTypeScriptAcceptedTopLevelWidening(member, candidate,
            depth + 1, allowJsxUnion))
            return true;
          continue;
        }
        if (actualNeedsExact || hasAbstractTypeOverride(member)
          || isEnumAbstract(member)) {
          if (compareExactTypes(member, candidate))
            return true;
          if (!actualHadNull
            && (peelNullThroughTypedefs(member) != null
              || (memberResolved != null
                && undefinableInner(memberResolved) != null))
            && isTypeScriptAcceptedTopLevelWidening(member, candidate,
              depth + 1, allowJsxUnion))
            return true;
          continue;
        }
        if (matchesWideningPayload(member, candidate)
          || isTypeScriptAcceptedTopLevelWidening(member, candidate,
            depth + 1, allowJsxUnion))
          return true;
      }
      return false;
    }
    return false;
  }

  static function peelNullThroughTypedefs(type: Type, depth = 0): Null<Type> {
    if (depth > MAX_TYPE_DEPTH)
      return null;
    final shell = resolveBoundaryShell(type);
    if (shell == null)
      return null;
    final direct = nullableInner(shell);
    if (direct != null)
      return direct;
    return switch shell {
      case TType(ref, params):
        peelNullThroughTypedefs(TypeTools.applyTypeParameters(ref.get().type,
          ref.get().params, params),
          depth
          + 1);
      default:
        null;
    };
  }

  static function stripOuterNullShell(type: Type): {
    final inner: Null<Type>;
    final hadNull: Bool;
  } {
    var current = resolveBoundaryShell(type);
    var hadNull = false;
    var depth = 0;
    while (current != null && depth <= MAX_TYPE_DEPTH) {
      final unwrapped = peelNullThroughTypedefs(current);
      if (unwrapped == null)
        break;
      hadNull = true;
      current = resolveBoundaryShell(unwrapped);
      depth++;
    }
    return {inner: current, hadNull: hadNull};
  }

  static function undefinableInner(type: Type): Null<Type> {
    return switch type {
      case TAbstract(reference, [inner])
        if (reference.get().module == "genes.ts.Undefinable"
          && reference.get().name == "Undefinable"):
        inner;
      default:
        null;
    };
  }

  static function hasAbstractTypeOverride(type: Type): Bool {
    final resolved = resolveExact(type);
    if (resolved == null)
      return false;
    return switch resolved {
      case TAbstract(reference, _): final meta = reference.get()
          .meta; meta.has(":ts.type") || meta.has(":genes.type");
      default:
        false;
    };
  }

  static function isEnumAbstract(type: Type): Bool {
    final resolved = resolveExact(type);
    if (resolved == null)
      return false;
    return switch resolved {
      case TAbstract(reference, _):
        reference.get().meta.has(":enum");
      default:
        false;
    };
  }

  static function matchesWideningPayload(expected: Type, actual: Type): Bool {
    if (hasAbstractTypeOverride(expected) || hasAbstractTypeOverride(actual))
      return compareExactTypes(expected, actual);
    return compareBoundaryTypes(expected, actual) == Identical;
  }

  static function isExactUnionTypeOverride(meta: MetaAccess, arity: Int): Bool {
    if (arity <= 0)
      return false;
    final template = TypeUtil.stringMetadata(meta,
      ":ts.type") ?? TypeUtil.stringMetadata(meta, ":genes.type");
    if (template == null)
      return false;
    final parts = [for (index in 0...arity) '$' + index];
    return template == parts.join(" | ");
  }

  static function jsxUnionMembers(type: Type): Null<Array<Type>> {
    return switch type {
      case TAbstract(reference, parameters):
        if (parameters.length == 0)
          return null;
        final path = reference.toString();
        if (path == "Null"
          || path == "haxe.Rest"
          || path == "haxe.extern.Rest"
          || path == "haxe.ds.ReadOnlyArray"
          || path == "genes.react.DependencyList"
          || path == "genes.ts.Undefinable")
          return null;
        final cache = genExactUnionOverride;
        if (cache != null && isUniqueAbstractPath(path)) {
          final key = 'A:' + path + ':' + parameters.length;
          final cached = cache.get(key);
          if (cached != null)
            return cached ? parameters : null;
          final declaration = reference.get();
          final matched = declaration.meta.has(":genes.jsxUnion")
            && isExactUnionTypeOverride(declaration.meta, parameters.length);
          cache.set(key, matched);
          return matched ? parameters : null;
        }
        final declaration = reference.get();
        if (cache != null) {
          final key = 'A:'
            + declarationCacheKey(declaration)
            + ':'
            + parameters.length;
          final cached = cache.get(key);
          if (cached != null)
            return cached ? parameters : null;
          final matched = declaration.meta.has(":genes.jsxUnion")
            && isExactUnionTypeOverride(declaration.meta, parameters.length);
          cache.set(key, matched);
          return matched ? parameters : null;
        }
        (declaration.meta.has(":genes.jsxUnion")
          && isExactUnionTypeOverride(declaration.meta,
            parameters.length)) ? parameters : null;
      case TInst(reference, parameters):
        if (parameters.length == 0)
          return null;
        final path = reference.toString();
        if (isUniqueClassPath(path, true)) {
          if (path == "Array")
            return null;
          final cache = genExactUnionOverride;
          if (cache != null) {
            final key = 'I:' + path + ':' + parameters.length;
            final cached = cache.get(key);
            if (cached != null)
              return cached ? parameters : null;
            final declaration = reference.get();
            final matched = declaration.meta.has(":genes.jsxUnion")
              && isExactUnionTypeOverride(declaration.meta, parameters.length);
            cache.set(key, matched);
            return matched ? parameters : null;
          }
        }
        final declaration = reference.get();
        final cache = genExactUnionOverride;
        if (cache != null) {
          final key = 'I:'
            + declarationCacheKey(declaration)
            + ':'
            + parameters.length;
          final cached = cache.get(key);
          if (cached != null)
            return cached ? parameters : null;
          final matched = declaration.meta.has(":genes.jsxUnion")
            && isExactUnionTypeOverride(declaration.meta, parameters.length);
          cache.set(key, matched);
          return matched ? parameters : null;
        }
        (declaration.meta.has(":genes.jsxUnion")
          && isExactUnionTypeOverride(declaration.meta,
            parameters.length)) ? parameters : null;
      default:
        null;
    }
  }

  /**
   * Fail-closed non-erasing structural and nominal equality for non-null
   * `Promise.resolve` value arguments (including inline anonymous records,
   * typedef aliases, extended typedefs, and object literals with omitted
   * `@:optional` fields).
   *
   * Unlike `compareBoundaryTypes`, this relation never projects closed
   * `@:enum abstract` literal unions or `@:ts.type` / `@:genes.type` types to
   * their underlying Haxe representation, including inside generic parameters
   * and transparent typedef alias chains.
   */
  public static function matchesSameShape(expected: Type, actual: Type,
      allowOmittedOptional: Bool, depth: Int, ?expectedOwner: DefType,
      ?expectedPath: String, ?actualOwner: DefType, ?actualPath: String): Bool {
    if (depth > MAX_TYPE_DEPTH)
      return false;

    final expectedShell = resolveProjectionShell(expected);
    final actualShell = resolveProjectionShell(actual);
    if (expectedShell == null || actualShell == null)
      return false;

    final expectedShellNull = nullableInner(expectedShell);
    final actualShellNull = nullableInner(actualShell);
    if (expectedShellNull != null || actualShellNull != null) {
      if (expectedShellNull == null || actualShellNull == null)
        return false;
      return matchesSameShape(expectedShellNull, actualShellNull, false,
        depth + 1, expectedOwner, expectedPath, actualOwner, actualPath);
    }

    switch [expectedShell, actualShell] {
      case [TType(expectedRef,
        expectedParameters), TType(actualRef, actualParameters)]
        if (sameBaseIdentity(expectedRef.get(), actualRef.get())):
        return matchesSameShapeParameters(expectedParameters,
          actualParameters, depth + 1);
      case [
        TAbstract(expectedRef, expectedParameters),
        TAbstract(actualRef, actualParameters)
      ] if (sameBaseIdentity(expectedRef.get(), actualRef.get())):
        return matchesSameShapeParameters(expectedParameters,
          actualParameters, depth + 1);
      default:
    }

    if (sameExplicitTypeOverride(expectedShell, actualShell, depth, null, true))
      return true;

    if (hasSpecialShellProjection(expectedShell)
      || hasSpecialShellProjection(actualShell))
      return false;

    final directExpectedOwner = extractTypedefOwner(expected);
    final effExpectedOwner = directExpectedOwner != null ? directExpectedOwner : expectedOwner;
    final effExpectedPath = directExpectedOwner != null ? '' : (expectedPath ?? '');
    final directActualOwner = extractTypedefOwner(actual);
    final effActualOwner = directActualOwner != null ? directActualOwner : actualOwner;
    final effActualPath = directActualOwner != null ? '' : (actualPath ?? '');
    final expectedResolved = resolve(expectedShell);
    final actualResolved = resolve(actualShell);
    if (expectedResolved == null || actualResolved == null)
      return false;

    final expectedNull = nullableInner(expectedResolved);
    final actualNull = nullableInner(actualResolved);
    if (expectedNull != null || actualNull != null) {
      if (expectedNull == null || actualNull == null)
        return false;
      return matchesSameShape(expectedNull, actualNull, false, depth + 1,
        effExpectedOwner, effExpectedPath, effActualOwner, effActualPath);
    }

    return switch [expectedResolved, actualResolved] {
      case [TAnonymous(expectedRef), TAnonymous(actualRef)]:
        final expectedAnon = expectedRef.get();
        final actualAnon = actualRef.get();
        if (!isClosedStructuralAnonymous(expectedAnon.status)
          || !isClosedStructuralAnonymous(actualAnon.status))
          return false;
        final actualByName = new Map<String, ClassField>();
        for (field in actualAnon.fields)
          actualByName.set(field.name, field);
        var matchedActual = 0;
        for (expectedField in expectedAnon.fields) {
          if (hasAuthoredTypeOverride(expectedField))
            return false;
          final expectedContract = NullishContract.forField(expectedField);
          final actualField = actualByName.get(expectedField.name);
          if (actualField == null) {
            if (!allowOmittedOptional || !expectedContract.mayBeOmitted)
              return false;
            continue;
          }
          matchedActual++;
          if (hasAuthoredTypeOverride(actualField))
            return false;
          if (!allowOmittedOptional
            && TypeUtil.classFieldName(expectedField) != TypeUtil.classFieldName(actualField))
            return false;
          final actualContract = NullishContract.forField(actualField);
          if (expectedContract.unknownBoundary != actualContract.unknownBoundary
            || expectedContract.dynamicBoundary != actualContract.dynamicBoundary)
            return false;
          if (!allowOmittedOptional) {
            if (expectedContract.mayBeOmitted != actualContract.mayBeOmitted
              || expectedContract.emittedAllowsNull != actualContract.emittedAllowsNull
              || expectedContract.explicitUndefined != actualContract.explicitUndefined
              || expectedContract.normalizeNullWriteToUndefined != actualContract.normalizeNullWriteToUndefined
              || expectedContract.normalizeUndefinedReadToNull != actualContract.normalizeUndefinedReadToNull)
              return false;
          } else {
            if (expectedContract.normalizeNullWriteToUndefined
              && actualContract.haxeAllowsNull)
              return false;
            if (expectedContract.explicitUndefined != actualContract.explicitUndefined)
              return false;
          }
          var expectedFieldType = expectedContract.emittedType;
          var actualFieldType = actualContract.emittedType;
          final expectedFieldPath = joinAnonPath(effExpectedPath,
            expectedField.name);
          final actualFieldPath = joinAnonPath(effActualPath, actualField.name);
          if (Context.defined('genes.ts')) {
            final expectedCachedTs = SignatureCache.getAnonFieldTsType(expectedField.pos,
              effExpectedOwner, expectedFieldPath);
            final actualCachedTs = SignatureCache.getAnonFieldTsType(actualField.pos,
              effActualOwner, actualFieldPath);
            if (expectedCachedTs != actualCachedTs)
              return false;
            final expectedCachedSource = SignatureCache.getAnonFieldSourceType(expectedField.pos,
              effExpectedOwner, expectedFieldPath);
            if (expectedCachedSource != null) {
              expectedFieldType = (expectedContract.normalizeNullWriteToUndefined
                || expectedContract.explicitUndefined) ? NullishContract.stripHaxeNull(expectedCachedSource) : expectedCachedSource;
            }
            final actualCachedSource = SignatureCache.getAnonFieldSourceType(actualField.pos,
              effActualOwner, actualFieldPath);
            if (actualCachedSource != null) {
              actualFieldType = (actualContract.normalizeNullWriteToUndefined
                || actualContract.explicitUndefined) ? NullishContract.stripHaxeNull(actualCachedSource) : actualCachedSource;
            }
          }
          if (!matchesSameShape(expectedFieldType, actualFieldType, false,
            depth + 1, effExpectedOwner, expectedFieldPath, effActualOwner,
            actualFieldPath)) {
            if (allowOmittedOptional && expectedContract.mayBeOmitted) {
              final expectedFieldShell = resolveBoundaryShell(expectedFieldType);
              final expectedFieldInner = expectedFieldShell == null ? null : nullableInner(expectedFieldShell);
              if (expectedFieldInner == null
                || !matchesSameShape(expectedFieldInner, actualFieldType,
                  false, depth + 1, effExpectedOwner, expectedFieldPath,
                  effActualOwner, actualFieldPath))
                return false;
            } else {
              return false;
            }
          }
        }
        matchedActual == actualAnon.fields.length;
      case [TInst(expectedRef,
        expectedParameters), TInst(actualRef, actualParameters)]:
        if (sameClassIdentity(expectedRef,
          actualRef)) matchesSameShapeParameters(expectedParameters,
            actualParameters, depth + 1) else {
          final projected = projectClassParameters(actualRef,
            actualParameters, expectedRef, new ObjectMap(), depth + 1);
          projected != null && matchesSameShapeParameters(expectedParameters,
            projected, depth + 1)
          ;
        }
      case [TEnum(expectedRef,
        expectedParameters), TEnum(actualRef, actualParameters)]
        if (sameBaseIdentity(expectedRef.get(), actualRef.get())):
        matchesSameShapeParameters(expectedParameters, actualParameters,
          depth + 1);
      case [
        TAbstract(expectedRef, expectedParameters),
        TAbstract(actualRef, actualParameters)
      ] if (sameBaseIdentity(expectedRef.get(), actualRef.get())):
        matchesSameShapeParameters(expectedParameters, actualParameters,
          depth + 1);
      case [TAbstract(expectedRef, expectedParameters), _]
        if (isTransparentPlainAbstract(expectedRef.get())):
        matchesSameShape(TypeTools.applyTypeParameters(expectedRef.get().type,
          expectedRef.get().params, expectedParameters),
          actualResolved, false, depth
          + 1);
      case [_, TAbstract(actualRef, actualParameters)]
        if (isTransparentPlainAbstract(actualRef.get())):
        matchesSameShape(expectedResolved,
          TypeTools.applyTypeParameters(actualRef.get().type,
            actualRef.get().params, actualParameters),
          false, depth + 1);
      case [TFun(expectedArgs, expectedRet), TFun(actualArgs, actualRet)]
        if (expectedArgs.length == actualArgs.length):
        var allMatch = matchesSameShape(expectedRet, actualRet, false,
          depth + 1);
        if (allMatch) {
          for (index in 0...expectedArgs.length) {
            if (expectedArgs[index].opt != actualArgs[index].opt
              || !matchesSameShape(expectedArgs[index].t, actualArgs[index].t,
                false, depth + 1)) {
              allMatch = false;
              break;
            }
          }
        }
        allMatch;
      default:
        false;
    };
  }

  static function matchesSameShapeParameters(expected: Array<Type>,
      actual: Array<Type>, depth: Int): Bool {
    if (expected.length != actual.length)
      return false;
    for (index in 0...expected.length)
      if (!matchesSameShape(expected[index], actual[index], false, depth + 1))
        return false;
    return true;
  }

  public static function isLiteralBearingSource(expression: TypedExpr): Bool {
    return switch expression.expr {
      case TParenthesis(inner) | TMeta(_, inner) | TCast(inner, null):
        isLiteralBearingSource(inner);
      case TConst(TString(_) | TInt(_) | TFloat(_) | TBool(_)) |
        TObjectDecl(_) | TArrayDecl(_):
        true;
      case TIf(_, thenExpr, elseExpr): isLiteralBearingSource(thenExpr) || (elseExpr != null
          && isLiteralBearingSource(elseExpr));
      case TBlock(values): values.length > 0 && isLiteralBearingSource(values[values.length
          - 1]);
      default:
        false;
    };
  }

  public static function containsLiteralSensitiveTarget(type: Type,
      depth: Int, ?typedefOwner: DefType, ?fieldPath: String): Bool {
    if (depth > MAX_TYPE_DEPTH)
      return true;
    return switch type {
      case TLazy(resolve):
        containsLiteralSensitiveTarget(resolve(), depth + 1, typedefOwner,
          fieldPath);
      case TMono(reference): final inner = reference.get(); inner != null && containsLiteralSensitiveTarget(inner,
          depth
          + 1, typedefOwner, fieldPath);
      case TType(defRef, params):
        final def = defRef.get();
        if (hasBaseTypeOverride(def))
          return true;
        final sourceBody = SignatureCache.getTypedefSourceType(def, params);
        if (sourceBody != null
          && containsLiteralSensitiveTarget(sourceBody, depth + 1, def, ''))
          return true;
        for (param in params)
          if (containsLiteralSensitiveTarget(param, depth + 1, typedefOwner,
            fieldPath))
            return true;
        containsLiteralSensitiveTarget(TypeTools.applyTypeParameters(def.type,
          def.params, params),
          depth
          + 1, def, '');
      case TAbstract(abRef, params):
        final ab = abRef.get();
        if (hasBaseTypeOverride(ab) || isClosedEnumAbstract(ab))
          return true;
        for (param in params)
          if (containsLiteralSensitiveTarget(param, depth + 1, typedefOwner,
            fieldPath))
            return true;
        if (!ab.meta.has(":coreType")
          && !(ab.pack.length == 0 && ab.name == "Null"))
          containsLiteralSensitiveTarget(TypeTools.applyTypeParameters(ab.type,
            ab.params, params),
            depth
            + 1, typedefOwner, fieldPath); else false;
      case TAnonymous(anonRef):
        var found = false;
        for (field in anonRef.get().fields) {
          if (hasAuthoredTypeOverride(field)) {
            found = true;
            break;
          }
          final nextPath = joinAnonPath(fieldPath, field.name);
          if (Context.defined('genes.ts')) {
            if (SignatureCache.getAnonFieldTsType(field.pos, typedefOwner,
              nextPath) != null) {
              found = true;
              break;
            }
            final cachedSource = SignatureCache.getAnonFieldSourceType(field.pos,
              typedefOwner, nextPath);
            if (cachedSource != null
              && containsLiteralSensitiveTarget(cachedSource, depth + 1,
                typedefOwner, nextPath)) {
              found = true;
              break;
            }
          }
          if (containsLiteralSensitiveTarget(field.type, depth + 1,
            typedefOwner, nextPath)) {
            found = true;
            break;
          }
        }
        found;
      case TInst(_, params) | TEnum(_, params):
        var found = false;
        for (param in params)
          if (containsLiteralSensitiveTarget(param, depth + 1, typedefOwner,
            fieldPath)) {
            found = true;
            break;
          }
        found;
      case TFun(args, ret):
        var found = containsLiteralSensitiveTarget(ret, depth + 1,
          typedefOwner, fieldPath);
        if (!found) {
          for (arg in args)
            if (containsLiteralSensitiveTarget(arg.t, depth + 1, typedefOwner,
              fieldPath)) {
              found = true;
              break;
            }
        }
        found;
      case TDynamic(inner): inner != null && containsLiteralSensitiveTarget(inner,
          depth
          + 1);
    };
  }

  static function hasSpecialShellProjection(shell: Type): Bool {
    return switch shell {
      case TType(defRef, _):
        hasBaseTypeOverride(defRef.get());
      case TAbstract(abRef, _):
        final ab = abRef.get();
        hasBaseTypeOverride(ab)
        || isClosedEnumAbstract(ab)
        || (ab.module == "genes.ts.Undefinable" && ab.name == "Undefinable")
        || (ab.module == "genes.ts.Unknown" && ab.name == "Unknown");
      default:
        false;
    };
  }

  static function isClosedStructuralAnonymous(status: AnonStatus): Bool {
    return switch status {
      case AClosed | AConst | AExtend(_):
        true;
      default:
        false;
    };
  }

  static function supportsPlannedArgumentEmission(callee: TypedExpr): Bool {
    return switch erasedCastSource(callee).expr {
      case TConst(TSuper):
        false;
      case TIdent('`trace' | "__resources__" | "__new__" | "__instanceof__" | "__typeof__" | "__strict_eq__" | "__strict_neq__" | "__define_feature__" | "__feature__"):
        false;
      case TCall(_, _):
        false;
      case TField(_, FStatic(ownerRef, _))
        if (ownerRef.toString() == 'js.Syntax'
          && ownerRef.get().module == 'js.Syntax'):
        false;
      default:
        true;
    }
  }

  static function callableArguments(type: Type): Null<Array<{
    name: String,
    opt: Bool,
    t: Type
  }>> {
    return switch resolve(type) {
      case TFun(arguments, _): arguments;
      default: null;
    }
  }

  static function constructorArguments(owner: ClassType,
      parameters: Array<Type>): Null<Array<{
      name: String,
      opt: Bool,
      t: Type
    }>> {
    if (owner.constructor == null)
      return null;
    final applied = TypeTools.applyTypeParameters(owner.constructor.get()
      .type, owner.params, parameters);
    return callableArguments(applied);
    }

  static function arrayElement(type: Null<Type>): Null<Type> {
    if (type == null)
      return null;
    return switch resolve(type) {
      case TInst(reference, [element])
        if (reference.get()
          .pack.length == 0 && reference.get().name == "Array"):
        element;
      default:
        null;
    }
  }

  static function erasedCastSource(expression: TypedExpr): TypedExpr {
    return switch expression.expr {
      // A cast without an explicit target is a compiler-inserted type wrapper
      // with no runtime check. A cast with a target can perform a runtime type
      // check, so it must remain part of the emitted source expression.
      case TCast(inner, null) | TParenthesis(inner) | TMeta(_, inner):
        erasedCastSource(inner);
      default:
        expression;
    }
  }

  /**
   * Proves that every corresponding type path is identical or nullability-only.
   *
   * A "path" is a route through nested generic arguments. For example, the
   * second path in `Pair<String, Box<Null<Int>>>` reaches `Int` through the
   * pair's right argument and then the box's element argument. Every path must
   * match or differ only by a `Null` wrapper. One unrelated sibling makes the
   * whole relation incompatible.
   *
   * `Dynamic`, compiler types that have not finished resolving, function
   * variance, anonymous structures, and user-defined abstract conversions
   * fail closed: Genes records no assertion for them.
   */
  public static function compareBoundaryTypes(expected: Type, actual: Type,
      depth = 0): TsBoundaryRelation {
    if (depth > MAX_TYPE_DEPTH)
      return Incompatible;
    if (isExactSameType(expected, actual, 0))
      return Identical;

    // Preserve an exact typedef identity before following its representation.
    // This matters for values such as `haxe.PosInfos`: both sides name the same
    // source type even though its representation is an anonymous object, which
    // this deliberately narrow relation does not otherwise compare.
    final expectedShell = resolveBoundaryShell(expected);
    final actualShell = resolveBoundaryShell(actual);
    if (expectedShell == null || actualShell == null)
      return Incompatible;
    final expectedShellNull = nullableInner(expectedShell);
    final actualShellNull = nullableInner(actualShell);
    if (expectedShellNull != null || actualShellNull != null) {
      final innerRelation = compareBoundaryTypes(expectedShellNull == null ? expectedShell : expectedShellNull,
        actualShellNull == null ? actualShell : actualShellNull, depth
        + 1);
      if (innerRelation == Incompatible)
        return Incompatible;
      return expectedShellNull != null
        && actualShellNull != null ? innerRelation : NullabilityOnly;
    }
    switch [expectedShell, actualShell] {
      case [TType(expectedRef,
        expectedParameters), TType(actualRef, actualParameters)]
        if (sameBaseIdentity(expectedRef.get(), actualRef.get())):
        return compareParameters(expectedParameters, actualParameters,
          depth + 1);
      default:
    }

    final expectedResolved = resolve(expected);
    final actualResolved = resolve(actual);
    if (expectedResolved == null || actualResolved == null)
      return Incompatible;

    final expectedNull = nullableInner(expectedResolved);
    final actualNull = nullableInner(actualResolved);
    if (expectedNull != null || actualNull != null) {
      final innerRelation = compareBoundaryTypes(expectedNull == null ? expectedResolved : expectedNull,
        actualNull == null ? actualResolved : actualNull, depth
        + 1);
      if (innerRelation == Incompatible)
        return Incompatible;
      // Matching `Null` wrappers are not a difference. Only insertion or
      // removal of a wrapper contributes a nullability boundary.
      return expectedNull != null
        && actualNull != null ? innerRelation : NullabilityOnly;
    }

    return switch [expectedResolved, actualResolved] {
      case [TInst(expectedRef,
        expectedParameters), TInst(actualRef, actualParameters)]:
        if (sameClassIdentity(expectedRef,
          actualRef)) compareParameters(expectedParameters, actualParameters,
            depth + 1) else {
          final projected = projectClassParameters(actualRef,
            actualParameters, expectedRef, new ObjectMap(), depth + 1);
          projected == null ? Incompatible : compareParameters(expectedParameters,
            projected, depth
            + 1);
        }
      case [TEnum(expectedRef,
        expectedParameters), TEnum(actualRef, actualParameters)]
        if (sameBaseIdentity(expectedRef.get(), actualRef.get())):
        compareParameters(expectedParameters, actualParameters, depth + 1);
      case [
        TAbstract(expectedRef, expectedParameters),
        TAbstract(actualRef, actualParameters)
      ] if (sameBaseIdentity(expectedRef.get(), actualRef.get())):
        compareParameters(expectedParameters, actualParameters, depth + 1);
      case [TAbstract(expectedRef, expectedParameters), _]
        if (!expectedRef.get().meta.has(":coreType")):
        // TypeEmitter projects an ordinary Haxe abstract through this exact
        // representation type. Comparing that representation is not approval
        // for an arbitrary @:from/@:to conversion.
        compareBoundaryTypes(TypeTools.applyTypeParameters(expectedRef.get()
          .type, expectedRef.get().params, expectedParameters),
          actualResolved, depth
          + 1);
      case [_, TAbstract(actualRef, actualParameters)]
        if (!actualRef.get().meta.has(":coreType")):
        compareBoundaryTypes(expectedResolved,
          TypeTools.applyTypeParameters(actualRef.get().type,
            actualRef.get().params, actualParameters),
          depth + 1);
      case [TFun(expectedArguments,
        expectedResult), TFun(actualArguments, actualResult)]:
        if (expectedArguments.length != actualArguments.length)
          Incompatible else {
          var relation: TsBoundaryRelation = Identical;
          for (index in 0...expectedArguments.length) {
            if (expectedArguments[index].opt != actualArguments[index].opt) {
              relation = Incompatible;
              break;
            }
            final argumentRelation = compareBoundaryTypes(expectedArguments[index].t,
              actualArguments[index].t, depth
              + 1);
            // Function variance is deliberately unsupported. Only exact
            // function siblings can participate inside another nominal type.
            if (argumentRelation != Identical) {
              relation = Incompatible;
              break;
            }
          }
          if (relation == Incompatible)
            Incompatible
          else
            compareBoundaryTypes(expectedResult, actualResult,
              depth + 1) == Identical ? Identical : Incompatible;
        }
      default:
        Incompatible;
    };
  }

  /**
   * Compares literal compiler type structure without boundary projections.
   *
   * Typedefs, resolved monomorphs, and lazy shells are transparent aliases.
   * Classes, enums, abstracts, and type parameters must retain the same typed
   * declaration identity, and every callable slot must match recursively.
   */
  public static function compareExactTypes(expected: Type, actual: Type,
      depth = 0): Bool {
    if (depth > MAX_TYPE_DEPTH)
      return false;
    final expectedResolved = resolveExact(expected);
    final actualResolved = resolveExact(actual);
    if (expectedResolved == null || actualResolved == null)
      return false;

    return switch [expectedResolved, actualResolved] {
      case [TInst(expectedRef,
        expectedParameters), TInst(actualRef, actualParameters)]: sameClassIdentity(expectedRef,
          actualRef) && exactParameters(expectedParameters, actualParameters,
          depth + 1);
      case [TEnum(expectedRef,
        expectedParameters), TEnum(actualRef, actualParameters)]: sameBaseIdentity(expectedRef.get(),
          actualRef.get()) && exactParameters(expectedParameters,
          actualParameters, depth + 1);
      case [
        TAbstract(expectedRef, expectedParameters),
        TAbstract(actualRef, actualParameters)
      ]: sameBaseIdentity(expectedRef.get(),
        actualRef.get()) && exactParameters(expectedParameters,
          actualParameters, depth + 1);
      case [TFun(expectedArguments,
        expectedResult), TFun(actualArguments, actualResult)]:
        if (expectedArguments.length != actualArguments.length) false else {
          var identical = true;
          for (index in 0...expectedArguments.length) {
            if (expectedArguments[index].opt != actualArguments[index].opt
              || !compareExactTypes(expectedArguments[index].t,
                actualArguments[index].t, depth + 1)) {
              identical = false;
              break;
            }
          }
          identical && compareExactTypes(expectedResult, actualResult,
            depth + 1)
          ;
        }
      default:
        false;
    };
  }

  static function exactParameters(expected: Array<Type>, actual: Array<Type>,
      depth: Int): Bool {
    if (expected.length != actual.length)
      return false;
    for (index in 0...expected.length)
      if (!compareExactTypes(expected[index], actual[index], depth + 1))
        return false;
    return true;
  }

  static function compareParameters(expected: Array<Type>,
      actual: Array<Type>, depth: Int): TsBoundaryRelation {
    if (expected.length != actual.length)
      return Incompatible;
    var sawNullability = false;
    for (index in 0...expected.length) {
      switch compareBoundaryTypes(expected[index], actual[index], depth + 1) {
        case Identical:
        case NullabilityOnly:
          sawNullability = true;
        case Incompatible:
          return Incompatible;
      }
    }
    return sawNullability ? NullabilityOnly : Identical;
  }

  static function projectClassParameters(actualRef: Ref<ClassType>,
      actualParameters: Array<Type>, expectedRef: Ref<ClassType>,
      seen: ObjectMap<ClassType, Bool>, depth: Int): Null<Array<Type>> {
    if (depth > MAX_TYPE_DEPTH)
      return null;
    final actual = actualRef.get();
    if (seen.exists(actual))
      return null;
    seen.set(actual, true);

    if (actual.superClass != null) {
      final relation = actual.superClass;
      final parameters = [
        for (parameter in relation.params)
          TypeTools.applyTypeParameters(parameter, actual.params,
            actualParameters)
      ];
      if (sameClassIdentity(relation.t, expectedRef))
        return parameters;
      final projected = projectClassParameters(relation.t, parameters,
        expectedRef, seen, depth + 1);
      if (projected != null)
        return projected;
    }

    for (relation in actual.interfaces) {
      final parameters = [
        for (parameter in relation.params)
          TypeTools.applyTypeParameters(parameter, actual.params,
            actualParameters)
      ];
      if (sameClassIdentity(relation.t, expectedRef))
        return parameters;
      final projected = projectClassParameters(relation.t, parameters,
        expectedRef, seen, depth + 1);
      if (projected != null)
        return projected;
    }
    return null;
  }

  static function resolve(type: Type): Null<Type> {
    return switch type {
      case TType(_, _) | TLazy(_):
        resolve(Context.follow(type));
      case TMono(reference):
        reference.get() == null ? null : resolve(reference.get());
      case TDynamic(_):
        null;
      default:
        type;
    }
  }

  /** Follows aliases but preserves nominal and abstract declarations. */
  static function resolveExact(type: Type): Null<Type> {
    return switch type {
      case TType(_, _) | TLazy(_):
        resolveExact(Context.follow(type));
      case TMono(reference):
        reference.get() == null ? null : resolveExact(reference.get());
      case TDynamic(_):
        null;
      default:
        type;
    }
  }

  /** Follows compiler wrappers without erasing a named typedef. */
  static function resolveBoundaryShell(type: Type): Null<Type> {
    return switch type {
      case TLazy(resolve):
        resolveBoundaryShell(resolve());
      case TMono(reference):
        reference.get() == null ? null : resolveBoundaryShell(reference.get());
      case TDynamic(_):
        null;
      default:
        type;
    }
  }

  static function nullableInner(type: Type): Null<Type> {
    return switch type {
      case TAbstract(reference, [inner]) if (reference.toString() == "Null"):
        inner;
      default:
        null;
    }
  }

  static function sameClassIdentity(left: Ref<ClassType>,
      right: Ref<ClassType>): Bool {
    if (left == right)
      return true;
    final leftPath = left.toString();
    if (leftPath == right.toString() && isUniqueClassPath(leftPath, false))
      return true;
    final leftType = left.get();
    final rightType = right.get();
    if (!sameBaseIdentity(leftType, rightType)) {
      if (hasBaseTypeOverride(leftType) || hasBaseTypeOverride(rightType))
        return false;
      final leftHost = genes.TypeAccessor.hostGlobalName(leftType);
      return leftHost != null
        && leftHost == genes.TypeAccessor.hostGlobalName(rightType);
    }
    if ((leftType.meta.has(":native") || rightType.meta.has(":native"))
      && !sameDeclarationPos(leftType.pos, rightType.pos))
      return false;
    if (!leftType.kind.match(KTypeParameter(_))
      && !rightType.kind.match(KTypeParameter(_)))
      return true;
    return typeParameterIdentity(TInst(left,
      [])) == typeParameterIdentity(TInst(right, []));
  }

  static function sameDeclarationPos(left: Position, right: Position): Bool {
    final lp = Context.getPosInfos(left);
    final rp = Context.getPosInfos(right);
    return lp.file == rp.file && lp.min == rp.min && lp.max == rp.max;
  }

  static function sameDeclarationIdentity(left: BaseType,
      right: BaseType): Bool {
    if (!sameBaseIdentity(left, right))
      return false;
    if (left.isPrivate != right.isPrivate)
      return false;
    if (left.meta.has(":native") || right.meta.has(":native"))
      return sameDeclarationPos(left.pos, right.pos);
    return true;
  }

  /**
   * Builds a collision-free generation-local key for a declaration.
   *
   * Includes `module`, `pack`, and `name`, and appends source position for
   * private or `@:native`-renamed declarations so sibling-module private types
   * and same-module `@:native` twins never alias in caches.
   */
  public static function declarationCacheKey(base: BaseType): String {
    final key = base.module + '#' + base.pack.join('.') + '.' + base.name;
    if (base.isPrivate || base.meta.has(":native")) {
      final p = Context.getPosInfos(base.pos);
      return key + '@' + p.file + ':' + p.min + ':' + p.max;
    }
    return key;
  }

  static function sameBaseIdentity(left: BaseType, right: BaseType): Bool {
    return left.module == right.module && left.name == right.name;
  }

  /**
   * Correlates Haxe's re-encoded views of one generic type parameter.
   *
   * Why: superclass/interface substitution can expose the same logical
   * parameter through different `Ref<ClassType>` wrapper objects. Comparing
   * those wrappers physically loses checked conversions such as `T` to
   * `Null<T>`. What: the parameter's typed owner spelling and complete source
   * range form a request-local correlation key. How: this key never leaves the
   * immutable per-module plan and never identifies ordinary declarations or
   * survives a compiler-server request. The source range is a bounded Haxe
   * macro-API fallback here, not a general declaration-identity policy.
   */
  public static function typeParameterIdentity(type: Type): Null<String> {
    return switch resolve(type) {
      case TInst(reference, [])
        if (reference.get().kind.match(KTypeParameter(_))):
        final parameter = reference.get();
        final position = Context.getPosInfos(parameter.pos);
        ''
        + parameter.module
        + ':'
        + parameter.name
        + ':'
        + position.file
        + ':'
        + position.min
        + ':'
        + position.max;
      default:
        null;
    }
  }
}

private class TsAssignabilityState {
  static inline final MAX_KEY_DEPTH = 16;
  static inline final MAX_KEY_NODES = 64;

  public var steps = 0;
  public var tainted = false;
  public final active = new Map<String, Bool>();
  public final memo = new Map<String, Bool>();

  var anonIds: Null<ObjectMap<AnonType, Int>> = null;
  var nextAnonId = 0;
  var monoIds: Null<ObjectMap<Ref<Null<Type>>, Int>> = null;
  var nextMonoId = 0;

  public function new() {}

  public function pairKey(expected: Type, actual: Type): Null<String> {
    final buf = new StringBuf();
    final budget = {remaining: MAX_KEY_NODES};
    if (!writeTypeKey(expected, buf, 0, budget))
      return null;
    buf.add('<=');
    if (!writeTypeKey(actual, buf, 0, budget))
      return null;
    return buf.toString();
  }

  function writeTypeKey(type: Type, buf: StringBuf, depth: Int,
      budget: {remaining: Int}): Bool {
    if (depth > MAX_KEY_DEPTH || --budget.remaining < 0)
      return false;
    return switch type {
      case TLazy(f):
        writeTypeKey(f(), buf, depth + 1, budget);
      case TMono(r):
        final v = r.get();
        if (v == null) {
          if (monoIds == null)
            monoIds = new ObjectMap();
          var id = monoIds.get(r);
          if (id == null) {
            id = ++nextMonoId;
            monoIds.set(r, id);
          }
          buf.add('M:');
          buf.add(id);
          true;
        } else {
          writeTypeKey(v, buf, depth + 1, budget);
        }
      case TDynamic(null):
        buf.add('D');
        true;
      case TDynamic(elem):
        buf.add('D<');
        final ok = writeTypeKey(elem, buf, depth + 1, budget);
        buf.add('>');
        ok;
      case TAbstract(ref, params):
        final path = ref.toString();
        buf.add('A:');
        if (TsBoundaryPlanBuilder.isUniqueAbstractPath(path))
          buf.add(path);
        else
          buf.add(TsBoundaryPlanBuilder.declarationCacheKey(ref.get()));
        writeParamKeys(params, buf, depth + 1, budget);
      case TType(ref, params):
        buf.add('T:');
        buf.add(TsBoundaryPlanBuilder.declarationCacheKey(ref.get()));
        writeParamKeys(params, buf, depth + 1, budget);
      case TEnum(ref, params):
        final path = ref.toString();
        buf.add('E:');
        if (TsBoundaryPlanBuilder.isUniqueEnumPath(path))
          buf.add(path);
        else
          buf.add(TsBoundaryPlanBuilder.declarationCacheKey(ref.get()));
        writeParamKeys(params, buf, depth + 1, budget);
      case TInst(ref, params):
        final path = ref.toString();
        if (TsBoundaryPlanBuilder.isUniqueClassPath(path, params.length > 0)) {
          buf.add('C:');
          buf.add(path);
          return writeParamKeys(params, buf, depth + 1, budget);
        }
        final cl = ref.get();
        if (params.length == 0 && cl.kind.match(KTypeParameter(_))) {
          final paramId = TsBoundaryPlanBuilder.typeParameterIdentity(type);
          if (paramId != null) {
            buf.add('P:');
            buf.add(paramId);
            return true;
          }
        }
        buf.add('C:');
        buf.add(TsBoundaryPlanBuilder.declarationCacheKey(cl));
        writeParamKeys(params, buf, depth + 1, budget);
      case TAnonymous(ref):
        final anon = ref.get();
        if (anonIds == null)
          anonIds = new ObjectMap();
        var id = anonIds.get(anon);
        if (id == null) {
          id = ++nextAnonId;
          anonIds.set(anon, id);
        }
        buf.add('N:');
        buf.add(id);
        true;
      case TFun(args, ret):
        buf.add('F(');
        for (i in 0...args.length) {
          if (i > 0)
            buf.add(',');
          if (args[i].opt)
            buf.add('?');
          if (!writeTypeKey(args[i].t, buf, depth + 1, budget))
            return false;
        }
        buf.add(')->');
        writeTypeKey(ret, buf, depth + 1, budget);
    };
  }

  function writeParamKeys(params: Array<Type>, buf: StringBuf, depth: Int,
      budget: {
      remaining: Int
    }): Bool {
    if (params.length == 0)
      return true;
    buf.add('<');
    for (i in 0...params.length) {
      if (i > 0)
        buf.add(',');
      if (!writeTypeKey(params[i], buf, depth, budget))
        return false;
    }
    buf.add('>');
    return true;
    }
}
#end
