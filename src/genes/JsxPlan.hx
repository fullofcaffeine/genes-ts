package genes;

import haxe.macro.Context;
import haxe.macro.Expr.Position;
import haxe.macro.Type;
import haxe.ds.ObjectMap;
import genes.BindingIdentity.CompilerCapabilityId;

using haxe.macro.TypedExprTools;

/** The output capability selected for target-neutral JSX intent. */
enum abstract JsxEmissionProfile(String) to String {
  /** TypeScript source keeps JSX syntax and uses the automatic JSX runtime. */
  var TsxAutomatic = "tsx-automatic";

  /** TypeScript source keeps JSX syntax and expects `React.createElement`. */
  var TsxClassic = "tsx-classic";

  /** JavaScript source keeps JSX syntax with all Haxe types erased. */
  var JavaScriptJsxAutomatic = "jsx-automatic";

  /** Plain TypeScript source lowers intent directly to `createElement`. */
  var TypeScriptCreateElement = "typescript-create-element";

  /** Classic Genes JavaScript lowers intent directly to `createElement`. */
  var ClassicCreateElement = "classic-create-element";
}

/** Target-neutral identity of a JSX tag. */
enum JsxTagIntent {
  /** A compile-time intrinsic such as `div` or `my-element`. */
  IntrinsicTag(name: String, expression: TypedExpr);

  /** A runtime string whose intrinsic tag is selected dynamically. */
  DynamicIntrinsicTag(expression: TypedExpr);

  /** A component value such as an imported `Button` function. */
  ComponentTag(expression: TypedExpr);
}

/** Target-neutral JSX property semantics, before target spelling is chosen. */
enum JsxPropIntent {
  NamedProp(name: String, value: TypedExpr, source: JsxValueSource);
  SpreadProp(expression: TypedExpr, source: JsxValueSource);
}

/** One child plus the runtime location from which its value must be read. */
enum JsxChildIntent {
  ChildIntent(expression: TypedExpr, source: JsxValueSource);
}

/**
 * Separates semantic marker meaning from evaluation provenance.
 *
 * `DirectValue` means the semantic expression has not already been evaluated.
 * `RuntimeValuePath` means Haxe lifted marker data into a local; printers must
 * read that local path instead of inlining the initializer and duplicating its
 * side effects. Paths are target-neutral and preserve array/field order.
 */
enum JsxValueSource {
  DirectValue;
  RuntimeValuePath(root: TypedExpr, path: Array<JsxValueAccess>);
}

/** One target-neutral access segment within an already-evaluated marker value. */
enum JsxValueAccess {
  JsxObjectField(name: String);
}

/**
 * One validated JSX expression recovered from the typed Haxe marker protocol.
 *
 * The arrays retain Haxe evaluation order. Emitters may choose TSX syntax or a
 * runtime call, but they must not reinterpret tag, property, or child meaning.
 */
enum JsxIntent {
  ElementIntent(tag: JsxTagIntent, props: Array<JsxPropIntent>,
    children: Array<JsxChildIntent>, pos: Position);
  FragmentIntent(children: Array<JsxChildIntent>, pos: Position);
}

/**
 * The typed calls in the internal JSX marker protocol.
 *
 * `genes.react.ReactDiagnosticsMacro` reads the HXX root kinds to find an
 * authored element or fragment that becomes a list item.
 */
enum JsxMarkerKind {
  ElementMarker;
  FragmentMarker;
  HxxElementMarker;
  HxxFragmentMarker;
  HxxChildElementMarker;
  HxxChildFragmentMarker;
}

/**
 * Compiler-owned identity of one nested element or fragment created by HXX.
 *
 * Why: a source range says where an expression came from, not who created it.
 * Authored code and another macro may legitimately share or copy that range.
 * Removing a local therefore needs a fact that only the HXX child conversion
 * creates.
 *
 * What/How: the parser emits a distinct extern static call for direct nested
 * markup. Haxe retains the exact call, owner, and field objects in its typed
 * tree. The plan records those objects for this compilation only; paths and
 * names locate the internal protocol declaration but never authorize a local
 * substitution by themselves.
 */
private typedef HxxChildMarkerIdentity = {
  final kind: JsxMarkerKind;
  final call: TypedExpr;
  final owner: Ref<ClassType>;
  final field: Ref<ClassField>;
}

/** Every declaration and traversed read of one exact local in this request. */
private final class JsxLocalUseInventory {
  public final local: TVar;
  public final declarations: Array<{
    final declaration: TypedExpr;
    final initializer: Null<TypedExpr>;
  }> = [];
  public final occurrences: Array<TypedExpr> = [];

  public function new(local: TVar) {
    this.local = local;
  }
}

/** One static HXX element worth checking for the bounded props projection. */
private typedef JsxSourcePropsCandidate = {
  final marker: TypedExpr;
  final rootOccurrence: TypedExpr;
  final local: TVar;
  final props: Array<JsxPropIntent>;
}

/** One exact named property within a fully accounted HXX carrier. */
@:noCompletion
final class JsxSourcePropFact {
  public final name: String;
  public final value: TypedExpr;
  public final root: TypedExpr;
  public final path: Array<JsxValueAccess>;
  public final mappingPos: Position;

  public function new(name: String, value: TypedExpr, root: TypedExpr,
      path: Array<JsxValueAccess>) {
    this.name = name;
    this.value = value;
    this.root = root;
    this.path = path.copy();
    mappingPos = value.pos;
  }
}

/**
 * One immutable permission for the narrow source-props representation change.
 *
 * The HXX candidate marker is deliberately not authority: another macro can
 * mint it with `@:privateAccess`. The fact exists only when the complete typed
 * module proves one declaration, one static marker consumer, one exact inline
 * linked carrier, and no other occurrence of the carrier local.
 */
@:noCompletion
final class JsxSourcePropsFact {
  public final local: TVar;
  public final declaration: TypedExpr;
  public final initializer: TypedExpr;
  public final marker: TypedExpr;
  public final rootOccurrence: TypedExpr;
  public final props: Array<JsxSourcePropFact>;

  public function new(local: TVar, declaration: TypedExpr,
      initializer: TypedExpr, marker: TypedExpr, rootOccurrence: TypedExpr,
      props: Array<JsxSourcePropFact>) {
    this.local = local;
    this.declaration = declaration;
    this.initializer = initializer;
    this.marker = marker;
    this.rootOccurrence = rootOccurrence;
    this.props = props.copy();
  }
}

/** Exact function-like owner used only while proving one source rewrite. */
private enum SourceInlineFunctionOwner {
  FunctionOwner(func: TFunc);
  MemberRootOwner(root: TypedExpr);
}

/** Exact lexical region shared by a removable declaration and its sole use. */
private typedef SourceInlineScope = {
  final functionOwner: SourceInlineFunctionOwner;
  final block: TypedExpr;
  final functionOrdinal: Int;
  final blockOrdinal: Int;
}

/** Closed set of parent statements admitted by the first sound rewrite. */
private enum SourceInlineParentSite {
  DirectReturn(statement: TypedExpr);
  DirectLocalInitializer(owner: TVar, declaration: TypedExpr);
  DirectLocalAssignment(owner: TVar, assignment: TypedExpr);
}

/**
 * One exact HXX child declaration that a source-JSX profile may remove.
 *
 * Why: looking up an initializer by `TVar.id` allowed any occurrence of that
 * local to trigger substitution. This record instead connects one declaration,
 * one typed marker, and one direct child occurrence in one function and block.
 *
 * What: object-valued fields are occurrence identities from Haxe's typed tree;
 * `childId` is the stable variable identity. Positions are retained only for
 * source maps and diagnostics. They never decide ownership or equality.
 *
 * How: `JsxPlan` creates facts in deterministic traversal order. Source
 * emitters consume them through exact declaration/child-expression maps, while
 * createElement profiles never receive a consumer.
 */
@:noCompletion
final class JsxSourceInlineFact {
  public final child: TVar;
  public final childId: Int;
  public final declaration: TypedExpr;
  public final initializer: TypedExpr;
  public final marker: HxxChildMarkerIdentity;
  public final childValue: TypedExpr;
  public final soleLocalUse: TypedExpr;
  public final parentMarker: TypedExpr;
  public final parentSite: SourceInlineParentSite;
  public final scope: SourceInlineScope;
  public final declarationIndex: Int;
  public final parentIndex: Int;
  public final childOrdinal: Int;
  public final mappingPos: Position;

  public function new(child: TVar, declaration: TypedExpr,
      initializer: TypedExpr, marker: HxxChildMarkerIdentity,
      childValue: TypedExpr, soleLocalUse: TypedExpr, parentMarker: TypedExpr,
      parentSite: SourceInlineParentSite, scope: SourceInlineScope,
      declarationIndex: Int, parentIndex: Int, childOrdinal: Int,
      mappingPos: Position) {
    this.child = child;
    childId = child.id;
    this.declaration = declaration;
    this.initializer = initializer;
    this.marker = marker;
    this.childValue = childValue;
    this.soleLocalUse = soleLocalUse;
    this.parentMarker = parentMarker;
    this.parentSite = parentSite;
    this.scope = scope;
    this.declarationIndex = declarationIndex;
    this.parentIndex = parentIndex;
    this.childOrdinal = childOrdinal;
    this.mappingPos = mappingPos;
  }
}

