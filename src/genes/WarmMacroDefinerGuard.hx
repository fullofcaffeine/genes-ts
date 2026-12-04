package genes;

#if macro
import haxe.io.Path;
import haxe.macro.CompilationServer;
import haxe.macro.Compiler;
import haxe.macro.Context;
import haxe.macro.Expr.Position;
import haxe.macro.Type;
import haxe.macro.TypedExprTools;
import sys.FileSystem;
import sys.io.File;
import genes.ts.Imports;
import genes.util.PathUtil;

private typedef MacroDefinerScope = {
  final definers: Array<String>;
  final pendingInitOrphans: Array<String>;
  final pendingDefiners: Array<String>;
  final pendingWatchStats: Array<String>;
  final confirmedInitSynthetics: Array<String>;
}

private typedef MacroCallerScan = {
  final callers: Map<String, Bool>;
  final macroProviderFiles: Map<String, Bool>;
  final sanitizedByFile: Map<String, String>;
  final importHxByDir: Map<String, String>;
}

private typedef SyntheticModuleInfo = {
  final module: String;
  final posFile: Null<String>;
  final rawPosFile: Null<String>;
}

/**
 * Keeps warm Haxe compilation-server full builds equal to cold builds when a
 * cached module's macro defines a synthetic type in another module (via
 * `Context.defineType(def, moduleDependency)` or `Context.defineType(def)`)
 * without creating a dependency from the defining module to the defined type
 * (genes-f8vc.14.39).
 *
 * Why: Haxe 4.3.7's compilation server reloads a cached module only when
 * another loaded module lists it in `m_deps`. If `mr.reach.Definer` calls a
 * macro that defines `mr.reach.OwnerCompanion` (referencing `mr.reach.Hidden`)
 * and returns an ordinary expression without referencing `OwnerCompanion`,
 * reusing `Definer` from the cache on a later warm full build skips the macro,
 * so `OwnerCompanion` and `Hidden` disappear from the warm build while a cold
 * build still emits them.
 *
 * By contrast, `genes.ts.Imports` holders (created with `Context.defineType`
 * without `moduleDependency` and immediately referenced by the returned
 * expression), `@:generic` instantiations, and build-macro types referenced by
 * their defining module (such as `Cloner` -> `Clone`) are listed in their
 * definer's `m_deps`, so Haxe reloads them automatically. Types created by an
 * `onAfterTyping` callback (`afterTypingWave > 1`, such as `LateMacro`) are
 * recreated on every request and likewise need no file invalidation.
 *
 * How:
 * - On normal builds with no wave-1 non-holder synthetic module, `onAfterTyping`
 *   exits immediately with zero `field.expr()` scans, zero disk reads, and
 *   zero invalidations.
 * - When a wave-1 synthetic module is not referenced by any macro-calling
 *   module in the program (an orphan macro-defined module), this guard records
 *   the project macro-calling file(s) (or all project source files as a
 *   fallback if a global metadata macro left no source mention) in
 *   `@:persistent` plain-string state scoped by working directory and
 *   classpaths.
 * - On the next warm full build (never on module preview requests or display
 *   requests), `beginInit` invalidates those recorded definer files via
 *   `CompilationServer.invalidateFiles` before typing begins so Haxe retypes
 *   them and re-runs their macros. Once an edit stops defining orphan
 *   synthetic modules, `commitRequest` clears the scope so subsequent builds
 *   return to zero invalidations.
 * - No Haxe `Type`, `ClassType`, `Ref`, or `TypedExpr` survives across
 *   requests.
 */
class WarmMacroDefinerGuard {
  static inline final MAX_SCOPES = 16;
  static inline final MAX_TYPE_DEPTH = 32;
  static inline final ENV_SCOPES_KEY = 'GENES_INTERNAL_WARM_MACRO_DEFINER_SCOPES';
  static inline final MAX_ENV_BYTES = 32768;
  static inline final SEEN_SYNTHETIC_META = ':genes.warm_macro_seen';

  @:persistent static var scopes: Map<String, MacroDefinerScope> = new Map();
  @:persistent static var scopeOrder: Array<String> = [];
  @:persistent static var envHydrated = false;

  static var activeScopeKey: Null<String> = null;
  static var enabledForRequest = false;
  static var afterInitMacrosRegistered = false;
  static var afterTypingRegistered = false;
  static var commitRegistered = false;
  static var afterTypingWave = 0;
  static var discoveredDefiners: Array<String> = [];
  static var discoveredPendingInitOrphans: Array<String> = [];
  static var discoveredPendingDefiners: Array<String> = [];
  static var discoveredPendingWatchStats: Array<String> = [];
  static var requestConfirmedInitSynthetics: Map<String, Bool> = new Map();
  static var requestConfirmedTypingOrphans: Map<String, Bool> = new Map();
  static var requestPresentSynthetics: Map<String, Bool> = new Map();
  static var genesRootCached: Null<String> = null;
  static var genesRootChecked = false;

  /**
   * Resets request-local state at the start of `Generator.use()` and, on a
   * warm full request whose previous build produced an orphan macro-defined
   * module, invalidates the recorded definer file(s) before typing starts.
   */
  public static function beginInit(isModuleRequest: Bool): Void {
    activeScopeKey = null;
    enabledForRequest = false;
    afterInitMacrosRegistered = false;
    afterTypingRegistered = false;
    commitRegistered = false;
    afterTypingWave = 0;
    discoveredDefiners = [];
    discoveredPendingInitOrphans = [];
    discoveredPendingDefiners = [];
    discoveredPendingWatchStats = [];
    requestConfirmedInitSynthetics = new Map();
    requestConfirmedTypingOrphans = new Map();
    requestPresentSynthetics = new Map();
    genesRootCached = null;
    genesRootChecked = false;

    if (isModuleRequest || Context.defined('display'))
      return;

    enabledForRequest = true;
    hydrateScopesFromEnv();
    final scopeKey = computeScopeKey();
    activeScopeKey = scopeKey;

    final scope = scopes.get(scopeKey);
    if (scope == null)
      return;
    touchScope(scopeKey);

    for (mod in scope.confirmedInitSynthetics)
      requestConfirmedInitSynthetics.set(mod, true);

    if (scope.definers.length > 0) {
      final toInvalidate: Array<String> = [];
      for (file in scope.definers) {
        if (FileSystem.exists(file) && !FileSystem.isDirectory(file))
          toInvalidate.push(file);
      }
      if (toInvalidate.length > 0)
        CompilationServer.invalidateFiles(toInvalidate);
      else if (scope.pendingInitOrphans.length == 0
        && scope.confirmedInitSynthetics.length == 0)
        removeScope(scopeKey);
    }
  }

  /**
   * Registers the init-macro probe, after-typing scan, and post-generation
   * commit hooks once per eligible full request.
   */
  public static function install(): Void {
    if (!enabledForRequest)
      return;
    final scopeKey = activeScopeKey;
    final scope = scopeKey != null ? scopes.get(scopeKey) : null;
    if (scope != null && scope.pendingInitOrphans.length > 0
      && !afterInitMacrosRegistered) {
      afterInitMacrosRegistered = true;
      Context.onAfterInitMacros(onAfterInitMacros);
    }
    if (!afterTypingRegistered) {
      afterTypingRegistered = true;
      Context.onAfterTyping(onAfterTyping);
    }
    if (!commitRegistered) {
      commitRegistered = true;
      Context.onAfterGenerate(commitRequest);
    }
  }

