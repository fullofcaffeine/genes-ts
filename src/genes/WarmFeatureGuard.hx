package genes;

#if macro
import haxe.macro.JSGenApi;
import haxe.macro.Type;
import haxe.macro.TypedExprTools;
import genes.util.TypeUtil;

private typedef CachedModuleFeatures = {
  final keptKey: String;
  final stampKey: String;
  final features: Array<String>;
}

private typedef RequestFeatureState = {
  final api: JSGenApi;
  final toGenerate: Map<String, Array<Type>>;
  final keptClasses: Map<String, Bool>;
  final keptClassCounts: Map<String, Int>;
  final keptClassObjects: Array<ClassType>;
  var keptFieldsComputed: Bool;
  var keptFields: Null<Map<String, Bool>>;
  final addedThisRequest: Map<String, Bool>;
  final isWarmRequest: Bool;
  final isModuleRequest: Bool;
  var liveComputed: Bool;
  var liveDefinedFeatures: Null<Map<String, Bool>>;
}

/**
 * Keeps warm Haxe compilation-server output equal to a cold build for two
 * Haxe 4.3.7 server-cache leaks (genes-f8vc.20):
 *
 * 1. Type-parameter constraints (`KTypeParameter` `:used` leak): Haxe 4.3.7's
 *    dead-code elimination marks `KTypeParameter` helper classes with `@:used`
 *    when traversing a function or type parameter constraint such as
 *    `pick<T: Square>`, and `Filters.restore_class_state` only restores types
 *    listed in `m.m_types`. On the second warm request, DCE sees `@:used`
 *    still set on `T` and skips marking `Square`, dropping `Square.area()` and
 *    reordering declarations. `onGenerateTypes` clears stale `:used` metadata
 *    on `KTypeParameter` declarations before DCE runs.
 *
 * 2. Sticky `__define_feature__` flags (`m_added_features` leak): when a warm
 *    request triggers lazy typing of a field that calls `__define_feature__`
 *    (for example `js.Boot.getClass` or `js.Boot.__resolveNativeClass` via a
 *    typed cast, or an unused method in a cached module), Haxe 4.3.7 records
 *    those features on the cached module's `m_added_features`. When a later
 *    warm request removes the last caller and DCE drops those fields while
 *    keeping the module loaded (for example `js.Boot` kept by `Std.string`),
 *    Haxe still replays those stale features into `api.hasFeature`.
 *
 * How:
 * - On a cold build (`!isWarmRequest`), `api.hasFeature` is trusted directly,
 *   and `DependencyPlanBuilder` passively records each kept module's
 *   `__define_feature__` calls into a persistent plain-string cache keyed by
 *   the module's post-DCE member list (`keptKey`) and each kept class's
 *   validated stamp (`stampKey`: `GenerationChangeSet.provenDeclarationStamp`
 *   when `-D genes.dev_incremental` is active, else the oldest valid
 *   `:genes.generate(N, nonce, key)` stamp).
 * - On a warm build, when `api.hasFeature(feature)` returns `true` for a
 *   feature known to come from `__define_feature__` (and not added during this
 *   request via `api.addFeature`), `WarmFeatureGuard` computes the exact set
 *   of live `__define_feature__` calls across `api.types` and `api.main` once
 *   per request. Clean modules hit the persistent cache with zero
 *   `field.expr()` reads; only modules whose kept members changed or that Haxe
 *   typed again are scanned.
 * - No Haxe `Type`, `ClassType`, or `TypedExpr` reference is stored in
 *   persistent state across requests.
 */