/**
 * Per-emitter accounting for exact source-inline facts.
 *
 * The semantic plan stays immutable and may serve both `.tsx` and `.jsx`.
 * Each source emitter gets its own small consumer, which rejects duplicate or
 * incomplete declaration/use consumption before the output transaction can
 * commit. This mutable counter is publication validation, not a second source
 * of rewrite semantics.
 */
@:noCompletion
final class JsxSourceInlineConsumer {
  final facts: Array<JsxSourceInlineFact>;
  final byDeclaration = new ObjectMap<TypedExpr, JsxSourceInlineFact>();
  final byChildValue = new ObjectMap<TypedExpr, JsxSourceInlineFact>();
  final omitted = new ObjectMap<TypedExpr, Bool>();
  final substituted = new ObjectMap<TypedExpr, Bool>();

  public function new(facts: Array<JsxSourceInlineFact>) {
    this.facts = facts;
    for (fact in facts) {
      byDeclaration.set(fact.declaration, fact);
      byChildValue.set(fact.childValue, fact);
    }
  }

  /** Returns the initializer only for the exact planned declaration object. */
  public function initializerForDeclaration(declaration: TypedExpr): Null<TypedExpr> {
    final fact = byDeclaration.get(declaration);
    if (fact == null)
      return null;
    if (omitted.exists(declaration))
      return
        CompilerDiagnostic.fail('[GTS-JSX-SOURCE-INLINE-004] A planned HXX child declaration was '
        + 'omitted more than once. This is a compiler emission error.',
        fact.mappingPos);
    omitted.set(declaration, true);
    return fact.initializer;
  }

  /** Returns the initializer only for the exact planned direct child object. */
  public function initializerForChildValue(childValue: TypedExpr): Null<TypedExpr> {
    final fact = byChildValue.get(childValue);
    if (fact == null)
      return null;
    if (substituted.exists(childValue))
      return
        CompilerDiagnostic.fail('[GTS-JSX-SOURCE-INLINE-004] A planned HXX child value was '
        + 'substituted more than once. This is a compiler emission error.',
        fact.mappingPos);
    substituted.set(childValue, true);
    return fact.initializer;
  }

  /** Ensures every accepted fact changed exactly one declaration and one use. */
  public function validate(): Void {
    #if genes.jsx_source_inline_test_fail_after_emission
    // This private test hook fails after source emission has consumed a real
    // fact. It lets the transaction fixture prove that even a late compiler
    // consistency error cannot publish half-rewritten JSX. Normal builds never
    // define it, so it cannot affect planning or generated source.
    if (facts.length > 0)
      CompilerDiagnostic.fail('[GTS-JSX-SOURCE-INLINE-004] Injected source-inline consumption '
        + 'failure for output-transaction evidence.',
        facts[0].mappingPos);
    #end
    for (fact in facts) {
      if (!omitted.exists(fact.declaration)
        || !substituted.exists(fact.childValue)) {
        CompilerDiagnostic.fail('[GTS-JSX-SOURCE-INLINE-004] A planned HXX child rewrite was only '
          + 'partly emitted. Both its exact declaration and exact child use '
          + 'must be consumed once.',
          fact.mappingPos);
      }
    }
  }
}

/**
 * Per-source-emitter accounting for exact ordinary-props projections.
 *
 * The immutable plan decides whether a representation change is legal. This
 * consumer only proves that one emitter changed every planned occurrence once:
 * the marker, declaration/initializer, and each linked field read. A partial
 * or duplicate rewrite fails before the staged output transaction commits.
 */
@:noCompletion
final class JsxSourcePropsConsumer {
  final facts: Array<JsxSourcePropsFact>;
  final byMarker = new ObjectMap<TypedExpr, JsxSourcePropsFact>();
  final byDeclaration = new ObjectMap<TypedExpr, JsxSourcePropsFact>();
  final consumedMarkers = new ObjectMap<TypedExpr, Bool>();
  final consumedDeclarations = new ObjectMap<TypedExpr, Bool>();
  final consumedProps = new ObjectMap<JsxSourcePropFact, Bool>();

  public function new(facts: Array<JsxSourcePropsFact>) {
    this.facts = facts;
    for (fact in facts) {
      byMarker.set(fact.marker, fact);
      byDeclaration.set(fact.declaration, fact);
    }
  }

  /** Accounts for the exact static HXX root selected by the plan. */
  public function consumeMarker(marker: TypedExpr): Void {
    final fact = byMarker.get(marker);
    if (fact == null)
      return;
    if (consumedMarkers.exists(marker))
      CompilerDiagnostic.fail('[GTS-JSX-SOURCE-PROPS-003] A planned HXX props marker was '
        + 'emitted more than once. This is a compiler emission error.',
        marker.pos);
    consumedMarkers.set(marker, true);
  }

  /** Returns ordinary named fields only for the exact planned declaration. */
  public function propsForDeclaration(declaration: TypedExpr, local: TVar,
      initializer: TypedExpr): Null<Array<JsxSourcePropFact>> {
    final fact = byDeclaration.get(declaration);
    if (fact == null)
      return null;
    if (fact.local.id != local.id || fact.initializer != initializer)
      return
        CompilerDiagnostic.fail('[GTS-JSX-SOURCE-PROPS-003] A planned HXX props declaration no '
        + 'longer owns its exact local and initializer.',
        declaration.pos);
    if (consumedDeclarations.exists(declaration))
      return
        CompilerDiagnostic.fail('[GTS-JSX-SOURCE-PROPS-003] A planned HXX props declaration was '
        + 'emitted more than once. This is a compiler emission error.',
        declaration.pos);
    consumedDeclarations.set(declaration, true);
    return fact.props.copy();
  }

  /**
   * Returns the carrier local only for one exact planned linked-field read.
   *
   * Paths are compared segment by segment because intent parsing reconstructs
   * immutable path arrays for each emitter. Typed roots and values still use
   * exact compiler-owned object identity; names and positions never authorize
   * a match.
   */
  public function localForFieldRead(marker: TypedExpr, root: TypedExpr,
      path: Array<JsxValueAccess>, name: String, value: TypedExpr): Null<TVar> {
    final fact = byMarker.get(marker);
    if (fact == null)
      return null;
    for (prop in fact.props) {
      if (prop.name != name
        || prop.value != value
        || prop.root != root
        || !samePath(prop.path, path))
        continue;
      if (consumedProps.exists(prop))
        return
          CompilerDiagnostic.fail('[GTS-JSX-SOURCE-PROPS-003] A planned HXX property read was '
          + 'emitted more than once. This is a compiler emission error.',
          prop.mappingPos);
      consumedProps.set(prop, true);
      return fact.local;
    }
    return null;
  }

  /** Ensures every accepted representation change was emitted completely. */
  public function validate(): Void {
    #if genes.jsx_source_props_test_fail_after_emission
    if (facts.length > 0)
      CompilerDiagnostic.fail('[GTS-JSX-SOURCE-PROPS-003] Injected source-props consumption '
        + 'failure for output-transaction evidence.',
        facts[0].marker.pos);
    #end
    for (fact in facts) {
      if (!consumedMarkers.exists(fact.marker)
        || !consumedDeclarations.exists(fact.declaration))
        CompilerDiagnostic.fail('[GTS-JSX-SOURCE-PROPS-003] A planned HXX props rewrite was only '
          + 'partly emitted. Its exact marker and declaration must be consumed '
          + 'once.',
          fact.marker.pos);
      for (prop in fact.props)
        if (!consumedProps.exists(prop))
          CompilerDiagnostic.fail('[GTS-JSX-SOURCE-PROPS-003] A planned HXX property read was not '
            + 'consumed by the source emitter.',
            prop.mappingPos);
    }
  }

  static function samePath(left: Array<JsxValueAccess>,
      right: Array<JsxValueAccess>): Bool {
    if (left.length != right.length)
      return false;
    for (index in 0...left.length)
      switch [left[index], right[index]] {
        case [JsxObjectField(leftName), JsxObjectField(rightName)]
          if (leftName == rightName):
        default:
          return false;
      }
    return true;
  }
}

/**
 * Explicit capability contract for emitting a `JsxPlan`.
 *
 * Why: JSX used to be recognized only while the TypeScript printer was already
 * writing source. Classic Genes therefore emitted opaque marker calls with no
 * runtime implementation, and unsupported configurations could leave a partial
 * output tree.
 *
 * What: the policy selects one named output profile and, when direct runtime
 * calls are required, one React-compatible namespace module. The default is
 * `react`; `-D genes.react.jsx_runtime_module=none` deliberately disables that
 * capability, while another module specifier opts into a compatible factory.
 *
 * How: `Generator` validates every reachable module before opening output
 * writers. `DependencyPlanBuilder` records the namespace import as a runtime
 * edge, and emitters resolve the collision-safe binding from `Dependencies`.
 * TSX automatic output needs no namespace unless it contains a dynamic string
 * tag; TSX classic and both createElement profiles always need one.
 */
class JsxCapabilityPolicy {
  public static final RUNTIME_IMPORT_RULE = "runtime.jsx-factory";
  public static final DEFAULT_RUNTIME_MODULE = "react";
  public static final INTERNAL_RUNTIME_BINDING = "React__genes_jsx";
  public static final CLASSIC_TSX_BINDING = "React";

  public final profile: JsxEmissionProfile;
  public final runtimeModule: Null<String>;
  public final runtimeBindingName: String;