  static function onAfterInitMacros(): Void {
    if (!enabledForRequest)
      return;
    final scopeKey = activeScopeKey;
    if (scopeKey == null)
      return;
    final scope = scopes.get(scopeKey);
    if (scope == null || scope.pendingInitOrphans.length == 0)
      return;

    // Never probe cached modules via `Context.getModule` if a candidate definer
    // or any of its watched dependencies / macro providers changed on disk:
    // Haxe will re-type the definer on this request, and pre-loading a cached
    // synthetic into the active compilation would cause a "Type name ... is
    // redefined" collision when `Context.defineType` runs.
    if (!allWatchStatsUnchanged(scope.pendingWatchStats))
      return;

    var loadedCachedTypingOrphan = false;
    var missingTypingOrphan = false;
    for (mod in scope.pendingInitOrphans) {
      final probeState = try {
        final modTypes = Context.getModule(mod);
        if (modTypes.length > 0 && !moduleTypesHaveSeenStamp(modTypes))
          0
        else
          1;
      } catch (_:haxe.Exception) {
        2;
      };
      if (probeState == 0) {
        requestConfirmedInitSynthetics.set(mod, true);
      } else {
        requestConfirmedTypingOrphans.set(mod, true);
        if (probeState == 1)
          loadedCachedTypingOrphan = true;
        else
          missingTypingOrphan = true;
      }
    }

    // Invalidate `pendingDefiners` in this same request only when
    // `Context.getModule` did NOT load a cached typing-time synthetic into the
    // active compilation (i.e. it threw because the synthetic was evicted).
    // When `probeState == 1`, the cached synthetic is already loaded into this
    // compilation and its definers are unchanged, so this request emits it
    // cleanly without redefinition and `onAfterTyping` promotes
    // `pendingDefiners` to `scope.definers` for all subsequent warm requests.
    if (missingTypingOrphan && !loadedCachedTypingOrphan
      && scope.pendingDefiners.length > 0) {
      final toInvalidate: Array<String> = [];
      for (file in scope.pendingDefiners) {
        if (FileSystem.exists(file) && !FileSystem.isDirectory(file))
          toInvalidate.push(file);
      }
      if (toInvalidate.length > 0)
        CompilationServer.invalidateFiles(toInvalidate);
    }
  }

  static function onAfterTyping(types: Array<ModuleType>): Void {
    if (!enabledForRequest)
      return;
    afterTypingWave++;
    // Only wave 1 holds types produced during module typing. Subsequent waves
    // come from `onAfterTyping` callbacks that run fresh on every request.
    if (afterTypingWave > 1)
      return;

    final projectRoots = projectClassPathRoots();
    final requestFiles = new Map<String, Bool>();
    final moduleToFile = new Map<String, String>();
    final presentModules = new Map<String, Bool>();
    final syntheticMap = new Map<String, SyntheticModuleInfo>();
    final importHolders: Array<{module: String, definer: String}> = [];

    for (mt in types) {
      final base = moduleBaseType(mt);
      if (base == null)
        continue;
      presentModules.set(base.module, true);
      final file = posFile(base.pos);
      final transparent = file != null && isTransparentFile(file);
      if (file != null && !transparent) {
        requestFiles.set(file, true);
        if (!moduleToFile.exists(base.module)
          && fileMatchesModule(file, base.module))
          moduleToFile.set(base.module, file);
      }

      if (transparent
        && (fileMatchesModule(file, base.module)
          || isTransparentModule(base.module)))
        continue;

      switch mt {
        case TClassDecl(ref):
          final cls = ref.get();
          if (cls.meta.has(':genericInstance')
            || cls.kind.match(KGenericInstance(_, _)))
            continue;
          if (cls.pack.join('.') == Imports.HOLDER_PACKAGE
            && cls.meta.has(Imports.HOLDER_DEFINER_META)) {
            final definer = extractStringMeta(cls.meta,
              Imports.HOLDER_DEFINER_META);
            if (definer != null) {
              importHolders.push({module: cls.module, definer: definer});
              continue;
            }
          }
        default:
      }

      if (isTransparentModule(base.module))
        continue;

      final rawPos = rawPosFile(base.pos);
      if (isInitMacroRawPos(rawPos))
        continue;

      if ((file == null || !fileMatchesModule(file, base.module))
        && !moduleHasSourceFile(base.module, projectRoots)) {
        requestPresentSynthetics.set(base.module, true);
        if (requestConfirmedInitSynthetics.exists(base.module))
          continue;
        if (!syntheticMap.exists(base.module)) {
          syntheticMap.set(base.module, {
            module: base.module,
            posFile: file,
            rawPosFile: rawPos
          });
        }
      }
    }

    // If an `Imports` holder somehow lost its definer module from `types`,
    // treat it as a synthetic module too.
    for (holder in importHolders) {
      if (!presentModules.exists(holder.definer)
        && !syntheticMap.exists(holder.module)) {
        syntheticMap.set(holder.module, {
          module: holder.module,
          posFile: null,
          rawPosFile: null
        });
      }
    }

    final syntheticList: Array<SyntheticModuleInfo> = [];
    for (info in syntheticMap)
      syntheticList.push(info);
    if (syntheticList.length == 0)
      return;

    final syntheticSet = new Map<String, Bool>();
    for (info in syntheticList)
      syntheticSet.set(info.module, true);

    final referencesBySynthetic = collectSyntheticReferences(types,
      syntheticSet);
    final callerScan = detectMacroCallerFiles(types, requestFiles,
      moduleToFile, projectRoots);
    final macroCallerFiles = callerScan.callers;

    final macroCallerModules = new Map<String, Bool>();
    for (mod => file in moduleToFile) {
      if (macroCallerFiles.exists(file))
        macroCallerModules.set(mod, true);
    }

    final hasInitMacroArg = hasNonGenesInitMacroArg();
    final confirmedOrphans: Array<SyntheticModuleInfo> = [];
    final pendingInitOrphans: Array<SyntheticModuleInfo> = [];
    for (info in syntheticList) {
      final referrers = referencesBySynthetic.get(info.module);
      var referencedByMacroCaller = false;
      if (referrers != null) {
        for (refMod in referrers.keys()) {
          if (macroCallerModules.exists(refMod)) {
            referencedByMacroCaller = true;
            break;
          }
        }
      }
      if (referencedByMacroCaller)
        continue;

      if (!hasInitMacroArg || requestConfirmedTypingOrphans.exists(info.module)) {
        confirmedOrphans.push(info);
      } else {
        pendingInitOrphans.push(info);
      }
    }

    if (confirmedOrphans.length == 0 && pendingInitOrphans.length == 0)
      return;

    final definersMap = new Map<String, Bool>();
    for (file in macroCallerFiles.keys())
      definersMap.set(file, true);
    if (!hasEntries(definersMap)) {
      for (orphan in confirmedOrphans) {
        if (orphan.posFile != null && requestFiles.exists(orphan.posFile))
          definersMap.set(orphan.posFile, true);
      }
      for (orphan in pendingInitOrphans) {
        if (orphan.posFile != null && requestFiles.exists(orphan.posFile))
          definersMap.set(orphan.posFile, true);
      }
    }

    if (!hasEntries(definersMap)) {
      // Fallback when a macro (such as `Compiler.addGlobalMetadata` whose
      // build macro removed its own metadata and forged a non-source pos)
      // left no source or metadata trace.
      for (file in requestFiles.keys())
        definersMap.set(file, true);
    }

    final candidateDefiners: Array<String> = [
      for (file in definersMap.keys())
        file
    ];
    candidateDefiners.sort(Reflect.compare);

    if (confirmedOrphans.length > 0) {
      discoveredDefiners = candidateDefiners;
    }
    if (pendingInitOrphans.length > 0) {
      final pendingMods = [for (info in pendingInitOrphans) info.module];
      pendingMods.sort(Reflect.compare);
      final pendingSet = new Map<String, Bool>();
      for (mod in pendingMods)
        pendingSet.set(mod, true);
      stampSyntheticModules(types, pendingSet);
      discoveredPendingInitOrphans = pendingMods;
      discoveredPendingDefiners = candidateDefiners;
      discoveredPendingWatchStats = collectPendingWatchStats(candidateDefiners,
        callerScan, moduleToFile, projectRoots);
    }

    // Record discovered definers immediately so even `--no-output` or builds
    // that fail after typing cannot leave a cached orphan-defining module
    // unguarded on the next warm request. Clearing the scope waits for
    // `commitRequest` (`onAfterGenerate`).
    final scopeKey = activeScopeKey;
    if (scopeKey != null
      && (discoveredDefiners.length > 0
        || discoveredPendingInitOrphans.length > 0)) {
      upsertScope(scopeKey, buildScopeSnapshot());
    }
  }

