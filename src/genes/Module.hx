package genes;

import haxe.macro.Context;
import haxe.macro.Type;
import haxe.macro.Expr;
import helder.Set;
import genes.util.TypeUtil;
import genes.Dependencies;
import genes.DependencyPlan.DependencyEdgeKind;
import genes.DependencyPlan.DependencyProjection;
import genes.util.Timer.timer;
import genes.TypeAccessor;
import genes.BindingIdentity.StaticFieldOriginKey;
import genes.ModuleFunctionPlan.ModuleFunctionEntry;
import genes.ModuleValuePlan.ModuleValueEntry;
import genes.PublicSurface.PublicMember;
import genes.PublicSurface.PublicMemberOwnership;

using StringTools;
using haxe.macro.TypedExprTools;

enum FieldKind {
  Constructor;
  Method;
  Property;
}

/**
 * One field of a class member, as the plans and the emitters read it.
 *
 * Why a class: `expr` reads the typed body from Haxe only when a caller
 * first asks for it. `ClassField.expr()` copies the whole typed body into
 * the macro interpreter, and that copy was most of the inventory stage.
 * In a warm development request (`-D genes.dev_incremental`,
 * `generation: "reuse"`), Genes replays the stored output of each clean
 * module and never prints it, so its own stages ask for none of its bodies
 * (a dirty module can still ask; see `ShadowReport.replayedBodyReads`). Example:
 * in a Caffeine edit of one component, Genes made the `Module` values of
 * 705 clean modules, and the copies of their bodies took about 3 s of the
 * 4 s inventory stage.
 *
 * What: build a field with an object literal (this is a `@:structInit`
 * class). Give `readExpr` (for example `classField.expr`) to read the body
 * on the first access of `expr`, or `exprValue` when the body is already a
 * value. Each field reads its body at most once, so every caller of one
 * request sees the same typed object, as before.
 *
 * Limit: the field belongs to one request, like every value that holds a
 * typed expression. A body that Haxe never typed is `null`.
 */
@:structInit
class Field {
  public final kind: FieldKind;
  public final methodKind: Null<MethodKind>;
  public final meta: Null<MetaAccess>;
  public final name: String;
  public final type: Type;

  /** The typed body; see the class comment for when it is read. */
  public var expr(get, never): TypedExpr;

  public final pos: Position;
  public final isStatic: Bool;
  public final ownership: PublicMemberOwnership;
  #if (haxe_ver >= 4.2)
  public final isAbstract: Bool;
  #end
  public final isPublic: Bool;
  public final params: Array<TypeParameter>;
  public final callableSignature: CallableSignaturePlan;
  public final doc: Null<String>;
  public final setter: Bool;
  public final getter: Bool;
  public final tsType: Null<String>;
  public final overloads: Array<Field>;

  /** The body, once it is known. */
  var exprValue: Null<TypedExpr> = null;

  /** Reads the body from Haxe; `null` after the first read. */
  var readExpr: Null<Void->Null<TypedExpr>> = null;

  function get_expr(): TypedExpr {
    final read = readExpr;
    if (read != null) {
      readExpr = null;
      exprValue = read();
    }
    return exprValue;
  }
}

enum Member {
  MClass(type: ClassType, params: Array<Type>, fields: Array<Field>);
  MEnum(type: EnumType, params: Array<Type>);
  MType(type: DefType, params: Array<Type>);
  MMain(expr: TypedExpr);
}

/**
 * Projects one typed top-level member onto independent output capabilities.
 *
 * Why: compiler ownership answers more questions than Haxe's `isPrivate`
 * flag. A `@:genes.compilerInternal` enum must survive typing and DCE without
 * becoming a public export, declaration, registry entry, or invented
 * source-map location. One visibility boolean cannot preserve that contract.
 *
 * What: the five facts describe implementation presence, ESM visibility,
 * consumer declaration visibility, Haxe reflection registration, and source
 * provenance separately. They are semantic output facts shared by classic JS,
 * genes-ts, and classic `.d.ts`; printers do not rediscover metadata policy.
 *
 * How: `Module.memberProjection` computes this immutable record from the typed
 * `BaseType`. Emitters apply it only at their final member boundary, after
 * dependency planning and Haxe DCE have consumed the complete typed member.
 */
typedef MemberProjection = {
  final emitImplementation: Bool;
  final exportImplementation: Bool;
  final emitDeclaration: Bool;
  final registerRuntimeType: Bool;
  final emitSourcePosition: Bool;
}

typedef ModuleContext = {
  modules: Map<String, Module>,
  concrete: Array<String>,
  hasFeature: (feature: String) -> Bool,

  /**
   * HXX provider schemas that this generation has already validated.
   *
   * `Generator` supplies one catalog for each `generate` call. A context
   * without it is valid: each module then validates every provider schema
   * itself.
   */
  ?jsxProviderSchemas: genes.JsxTypeChecker.JsxProviderSchemaCatalog,

  /**
   * Annotated generic fields that this generation has already found.
   *
   * `Generator` supplies one catalog for each `generate` call. A context
   * without it is valid: `ExplicitTypeArguments.forCall` then reads the
   * field list of the owner class on every call.
   */
  ?explicitTypeArgumentDeclarations: genes.ExplicitTypeArguments.ExplicitTypeArgumentDeclarations,

  /**
   * Completed JSON-helper answers for abstracts and typedefs, for this
   * generation.
   *
   * `Generator` supplies one for each `generate` call. A context without it
   * is valid: each module then searches every declaration itself.
   */
  ?jsonTypeDefinitions: genes.JsonTypeSupport.JsonTypeDefinitionAnswers,

  /**
   * Returns whether `name` is in this generation's module table, including
   * clean modules whose `Module` value has not been built yet (Stage 3,
   * slice S3). When absent, callers read `modules.exists(name)`.
   */
  ?hasModule: (name: String) -> Bool,

  /**
   * Returns the `Module` for `name`, materializing a clean module lazily when
   * needed (Stage 3, slice S3). When absent, callers read `modules.get(name)`.
   */
  ?getModule: (name: String) -> Null<Module>,

  /**
   * Returns the internal runtime import paths of `name`, reading stored
   * requests for unbuilt clean modules (Stage 3, slice S3). When absent,
   * callers read `modules.get(name).internalRuntimeRequests()`.
   */
  ?runtimeRequestsOf: (name: String) -> Null<Array<String>>,

  /**
   * Returns the React Fast Refresh component names of `name`, reading stored
   * names for unbuilt clean modules (Stage 3, slice S3). When absent, callers
   * read `modules.get(name).reactRefreshComponents()`.
   */
  ?reactRefreshSplitOf: (name: String) -> Null<Array<String>>,

  /**
   * Optional observer called when `addTypes` tests whether a typedef's
   * followed concrete type name is in `concrete`. Used during inventory to
   * record the concrete checks of `CachedInitialModule` (Stage 3, slice S3).
   */
  ?recordConcreteCheck: (module: String, name: String, present: Bool) -> Void
}

typedef ModuleExport = {
  pos: Position,
  name: String,
  module: String,
  isType: Bool
}