  public static function current(): JsxCapabilityPolicy {
    final profile: JsxEmissionProfile = if (Genes.outExtension == '.jsx')
      JavaScriptJsxAutomatic else if (!Context.defined('genes.ts'))
      ClassicCreateElement else if (Genes.outExtension == '.tsx')
      Context.defined('genes.ts.jsx_classic') ? TsxClassic : TsxAutomatic else
      TypeScriptCreateElement;

    final configured = Context.definedValue('genes.react.jsx_runtime_module');
    final normalized = configured == null ? null : StringTools.trim(configured);
    final runtimeModule = if (normalized == null || normalized.length == 0)
      DEFAULT_RUNTIME_MODULE else if (normalized.toLowerCase() == 'none')
      null else normalized;
    final binding = profile == TsxClassic ? CLASSIC_TSX_BINDING : INTERNAL_RUNTIME_BINDING;
    return new JsxCapabilityPolicy(profile, runtimeModule, binding);
  }

  function new(profile: JsxEmissionProfile, runtimeModule: Null<String>,
      runtimeBindingName: String) {
    this.profile = profile;
    this.runtimeModule = runtimeModule;
    this.runtimeBindingName = runtimeBindingName;
  }

  /** Whether this module needs a runtime namespace import for its JSX intent. */
  public function requiresRuntimeNamespace(plan: JsxPlan): Bool {
    if (!plan.hasIntents)
      return false;
    return switch profile {
      case TsxAutomatic | JavaScriptJsxAutomatic: plan.usesDynamicIntrinsicTag;
      case TsxClassic | TypeScriptCreateElement | ClassicCreateElement: true;
    }
  }

  /** Fails at the source marker before any output writer is opened. */
  public function validate(plan: JsxPlan): Void {
    if (!requiresRuntimeNamespace(plan) || runtimeModule != null)
      return;
    CompilerDiagnostic.fail('[GTS-JSX-CAPABILITY-001] JSX profile `'
      + profile
      + '` requires '
      + 'a React-compatible namespace exposing createElement and Fragment. '
      + 'Remove `-D genes.react.jsx_runtime_module=none` or configure that '
      + 'define with a compatible module specifier.',
      plan.firstPosition);
  }

  /**
   * Returns the alias chosen by the shared dependency allocator.
   *
   * Looking up the projected edge, instead of printing a hard-coded name,
   * preserves collision handling when a Haxe module already owns the preferred
   * runtime identifier.
   */
  public function resolveRuntimeBinding(dependencies: Dependencies,
      plan: JsxPlan): Null<String> {
    if (!requiresRuntimeNamespace(plan))
      return null;
    validate(plan);
    final binding = dependencies.resolveCapability(CompilerCapabilityId.JsxRuntimeNamespace);
    if (binding != null) {
      if (profile == TsxClassic && binding != CLASSIC_TSX_BINDING) {
        CompilerDiagnostic.fail('[GTS-JSX-CAPABILITY-003] Classic TSX requires the '
          + '`React` namespace, but that identifier collides in this '
          + 'module. Use the automatic JSX runtime or rename the '
          + 'conflicting Haxe declaration/import.',
          plan.firstPosition);
      }
      return binding;
    }
    return
      CompilerDiagnostic.fail('[GTS-JSX-CAPABILITY-002] JSX runtime dependency was not projected for profile `'
      + profile
      + '`. This is a compiler planning error.',
      plan.firstPosition);
  }
}

/**
 * Immutable module-level JSX semantic plan shared by TypeScript and JavaScript.
 *
 * Why: macros intentionally lower inline markup and `jsx("...")` templates to
 * a small extern marker protocol so Haxe can type every embedded expression.
 * Parsing that protocol inside one target printer made imports, validation,
 * evaluation order, and classic compatibility depend on printer traversal.
 *
 * What: the plan classifies intrinsic, dynamic-intrinsic, and component tags;
 * ordered named/spread properties; fragments; children; evaluation origins;
 * marker classification; and whether nested markup fills a required `children`
 * property. It records local initializers because the typer—or reviewed
 * migration code—may lift marker containers into locals. Their field values
 * must then be read, not inlined and evaluated a second time.
 *
 * How: `build` first records the exact expression surface available to
 * implementation emitters, then inventories declarations, initializers, and
 * every traversed local occurrence by stable `TVar.id`. Later passes validate
 * markers, record permitted carrier paths, reject extra carrier use, admit an
 * ordinary props projection only through exact use, shape, and output-surface
 * accounting, and plan the separate exact HXX nested-child rewrites for source
 * JSX. `intentForCall` is reused during printing, but performs no target
 * choice. Invalid marker shapes or ownership violations fail with stable IDs
 * and their original Haxe source position.
 */
class JsxPlan {
  final localInitializers: Map<Int, TypedExpr> = [];
  final localUseInventory: Map<Int, JsxLocalUseInventory> = [];
  final sourcePropsCandidates: Array<JsxSourcePropsCandidate> = [];
  final sourcePropsFacts: Array<JsxSourcePropsFact> = [];
  final implementationExpressions = new TypedExprMap<Bool>();
  final sourceInlineFacts: Array<JsxSourceInlineFact> = [];
  final sourceInlineByChildId: Map<Int, JsxSourceInlineFact> = [];
  final sourceInlineByDeclaration = new ObjectMap<TypedExpr,
    JsxSourceInlineFact>();
  final sourceInlineByChildValue = new ObjectMap<TypedExpr,
    JsxSourceInlineFact>();
  final sourceInlineByMarker = new ObjectMap<TypedExpr, JsxSourceInlineFact>();
  final carrierLocalIds: Map<Int, Bool> = [];
  final allowedCarrierUses = new ObjectMap<TypedExpr, Bool>();
  final validatedComponentProps = new ObjectMap<TypedExpr, Type>();
  final componentPropsTypeReferences: Array<{
    final type: Type;
    final pos: Position;
  }> = [];
  final requiredNestedChildren = new ObjectMap<TypedExpr, Bool>();
  final undeclaredAttributesByTag = new ObjectMap<TypedExpr, Array<String>>();
  var intentCount = 0;
  var dynamicIntrinsic = false;
  var collectingCarrierUses = false;
  var firstIntentPosition: Null<Position> = null;

  public var hasIntents(get, never): Bool;
  public var usesDynamicIntrinsicTag(get, never): Bool;
  public var firstPosition(get, never): Position;

  /** True when a local exists only to retain a typed JSX carrier record. */
  public function isCarrierLocal(id: Int): Bool {
    return carrierLocalIds.exists(id);
  }

  /** True only for an exact local owned by a validated HXX child fact. */
  public function isSourceInlineChild(local: TVar): Bool {
    return sourceInlineByChildId.exists(local.id);
  }

  /**
   * Creates one occurrence-based source-emission view of the immutable facts.
   *
   * Source-preserving `.tsx` and `.jsx` profiles call this once. Plain `.ts`
   * and classic `.js` keep the established explicit createElement sequence and
   * must not request a consumer.
   */
  public function sourceInlineConsumer(profile: JsxEmissionProfile): JsxSourceInlineConsumer {
    switch profile {
      case TsxAutomatic | TsxClassic | JavaScriptJsxAutomatic:
      case TypeScriptCreateElement | ClassicCreateElement:
        return
          CompilerDiagnostic.fail('[GTS-JSX-SOURCE-INLINE-006] A createElement output profile '
          + 'attempted to consume source-only HXX rewrite facts. This is a '
          + 'compiler configuration error.',
          firstPosition);
    }
    return new JsxSourceInlineConsumer(sourceInlineFacts.copy());
  }

  /** Creates one exact accounting view for source-only props projections. */
  public function sourcePropsConsumer(profile: JsxEmissionProfile): JsxSourcePropsConsumer {
    switch profile {
      case TsxAutomatic | TsxClassic | JavaScriptJsxAutomatic:
      case TypeScriptCreateElement | ClassicCreateElement:
        return
          CompilerDiagnostic.fail('[GTS-JSX-SOURCE-PROPS-004] A createElement output profile '
          + 'attempted to consume source-only HXX props facts. This is a '
          + 'compiler configuration error.',
          firstPosition);
    }
    return new JsxSourcePropsConsumer(sourcePropsFacts.copy());
  }

  /**
   * Returns the Haxe-specialized property contract recorded by validation.
   *
   * The typed tag expression is the identity: the plan and emitter share the
   * same compiler-owned AST object. Source positions remain diagnostic facts
   * and are not used as keys, because generated expressions can legitimately
   * share a position.
   */
  public function componentPropsType(tag: JsxTagIntent): Null<Type> {
    return switch tag {
      case ComponentTag(expression):
        validatedComponentProps.get(expression);
      default: null;
    }
  }

  /**
   * Returns specialized component prop types that typed `createElement` output
   * will print as explicit generic arguments.
   *
   * Only expressions on the emittable implementation surface are recorded, so
   * `@:genes.compilerInternal` planning helpers never leak phantom type imports.
   */
  public function referencedComponentPropsTypes(): Array<{
    final type: Type;
    final pos: Position;
  }> {
    return componentPropsTypeReferences.copy();
  }

  /**
   * Reports when nested markup supplies a required `children` property.
   *
   * Why: React accepts children either in the property object or as later
   * `createElement` arguments, but TypeScript's low-level overload checks a
   * required `children` field only in the property object. HXX already proved
   * the nested values satisfy that field, so the createElement printer needs
   * this fact to preserve the same legal contract as TSX.
   *
   * What/How: validation records the fact against the original typed tag
   * expression. This lookup exposes only the result; printers do not inspect
   * component fields or optional-spread metadata again.
   */
  public function nestedChildrenSupplyRequiredProperty(tag: JsxTagIntent): Bool {
    return requiredNestedChildren.exists(tagExpression(tag));
  }

