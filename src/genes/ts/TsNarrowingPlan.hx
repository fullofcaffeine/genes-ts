package genes.ts;

#if macro
import genes.CompilerDiagnostic;
import genes.Module;
import genes.NullishContract;
import genes.SourceMapGenerator.SourcePosition;
import genes.TypedExprMap;
import genes.util.TypeUtil;
#if genes.ts.narrowing_inventory
import haxe.ds.ObjectMap;
#end
import haxe.macro.Expr.Binop;
import haxe.macro.Context;
import haxe.macro.Type;

using haxe.macro.TypedExprTools;
using haxe.macro.Tools;

/**
 * Identifies a value whose non-null state can be tracked without guessing.
 *
 * Why
 * ----
 * The old TypeScript emitter encoded values as strings such as
 * `local:12.name`. That made invalidation depend on spelling: assigning local
 * `12` did not automatically end a fact about `local:12.name`, and a map/key
 * pair had to be split out of a formatted string again.
 *
 * What
 * ----
 * This closed enum represents only values that the current compiler can match
 * exactly: locals, `this`, primitive constants, stable field paths, and one
 * map read. It is deliberately not a general expression tree.
 *
 * How
 * ---
 * Local IDs come from Haxe's typed tree. Field and map identities retain their
 * typed parents, so changing a receiver or key can invalidate every dependent
 * fact structurally. Generated TypeScript names and source positions never
 * participate in equality.
 */
enum TsNarrowValueIdentity {
  LocalValue(id: Int);
  ThisValue;
  StaticOwnerValue(owner: String);
  StringValue(value: String);
  IntValue(value: Int);
  FloatValue(value: String);
  BoolValue(value: Bool);
  FieldValue(receiver: TsNarrowValueIdentity, field: String);
  MapReadValue(map: TsNarrowValueIdentity, key: TsNarrowValueIdentity);
}

/** Describes how one valid non-null fact entered the function-local state. */
enum TsNarrowProofKind {
  NullGuard;
  MapExistsGuard;
  MapKeyIteration;
  NarrowedInitializer;
  DefaultParameter;
  NarrowedAssignment;
}

/** Describes the exact mutation that ended a previously valid fact. */
enum TsNarrowInvalidationKind {
  ValueChanged(value: TsNarrowValueIdentity);
  MapEntryRemoved(map: TsNarrowValueIdentity, key: TsNarrowValueIdentity);

  /**
   * A removal ran on this map, but its computed key has no stable identity.
   * Any previously proved entry on this exact receiver may be the one that
   * disappeared, so all of those entry proofs end. Facts for other maps stay
   * valid; this is not a whole-program alias or call-effect assumption.
   */
  MapEntryPossiblyRemoved(map: TsNarrowValueIdentity);

  MapCleared(map: TsNarrowValueIdentity);
}

#if genes.ts.narrowing_inventory
/**
 * Classifies where one narrowing query came from during the focused test.
 *
 * Why
 * ---
 * A missing plan entry can mean two very different things: the analysis forgot
 * an original Haxe expression, or the emitter created a new wrapper after the
 * plan was built. Treating both as an ordinary false answer would hide the
 * first compiler bug.
 *
 * What/How
 * --------
 * The test-only inventory independently records the original typed source tree.
 * A query can therefore be matched to a planned source point, identified as an
 * unplanned source point, or identified as emitter-created. This enum and the
 * extra inventory do not exist in normal compiler builds.
 */
enum TsNarrowLookupProvenance {
  PlannedSourceExpression;
  MissingSourceProgramPoint;
  EmitterSynthesizedExpression;
}
#end

/**
 * A stable location in one source-ordered function walk.
 *
 * The plan uses the original `TypedExpr` object only as a private lookup handle
 * for the emitter. Diagnostics and comparisons use this value instead: the
 * function and expression ordinals are deterministic, while the source
 * position tells a reader where the decision came from.
 */
final class TsNarrowProgramPoint {
  public final functionOrdinal: Int;
  public final expressionOrdinal: Int;

  final pos: haxe.macro.Expr.Position;
  var sourceCache: Null<SourcePosition> = null;

  public var source(get, never): SourcePosition;

  public function new(functionOrdinal: Int, expressionOrdinal: Int,
      pos: haxe.macro.Expr.Position) {
    this.functionOrdinal = functionOrdinal;
    this.expressionOrdinal = expressionOrdinal;
    this.pos = pos;
  }

  function get_source(): SourcePosition {
    if (sourceCache == null)
      sourceCache = pos;
    return sourceCache;
  }

  public function describe(): String {
    final file = source.file == null ? "<generated>" : source.file;
    return file
      + ":"
      + source.line
      + ":"
      + source.column
      + " (function "
      + functionOrdinal
      + ", expression "
      + expressionOrdinal
      + ")";
  }
}

/** One non-null fact plus the source rule that introduced it. */
final class TsNarrowFact {
  public final value: TsNarrowValueIdentity;
  public final proof: TsNarrowProofKind;
  public final source: SourcePosition;

  public function new(value: TsNarrowValueIdentity, proof: TsNarrowProofKind,
      source: SourcePosition) {
    this.value = value;
    this.proof = proof;
    this.source = source;
  }
}

/** One mutation and the source location that caused it. */
final class TsNarrowInvalidation {
  public final kind: TsNarrowInvalidationKind;
  public final source: SourcePosition;

  public function new(kind: TsNarrowInvalidationKind, source: SourcePosition) {
    this.kind = kind;
    this.source = source;
  }
}

/** Connects an ended fact to the mutation that made it unsafe. */
final class TsNarrowedFactInvalidation {
  public final value: TsNarrowValueIdentity;
  public final cause: TsNarrowInvalidation;

  public function new(value: TsNarrowValueIdentity,
      cause: TsNarrowInvalidation) {
    this.value = value;
    this.cause = cause;
  }
}

/**
 * Immutable narrowing state observed before one typed expression executes.
 *
 * Printers ask only whether a precise identity is present. The retained proof
 * and invalidation records exist so shadow comparisons can explain why the
 * new plan differs from the legacy emitter at the first stable program point.
 */
final class TsNarrowDecision {
  public final point: TsNarrowProgramPoint;
  public final facts: Array<TsNarrowFact>;
  public final invalidated: Array<TsNarrowedFactInvalidation>;

  public function new(point: TsNarrowProgramPoint, facts: Array<TsNarrowFact>,
      invalidated: Array<TsNarrowedFactInvalidation>) {
    this.point = point;
    this.facts = facts;
    this.invalidated = invalidated;
  }

  public function factFor(value: TsNarrowValueIdentity): Null<TsNarrowFact> {
    for (fact in facts)
      if (TsNarrowValueIdentityTools.equals(fact.value, value))
        return fact;
    return null;
  }

  public function invalidationFor(value: TsNarrowValueIdentity): Null<TsNarrowedFactInvalidation> {
    var index = invalidated.length;
    while (index > 0) {
      index--;
      final entry = invalidated[index];
      if (TsNarrowValueIdentityTools.equals(entry.value, value))
        return entry;
    }
    return null;
  }
}

/** Structural operations for the closed narrowing identity. */
final class TsNarrowValueIdentityTools {
  public static function equals(left: TsNarrowValueIdentity,
      right: TsNarrowValueIdentity): Bool {
    return switch [left, right] {
      case [LocalValue(a), LocalValue(b)]: a == b;
      case [ThisValue, ThisValue]: true;
      case [StaticOwnerValue(a), StaticOwnerValue(b)]: a == b;
      case [StringValue(a), StringValue(b)]: a == b;
      case [IntValue(a), IntValue(b)]: a == b;
      case [FloatValue(a), FloatValue(b)]: a == b;
      case [BoolValue(a), BoolValue(b)]: a == b;
      case [FieldValue(aReceiver, aField), FieldValue(bReceiver, bField)]: aField == bField && equals(aReceiver,
          bReceiver);
      case [MapReadValue(aMap, aKey), MapReadValue(bMap, bKey)]: equals(aMap,
          bMap) && equals(aKey, bKey);
      default: false;
    }
  }

  /** True when `value` reads from, or is nested below, `changed`. */
  public static function dependsOn(value: TsNarrowValueIdentity,
      changed: TsNarrowValueIdentity): Bool {
    if (equals(value, changed))
      return true;
    return switch value {
      case FieldValue(receiver, _): dependsOn(receiver, changed);
      case MapReadValue(map, key): dependsOn(map,
          changed) || dependsOn(key, changed);
      default: false;
    }
  }

  /** Beginner-readable diagnostic spelling; never used as identity. */
  public static function describe(value: TsNarrowValueIdentity): String {
    return switch value {
      case LocalValue(id): "local #" + id;
      case ThisValue: "this";
      case StaticOwnerValue(owner): owner;
      case StringValue(value): 'string "$value"';
      case IntValue(value): "integer " + value;
      case FloatValue(value): "number " + value;
      case BoolValue(value): "boolean " + value;
      case FieldValue(receiver, field): describe(receiver) + "." + field;
      case MapReadValue(map, key):
        "map read " + describe(map) + "[" + describe(key) + "]";
    }
  }
}

/**
 * Function-local TypeScript narrowing facts derived before source is printed.
 *
 * Why
 * ----
 * A null check is useful only until the checked value changes. The old emitter
 * kept branch facts on a token-writing stack, so replacing a receiver,
 * removing a map entry, clearing a map, or crossing a loop back-edge could
 * leave a stale `!` in generated TypeScript.
 *
 * What
 * ----
 * This plan records the facts valid before each typed expression. It models
 * direct null guards, `Map.exists`, exiting branches, exact assignments,
 * `Map.remove`/`clear`, map-key iteration, pre-test versus post-test loop
 * ordering, loop mutation, and nested function boundaries. Unsupported shapes
 * simply receive no proof. Shared local mutability belongs to
 * `LocalBindingPlan`; this TypeScript-only plan owns only narrowing behavior.
 *
 * How
 * ---
 * `TsNarrowingPlanBuilder` performs one structured, source-ordered walk per
 * function. It summarizes only explicit mutations needed at loop back-edges;
 * it does not build a control-flow graph, SSA form, alias analysis, or a copy
 * of Haxe's expression tree. `NullishContract` remains the owner of null and
 * missing-value meaning. The TypeScript emitter remains the owner of `!`,
 * `?? null`, layout, and source maps.
 */
final class TsNarrowingPlan {
  final decisions: TypedExprMap<TsNarrowDecision>;
  final guaranteedNonNullConditionals: TypedExprMap<Bool>;
  final guaranteedNonNullConditionalReads: TypedExprMap<Bool>;
  #if genes.ts.narrowing_inventory
  final sourceExpressions: ObjectMap<TypedExpr, Bool>;
  #end

  public static function build(module: Module): TsNarrowingPlan {
    return new TsNarrowingPlanBuilder().build(module);
  }

  public function new(decisions: TypedExprMap<TsNarrowDecision>,
      guaranteedNonNullConditionals: TypedExprMap<Bool>,
      guaranteedNonNullConditionalReads: TypedExprMap<Bool>
      #if genes.ts.narrowing_inventory, sourceExpressions: ObjectMap<TypedExpr,
      Bool> #end) {
    this.decisions = decisions;
    this.guaranteedNonNullConditionals = guaranteedNonNullConditionals;
    this.guaranteedNonNullConditionalReads = guaranteedNonNullConditionalReads;
    #if genes.ts.narrowing_inventory
    this.sourceExpressions = sourceExpressions;
    #end
  }

  public function decisionAt(expression: TypedExpr): Null<TsNarrowDecision> {
    return decisions.get(expression);
  }