class Module {
  public final module: String;
  public final path: String;
  public final members: Array<Member> = [];
  public final expose: Array<ModuleExport> = [];
  public final directivePlan: ModuleDirectivePlan;
  public var jsxPlan(get, null): JsxPlan;
  public var templateLiteralPlan(get, null): TemplateLiteralPlan;
  public var tsNarrowingPlan(get, null): genes.ts.TsNarrowingPlan;
  public var tsBoundaryPlan(get, null): genes.ts.TsBoundaryPlan;
  public var tsIndexedAccessPlan(get, null): genes.ts.TsIndexedAccessPlan;
  public var dependencyPlan(get, null): DependencyPlan;
  public var typeDependencies(get, null): Dependencies;
  public var declarationDependencies(get, null): Dependencies;
  public var codeDependencies(get, null): Dependencies;
  public var runtimeProjection(get, null): DependencyProjection;
  public var implementationProjection(get, null): DependencyProjection;
  public var tempPlan(get, null): TempPlan;
  public var localBindingPlan(get, null): LocalBindingPlan;
  public var reactStateProjectionPlan(get,
    null): genes.react.ReactStateProjectionPlan;
  public var moduleFunctionRequestPlan(get, null): ModuleFunctionRequestPlan;
  public var moduleFunctionPlan(get, null): ModuleFunctionPlan;
  public var moduleValuePlan(get, null): ModuleValuePlan;
  public var usesJsonTypes(get, never): Bool;
  public var nativeAsyncPlan(get, null): NativeAsyncPlan;
  public var reactStateInitializationPlan(get,
    null): genes.react.ReactStateInitializationPlan;

  final context: ModuleContext;
  final cycleCache = new Map<String, Bool>();

  /** See `reactRefreshComponents`; `null` is also a valid answer. */
  var reactRefreshComponentsCache: Null<Array<String>> = null;

  var reactRefreshComponentsKnown = false;

  /** See `replayRuntimeRequests`; `null` reads the dependency plan. */
  var storedRuntimeRequests: Null<Array<String>> = null;

  final namePlans = new Map<String, NamePlan>();
  var lexicalBindingUsePlanCache: Null<LexicalBindingUsePlan>;
  var usesJsonTypesCache: Null<Bool>;
  var reactStateInitializationPlanCache: Null<genes.react.ReactStateInitializationPlan>;

  public function new(context: ModuleContext, module, types: Array<Type>,
      ?main: TypedExpr, ?expose: Array<ModuleExport>) {
    this.context = context;
    this.module = module;
    directivePlan = ModuleDirectivePlan.forModule(module);
    if (expose != null)
      this.expose = expose;
    path = module.split('.').join('/');
    final endTimer = timer('members');
    addTypes(types);
    if (main != null)
      members.push(MMain(main));
    endTimer();
  }

  /**
   * Reports a compiler-owned JavaScript feature for dependency planning.
   *
   * Haxe feature flags describe the whole compilation, not only the expression
   * currently being emitted. A module can therefore need a compatibility
   * prelude because another module activated its feature. Dependency planning
   * must observe the same request-local fact before import aliases are frozen.
   */
  public function hasFeature(feature: String): Bool {
    final answer = context.hasFeature(feature);
    // The incremental generator records the question for this module, so
    // that a replay can check it (`IncrementalShadow`); otherwise a no-op.
    genes.incremental.IncrementalShadow.recordFeature(module, feature, answer);
    return answer;
  }

  function get_dependencyPlan(): DependencyPlan {
    // The plan of a module can be built late, while another module prints
    // (for example when it asks for the React Fast Refresh split of this
    // one). The facts that the plan reads belong to this module, not to the
    // printing one (`IncrementalShadow.planOf`, genes-f8vc.14.27).
    if (dependencyPlan == null)
      dependencyPlan = genes.incremental.IncrementalShadow.planOf(module,
        () -> DependencyPlanBuilder.build(this));
    return dependencyPlan;
  }

  /**
   * Returns one JSON-alias decision for this request-local member inventory.
   *
   * Alias collision validation and the active emitter consume the same typed
   * members. Rewalking every expression and nested type for each consumer made
   * this yes/no fact the largest measured production compile cost. `addTypes`
   * clears the value whenever declaration reachability grows the inventory, so
   * no compiler-server or earlier module state can authorize this generation.
   * Only the completed answers for single abstracts and typedefs are shared
   * with the other modules of this generation (`JsonTypeDefinitionAnswers`).
   */
  function get_usesJsonTypes(): Bool {
    if (usesJsonTypesCache == null)
      usesJsonTypesCache = JsonTypeSupport.moduleUsesJsonTypes(this,
        context.jsonTypeDefinitions);
    return usesJsonTypesCache;
  }

  /** Returns exact request-local ownership for native async carriers. */
  function get_nativeAsyncPlan(): NativeAsyncPlan {
    if (nativeAsyncPlan == null)
      nativeAsyncPlan = NativeAsyncPlan.build(this);
    return nativeAsyncPlan;
  }

  /** Returns exact destination-typed React state initialization facts. */
  function get_reactStateInitializationPlan(): genes.react.ReactStateInitializationPlan {
    if (reactStateInitializationPlanCache == null)
      reactStateInitializationPlanCache = genes.react.ReactStateInitializationPlan.build(this);
    return reactStateInitializationPlanCache;
  }

  /** Builds state facts after dependency traversal authenticates a binding. */
  public function planReactStateInitializations(): Void {
    get_reactStateInitializationPlan();
  }

  /** Returns the state plan only after dependency planning requested it. */
  public function plannedReactStateInitializations(): Null<genes.react.ReactStateInitializationPlan> {
    return reactStateInitializationPlanCache;
  }

  /**
   * Returns native-async facts only when this module can contain a carrier.
   *
   * Dependency traversal builds the plan lazily when it encounters an exact
   * marker. The metadata check covers the normal macro path without adding an
   * AST walk to modules that contain no async authoring.
   */
  public function nativeAsyncPlanForEmission(): Null<NativeAsyncPlan> {
    if (nativeAsyncPlan != null)
      return nativeAsyncPlan;
    for (member in members) {
      switch member {
        case MClass(_, _, fields):
          for (field in fields) {
            if (field.meta != null
              && (field.meta.has(':jsAsync') || field.meta.has('jsAsync')
                || field.meta.has(':genes.asyncContext')))
              return get_nativeAsyncPlan();
          }
        default:
      }
    }
    return null;
  }

  /**
   * Returns the HXX provider schemas shared by this module's generation.
   *
   * The result is `null` when the module was built outside `Generator`
   * without a catalog. `JsxPlan` passes it to each `JsxTypeChecker` it
   * creates, so the catalog lives exactly as long as the module context.
   */
  public function jsxProviderSchemas(): Null<genes.JsxTypeChecker.JsxProviderSchemaCatalog> {
    return context.jsxProviderSchemas;
  }

  /**
   * Returns the annotated generic fields shared by this module's generation.
   *
   * The result is `null` when the module was built outside `Generator`
   * without a catalog. The TypeScript emitter passes it to
   * `ExplicitTypeArguments.forCall`.
   */
  public function explicitTypeArgumentDeclarations(): Null<genes.ExplicitTypeArguments.ExplicitTypeArgumentDeclarations> {
    return context.explicitTypeArgumentDeclarations;
  }

  function get_jsxPlan(): JsxPlan {
    if (jsxPlan == null)
      jsxPlan = JsxPlan.build(this);
    return jsxPlan;
  }

  function get_templateLiteralPlan(): TemplateLiteralPlan {
    if (templateLiteralPlan == null)
      templateLiteralPlan = TemplateLiteralPlan.build(this);
    return templateLiteralPlan;
  }