  /**
   * Returns the `aria-*` and `data-*` names that a component tag sets although
   * the component does not declare them, in source order.
   *
   * Why: TypeScript accepts such a name in JSX syntax without a check. The
   * property object of `createElement` has no such rule, so there TypeScript
   * reports a name that the component's props type does not have. HXX has
   * already checked the names and their values, so the createElement printer
   * needs only the list to give TypeScript a complete props type.
   */
  public function undeclaredAttributes(tag: JsxTagIntent): Array<String> {
    final names = undeclaredAttributesByTag.get(tagExpression(tag));
    return names == null ? [] : names;
  }

  public static function build(module: Module): JsxPlan {
    final plan = new JsxPlan();
    if (!hasAnyJsxMarker(module))
      return plan;
    var checker: Null<JsxTypeChecker> = null;
    plan.visitImplementationExpressions(module,
      expression -> plan.implementationExpressions.set(expression, true));
    plan.visitModuleExpressions(module, expression -> {
      switch expression.expr {
        case TVar(variable, initializer) if (initializer != null):
          plan.localInitializers.set(variable.id, initializer);
          final inventory = plan.inventoryFor(variable);
          inventory.declarations.push({
            declaration: expression,
            initializer: initializer
          });
        case TVar(variable, null):
          plan.inventoryFor(variable).declarations.push({
            declaration: expression,
            initializer: null
          });
        case TLocal(variable):
          // Count traversal occurrences, not distinct expression objects. A
          // macro may reuse one TypedExpr in multiple parent positions.
          plan.inventoryFor(variable).occurrences.push(expression);
        default:
      }
    });
    plan.collectingCarrierUses = true;
    plan.visitModuleExpressions(module, expression -> {
      final intent = plan.intentForExpression(expression);
      if (intent == null)
        return;
      if (checker == null)
        checker = new JsxTypeChecker(module.jsxProviderSchemas());
      final validation = checker.validate(intent);
      if (validation.componentPropsType != null)
        switch intent {
          case ElementIntent(tag, _, _, intentPos):
            plan.validatedComponentProps.set(tagExpression(tag),
              validation.componentPropsType);
            if (plan.implementationExpressions.exists(expression))
              plan.componentPropsTypeReferences.push({
              type: validation.componentPropsType,
              pos: intentPos
            });
          default:
        }
      if (validation.nestedChildrenSupplyRequiredProperty)
        switch intent {
          case ElementIntent(tag, _, _, _):
            plan.requiredNestedChildren.set(tagExpression(tag), true);
          default:
        }
      if (validation.undeclaredAttributes.length > 0)
        switch intent {
          case ElementIntent(tag, _, _, _):
            plan.undeclaredAttributesByTag.set(tagExpression(tag),
              validation.undeclaredAttributes);
          default:
        }
      plan.intentCount++;
      final pos = intentPosition(intent);
      if (plan.firstIntentPosition == null)
        plan.firstIntentPosition = pos;
      switch intent {
        case ElementIntent(DynamicIntrinsicTag(_), _, _, _):
          plan.dynamicIntrinsic = true;
        default:
      }
      plan.collectSourcePropsCandidate(expression, intent);
    });
    plan.collectingCarrierUses = false;
    if (plan.carrierLocalIds.iterator().hasNext())
      plan.validateCarrierOwnership(module);
    plan.finalizeSourcePropsFacts();
    #if genes.jsx_source_props_test_fail_before_emission
    if (plan.sourcePropsFacts.length > 0)
      CompilerDiagnostic.fail('[GTS-JSX-SOURCE-PROPS-002] Injected source-props planning '
        + 'failure for output-transaction evidence.',
        plan.sourcePropsFacts[0].marker.pos);
    #end
    if (plan.intentCount > 0) {
      plan.planSourceInlineLocals(module);
      plan.validateSourceInlineFacts();
    }
    return plan;
  }

  static function hasAnyJsxMarker(module: Module): Bool {
    var found = false;
    function scan(expression: TypedExpr): Void {
      if (expression == null || found)
        return;
      switch expression.expr {
        case TConst(_) | TLocal(_) | TTypeExpr(_) | TIdent(_):
          return;
        case TCall(callee, _):
          if (markerKind(callee) != null) {
            found = true;
            return;
          }
        default:
      }
      genes.incremental.RequestMeasure.plannerNode();
      expression.iter(scan);
    }
    for (member in module.members) {
      if (found)
        break;
      switch member {
        case MClass(owner, _, fields):
          for (field in fields) {
            scan(field.expr);
            if (found)
              break;
          }
          if (!found)
            scan(owner.init);
        case MMain(expression):
          scan(expression);
        default:
      }
    }
    return found;
  }

  function new() {}

  function inventoryFor(local: TVar): JsxLocalUseInventory {
    final existing = localUseInventory.get(local.id);
    if (existing != null)
      return existing;
    final created = new JsxLocalUseInventory(local);
    localUseInventory.set(local.id, created);
    return created;
  }

  function get_hasIntents(): Bool {
    return intentCount > 0;
  }

  function get_usesDynamicIntrinsicTag(): Bool {
    return dynamicIntrinsic;
  }

  function get_firstPosition(): Position {
    return
      firstIntentPosition == null ? Context.currentPos() : firstIntentPosition;
  }

  /** Returns validated intent when `callee` is a marker, otherwise null. */
  public function intentForCall(callee: TypedExpr,
      arguments: Array<TypedExpr>): Null<JsxIntent> {
    final kind = markerKind(callee);
    return switch kind {
      case ElementMarker | HxxChildElementMarker:
        if (arguments.length != 3)
          markerError('GTS-JSX-INTENT-001',
            'Element marker expects tag, props, and children', callee.pos);
        final tag = tagIntent(arguments[0]);
        final props = propsIntent(arguments[1]);
        final children = childrenIntent(arguments[2]);
        ElementIntent(tag, props, children, arguments[0].pos);
      case HxxElementMarker:
        if (arguments.length != 4)
          markerError('GTS-JSX-INTENT-001',
            'HXX element marker expects candidate, tag, props, and children',
            callee.pos);
        requireHxxRootCandidate(arguments[0]);
        final tag = tagIntent(arguments[1]);
        final props = propsIntent(arguments[2]);
        final children = childrenIntent(arguments[3]);
        ElementIntent(tag, props, children, arguments[1].pos);
      case FragmentMarker | HxxChildFragmentMarker:
        if (arguments.length != 1)
          markerError('GTS-JSX-INTENT-002',
            'Fragment marker expects one children array', callee.pos);
        FragmentIntent(childrenIntent(arguments[0]), arguments[0].pos);
      case HxxFragmentMarker:
        if (arguments.length != 2)
          markerError('GTS-JSX-INTENT-002',
            'HXX fragment marker expects candidate and one children array',
            callee.pos);
        requireHxxRootCandidate(arguments[0]);
        FragmentIntent(childrenIntent(arguments[1]), arguments[1].pos);
      case null:
        null;
    }
  }

  /**
   * Recognizes the forgeable HXX source-projection candidate token.
   *
   * This exact field identity narrows analysis but grants no representation
   * authority. Complete local-use and carrier-shape accounting decide whether
   * a source props projection is legal.
   */
  function requireHxxRootCandidate(expression: TypedExpr): Void {
    final valid = switch unwrap(expression).expr {
      case TField(_, FStatic(_.get() => owner, _.get() => field)): owner.pack.join('.') == 'genes.react.internal' && owner.name == 'HxxRootCandidate' && field.name == 'issue';
      default: false;
    }
    if (!valid)
      markerError('GTS-JSX-INTENT-011',
        'HXX root marker requires the exact source-projection candidate',
        expression.pos);
  }

  /** True for a nested child marker after metadata/cast wrappers are removed. */
  public static function isMarkerCallExpression(expression: TypedExpr): Bool {
    return switch unwrap(expression).expr {
      case TCall(callee, _): markerName(callee) != null;
      default: false;
    }
  }

  /** Marker identity is based on the compiler-owned extern declaration. */
  public static function markerName(callee: TypedExpr): Null<String> {
    return switch markerKind(callee) {
      case ElementMarker | HxxElementMarker | HxxChildElementMarker: '__jsx';
      case FragmentMarker | HxxFragmentMarker | HxxChildFragmentMarker: '__frag';
      case null: null;
    }
  }

  /**
   * Classifies one exact field from the internal marker extern.
   *
   * This runs for every call of a module, so it reads the text of the two
   * references and not the declarations (`ref.get()` copies a complete
   * declaration, about 10 microseconds). The text of a class reference is
   * its package and name; the text of a field reference is the field name.
   */
  public static function markerKind(callee: TypedExpr): Null<JsxMarkerKind> {
    return switch unwrap(callee).expr {
      case TField(_, FStatic(owner, field))
        if (owner.toString() == 'genes.react.internal.Jsx'):
        switch field.toString() {
          case '__jsx': ElementMarker;
          case '__frag': FragmentMarker;
          case '__hxxJsx': HxxElementMarker;
          case '__hxxFrag': HxxFragmentMarker;
          case '__hxxChildJsx': HxxChildElementMarker;
          case '__hxxChildFrag': HxxChildFragmentMarker;
          default: null;
        }
      default: null;
    }
  }