  static function commitRequest(): Void {
    if (!enabledForRequest)
      return;
    final scopeKey = activeScopeKey;
    if (scopeKey == null)
      return;

    final next = buildScopeSnapshot();
    if (next.definers.length == 0 && next.pendingInitOrphans.length == 0
      && next.confirmedInitSynthetics.length == 0) {
      removeScope(scopeKey);
      return;
    }

    upsertScope(scopeKey, next);
  }

  static function buildScopeSnapshot(): MacroDefinerScope {
    final initSynthetics: Array<String> = [
      for (mod in requestConfirmedInitSynthetics.keys())
        if (requestPresentSynthetics.exists(mod)) mod
    ];
    initSynthetics.sort(Reflect.compare);
    return {
      definers: discoveredDefiners,
      pendingInitOrphans: discoveredPendingInitOrphans,
      pendingDefiners: discoveredPendingDefiners,
      pendingWatchStats: discoveredPendingWatchStats,
      confirmedInitSynthetics: initSynthetics
    };
  }

  static function upsertScope(scopeKey: String,
      scope: MacroDefinerScope): Void {
    final existing = scopes.get(scopeKey);
    if (existing == null) {
      putScope(scopeKey, scope);
    } else {
      scopes.set(scopeKey, scope);
      touchScope(scopeKey);
      persistScopesToEnv();
    }
  }

  /**
   * Maps each synthetic module name to the set of non-synthetic modules in
   * `types` that reference any type from that synthetic module in signatures,
   * hierarchy, or typed field expressions.
   */
  static function collectSyntheticReferences(types: Array<ModuleType>,
      syntheticSet: Map<String, Bool>): Map<String, Map<String, Bool>> {
    final result = new Map<String, Map<String, Bool>>();
    for (mod in syntheticSet.keys())
      result.set(mod, new Map());

    for (mt in types) {
      final base = moduleBaseType(mt);
      if (base == null || syntheticSet.exists(base.module))
        continue;
      final ownerModule = base.module;
      final found = new Map<String, Bool>();
      scanModuleTypeForSynthetic(mt, syntheticSet, found);
      for (targetMod in found.keys()) {
        final bucket = result.get(targetMod);
        if (bucket != null)
          bucket.set(ownerModule, true);
      }
    }
    return result;
  }

  static function scanModuleTypeForSynthetic(mt: ModuleType,
      syntheticSet: Map<String, Bool>, found: Map<String, Bool>): Void {
    function checkType(type: Type, depth: Int): Void {
      if (depth > MAX_TYPE_DEPTH)
        return;
      switch type {
        case TMono(ref):
          final inner = ref.get();
          if (inner != null)
            checkType(inner, depth + 1);
        case TLazy(loader):
          checkType(loader(), depth + 1);
        case TDynamic(inner):
          if (inner != null)
            checkType(inner, depth + 1);
        case TInst(ref, params):
          final cls = ref.get();
          if (syntheticSet.exists(cls.module))
            found.set(cls.module, true);
          for (p in params)
            checkType(p, depth + 1);
        case TEnum(ref, params):
          final en = ref.get();
          if (syntheticSet.exists(en.module))
            found.set(en.module, true);
          for (p in params)
            checkType(p, depth + 1);
        case TType(ref, params):
          final def = ref.get();
          if (syntheticSet.exists(def.module))
            found.set(def.module, true);
          for (p in params)
            checkType(p, depth + 1);
        case TAbstract(ref, params):
          final abs = ref.get();
          if (syntheticSet.exists(abs.module))
            found.set(abs.module, true);
          for (p in params)
            checkType(p, depth + 1);
        case TFun(args, ret):
          for (arg in args)
            checkType(arg.t, depth + 1);
          checkType(ret, depth + 1);
        case TAnonymous(ref):
          for (field in ref.get().fields)
            checkType(field.type, depth + 1);
      }
    }

    function checkExpr(expr: TypedExpr): Void {
      checkType(expr.t, 0);
      switch expr.expr {
        case TTypeExpr(targetMt):
          final b = moduleBaseType(targetMt);
          if (b != null && syntheticSet.exists(b.module))
            found.set(b.module, true);
        case TNew(ref, params, _):
          final cls = ref.get();
          if (syntheticSet.exists(cls.module))
            found.set(cls.module, true);
          for (p in params)
            checkType(p, 0);
        case TField(_, FStatic(ref, _) | FInstance(ref, _, _)):
          final cls = ref.get();
          if (syntheticSet.exists(cls.module))
            found.set(cls.module, true);
        case TField(_, FEnum(ref, _)):
          final en = ref.get();
          if (syntheticSet.exists(en.module))
            found.set(en.module, true);
        case TCast(_, targetMt) if (targetMt != null):
          final b = moduleBaseType(targetMt);
          if (b != null && syntheticSet.exists(b.module))
            found.set(b.module, true);
        default:
      }
      TypedExprTools.iter(expr, checkExpr);
    }

    function checkField(field: ClassField): Void {
      checkType(field.type, 0);
      final expr = field.expr();
      if (expr != null)
        checkExpr(expr);
    }

    switch mt {
      case TClassDecl(ref):
        final cls = ref.get();
        if (cls.superClass != null) {
          final sup = cls.superClass.t.get();
          if (syntheticSet.exists(sup.module))
            found.set(sup.module, true);
          for (p in cls.superClass.params)
            checkType(p, 0);
        }
        for (iface in cls.interfaces) {
          final inf = iface.t.get();
          if (syntheticSet.exists(inf.module))
            found.set(inf.module, true);
          for (p in iface.params)
            checkType(p, 0);
        }
        for (field in cls.fields.get())
          checkField(field);
        for (field in cls.statics.get())
          checkField(field);
        if (cls.constructor != null)
          checkField(cls.constructor.get());
        if (cls.init != null)
          checkExpr(cls.init);
      case TEnumDecl(ref):
        final en = ref.get();
        for (ctor in en.constructs)
          checkType(ctor.type, 0);
      case TTypeDecl(ref):
        checkType(ref.get().type, 0);
      case TAbstract(ref):
        checkType(ref.get().type, 0);
    }
  }