class WarmFeatureGuard {
  /**
   * Standard-library JS features defined through `__define_feature__` in Haxe
   * 4.3.7 (`std/js/`). Pre-seeding ensures sticky features are caught even if
   * an earlier request on the server failed before `generate` recorded them.
   */
  static final STD_DEFINED_FEATURES: Array<String> = [
    'js.Lib.global',
    "$global.$haxeUID",
    'js.Boot.isClass',
    'js.Boot.isInterface',
    'js.Boot.isEnum',
    'js.Boot.getClass',
    'String.fromCharCode',
    'Reflect.getProperty',
    'Reflect.setProperty',
    'Type.getSuperClass',
    'Type.getClassName',
    'Type.getEnumName',
    'Type.resolveClass',
    'Type.resolveEnum',
    'Type.allEnums'
  ];

  /** Per-module cached `__define_feature__` lists (plain strings only). */
  @:persistent static var moduleCache: Map<String,
    CachedModuleFeatures> = new Map();

  /**
   * Per-declaration cached member type-parameter presence masks (plain strings
   * and ints only, active only under `-D genes.dev_incremental`, keyed by
   * declaration key and validated exclusively against
   * `GenerationChangeSet.provenDeclarationStamp` — requiring a unique,
   * non-foreign, `sameObject`-proven stamp) so `clearTypeParamUsed` skips
   * `fields.get()` / `statics.get()` / `constructor.get()` / `overloads.get()`
   * / `anonRef.get()` on proven-unchanged declarations whose members have no
   * type parameters.
   */
  @:persistent static var typeParamMaskCache: Map<String, {
    final stamp: String;
    final mask: Int;
  }> = new Map();

  /** All features ever seen in `__define_feature__` plus `STD_DEFINED_FEATURES`. */
  @:persistent static var knownDefinedFeatures: Null<Map<String, Bool>> = null;

  /** Whether `onGenerateTypes` already ran for the current request. */
  static var onGenerateSeen = false;

  /** Active request state during `generateTransactional` / `generateModuleRequest`. */
  static var active: Null<RequestFeatureState> = null;

  /** Resets request-local state at the start of `Generator.use()`. */
  public static function beginInit(): Void {
    onGenerateSeen = false;
    active = null;
  }

  /** Releases request-local typed references once generation finishes or fails. */
  public static function endRequest(): Void {
    active = null;
  }

  /** True when `onGenerateTypes` already ran during this request. */
  public static function hasRunOnGenerate(): Bool {
    return onGenerateSeen;
  }

  /**
   * Runs inside `Context.onGenerate` before Haxe's dead-code elimination.
   * Clears stale `:used` marks left on `KTypeParameter` classes by an earlier
   * warm request on the compilation server.
   */
  public static function onGenerateTypes(types: Array<Type>,
      ?unwrapped: Array<genes.incremental.ModuleFingerprint.UnwrappedDeclaration>): Void {
    if (onGenerateSeen)
      return;
    onGenerateSeen = true;
    clearTypeParamUsed(types, unwrapped);
  }