  #if genes.ts.narrowing_inventory
  /**
   * Tells the focused test whether a lookup came from typed source or emission.
   *
   * This inventory is compiled only for the focused experiment. It compares
   * the plan's independently collected source-expression set with its program
   * points, so a missing original expression is distinguishable from a small
   * wrapper created later by the emitter.
   */
  public function lookupProvenance(expression: TypedExpr): TsNarrowLookupProvenance {
    if (decisions.exists(expression))
      return PlannedSourceExpression;
    return
      sourceExpressions.exists(expression) ? MissingSourceProgramPoint : EmitterSynthesizedExpression;
  }
  #end

  public function identityForRead(expression: TypedExpr): Null<TsNarrowValueIdentity> {
    return TsNarrowingPlanBuilder.narrowedReadIdentity(expression);
  }

  public function isKnownNonNull(expression: TypedExpr): Bool {
    final decision = decisionAt(expression);
    if (decision == null)
      return
        CompilerDiagnostic.fail("[GTS-NARROW-PLAN-002] A TypeScript narrowing lookup reached an "
        + "expression without a planned program point. Every current lookup "
        + "must refer to the original typed Haxe expression.",
        expression.pos);
    final identity = identityForRead(expression);
    return identity != null && decision.factFor(identity) != null;
  }

  /**
   * Reports whether a pure conditional expression is proven non-null on both
   * branches without introducing casts or assertions.
   *
   * Why: Haxe unifies `props.syncNote == null ? fallback : props.syncNote` to
   * `Null<String>` even though every branch produces a present `String`.
   * TypeScript narrows that exact conditional naturally, so recording this
   * bounded proof lets immutable locals keep exact `string` typing while
   * mutable, dynamic, cast, union, and effectful expressions fail closed.
   */
  public function isKnownNonNullConditional(expression: TypedExpr): Bool {
    return
      guaranteedNonNullConditionals.exists(TsNarrowingPlanBuilder.unwrapNonCast(expression));
  }

  /**
   * Reports whether `expression` is a direct plain-field read proven non-null
   * by its immediately enclosing pure conditional (`obj.field == null ? ... : obj.field`
   * or `Class.field == null ? ... : Class.field`).
   */
  public function isKnownNonNullConditionalRead(expression: TypedExpr): Bool {
    return guaranteedNonNullConditionalReads.exists(expression);
  }

  /**
   * Returns whether a type is an ordinary Haxe `Null<T>` safe to narrow to `T`.
   *
   * Excludes `Undefinable`, `Unknown`, `Dynamic`, explicit `@:ts.type` /
   * `@:genes.type` projections, arbitrary `EitherType` unions, and unbound
   * monomorphs so host or union contracts fail closed.
   */
  public static function canNarrowNullishType(type: Type): Bool {
    final contract = NullishContract.forType(type);
    if (!contract.haxeAllowsNull || contract.preservesUndefined
      || contract.dynamicBoundary)
      return false;
    final stripped = NullishContract.stripHaxeNull(type);
    return !hasExplicitTypeProjection(stripped)
      && !isArbitraryUnionType(stripped) && !isUnboundMono(stripped);
  }

  public static function hasTsTypeOverride(meta: Null<MetaAccess>): Bool {
    return meta != null && (meta.has(':ts.type') || meta.has(':genes.type'));
  }

  public static function hasExplicitTypeProjection(type: Type,
      ?seen: Map<String, Bool>): Bool {
    return switch type {
      case TAbstract(ref, params):
        final path = ref.toString();
        if (path == "Int"
          || path == "Float"
          || path == "Bool"
          || path == "Void")
          return false;
        if (path == "Null" && params.length == 1)
          return hasExplicitTypeProjection(params[0], seen);
        final abs = ref.get();
        if (hasTsTypeOverride(abs.meta))
          return true;
        if (abs.pack.length == 0 && abs.name == "Null" && params.length == 1)
          return hasExplicitTypeProjection(params[0], seen);
        false;
      case TType(ref, _):
        final def = ref.get();
        if (hasTsTypeOverride(def.meta))
          return true;
        if (seen == null)
          seen = [];
        final key = def.module + "." + def.name;
        if (seen.exists(key))
          return false;
        seen.set(key, true);
        hasExplicitTypeProjection(Context.follow(type), seen);
      case TInst(ref, _): ref.toString() != "String" && hasTsTypeOverride(ref.get()
          .meta);
      case TEnum(ref, _):
        hasTsTypeOverride(ref.get().meta);
      case TMono(ref): final inner = ref.get(); inner != null && hasExplicitTypeProjection(inner,
          seen);
      case TLazy(resolve):
        hasExplicitTypeProjection(resolve(), seen);
      default:
        false;
    };
  }

  public static function isArbitraryUnionType(type: Type,
      ?seen: Map<String, Bool>): Bool {
    return switch type {
      case TAbstract(ref, params):
        final path = ref.toString();
        if (path == "haxe.extern.EitherType")
          return true;
        if (path == "Int"
          || path == "Float"
          || path == "Bool"
          || path == "Void")
          return false;
        if (path == "Null" && params.length == 1)
          return isArbitraryUnionType(params[0], seen);
        final abs = ref.get();
        if (abs.pack.length == 2
          && abs.pack[0] == "haxe"
          && abs.pack[1] == "extern"
          && abs.name == "EitherType")
          return true;
        if (abs.pack.length == 0 && abs.name == "Null" && params.length == 1)
          return isArbitraryUnionType(params[0], seen);
        false;
      case TType(ref, _):
        if (seen == null)
          seen = [];
        final def = ref.get();
        final key = def.module + "." + def.name;
        if (seen.exists(key))
          return false;
        seen.set(key, true);
        isArbitraryUnionType(Context.follow(type), seen);
      case TMono(ref): final inner = ref.get(); inner != null && isArbitraryUnionType(inner,
          seen);
      case TLazy(resolve):
        isArbitraryUnionType(resolve(), seen);
      default:
        false;
    };
  }

  public static function isUnboundMono(type: Type): Bool {
    return switch type {
      case TMono(ref): final inner = ref.get(); inner == null || isUnboundMono(inner);
      case TLazy(resolve):
        isUnboundMono(resolve());
      default:
        false;
    };
  }

  /** Returns the mutation that explains a reviewed legacy/plan mismatch. */
  public function invalidationFor(expression: TypedExpr): Null<TsNarrowedFactInvalidation> {
    final decision = decisionAt(expression);
    final identity = identityForRead(expression);
    return decision == null
      || identity == null ? null : decision.invalidationFor(identity);
  }

  /** Shared map-shape lookup used by planning and final TS spelling. */
  public static function mapValueType(type: Type,
      ?seen: Map<String, Bool>): Null<Type> {
    if (seen == null)
      seen = [];
    return switch Context.follow(type) {
      case TInst(ref, params):
        final classType = ref.get();
        final id = classType.module + "." + classType.name;
        if (seen.exists(id)) {
          null;
        } else if (classType.module == "haxe.Constraints"
          && classType.name == "IMap" && params.length >= 2) {
          params[1];
        } else {
          seen.set(id, true);
          var found: Null<Type> = null;
          for (iface in classType.interfaces) {
            final ifaceParams = [
              for (param in iface.params)
                param.applyTypeParameters(classType.params, params)
            ];
            found = mapValueType(TInst(iface.t, ifaceParams), seen);
            if (found != null)
              break;
          }
          if (found == null && classType.superClass != null) {
            final superParams = [
              for (param in classType.superClass.params)
                param.applyTypeParameters(classType.params, params)
            ];
            found = mapValueType(TInst(classType.superClass.t, superParams),
              seen);
          }
          found;
        }
      default: null;
    }
  }
}

private typedef IteratorOrigin = {
  final localId: Int;
  final map: TsNarrowValueIdentity;
}

/** Mutable builder state; snapshots are immutable once constructed (copy-on-write). */
private final class TsNarrowingState {
  public static final EMPTY_FACTS: Array<TsNarrowFact> = [];
  public static final EMPTY_INVALIDATED: Array<TsNarrowedFactInvalidation> = [];
  public static final EMPTY_ORIGINS: Array<IteratorOrigin> = [];
  public static final EMPTY_STATE = new TsNarrowingState(EMPTY_FACTS,
    EMPTY_INVALIDATED, EMPTY_ORIGINS);

  public final facts: Array<TsNarrowFact>;
  public final invalidated: Array<TsNarrowedFactInvalidation>;
  public final iteratorOrigins: Array<IteratorOrigin>;

  public function new(?facts: Array<TsNarrowFact>,
      ?invalidated: Array<TsNarrowedFactInvalidation>,
      ?iteratorOrigins: Array<IteratorOrigin>) {
    this.facts = facts == null ? EMPTY_FACTS : facts;
    this.invalidated = invalidated == null ? EMPTY_INVALIDATED : invalidated;
    this.iteratorOrigins = iteratorOrigins == null ? EMPTY_ORIGINS : iteratorOrigins;
  }

  public function copy(): TsNarrowingState {
    return new TsNarrowingState(facts.copy(), invalidated.copy(),
      iteratorOrigins.copy());
  }

  public function factFor(value: TsNarrowValueIdentity): Null<TsNarrowFact> {
    for (fact in facts)
      if (TsNarrowValueIdentityTools.equals(fact.value, value))
        return fact;
    return null;
  }

  public function addFact(fact: TsNarrowFact): TsNarrowingState {
    final next = copy();
    if (next.factFor(fact.value) == null)
      next.facts.push(fact);
    next.removeInvalidation(fact.value);
    return next;
  }

  public function addFacts(values: Array<TsNarrowFact>): TsNarrowingState {
    if (values.length == 0)
      return this;
    var next = this;
    for (fact in values)
      next = next.addFact(fact);
    return next;
  }

  /** Removes branch-only proofs before control flow rejoins. */
  public function removeFacts(values: Array<TsNarrowFact>): TsNarrowingState {
    if (values.length == 0 || facts.length == 0)
      return this;
    final next = copy();
    var index = next.facts.length;
    while (index > 0) {
      index--;
      final current = next.facts[index];
      for (removed in values)
        if (TsNarrowValueIdentityTools.equals(current.value, removed.value)) {
          next.facts.splice(index, 1);
          break;
        }
    }
    return next;
  }

  public function apply(cause: TsNarrowInvalidation): TsNarrowingState {
    if (facts.length == 0 && iteratorOrigins.length == 0)
      return this;
    final next = copy();
    final kept: Array<TsNarrowFact> = [];
    for (fact in next.facts) {
      if (invalidationAffects(cause.kind, fact.value)) {
        next.invalidated.push(new TsNarrowedFactInvalidation(fact.value,
          cause));
      } else {
        kept.push(fact);
      }
    }
    next.facts.resize(0);
    for (fact in kept)
      next.facts.push(fact);

    switch cause.kind {
      case ValueChanged(value):
        if (next.iteratorOrigins.length > 0) {
          final origins: Array<IteratorOrigin> = [];
          for (origin in next.iteratorOrigins)
            if (origin.localId != localId(value)
              && !TsNarrowValueIdentityTools.dependsOn(origin.map, value))
              origins.push(origin);
          next.iteratorOrigins.resize(0);
          for (origin in origins)
            next.iteratorOrigins.push(origin);
        }
      case MapEntryRemoved(_) | MapEntryPossiblyRemoved(_) | MapCleared(_):
    }
    return next;
  }

  public function applyAll(causes: Array<TsNarrowInvalidation>): TsNarrowingState {
    if (causes.length == 0
      || (facts.length == 0 && iteratorOrigins.length == 0))
      return this;
    var next = this;
    for (cause in causes)
      next = next.apply(cause);
    return next;
  }