  /**
   * Identifies project source files in `requestFiles` that may have invoked a
   * project or library macro during typing:
   * - files declaring types with `:build` / `:autoBuild` / `:genericBuild`
   *   metadata (or inheriting `:autoBuild` from a superclass/interface),
   * - files whose source mentions `@:build` / `@:autoBuild` / `@:genericBuild`,
   * - files whose source (or an ancestor `import.hx`) references a class or
   *   enum currently loaded in Haxe's macro interpreter (`Type.resolveClass` /
   *   `Type.resolveEnum`).
   */
  static function detectMacroCallerFiles(types: Array<ModuleType>,
      requestFiles: Map<String, Bool>, moduleToFile: Map<String, String>,
      projectRoots: Array<String>): MacroCallerScan {
    final callers = new Map<String, Bool>();
    final fileHasMacroMethod = new Map<String, Bool>();
    final fileHasRuntimeCode = new Map<String, Bool>();

    for (mt in types) {
      final base = moduleBaseType(mt);
      if (base == null)
        continue;
      final file = moduleToFile.get(base.module);
      if (file == null || !requestFiles.exists(file))
        continue;
      if (hasNonGenesBuildMeta(base.meta)) {
        callers.set(file, true);
        fileHasRuntimeCode.set(file, true);
        continue;
      }
      switch mt {
        case TClassDecl(ref):
          final cls = ref.get();
          if (inheritsNonGenesAutoBuild(cls))
            callers.set(file, true);
          var hasRuntime = cls.constructor != null || cls.init != null
            || cls.fields.get().length > 0;
          var hasMacro = false;
          for (stat in cls.statics.get()) {
            switch stat.kind {
              case FMethod(MethMacro):
                hasMacro = true;
              default:
                hasRuntime = true;
            }
          }
          if (hasMacro)
            fileHasMacroMethod.set(file, true);
          if (hasRuntime)
            fileHasRuntimeCode.set(file, true);
        default:
          fileHasRuntimeCode.set(file, true);
      }
    }

    // Pure macro-provider files (like `mr/reach/Gen.hx`) only expose macro
    // entry points to target builds. Invalidating them resets Haxe's macro
    // context and cascades invalidation across unrelated project modules.
    final pureMacroProviderFiles = new Map<String, Bool>();
    for (file in fileHasMacroMethod.keys()) {
      if (!fileHasRuntimeCode.exists(file))
        pureMacroProviderFiles.set(file, true);
    }

    final sanitizedByFile = new Map<String, String>();
    final candidateMacroPaths = new Map<String, Bool>();
    final trackedDirs = new Map<String, Bool>();

    for (file in requestFiles.keys()) {
      final text = readSanitizedSource(file);
      if (text == null)
        continue;
      sanitizedByFile.set(file, text);
      trackedDirs.set(Path.directory(file), true);
      if (text.indexOf('@:build') >= 0 || text.indexOf('@:autoBuild') >= 0
        || text.indexOf('@:genericBuild') >= 0)
        callers.set(file, true);
      collectCandidateModulePathsFromSource(file, text, projectRoots,
        candidateMacroPaths);
    }

    // Also inspect ancestor `import.hx` files under project classpaths.
    final importHxByDir = new Map<String, String>();
    final visitedDirs = new Map<String, Bool>();
    for (dir in trackedDirs.keys()) {
      var cur = stripTrailingSlash(dir);
      while (cur.length > 0 && isUnderAnyRoot(cur, projectRoots)) {
        if (visitedDirs.exists(cur))
          break;
        visitedDirs.set(cur, true);
        final importFile = PathUtil.normalize(Path.join([cur, 'import.hx']));
        if (FileSystem.exists(importFile)
          && !FileSystem.isDirectory(importFile)) {
          final text = readSanitizedSource(importFile);
          if (text != null) {
            importHxByDir.set(cur, text);
            collectCandidateModulePathsFromSource(importFile, text,
              projectRoots, candidateMacroPaths);
          }
        }
        final parent = stripTrailingSlash(Path.directory(cur));
        if (parent == cur)
          break;
        cur = parent;
      }
    }

    // Check which candidate modules exist in Haxe's macro interpreter (skipping
    // standard library and Genes' own macro classes).
    final loadedMacroSymbols: Array<String> = [];
    final loadedMacroDotPaths: Array<String> = [];
    for (dotPath in candidateMacroPaths.keys()) {
      if (StringTools.startsWith(dotPath, 'genes.')
        || StringTools.startsWith(dotPath, 'haxe.')
        || StringTools.startsWith(dotPath, 'sys.')
        || dotPath == 'Std'
        || dotPath == 'Type'
        || dotPath == 'Reflect'
        || dotPath == 'Math'
        || dotPath == 'StringTools')
        continue;
      if (Type.resolveClass(dotPath) != null
        || Type.resolveEnum(dotPath) != null) {
        loadedMacroDotPaths.push(dotPath);
        final parts = dotPath.split('.');
        final shortName = parts[parts.length - 1];
        if (shortName.length > 0 && loadedMacroSymbols.indexOf(shortName) < 0)
          loadedMacroSymbols.push(shortName);
      }
    }

    final macroProviderFiles = new Map<String, Bool>();
    for (file in pureMacroProviderFiles.keys())
      macroProviderFiles.set(file, true);
    for (dotPath in loadedMacroDotPaths) {
      final resolved = resolveModuleSourceFile(dotPath, projectRoots);
      if (resolved != null)
        macroProviderFiles.set(resolved, true);
    }

    if (loadedMacroSymbols.length == 0) {
      return {
        callers: callers,
        macroProviderFiles: macroProviderFiles,
        sanitizedByFile: sanitizedByFile,
        importHxByDir: importHxByDir
      };
    }

    // Directories whose ancestor `import.hx` imports/uses a macro module.
    final macroImportDirs = new Map<String, Bool>();
    for (dir => text in importHxByDir) {
      if (mentionsAnyMacroSymbol(text, loadedMacroDotPaths, loadedMacroSymbols))
        macroImportDirs.set(dir, true);
    }

    for (file => text in sanitizedByFile) {
      if (callers.exists(file) || pureMacroProviderFiles.exists(file))
        continue;
      if (!fileHasRuntimeCode.exists(file)
        && fileMatchesAnyModule(file, loadedMacroDotPaths))
        continue;
      if (mentionsAnyMacroSymbol(text, loadedMacroDotPaths,
        loadedMacroSymbols)) {
        callers.set(file, true);
        continue;
      }
      var cur = stripTrailingSlash(Path.directory(file));
      while (cur.length > 0 && isUnderAnyRoot(cur, projectRoots)) {
        if (macroImportDirs.exists(cur)) {
          callers.set(file, true);
          break;
        }
        final parent = stripTrailingSlash(Path.directory(cur));
        if (parent == cur)
          break;
        cur = parent;
      }
    }

    return {
      callers: callers,
      macroProviderFiles: macroProviderFiles,
      sanitizedByFile: sanitizedByFile,
      importHxByDir: importHxByDir
    };
  }