  /**
   * Wraps `api` for one generation request so `hasFeature` never reports a
   * sticky `__define_feature__` flag whose defining code was removed by DCE.
   */
  public static function beginRequest(api: JSGenApi,
      toGenerate: Map<String, Array<Type>>, isWarmRequest: Bool,
      isModuleRequest: Bool,
      ?unwrapped: Array<genes.incremental.ModuleFingerprint.UnwrappedDeclaration>): JSGenApi {
    ensureKnownFeatures();
    final keptClasses = new Map<String, Bool>();
    final keptClassCounts = new Map<String, Int>();
    final keptClassObjects: Array<ClassType> = [];
    if (unwrapped != null) {
      for (decl in unwrapped) {
        switch decl {
          case UDClass(cls) if (!cls.isExtern && !cls.isInterface):
            keptClassObjects.push(cls);
            keptClasses.set(TypeUtil.baseTypeFullName(cls), true);
            final module = cls.module;
            keptClassCounts.set(module, (keptClassCounts.get(module) ?? 0) + 1);
          default:
        }
      }
    } else {
      for (module => types in toGenerate) {
        var classCount = 0;
        for (type in types) {
          switch type {
            case TInst(ref, _):
              final cls = ref.get();
              if (!cls.isExtern && !cls.isInterface) {
                classCount++;
                keptClassObjects.push(cls);
                keptClasses.set(TypeUtil.baseTypeFullName(cls), true);
              }
            default:
          }
        }
        if (classCount > 0)
          keptClassCounts.set(module, classCount);
      }
    }

    final state: RequestFeatureState = {
      api: api,
      toGenerate: toGenerate,
      keptClasses: keptClasses,
      keptClassCounts: keptClassCounts,
      keptClassObjects: keptClassObjects,
      keptFieldsComputed: false,
      keptFields: null,
      addedThisRequest: new Map(),
      isWarmRequest: isWarmRequest,
      isModuleRequest: isModuleRequest,
      liveComputed: false,
      liveDefinedFeatures: null
    };
    active = state;

    return {
      outputFile: api.outputFile,
      types: api.types,
      main: api.main,
      generateStatement: api.generateStatement,
      generateValue: api.generateValue,
      setTypeAccessor: api.setTypeAccessor,
      isKeyword: api.isKeyword,
      addFeature: feature -> {
        state.addedThisRequest.set(feature, true);
        api.addFeature(feature);
      },
      hasFeature: feature -> effectiveHasFeature(state, feature),
      quoteString: api.quoteString,
      buildMetaData: api.buildMetaData,
      setCurrentClass: api.setCurrentClass
    };
  }

  /**
   * Returns true when `cls` is one of the non-extern post-DCE classes in the
   * current request's `api.types` (not a dead type pulled in only for TS types).
   */
  public static function isKeptClass(cls: ClassType): Bool {
    final state = active;
    if (state == null || cls.isExtern || cls.isInterface)
      return false;
    return state.keptClasses.exists(TypeUtil.baseTypeFullName(cls));
  }

  /**
   * Records `__define_feature__` names observed in `api.main` or other
   * non-module-cacheable expressions during a full request so warm requests
   * validate them if they later become sticky.
   */
  public static function recordKnownFeatures(features: Array<String>): Void {
    final state = active;
    if (state == null || state.isModuleRequest || features.length == 0)
      return;
    recordKnown(features);
  }

  /**
   * Passively records `__define_feature__` names discovered while
   * `DependencyPlanBuilder` already walked kept classes of `module`.
   *
   * Discovered feature names are always recorded into `knownDefinedFeatures`
   * on full requests (including `@:overload` and `@:rtti` modules), while
   * `moduleCache` stores only complete, cacheable, stamp-bearing modules.
   */
  public static function recordFromPlan(module: String,
      visitedKeptClasses: Int, foundFeatures: Array<String>,
      cacheable: Bool): Void {
    final state = active;
    if (state == null || state.isModuleRequest)
      return;
    final unique = uniqueSorted(foundFeatures);
    if (unique.length > 0)
      recordKnown(unique);
    if (!cacheable)
      return;
    final expectedClasses = state.keptClassCounts.get(module);
    if (expectedClasses == null || visitedKeptClasses != expectedClasses)
      return;
    final types = state.toGenerate.get(module);
    if (types == null)
      return;
    final stampKey = moduleStampKey(types);
    if (stampKey == null)
      return;
    final keptKey = moduleKeptKey(types);
    moduleCache.set(module, {
      keptKey: keptKey,
      stampKey: stampKey,
      features: unique
    });
  }

  static function ensureKnownFeatures(): Map<String, Bool> {
    var known = knownDefinedFeatures;
    if (known == null) {
      known = new Map();
      for (feature in STD_DEFINED_FEATURES)
        known.set(feature, true);
      knownDefinedFeatures = known;
    }
    return known;
  }

  static function recordKnown(features: Array<String>): Void {
    final known = ensureKnownFeatures();
    for (feature in features)
      known.set(feature, true);
  }