  /**
   * Returns the function-local null/map facts consumed only by TypeScript.
   *
   * Classic JavaScript does not need TypeScript's non-null assertions, so this
   * plan remains lazy and target-specific. Haxe's typed expressions stay the
   * source of truth; the plan only records when an already typed value can be
   * printed without a defensive TypeScript assertion or null normalization.
   */
  function get_tsNarrowingPlan(): genes.ts.TsNarrowingPlan {
    if (tsNarrowingPlan == null)
      tsNarrowingPlan = genes.ts.TsNarrowingPlan.build(this);
    return tsNarrowingPlan;
  }

  /**
   * Returns TypeScript-only value-boundary decisions derived before imports.
   *
   * The plan owns exceptional conversions that typed Haxe accepted but strict
   * TypeScript needs rendered explicitly. Dependency planning and expression
   * emission consume the same immutable facts.
   */
  function get_tsBoundaryPlan(): genes.ts.TsBoundaryPlan {
    if (tsBoundaryPlan == null)
      tsBoundaryPlan = genes.ts.TsBoundaryPlan.build(this);
    return tsBoundaryPlan;
  }

  /**
   * Returns the TypeScript-only indexed-expression decisions for this request.
   *
   * The plan is built after narrowing and value-boundary facts exist. The
   * TypeScript emitter consumes its exact occurrence decisions; classic
   * JavaScript never requests it.
   */
  function get_tsIndexedAccessPlan(): genes.ts.TsIndexedAccessPlan {
    if (tsIndexedAccessPlan == null)
      tsIndexedAccessPlan = genes.ts.TsIndexedAccessPlan.build(this);
    return tsIndexedAccessPlan;
  }

  /** Returns the shared target-neutral temporary plan for this module. */
  function get_tempPlan(): TempPlan {
    if (tempPlan == null)
      tempPlan = TempPlan.build(this);
    return tempPlan;
  }

  /** Returns shared local mutability facts for both implementation profiles. */
  function get_localBindingPlan(): LocalBindingPlan {
    if (localBindingPlan == null)
      localBindingPlan = LocalBindingPlan.build(this);
    return localBindingPlan;
  }

  /**
   * Builds lexical runtime authority only for a synthetic-name consumer, or
   * for a local that has the name of one of this module's import bindings or
   * direct functions or values.
   */
  public function requestLexicalBindingUsePlan(): LexicalBindingUsePlan {
    if (lexicalBindingUsePlanCache == null) {
      lexicalBindingUsePlanCache = LexicalBindingUsePlan.build(this);
      #if genes.lexical_binding_inventory
      final counts = lexicalBindingUsePlanCache.counts();
      Sys.println('[GTS-LEXICAL-INVENTORY] $module:counts:'
        + counts.expressions + ':' + counts.scopes + ':'
        + counts.runtimeAuthorities + ':' + counts.fixedBindings + ':'
        + counts.opaqueScopes);
      for (profile in [
        LexicalBindingUsePlan.LexicalBindingProfile.ClassicLexicalBindings,
        LexicalBindingUsePlan.LexicalBindingProfile.TypeScriptLexicalBindings
      ]) {
        for (description in lexicalBindingUsePlanCache.inventoryDescriptions(profile))
          Sys.println('[GTS-LEXICAL-INVENTORY] $module:'
            + Std.string(profile)
            + ':$description');
        for (description in lexicalBindingUsePlanCache.queryInventoryDescriptions(profile))
          Sys.println('[GTS-LEXICAL-INVENTORY] $module:'
            + Std.string(profile)
            + ':$description');
      }
      #end
    }
    return lexicalBindingUsePlanCache;
  }

  /** Returns a requested plan without turning an ordinary lookup into work. */
  public function plannedLexicalBindingUses(): Null<LexicalBindingUsePlan> {
    return lexicalBindingUsePlanCache;
  }

  /** Returns exact React State projections shared by both output profiles. */
  function get_reactStateProjectionPlan(): genes.react.ReactStateProjectionPlan {
    if (reactStateProjectionPlan == null)
      reactStateProjectionPlan = genes.react.ReactStateProjectionPlan.build(this);
    return reactStateProjectionPlan;
  }

  /** Returns one cached naming projection used by planning and printing. */
  public function namePlan(profile: NamePlan.NamePlanProfile,
      jsxEmitTsx = false): NamePlan {
    #if (genes.lexical_binding_inventory || genes.lexical_binding_assertions)
    requestLexicalBindingUsePlan();
    #end
    final key = Std.string(profile) + ':' + (jsxEmitTsx ? 'tsx' : 'plain');
    if (!namePlans.exists(key))
      namePlans.set(key, NamePlan.build(this, tempPlan, profile, jsxEmitTsx));
    return namePlans.get(key);
  }

  /** Validates and returns the opt-in module-function lowering plan. */
  function get_moduleFunctionRequestPlan(): ModuleFunctionRequestPlan {
    if (moduleFunctionRequestPlan == null)
      moduleFunctionRequestPlan = ModuleFunctionRequestPlan.build(this);
    return moduleFunctionRequestPlan;
  }

  /**
   * Resolves one exact typed static field to its intrinsic direct request.
   *
   * Marked extern or otherwise non-generated owners fail here before an
   * internal dependency can be allocated. Valid generated owners resolve
   * through their request-local retained-field plan rather than reparsing
   * metadata in each consumer.
   */
  public function resolveModuleFunction(ownerRef: Ref<ClassType>,
      fieldRef: Ref<ClassField>): Null<ModuleFunctionEntry> {
    final field = fieldRef.get();
    if (!field.meta.has(':genes.moduleFunction'))
      return null;
    // Read the owner only for a marked field: almost no static field has the
    // marker, and `ref.get()` copies the complete class.
    final owner = ownerRef.get();
    final exists = context.hasModule != null ? context.hasModule(owner.module) : context.modules.exists(owner.module);
    genes.incremental.IncrementalShadow.recordModuleExists(module,
      owner.module, exists);
    if (!exists || owner.isExtern || owner.isInterface) {
      return ModuleFunctionRequestPlan.fromTypedField(ownerRef, fieldRef);
    }
    if (!ModuleFunctionPlan.isModuleFieldsOwner(owner))
      return null;
    final target = context.getModule != null ? context.getModule(owner.module) : context.modules.get(owner.module);
    if (target == null)
      return ModuleFunctionRequestPlan.fromTypedField(ownerRef, fieldRef);
    final origin = new StaticFieldOriginKey(owner.module, owner.name,
      field.name);
    final entry = target.moduleFunctionRequestPlan.entryForOrigin(origin);
    if (entry == null) {
      return
        CompilerDiagnostic.fail('GENES-MODULE-FUNCTION-OWNER-007: @:genes.moduleFunction on '
        + owner.name
        + '.'
        + field.name
        + ' did not '
        + 'resolve to a retained generated function in this compilation',
        field.pos);
    }
    return entry;
  }