  static function collectCandidateModulePathsFromSource(file: String,
      text: String, projectRoots: Array<String>, out: Map<String, Bool>): Void {
    // 1. Explicit `import a.b.C` / `using a.b.C` (including optional sub-type
    //    `import a.b.Module.SubType`).
    final importRe = ~/\b(?:import|using)\s+([a-z_][a-zA-Z0-9_]*(?:\.[a-z_][a-zA-Z0-9_]*)*\.[A-Z][a-zA-Z0-9_]*|[A-Z][a-zA-Z0-9_]*)(?:\.([A-Z][a-zA-Z0-9_]*))?/g;
    var rest = text;
    while (importRe.match(rest)) {
      addCandidateDotPath(importRe.matched(1), importRe.matched(2), out);
      rest = importRe.matchedRight();
    }

    // 2. Wildcard package imports `import a.b.*;`.
    final wildcardRe = ~/\bimport\s+([a-z_][a-zA-Z0-9_]*(?:\.[a-z_][a-zA-Z0-9_]*)*)\.\*/g;
    rest = text;
    while (wildcardRe.match(rest)) {
      final pkg = wildcardRe.matched(1);
      if (pkg != null && pkg.length > 0)
        collectPackageDirModules(pkg, projectRoots, out);
      rest = wildcardRe.matchedRight();
    }

    // 3. Qualified references `a.b.C` (or `a.b.Module.SubType`) in code.
    final qualRe = ~/\b([a-z_][a-zA-Z0-9_]*(?:\.[a-z_][a-zA-Z0-9_]*)*\.[A-Z][a-zA-Z0-9_]*)(?:\.([A-Z][a-zA-Z0-9_]*))?\b/g;
    rest = text;
    while (qualRe.match(rest)) {
      addCandidateDotPath(qualRe.matched(1), qualRe.matched(2), out);
      rest = qualRe.matchedRight();
    }

    // 4. Same-package sibling `.hx` files (e.g. `Gen.companion(...)` in `mr.reach`).
    final pkg = extractPackageFromSource(text);
    final dir = Path.directory(file);
    collectDirModules(dir, pkg, out);
  }

  static function addCandidateDotPath(primary: Null<String>,
      subType: Null<String>, out: Map<String, Bool>): Void {
    if (primary == null || primary.length == 0)
      return;
    out.set(primary, true);
    if (subType != null && subType.length > 0) {
      out.set(primary + '.' + subType, true);
      final lastDot = primary.lastIndexOf('.');
      final pack = lastDot >= 0 ? primary.substr(0, lastDot) : '';
      out.set(pack.length > 0 ? pack + '.' + subType : subType, true);
    }
  }

  static function collectPackageDirModules(pkg: String,
      projectRoots: Array<String>, out: Map<String, Bool>): Void {
    final relDir = pkg.split('.').join('/');
    for (root in projectRoots) {
      final dir = PathUtil.normalize(Path.join([root, relDir]));
      collectDirModules(dir, pkg, out);
    }
  }

  static function collectDirModules(dir: String, pkg: String,
      out: Map<String, Bool>): Void {
    if (FileSystem.exists(dir) && FileSystem.isDirectory(dir)) {
      final entries = try FileSystem.readDirectory(dir)
      catch (_:haxe.Exception) [];
      for (entry in entries) {
        if (!StringTools.endsWith(entry, '.hx') || entry == 'import.hx')
          continue;
        final name = entry.substr(0, entry.length - 3);
        if (name.length == 0 || !isUpperAscii(name.charCodeAt(0)))
          continue;
        final dotPath = pkg.length > 0 ? '$pkg.$name' : name;
        out.set(dotPath, true);
      }
    }
  }

  static function extractPackageFromSource(text: String): String {
    final pkgRe = ~/\bpackage(?:\s+([a-z_][a-zA-Z0-9_]*(?:\.[a-z_][a-zA-Z0-9_]*)*))?\s*;/;
    if (!pkgRe.match(text))
      return '';
    final matched = pkgRe.matched(1);
    return matched == null ? '' : matched;
  }

  static function mentionsAnyMacroSymbol(text: String,
      dotPaths: Array<String>, shortNames: Array<String>): Bool {
    for (dotPath in dotPaths) {
      if (text.indexOf(dotPath) >= 0)
        return true;
    }
    for (sym in shortNames) {
      if (containsIdentifier(text, sym))
        return true;
    }
    return false;
  }

  static function containsIdentifier(text: String, ident: String): Bool {
    final len = ident.length;
    if (len == 0)
      return false;
    var index = text.indexOf(ident, 0);
    while (index >= 0) {
      final beforeOk = index == 0 || !isIdentChar(text.charCodeAt(index - 1));
      final afterPos = index + len;
      final afterOk = afterPos >= text.length
        || !isIdentChar(text.charCodeAt(afterPos));
      if (beforeOk && afterOk)
        return true;
      index = text.indexOf(ident, index + 1);
    }
    return false;
  }

  static function hasNonGenesBuildMeta(meta: MetaAccess): Bool {
    return hasNonGenesBuildTag(meta, ':build')
      || hasNonGenesBuildTag(meta, ':autoBuild')
      || hasNonGenesBuildTag(meta, ':genericBuild');
  }

  static function hasNonGenesBuildTag(meta: MetaAccess, tag: String): Bool {
    for (entry in meta.extract(tag)) {
      if (entry.params == null || entry.params.length == 0)
        return true;
      final callee = extractBuildMacroCalleePath(entry.params[0]);
      if (callee == null || !StringTools.startsWith(callee, 'genes.'))
        return true;
    }
    return false;
  }

  static function extractBuildMacroCalleePath(expr: haxe.macro.Expr): Null<String> {
    return switch expr.expr {
      case ECall(target, _): extractExprDotPath(target);
      case _: extractExprDotPath(expr);
    };
  }

  static function extractExprDotPath(expr: haxe.macro.Expr): Null<String> {
    return switch expr.expr {
      case EConst(CIdent(name)): name;
      case EField(owner, field):
        final prefix = extractExprDotPath(owner);
        prefix == null ? null : prefix + '.' + field;
      case EParenthesis(inner) | EMeta(_, inner): extractExprDotPath(inner);
      case _: null;
    };
  }

  static function inheritsNonGenesAutoBuild(cls: ClassType): Bool {
    if (cls.superClass != null) {
      final sup = cls.superClass.t.get();
      if (hasNonGenesBuildTag(sup.meta, ':autoBuild')
        || inheritsNonGenesAutoBuild(sup))
        return true;
    }
    for (iface in cls.interfaces) {
      final inf = iface.t.get();
      if (hasNonGenesBuildTag(inf.meta, ':autoBuild')
        || inheritsNonGenesAutoBuild(inf))
        return true;
    }
    return false;
  }

  static function extractStringMeta(meta: MetaAccess,
      name: String): Null<String> {
    for (entry in meta.extract(name)) {
      if (entry.params != null && entry.params.length == 1) {
        switch entry.params[0].expr {
          case EConst(CString(value, _)):
            return value;
          default:
        }
      }
    }
    return null;
  }

  static function moduleBaseType(mt: ModuleType): Null<BaseType> {
    return switch mt {
      case TClassDecl(ref): ref.get();
      case TEnumDecl(ref): ref.get();
      case TTypeDecl(ref): ref.get();
      case TAbstract(ref): ref.get();
    };
  }

  static function fileMatchesAnyModule(file: String,
      modules: Array<String>): Bool {
    for (mod in modules) {
      if (fileMatchesModule(file, mod))
        return true;
    }
    return false;
  }

  static function fileMatchesModule(file: String, module: String): Bool {
    final rel = module.split('.').join('/') + '.hx';
    final normFile = file.replace('\\', '/').toLowerCase();
    final normRel = rel.toLowerCase();
    if (normFile == normRel)
      return true;
    return StringTools.endsWith(normFile, '/' + normRel);
  }