  /** Shared wrapper removal used only to interpret the marker protocol. */
  public static function unwrap(expression: TypedExpr): TypedExpr {
    var current = expression;
    while (current != null) {
      switch current.expr {
        case TMeta(_, inner) | TCast(inner, null) | TParenthesis(inner):
          current = inner;
        default:
          return current;
      }
    }
    return expression;
  }

  public static function tagExpression(tag: JsxTagIntent): TypedExpr {
    return switch tag {
      case IntrinsicTag(_, expression) | DynamicIntrinsicTag(expression) |
        ComponentTag(expression):
        expression;
    }
  }

  static function intentPosition(intent: JsxIntent): Position {
    return switch intent {
      case ElementIntent(_, _, _, pos) | FragmentIntent(_, pos): pos;
    }
  }

  function intentForExpression(expression: TypedExpr): Null<JsxIntent> {
    return switch unwrap(expression).expr {
      case TCall(callee, arguments):
        final intent = intentForCall(callee, arguments);
        intent == null ? null : switch intent {
          case ElementIntent(tag, props, children, _):
            ElementIntent(tag, props, children, expression.pos);
          case FragmentIntent(children, _):
            FragmentIntent(children, expression.pos);
        };
      default: null;
    }
  }

  function tagIntent(expression: TypedExpr): JsxTagIntent {
    return switch unwrap(expression).expr {
      case TConst(TString(name)) if (isStringType(expression.t)):
        IntrinsicTag(name, expression);
      default:
        if (isStringType(expression.t)) DynamicIntrinsicTag(expression) else
          ComponentTag(expression);
    }
  }

  function childrenIntent(expression: TypedExpr): Array<JsxChildIntent> {
    final sourceRoot = markerLocalSource(expression);
    final resolved = resolveMarkerLocal(expression);
    return readChildren(resolved, sourceRoot, [], 0);
  }

  function propsIntent(expression: TypedExpr): Array<JsxPropIntent> {
    final sourceRoot = markerLocalSource(expression);
    final resolved = resolveMarkerLocal(expression);
    return readProps(resolved, sourceRoot, [], 0);
  }

  /** Collects a static HXX element without authorizing a representation. */
  function collectSourcePropsCandidate(expression: TypedExpr,
      intent: JsxIntent): Void {
    if (!collectingCarrierUses)
      return;
    final marker = sourcePropsUnwrap(expression);
    // The visitor also reaches transparent parents around the same call. The
    // inner call is the one runtime marker occurrence; do not register the
    // same candidate again through each wrapper.
    if (marker != expression)
      return;
    // Compiler-internal fields remain available to JSX validation but no
    // implementation emitter visits them. Requiring one of their candidates
    // to be consumed would reject a valid module at emitter finalization.
    if (!implementationExpressions.exists(marker))
      return;
    final propsArgument = switch marker.expr {
      case TCall(callee, found):
        switch markerKind(callee) {
          case HxxElementMarker if (found.length == 4): found[2];
          case HxxChildElementMarker if (found.length == 3): found[1];
          default: return;
        }
      default: return;
    }
    switch intent {
      case ElementIntent(DynamicIntrinsicTag(_), _, _, _):
        // Dynamic elements retain createElement and the linked carrier.
        return;
      case ElementIntent(_, props, _, _):
        final rootOccurrence = sourcePropsUnwrap(propsArgument);
        final local = switch rootOccurrence.expr {
          case TLocal(found): found;
          default: return;
        }
        sourcePropsCandidates.push({
          marker: marker,
          rootOccurrence: rootOccurrence,
          local: local,
          props: props.copy()
        });
      case FragmentIntent(_, _):
    }
  }

  /**
   * Authorizes only one declaration, one root occurrence, and one exact chain.
   *
   * A forgeable marker is harmless here: every runtime consumer of the linked
   * representation is inventoried first, and the fact exists only when the
   * selected root is the sole traversed occurrence of that exact local.
   */
  function finalizeSourcePropsFacts(): Void {
    // Count once before validating candidates. A module can contain many HXX
    // roots, so rescanning the full candidate list for every root would make
    // otherwise linear source-props planning quadratic.
    final candidatesByLocalId: Map<Int, Int> = [];
    for (candidate in sourcePropsCandidates) {
      final localId = candidate.local.id;
      final count = candidatesByLocalId.get(localId);
      candidatesByLocalId.set(localId, count == null ? 1 : count + 1);
    }

    for (candidate in sourcePropsCandidates) {
      if (candidatesByLocalId.get(candidate.local.id) != 1)
        continue;

      final inventory = localUseInventory.get(candidate.local.id);
      if (inventory == null
        || inventory.local.id != candidate.local.id
        || inventory.declarations.length != 1
        || inventory.occurrences.length != 1
        || inventory.occurrences[0] != candidate.rootOccurrence)
        continue;

      final declaration = inventory.declarations[0];
      final initializer = declaration.initializer;
      if (initializer == null)
        continue;
      if (!implementationExpressions.exists(declaration.declaration)
        || !implementationExpressions.exists(initializer)
        || !implementationExpressions.exists(candidate.rootOccurrence))
        continue;
      switch initializer.expr {
        case TObjectDecl(_):
        default:
          continue;
      }

      final exactProps = exactSourceProps(initializer,
        candidate.rootOccurrence);
      if (exactProps == null || !sourcePropsAgree(candidate.props, exactProps))
        continue;
      sourcePropsFacts.push(new JsxSourcePropsFact(candidate.local,
        declaration.declaration, initializer, candidate.marker,
        candidate.rootOccurrence, exactProps));
    }
  }

  /** Parses only the exact inline named-prop grammar admitted for projection. */
  function exactSourceProps(initializer: TypedExpr,
      root: TypedExpr): Null<Array<JsxSourcePropFact>> {
    final out: Array<JsxSourcePropFact> = [];
    final names: Map<String, Bool> = [];

    function read(node: TypedExpr, path: Array<JsxValueAccess>,
        depth: Int): Bool {
      if (depth > 4096)
        return false;
      final fields = switch node.expr {
        case TObjectDecl(found): found;
        default: return false;
      }
      if (fields.length == 1 && fields[0].name == '__genesJsxPropsEnd')
        return switch fields[0].expr.expr {
          case TConst(TBool(true)): true;
          default: false;
        };
      if (fields.length != 3
        || fields[0].name != '__genesJsxPropName'
        || fields[1].name != '__genesJsxPropValue'
        || fields[2].name != '__genesJsxPropNext')
        return false;
      final name = switch fields[0].expr.expr {
        case TConst(TString(found)): found;
        default: return false;
      }
      if (name == '__proto__' || names.exists(name))
        return false;
      names.set(name, true);
      final value = fields[1].expr;
      out.push(new JsxSourcePropFact(name, value, root,
        appendPath(path, '__genesJsxPropValue')));
      return read(fields[2].expr, appendPath(path, '__genesJsxPropNext'),
        depth + 1);
    }

    return read(initializer, [], 0) ? out : null;
  }

  /** Requires exact semantic/property agreement with the validated JSX intent. */
  function sourcePropsAgree(intent: Array<JsxPropIntent>,
      exact: Array<JsxSourcePropFact>): Bool {
    if (intent.length != exact.length)
      return false;
    for (index in 0...intent.length) {
      final fact = exact[index];
      switch intent[index] {
        case NamedProp(name, value, RuntimeValuePath(root, path)):
          if (name != fact.name
            || value != fact.value
            || root != fact.root
            || !sameSourcePropsPath(path, fact.path))
            return false;
        case NamedProp(_, _, DirectValue) | SpreadProp(_, _):
          return false;
      }
    }
    return true;
  }

  static function sameSourcePropsPath(left: Array<JsxValueAccess>,
      right: Array<JsxValueAccess>): Bool {
    if (left.length != right.length)
      return false;
    for (index in 0...left.length)
      switch [left[index], right[index]] {
        case [JsxObjectField(leftName), JsxObjectField(rightName)]
          if (leftName == rightName):
        default:
          return false;
      }
    return true;
  }

  /** Source-props permission unwraps no macro metadata or runtime cast. */
  static function sourcePropsUnwrap(expression: TypedExpr): TypedExpr {
    var current = expression;
    while (current != null)
      switch current.expr {
        case TCast(inner, null) | TParenthesis(inner):
          current = inner;
        default:
          return current;
      }
    return expression;
  }

  function readChildren(expression: TypedExpr, sourceRoot: Null<TypedExpr>,
      path: Array<JsxValueAccess>, depth: Int): Array<JsxChildIntent> {
    if (depth > 4096)
      markerError('GTS-JSX-INTENT-008',
        'Marker children carrier exceeds the supported depth', expression.pos);
    final fields = objectFields(expression, 'children');
    if (fields.exists('__genesJsxChildrenEnd'))
      return [];
    final value = requiredCarrierField(fields, '__genesJsxChildValue',
      'GTS-JSX-INTENT-003', expression.pos);
    final next = requiredCarrierField(fields, '__genesJsxChildNext',
      'GTS-JSX-INTENT-003', expression.pos);
    final valuePath = appendPath(path, '__genesJsxChildValue');
    final nextState = nestedCarrierState(next, sourceRoot,
      appendPath(path, '__genesJsxChildNext'));
    final out = [ChildIntent(value, sourceFor(sourceRoot, valuePath))];
    for (child in readChildren(nextState.expression, nextState.sourceRoot,
      nextState.path, depth + 1))
      out.push(child);
    return out;
  }