  /**
   * Builds direct-binding plans only when retained metadata can select one.
   *
   * Why: complete collision validation inventories imports, names, and
   * temporaries for three output projections. Ordinary modules cannot use any
   * of those facts, but previously paid that cost twice during every build.
   *
   * What/How: a metadata-only scan of post-DCE fields authorizes empty
   * request-local plans when neither direct-binding marker is present. Any
   * marker, including malformed metadata, keeps the existing complete
   * function-then-value validation path and its exact diagnostics.
   */
  function hasDirectModuleBindingMetadata(): Bool {
    for (member in members) {
      switch member {
        case MClass(_, _, fields):
          for (field in Module.emittableFields(fields)) {
            if (field.meta != null
              && (field.meta.has(DirectModuleBinding.FUNCTION_METADATA)
                || field.meta.has(DirectModuleBinding.VALUE_METADATA)))
              return true;
          }
        case MEnum(_, _) | MType(_, _) | MMain(_):
      }
    }
    return false;
  }

  /** Validates final unaliasable collisions and returns emitter projection. */
  function get_moduleFunctionPlan(): ModuleFunctionPlan {
    if (moduleFunctionPlan == null) {
      if (!hasDirectModuleBindingMetadata()) {
        moduleFunctionPlan = new ModuleFunctionPlan([]);
        moduleValuePlan = new ModuleValuePlan([]);
      } else {
        moduleFunctionPlan = ModuleFunctionPlan.build(this);
        get_moduleValuePlan();
      }
    }
    return moduleFunctionPlan;
  }

  /** Validates and returns the closed direct module-value plan. */
  function get_moduleValuePlan(): ModuleValuePlan {
    if (moduleValuePlan == null) {
      if (!hasDirectModuleBindingMetadata()) {
        moduleFunctionPlan = new ModuleFunctionPlan([]);
        moduleValuePlan = new ModuleValuePlan([]);
      } else {
        moduleValuePlan = ModuleValuePlan.build(this);
      }
    }
    return moduleValuePlan;
  }

  /**
   * Adds declarations reached after Haxe's runtime-oriented DCE.
   *
   * Why: TS annotations and `.d.ts` surfaces can name types absent from
   * `JSGenApi.types`. The dependency graph retains their compiler refs, so the
   * generator can materialize them without reparsing an import string through
   * `Context.getType`.
   *
   * What/How: declarations are deduplicated by emitted member identity and use
   * the same member construction as initial runtime types. Any cached graph or
   * import projection whose input can grow is invalidated. Template literals
   * are the deliberate exception: a type reached only through a TS/declaration
   * signature has already lost executable field bodies to Haxe DCE, while
   * retaining such a body puts it in the generator's initial typed inventory.
   * There is therefore no late marker expression to discover. Callers emit
   * implementation files before declaration-only expansion, preserving classic
   * JS DCE.
   *
   * See `tests/template-literals` for both sides of that lifecycle proof.
   */
  static function realPathOf(base: BaseType): Null<String> {
    if (!base.meta.has(':realPath'))
      return null;
    return switch base.meta.extract(':realPath') {
      case [{params: [{expr: EConst(CString(path, _))}]}]: path;
      default: null;
    }
  }

  static function samePosition(left: Position, right: Position): Bool {
    final a = Context.getPosInfos(left);
    final b = Context.getPosInfos(right);
    return a.file == b.file && a.min == b.min && a.max == b.max;
  }

  static function sameBaseIdentity(left: BaseType, right: BaseType): Bool {
    if (left.module != right.module || left.name != right.name
      || left.pack.length != right.pack.length)
      return false;
    for (index in 0...left.pack.length)
      if (left.pack[index] != right.pack[index])
        return false;
    if (realPathOf(left) != realPathOf(right))
      return false;
    return samePosition(left.pos, right.pos);
  }

  /**
   * Returns the pre-`@:native` declaration identity key of `member`
   * (`DependencyPlan.moduleTypeKeyOf` format), or `null` for `MMain`.
   */
  public static function memberKey(member: Member): Null<String> {
    return switch member {
      case MClass(type, _, _): 'class:' + DependencyPlan.declaredFullName(type);
      case MEnum(type, _): 'enum:' + DependencyPlan.declaredFullName(type);
      case MType(type, _): 'typedef:' + DependencyPlan.declaredFullName(type);
      case MMain(_): null;
    }
  }

  /**
   * Returns true when this module already contains the declaration identified
   * by `key` (`Module.memberKey` / `DependencyPlan.moduleTypeKeyOf`).
   */
  public function hasMemberKey(key: String): Bool {
    for (member in members)
      if (memberKey(member) == key)
        return true;
    return false;
  }

  static function emitsAnySurface(member: Member): Bool {
    final projection = memberProjection(member);
    return projection.emitImplementation || projection.emitDeclaration;
  }

  static function emittedMemberName(member: Member): Null<String> {
    if (!emitsAnySurface(member))
      return null;
    return switch member {
      case MClass(type, _, _): TypeUtil.className(type);
      case MEnum(type, _): type.name;
      case MType(type, _): type.name;
      case MMain(_): null;
    }
  }

  static function sameDeclaration(existing: Member, candidateKind: String,
      candidate: BaseType): Bool {
    return switch existing {
      case MClass(existingClass, _, _):
        if (candidateKind == 'class') {
          sameBaseIdentity(existingClass, candidate);
        } else if (candidateKind == 'abstract') {
          switch existingClass.kind {
            case KAbstractImpl(absRef):
              sameBaseIdentity(absRef.get(), candidate);
            default:
              false;
          }
        } else {
          false;
        }
      case MEnum(existingEnum, _): candidateKind == 'enum' && sameBaseIdentity(existingEnum,
          candidate);
      case MType(existingDef, _): candidateKind == 'typedef' && sameBaseIdentity(existingDef,
          candidate);
      case MMain(_):
        false;
    }
  }

  static function declarationLabel(kind: String, base: BaseType): String {
    final original = realPathOf(base);
    final path = original != null ? original : TypeUtil.baseTypeFullName(base);
    return kind + ' `' + path + '`';
  }

  static function declarationLabelForClass(cls: ClassType): String {
    return switch cls.kind {
      case KAbstractImpl(absRef):
        declarationLabel('abstract', absRef.get());
      default:
        declarationLabel('class', cls);
    }
  }

  static function declarationLabelForMember(member: Member): String {
    return switch member {
      case MClass(type, _, _): declarationLabelForClass(type);
      case MEnum(type, _): declarationLabel('enum', type);
      case MType(type, _): declarationLabel('typedef', type);
      case MMain(_): 'member';
    }
  }

  function findSameDeclaration(candidateKind: String,
      candidate: BaseType): Null<Member> {
    for (member in members)
      if (sameDeclaration(member, candidateKind, candidate))
        return member;
    return null;
  }

  function findMemberWithEmittedName(emittedName: String): Null<Member> {
    for (member in members) {
      final memberEmitted = emittedMemberName(member);
      if (memberEmitted != null && memberEmitted == emittedName)
        return member;
    }
    return null;
  }

  function failDuplicateEmittedName(existing: Member, emittedName: String,
      candidateLabel: String, candidatePos: Position): Void {
    CompilerDiagnostic.fail('GENES-DUPLICATE-EMITTED-NAME-001: Module `'
      + module
      + '` emits two declarations with the same name `'
      + emittedName
      + '`: '
      + declarationLabelForMember(existing)
      + ' and '
      + candidateLabel
      + '. Give each emitted declaration in one module a distinct name.',
      candidatePos);
  }