  static function moduleHasSourceFile(module: String,
      projectRoots: Array<String>): Bool {
    final rel = module.split('.').join('/') + '.hx';
    for (root in projectRoots) {
      final candidate = PathUtil.normalize(Path.join([root, rel]));
      if (FileSystem.exists(candidate) && !FileSystem.isDirectory(candidate))
        return true;
    }
    return false;
  }

  static function readSanitizedSource(file: String): Null<String> {
    final raw = try File.getContent(file) catch (_:haxe.Exception) return null;
    final buf = new StringBuf();
    final len = raw.length;
    var i = 0;
    while (i < len) {
      final c = raw.charCodeAt(i);
      final next = i + 1 < len ? raw.charCodeAt(i + 1) : 0;
      if (c == '~'.code && next == '/'.code) {
        buf.addChar(' '.code);
        i += 2;
        while (i < len) {
          final rc = raw.charCodeAt(i);
          if (rc == '\\'.code && i + 1 < len) {
            i += 2;
            continue;
          }
          i++;
          if (rc == '/'.code)
            break;
        }
        while (i < len) {
          final fc = raw.charCodeAt(i);
          if ((fc >= 'a'.code && fc <= 'z'.code)
            || (fc >= 'A'.code && fc <= 'Z'.code))
            i++;
          else
            break;
        }
        buf.addChar(' '.code);
      } else if (c == '/'.code && next == '/'.code) {
        i += 2;
        while (i < len && raw.charCodeAt(i) != '\n'.code)
          i++;
        buf.addChar(' '.code);
      } else if (c == '/'.code && next == '*'.code) {
        i += 2;
        while (i + 1 < len
          && !(raw.charCodeAt(i) == '*'.code
            && raw.charCodeAt(i + 1) == '/'.code))
          i++;
        i = i + 2 <= len ? i + 2 : len;
        buf.addChar(' '.code);
      } else if (c == '"'.code || c == '\''.code) {
        final quote = c;
        buf.addChar(' '.code);
        i++;
        while (i < len) {
          final ch = raw.charCodeAt(i);
          if (ch == '\\'.code && i + 1 < len) {
            i += 2;
            continue;
          }
          i++;
          if (ch == quote)
            break;
        }
        buf.addChar(' '.code);
      } else {
        buf.addChar(c);
        i++;
      }
    }
    return buf.toString();
  }

  static function rawPosFile(pos: Position): Null<String> {
    final raw = Context.getPosInfos(pos).file;
    return (raw == null || raw.length == 0 || raw == '?') ? null : raw;
  }

  static function isInitMacroRawPos(raw: Null<String>): Bool {
    return raw != null && StringTools.startsWith(raw, '--macro');
  }

  static function hasNonGenesInitMacroArg(): Bool {
    final args = Compiler.getConfiguration().args;
    var i = 0;
    while (i < args.length) {
      final arg = args[i];
      if (arg == '--macro' && i + 1 < args.length) {
        final expr = StringTools.trim(args[i + 1]);
        if (!isBuiltinOrGenesInitMacro(expr))
          return true;
        i += 2;
        continue;
      }
      i++;
    }
    return false;
  }

  static function isBuiltinOrGenesInitMacro(expr: String): Bool {
    return StringTools.startsWith(expr, 'genes.')
      || StringTools.startsWith(expr, 'haxe.macro.Compiler.nullSafety(')
      || StringTools.startsWith(expr, 'nullSafety(')
      || StringTools.startsWith(expr, 'addMetadata(')
      || StringTools.startsWith(expr, 'haxe.macro.Compiler.addMetadata(')
      || StringTools.startsWith(expr, 'addGlobalMetadata(')
      || StringTools.startsWith(expr, 'haxe.macro.Compiler.addGlobalMetadata(')
      || StringTools.startsWith(expr, 'define(')
      || StringTools.startsWith(expr, 'haxe.macro.Compiler.define(')
      || StringTools.startsWith(expr, 'include(')
      || StringTools.startsWith(expr, 'haxe.macro.Compiler.include(')
      || StringTools.startsWith(expr, 'exclude(')
      || StringTools.startsWith(expr, 'haxe.macro.Compiler.exclude(')
      || StringTools.startsWith(expr, 'keep(')
      || StringTools.startsWith(expr, 'haxe.macro.Compiler.keep(')
      || StringTools.startsWith(expr, 'allowPackage(')
      || StringTools.startsWith(expr, 'haxe.macro.Compiler.allowPackage(');
  }

  static function resolveModuleSourceFile(dotPath: String,
      projectRoots: Array<String>): Null<String> {
    final rel = dotPath.split('.').join('/') + '.hx';
    for (root in projectRoots) {
      final candidate = PathUtil.normalize(Path.join([root, rel]));
      if (FileSystem.exists(candidate) && !FileSystem.isDirectory(candidate))
        return candidate;
    }
    return null;
  }

  static function collectPendingWatchStats(candidateDefiners: Array<String>,
      callerScan: MacroCallerScan, moduleToFile: Map<String, String>,
      projectRoots: Array<String>): Array<String> {
    final watched = new Map<String, Bool>();
    final queue: Array<String> = [];

    inline function enqueue(file: String): Void {
      if (!watched.exists(file) && FileSystem.exists(file)
        && !FileSystem.isDirectory(file)) {
        watched.set(file, true);
        queue.push(file);
      }
    }

    for (file in candidateDefiners)
      enqueue(file);
    for (file in callerScan.macroProviderFiles.keys())
      enqueue(file);

    // Index modules by package for selective same-package / wildcard lookup.
    final packageModules = new Map<String,
      Array<{name: String, file: String}>>();
    for (mod => file in moduleToFile) {
      final lastDot = mod.lastIndexOf('.');
      final pkg = lastDot >= 0 ? mod.substr(0, lastDot) : '';
      final shortName = lastDot >= 0 ? mod.substr(lastDot + 1) : mod;
      var bucket = packageModules.get(pkg);
      if (bucket == null) {
        bucket = [];
        packageModules.set(pkg, bucket);
      }
      bucket.push({name: shortName, file: file});
    }

    var cursor = 0;
    while (cursor < queue.length && queue.length < 64) {
      final file = queue[cursor++];
      var curDir = stripTrailingSlash(Path.directory(file));
      while (curDir.length > 0 && isUnderAnyRoot(curDir, projectRoots)) {
        final importFile = PathUtil.normalize(Path.join([curDir, 'import.hx']));
        if (FileSystem.exists(importFile)
          && !FileSystem.isDirectory(importFile))
          enqueue(importFile);
        final parent = stripTrailingSlash(Path.directory(curDir));
        if (parent == curDir)
          break;
        curDir = parent;
      }

      var text = callerScan.sanitizedByFile.get(file);
      if (text == null)
        text = readSanitizedSource(file);
      if (text == null)
        continue;

      // Explicit imports/usings and qualified references.
      final explicitPaths = new Map<String, Bool>();
      final importRe = ~/\b(?:import|using)\s+([a-z_][a-zA-Z0-9_]*(?:\.[a-z_][a-zA-Z0-9_]*)*\.[A-Z][a-zA-Z0-9_]*|[A-Z][a-zA-Z0-9_]*)(?:\.([A-Z][a-zA-Z0-9_]*))?/g;
      var rest = text;
      while (importRe.match(rest)) {
        addCandidateDotPath(importRe.matched(1), importRe.matched(2),
          explicitPaths);
        rest = importRe.matchedRight();
      }
      final qualRe = ~/\b([a-z_][a-zA-Z0-9_]*(?:\.[a-z_][a-zA-Z0-9_]*)*\.[A-Z][a-zA-Z0-9_]*)(?:\.([A-Z][a-zA-Z0-9_]*))?\b/g;
      rest = text;
      while (qualRe.match(rest)) {
        addCandidateDotPath(qualRe.matched(1), qualRe.matched(2),
          explicitPaths);
        rest = qualRe.matchedRight();
      }
      for (dotPath in explicitPaths.keys()) {
        final target = moduleToFile.get(dotPath);
        if (target != null) {
          enqueue(target);
        } else {
          final resolved = resolveModuleSourceFile(dotPath, projectRoots);
          if (resolved != null)
            enqueue(resolved);
        }
      }

      // Same-package and wildcard-imported modules only when referenced by name.
      final pkgsToCheck: Array<String> = [extractPackageFromSource(text)];
      final wildcardRe = ~/\bimport\s+([a-z_][a-zA-Z0-9_]*(?:\.[a-z_][a-zA-Z0-9_]*)*)\.\*/g;
      rest = text;
      while (wildcardRe.match(rest)) {
        final pkg = wildcardRe.matched(1);
        if (pkg != null && pkg.length > 0 && pkgsToCheck.indexOf(pkg) < 0)
          pkgsToCheck.push(pkg);
        rest = wildcardRe.matchedRight();
      }
      for (pkg in pkgsToCheck) {
        final entries = packageModules.get(pkg);
        if (entries == null)
          continue;
        for (entry in entries) {
          if (entry.file != file && containsIdentifier(text, entry.name))
            enqueue(entry.file);
        }
      }
    }

    final files = [for (file in watched.keys()) file];
    files.sort(Reflect.compare);
    final stats: Array<String> = [];
    for (file in files) {
      final stat = try FileSystem.stat(file) catch (_:haxe.Exception) null;
      if (stat != null)
        stats.push(file
          + '\x1f'
          + Std.string(stat.mtime.getTime())
          + '\x1f'
          + Std.string(stat.size));
    }
    return stats;
  }