  function readProps(expression: TypedExpr, sourceRoot: Null<TypedExpr>,
      path: Array<JsxValueAccess>, depth: Int): Array<JsxPropIntent> {
    if (depth > 4096)
      markerError('GTS-JSX-INTENT-009',
        'Marker props carrier exceeds the supported depth', expression.pos);
    final fields = objectFields(expression, 'props');
    if (fields.exists('__genesJsxPropsEnd'))
      return [];

    final next = requiredCarrierField(fields, '__genesJsxPropNext',
      'GTS-JSX-INTENT-004', expression.pos);
    final current = if (fields.exists('__genesJsxSpreadValue')) {
      final value = fields.get('__genesJsxSpreadValue');
      SpreadProp(value,
        sourceFor(sourceRoot, appendPath(path, '__genesJsxSpreadValue')));
    } else {
      final nameExpr = requiredCarrierField(fields, '__genesJsxPropName',
        'GTS-JSX-INTENT-005', expression.pos);
      final name = switch unwrap(nameExpr).expr {
        case TConst(TString(found)): found;
        default:
          markerError('GTS-JSX-INTENT-005',
            'Marker prop name must be a string literal', nameExpr.pos);
      };
      final value = requiredCarrierField(fields, '__genesJsxPropValue',
        'GTS-JSX-INTENT-006', expression.pos);
      NamedProp(name, value,
        sourceFor(sourceRoot, appendPath(path, '__genesJsxPropValue')));
    }

    final nextState = nestedCarrierState(next, sourceRoot,
      appendPath(path, '__genesJsxPropNext'));
    final out = [current];
    for (prop in readProps(nextState.expression, nextState.sourceRoot,
      nextState.path, depth + 1))
      out.push(prop);
    return out;
  }

  function objectFields(expression: TypedExpr,
      carrierName: String): Map<String, TypedExpr> {
    return switch unwrap(expression).expr {
      case TObjectDecl(fields):
        [for (field in fields) field.name => field.expr];
      default:
        markerError(carrierName == 'props' ? 'GTS-JSX-INTENT-004' : 'GTS-JSX-INTENT-003',
          'Marker $carrierName must use the compiler-owned linked record carrier',
          expression.pos);
    }
  }

  function requiredCarrierField(fields: Map<String, TypedExpr>, name: String,
      id: String, pos: Position): TypedExpr {
    final field = fields.get(name);
    return field == null ? markerError(id,
      'Marker carrier is missing `$name`', pos) : field;
  }

  function nestedCarrierState(expression: TypedExpr,
      inheritedRoot: Null<TypedExpr>, inheritedPath: Array<JsxValueAccess>): {
    final expression: TypedExpr;
    final sourceRoot: Null<TypedExpr>;
    final path: Array<JsxValueAccess>;
  } {
    if (inheritedRoot != null)
      return {
        expression: resolveMarkerLocal(expression),
        sourceRoot: inheritedRoot,
        path: inheritedPath
      };
    final localRoot = markerLocalSource(expression);
    return {
      expression: resolveMarkerLocal(expression),
      sourceRoot: localRoot,
      path: []
    };
  }

  static function appendPath(path: Array<JsxValueAccess>,
      field: String): Array<JsxValueAccess> {
    final out = path.copy();
    out.push(JsxObjectField(field));
    return out;
  }

  static function sourceFor(root: Null<TypedExpr>,
      path: Array<JsxValueAccess>): JsxValueSource {
    return root == null ? DirectValue : RuntimeValuePath(root, path);
  }

  /** Returns the original local only when marker data was already evaluated. */
  function markerLocalSource(expression: TypedExpr): Null<TypedExpr> {
    final candidate = unwrap(expression);
    return switch candidate.expr {
      case TLocal(variable) if (localInitializers.exists(variable.id)):
        allowCarrierUse(candidate, variable);
        candidate;
      default:
        null;
    }
  }

  /** Resolves marker-protocol containers, never ordinary prop/child values. */
  function resolveMarkerLocal(expression: TypedExpr): TypedExpr {
    var current = unwrap(expression);
    final seen: Map<Int, Bool> = [];
    while (true) {
      switch current.expr {
        case TLocal(variable)
          if (!seen.exists(variable.id)
            && localInitializers.exists(variable.id)):
          seen.set(variable.id, true);
          allowCarrierUse(current, variable);
          current = unwrap(localInitializers.get(variable.id));
        default:
          return current;
      }
    }
  }

  /**
   * Records one compiler-recognized use of a local carrier record.
   *
   * Why: a local lets Haxe evaluate a property or child once before the JSX
   * marker is emitted. The same record also contains property names and linked
   * list structure that `JsxPlan` reads at compile time. If application code
   * changes the record or uses it outside its marker chain, runtime data can
   * disagree with the JSX that was already checked and printed.
   *
   * What/How: the exact typed `TLocal` expression is the permission. Planning
   * records only occurrences followed while resolving a marker argument or its
   * linked carrier nodes, then seals the set. Repeated emitter lookup may use
   * those same expressions but cannot add a late permission. Any other
   * occurrence is an authored read, write, or escape and fails before an output
   * writer is opened. Typed expression identity is safe here because all
   * passes share one Haxe AST; source positions are retained for diagnostics
   * but are not identity.
   */
  function allowCarrierUse(expression: TypedExpr, variable: TVar): Void {
    if (!collectingCarrierUses) {
      if (carrierLocalIds.exists(variable.id)
        && allowedCarrierUses.exists(expression))
        return;
      markerError('GTS-JSX-INTENT-011',
        'A JSX carrier reached emission without being recorded during JSX ' +
        'planning. This is a compiler planning error',
        expression.pos);
    }
    carrierLocalIds.set(variable.id, true);
    allowedCarrierUses.set(expression, true);
  }

  /**
   * Enforces one-owner semantics for local HXX carrier scaffolding.
   *
   * The check deliberately rejects every use outside the marker's carrier
   * chain rather than attempting general alias and mutation analysis. A simple
   * pass-through alias remains part of that chain, but reading or changing the
   * carrier elsewhere does not. Carrier records are an internal compiler
   * protocol, so application data should be prepared first and then copied
   * into an untouched carrier. This keeps ordinary values fully typed,
   * preserves one-time evaluation, and prevents a printer from guessing which
   * post-construction mutations changed compile-time JSX meaning.
   */
  function validateCarrierOwnership(module: Module): Void {
    visitModuleExpressions(module, expression -> {
      switch expression.expr {
        case TLocal(variable)
          if (carrierLocalIds.exists(variable.id)
            && !allowedCarrierUses.exists(expression)):
          markerError('GTS-JSX-INTENT-010',
            'A local JSX carrier may only be passed through the compiler-owned '
            +
            'carrier chain into its JSX marker. This record was read, changed, '
            +
            'or shared elsewhere, so its runtime contents could disagree with '
            + 'the JSX structure checked at compile time. Prepare ordinary '
            +
            'application data first, then build and consume an untouched carrier',
            expression.pos);
        default:
      }
    });
  }

  /**
   * Plans safe source-only removal of one-use nested JSX temporaries.
   *
   * Why: the HXX macro assigns a nested element its own typed local even when
   * the author wrote one expression tree. TypeScript/JavaScript source JSX can
   * represent that tree directly, but deleting an arbitrary local would change
   * evaluation order, exception timing, sharing, or an authored debugging seam.
   *
   * What: a candidate must carry the typed marker emitted only for a direct HXX
   * nested child. Its one exact declaration and one exact direct child use must
   * share a function and block, and its parent must be a direct return, local
   * initializer, or assignment to a local. Every crossed block element and
   * both JSX intents must also be reorder-safe.
   *
   * How: planning records exact typed-expression occurrences. Positions remain
   * source-map facts only. Source JSX printers omit/substitute through exact
   * occurrence maps; typed createElement and classic-JS printers deliberately
   * keep their established lowering and runtime transcript.
   */
  function planSourceInlineLocals(module: Module): Void {
    final uses: Map<Int, Array<TypedExpr>> = [];
    for (id => inventory in localUseInventory)
      uses.set(id, inventory.occurrences);

    var nextFunctionOrdinal = 0;
    function visitScopes(expression: TypedExpr,
        functionOwner: SourceInlineFunctionOwner, functionOrdinal: Int,
        blockCounter: {
        var value: Int;
      }): Void {
      final current = sourceInlineUnwrap(expression);
      switch current.expr {
        case TBlock(elements):
          final scope: SourceInlineScope = {
            functionOwner: functionOwner,
            block: current,
            functionOrdinal: functionOrdinal,
            blockOrdinal: blockCounter.value++
          };
          planSourceInlineBlock(elements, uses, scope);
          for (element in elements)
            visitScopes(element, functionOwner, functionOrdinal, blockCounter);
        case TFunction(func):
          final nestedOrdinal = nextFunctionOrdinal++;
          visitScopes(func.expr, FunctionOwner(func), nestedOrdinal,
            {value: 0});
        default:
          genes.incremental.RequestMeasure.plannerNode();
          current.iter(child -> visitScopes(child, functionOwner,
            functionOrdinal, blockCounter));
      }
      }

    function visitRoot(root: TypedExpr): Void {
      if (root == null)
        return;
      final rootOrdinal = nextFunctionOrdinal++;
      visitScopes(root, MemberRootOwner(root), rootOrdinal, {value: 0});
    }

    visitImplementationRoots(module, visitRoot);
  }