  public function addTypes(types: Array<Type>): Bool {
    var changed = false;
    for (type in types) {
      switch type {
        case TEnum(ref, params):
          final enumType = ref.get();
          if (findSameDeclaration('enum', enumType) != null)
            continue;
          final existing = findMemberWithEmittedName(enumType.name);
          if (existing != null)
            failDuplicateEmittedName(existing, enumType.name,
              declarationLabel('enum', enumType), enumType.pos);
          final name = TypeUtil.baseTypeFullName(enumType);
          if (context.concrete.indexOf(name) == -1)
            context.concrete.push(name);
          members.push(MEnum(enumType, params));
          changed = true;
        case TInst(ref, params):
          final classType = ref.get();
          if (findSameDeclaration('class', classType) != null)
            continue;
          final emitted = TypeUtil.className(classType);
          final existing = findMemberWithEmittedName(emitted);
          if (existing != null)
            failDuplicateEmittedName(existing, emitted,
              declarationLabelForClass(classType), classType.pos);
          final name = TypeUtil.baseTypeFullName(classType);
          if (context.concrete.indexOf(name) == -1)
            context.concrete.push(name);
          members.push(MClass(classType, params, fieldsOf(classType)));
          changed = true;
        case TType(ref, params):
          final definition = ref.get();
          if (findSameDeclaration('typedef', definition) != null)
            continue;
          function emitTypedef(): Void {
            final member = MType(definition, params);
            if (emitsAnySurface(member)) {
              final existing = findMemberWithEmittedName(definition.name);
              if (existing != null)
                failDuplicateEmittedName(existing, definition.name,
                  declarationLabel('typedef', definition), definition.pos);
            }
            members.push(member);
            changed = true;
          }
          function addIfConcrete(concreteType: BaseType): Void {
            final name = TypeUtil.baseTypeFullName(concreteType);
            final present = context.concrete.indexOf(name) > -1;
            if (context.recordConcreteCheck != null)
              context.recordConcreteCheck(module, name, present);
            if (present)
              emitTypedef();
          }
          switch Context.followWithAbstracts(definition.type) {
            case TEnum(enumRef, _):
              addIfConcrete(enumRef.get());
            case TInst(classRef, _):
              final followed = classRef.get();
              switch followed.kind {
                case KNormal #if (haxe_ver >= 4.2) |
                  KModuleFields(_) #end
                  | KGeneric | KGenericInstance(_, _) | KAbstractImpl(_):
                  addIfConcrete(followed);
                default:
                  emitTypedef();
              }
            default:
              emitTypedef();
          }
        case TAbstract(ref, _):
          final absType = ref.get();
          if (findSameDeclaration('abstract', absType) != null)
            continue;
          throw 'DependencyPlan attempted to materialize a non-module type';
        default:
          throw 'DependencyPlan attempted to materialize a non-module type';
      }
    }
    if (changed) {
      jsxPlan = null;
      tsNarrowingPlan = null;
      tsBoundaryPlan = null;
      tsIndexedAccessPlan = null;
      dependencyPlan = null;
      typeDependencies = null;
      declarationDependencies = null;
      codeDependencies = null;
      runtimeProjection = null;
      implementationProjection = null;
      tempPlan = null;
      localBindingPlan = null;
      lexicalBindingUsePlanCache = null;
      reactStateProjectionPlan = null;
      moduleFunctionRequestPlan = null;
      moduleFunctionPlan = null;
      moduleValuePlan = null;
      usesJsonTypesCache = null;
      reactStateInitializationPlanCache = null;
      namePlans.clear();
      cycleCache.clear();
      storedRuntimeRequests = null;
    }
    return changed;
  }

  /**
   * Adds one declaration that the reachability walk reached, unless the
   * module already has the exact declaration identified by `key`
   * (`Module.memberKey` / `DependencyPlan.moduleTypeKeyOf`). Returns true when
   * the member list changed, like `addTypes`.
   *
   * Why: the walk with stored edges of Stage 3, slice S2 knows a reached
   * declaration only by its `WalkStep` key. Most steps reach a declaration
   * that is a member already; then no typed value is needed. `resolve` gives
   * the typed value only when the declaration is absent, and `addTypes` makes
   * the final decision (including concrete-class checks and duplicate
   * emitted-name rejection), so the live walk and the walk with stored edges
   * share one member decision.
   */
  public function addDeclaration(key: String, resolve: Void->Type): Bool {
    if (hasMemberKey(key))
      return false;
    return addTypes([resolve()]);
  }

  /**
   * Makes `isCyclic` read `requests` as the internal runtime requests of
   * this module instead of building its dependency plan.
   *
   * Why: in a request of Stage 3, slice S2 that replays this module's stored
   * output, the module's plan is not built. Other modules still ask whether
   * an import cycle passes through it; `requests` are the stored internal
   * runtime requests of its last print, which equal a new plan's requests
   * while the checks of `IncrementalShadow.planReplay` hold. Only
   * `Generator` calls it, in a pass with stored edges, for a clean module.
   */
  public function replayRuntimeRequests(requests: Array<String>): Void {
    storedRuntimeRequests = requests;
  }

  /**
   * Returns the module paths that this module imports at run time, in
   * request order, without external specifiers: the paths that `isCyclic`
   * follows. Stored ones replace the plan after `replayRuntimeRequests`.
   */
  public function internalRuntimeRequests(): Array<String> {
    final stored = storedRuntimeRequests;
    if (stored != null)
      return stored;
    return [
      for (requestPlan in runtimeProjection.runtimeRequests)
        if (!requestPlan.request.external) requestPlan.request.path
    ];
  }

  /**
   * Returns the component names of this module when Genes splits it for
   * React Fast Refresh, or `null` when it stays one file
   * (`ReactRefreshModulePlan.componentNames`).
   *
   * Why: the generator asks once for the module itself, and every importer
   * asks again to know where each binding lives. The answer reads only facts
   * of this module, so it is computed once for each request.
   */
  public function reactRefreshComponents(): Null<Array<String>> {
    if (!reactRefreshComponentsKnown) {
      reactRefreshComponentsCache = ReactRefreshModulePlan.componentNames(this);
      reactRefreshComponentsKnown = true;
    }
    return reactRefreshComponentsCache;
  }

  /**
   * Returns the component names of the module `target` when Genes splits it
   * for React Fast Refresh, or `null` when it is one file, not in this
   * request, or the define is off.
   *
   * Why: with the split, the file `X.tsx` exports only components, and the
   * other declarations of `X` are exported by `X.fields.tsx`. So the output
   * of this module (an importer of `X`) depends on a fact of another module.
   * The incremental generator records the question for this module
   * (`IncrementalShadow.recordReactRefreshSplit`), so that it does not replay
   * a stored import of `X` after `X` became split or one file again.
   */
  public function reactRefreshSplitOf(target: String): Null<Array<String>> {
    if (!ReactRefreshModulePlan.enabled())
      return null;
    final names = if (context.reactRefreshSplitOf != null)
      context.reactRefreshSplitOf(target) else {
      final other = context.modules.get(target);
      other == null ? null : other.reactRefreshComponents();
    };
    genes.incremental.IncrementalShadow.recordReactRefreshSplit(module,
      target, ReactRefreshModulePlan.answerText(names));
    return names;
  }

  public function toPath(from: String) {
    return genes.util.PathUtil.relative(path, from.replace('.', '/'));
  }