  static function effectiveHasFeature(state: RequestFeatureState,
      feature: String): Bool {
    if (!state.api.hasFeature(feature))
      return false;
    if (!state.isWarmRequest)
      return true;
    if (state.addedThisRequest.exists(feature))
      return true;
    final known = ensureKnownFeatures();
    if (!known.exists(feature))
      return true;
    final live = ensureLiveDefinedFeatures(state);
    if (live.exists(feature))
      return true;
    if (ensureKeptFields(state).exists(feature))
      return true;
    return false;
  }

  /**
   * Builds the `<realDotPath>.<field>` set lazily on demand: only warm
   * requests asking `hasFeature` for a known `__define_feature__` absent from
   * `liveDefinedFeatures` ever consult it.
   */
  static function ensureKeptFields(state: RequestFeatureState): Map<String,
    Bool> {
    final existing = state.keptFields;
    if (state.keptFieldsComputed && existing != null)
      return existing;
    final fields = new Map<String, Bool>();
    for (cls in state.keptClassObjects) {
      final dotPath = realDotPath(cls);
      for (field in cls.statics.get())
        fields.set('$dotPath.${field.name}', true);
      for (field in cls.fields.get())
        fields.set('$dotPath.${field.name}', true);
    }
    state.keptFields = fields;
    state.keptFieldsComputed = true;
    return fields;
  }

  static function ensureLiveDefinedFeatures(state: RequestFeatureState): Map<String,
    Bool> {
    final existing = state.liveDefinedFeatures;
    if (state.liveComputed && existing != null)
      return existing;
    final live = new Map<String, Bool>();
    for (module => types in state.toGenerate) {
      if (!state.keptClassCounts.exists(module))
        continue;
      final keptKey = moduleKeptKey(types);
      final stampKey = state.isModuleRequest ? null : moduleStampKey(types);
      final cached = moduleCache.get(module);
      final features = if (cached != null
        && stampKey != null
        && cached.keptKey == keptKey
        && cached.stampKey == stampKey) {
        cached.features;
      } else {
        final scanned = scanModuleTypes(types);
        recordKnown(scanned);
        if (stampKey != null) {
          moduleCache.set(module, {
            keptKey: keptKey,
            stampKey: stampKey,
            features: scanned
          });
        }
        scanned;
      };
      for (feature in features)
        live.set(feature, true);
    }
    if (state.api.main != null) {
      final mainFeatures: Array<String> = [];
      collectDefinedFeaturesFromExpr(state.api.main, mainFeatures);
      recordKnown(mainFeatures);
      for (feature in mainFeatures)
        live.set(feature, true);
    }
    state.liveDefinedFeatures = live;
    state.liveComputed = true;
    return live;
  }

  static function scanModuleTypes(types: Array<Type>): Array<String> {
    final found: Array<String> = [];
    function scanField(field: ClassField): Void {
      genes.incremental.RequestMeasure.bodyRead(field);
      final body = field.expr();
      if (body != null)
        collectDefinedFeaturesFromExpr(body, found);
      for (signature in field.overloads.get()) {
        genes.incremental.RequestMeasure.bodyRead(signature);
        final overloadBody = signature.expr();
        if (overloadBody != null)
          collectDefinedFeaturesFromExpr(overloadBody, found);
      }
    }
    for (type in types) {
      switch type {
        case TInst(ref, _):
          final cls = ref.get();
          if (cls.isExtern || cls.isInterface)
            continue;
          for (field in cls.statics.get())
            scanField(field);
          for (field in cls.fields.get())
            scanField(field);
          final ctor = cls.constructor;
          if (ctor != null)
            scanField(ctor.get());
          final init = cls.init;
          if (init != null)
            collectDefinedFeaturesFromExpr(init, found);
        default:
      }
    }
    return uniqueSorted(found);
  }