  /** Plans candidates whose declaration and sole parent use share one block. */
  function planSourceInlineBlock(elements: Array<TypedExpr>,
      uses: Map<Int, Array<TypedExpr>>, scope: SourceInlineScope): Void {
    final declarations: Map<Int, {
      final index: Int;
      final declaration: TypedExpr;
      final initializer: TypedExpr;
      final marker: HxxChildMarkerIdentity;
    }> = [];
    for (index in 0...elements.length) {
      switch sourceInlineUnwrap(elements[index]).expr {
        case TVar(local, initializer) if (initializer != null):
          final marker = hxxChildMarkerIdentity(initializer);
          if (marker != null)
            declarations.set(local.id, {
              index: index,
              declaration: elements[index],
              initializer: initializer,
              marker: marker
            });
        default:
      }
    }

    for (parentIndex in 0...elements.length) {
      final parent = directSourceInlineParent(elements[parentIndex]);
      if (parent == null)
        continue;
      final parentIntent = intentForExpression(parent.marker);
      if (parentIntent == null || !isSourceInlineSafeIntent(parentIntent))
        continue;
      final children = switch parentIntent {
        case ElementIntent(_, _, found, _) | FragmentIntent(found, _): found;
      };
      // Plan from right to left. An earlier child may cross a later generated
      // declaration only after that exact declaration has independently been
      // proven removable.
      for (offset in 0...children.length) {
        final childOrdinal = children.length - offset - 1;
        switch children[childOrdinal] {
          case ChildIntent(value, DirectValue):
            final occurrence = directLocalOccurrence(value);
            if (occurrence == null || !declarations.exists(occurrence.local.id))
              continue;
            final candidate = declarations.get(occurrence.local.id);
            final localUses = uses.get(occurrence.local.id);
            if (candidate.index >= parentIndex
              || localUses == null
              || localUses.length != 1
              || localUses[0] != occurrence.use
              || !isSourceInlineSafeMarker(candidate.initializer)
              || !safeInterveningElements(elements, candidate.index,
                parentIndex))
              continue;
            final mappingInfo = Context.getPosInfos(candidate.marker.call.pos);
            if (mappingInfo.file == null || mappingInfo.file.length == 0
              || mappingInfo.max < mappingInfo.min)
              continue;
            recordSourceInlineFact(new JsxSourceInlineFact(occurrence.local,
              candidate.declaration, candidate.initializer, candidate.marker,
              value, occurrence.use, parent.marker, parent.site, scope,
              candidate.index, parentIndex, childOrdinal,
              candidate.marker.call.pos));
          case ChildIntent(_, RuntimeValuePath(_, _)):
        }
      }
    }
  }

  /** Records one fact and rejects any ambiguous typed occurrence immediately. */
  function recordSourceInlineFact(fact: JsxSourceInlineFact): Void {
    if (sourceInlineByChildId.exists(fact.childId)
      || sourceInlineByDeclaration.exists(fact.declaration)
      || sourceInlineByChildValue.exists(fact.childValue)
      || sourceInlineByMarker.exists(fact.marker.call)) {
      CompilerDiagnostic.fail('[GTS-JSX-SOURCE-INLINE-001] One HXX child declaration, marker, or '
        + 'direct child occurrence belongs to more than one source rewrite. '
        + 'This is a compiler planning error.',
        fact.mappingPos);
    }
    sourceInlineFacts.push(fact);
    sourceInlineByChildId.set(fact.childId, fact);
    sourceInlineByDeclaration.set(fact.declaration, fact);
    sourceInlineByChildValue.set(fact.childValue, fact);
    sourceInlineByMarker.set(fact.marker.call, fact);
  }

  /**
   * Rechecks every accepted fact before an output writer is opened.
   *
   * Why: rejecting an unsafe candidate is ordinary conservative behavior, but
   * an accepted fact becomes permission to remove generated code. If its exact
   * declaration, use, marker, parent, or scope no longer agrees, continuing
   * would risk a partial or incorrect rewrite.
   *
   * What/How: this check follows only compiler-owned object identities already
   * stored by planning. It never falls back to names or positions. A mismatch
   * is an internal compiler diagnostic and therefore aborts the existing output
   * transaction before public files can be replaced.
   */
  function validateSourceInlineFacts(): Void {
    for (fact in sourceInlineFacts) {
      final elements = switch fact.scope.block.expr {
        case TBlock(found): found;
        default:
          return
            CompilerDiagnostic.fail('[GTS-JSX-SOURCE-INLINE-003] A planned HXX child block no longer '
            + 'has its recorded typed structure.',
            fact.mappingPos);
      };
      if (fact.declarationIndex < 0
        || fact.declarationIndex >= elements.length
        || fact.parentIndex < 0
        || fact.parentIndex >= elements.length
        || elements[fact.declarationIndex] != fact.declaration
        || elements[fact.parentIndex] != sourceInlineParentStatement(fact.parentSite)) {
        CompilerDiagnostic.fail('[GTS-JSX-SOURCE-INLINE-003] A planned HXX child declaration or '
          + 'parent no longer occupies its exact recorded block occurrence.',
          fact.mappingPos);
      }

      switch sourceInlineUnwrap(fact.declaration).expr {
        case TVar(local, initializer)
          if (local.id == fact.childId && initializer == fact.initializer):
        default:
          CompilerDiagnostic.fail('[GTS-JSX-SOURCE-INLINE-003] A planned HXX child declaration no '
            + 'longer owns its exact local and initializer.',
            fact.mappingPos);
      }

      final marker = hxxChildMarkerIdentity(fact.initializer);
      if (marker == null || marker.call != fact.marker.call
        || marker.owner != fact.marker.owner
        || marker.field != fact.marker.field || marker.kind != fact.marker.kind) {
        CompilerDiagnostic.fail('[GTS-JSX-SOURCE-INLINE-007] A planned HXX child marker no longer '
          + 'matches its exact typed call, owner, and field identity.',
          fact.mappingPos);
      }

      final occurrence = directLocalOccurrence(fact.childValue);
      if (occurrence == null || occurrence.local.id != fact.childId
        || occurrence.use != fact.soleLocalUse) {
        CompilerDiagnostic.fail('[GTS-JSX-SOURCE-INLINE-002] A planned HXX child value no longer '
          + 'contains its exact sole local occurrence.',
          fact.mappingPos);
      }

      final parent = directSourceInlineParent(sourceInlineParentStatement(fact.parentSite));
      if (parent == null || parent.marker != fact.parentMarker) {
        CompilerDiagnostic.fail('[GTS-JSX-SOURCE-INLINE-003] A planned HXX child parent no longer '
          +
          'matches its direct return, local initializer, or local assignment.',
          fact.mappingPos);
      }
      final parentIntent = intentForExpression(fact.parentMarker);
      final children = parentIntent == null ? null : switch parentIntent {
        case ElementIntent(_, _, found, _) | FragmentIntent(found, _): found;
      };
      if (children == null || fact.childOrdinal < 0
        || fact.childOrdinal >= children.length) {
        CompilerDiagnostic.fail('[GTS-JSX-SOURCE-INLINE-003] A planned HXX child no longer occupies '
          + 'its exact parent child slot.',
          fact.mappingPos);
      }
      switch children[fact.childOrdinal] {
        case ChildIntent(value, DirectValue) if (value == fact.childValue):
        default:
          CompilerDiagnostic.fail('[GTS-JSX-SOURCE-INLINE-003] A planned HXX child no longer occupies '
            + 'its exact parent child occurrence.',
            fact.mappingPos);
      }
    }
  }

  /** Returns the exact block statement carried by one admitted parent site. */
  static function sourceInlineParentStatement(site: SourceInlineParentSite): TypedExpr {
    return switch site {
      case DirectReturn(statement): statement;
      case DirectLocalInitializer(_, declaration): declaration;
      case DirectLocalAssignment(_, assignment): assignment;
    }
  }

  /** Recognizes only direct parent statements with no observable prefix. */
  function directSourceInlineParent(expression: TypedExpr): Null<{
    final marker: TypedExpr;
    final site: SourceInlineParentSite;
  }> {
    final statement = sourceInlineUnwrap(expression);
    return switch statement.expr {
      case TReturn(value) if (value != null):
        final marker = directMarkerRoot(value);
        marker == null ? null : {
          marker: marker,
          site: DirectReturn(expression)
        };
      case TVar(owner, initializer) if (initializer != null):
        final marker = directMarkerRoot(initializer);
        marker == null ? null : {
          marker: marker,
          site: DirectLocalInitializer(owner, expression)
        };
      case TBinop(OpAssign, left, right): final owner = switch sourceInlineUnwrap(left).expr {
          case TLocal(local): local;
          default: null;
        }; final marker = directMarkerRoot(right); owner == null || marker == null ? null : {
          marker: marker,
          site: DirectLocalAssignment(owner, expression)
        };
      default: null;
    }
  }

  /** Returns a marker only when approved non-evaluating wrappers surround it. */
  static function directMarkerRoot(expression: TypedExpr): Null<TypedExpr> {
    final root = sourceInlineUnwrap(expression);
    return switch root.expr {
      // Do not call `isMarkerCallExpression` here. That general JSX helper
      // also unwraps `TMeta`, which is useful when recognizing marker meaning
      // but is too broad for permission to move source code. Metadata can be
      // owned by Haxe or another macro and may carry a boundary we have not
      // proved transparent. The source-inline grammar therefore accepts only
      // the parentheses and no-target cast removed by `sourceInlineUnwrap`.
      case TCall(callee, _) if (markerKind(callee) != null): root;
      default: null;
    }
  }