  /**
   * Returns true when `test` reaches `asker` through internal runtime imports,
   * reading each visited module's requests through `runtimeRequestsOf`.
   *
   * Why: both `Module.isCyclic` and `IncrementalShadow.planReplay` share this
   * traversal without materializing clean `Module` values whose stored runtime
   * requests are already known (Stage 3, slice S3).
   */
  public static function reachesAtRuntime(asker: String, test: String,
      runtimeRequestsOf: String->Null<Array<String>>): Bool {
    final seen = new Set<String>();
    seen.add(asker);
    function walk(current: String): Bool {
      seen.add(current);
      final requests = runtimeRequestsOf(current);
      if (requests == null)
        return false;
      for (dependency in requests) {
        if (seen.exists(dependency)) {
          if (dependency == asker)
            return true;
          else
            continue;
        }
        if (walk(dependency))
          return true;
      }
      return false;
    }
    return walk(test);
  }

  public function isCyclic(test: String): Bool {
    final answer = switch cycleCache.get(test) {
      case null:
        final endTimer = timer('isCyclic');
        final lookup = context.runtimeRequestsOf != null ? context.runtimeRequestsOf : (name: String) ->
        {
          final v = context.modules.get(name);
          v == null ? null : v.internalRuntimeRequests();
        };
        final res = reachesAtRuntime(module, test, lookup);
        cycleCache.set(test, res);
        endTimer();
        res;
      case v: v;
    }
    // The answer depends on the imports of other modules. The incremental
    // generator records it for this module so that a replay can check it
    // (`IncrementalShadow.recordCycle`); without it this does nothing.
    genes.incremental.IncrementalShadow.recordCycle(module, test, answer);
    return answer;
  }

  function get_typeDependencies(): Dependencies {
    if (typeDependencies == null)
      typeDependencies = dependencyPlan.dependencies(this, [TypeOnly]);
    return typeDependencies;
  }

  function get_declarationDependencies(): Dependencies {
    if (declarationDependencies == null)
      declarationDependencies = dependencyPlan.dependencies(this,
        [DeclarationOnly]);
    return declarationDependencies;
  }

  function get_codeDependencies(): Dependencies {
    if (codeDependencies == null)
      codeDependencies = runtimeProjection.bindings;
    return codeDependencies;
  }

  /** Runtime-only ordered requests shared by cycle analysis and classic ESM. */
  function get_runtimeProjection(): DependencyProjection {
    if (runtimeProjection == null)
      runtimeProjection = dependencyPlan.projectImplementation(this, false);
    return runtimeProjection;
  }

  /** Runtime plus erasing TS-only bindings from one canonical alias allocator. */
  function get_implementationProjection(): DependencyProjection {
    if (implementationProjection == null)
      implementationProjection = dependencyPlan.projectImplementation(this,
        Context.defined('genes.ts'));
    return implementationProjection;
  }

  public function getMember(name: String) {
    for (member in members)
      switch member {
        case MClass({name: n}, _) | MEnum({name: n}, _) | MType({name: n}, _)
          if (n == name):
          return member;
        default:
      }
    return null;
  }

  /**
   * Returns the shared implementation/declaration projection for one member.
   *
   * Compiler-internal metadata hides every public/provenance surface while
   * retaining a local implementation so typed local uses still work. A
   * compiler-internal typedef is omitted only when it also declares
   * `@:genes.semanticOnly`, which means no emitted code may name that alias.
   * Ordinary members retain the existing projection.
   * Some libraries expose signatures through source-private helper types, so
   * changing Haxe privacy here would require a separate public-type
   * accessibility normalization rather than a printer flag.
   */
  public static function memberProjection(member: Member): MemberProjection {
    final base: Null<BaseType> = switch member {
      case MClass(type, _, _): type;
      case MEnum(type, _): type;
      case MType(type, _): type;
      case MMain(_): null;
    }
    if (base == null) {
      return {
        emitImplementation: true,
        exportImplementation: false,
        emitDeclaration: false,
        registerRuntimeType: false,
        emitSourcePosition: true
      };
    }
    final compilerInternal = CompilerInternal.isType(base.meta);
    final semanticOnlyType = compilerInternal
      && CompilerInternal.isSemanticOnlyType(base.meta)
      && member.match(MType(_, _));
    return {
      emitImplementation: !semanticOnlyType,
      exportImplementation: !compilerInternal,
      emitDeclaration: !compilerInternal,
      registerRuntimeType: !compilerInternal,
      emitSourcePosition: !compilerInternal
    };
  }

  /**
   * Projects semantic fields to the implementation/declaration output surface.
   *
   * Why: `@:genes.compilerInternal` carriers must survive Haxe typing and DCE so
   * `DependencyPlanBuilder` can inspect their expressions, but emitting them
   * would create a fake runtime/public value. Filtering inside `fieldsOf` would
   * be too early because that is also the semantic inventory.
   *
   * What/How: return a stable copy without compiler-internal fields. Both
   * implementation emitters and the declaration emitter call this at the last
   * shared field boundary, after dependency planning has consumed the original
   * ordered array.
   */
  public static function emittableFields(fields: Array<Field>): Array<Field> {
    return fields.filter(field -> !CompilerInternal.isField(field.meta));
  }

  static function hasExternSuper(s: ClassType)
    return switch s.superClass {
      case null: s.isExtern;
      case {t: _.get() => v}: hasExternSuper(v);
    }