  static function allWatchStatsUnchanged(stats: Array<String>): Bool {
    if (stats.length == 0)
      return false;
    for (entry in stats) {
      final parts = entry.split('\x1f');
      if (parts.length != 3)
        return false;
      final file = parts[0];
      if (!FileSystem.exists(file) || FileSystem.isDirectory(file))
        return false;
      final stat = try FileSystem.stat(file) catch (_:haxe.Exception) null;
      if (stat == null)
        return false;
      if (Std.string(stat.mtime.getTime()) != parts[1]
        || Std.string(stat.size) != parts[2])
        return false;
    }
    return true;
  }

  static function stampSyntheticModules(types: Array<ModuleType>,
      targets: Map<String, Bool>): Void {
    for (mt in types) {
      final base = moduleBaseType(mt);
      if (base == null || !targets.exists(base.module))
        continue;
      if (!base.meta.has(SEEN_SYNTHETIC_META))
        base.meta.add(SEEN_SYNTHETIC_META, [], base.pos);
    }
  }

  static function moduleTypesHaveSeenStamp(types: Array<Type>): Bool {
    for (type in types) {
      final base: Null<BaseType> = switch type {
        case TInst(ref, _): ref.get();
        case TEnum(ref, _): ref.get();
        case TType(ref, _): ref.get();
        case TAbstract(ref, _): ref.get();
        default: null;
      };
      if (base != null && base.meta.has(SEEN_SYNTHETIC_META))
        return true;
    }
    return false;
  }

  static function posFile(pos: Position): Null<String> {
    final raw = Context.getPosInfos(pos).file;
    if (raw == null || raw.length == 0 || raw == '?')
      return null;
    final resolved = try {
      FileSystem.exists(raw) ? raw : Context.resolvePath(raw);
    } catch (_:haxe.Exception) {
      raw;
    };
    if (!FileSystem.exists(resolved) || FileSystem.isDirectory(resolved))
      return null;
    return PathUtil.normalize(FileSystem.fullPath(resolved));
  }

  static function isTransparentFile(file: String): Bool {
    final norm = file.replace('\\', '/').toLowerCase();
    final genesRoot = findGenesRoot();
    if (genesRoot != null
      && StringTools.startsWith(norm, genesRoot.toLowerCase()))
      return true;
    final stdRoots = stdClassPathRoots();
    for (root in stdRoots) {
      if (StringTools.startsWith(norm, root.toLowerCase()))
        return true;
    }
    return false;
  }

  static function findGenesRoot(): Null<String> {
    if (genesRootChecked)
      return genesRootCached;
    genesRootChecked = true;
    final resolved = try Context.resolvePath('genes/Generator.hx')
    catch (_:haxe.Exception) null;
    if (resolved == null || !FileSystem.exists(resolved))
      return null;
    final full = PathUtil.normalize(FileSystem.fullPath(resolved));
    final marker = '/genes/Generator.hx';
    final idx = full.lastIndexOf(marker);
    if (idx < 0)
      return null;
    genesRootCached = ensureTrailingSlash(full.substr(0, idx) + '/genes');
    return genesRootCached;
  }

  static function stdClassPathRoots(): Array<String> {
    final roots: Array<String> = [];
    for (cp in Context.getClassPath()) {
      if (cp == null || cp.length == 0)
        continue;
      final norm = cp.replace('\\', '/');
      if (StringTools.endsWith(stripTrailingSlash(norm), '/std')
        || norm.indexOf('/std/') >= 0) {
        final abs = try PathUtil.normalize(FileSystem.fullPath(cp))
        catch (_:haxe.Exception) null;
        if (abs != null)
          roots.push(ensureTrailingSlash(abs));
      }
    }
    return roots;
  }

  static function projectClassPathRoots(): Array<String> {
    final roots: Array<String> = [];
    final genesRoot = findGenesRoot();
    final stdRoots = stdClassPathRoots();
    for (cp in Context.getClassPath()) {
      if (cp == null)
        continue;
      final target = cp.length == 0 ? '.' : cp;
      final abs = try PathUtil.normalize(FileSystem.fullPath(target))
      catch (_:haxe.Exception) null;
      if (abs == null || !FileSystem.exists(abs)
        || !FileSystem.isDirectory(abs))
        continue;
      final withSlash = ensureTrailingSlash(abs);
      final lower = withSlash.toLowerCase();
      if (genesRoot != null
        && StringTools.startsWith(lower, genesRoot.toLowerCase()))
        continue;
      var isStd = false;
      for (std in stdRoots) {
        if (StringTools.startsWith(lower, std.toLowerCase())) {
          isStd = true;
          break;
        }
      }
      if (!isStd && roots.indexOf(abs) < 0)
        roots.push(abs);
    }
    return roots;
  }

  static function isTransparentModule(module: String): Bool {
    if (StringTools.startsWith(module, Imports.HOLDER_PACKAGE + '.'))
      return false;
    if (StringTools.startsWith(module, 'genes.')
      || StringTools.startsWith(module, 'haxe.')
      || StringTools.startsWith(module, 'js.')
      || StringTools.startsWith(module, 'sys.'))
      return true;
    return switch module {
      case 'Any' | 'Array' | 'Class' | 'Date' | 'DateTools' | 'Dynamic' |
        'EReg' | 'Enum' | 'EnumValue' | 'IntIterator' | 'Lambda' | 'Map' |
        'Math' | 'Reflect' | 'Std' | 'StdTypes' | 'String' | 'StringBuf' |
        'StringTools' | 'Sys' | 'Type' | 'UInt' | 'UnicodeString' | 'Void' |
        'Xml':
        true;
      default:
        false;
    };
  }