  public function setIteratorOrigin(localId: Int,
      map: TsNarrowValueIdentity): TsNarrowingState {
    final next = copy();
    var index = next.iteratorOrigins.length;
    while (index > 0) {
      index--;
      if (next.iteratorOrigins[index].localId == localId)
        next.iteratorOrigins.splice(index, 1);
    }
    next.iteratorOrigins.push({localId: localId, map: map});
    return next;
  }

  public function iteratorOrigin(localId: Int): Null<TsNarrowValueIdentity> {
    for (origin in iteratorOrigins)
      if (origin.localId == localId)
        return origin.map;
    return null;
  }

  function removeInvalidation(value: TsNarrowValueIdentity): Void {
    var index = invalidated.length;
    while (index > 0) {
      index--;
      if (TsNarrowValueIdentityTools.equals(invalidated[index].value, value))
        invalidated.splice(index, 1);
    }
  }

  static function localId(value: TsNarrowValueIdentity): Int {
    return switch value {
      case LocalValue(id): id;
      default: -1;
    }
  }

  static function invalidationAffects(kind: TsNarrowInvalidationKind,
      fact: TsNarrowValueIdentity): Bool {
    return switch kind {
      case ValueChanged(value):
        TsNarrowValueIdentityTools.dependsOn(fact, value);
      case MapEntryRemoved(map, key):
        switch fact {
          case MapReadValue(factMap, factKey): TsNarrowValueIdentityTools.equals(map,
              factMap) && TsNarrowValueIdentityTools.equals(key, factKey);
          default: false;
        }
      case MapEntryPossiblyRemoved(map) | MapCleared(map):
        switch fact {
          case MapReadValue(factMap, _):
            TsNarrowValueIdentityTools.equals(map, factMap);
          default: false;
        }
    }
  }

  public static function join(left: Null<TsNarrowingState>,
      right: Null<TsNarrowingState>): Null<TsNarrowingState> {
    if (left == null)
      return right == null ? null : right.copy();
    if (right == null)
      return left.copy();

    final facts: Array<TsNarrowFact> = [];
    for (fact in left.facts)
      if (right.factFor(fact.value) != null)
        facts.push(fact);

    final invalidated = left.invalidated.copy();
    for (entry in right.invalidated) {
      var found = false;
      for (existing in invalidated)
        if (TsNarrowValueIdentityTools.equals(existing.value, entry.value)
          && sameInvalidation(existing.cause.kind, entry.cause.kind)) {
          found = true;
          break;
        }
      if (!found)
        invalidated.push(entry);
    }

    final origins: Array<IteratorOrigin> = [];
    for (leftOrigin in left.iteratorOrigins)
      for (rightOrigin in right.iteratorOrigins)
        if (leftOrigin.localId == rightOrigin.localId
          && TsNarrowValueIdentityTools.equals(leftOrigin.map,
            rightOrigin.map)) {
          origins.push(leftOrigin);
          break;
        }
    return new TsNarrowingState(facts, invalidated, origins);
  }

  static function sameInvalidation(left: TsNarrowInvalidationKind,
      right: TsNarrowInvalidationKind): Bool {
    return switch [left, right] {
      case [ValueChanged(a), ValueChanged(b)]:
        TsNarrowValueIdentityTools.equals(a, b);
      case [MapEntryRemoved(aMap, aKey), MapEntryRemoved(bMap, bKey)]: TsNarrowValueIdentityTools.equals(aMap,
          bMap) && TsNarrowValueIdentityTools.equals(aKey, bKey);
      case [MapEntryPossiblyRemoved(a), MapEntryPossiblyRemoved(b)]:
        TsNarrowValueIdentityTools.equals(a, b);
      case [MapCleared(a), MapCleared(b)]:
        TsNarrowValueIdentityTools.equals(a, b);
      default: false;
    }
  }
}

private final class TsNarrowFlow {
  public static final EMPTY_EFFECTS: Array<TsNarrowInvalidation> = [];
  public static final EMPTY_FLOW = new TsNarrowFlow(TsNarrowingState.EMPTY_STATE,
    EMPTY_EFFECTS);

  public final normal: Null<TsNarrowingState>;
  public final effects: Array<TsNarrowInvalidation>;

  public function new(normal: Null<TsNarrowingState>,
      ?effects: Array<TsNarrowInvalidation>) {
    this.normal = normal;
    this.effects = effects == null ? EMPTY_EFFECTS : effects;
  }
}

private typedef TsNarrowCondition = {
  final whenTrue: Array<TsNarrowFact>;
  final whenFalse: Array<TsNarrowFact>;
}

/** Source-ordered builder for the bounded function-local plan. */
private final class TsNarrowingPlanBuilder {
  final decisions = new TypedExprMap<TsNarrowDecision>();
  final guaranteedNonNullConditionals = new TypedExprMap<Bool>();
  final guaranteedNonNullConditionalReads = new TypedExprMap<Bool>();
  #if genes.ts.narrowing_inventory
  final sourceExpressions = new ObjectMap<TypedExpr, Bool>();
  #end
  var currentModule: Null<Module> = null;
  var localBindingPlan: Null<genes.LocalBindingPlan> = null;
  var nextFunctionOrdinal = 0;
  var functionOrdinal = -1;
  var expressionOrdinal = 0;

  public function new() {}

  inline function getLocalBindingPlan(): Null<genes.LocalBindingPlan> {
    if (localBindingPlan == null && currentModule != null)
      localBindingPlan = currentModule.localBindingPlan;
    return localBindingPlan;
  }