  /**
   * Builds the emitter-facing field records for a typed class.
   *
   * With no surface, runtime emitters receive Haxe's post-DCE fields. Passing a
   * `PublicSurface` instead maps its pre-DCE, public-only members (including
   * overload identity) into the existing emitter record without coupling the
   * semantic model to target formatting. `retainedFields` constrains class
   * declarations to members present in emitted JS, while interfaces deliberately
   * remain complete because they erase at runtime. DependencyPlan independently
   * retains every type named by those surfaces without broadening classic JS.
   *
   * A record reads the typed body of its Haxe field only when a caller
   * first reads `Field.expr`. A record made from a surface member or an
   * overload signature reads it through `PublicMember.expr`, which also
   * reads on first use (genes-gz0l). One body is still read at once: the
   * constructor body, because its type and position give the record's
   * `type` and `pos`.
   */
  public static function fieldsOf(cl: ClassType,
      ?publicSurface: PublicSurface, ?surfaceParams: Array<Type>,
      includeCompilerGenerated = false, ?retainedFields: Array<Field>) {
    final fields: Array<Field> = [];
    // Reads the typed body of one field when a caller first asks for it
    // (see `Field`), and counts the read for the generation report.
    function readBody(field: ClassField): Void->Null<TypedExpr> {
      return () -> {
        genes.incremental.IncrementalShadow.recordBodyRead(cl.module);
        genes.incremental.RequestMeasure.bodyRead(field);
        return field.expr();
      };
    }
    final classDisableNativeAccessors = haxe.macro.Context.defined('genes.disable_native_accessors')
      || cl.meta.has(':genes.disableNativeAccessors');
    final abstractParams: Null<Array<TypeParameter>> = switch cl.kind {
      case KAbstractImpl(absRef): absRef.get().params;
      default: null;
    };
    inline function hasTypeParamNamed(params: Array<TypeParameter>,
        name: String): Bool {
      var found = false;
      for (existing in params)
        if (existing.name == name) {
          found = true;
          break;
        }
      return found;
    }
    inline function extractTsType(meta: MetaAccess): Null<String> {
      var extracted: Null<String> = null;
      if (meta.has(':ts.type')) {
        switch meta.extract(':ts.type') {
          case [{params: [{expr: EConst(CString(type))}]}]:
            extracted = type;
          default:
        }
      }
      if (extracted == null && meta.has(':genes.type')) {
        switch meta.extract(':genes.type') {
          case [{params: [{expr: EConst(CString(type))}]}]:
            extracted = type;
          default:
        }
      }
      return extracted;
    }
    function paramsFor(member: PublicMember): Array<TypeParameter> {
      final params = abstractParams != null
        && (member.ownership == AbstractInstance
          || member.ownership == AbstractConstructor) ? abstractParams.copy() : [];
      for (parameter in member.parameters) {
        if (!hasTypeParamNamed(params, parameter.name))
          params.push(parameter);
      }
      return params;
    }
    function fieldFromPublicMember(member: PublicMember): Field {
      if (member.isConstructor) {
        final constructorParameters = member.copyParameters();
        return {
          kind: Constructor,
          methodKind: null,
          type: member.type,
          meta: member.meta,
          readExpr: () -> member.expr,
          pos: member.pos,
          name: 'new',
          isStatic: false,
          ownership: member.ownership,
          #if (haxe_ver >= 4.2)
          isAbstract: false,
          #end
          isPublic: true,
          params: constructorParameters,
          callableSignature: CallableSignaturePlan.build(cl, member.type,
            constructorParameters, false),
          doc: member.doc,
          getter: false,
          setter: false,
          tsType: null,
          overloads: [
            for (signature in member.overloads)
              fieldFromPublicMember(signature)
          ]
        };
      }
      final maybeGetter = member.kind.match(FVar(AccCall, AccCall | AccNever));
      final maybeSetter = member.kind.match(FVar(AccCall | AccNever, AccCall));
      final allowAccessors = (maybeGetter || maybeSetter)
        && !classDisableNativeAccessors
        && !member.meta.has(':isVar')
        && !member.meta.has(':genes.disableNativeAccessors');
      final memberParameters = paramsFor(member);
      return {
        kind: switch member.kind {
          case FVar(_, _): Property;
          case FMethod(_): Method;
        },
        methodKind: switch member.kind {
          case FMethod(kind): kind;
          case FVar(_, _): null;
        },
        meta: member.meta,
        name: member.name,
        type: member.type,
        readExpr: () -> member.expr,
        pos: member.pos,
        isStatic: member.isStatic,
        ownership: member.ownership,
        #if (haxe_ver >= 4.2)
        isAbstract: member.isAbstract,
        #end
        isPublic: true,
        params: memberParameters,
        callableSignature: CallableSignaturePlan.build(cl, member.type,
          memberParameters, member.isStatic && member.kind.match(FMethod(_))),
        doc: member.doc,
        getter: allowAccessors && maybeGetter,
        setter: allowAccessors && maybeSetter,
        tsType: extractTsType(member.meta),
        overloads: [
          for (signature in member.overloads)
            fieldFromPublicMember(signature)
        ]
      };
    }
    if (publicSurface != null) {
      final concreteTypes = surfaceParams == null ? cl.params.map(parameter ->
        parameter.t) : surfaceParams;
      final constructor = publicSurface.constructorFor(concreteTypes);
      function emittedPublicName(name: String, meta: Null<MetaAccess>): String {
        final nativeName = TypeUtil.nativeName(meta);
        return nativeName == null ? name : nativeName;
      }
      function isRetained(member: PublicMember): Bool {
        return switch retainedFields {
          case null:
            true;
          case fieldsToMatch:
            Lambda.exists(fieldsToMatch,
              field -> field.isStatic == member.isStatic
                && (member.isConstructor ? field.kind.match(Constructor) : field.name == member.name
                  || emittedPublicName(field.name,
                    field.meta) == emittedPublicName(member.name, member.meta)));
        };
      }
      if (constructor != null && isRetained(constructor))
        fields.push(fieldFromPublicMember(constructor));
      for (member in publicSurface.instanceMembersFor(concreteTypes)) {
        if ((includeCompilerGenerated || !member.isCompilerGenerated)
          && isRetained(member))
          fields.push(fieldFromPublicMember(member));
      }
      for (member in publicSurface.staticMembersFor(concreteTypes)) {
        if ((includeCompilerGenerated || !member.isCompilerGenerated)
          && isRetained(member))
          fields.push(fieldFromPublicMember(member));
      }
      return fields;
    }
    switch cl.constructor {
      case null:
      case ctor:
        final ctorField = ctor.get();
        if (genes.incremental.RequestMeasure.active)
          genes.incremental.RequestMeasure.bodyRead(ctorField);
        final e = ctorField.expr();
        fields.push({
          kind: Constructor,
          methodKind: null,
          type: e.t,
          meta: null,
          exprValue: e,
          pos: e.pos,
          name: 'new',
          isStatic: false,
          ownership: Instance,
          #if (haxe_ver >= 4.2)
          isAbstract: false,
          #end
          isPublic: ctorField.isPublic,
          params: [],
          callableSignature: CallableSignaturePlan.build(cl, e.t, [], false),
          doc: null,
          getter: false,
          setter: false,
          tsType: null,
          overloads: [
            for (signature in ctorField.overloads.get())
              fieldFromPublicMember(PublicMember.capture(signature, false,
                true, false))
          ]
        });
    }
    final instanceFields = cl.fields.get();
    for (field in instanceFields) {
      final isMethod = field.kind.match(FMethod(_));
      final maybeGetter = !isMethod
        && field.kind.match(FVar(AccCall, AccCall | AccNever));
      final maybeSetter = !isMethod
        && field.kind.match(FVar(AccCall | AccNever, AccCall));
      final allowAccessors = (maybeGetter || maybeSetter)
        && !classDisableNativeAccessors
        && !field.meta.has(':isVar')
        && !field.meta.has(':genes.disableNativeAccessors');
      fields.push({
        kind: isMethod ? Method : Property,
        methodKind: switch field.kind {
          case FMethod(kind): kind;
          case FVar(_, _): null;
        },
        meta: field.meta,
        name: field.name,
        type: field.type,
        readExpr: readBody(field),
        pos: field.pos,
        isStatic: false,
        ownership: Instance,
        #if (haxe_ver >= 4.2)
        isAbstract: field.isAbstract,
        #end
        isPublic: field.isPublic,
        params: field.params,
        callableSignature: CallableSignaturePlan.build(cl, field.type,
          field.params, false),
        doc: field.doc,
        getter: allowAccessors && maybeGetter,
        setter: allowAccessors && maybeSetter,
        tsType: extractTsType(field.meta),
        overloads: isMethod ? [
          for (signature in field.overloads.get())
            fieldFromPublicMember(PublicMember.capture(signature, false,
              false, false))
        ] : []
      });
    }
    final statics = orderedClassStatics(cl, null, instanceFields.length == 0);
    for (field in statics) {
      final isMethod = field.kind.match(FMethod(_));
      final maybeGetter = !isMethod
        && field.kind.match(FVar(AccCall, AccCall | AccNever));
      final maybeSetter = !isMethod
        && field.kind.match(FVar(AccCall | AccNever, AccCall));
      final allowAccessors = (maybeGetter || maybeSetter)
        && !classDisableNativeAccessors
        && !field.meta.has(':isVar')
        && !field.meta.has(':genes.disableNativeAccessors');
      final ownership = PublicSurface.ownershipFor(cl, field, true, statics);
      final fieldParams = abstractParams != null
        && (ownership == AbstractInstance || ownership == AbstractConstructor) ? abstractParams.copy() : [];
      for (param in field.params) {
        if (hasTypeParamNamed(fieldParams, param.name))
          continue;
        fieldParams.push(param);
      }
      fields.push({
        kind: isMethod ? Method : Property,
        methodKind: switch field.kind {
          case FMethod(kind): kind;
          case FVar(_, _): null;
        },
        meta: field.meta,
        name: field.name,
        type: field.type,
        readExpr: readBody(field),
        pos: field.pos,
        isStatic: true,
        ownership: ownership,
        #if (haxe_ver >= 4.2)
        isAbstract: false,
        #end
        isPublic: field.isPublic,
        params: fieldParams,
        callableSignature: CallableSignaturePlan.build(cl, field.type,
          fieldParams, isMethod),
        doc: field.doc,
        getter: allowAccessors && maybeGetter,
        setter: allowAccessors && maybeSetter,
        tsType: extractTsType(field.meta),
        overloads: isMethod ? [
          for (signature in field.overloads.get())
            fieldFromPublicMember(PublicMember.capture(signature, true, false,
              false, PublicSurface.ownershipFor(cl, signature, true, statics)))
        ] : []
      });
    }
    return fields;
  }