  static function computeScopeKey(): String {
    final cwd = PathUtil.normalize(FileSystem.fullPath(Sys.getCwd()));
    final cps = [
      for (cp in Context.getClassPath())
        if (cp != null) {
          final target = cp.length == 0 ? '.' : cp;
          try
            PathUtil.normalize(FileSystem.fullPath(target))
          catch (_:haxe.Exception)
            target;
        }
    ];
    return haxe.crypto.Sha256.encode(cwd
      + '\n'
      + cps.join('\n')
      + '\n--\n'
      + computeScopeArgsKey());
  }

  static function computeScopeArgsKey(): String {
    final args = Compiler.getConfiguration().args;
    final kept: Array<String> = [];
    var i = 0;
    while (i < args.length) {
      final arg = args[i];
      if (arg == '-js'
        || arg == '--js'
        || arg == '--connect'
        || arg == '--cwd') {
        i += 2;
        continue;
      }
      if (arg == '--no-output'
        || arg == '--times'
        || arg == '-v'
        || arg == '--verbose') {
        i++;
        continue;
      }
      if ((arg == '-D' || arg == '--define') && i + 1 < args.length) {
        final def = args[i + 1];
        if (isNonTypingDefine(def)) {
          i += 2;
          continue;
        }
      }
      kept.push(arg);
      i++;
    }
    return kept.join('\x1f');
  }

  static function isNonTypingDefine(def: String): Bool {
    return def == 'genes.output'
      || StringTools.startsWith(def, 'genes.output=')
      || StringTools.startsWith(def, 'genes.output_descriptor=')
      || def == 'genes.dev_incremental'
      || StringTools.startsWith(def, 'genes.dev_incremental=')
      || def == 'genes.measure'
      || StringTools.startsWith(def, 'genes.measure=')
      || StringTools.startsWith(def, 'genes.measure_out=')
      || StringTools.startsWith(def, 'genes.incremental_manifest=')
      || StringTools.startsWith(def, 'genes.incremental_profile=');
  }

  static function putScope(key: String, scope: MacroDefinerScope): Void {
    scopes.set(key, scope);
    touchScope(key);
    while (scopeOrder.length > MAX_SCOPES) {
      final oldest = scopeOrder.shift();
      if (oldest != null)
        scopes.remove(oldest);
    }
    persistScopesToEnv();
  }

  static function touchScope(key: String): Void {
    scopeOrder.remove(key);
    scopeOrder.push(key);
  }

  static function removeScope(key: String): Void {
    if (!scopes.exists(key))
      return;
    scopes.remove(key);
    scopeOrder.remove(key);
    persistScopesToEnv();
  }

  /**
   * Restores recorded scopes from process memory when Haxe's compilation server
   * recreated its macro interpreter after a `-D` define switch while retaining
   * per-signature cached runtime modules.
   */
  static function hydrateScopesFromEnv(): Void {
    if (envHydrated)
      return;
    envHydrated = true;
    final raw = try Sys.getEnv(ENV_SCOPES_KEY) catch (_:haxe.Exception) null;
    if (raw == null || raw.length == 0)
      return;
    final parsed: Dynamic = try haxe.Json.parse(raw) catch (_:haxe.Exception)
      return;
    if (!Std.isOfType(parsed, Array))
      return;
    final entries: Array<Dynamic> = parsed;
    for (entry in entries) {
      if (entry == null)
        continue;
      final key = asString(Reflect.field(entry, 'k'));
      if (key == null || key.length == 0)
        continue;
      final scope: MacroDefinerScope = {
        definers: asStringArray(Reflect.field(entry, 'd')),
        pendingInitOrphans: asStringArray(Reflect.field(entry, 'p')),
        pendingDefiners: asStringArray(Reflect.field(entry, 'pd')),
        pendingWatchStats: asStringArray(Reflect.field(entry, 'pw')),
        confirmedInitSynthetics: asStringArray(Reflect.field(entry, 'i'))
      };
      scopes.set(key, scope);
      touchScope(key);
    }
    while (scopeOrder.length > MAX_SCOPES) {
      final oldest = scopeOrder.shift();
      if (oldest != null)
        scopes.remove(oldest);
    }
  }

  static function persistScopesToEnv(): Void {
    if (scopeOrder.length == 0) {
      try
        Sys.putEnv(ENV_SCOPES_KEY, '[]')
      catch (_:haxe.Exception) {}
      return;
    }
    while (scopeOrder.length > 0) {
      final payload: Array<{
        k: String,
        d: Array<String>,
        p: Array<String>,
        pd: Array<String>,
        pw: Array<String>,
        i: Array<String>
      }> = [];
      for (key in scopeOrder) {
        final scope = scopes.get(key);
        if (scope == null)
          continue;
        payload.push({
          k: key,
          d: scope.definers,
          p: scope.pendingInitOrphans,
          pd: scope.pendingDefiners,
          pw: scope.pendingWatchStats,
          i: scope.confirmedInitSynthetics
        });
      }
      final encoded = try haxe.Json.stringify(payload) catch (_:haxe.Exception)
        return;
      if (encoded.length <= MAX_ENV_BYTES || scopeOrder.length == 1) {
        if (encoded.length <= MAX_ENV_BYTES) {
          try
            Sys.putEnv(ENV_SCOPES_KEY, encoded)
          catch (_:haxe.Exception) {}
        }
        return;
      }
      final oldest = scopeOrder.shift();
      if (oldest != null)
        scopes.remove(oldest);
    }
  }

  static function asString(value: Dynamic): Null<String> {
    return Std.isOfType(value, String) ? cast(value, String) : null;
  }

  static function asStringArray(value: Dynamic): Array<String> {
    if (!Std.isOfType(value, Array))
      return [];
    final raw: Array<Dynamic> = value;
    final out: Array<String> = [];
    for (item in raw) {
      if (Std.isOfType(item, String))
        out.push(cast(item, String));
    }
    return out;
  }

  static function isUnderAnyRoot(dir: String, roots: Array<String>): Bool {
    final normDir = stripTrailingSlash(dir).toLowerCase();
    for (root in roots) {
      final normRoot = stripTrailingSlash(root).toLowerCase();
      if (normDir == normRoot
        || StringTools.startsWith(normDir, normRoot + '/'))
        return true;
    }
    return false;
  }

  static function ensureTrailingSlash(path: String): String {
    final norm = PathUtil.normalize(path);
    return StringTools.endsWith(norm, '/') ? norm : norm + '/';
  }

  static function stripTrailingSlash(path: String): String {
    var norm = PathUtil.normalize(path);
    while (norm.length > 1 && StringTools.endsWith(norm, '/'))
      norm = norm.substr(0, norm.length - 1);
    return norm;
  }

  static function hasEntries<T>(map: Map<String, T>): Bool {
    for (_ in map.keys())
      return true;
    return false;
  }

  static inline function isUpperAscii(code: Null<Int>): Bool {
    return code != null && code >= 'A'.code && code <= 'Z'.code;
  }

  static inline function isIdentChar(code: Null<Int>): Bool {
    if (code == null)
      return false;
    return (code >= 'a'.code && code <= 'z'.code)
      || (code >= 'A'.code && code <= 'Z'.code)
      || (code >= '0'.code && code <= '9'.code)
      || code == '_'.code;
  }
}
#end