  /** Retains the exact specialized HXX child call and typed field identity. */
  static function hxxChildMarkerIdentity(expression: TypedExpr): Null<HxxChildMarkerIdentity> {
    final call = sourceInlineUnwrap(expression);
    return switch call.expr {
      case TCall(callee, _):
        final kind = markerKind(callee);
        switch [kind, sourceInlineUnwrap(callee).expr] {
          case [HxxChildElementMarker | HxxChildFragmentMarker, TField(_,
            FStatic(owner, field))]:
            {
              kind: kind,
              call: call,
              owner: owner,
              field: field
            };
          default: null;
        }
      default: null;
    }
  }

  /** Finds one direct local and preserves both wrapper and local occurrences. */
  static function directLocalOccurrence(expression: TypedExpr): Null<{
    final local: TVar;
    final use: TypedExpr;
  }> {
    final use = sourceInlineUnwrap(expression);
    return switch use.expr {
      case TLocal(local): {local: local, use: use};
      default: null;
    }
  }

  /**
   * Removes only wrappers proved not to evaluate or change the represented
   * value. Arbitrary `TMeta` is intentionally not transparent here: metadata
   * may be compiler- or macro-owned and must receive a separate reviewed rule.
   */
  static function sourceInlineUnwrap(expression: TypedExpr): TypedExpr {
    var current = expression;
    while (current != null) {
      switch current.expr {
        case TCast(inner, null) | TParenthesis(inner):
          current = inner;
        default:
          return current;
      }
    }
    return expression;
  }

  /** True when moving a value across the exclusive block interval is inert. */
  function safeInterveningElements(elements: Array<TypedExpr>, start: Int,
      end: Int): Bool {
    for (index in start + 1...end) {
      final element = sourceInlineUnwrap(elements[index]);
      switch element.expr {
        case TVar(_, initializer) if (initializer != null):
          // A JSX marker becomes a runtime jsx/createElement call. It is safe
          // to cross only when it is compiler scaffolding already planned for
          // substitution at its own sole child use. Authored or retained JSX
          // locals remain observable sequencing boundaries.
          if (isMarkerCallExpression(initializer)) {
            if (sourceInlineByDeclaration.exists(elements[index]))
              continue;
            return false;
          }
          if (isSourceInlineSafeValue(initializer))
            continue;
          return false;
        default:
          return false;
      }
    }
    return true;
  }

  function isSourceInlineSafeMarker(expression: TypedExpr): Bool {
    final intent = intentForExpression(expression);
    return intent != null && isSourceInlineSafeIntent(intent);
  }

  /** Conservative purity contract for moving one JSX allocation into a tree. */
  function isSourceInlineSafeIntent(intent: JsxIntent): Bool {
    return switch intent {
      case ElementIntent(tag, props, children, _):
        if (!isSourceInlineSafeTag(tag)) false; else {
          var safe = true;
          for (prop in props) {
            switch prop {
              case NamedProp(_, value, DirectValue):
                safe = safe && isSourceInlineSafeValue(value);
              case NamedProp(_, _, RuntimeValuePath(_, _)):
              case SpreadProp(value, DirectValue):
                safe = safe && isSourceInlineSafeSpread(value);
              case SpreadProp(_, RuntimeValuePath(_, _)):
                safe = false;
            }
          }
          for (child in children) {
            switch child {
              case ChildIntent(value, DirectValue):
                safe = safe
                  && (isMarkerCallExpression(value) ? isSourceInlineSafeMarker(value) : isSourceInlineSafeValue(value));
              case ChildIntent(_, RuntimeValuePath(_, _)):
            }
          }
          safe;
        }
      case FragmentIntent(children, _):
        var safe = true;
        for (child in children) {
          switch child {
            case ChildIntent(value, DirectValue):
              safe = safe
                && (isMarkerCallExpression(value) ? isSourceInlineSafeMarker(value) : isSourceInlineSafeValue(value));
            case ChildIntent(_, RuntimeValuePath(_, _)):
          }
        }
        safe;
    }
  }

  static function isSourceInlineSafeTag(tag: JsxTagIntent): Bool {
    return switch tag {
      case IntrinsicTag(_, _): true;
      case DynamicIntrinsicTag(_): false;
      case ComponentTag(expression):
        // Only a lexical local read is proven inert across every supported JS
        // host shape. Static/type/enum fields can become getters, native
        // mappings, or Proxy traps, including fields generated by Haxe itself.
        // Keeping their child temporary preserves child-before-parent reads.
        switch sourceInlineUnwrap(expression).expr {
          case TLocal(_): true;
          default: false;
        }
    }
  }

  /**
   * Accepts only direct values whose evaluation has no calls, mutation, or
   * control flow. Property/array reads are deliberately excluded because a JS
   * interop value may implement them with a getter or Proxy trap.
   */
  function isSourceInlineSafeValue(expression: TypedExpr): Bool {
    final value = unwrap(expression);
    return switch value.expr {
      case TConst(_) | TLocal(_) | TTypeExpr(_) | TFunction(_): true;
      case TArrayDecl(values):
        values.filter(candidate -> !isSourceInlineSafeValue(candidate))
          .length == 0;
      case TObjectDecl(fields):
        fields.filter(field -> !isSourceInlineSafeValue(field.expr))
          .length == 0;
      case TBinop(OpAssign | OpAssignOp(_), _, _): false;
      case TBinop(_, left, right):
        isSourceInlinePrimitive(left.t)
        && isSourceInlinePrimitive(right.t)
        && isSourceInlineSafeValue(left)
        && isSourceInlineSafeValue(right);
      case TUnop(OpIncrement | OpDecrement, _, _): false;
      case TUnop(_, _, inner): isSourceInlinePrimitive(inner.t) && isSourceInlineSafeValue(inner);
      case TField(_, FEnum(_, _)): true;
      case TCall(_, _) if (isMarkerCallExpression(value)):
        isSourceInlineSafeMarker(value);
      default: false;
    }
  }

  /** A spread is movable only when it resolves to a known plain object literal. */
  function isSourceInlineSafeSpread(expression: TypedExpr): Bool {
    final seen: Map<Int, Bool> = [];
    function resolve(value: TypedExpr): Bool {
      return switch unwrap(value).expr {
        case TObjectDecl(fields):
          fields.filter(field -> !isSourceInlineSafeValue(field.expr))
            .length == 0;
        case TLocal(local)
          if (!seen.exists(local.id) && localInitializers.exists(local.id)):
          seen.set(local.id, true);
          resolve(localInitializers.get(local.id));
        default: false;
      }
    }
    return resolve(expression);
  }

  /** Primitive operators cannot invoke a user-defined JS coercion hook. */
  static function isSourceInlinePrimitive(type: Type): Bool {
    return switch Context.followWithAbstracts(type) {
      case TInst(_.get() => {pack: [], name: 'String'}, _): true;
      case TAbstract(_.get() => {pack: [], name: 'Int' | 'Float' | 'Bool'}, _):
        true;
      default: false;
    }
  }

  static function isStringType(type: Type): Bool {
    return switch Context.follow(type) {
      case TInst(_.get() => {pack: [], name: 'String'}, _): true;
      default: false;
    }
  }

  function visitModuleExpressions(module: Module,
      visit: TypedExpr->Void): Void {
    function walk(expression: TypedExpr): Void {
      if (expression == null)
        return;
      visit(expression);
      switch expression.expr {
        case TConst(_) | TLocal(_) | TTypeExpr(_) | TIdent(_):
          return;
        default:
      }
      genes.incremental.RequestMeasure.plannerNode();
      expression.iter(walk);
    }
    for (member in module.members) {
      switch member {
        case MClass(owner, _, fields):
          for (field in fields)
            walk(field.expr);
          walk(owner.init);
        case MMain(expression):
          walk(expression);
        default:
      }
    }
  }

  /** Visits the exact expression surface available to implementation emitters. */
  function visitImplementationExpressions(module: Module,
      visit: TypedExpr->Void): Void {
    function walk(expression: TypedExpr): Void {
      if (expression == null)
        return;
      visit(expression);
      switch expression.expr {
        case TConst(_) | TLocal(_) | TTypeExpr(_) | TIdent(_):
          return;
        default:
      }
      genes.incremental.RequestMeasure.plannerNode();
      expression.iter(walk);
    }
    visitImplementationRoots(module, walk);
  }

  /**
   * Shares one implementation-root projection with all source-only JSX plans.
   *
   * Compiler-internal fields remain in `Module.members` for semantic analysis,
   * but `Module.emittableFields` removes them before either implementation
   * emitter runs. A source-only fact that requires occurrence accounting must
   * therefore begin from these roots rather than the broader semantic tree.
   */
  function visitImplementationRoots(module: Module,
      visitRoot: TypedExpr->Void): Void {
    for (member in module.members) {
      if (!Module.memberProjection(member).emitImplementation)
        continue;
      switch member {
        case MClass(owner, _, fields):
          for (field in Module.emittableFields(fields))
            if (field.expr != null)
              visitRoot(field.expr);
          if (owner.init != null)
            visitRoot(owner.init);
        case MMain(expression):
          visitRoot(expression);
        case MEnum(_, _) | MType(_, _):
      }
    }
  }

  static function markerError<T>(id: String, message: String,
      pos: Position): T {
    return CompilerDiagnostic.fail('[$id] $message.', pos);
  }
}