  static function collectDefinedFeaturesFromExpr(expr: TypedExpr,
      out: Array<String>): Void {
    switch expr.expr {
      case TCall({expr: TIdent('__define_feature__')},
        [{expr: TConst(TString(feature))}, _]):
        out.push(feature);
      default:
    }
    TypedExprTools.iter(expr,
      child -> collectDefinedFeaturesFromExpr(child, out));
  }

  static function moduleKeptKey(types: Array<Type>): String {
    final buf = new StringBuf();
    for (type in types) {
      switch type {
        case TInst(ref, _):
          final cls = ref.get();
          if (cls.isExtern || cls.isInterface)
            continue;
          buf.add('C:');
          buf.add(TypeUtil.baseTypeFullName(cls));
          final ctor = cls.constructor;
          if (ctor != null) {
            buf.add('|n:');
            buf.add(Std.string(ctor.get().overloads.get().length));
          }
          if (cls.init != null)
            buf.add('|init');
          for (field in cls.statics.get()) {
            buf.add('|s:');
            buf.add(field.name);
            final ovs = field.overloads.get().length;
            if (ovs > 0) {
              buf.add('#');
              buf.add(Std.string(ovs));
            }
          }
          for (field in cls.fields.get()) {
            buf.add('|i:');
            buf.add(field.name);
            final ovs = field.overloads.get().length;
            if (ovs > 0) {
              buf.add('#');
              buf.add(Std.string(ovs));
            }
          }
          buf.add('\n');
        default:
      }
    }
    return buf.toString();
  }

  /**
   * Returns a key formed from each kept class's validated stamp: when
   * incremental tracking is active, requires the `sameObject`-proven stamp
   * from `GenerationChangeSet.provenDeclarationStamp`; otherwise uses the
   * oldest valid `:genes.generate(N, nonce, key)` stamp for the current
   * macro-interpreter nonce and declaration key. Returns `null` if any kept
   * class lacks a valid stamp (for example `@:rtti`, a copied foreign stamp,
   * an interpreter-restart stamp, or a failed `sameObject` proof).
   */
  static function moduleStampKey(types: Array<Type>): Null<String> {
    final incremental = genes.incremental.GenerationChangeSet.isIncrementalActive();
    final currentNonce = incremental ? '' : Generator.generatorNonce();
    final buf = new StringBuf();
    for (type in types) {
      switch type {
        case TInst(ref, _):
          final cls = ref.get();
          if (cls.isExtern || cls.isInterface)
            continue;
          final fullName = originalClassFullName(cls);
          final declKey = 'class:' + fullName;
          final stamp = incremental ? genes.incremental.GenerationChangeSet.provenDeclarationStamp(declKey) : oldestGenerationStamp(cls.meta,
            currentNonce, declKey);
          if (stamp == null)
            return null;
          buf.add(fullName);
          buf.add('=');
          buf.add(stamp);
          buf.add(';');
        default:
      }
    }
    return buf.toString();
  }

  /**
   * True when `meta` already carries a `:genes.generate(N, nonce, key)` entry
   * matching the current macro-interpreter `currentNonce` and `declKey`.
   */
  public static function hasValidGenerationStamp(meta: MetaAccess,
      currentNonce: String, declKey: String): Bool {
    return oldestGenerationStamp(meta, currentNonce, declKey) != null;
  }

  /**
   * Returns `<currentNonce>:<minN>` for the oldest `:genes.generate(N, nonce, key)`
   * stamp on `meta` matching `currentNonce` and `declKey`, or `null` when none
   * matches. Matching both `currentNonce` and `declKey` rejects stamps left
   * over from an earlier macro interpreter or copied from another declaration.
   */
  static function oldestGenerationStamp(meta: MetaAccess,
      currentNonce: String, declKey: String): Null<String> {
    var bestValue: Null<String> = null;
    var bestInt = 0;
    for (entry in meta.extract(':genes.generate')) {
      final params = entry.params;
      if (params != null && params.length == 3) {
        switch params {
          case [
            {expr: EConst(CInt(value))},
            {expr: EConst(CString(stampNonce, _))},
            {expr: EConst(CString(stampKey, _))}
          ] if (stampNonce == currentNonce && stampKey == declKey):
            final parsed = Std.parseInt(value);
            if (parsed != null && (bestValue == null || parsed < bestInt)) {
              bestInt = parsed;
              bestValue = value;
            }
          default:
        }
      }
    }
    return bestValue == null ? null : '$currentNonce:$bestValue';
  }