  /**
   * Returns the static fields of `cl` in a deterministic order.
   *
   * Why: Haxe's `wrap_extern` (`calls.ml`) synthesizes a private `*_Impl_`
   * wrapper class for inline methods of an extern class used as values, and
   * prepends each newly wrapped static to `cl_ordered_statics`. On a warm
   * compiler server, wrapping two methods in separate requests leaves them
   * in the opposite order of a cold build (genes-f8vc.21), breaking warm/cold
   * byte parity in emitted `.ts`/`.tsx`/`.js`/`.d.ts` files and source maps.
   *
   * What/How: ordinary classes keep Haxe's exact static order (preserving
   * static initializer evaluation order). Only Haxe's synthetic extern-wrapper
   * classes (`KNormal`, non-extern, non-interface, `isPrivate == false`,
   * `*_Impl_` inside the module's `_<Module>` submodule — a combination that
   * user Haxe code cannot declare — with no superClass, interfaces,
   * constructor, `__init__`, or instance fields, and only `FMethod` statics)
   * sort a copy of their statics by source position `(file, min, max, name)`.
   */
  public static function orderedClassStatics(cl: ClassType,
      ?statics: Array<ClassField>,
      ?hasNoInstanceFields: Bool): Array<ClassField> {
    final list = statics != null ? statics : cl.statics.get();
    if (list.length == 0
      || !isExternWrapperClass(cl, list, hasNoInstanceFields))
      return list;
    final filtered = WarmExternWrapperGuard.filterLiveStatics(cl, list);
    if (filtered.length <= 1)
      return filtered;
    final sorted = filtered.copy();
    sorted.sort((left, right) -> {
      final lp = Context.getPosInfos(left.pos);
      final rp = Context.getPosInfos(right.pos);
      if (lp.file != rp.file) {
        final lf = genes.util.PathUtil.normalize(lp.file);
        final rf = genes.util.PathUtil.normalize(rp.file);
        if (lf != rf)
          return lf < rf ? -1 : 1;
      }
      if (lp.min != rp.min)
        return lp.min - rp.min;
      if (lp.max != rp.max)
        return lp.max - rp.max;
      return left.name < right.name ? -1 : (left.name > right.name ? 1 : 0);
    });
    return sorted;
  }

  /**
   * Cheap pre-check for Haxe's synthetic `wrap_extern` `*_Impl_` classes
   * before forcing `fields.get()` or `statics.get()`.
   */
  public static inline function mayBeExternWrapperClass(cl: ClassType): Bool {
    return !cl.isExtern
      && !cl.isInterface
      && !cl.isPrivate
      && cl.kind.equals(KNormal)
      && StringTools.endsWith(cl.name, '_Impl_');
  }

  /**
   * True when `cl` matches the exact shape of Haxe's synthetic `wrap_extern`
   * wrapper class (`<modulePack>._<ModuleShort>.<ModuleShort>_Impl_` with
   * `isPrivate == false`, `KNormal`, no super/interfaces/constructor/init/
   * instance fields, and only `FMethod` statics).
   */
  public static function isExternWrapperClass(cl: ClassType,
      ?statics: Array<ClassField>, ?hasNoInstanceFields: Null<Bool>): Bool {
    if (!mayBeExternWrapperClass(cl))
      return false;
    if (cl.superClass != null
      || cl.interfaces.length > 0
      || cl.constructor != null
      || cl.init != null)
      return false;
    final dot = cl.module.lastIndexOf('.');
    final moduleShort = dot == -1 ? cl.module : cl.module.substr(dot + 1);
    if (cl.name != moduleShort + '_Impl_')
      return false;
    final expectedPackLen = if (dot == -1) 1 else {
      var count = 2;
      var i = 0;
      while (i < dot) {
        if (cl.module.charCodeAt(i) == '.'.code)
          count++;
        i++;
      }
      count;
    };
    if (cl.pack.length != expectedPackLen
      || cl.pack[expectedPackLen - 1] != '_' + moduleShort)
      return false;
    if (dot != -1) {
      final modulePack = cl.module.substr(0, dot).split('.');
      for (i in 0...modulePack.length)
        if (cl.pack[i] != modulePack[i])
          return false;
    }
    final emptyInstance = hasNoInstanceFields != null ? hasNoInstanceFields : cl.fields.get()
      .length == 0;
    if (!emptyInstance)
      return false;
    final list = statics != null ? statics : cl.statics.get();
    for (field in list)
      if (!field.kind.match(FMethod(_)))
        return false;
    return true;
  }

  public function createContext(api: haxe.macro.JSGenApi): genes.Context {
    final typeAccessor = (type: TypeAccessor) -> switch type {
      case CoreAbstract(name) | DirectValue(name) | HostGlobal(name): name;
      case ImportedDeclaration(_, fallbackName, _, _, _): fallbackName;
      case ImportedAlias(_, fallbackName, _, _, _, _): fallbackName;
      case ImportedStaticField(_, fallbackName, _): fallbackName;
    }
    final recorded = genes.incremental.IncrementalShadow.recording();
    final owner = module;
    final context: genes.Context = {
      expr: api.generateStatement,
      value: api.generateValue,
      // With an active incremental generator, the feature questions and
      // additions of emission are recorded for this module, so that a later
      // request can replay its stored output (`IncrementalShadow`).
      hasFeature: recorded ? feature -> {
        final answer = api.hasFeature(feature);
        genes.incremental.IncrementalShadow.recordFeature(owner, feature,
          answer);
        answer;
      } : api.hasFeature,
      addFeature: recorded ? feature -> {
        genes.incremental.IncrementalShadow.recordAddition(owner, feature);
        api.addFeature(feature);
      } : api.addFeature,
      typeAccessor: typeAccessor
    }
    api.setTypeAccessor(type -> context.typeAccessor(type));
    // Opt-in report of modules that still reach Haxe's own printer.
    HaxePrinterUse.watch(context, module);
    return context;
  }
}