  public function build(module: Module): TsNarrowingPlan {
    currentModule = module;
    localBindingPlan = null;
    for (member in module.members) {
      switch member {
        case MClass(classType, _, fields):
          for (field in fields) {
            if (field.expr != null) {
              #if genes.ts.narrowing_inventory
              inventorySourceExpression(field.expr);
              #end
              analyzeMemberRoot(field.expr, field.overloads.length == 0);
            }
          }
          if (classType.init != null) {
            #if genes.ts.narrowing_inventory
            inventorySourceExpression(classType.init);
            #end
            analyzeMemberRoot(classType.init, true);
          }
        case MMain(expression):
          #if genes.ts.narrowing_inventory
          inventorySourceExpression(expression);
          #end
          analyzeFunctionScope(expression);
        case MEnum(_, _) | MType(_, _):
      }
    }
    return new TsNarrowingPlan(decisions, guaranteedNonNullConditionals,
      guaranteedNonNullConditionalReads
      #if genes.ts.narrowing_inventory, sourceExpressions #end);
  }

  #if genes.ts.narrowing_inventory
  /** Collects source ownership without depending on the analysis walk. */
  function inventorySourceExpression(expression: TypedExpr): Void {
    if (sourceExpressions.exists(expression))
      return;
    sourceExpressions.set(expression, true);
    switch expression.expr {
      case TFunction(func):
        for (argument in func.args)
          if (argument.value != null)
            inventorySourceExpression(argument.value);
        inventorySourceExpression(func.expr);
      default:
        genes.incremental.RequestMeasure.plannerNode();
        expression.iter(inventorySourceExpression);
    }
  }
  #end

  function analyzeMemberRoot(expression: TypedExpr,
      seedDefaultParameters = true): Void {
    switch expression.expr {
      case TFunction(func):
        analyzeFunctionScope(func.expr,
          seedDefaultParameters ? func.args : null);
      default:
        analyzeFunctionScope(expression);
    }
  }

  function analyzeFunctionScope(expression: TypedExpr,
      ?args: Array<{v: TVar, value: Null<TypedExpr>}>): Void {
    final previousFunction = functionOrdinal;
    final previousExpression = expressionOrdinal;
    functionOrdinal = nextFunctionOrdinal;
    nextFunctionOrdinal++;
    expressionOrdinal = 0;
    var initialState = TsNarrowingState.EMPTY_STATE;
    if (args != null) {
      for (arg in args) {
        if (arg.value != null && isNonNullDefaultConstant(arg.value)
          && isNarrowableLocalVariable(arg.v)) {
          initialState = initialState.addFact(new TsNarrowFact(LocalValue(arg.v.id),
            DefaultParameter, arg.value.pos));
        }
      }
    }
    analyze(expression, initialState);
    functionOrdinal = previousFunction;
    expressionOrdinal = previousExpression;
  }

  function record(expression: TypedExpr, state: TsNarrowingState): Void {
    if (decisions.exists(expression))
      CompilerDiagnostic.fail("[GTS-NARROW-PLAN-001] One typed expression appeared twice in the "
        + "function-local narrowing walk. The plan requires one deterministic "
        + "program point per source expression.",
        expression.pos);
    final point = new TsNarrowProgramPoint(functionOrdinal, expressionOrdinal,
      expression.pos);
    expressionOrdinal++;
    // TsNarrowingState is copy-on-write and never mutates its arrays in place.
    decisions.set(expression,
      new TsNarrowDecision(point, state.facts, state.invalidated));
  }

  /**
   * Walks one typed expression in its real control/evaluation order.
   *
   * Why: a new Haxe expression kind can introduce a branch, function boundary,
   * or write. Silently treating it as an ordinary leaf could keep a proof past
   * the point where it stopped being true.
   *
   * How: every current `TypedExprDef` kind appears below. Control-flow and
   * mutation kinds have dedicated handlers; ordinary kinds use Haxe's ordered
   * child walk. This exhaustive switch intentionally makes a future Haxe enum
   * addition a compile error until its narrowing behavior is reviewed.
   */
  function analyze(expression: TypedExpr,
      state: TsNarrowingState): TsNarrowFlow {
    record(expression, state);
    return switch expression.expr {
      case TBlock(elements): analyzeBlock(elements, state);
      case TIf(condition, thenExpression, elseExpression):
        analyzeIf(expression, condition, thenExpression, elseExpression, state);
      case TWhile(condition, body, normalWhile):
        analyzeWhile(condition, body, normalWhile, state);
      case TFor(variable, iteratorExpression, body):
        analyzeFor(variable, iteratorExpression, body, state);
      case TFunction(func):
        analyzeFunctionScope(func.expr, func.args);
        new TsNarrowFlow(state);
      case TReturn(value):
        final valueFlow = value == null ? new TsNarrowFlow(state) : analyze(value,
          state);
        new TsNarrowFlow(null, valueFlow.effects);
      case TThrow(value):
        final valueFlow = analyze(value, state);
        new TsNarrowFlow(null, valueFlow.effects);
      case TBreak | TContinue:
        new TsNarrowFlow(null);
      case TVar(variable, initializer):
        analyzeVariable(expression, variable, initializer, state);
      case TBinop(op = OpAssign | OpAssignOp(_), left, right):
        analyzeAssignment(expression, op, left, right, state);
      case TBinop(op = OpBoolAnd | OpBoolOr, left, right):
        analyzeShortCircuit(op, left, right, state);
      case TUnop(OpIncrement | OpDecrement, _, target):
        analyzeMutationExpression(expression, target, state);
      case TCall(callee, arguments):
        analyzeCall(expression, callee, arguments, state);
      case TSwitch(subject, cases, defaultExpression):
        analyzeSwitch(subject, cases, defaultExpression, state);
      case TTry(body, catches): analyzeTry(body, catches, state);
      case TConst(_) | TLocal(_) | TTypeExpr(_) | TIdent(_):
        state == TsNarrowingState.EMPTY_STATE ? TsNarrowFlow.EMPTY_FLOW : new TsNarrowFlow(state);
      case TParenthesis(inner) | TCast(inner, _) | TMeta(_, inner) |
        TUnop(_, _, inner) | TEnumParameter(inner, _, _) | TEnumIndex(inner) |
        TField(inner, _):
        genes.incremental.RequestMeasure.plannerNode();
        analyze(inner, state);
      case TArray(left, right) | TBinop(_, left, right):
        genes.incremental.RequestMeasure.plannerNode();
        final leftFlow = analyze(left, state);
        final nextState = leftFlow.normal == null ? TsNarrowingState.EMPTY_STATE : leftFlow.normal;
        final rightFlow = analyze(right, nextState);
        final normal = leftFlow.normal == null ? null : rightFlow.normal;
        final effects = appendEffects(leftFlow.effects, rightFlow.effects);
        (normal == TsNarrowingState.EMPTY_STATE && effects.length == 0) ? TsNarrowFlow.EMPTY_FLOW : new TsNarrowFlow(normal,
          effects);
      case TArrayDecl(elements) | TNew(_, _, elements):
        genes.incremental.RequestMeasure.plannerNode();
        analyzeSequence(elements, state);
      case TObjectDecl(fields):
        genes.incremental.RequestMeasure.plannerNode();
        var normal: Null<TsNarrowingState> = state;
        var effects = TsNarrowFlow.EMPTY_EFFECTS;
        for (field in fields) {
          final childState = normal == null ? TsNarrowingState.EMPTY_STATE : normal;
          final flow = analyze(field.expr, childState);
          effects = appendEffects(effects, flow.effects);
          if (normal != null)
            normal = flow.normal;
        }
        (normal == TsNarrowingState.EMPTY_STATE && effects.length == 0) ? TsNarrowFlow.EMPTY_FLOW : new TsNarrowFlow(normal,
          effects);
    }
  }

  function analyzeSequence(elements: Array<TypedExpr>,
      state: TsNarrowingState): TsNarrowFlow {
    if (elements.length == 0)
      return
        state == TsNarrowingState.EMPTY_STATE ? TsNarrowFlow.EMPTY_FLOW : new TsNarrowFlow(state);
    var normal: Null<TsNarrowingState> = state;
    var effects = TsNarrowFlow.EMPTY_EFFECTS;
    for (element in elements) {
      final childState = normal == null ? TsNarrowingState.EMPTY_STATE : normal;
      final flow = analyze(element, childState);
      effects = appendEffects(effects, flow.effects);
      if (normal != null)
        normal = flow.normal;
    }
    return
      (normal == TsNarrowingState.EMPTY_STATE && effects.length == 0) ? TsNarrowFlow.EMPTY_FLOW : new TsNarrowFlow(normal,
        effects);
  }

  function analyzeBlock(elements: Array<TypedExpr>,
      state: TsNarrowingState): TsNarrowFlow {
    var normal: Null<TsNarrowingState> = state;
    var effects = TsNarrowFlow.EMPTY_EFFECTS;
    for (element in elements) {
      final input = normal == null ? TsNarrowingState.EMPTY_STATE : normal;
      final flow = analyze(element, input);
      effects = appendEffects(effects, flow.effects);
      if (normal != null) {
        normal = flow.normal;
        if (normal != null)
          normal = normal.addFacts(continuationFacts(element));
      }
    }
    return new TsNarrowFlow(normal, effects);
  }

  /**
   * Gives the right operand only the facts guaranteed by short-circuit order.
   *
   * Why: JavaScript evaluates the right side of `left && right` only when the
   * left side is true, and the right side of `left || right` only when the left
   * side is false. A null check or `Map.exists` on the left therefore applies
   * while emitting the right-side call. Without this step, the emitter adds a
   * redundant runtime identity cast even though TypeScript understands the
   * same control-flow rule.
   *
   * How: analyze the left side first, filter out any proof ended by a left-side
   * mutation, and add only the true (`&&`) or false (`||`) facts while walking
   * the right side. Facts introduced solely for that path are removed again
   * afterward. Existing facts remain, and mutations from either operand still
   * flow outward exactly as before. This is structured expression order, not
   * a general control-flow graph or alias analysis.
   */
  function analyzeShortCircuit(op: Binop, left: TypedExpr, right: TypedExpr,
      state: TsNarrowingState): TsNarrowFlow {
    final leftFlow = analyze(left, state);
    final afterLeft = leftFlow.normal == null ? TsNarrowingState.EMPTY_STATE : leftFlow.normal;
    final leftFacts = conditionFactsAfterEvaluation(left, leftFlow.effects);
    final rightFacts = op == OpBoolAnd ? leftFacts.whenTrue : leftFacts.whenFalse;
    final introducedFacts = [
      for (fact in rightFacts)
        if (afterLeft.factFor(fact.value) == null) fact
    ];
    final rightFlow = analyze(right, afterLeft.addFacts(rightFacts));
    final normal = rightFlow.normal == null ? null : rightFlow.normal.removeFacts(introducedFacts);
    return new TsNarrowFlow(normal,
      appendEffects(leftFlow.effects, rightFlow.effects));
  }

  function analyzeIf(expression: TypedExpr, condition: TypedExpr,
      thenExpression: TypedExpr, elseExpression: Null<TypedExpr>,
      state: TsNarrowingState): TsNarrowFlow {
    final conditionFlow = analyze(condition, state);
    final afterCondition = conditionFlow.normal == null ? TsNarrowingState.EMPTY_STATE : conditionFlow.normal;
    final facts = conditionFactsAfterEvaluation(condition,
      conditionFlow.effects);
    final thenState = afterCondition.addFacts(facts.whenTrue);
    final elseState = afterCondition.addFacts(facts.whenFalse);
    final thenFlow = analyze(thenExpression, thenState);
    final elseFlow = elseExpression == null ? new TsNarrowFlow(elseState) : analyze(elseExpression,
      elseState);
    if (elseExpression != null && conditionFlow.effects.length == 0) {
      final isVoidResult = isVoidAbstract(expression.t);
      final needsPlainFieldCheck = !isVoidResult
        || isFieldBranch(thenExpression) || isFieldBranch(elseExpression);
      if (needsPlainFieldCheck && isPureCondition(condition)) {
        final plainFieldFacts = conditionalPlainFieldFacts(condition);
        final thenPlainFields = plainFieldFacts.whenTrue.length == 0 ? TsNarrowingState.EMPTY_STATE : new TsNarrowingState(plainFieldFacts.whenTrue);
        final elsePlainFields = plainFieldFacts.whenFalse.length == 0 ? TsNarrowingState.EMPTY_STATE : new TsNarrowingState(plainFieldFacts.whenFalse);
        if (plainFieldFacts.whenTrue.length > 0)
          recordConditionalPlainFieldRead(thenExpression, thenPlainFields);
        if (plainFieldFacts.whenFalse.length > 0)
          recordConditionalPlainFieldRead(elseExpression, elsePlainFields);
        if (!isVoidResult
          && canProveNonNullConditionalResultType(expression.t)
          && isGuaranteedNonNullConditionalBranch(thenExpression, thenState,
            thenPlainFields)
          && isGuaranteedNonNullConditionalBranch(elseExpression, elseState,
            elsePlainFields)) {
          guaranteedNonNullConditionals.set(expression, true);
        }
      }
    }
    final normal = if (thenFlow.normal != null && elseFlow.normal != null) {
      // When both branches reach the join point, intersection keeps only facts
      // proved on every incoming path (for example `if (a == null) a = 1;`).
      TsNarrowingState.join(thenFlow.normal, elseFlow.normal);
    } else {
      final thenNormal = thenFlow.normal == null ? null : thenFlow.normal.removeFacts(facts.whenTrue);
      final elseNormal = elseFlow.normal == null ? null : elseFlow.normal.removeFacts(facts.whenFalse);
      TsNarrowingState.join(thenNormal, elseNormal);
    };
    return new TsNarrowFlow(normal,
      appendEffects(conditionFlow.effects,
        appendEffects(thenFlow.effects, elseFlow.effects)));
  }

  function analyzeWhile(condition: TypedExpr, body: TypedExpr,
      normalWhile: Bool, state: TsNarrowingState): TsNarrowFlow {
    // A single typed loop body represents every iteration. Apply mutations the
    // body can perform before recording its entry state, so a proof from an
    // earlier iteration cannot survive at the same program point.
    final loopEffects = collectEffects(body);
    final stableEntry = state.applyAll(loopEffects);
    if (!normalWhile) {
      // A do-while loop executes its body before checking its condition. The
      // body has one shared program point for every iteration, so a condition
      // fact learned after the first iteration cannot be used there: it was
      // not true when that same source expression ran the first time.
      final bodyFlow = analyze(body, stableEntry);
      final afterBody = bodyFlow.normal == null ? TsNarrowingState.EMPTY_STATE : bodyFlow.normal;
      final conditionFlow = analyze(condition, afterBody);
      /**
       * A `break` can leave this loop before a guard later in the body runs.
       * `bodyFlow.normal` describes only paths that reached the condition, so
       * facts learned on those paths cannot automatically describe every loop
       * exit. Keep only facts that were already true on entry and survive every
       * direct body/condition mutation. This is deliberately conservative and
       * avoids a general control-flow graph; if future output needs facts first
       * established inside a post-test body, its break/continue exits must be
       * modeled explicitly before those facts can flow past the loop.
       */
      final safeExit = stableEntry.applyAll(conditionFlow.effects);
      return new TsNarrowFlow(safeExit,
        appendEffects(loopEffects,
          appendEffects(bodyFlow.effects, conditionFlow.effects)));
    }
    final conditionFlow = analyze(condition, stableEntry);
    final afterCondition = conditionFlow.normal == null ? TsNarrowingState.EMPTY_STATE : conditionFlow.normal;
    final facts = conditionFactsAfterEvaluation(condition,
      conditionFlow.effects);
    final bodyFlow = analyze(body, afterCondition.addFacts(facts.whenTrue));
    final afterLoop = afterCondition.applyAll(loopEffects);
    return new TsNarrowFlow(afterLoop,
      appendEffects(conditionFlow.effects,
        appendEffects(loopEffects, bodyFlow.effects)));
  }

  function analyzeFor(variable: TVar, iteratorExpression: TypedExpr,
      body: TypedExpr, state: TsNarrowingState): TsNarrowFlow {
    final iteratorFlow = analyze(iteratorExpression, state);
    final afterIterator = iteratorFlow.normal == null ? TsNarrowingState.EMPTY_STATE : iteratorFlow.normal;
    final loopEffects = collectEffects(body);
    var bodyEntry = afterIterator.applyAll(loopEffects);
    final map = mapKeysOrigin(iteratorExpression, afterIterator);
    if (map != null) {
      bodyEntry = bodyEntry.addFact(new TsNarrowFact(MapReadValue(map,
        LocalValue(variable.id)), MapKeyIteration,
        iteratorExpression.pos));
    }
    final bodyFlow = analyze(body, bodyEntry);
    return new TsNarrowFlow(afterIterator.applyAll(loopEffects),
      appendEffects(iteratorFlow.effects,
        appendEffects(loopEffects, bodyFlow.effects)));
  }

  inline function isLocalNotReassigned(variable: TVar): Bool {
    final lbp = getLocalBindingPlan();
    return lbp != null && !lbp.isReassigned(variable);
  }

  function analyzeVariable(expression: TypedExpr, variable: TVar,
      initializer: Null<TypedExpr>, state: TsNarrowingState): TsNarrowFlow {
    if (initializer == null)
      return new TsNarrowFlow(state);
    final knownInitializer = state.facts.length > 0
      && isKnownInState(initializer, state);
    final mapOrigin = mapKeysOrigin(initializer, state);
    final keyOrigin = state.iteratorOrigins.length > 0 ? mapIteratorNextOrigin(initializer,
      state) : null;
    final initializerFlow = analyze(initializer, state);
    final knownConditionalInitializer = !knownInitializer
      && guaranteedNonNullConditionals.exists(unwrapNonCast(initializer))
      && isLocalNotReassigned(variable)
      && !TsNarrowingPlan.hasTsTypeOverride(variable.meta)
      && TsNarrowingPlan.canNarrowNullishType(variable.t);
    var normal = initializerFlow.normal == null ? TsNarrowingState.EMPTY_STATE : initializerFlow.normal;
    if ((knownInitializer && NullishContract.allowsNull(variable.t))
      || knownConditionalInitializer) {
      normal = normal.addFact(new TsNarrowFact(LocalValue(variable.id),
        NarrowedInitializer, expression.pos));
    }
    if (mapOrigin != null)
      normal = normal.setIteratorOrigin(variable.id, mapOrigin);
    if (keyOrigin != null) {
      normal = normal.addFact(new TsNarrowFact(MapReadValue(keyOrigin,
        LocalValue(variable.id)), MapKeyIteration,
        initializer.pos));
    }
    return new TsNarrowFlow(normal, initializerFlow.effects);
  }

  function analyzeAssignment(expression: TypedExpr, op: Binop,
      left: TypedExpr, right: TypedExpr,
      state: TsNarrowingState): TsNarrowFlow {
    final leftFlow = analyze(left, state);
    final afterLeft = leftFlow.normal == null ? TsNarrowingState.EMPTY_STATE : leftFlow.normal;
    final rightFlow = analyze(right, afterLeft);
    var normal = rightFlow.normal == null ? TsNarrowingState.EMPTY_STATE : rightFlow.normal;
    final effect = changedValueEffect(left, expression);
    final priorEffects = appendEffects(leftFlow.effects, rightFlow.effects);
    if (effect == null)
      return new TsNarrowFlow(normal, priorEffects);
    normal = normal.apply(effect);
    final effects = if (priorEffects.length == 0) [effect] else {
      final copy = priorEffects.copy();
      copy.push(effect);
      copy;
    };
    switch op {
      case OpAssign:
        switch unwrap(left).expr {
          case TLocal(variable)
            if (isNarrowableLocalVariable(variable)
              && isGuaranteedNonNullValue(right, afterLeft)):
            normal = normal.addFact(new TsNarrowFact(LocalValue(variable.id),
              NarrowedAssignment, expression.pos));
          default:
        }
      case OpAssignOp(innerOp)
        if (TypeUtil.isNumericCoercingBinop(innerOp, expression.t)):
        final simpleLocal = TypeUtil.unwrapSimpleNullableNumericLocal(left);
        if (simpleLocal != null) {
          switch simpleLocal.expr {
            case TLocal(variable)
              if (isNarrowableLocalVariable(variable)
                && TypeUtil.isHaxeNumberLike(variable.t)
                && (TypeUtil.isNullableHaxeNumber(right.t)
                  || isGuaranteedNonNullValue(right, afterLeft))):
              normal = normal.addFact(new TsNarrowFact(LocalValue(variable.id),
                NarrowedAssignment, expression.pos));
            default:
          }
        }
      default:
    }
    return new TsNarrowFlow(normal, effects);
  }

  function analyzeMutationExpression(expression: TypedExpr, target: TypedExpr,
      state: TsNarrowingState): TsNarrowFlow {
    final targetFlow = analyze(target, state);
    var normal = targetFlow.normal == null ? TsNarrowingState.EMPTY_STATE : targetFlow.normal;
    final effect = changedValueEffect(target, expression);
    final effects = if (effect == null) targetFlow.effects else {
      normal = normal.apply(effect);
      if (targetFlow.effects.length == 0)
        [effect]
      else {
        final copy = targetFlow.effects.copy();
        copy.push(effect);
        copy;
      }
    };
    final simpleLocal = TypeUtil.unwrapSimpleNullableNumericLocal(target);
    if (simpleLocal != null) {
      switch simpleLocal.expr {
        case TLocal(variable)
          if (isNarrowableLocalVariable(variable)
            && TypeUtil.isHaxeNumberLike(variable.t)):
          normal = normal.addFact(new TsNarrowFact(LocalValue(variable.id),
            NarrowedAssignment, expression.pos));
        default:
      }
    }
    return new TsNarrowFlow(normal, effects);
  }

  function analyzeCall(expression: TypedExpr, callee: TypedExpr,
      arguments: Array<TypedExpr>, state: TsNarrowingState): TsNarrowFlow {
    var flow = analyze(callee, state);
    var normal = flow.normal == null ? TsNarrowingState.EMPTY_STATE : flow.normal;
    var effects = flow.effects;
    for (argument in arguments) {
      flow = analyze(argument, normal);
      normal = flow.normal == null ? TsNarrowingState.EMPTY_STATE : flow.normal;
      effects = appendEffects(effects, flow.effects);
    }
    final ownEffects = callEffects(expression);
    normal = normal.applyAll(ownEffects);
    effects = appendEffects(effects, ownEffects);
    return
      (normal == TsNarrowingState.EMPTY_STATE && effects.length == 0) ? TsNarrowFlow.EMPTY_FLOW : new TsNarrowFlow(normal,
        effects);
  }

  function analyzeSwitch(subject: TypedExpr,
      cases: Array<{values: Array<TypedExpr>, expr: TypedExpr}>,
      defaultExpression: Null<TypedExpr>,
      state: TsNarrowingState): TsNarrowFlow {
    final subjectFlow = analyze(subject, state);
    final branchState = subjectFlow.normal == null ? TsNarrowingState.EMPTY_STATE : subjectFlow.normal;
    var normal: Null<TsNarrowingState> = null;
    var effects = subjectFlow.effects;
    for (caseEntry in cases) {
      var caseState = branchState;
      for (value in caseEntry.values) {
        final valueFlow = analyze(value, caseState);
        caseState = valueFlow.normal == null ? TsNarrowingState.EMPTY_STATE : valueFlow.normal;
        effects = appendEffects(effects, valueFlow.effects);
      }
      final caseFlow = analyze(caseEntry.expr, caseState);
      normal = TsNarrowingState.join(normal, caseFlow.normal);
      effects = appendEffects(effects, caseFlow.effects);
    }
    if (defaultExpression == null) {
      normal = TsNarrowingState.join(normal, branchState);
    } else {
      final defaultFlow = analyze(defaultExpression, branchState);
      normal = TsNarrowingState.join(normal, defaultFlow.normal);
      effects = appendEffects(effects, defaultFlow.effects);
    }
    return new TsNarrowFlow(normal, effects);
  }

  function analyzeTry(body: TypedExpr,
      catches: Array<{v: TVar, expr: TypedExpr}>,
      state: TsNarrowingState): TsNarrowFlow {
    final bodyEffects = collectEffects(body);
    final bodyFlow = analyze(body, state);
    var normal = bodyFlow.normal;
    var effects = bodyFlow.effects;
    final catchEntry = state.applyAll(bodyEffects);
    for (entry in catches) {
      final catchFlow = analyze(entry.expr, catchEntry);
      normal = TsNarrowingState.join(normal, catchFlow.normal);
      effects = appendEffects(effects, catchFlow.effects);
    }
    return new TsNarrowFlow(normal, effects);
  }

  function analyzeChildren(expression: TypedExpr,
      state: TsNarrowingState): TsNarrowFlow {
    var normal: Null<TsNarrowingState> = state;
    var effects = TsNarrowFlow.EMPTY_EFFECTS;
    genes.incremental.RequestMeasure.plannerNode();
    expression.iter(child -> {
      final childState = normal == null ? TsNarrowingState.EMPTY_STATE : normal;
      final flow = analyze(child, childState);
      effects = appendEffects(effects, flow.effects);
      if (normal != null)
        normal = flow.normal;
    });
    return new TsNarrowFlow(normal, effects);
  }

  function conditionFacts(expression: TypedExpr): TsNarrowCondition {
    final source: SourcePosition = expression.pos;
    return switch unwrap(expression).expr {
      case TBinop(op = OpEq | OpNotEq, left, right):
        final leftIdentity = narrowedReadIdentity(left);
        if (leftIdentity != null && isNullConstant(right)) {
          nullComparisonFacts(op, leftIdentity, source);
        } else {
          final rightIdentity = narrowedReadIdentity(right);
          rightIdentity != null
          && isNullConstant(left) ? nullComparisonFacts(op, rightIdentity,
            source) : emptyCondition();
        }
      case TBinop(OpBoolAnd, left, right):
        final leftFacts = conditionFacts(left);
        final rightFacts = conditionFacts(right);
        {
          whenTrue: uniqueFacts(leftFacts.whenTrue.concat(rightFacts.whenTrue)),
          whenFalse: []
        };
      case TBinop(OpBoolOr, left, right):
        final leftFacts = conditionFacts(left);
        final rightFacts = conditionFacts(right);
        {
          whenTrue: [],
          whenFalse: uniqueFacts(leftFacts.whenFalse.concat(rightFacts.whenFalse))
        };
      case TUnop(OpNot, _, inner):
        final innerFacts = conditionFacts(inner);
        {
          whenTrue: innerFacts.whenFalse,
          whenFalse: innerFacts.whenTrue
        };
      case TCall({expr: TField(mapExpression, field)}, [keyExpression])
        if (fieldAccessName(field) == "exists"):
        final map = stableNonNullableMap(mapExpression);
        final key = stableValue(keyExpression);
        if (map == null || key == null) {
          emptyCondition();
        } else {
          whenTrue: [new TsNarrowFact(MapReadValue(map, key), MapExistsGuard,
            source)],
          whenFalse: []
        };
      default: emptyCondition();
    }
  }

  /**
   * Keeps only condition facts that remain true after the whole condition ran.
   *
   * A compound condition can first check a value and then assign to that same
   * value in a later operand. Treating the earlier check as a branch fact would
   * revive a proof that the assignment already ended. Filtering all observed
   * condition mutations is intentionally conservative: a later check may be
   * able to prove the value again, but skipping that optimization is safer than
   * guessing about evaluation order.
   */
  function conditionFactsAfterEvaluation(expression: TypedExpr,
      effects: Array<TsNarrowInvalidation>): TsNarrowCondition {
    final facts = conditionFacts(expression);
    return {
      whenTrue: factsAfterEffects(facts.whenTrue, effects),
      whenFalse: factsAfterEffects(facts.whenFalse, effects)
    };
  }

  static function factsAfterEffects(facts: Array<TsNarrowFact>,
      effects: Array<TsNarrowInvalidation>): Array<TsNarrowFact> {
    if (facts.length == 0 || effects.length == 0)
      return facts;
    return new TsNarrowingState(facts).applyAll(effects).facts;
  }

  /**
   * Preserves the legacy bounded continuation rule at statement boundaries.
   *
   * An `if (value == null) return` statement proves the next statement sees a
   * value. The same `if` nested inside a call argument is merely a value
   * expression and must not leak its branch fact into neighboring arguments.
   */
  function continuationFacts(expression: TypedExpr): Array<TsNarrowFact> {
    return switch unwrap(expression).expr {
      case TIf(condition, thenExpression, null)
        if (definitelyExits(thenExpression)):
        conditionFactsAfterEvaluation(condition,
          collectEffects(condition)).whenFalse;
      default: TsNarrowingState.EMPTY_FACTS;
    }
  }

  static function definitelyExits(expression: TypedExpr): Bool {
    return switch unwrap(expression).expr {
      case TReturn(_) | TThrow(_) | TContinue | TBreak: true;
      case TBlock(elements): elements.length > 0 && definitelyExits(elements[elements.length
          - 1]);
      case TIf(_, thenExpression, elseExpression): elseExpression != null && definitelyExits(thenExpression) && definitelyExits(elseExpression);
      default: false;
    }
  }

  static function nullComparisonFacts(op: Binop,
      identity: TsNarrowValueIdentity,
      source: SourcePosition): TsNarrowCondition {
    final fact = new TsNarrowFact(identity, NullGuard, source);
    return op == OpNotEq ? {whenTrue: [fact], whenFalse: []} : {
      whenTrue: [],
      whenFalse: [fact]
    };
  }

  static final EMPTY_CONDITION: TsNarrowCondition = {
    whenTrue: TsNarrowingState.EMPTY_FACTS,
    whenFalse: TsNarrowingState.EMPTY_FACTS
  };

  static inline function emptyCondition(): TsNarrowCondition {
    return EMPTY_CONDITION;
  }

  static function uniqueFacts(facts: Array<TsNarrowFact>): Array<TsNarrowFact> {
    final result: Array<TsNarrowFact> = [];
    for (fact in facts) {
      var found = false;
      for (existing in result)
        if (TsNarrowValueIdentityTools.equals(existing.value, fact.value)) {
          found = true;
          break;
        }
      if (!found)
        result.push(fact);
    }
    return result;
  }

  static function isKnownInState(expression: TypedExpr,
      state: TsNarrowingState): Bool {
    final identity = narrowedReadIdentity(expression);
    return identity != null && state.factFor(identity) != null;
  }

  public static function narrowedReadIdentity(expression: TypedExpr): Null<TsNarrowValueIdentity> {
    final unwrapped = unwrap(expression);
    return switch unwrapped.expr {
      case TLocal(variable)
        if (NullishContract.forType(unwrapped.t).haxeAllowsNull):
        LocalValue(variable.id);
      case TCall({expr: TField(mapExpression, field)}, [keyExpression])
        if (fieldAccessName(field) == "get"): final map = stableNonNullableMap(mapExpression); final key = stableValue(keyExpression); map != null && key != null ? MapReadValue(map,
          key) : null;
      case TField(receiver, field) if (isOptionalField(field)):
        final parent = stableFieldReceiver(receiver);
        parent == null ? null : FieldValue(parent, TypeUtil.fieldName(field));
      default: null;
    }
  }

  static function stableValue(expression: TypedExpr): Null<TsNarrowValueIdentity> {
    return switch unwrap(expression).expr {
      case TLocal(variable): LocalValue(variable.id);
      case TConst(TThis): ThisValue;
      case TConst(TString(value)): StringValue(value);
      case TConst(TInt(value)): IntValue(value);
      case TConst(TFloat(value)): FloatValue(value);
      case TConst(TBool(value)): BoolValue(value);
      case TField(receiver, field):
        final parent = stableValue(receiver);
        parent == null ? null : FieldValue(parent, TypeUtil.fieldName(field));
      default: null;
    }
  }

  static function stableFieldReceiver(expression: TypedExpr): Null<TsNarrowValueIdentity> {
    return switch unwrap(expression).expr {
      case TLocal(variable): LocalValue(variable.id);
      case TConst(TThis): ThisValue;
      case TField(receiver, field):
        final parent = stableFieldReceiver(receiver);
        parent == null ? null : FieldValue(parent, TypeUtil.fieldName(field));
      default: null;
    }
  }

  static function stableNonNullableMap(expression: TypedExpr): Null<TsNarrowValueIdentity> {
    final valueType = TsNarrowingPlan.mapValueType(expression.t);
    return valueType != null
      && !NullishContract.forType(valueType)
        .haxeAllowsNull ? stableValue(expression) : null;
  }

  static function mapKeysOrigin(expression: TypedExpr,
      state: TsNarrowingState): Null<TsNarrowValueIdentity> {
    return switch unwrap(expression).expr {
      case TCall({expr: TField(mapExpression, field)}, [])
        if (fieldAccessHasName(field, "keys")):
        stableNonNullableMap(mapExpression);
      case TLocal(variable): state.iteratorOrigin(variable.id);
      default: null;
    }
  }

  /** Recovers the map that produced one lowered `iterator.next()` key local. */
  static function mapIteratorNextOrigin(expression: TypedExpr,
      state: TsNarrowingState): Null<TsNarrowValueIdentity> {
    return switch unwrap(expression).expr {
      case TCall({expr: TField({expr: TLocal(iterator)}, field)}, []): final origin = state.iteratorOrigin(iterator.id); origin != null && fieldAccessHasName(field,
          "next") ? origin : null;
      default: null;
    }
  }

  static function changedValueEffect(target: TypedExpr,
      sourceExpression: TypedExpr): Null<TsNarrowInvalidation> {
    final value = stableValue(target);
    return value == null ? null : new TsNarrowInvalidation(ValueChanged(value),
      sourceExpression.pos);
  }

  static function mightBeMapReceiverType(type: Type, depth = 0): Bool {
    if (depth > 8)
      return true;
    return switch type {
      case TInst(ref, params):
        final path = ref.toString();
        if (genes.ts.TsBoundaryPlan.isUniqueClassPath(path,
          params.length > 0)) {
          if (path == "String" || path == "Array")
            return false;
          return genes.ts.TsBoundaryPlan.cachedIsMapClass(path, ref,
            params.length > 0);
        }
        TsNarrowingPlan.mapValueType(type) != null;
      case TAbstract(ref, [inner]) if (ref.toString() == "Null"):
        mightBeMapReceiverType(inner, depth + 1);
      case TType(ref, []):
        final path = ref.toString();
        if (genes.ts.TsBoundaryPlan.isUniqueTypedefPath(path))
          genes.ts.TsBoundaryPlan.cachedIsMapTypedef(path, ref) else
          mightBeMapReceiverType(ref.get()
          .type, depth
          + 1);
      case TType(ref, params):
        final def = ref.get();
        mightBeMapReceiverType(def.type.applyTypeParameters(def.params,
          params), depth
          + 1);
      case TMono(ref): final inner = ref.get(); inner != null && mightBeMapReceiverType(inner,
          depth
          + 1);
      case TLazy(resolve):
        mightBeMapReceiverType(resolve(), depth + 1);
      default:
        false;
    };
  }

  static function callEffects(expression: TypedExpr): Array<TsNarrowInvalidation> {
    return switch unwrap(expression).expr {
      case TCall({expr: TField(mapExpression, field)}, arguments)
        if (arguments.length <= 1 && mightBeMapReceiverType(mapExpression.t)):
        final map = stableValue(mapExpression);
        if (map == null) {
          TsNarrowFlow.EMPTY_EFFECTS;
        } else if (arguments.length == 1 && fieldAccessHasName(field,
          "remove")) {
          final key = stableValue(arguments[0]);
          [
            new TsNarrowInvalidation(key == null ? MapEntryPossiblyRemoved(map) : MapEntryRemoved(map,
              key),
              expression.pos)
          ];
        } else if (arguments.length == 0 && fieldAccessHasName(field,
          "clear")) {
          [new TsNarrowInvalidation(MapCleared(map), expression.pos)];
        } else {
          TsNarrowFlow.EMPTY_EFFECTS;
        }
      default: TsNarrowFlow.EMPTY_EFFECTS;
    }
  }

  static function collectEffects(expression: TypedExpr): Array<TsNarrowInvalidation> {
    final effects: Array<TsNarrowInvalidation> = [];
    function visit(current: TypedExpr): Void {
      // Keep this inventory exhaustive for the same reason as `analyze`: a new
      // typed expression kind must be reviewed before loop summaries can assume
      // that walking its children finds every direct mutation.
      switch current.expr {
        case TFunction(_):
          // Creating a callback does not execute its body in this scope.
          return;
        case TBinop(OpAssign | OpAssignOp(_), left, _):
          final effect = changedValueEffect(left, current);
          if (effect != null)
            effects.push(effect);
        case TUnop(OpIncrement | OpDecrement, _, target):
          final effect = changedValueEffect(target, current);
          if (effect != null)
            effects.push(effect);
        case TCall(_, _):
          for (effect in callEffects(current))
            effects.push(effect);
        case TConst(_) | TLocal(_) | TArray(_, _) | TField(_, _) |
          TTypeExpr(_) | TParenthesis(_) | TObjectDecl(_) | TArrayDecl(_) |
          TNew(_, _, _) | TBinop(_, _, _) | TUnop(_, _, _) | TVar(_, _) |
          TBlock(_) | TFor(_, _, _) | TIf(_, _, _) | TWhile(_, _, _) |
          TSwitch(_, _, _) | TTry(_, _) | TReturn(_) | TBreak | TContinue |
          TThrow(_) | TCast(_, _) | TMeta(_, _) | TEnumParameter(_, _, _) |
          TEnumIndex(_) | TIdent(_):
      }
      genes.incremental.RequestMeasure.plannerNode();
      current.iter(visit);
    }
    visit(expression);
    return effects;
  }

  static function appendEffects(left: Array<TsNarrowInvalidation>,
      right: Array<TsNarrowInvalidation>): Array<TsNarrowInvalidation> {
    if (left.length == 0)
      return right;
    if (right.length == 0)
      return left;
    final result = left.copy();
    for (effect in right)
      result.push(effect);
    return result;
  }

  static function isOptionalField(field: FieldAccess): Bool {
    return switch field {
      case FAnon(reference) | FInstance(_, _, reference) |
        FStatic(_, reference):
        reference.get().meta.has(':optional');
      default: false;
    }
  }

  static function fieldAccessHasName(field: FieldAccess,
      expected: String): Bool {
    return switch field {
      case FInstance(_, _, reference) | FStatic(_, reference) |
        FAnon(reference):
        TypeUtil.classFieldName(reference.get()) == expected;
      case FDynamic(name): name == expected;
      default: false;
    }
  }

  static function isVoidAbstract(type: Type): Bool {
    return switch type {
      case TAbstract(ref, []): ref.toString() == "Void";
      default: false;
    }
  }

  static function isFieldBranch(branch: TypedExpr): Bool {
    var current = branch;
    while (true) {
      switch current.expr {
        case TParenthesis(inner) | TMeta(_, inner) | TCast(inner, null):
          current = inner;
        case TField(_, _):
          return true;
        default:
          return false;
      }
    }
  }

  static function fieldAccessName(field: FieldAccess): Null<String> {
    return switch field {
      case FInstance(_, _, reference) | FStatic(_, reference) |
        FAnon(reference):
        TypeUtil.classFieldName(reference.get());
      case FDynamic(name): name;
      default: null;
    }
  }

  static function canProveNonNullConditionalResultType(type: Type): Bool {
    final contract = NullishContract.forType(type);
    if (contract.preservesUndefined || contract.dynamicBoundary)
      return false;
    final stripped = NullishContract.stripHaxeNull(type);
    return !TsNarrowingPlan.hasExplicitTypeProjection(stripped)
      && !TsNarrowingPlan.isArbitraryUnionType(stripped)
      && !TsNarrowingPlan.isUnboundMono(stripped);
  }

  function isGuaranteedNonNullConditionalBranch(expression: TypedExpr,
      branchState: TsNarrowingState,
      branchConditionalFields: TsNarrowingState): Bool {
    final unwrapped = unwrapNonCast(expression);
    final contract = NullishContract.forType(unwrapped.t);
    if (contract.preservesUndefined
      || contract.dynamicBoundary
      || TsNarrowingPlan.hasExplicitTypeProjection(unwrapped.t)
      || TsNarrowingPlan.isArbitraryUnionType(NullishContract.stripHaxeNull(unwrapped.t))
      || TsNarrowingPlan.isUnboundMono(unwrapped.t))
      return false;

    if (isKnownInStateNonCast(unwrapped, branchState))
      return true;

    final plainField = plainNullableFieldIdentity(unwrapped);
    if (plainField != null
      && branchConditionalFields.factFor(plainField) != null)
      return true;

    return switch unwrapped.expr {
      case TIf(innerCondition, innerThen, innerElse):
        if (innerElse == null) false; else
          if (guaranteedNonNullConditionals.exists(unwrapped)) true; else
            if (isPureCondition(innerCondition)) {
          final innerFacts = conditionFacts(innerCondition);
          final innerPlainFacts = conditionalPlainFieldFacts(innerCondition);
          isGuaranteedNonNullConditionalBranch(innerThen,
            branchState.addFacts(innerFacts.whenTrue),
            branchConditionalFields.addFacts(innerPlainFacts.whenTrue))
          && isGuaranteedNonNullConditionalBranch(innerElse,
            branchState.addFacts(innerFacts.whenFalse),
            branchConditionalFields.addFacts(innerPlainFacts.whenFalse));
        } else {
          false;
        }
      case TConst(TNull):
        false;
      case TConst(TInt(_) | TFloat(_) | TString(_) | TBool(_) | TThis | TSuper):
        true;
      case TLocal(variable): !contract.haxeAllowsNull && !TsNarrowingPlan.hasTsTypeOverride(variable.meta);
      case TField(_, field):
        if (contract.haxeAllowsNull) false; else switch field {
          case FAnon(reference) | FInstance(_, _, reference) |
            FStatic(_, reference):
            final classField = reference.get();
            final fieldContract = NullishContract.forField(classField);
            !fieldContract.mayBeOmitted
            && !fieldContract.haxeAllowsNull
            && !fieldContract.preservesUndefined
            && !fieldContract.dynamicBoundary
            && !classField.meta.has(':ts.optional')
            && !TsNarrowingPlan.hasTsTypeOverride(classField.meta)
            && classField.kind.match(FVar(AccNormal, _));
          case FEnum(_, _):
            true;
          case FDynamic(_) | FClosure(_, _):
            false;
        };
      case TCall(callee, _):
        !contract.haxeAllowsNull
        && !isRawSyntaxCall(unwrapped)
        && !TypeUtil.isNativeArrayRemovalCall(unwrapped)
        && !calleeHasTsTypeOverride(callee)
        && !unwrapNonCast(callee).expr.match(TFunction(_) | TCast(_, _));
      case TBinop(OpAssign | OpAssignOp(_), _, _):
        false;
      #if (haxe_ver >= 4.3)
      case TBinop(OpNullCoal, _, right):
        isGuaranteedNonNullConditionalBranch(right, branchState,
          branchConditionalFields);
      #end
      case TBinop(OpEq | OpNotEq, _, _): !contract.haxeAllowsNull && isPureCondition(unwrapped);
      case TBinop(_, left, right): !contract.haxeAllowsNull && isGuaranteedNonNullConditionalBranch(left,
          branchState,
          branchConditionalFields) && isGuaranteedNonNullConditionalBranch(right,
          branchState, branchConditionalFields);
      case TUnop(OpIncrement | OpDecrement | OpSpread, _, _):
        false;
      case TUnop(OpNot | OpNeg | OpNegBits, _, inner): !contract.haxeAllowsNull && isGuaranteedNonNullConditionalBranch(inner,
          branchState, branchConditionalFields);
      case TObjectDecl(_) | TArrayDecl(_) | TNew(_, _, _) | TFunction(_):
        !contract.haxeAllowsNull;
      case TBlock([single]):
        isGuaranteedNonNullConditionalBranch(single, branchState,
          branchConditionalFields);
      case TParenthesis(_) | TMeta(_, _):
        false;
      case TCast(_, _) | TBlock(_) | TSwitch(_, _, _) | TTry(_, _) |
        TArray(_, _) | TTypeExpr(_) | TFor(_, _, _) | TWhile(_, _, _) |
        TVar(_, _) | TReturn(_) | TBreak | TContinue | TThrow(_) |
        TEnumParameter(_, _, _) | TEnumIndex(_) | TIdent(_):
        false;
    };
  }

  /**
   * True only when evaluating `expression` cannot mutate bindings, run user
   * getters/calls, or cross a cast/raw-syntax boundary.
   */
  static function isPureCondition(expression: TypedExpr): Bool {
    final unwrapped = unwrapNonCast(expression);
    return switch unwrapped.expr {
      case TConst(_):
        true;
      case TLocal(variable):
        !TsNarrowingPlan.hasTsTypeOverride(variable.meta);
      case TTypeExpr(_):
        true;
      case TField(receiver, field):
        switch field {
          case FAnon(reference) | FInstance(_, _, reference) |
            FStatic(_, reference): final classField = reference.get(); !TsNarrowingPlan.hasTsTypeOverride(classField.meta) && classField.kind.match(FVar(AccNormal,
              _)) && isPureCondition(receiver);
          case FEnum(_, _):
            true;
          case FDynamic(_) | FClosure(_, _):
            false;
        };
      case TBinop(OpAssign | OpAssignOp(_), _, _):
        false;
      case TBinop(_, left, right): isPureCondition(left) && isPureCondition(right);
      case TUnop(OpNot | OpNeg | OpNegBits, _, inner):
        isPureCondition(inner);
      case TCall(callee, [keyExpression]):
        switch unwrapNonCast(callee).expr {
          case TField(mapExpression, field)
            if (fieldAccessName(field) == "exists"):
            stableNonNullableMapNonCast(mapExpression) != null
            && stableValueNonCast(keyExpression) != null
            && isPureCondition(mapExpression)
            && isPureCondition(keyExpression);
          default:
            false;
        };
      case TParenthesis(_) | TMeta(_, _):
        false;
      case TCall(_, _) | TUnop(_, _, _) | TCast(_, _) | TArray(_, _) |
        TObjectDecl(_) | TArrayDecl(_) | TNew(_, _, _) | TFunction(_) |
        TBlock(_) | TFor(_, _, _) | TIf(_, _, _) | TWhile(_, _, _) |
        TSwitch(_, _, _) | TTry(_, _) | TVar(_, _) | TReturn(_) | TBreak |
        TContinue | TThrow(_) | TEnumParameter(_, _, _) | TEnumIndex(_) |
        TIdent(_):
        false;
    };
  }

  /**
   * Extracts branch-local null-guard facts for plain non-optional nullable data
   * fields on non-null receiver chains (`props.syncNote == null ? ... : ...`).
   *
   * Kept local to pure ternary evaluation instead of entering function-wide
   * `narrowedReadIdentity`, because TypeScript narrows property reads within
   * one conditional expression but does not keep property proofs across
   * statements or calls.
   */
  static function conditionalPlainFieldFacts(expression: TypedExpr): TsNarrowCondition {
    final source: SourcePosition = expression.pos;
    return switch unwrapNonCast(expression).expr {
      case TBinop(op = OpEq | OpNotEq, left, right):
        final leftIdentity = plainNullableFieldIdentity(left);
        if (leftIdentity != null && isNullConstantNonCast(right)) {
          nullComparisonFacts(op, leftIdentity, source);
        } else {
          final rightIdentity = plainNullableFieldIdentity(right);
          rightIdentity != null
          && isNullConstantNonCast(left) ? nullComparisonFacts(op,
            rightIdentity, source) : emptyCondition();
        }
      case TBinop(OpBoolAnd, left, right):
        final leftFacts = conditionalPlainFieldFacts(left);
        final rightFacts = conditionalPlainFieldFacts(right);
        {
          whenTrue: uniqueFacts(leftFacts.whenTrue.concat(rightFacts.whenTrue)),
          whenFalse: []
        };
      case TBinop(OpBoolOr, left, right):
        final leftFacts = conditionalPlainFieldFacts(left);
        final rightFacts = conditionalPlainFieldFacts(right);
        {
          whenTrue: [],
          whenFalse: uniqueFacts(leftFacts.whenFalse.concat(rightFacts.whenFalse))
        };
      case TUnop(OpNot, _, inner):
        final innerFacts = conditionalPlainFieldFacts(inner);
        {
          whenTrue: innerFacts.whenFalse,
          whenFalse: innerFacts.whenTrue
        };
      default:
        emptyCondition();
    };
  }

  function recordConditionalPlainFieldRead(branch: TypedExpr,
      branchPlainFields: TsNarrowingState): Void {
    var current = branch;
    while (true) {
      switch current.expr {
        case TParenthesis(inner) | TMeta(_, inner) | TCast(inner, null):
          current = inner;
        default:
          break;
      }
    }
    final identity = plainNullableFieldIdentity(current);
    if (identity != null && branchPlainFields.factFor(identity) != null)
      guaranteedNonNullConditionalReads.set(current, true);
  }

  static function plainNullableFieldIdentity(expression: TypedExpr): Null<TsNarrowValueIdentity> {
    final unwrapped = unwrapNonCast(expression);
    if (!TsNarrowingPlan.canNarrowNullishType(unwrapped.t))
      return null;
    return switch unwrapped.expr {
      case TField(receiver, field):
        switch field {
          case FAnon(reference) | FInstance(_, _, reference):
            final classField = reference.get();
            final fieldContract = NullishContract.forField(classField);
            if (fieldContract.mayBeOmitted
              || fieldContract.preservesUndefined
              || fieldContract.dynamicBoundary
              || classField.meta.has(':ts.optional')
              || TsNarrowingPlan.hasTsTypeOverride(classField.meta)
              || !classField.kind.match(FVar(AccNormal, _))) {
              null;
            } else {
              final parent = stableNonNullFieldReceiver(receiver);
              parent == null ? null : FieldValue(parent,
                TypeUtil.fieldName(field));
            }
          case FStatic(ownerRef, reference):
            final owner = ownerRef.get();
            final classField = reference.get();
            final fieldContract = NullishContract.forField(classField);
            if (fieldContract.mayBeOmitted
              || fieldContract.preservesUndefined
              || fieldContract.dynamicBoundary
              || classField.meta.has(':ts.optional')
              || TsNarrowingPlan.hasTsTypeOverride(owner.meta)
              || TsNarrowingPlan.hasTsTypeOverride(classField.meta)
              || !classField.kind.match(FVar(AccNormal, _))
              || !unwrapNonCast(receiver)
                .expr.match(TTypeExpr(TClassDecl(_)))) {
              null;
            } else {
              FieldValue(StaticOwnerValue(TypeUtil.baseTypeFullName(owner)),
                TypeUtil.fieldName(field));
            }
          default:
            null;
        };
      default:
        null;
    };
  }

  static function stableNonNullFieldReceiver(expression: TypedExpr): Null<TsNarrowValueIdentity> {
    final unwrapped = unwrapNonCast(expression);
    final contract = NullishContract.forType(unwrapped.t);
    if (contract.haxeAllowsNull
      || contract.preservesUndefined
      || contract.dynamicBoundary
      || TsNarrowingPlan.hasExplicitTypeProjection(unwrapped.t))
      return null;
    return switch unwrapped.expr {
      case TLocal(variable):
        TsNarrowingPlan.hasTsTypeOverride(variable.meta) ? null : LocalValue(variable.id);
      case TConst(TThis):
        ThisValue;
      case TField(receiver, field):
        switch field {
          case FAnon(reference) | FInstance(_, _, reference):
            final classField = reference.get();
            final fieldContract = NullishContract.forField(classField);
            if (fieldContract.mayBeOmitted
              || fieldContract.preservesUndefined
              || fieldContract.dynamicBoundary
              || classField.meta.has(':ts.optional')
              || TsNarrowingPlan.hasTsTypeOverride(classField.meta)
              || !classField.kind.match(FVar(AccNormal, _))) {
              null;
            } else {
              final parent = stableNonNullFieldReceiver(receiver);
              parent == null ? null : FieldValue(parent,
                TypeUtil.fieldName(field));
            }
          default:
            null;
        };
      default:
        null;
    };
  }

  static function isKnownInStateNonCast(expression: TypedExpr,
      state: TsNarrowingState): Bool {
    final identity = narrowedReadIdentityNonCast(expression, state);
    return identity != null && state.factFor(identity) != null;
  }

  static function narrowedReadIdentityNonCast(expression: TypedExpr,
      state: TsNarrowingState): Null<TsNarrowValueIdentity> {
    final unwrapped = unwrapNonCast(expression);
    return switch unwrapped.expr {
      case TLocal(variable)
        if (NullishContract.forType(unwrapped.t).haxeAllowsNull
          && !TsNarrowingPlan.hasTsTypeOverride(variable.meta)):
        LocalValue(variable.id);
      case TCall(callee, [keyExpression]):
        switch unwrapNonCast(callee).expr {
          case TField(mapExpression, field)
            if (fieldAccessName(field) == "get"): final map = stableNonNullableMapNonCast(mapExpression); final key = stableValueNonCast(keyExpression); map != null && key != null ? MapReadValue(map,
              key) : null;
          default:
            null;
        };
      case TField(receiver, field) if (isOptionalField(field)):
        switch field {
          case FAnon(reference) | FInstance(_, _, reference):
            final classField = reference.get();
            if (TsNarrowingPlan.hasTsTypeOverride(classField.meta)
              || !classField.kind.match(FVar(AccNormal, _))) {
              null;
            } else {
              final parent = stableNarrowedOrNonNullReceiver(receiver, state);
              parent == null ? null : FieldValue(parent,
                TypeUtil.fieldName(field));
            }
          default:
            null;
        };
      default:
        null;
    };
  }

  static function stableNarrowedOrNonNullReceiver(expression: TypedExpr,
      state: TsNarrowingState): Null<TsNarrowValueIdentity> {
    final direct = stableNonNullFieldReceiver(expression);
    if (direct != null)
      return direct;
    final unwrapped = unwrapNonCast(expression);
    return switch unwrapped.expr {
      case TLocal(variable)
        if (!TsNarrowingPlan.hasTsTypeOverride(variable.meta)
          && !NullishContract.forType(unwrapped.t).preservesUndefined
          && !NullishContract.forType(unwrapped.t).dynamicBoundary):
        final identity = LocalValue(variable.id);
        state.factFor(identity) != null ? identity : null;
      default:
        null;
    };
  }

  static function stableValueNonCast(expression: TypedExpr): Null<TsNarrowValueIdentity> {
    return switch unwrapNonCast(expression).expr {
      case TLocal(variable): LocalValue(variable.id);
      case TConst(TThis): ThisValue;
      case TConst(TString(value)): StringValue(value);
      case TConst(TInt(value)): IntValue(value);
      case TConst(TFloat(value)): FloatValue(value);
      case TConst(TBool(value)): BoolValue(value);
      case TField(receiver, field):
        final parent = stableValueNonCast(receiver);
        parent == null ? null : FieldValue(parent, TypeUtil.fieldName(field));
      default: null;
    };
  }

  static function stableNonNullableMapNonCast(expression: TypedExpr): Null<TsNarrowValueIdentity> {
    final valueType = TsNarrowingPlan.mapValueType(expression.t);
    return valueType != null
      && !NullishContract.forType(valueType)
        .haxeAllowsNull ? stableValueNonCast(expression) : null;
  }

  static function isRawSyntaxCall(expression: TypedExpr): Bool {
    return switch unwrapNonCast(expression).expr {
      case TCall(callee, _):
        switch unwrapNonCast(callee).expr {
          case TField(_, FStatic(_.get() => cl, _)): cl.module == "js.Syntax" || (cl.pack.length == 1
              && cl.pack[0] == "js" && cl.name == "Syntax");
          default:
            false;
        };
      default:
        false;
    };
  }

  static function calleeHasTsTypeOverride(callee: TypedExpr): Bool {
    return switch unwrapNonCast(callee).expr {
      case TField(_,
        FInstance(_, _,
          reference) | FStatic(_,
          reference) | FAnon(reference) | FClosure(_, reference)): final meta = reference.get()
          .meta; meta.has(':ts.returnType') || TsNarrowingPlan.hasTsTypeOverride(meta);
      case TLocal(variable):
        TsNarrowingPlan.hasTsTypeOverride(variable.meta);
      default:
        false;
    };
  }

  static function isNullConstantNonCast(expression: TypedExpr): Bool {
    return switch unwrapNonCast(expression).expr {
      case TConst(TNull): true;
      default: false;
    };
  }

  public static function unwrapNonCast(expression: TypedExpr): TypedExpr {
    var current = expression;
    while (current != null) {
      switch current.expr {
        case TMeta(_, inner) | TParenthesis(inner):
          current = inner;
        default:
          return current;
      }
    }
    return expression;
  }

  static function isNullConstant(expression: TypedExpr): Bool {
    return switch unwrap(expression).expr {
      case TConst(TNull): true;
      default: false;
    }
  }

  /**
   * Whether a default parameter initializer is a non-null literal constant
   * that `ExprEmitter.getFunctionBody` guards with `if (arg == null) arg = c;`.
   */
  static function isNonNullDefaultConstant(expression: TypedExpr): Bool {
    return switch unwrap(expression).expr {
      case TConst(TInt(_) | TFloat(_) | TString(_) | TBool(_)): true;
      default: false;
    };
  }

  /** Whether a Haxe local variable is a plain nullable binding without overrides. */
  static function isNarrowableLocalVariable(variable: TVar): Bool {
    final contract = NullishContract.forType(variable.t);
    return contract.haxeAllowsNull
      && !contract.preservesUndefined
      && !contract.dynamicBoundary
      && !TsNarrowingPlan.hasTsTypeOverride(variable.meta)
      && !hasExplicitTypeProjection(variable.t)
      && !hasExplicitTypeProjection(NullishContract.stripHaxeNull(variable.t));
  }

  /**
   * Fail-closed check that an assigned right-hand side is non-null in strict
   * TypeScript so `if (a == null) a = rhs;` narrows `a` identically in both
   * `TsNarrowingPlan` and TypeScript control-flow analysis.
   */
  static function isGuaranteedNonNullValue(expression: TypedExpr,
      state: TsNarrowingState): Bool {
    final unwrapped = unwrap(expression);
    if (isNullConstant(unwrapped) || isRawSyntaxExpression(unwrapped)
      || TypeUtil.isNativeArrayRemovalCall(unwrapped))
      return false;
    if (hasExplicitTypeProjection(unwrapped.t))
      return false;
    if (isKnownInState(unwrapped, state))
      return true;
    return switch unwrapped.expr {
      case TConst(TInt(_) | TFloat(_) | TString(_) | TBool(_)) |
        TObjectDecl(_) | TArrayDecl(_) | TNew(_, _, _) | TFunction(_):
        true;
      case TIf(condition, thenExpr, elseExpr):
        if (elseExpr == null) {
          false;
        } else {
          final branchState = state.applyAll(collectEffects(condition));
          isGuaranteedNonNullValue(thenExpr,
            branchState) && isGuaranteedNonNullValue(elseExpr, branchState)
          ;
        }
      case TBlock(elements):
        if (elements.length == 0) {
          false;
        } else {
          var blockState = state;
          for (index in 0...elements.length - 1)
            blockState = blockState.applyAll(collectEffects(elements[index]));
          isGuaranteedNonNullValue(elements[elements.length - 1], blockState);
        }
      case TLocal(variable): if (TsNarrowingPlan.hasTsTypeOverride(variable.meta)
          || hasExplicitTypeProjection(variable.t)) return false; final declared = NullishContract.forType(variable.t); !declared.haxeAllowsNull && !declared.preservesUndefined && !declared.dynamicBoundary && hasNonNullTsType(unwrapped.t);
      case TField(_, FDynamic(_)):
        false;
      case TField(_, field): !isOptionalField(field) && !fieldHasExplicitTsType(field) && hasNonNullTsType(unwrapped.t);
      case TCall(callee, _): final unwrappedCallee = unwrap(callee); final calleeSafe = switch unwrappedCallee.expr {
          case TField(_, FDynamic(_)):
            false;
          case TField(_, field):
            !fieldHasExplicitTsReturnOrType(field);
          case TLocal(variable): !TsNarrowingPlan.hasTsTypeOverride(variable.meta) && !hasExplicitTypeProjection(variable.t);
          default:
            !hasExplicitTypeProjection(unwrappedCallee.t);
        }; calleeSafe && hasNonNullTsType(unwrapped.t);
      case TBinop(OpAdd | OpSub | OpMult | OpDiv | OpMod | OpShl | OpShr | OpUShr | OpAnd | OpOr | OpXor | OpEq | OpNotEq | OpGt | OpGte | OpLt | OpLte | OpBoolAnd | OpBoolOr,
        _, _):
        hasNonNullTsType(unwrapped.t);
      case TUnop(OpNeg | OpNegBits | OpNot | OpIncrement | OpDecrement, _, _):
        hasNonNullTsType(unwrapped.t);
      default:
        false;
    };
  }

  static function hasNonNullTsType(type: Type): Bool {
    if (hasExplicitTypeProjection(type))
      return false;
    final contract = NullishContract.forType(type);
    if (contract.haxeAllowsNull || contract.preservesUndefined
      || contract.dynamicBoundary)
      return false;
    return switch Context.follow(type) {
      case TMono(ref) if (ref.get() == null): false;
      case TDynamic(_): false;
      default: true;
    };
  }

  static function hasExplicitTypeProjection(type: Type, depth = 0): Bool {
    if (depth > 32)
      return true;
    if (TypeUtil.explicitTypeProjection(type) != null)
      return true;
    return switch type {
      case TType(ref, _):
        final def = ref.get();
        if (TypeUtil.stringMetadata(def.meta, ':ts.type') != null
          || TypeUtil.stringMetadata(def.meta, ':genes.type') != null)
          return true;
        hasExplicitTypeProjection(Context.follow(type), depth + 1);
      case TLazy(resolve):
        hasExplicitTypeProjection(resolve(), depth + 1);
      case TMono(ref) if (ref.get() != null):
        hasExplicitTypeProjection(ref.get(), depth + 1);
      default:
        false;
    };
  }

  static function isRawSyntaxExpression(expression: TypedExpr): Bool {
    return switch expression.expr {
      case TCall({expr: TIdent('__js__')}, _):
        true;
      case TCall({
        expr: TField(_,
          FStatic(_.get() => {module: 'js.Syntax'}, _.get() => {name: 'code'}))
      }, _):
        true;
      default:
        false;
    };
  }

  static function fieldHasExplicitTsType(field: FieldAccess): Bool {
    return switch field {
      case FInstance(_, _, cf) | FStatic(_, cf) | FAnon(cf): final meta = cf.get()
          .meta; meta.has(':ts.type') || meta.has(':genes.type');
      default:
        false;
    };
  }

  static function fieldHasExplicitTsReturnOrType(field: FieldAccess): Bool {
    return switch field {
      case FInstance(_, _, cf) | FStatic(_, cf) | FAnon(cf): final meta = cf.get()
          .meta; meta.has(':ts.returnType') || meta.has(':genes.returnType') || meta.has(':ts.type') || meta.has(':genes.type');
      default:
        false;
    };
  }

  static function unwrap(expression: TypedExpr): TypedExpr {
    var current = expression;
    while (current != null) {
      switch current.expr {
        case TMeta(_, inner) | TParenthesis(inner) | TCast(inner, null):
          current = inner;
        default:
          return current;
      }
    }
    return expression;
  }
}
#end