  static function uniqueSorted(values: Array<String>): Array<String> {
    if (values.length <= 1)
      return values.copy();
    final seen = new Map<String, Bool>();
    final unique: Array<String> = [];
    for (value in values) {
      if (!seen.exists(value)) {
        seen.set(value, true);
        unique.push(value);
      }
    }
    unique.sort(Reflect.compare);
    return unique;
  }

  static function typeParamStamp(declKey: String): Null<String> {
    return
      genes.incremental.GenerationChangeSet.provenDeclarationStamp(declKey);
  }

  static function clearTypeParamUsed(types: Array<Type>,
      ?unwrapped: Array<genes.incremental.ModuleFingerprint.UnwrappedDeclaration>): Void {
    function clearParams(params: Array<TypeParameter>): Void {
      for (param in params) {
        switch param.t {
          case TInst(ref, _):
            final tp = ref.get();
            if (tp.kind.match(KTypeParameter(_)) && tp.meta.has(':used'))
              tp.meta.remove(':used');
          default:
        }
      }
    }
    function applyClassMask(cls: ClassType, mask: Int): Void {
      if (mask == 0)
        return;
      final checkOverloads = (mask & 8) != 0;
      if ((mask & 1) != 0) {
        final ctor = cls.constructor;
        if (ctor != null) {
          final c = ctor.get();
          if (c.params.length > 0)
            clearParams(c.params);
          if (checkOverloads)
            for (ov in c.overloads.get())
              if (ov.params.length > 0)
                clearParams(ov.params);
        }
      }
      if ((mask & 2) != 0) {
        for (field in cls.statics.get()) {
          if (field.params.length > 0)
            clearParams(field.params);
          if (checkOverloads && field.kind.match(FMethod(_)))
            for (ov in field.overloads.get())
              if (ov.params.length > 0)
                clearParams(ov.params);
        }
      }
      if ((mask & 4) != 0) {
        for (field in cls.fields.get()) {
          if (field.params.length > 0)
            clearParams(field.params);
          if (checkOverloads && field.kind.match(FMethod(_)))
            for (ov in field.overloads.get())
              if (ov.params.length > 0)
                clearParams(ov.params);
        }
      }
    }
    function clearClass(cls: ClassType): Void {
      if (cls.params.length > 0)
        clearParams(cls.params);
      final hasRealPath = cls.meta.has(':realPath');
      final declKey = hasRealPath ? '' : 'class:'
        + TypeUtil.baseTypeFullName(cls);
      if (!hasRealPath) {
        final reqMask = genes.incremental.GenerationChangeSet.requestTypeParamMask(declKey);
        if (reqMask != null) {
          applyClassMask(cls, reqMask);
          return;
        }
      }
      final stamp = hasRealPath ? null : typeParamStamp(declKey);
      final cached = stamp != null ? typeParamMaskCache.get(declKey) : null;
      if (cached != null && cached.stamp == stamp) {
        applyClassMask(cls, cached.mask);
        return;
      }
      var mask = 0;
      final ctor = cls.constructor;
      if (ctor != null) {
        final c = ctor.get();
        if (c.params.length > 0) {
          mask |= 1;
          clearParams(c.params);
        }
        for (ov in c.overloads.get())
          if (ov.params.length > 0) {
            mask |= 1 | 8;
            clearParams(ov.params);
          }
      }
      for (field in cls.statics.get()) {
        if (field.params.length > 0) {
          mask |= 2;
          clearParams(field.params);
        }
        if (field.kind.match(FMethod(_)))
          for (ov in field.overloads.get())
            if (ov.params.length > 0) {
              mask |= 2 | 8;
              clearParams(ov.params);
            }
      }
      for (field in cls.fields.get()) {
        if (field.params.length > 0) {
          mask |= 4;
          clearParams(field.params);
        }
        if (field.kind.match(FMethod(_)))
          for (ov in field.overloads.get())
            if (ov.params.length > 0) {
              mask |= 4 | 8;
              clearParams(ov.params);
            }
      }
      if (stamp != null)
        typeParamMaskCache.set(declKey, {stamp: stamp, mask: mask});
    }
    function clearEnum(enm: EnumType): Void {
      if (enm.params.length > 0)
        clearParams(enm.params);
      final hasRealPath = enm.meta.has(':realPath');
      final declKey = hasRealPath ? '' : 'enum:'
        + TypeUtil.baseTypeFullName(enm);
      if (!hasRealPath) {
        final reqMask = genes.incremental.GenerationChangeSet.requestTypeParamMask(declKey);
        if (reqMask != null) {
          if (reqMask == 0)
            return;
          for (construct in enm.constructs)
            if (construct.params.length > 0)
              clearParams(construct.params);
          return;
        }
      }
      final stamp = hasRealPath ? null : typeParamStamp(declKey);
      final cached = stamp != null ? typeParamMaskCache.get(declKey) : null;
      if (cached != null && cached.stamp == stamp) {
        if (cached.mask == 0)
          return;
        for (construct in enm.constructs)
          if (construct.params.length > 0)
            clearParams(construct.params);
        return;
      }
      var mask = 0;
      for (construct in enm.constructs)
        if (construct.params.length > 0) {
          mask = 1;
          clearParams(construct.params);
        }
      if (stamp != null)
        typeParamMaskCache.set(declKey, {stamp: stamp, mask: mask});
    }
    function clearTypedef(def: DefType): Void {
      if (def.params.length > 0)
        clearParams(def.params);
      switch def.type {
        case TAnonymous(anonRef):
          final hasRealPath = def.meta.has(':realPath');
          final declKey = hasRealPath ? '' : 'typedef:'
            + TypeUtil.baseTypeFullName(def);
          if (!hasRealPath) {
            final reqMask = genes.incremental.GenerationChangeSet.requestTypeParamMask(declKey);
            if (reqMask != null) {
              if (reqMask == 0)
                return;
              for (field in anonRef.get().fields)
                if (field.params.length > 0)
                  clearParams(field.params);
              return;
            }
          }
          final stamp = hasRealPath ? null : typeParamStamp(declKey);
          final cached = stamp != null ? typeParamMaskCache.get(declKey) : null;
          if (cached != null && cached.stamp == stamp) {
            if (cached.mask == 0)
              return;
            for (field in anonRef.get().fields)
              if (field.params.length > 0)
                clearParams(field.params);
            return;
          }
          var mask = 0;
          for (field in anonRef.get().fields)
            if (field.params.length > 0) {
              mask = 1;
              clearParams(field.params);
            }
          if (stamp != null)
            typeParamMaskCache.set(declKey, {stamp: stamp, mask: mask});
        default:
      }
    }
    // Deduplicate classes by `TypeUtil.baseTypeFullName(cls)` so same-package
    // `private class` declarations with identical `ref.toString()` never skip
    // clearing. Track `KAbstractImpl` ref paths only when unique so `abs.impl`
    // skips `impl.get()` when already cleared as a `UDClass` (if two impl refs
    // ever collide, poison to `null` and fall through to `impl.get()`).
    final seenClasses = new Map<String, Bool>();
    if (unwrapped != null && unwrapped.length == types.length) {
      final seenImplRefs = new Map<String, Null<String>>();
      final abstractImpls: Array<Ref<ClassType>> = [];
      for (index => decl in unwrapped) {
        switch decl {
          case UDClass(cls):
            final fullName = TypeUtil.baseTypeFullName(cls);
            if (!seenClasses.exists(fullName)) {
              seenClasses.set(fullName, true);
              clearClass(cls);
            }
            if (cls.kind.match(KAbstractImpl(_))) {
              switch types[index] {
                case TInst(ref, _):
                  genes.incremental.ModuleFingerprint.recordClassRefName(seenImplRefs,
                    ref.toString(), fullName);
                default:
              }
            }
          case UDEnum(enm):
            clearEnum(enm);
          case UDTypedef(def):
            clearTypedef(def);
          case UDAbstract(abs):
            if (abs.params.length > 0)
              clearParams(abs.params);
            final impl = abs.impl;
            if (impl != null)
              abstractImpls.push(impl);
          case UDOther:
        }
      }
      for (impl in abstractImpls) {
        final knownFullName = seenImplRefs.get(impl.toString());
        if (knownFullName != null && seenClasses.exists(knownFullName))
          continue;
        final implCls = impl.get();
        final fullName = TypeUtil.baseTypeFullName(implCls);
        if (!seenClasses.exists(fullName)) {
          seenClasses.set(fullName, true);
          clearClass(implCls);
        }
      }
      return;
    }
    final seenImplRefs = new Map<String, Null<String>>();
    final abstractImpls: Array<Ref<ClassType>> = [];
    for (type in types) {
      switch type {
        case TInst(ref, _):
          final cls = ref.get();
          final fullName = TypeUtil.baseTypeFullName(cls);
          if (!seenClasses.exists(fullName)) {
            seenClasses.set(fullName, true);
            clearClass(cls);
          }
          if (cls.kind.match(KAbstractImpl(_)))
            genes.incremental.ModuleFingerprint.recordClassRefName(seenImplRefs,
              ref.toString(), fullName);
        case TEnum(ref, _):
          clearEnum(ref.get());
        case TType(ref, _):
          clearTypedef(ref.get());
        case TAbstract(ref, _):
          final abs = ref.get();
          if (abs.params.length > 0)
            clearParams(abs.params);
          final impl = abs.impl;
          if (impl != null)
            abstractImpls.push(impl);
        default:
      }
    }
    for (impl in abstractImpls) {
      final knownFullName = seenImplRefs.get(impl.toString());
      if (knownFullName != null && seenClasses.exists(knownFullName))
        continue;
      final implCls = impl.get();
      final fullName = TypeUtil.baseTypeFullName(implCls);
      if (!seenClasses.exists(fullName)) {
        seenClasses.set(fullName, true);
        clearClass(implCls);
      }
    }
  }

  /**
   * Returns `cls`'s pre-`Filters.rename_types` `module.name` key by reading
   * the declared name segment from `:realPath` when Haxe renamed a `@:native`
   * class before generation.
   */
  static function originalClassFullName(cls: ClassType): String {
    if (cls.meta.has(':realPath')) {
      for (entry in cls.meta.extract(':realPath')) {
        final params = entry.params;
        if (params != null && params.length == 1) {
          switch params[0].expr {
            case EConst(CString(path, _)):
              final dot = path.lastIndexOf('.');
              final declaredName = dot >= 0 ? path.substr(dot + 1) : path;
              return cls.module + '.' + declaredName;
            default:
          }
        }
      }
    }
    return TypeUtil.baseTypeFullName(cls);
  }

  static function realDotPath(cls: ClassType): String {
    if (cls.meta.has(':realPath')) {
      for (entry in cls.meta.extract(':realPath')) {
        final params = entry.params;
        if (params != null && params.length == 1) {
          switch params[0].expr {
            case EConst(CString(path, _)):
              return path;
            default:
          }
        }
      }
    }
    return cls.pack.length > 0 ? cls.pack.join('.') + '.' + cls.name : cls.name;
  }
}
#end
