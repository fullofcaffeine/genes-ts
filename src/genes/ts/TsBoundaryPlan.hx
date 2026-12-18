package genes.ts;

#if macro
import genes.Module;
import genes.NullishContract;
import genes.LocalBindingPlan;
import genes.util.TypeUtil;
import haxe.ds.ObjectMap;
import haxe.macro.Context;
import haxe.macro.Expr.Position;
import haxe.macro.Type;
import haxe.macro.TypeTools;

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
  var WritableArrayCast = "writable-array-cast";
}

/**
 * How the output states a cast that makes a read-only array writable.
 *
 * `Direct` prints `(values as string[])`. TypeScript accepts it when one type
 * fits the other, as `string[]` fits `readonly string[]`. `ThroughUnknown`
 * prints `(page as unknown as WritablePage)`, which TypeScript always accepts.
 * Both forms disappear from the JavaScript.
 */
enum TsWritableArrayCast {
  Direct;
  ThroughUnknown;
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
  public final pos: Position;

  public function new(parent: TypedExpr, site: TsBoundarySite,
      source: TypedExpr, target: Type) {
    this.parent = parent;
    this.site = site;
    this.source = source;
    this.target = target;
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

  public function new(index: Int, source: TypedExpr, target: Type) {
    this.index = index;
    this.source = source;
    this.target = target;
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
  final hostCallbackBridges: ObjectMap<TypedExpr, TsHostCallbackBridge>;
  final runtimeGuardBridges: ObjectMap<TypedExpr, TsRuntimeGuardBridge>;
  final runtimeGuardDecisions: Array<TsRuntimeGuardBridge>;
  final runtimeByteCacheReads: ObjectMap<TypedExpr, TsRuntimeByteCacheRead>;
  final runtimeByteCacheReadDecisions: Array<TsRuntimeByteCacheRead>;
  final retaggedLocalReads: ObjectMap<TypedExpr, Bool>;
  final writableArrayCasts: ObjectMap<TypedExpr, TsWritableArrayCast>;
  final writableArrayCastDecisions: Array<TypedExpr>;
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

  /** Whether TypeScript directly accepts this outer nullish widening. */
  public static function acceptsTopLevelWidening(expected: Type,
      actual: Type): Bool {
    return TsBoundaryPlanBuilder.isTypeScriptAcceptedTopLevelWidening(expected,
      actual);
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
      hostCallbackBridges: ObjectMap<TypedExpr, TsHostCallbackBridge>,
      runtimeGuardBridges: ObjectMap<TypedExpr, TsRuntimeGuardBridge>,
      runtimeGuardDecisions: Array<TsRuntimeGuardBridge>,
      runtimeByteCacheReads: ObjectMap<TypedExpr, TsRuntimeByteCacheRead>,
      runtimeByteCacheReadDecisions: Array<TsRuntimeByteCacheRead>,
      retaggedLocalReads: ObjectMap<TypedExpr, Bool>,
      writableArrayCasts: ObjectMap<TypedExpr, TsWritableArrayCast>,
      writableArrayCastDecisions: Array<TypedExpr>,
      valueBridges: Array<TsValueBridge>) {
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
    this.hostCallbackBridges = hostCallbackBridges;
    this.runtimeGuardBridges = runtimeGuardBridges;
    this.runtimeGuardDecisions = runtimeGuardDecisions.copy();
    this.runtimeByteCacheReads = runtimeByteCacheReads;
    this.runtimeByteCacheReadDecisions = runtimeByteCacheReadDecisions.copy();
    this.retaggedLocalReads = retaggedLocalReads;
    this.writableArrayCasts = writableArrayCasts;
    this.writableArrayCastDecisions = writableArrayCastDecisions.copy();
    this.valueBridges = valueBridges.copy();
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
   * How to print this exact cast when it makes a read-only array writable, or
   * `null` for any other cast.
   *
   * Haxe adds such a cast when it inlines a `ReadOnlyArray` method or loop onto
   * the plain `Array` that the abstract wraps. An author can also write one.
   * The value is the same array, but TypeScript does not convert
   * `readonly T[]` to `T[]` without an assertion. The receiver of a read that
   * `readonly T[]` also offers, such as `values.length`, has no decision here.
   */
  public function writableArrayCast(expression: TypedExpr): Null<TsWritableArrayCast> {
    return writableArrayCasts.get(expression);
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
    for (conversion in writableArrayCastDecisions)
      result.push({
        type: conversion.t,
        pos: conversion.pos,
        rule: WritableArrayCast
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

/** Two types to compare: what a cast must give, and what it gets. */
private typedef TsTypePair = {
  final expected: Type;
  final actual: Type;
}

private class TsBoundaryPlanBuilder {
  static inline final MAX_TYPE_DEPTH = 64;

  /** The largest number of type pairs that `findsReadOnlyDrop` compares. */
  static inline final MAX_COMPARED_PAIRS = 5000;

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
  final hostCallbackBridges = new ObjectMap<TypedExpr, TsHostCallbackBridge>();
  final runtimeGuardBridges = new ObjectMap<TypedExpr, TsRuntimeGuardBridge>();
  final runtimeGuardDecisions = new Array<TsRuntimeGuardBridge>();
  final runtimeByteCacheReads = new ObjectMap<TypedExpr,
    TsRuntimeByteCacheRead>();
  final runtimeByteCacheReadDecisions = new Array<TsRuntimeByteCacheRead>();
  final retaggedLocalReads = new ObjectMap<TypedExpr, Bool>();
  final writableArrayCasts = new ObjectMap<TypedExpr, TsWritableArrayCast>();
  final writableArrayCastDecisions = new Array<TypedExpr>();

  /** Answers of `dropsReadOnlyArray`, by `typePair`. */
  final readOnlyDrops = new Map<String, Bool>();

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
  var narrowingPlan: Null<TsNarrowingPlan>;
  var localBindingPlan: Null<LocalBindingPlan>;
  var currentOwnerModule: Null<String>;
  var currentOwnerName: Null<String>;
  var currentFieldName: Null<String>;
  // Key the captured contract by the exact outer function, never by traversal
  // position. A nested callback must not inherit its enclosing method's return.
  final functionSourceReturns = new ObjectMap<TypedExpr, Type>();

  public function new() {}

  public function build(module: Module): TsBoundaryPlan {
    narrowingPlan = module.tsNarrowingPlan;
    localBindingPlan = module.localBindingPlan;
    for (member in module.members) {
      switch member {
        case MClass(classType, _, fields):
          currentOwnerModule = classType.module;
          currentOwnerName = classType.name;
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
            visit(field.expr, field.type, null);
          }
          currentFieldName = null;
          if (classType.init != null)
            visit(classType.init, classType.init.t, null);
          currentOwnerModule = null;
          currentOwnerName = null;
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
      initializerBridges, assignmentBridges, hostCallbackBridges,
      runtimeGuardBridges, runtimeGuardDecisions, runtimeByteCacheReads,
      runtimeByteCacheReadDecisions, retaggedLocalReads, writableArrayCasts,
      writableArrayCastDecisions, valueBridges);
  }

  /**
   * Walks typed values with the exact destination supplied by their parent.
   *
   * A `TypedExpr` is one expression node in Haxe's already type-checked AST.
   * This is not a lowering or rewriting pass: it preserves those original node
   * identities and records decisions only for the reviewed parent slots.
   */
  function visit(expression: Null<TypedExpr>, expected: Null<Type>,
      currentReturn: Null<Type>, ?sourceReturn: Type,
      ?sourceExpected: Type): Void {
    if (expression == null)
      return;
    switch expression.expr {
      case TLocal(variable):
        planRetaggedLocalRead(expression, variable);
      case TField(_, FEnum(_, _)):
        planEnumReference(expression, expected);
      case TEnumParameter(receiver, constructor, _):
        planEnumPayloadRead(expression, receiver, constructor);
        visit(receiver, null, currentReturn, sourceReturn);
      case TFunction(fn):
        visit(fn.expr, null, fn.t, functionSourceReturns.get(expression));
      case TReturn(value):
        if (value != null) {
          if (!planPrototypeBackedReturn(expression, value, currentReturn))
            planValueBridge(expression, ReturnValue, value, currentReturn,
              returnBridges);
          visit(value, currentReturn, currentReturn, sourceReturn,
            sourceReturn);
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
          visit(initializer, variable.t, currentReturn, sourceReturn);
        }
      case TBinop(OpAssign, left, right):
        if (!planHostCallbackBridge(expression, left, right))
          planValueBridge(expression, AssignmentRhs, right, left.t,
            assignmentBridges);
        visitWriteTarget(left, currentReturn, sourceReturn);
        visit(right, left.t, currentReturn, sourceReturn);
      case TBinop(OpAssignOp(_), left, right):
        visitWriteTarget(left, currentReturn, sourceReturn);
        visit(right, left.t, currentReturn, sourceReturn);
      case TBinop(OpEq | OpNotEq, left, right)
        if (isNullConstant(left) || isNullConstant(right)):
        genes.incremental.RequestMeasure.plannerNode();
        // A null check writes nothing, and an assertion in it would stop
        // TypeScript from narrowing the checked value.
        visit(erasedCastSource(left), null, currentReturn, sourceReturn);
        visit(erasedCastSource(right), null, currentReturn, sourceReturn);
      case TCall(callee, arguments):
        if (!planEnumCall(expression, callee, arguments, expected,
          sourceExpected))
          planCall(expression, callee, arguments);
        visit(callee, null, currentReturn, sourceReturn);
        final formal = callableArguments(callee.t);
        for (index in 0...arguments.length)
          visit(arguments[index], formal != null && index < formal.length ? formal[index].t : null,
            currentReturn, sourceReturn);
      case TNew(owner, parameters, arguments):
        final formal = constructorArguments(owner.get(), parameters);
        planConstructor(expression, arguments, formal);
        for (index in 0...arguments.length)
          visit(arguments[index], formal != null && index < formal.length ? formal[index].t : null,
            currentReturn, sourceReturn);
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
        visit(inner, expected, currentReturn, sourceReturn, sourceExpected);
      case TCast(inner, null):
        if (dropsReadOnlyArray(expression.t, inner.t)) {
          writableArrayCasts.set(expression,
            isPlainListCast(expression.t,
              printedSource(inner).t) ? Direct : ThroughUnknown);
          writableArrayCastDecisions.push(expression);
        }
        visit(inner, expected, currentReturn, sourceReturn, sourceExpected);
      case TArrayDecl(values):
        final element = arrayElement(expected);
        for (value in values)
          visit(value, element, currentReturn, sourceReturn);
      case TUnop(OpIncrement | OpDecrement, _, target):
        genes.incremental.RequestMeasure.plannerNode();
        visitWriteTarget(target, currentReturn, sourceReturn);
      case TArray(receiver, index):
        genes.incremental.RequestMeasure.plannerNode();
        visit(readReceiver(receiver), null, currentReturn, sourceReturn);
        visit(index, null, currentReturn, sourceReturn);
      case TField(receiver, field):
        planRuntimeByteCacheRead(expression, receiver, field, expected);
        visit(isReadOnlyArrayMember(TypeUtil.fieldName(field)) ? readReceiver(receiver) : receiver,
          null, currentReturn, sourceReturn);
      default:
        genes.incremental.RequestMeasure.plannerNode();
        expression.iter(child -> visit(child, null, currentReturn,
          sourceReturn));
    }
  }

  /**
   * Returns the receiver of a read as it prints.
   *
   * A read such as `values[0]` or `values.length` works on a read-only array
   * too, so a cast that only makes the list itself writable is left out. The
   * cast stays when it also changes the items, for example from
   * `ReadOnlyArray<ReadOnlyArray<T>>` to `Array<Array<T>>`, because the result
   * of the read then has another type. It also stays on an object, whose own
   * fields can have names such as `length`.
   */
  function readReceiver(receiver: TypedExpr): TypedExpr {
    final source = erasedCastSource(receiver);
    final target = listElement(receiver.t);
    final actual = listElement(source.t);
    return target != null && actual != null
      && !dropsReadOnlyArray(target, actual) ? source : receiver;
  }

  static function isNullConstant(expression: TypedExpr): Bool {
    return erasedCastSource(expression).expr.match(TConst(TNull));
  }

  /**
   * Returns the part of a cast's source that decides its TypeScript type.
   *
   * Casts inside the source do not print, except for one that makes a read-only
   * array writable.
   */
  function printedSource(expression: TypedExpr): TypedExpr {
    return switch expression.expr {
      case TParenthesis(inner) | TMeta(_, inner):
        printedSource(inner);
      case TCast(inner, null):
        dropsReadOnlyArray(expression.t,
          inner.t) ? expression : printedSource(inner);
      default:
        expression;
    }
  }

  /**
   * Visits the left side of an assignment or update.
   *
   * `values[0] = value` and `values.length = 1` write through the receiver, so
   * a cast there that makes a read-only array writable needs its assertion.
   * The same access as a read does not.
   */
  function visitWriteTarget(target: TypedExpr, currentReturn: Null<Type>,
      ?sourceReturn: Type): Void {
    switch erasedCastSource(target).expr {
      case TArray(receiver, index):
        genes.incremental.RequestMeasure.plannerNode();
        visit(receiver, null, currentReturn, sourceReturn);
        visit(index, null, currentReturn, sourceReturn);
      case TField(receiver, field):
        planRuntimeByteCacheRead(erasedCastSource(target), receiver, field,
          null);
        visit(receiver, null, currentReturn, sourceReturn);
      default:
        visit(target, null, currentReturn, sourceReturn);
    }
  }

  /** Array members that TypeScript also declares on `ReadonlyArray<T>`. */
  static function isReadOnlyArrayMember(name: String): Bool {
    return switch name {
      case 'length' | 'concat' | 'filter' | 'includes' | 'indexOf' | 'join' |
        'lastIndexOf' | 'map' | 'slice' | 'toString':
        true;
      default:
        false;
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
    final declared = NullishContract.forType(variable.t);
    final read = NullishContract.forType(expression.t);
    if (!declared.haxeAllowsNull
      || declared.preservesUndefined
      || declared.dynamicBoundary
      || read.haxeAllowsNull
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
    if (prototypeType == null
      || !compareExactTypes(target, prototypeType)
      || localBindingPlan == null
      || localBindingPlan.isReassigned(local))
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
  function planCall(call: TypedExpr, callee: TypedExpr,
      arguments: Array<TypedExpr>): Void {
    if (!supportsPlannedArgumentEmission(callee))
      return;
    final formal = callableArguments(callee.t);
    if (formal == null)
      return;

    final bridges = new Array<TsCallArgumentBridge>();
    final count = arguments.length < formal.length ? arguments.length : formal.length;
    for (index in 0...count) {
      final source = erasedCastSource(arguments[index]);
      if (compareBoundaryTypes(formal[index].t, source.t) == NullabilityOnly
        && !isTypeScriptAcceptedTopLevelWidening(formal[index].t, source.t)
        && !isKnownNonNull(arguments[index])) {
        bridges.push(new TsCallArgumentBridge(index, source, formal[index].t));
      }
    }
    if (bridges.length == 0)
      return;

    final decision = new TsCallDecision(call, callee,
      [for (argument in formal) argument.t], bridges);
    calls.set(callee, decision);
    callDecisions.push(decision);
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
      index: ObjectMap<TypedExpr, TsValueBridge>, ?key: TypedExpr): Void {
    if (target == null
      || compareBoundaryTypes(target, source.t) != NullabilityOnly
      || isTypeScriptAcceptedTopLevelWidening(target, source.t)
      || isKnownNonNull(source))
      return;
    final bridge = new TsValueBridge(parent, site, source, target);
    index.set(key == null ? parent : key, bridge);
    valueBridges.push(bridge);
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
        FInstance(_, _, field) | FStatic(_, field) | FAnon(field))
        if (TypeUtil.classFieldName(field.get()) == "unwrap"):
        isExceptionCaughtCall(receiver);
      default:
        false;
    }
  }

  static function isExceptionCaughtCall(expression: TypedExpr): Bool {
    return switch erasedCastSource(expression).expr {
      case TCall(caughtCallee, [_]):
        switch erasedCastSource(caughtCallee).expr {
          case TField(_,
            FStatic(_.get() => {module: "haxe.Exception", name: "Exception"},
              _.get() => {name: "caught"})):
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
        && !isKnownNonNull(arguments[index])) {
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
    if (narrowingPlan.isKnownNonNull(source))
      return true;
    final unwrapped = erasedCastSource(source);
    return unwrapped != source && narrowingPlan.isKnownNonNull(unwrapped);
  }

  /**
   * Returns true when TypeScript already accepts this outer absence widening.
   *
   * `T` assigns directly to `T | null`, and adding another outer Haxe
   * `Null<...>` wrapper does not add another TypeScript union member. The
   * explicit `Undefinable<T>` contract similarly emits `T | undefined`, which
   * already accepts a present `T`. Neither case needs an assertion.
   *
   * Nested generic changes are different: `Box<T>` may not assign to
   * `Box<T | null>` when `Box` both accepts and returns `T`.
   */
  public static function isTypeScriptAcceptedTopLevelWidening(expected: Type,
      actual: Type): Bool {
    final expectedNullish = NullishContract.forType(expected);
    final actualNullish = NullishContract.forType(actual);
    if (expectedNullish.preservesUndefined && !actualNullish.haxeAllowsNull)
      return true;

    // Preserve a named record before `resolve` follows its anonymous body.
    // The boundary comparator can prove the same typedef and parameters;
    // it deliberately cannot prove arbitrary anonymous structure equality.
    final expectedShell = resolveBoundaryShell(expected);
    final expectedShellInner = expectedShell == null ? null : nullableInner(expectedShell);
    if (expectedShellInner != null
      && compareBoundaryTypes(expectedShellInner, actual) == Identical)
      return true;

    var expectedInner = resolve(expected);
    var actualInner = resolve(actual);
    if (expectedInner == null || actualInner == null)
      return false;

    var expectedHadNull = false;
    while (nullableInner(expectedInner) != null) {
      expectedHadNull = true;
      expectedInner = resolve(nullableInner(expectedInner));
      if (expectedInner == null)
        return false;
    }
    while (nullableInner(actualInner) != null) {
      actualInner = resolve(nullableInner(actualInner));
      if (actualInner == null)
        return false;
    }
    return expectedHadNull
      && compareBoundaryTypes(expectedInner, actualInner) == Identical;
  }

  static function supportsPlannedArgumentEmission(callee: TypedExpr): Bool {
    return switch erasedCastSource(callee).expr {
      case TConst(TSuper):
        false;
      case TIdent('`trace' | "__resources__" | "__new__" | "__instanceof__" | "__typeof__" | "__strict_eq__" | "__strict_neq__" | "__define_feature__" | "__feature__"):
        false;
      case TCall(_, _):
        false;
      case TField(_,
        FStatic(_.get() => {module: 'js.Syntax'}, _.get() => {name: _})):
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

  /**
   * Finds `ReadOnlyArray<T>` in `actual` where `expected` has `Array<T>`.
   *
   * `compareBoundaryTypes` follows `ReadOnlyArray` to the array that it wraps,
   * so it reports the two as identical. Here the difference is the question.
   * It counts at any depth: inside a list, an object, a function, an
   * `EitherType` or a type argument, such as `Map<String, ReadOnlyArray<T>>`.
   *
   * Every cast of the program comes here, so each answer is kept.
   */
  function dropsReadOnlyArray(expected: Type, actual: Type): Bool {
    final pair = typePair(expected, actual);
    if (!readOnlyDrops.exists(pair))
      readOnlyDrops.set(pair, findsReadOnlyDrop(expected, actual));
    return readOnlyDrops.get(pair);
  }

  /**
   * Compares the two types, then their parts, then the parts of those.
   *
   * Each pair is compared once. Without that, a type with two fields of its own
   * type, such as the two branches of a tree, would double the work at each
   * level. The two limits are for a type whose own type arguments grow, such as
   * `typedef G<T> = {left: G<Array<T>>, right: G<Null<T>>}`. It has no end, and
   * every pair is new. The search goes level by level, so the limits only drop
   * the parts that are farthest away. A difference there prints no assertion,
   * and TypeScript reports it.
   */
  static function findsReadOnlyDrop(expected: Type, actual: Type): Bool {
    final seen = new Map<String, Bool>();
    var compared = 0;
    var level: Array<TsTypePair> = [{expected: expected, actual: actual}];
    for (_ in 0...MAX_TYPE_DEPTH) {
      final nextLevel = new Array<TsTypePair>();
      for (pair in level) {
        final key = typePair(pair.expected, pair.actual);
        if (seen.exists(key))
          continue;
        if (compared++ == MAX_COMPARED_PAIRS)
          return false;
        seen.set(key, true);
        final target = arrayShell(pair.expected);
        final source = arrayShell(pair.actual);
        if (target == null || source == null)
          continue;
        if (isReadOnlyArray(source) && arrayElement(target) != null)
          return true;
        for (part in matchingParts(target, source))
          nextLevel.push(part);
      }
      level = nextLevel;
    }
    return false;
  }

  /** Pairs the parts of two types: fields, arguments, results, type arguments. */
  static function matchingParts(target: Type, source: Type): Array<TsTypePair> {
    return switch [target, source] {
      case [TAnonymous(_.get() => expectedObject), TAnonymous(_.get() =>
        actualObject)]:
        final actualFields = [
          for (field in actualObject.fields)
            field.name => field.type
        ];
        [
          for (field in expectedObject.fields)
            if (actualFields.exists(field.name)) {
              expected: field.type,
              actual: actualFields.get(field.name)
            }
        ];
      case [TFun(expectedArguments,
        expectedResult), TFun(actualArguments, actualResult)]:
        // A function receives its arguments, so their direction is reversed.
        final parts: Array<TsTypePair> = [
          for (index => argument in expectedArguments)
            if (index < actualArguments.length)
              {expected: actualArguments[index].t, actual: argument.t}
        ];
        parts.concat([{expected: expectedResult, actual: actualResult}]);
      case [_, TAbstract(_, members)]
        if (isEitherType(source) && !isEitherType(target)):
        [for (member in members) {expected: target, actual: member}];
      case [TAbstract(_, members), _]
        if (isEitherType(target) && !isEitherType(source)):
        [for (member in members) {expected: member, actual: source}];
      default:
        final actualParameters = sameContainer(target,
          source) ? typeParameters(source) : [];
          [
            for (index => parameter in typeParameters(target))
              if (index < actualParameters.length) {
                expected: parameter,
                actual: actualParameters[index]
              }
          ];
    }
  }

  /** Whether two types are one class, enum or abstract, or both are lists. */
  static function sameContainer(left: Type, right: Type): Bool {
    return switch [left, right] {
      case [TInst(leftRef, _), TInst(rightRef, _)]:
        sameClassIdentity(leftRef, rightRef);
      case [TEnum(leftRef, _), TEnum(rightRef, _)]:
        sameBaseIdentity(leftRef.get(), rightRef.get());
      case [TAbstract(leftRef, _), TAbstract(rightRef, _)]:
        sameBaseIdentity(leftRef.get(), rightRef.get());
      default: listElement(left) != null && listElement(right) != null;
    }
  }

  static function typePair(expected: Type, actual: Type): String {
    return typeKey(expected) + ' from ' + typeKey(actual);
  }

  /**
   * Names a type so that two different types have different names.
   *
   * `TypeTools.toString` is almost that. But it prints only the name of a type
   * parameter, and two nested functions can both have a `T`.
   */
  static function typeKey(type: Type): String {
    var key = TypeTools.toString(type);
    function addParameters(part: Type): Void {
      switch part {
        case null: // `Dynamic` names no type for its fields.
        case TInst(_.get().kind => KTypeParameter(_), _):
          key += ' ' + typeParameterIdentity(part);
        default:
          TypeTools.iter(part, addParameters);
      }
    }
    addParameters(type);
    return key;
  }

  /**
   * Whether `expected` is `actual` with writable lists for read-only ones, and
   * with no other difference.
   *
   * Then `expected` fits `actual`, so TypeScript accepts a direct assertion. A
   * list does not fit a type parameter, even when it fits the bound.
   */
  static function isPlainListCast(expected: Type, actual: Type,
      depth = 0): Bool {
    final target = listElement(expected);
    final source = isTypeParameter(actual) ? null : listElement(actual);
    if (target == null || source == null)
      return depth > 0 && typeKey(expected) == typeKey(actual);
    return (arrayElement(arrayShell(expected)) != null
      || isReadOnlyArray(arrayShell(actual)))
      && isPlainListCast(target, source, depth + 1);
  }

  /** Returns the item type of `Array<T>` or `ReadOnlyArray<T>`. */
  static function listElement(type: Type): Null<Type> {
    final shell = arrayShell(type);
    return
      shell == null ? null : isReadOnlyArray(shell) ? typeParameters(shell)[0] : arrayElement(shell);
  }

  static function typeParameters(type: Type): Array<Type> {
    return switch type {
      case TInst(_, parameters) | TEnum(_, parameters) |
        TAbstract(_, parameters):
        parameters;
      default:
        [];
    }
  }

  /**
   * Follows a type to the form that decides how its arrays print.
   *
   * Typedefs, `Null<T>` and ordinary abstracts print as the type behind them. A
   * type parameter such as `T:ReadOnlyArray<Int>` has the arrays of its bound.
   * `ReadOnlyArray`, `EitherType`, core types and abstracts that name their own
   * TypeScript type print by themselves.
   */
  static function arrayShell(type: Type): Null<Type> {
    final resolved = resolve(type);
    if (resolved == null)
      return null;
    final inner = nullableInner(resolved);
    if (inner != null)
      return arrayShell(inner);
    return switch resolved {
      case TAbstract(_.get() => ab, parameters)
        if (!isReadOnlyArray(resolved) && !isEitherType(resolved)
          && !ab.meta.has(':coreType') && !ab.meta.has(':multiType')
          && !ab.meta.has(':ts.type') && !ab.meta.has(':genes.type')):
        arrayShell(TypeTools.applyTypeParameters(ab.type, ab.params,
          parameters));
      case TInst(_.get().kind => KTypeParameter([bound]), []):
        arrayShell(bound);
      default:
        resolved;
    }
  }

  static function isTypeParameter(type: Type): Bool {
    return switch resolve(type) {
      case null: false;
      case TInst(_.get().kind => KTypeParameter(_), _): true;
      case resolved: final inner = nullableInner(resolved); inner != null && isTypeParameter(inner);
    }
  }

  static function isReadOnlyArray(type: Type): Bool {
    return switch type {
      case TAbstract(_.get() => {pack: ["haxe", "ds"], name: "ReadOnlyArray"},
        _): true;
      default: false;
    }
  }

  static function isEitherType(type: Type): Bool {
    return switch type {
      case TAbstract(_.get() => {pack: ["haxe", "extern"], name: "EitherType"},
        _): true;
      default: false;
    }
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
      case TAbstract(reference, [inner])
        if (reference.get().pack.length == 0 && reference.get().name == "Null"):
        inner;
      default:
        null;
    }
  }

  static function sameClassIdentity(left: Ref<ClassType>,
      right: Ref<ClassType>): Bool {
    final leftType = left.get();
    final rightType = right.get();
    if (!sameBaseIdentity(leftType, rightType))
      return false;
    if (!leftType.kind.match(KTypeParameter(_))
      && !rightType.kind.match(KTypeParameter(_)))
      return true;
    return typeParameterIdentity(TInst(left,
      [])) == typeParameterIdentity(TInst(right, []));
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
  static function typeParameterIdentity(type: Type): Null<String> {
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
#end
