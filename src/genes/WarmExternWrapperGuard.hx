package genes;

#if macro
import haxe.macro.CompilationServer;
import haxe.macro.Compiler;
import haxe.macro.Context;
import haxe.macro.Expr.Position;
import haxe.macro.Type;
import haxe.macro.TypedExprTools;
import sys.FileSystem;
import genes.util.PathUtil;
import genes.util.TypeUtil;

private typedef WrapperEntry = {
  final file: Null<String>;
  final statics: Array<String>;
}

private typedef ExternWrapperScope = {
  final wrappers: Map<String, WrapperEntry>;
  final externModules: Map<String, Bool>;
  final pendingInvalidations: Array<String>;
}

private typedef WaveWrapper = {
  final key: String;
  final file: Null<String>;
  final statics: Array<String>;
}

/**
 * Keeps warm Haxe compilation-server output equal to a cold build when
 * Haxe 4.3.7's `wrap_extern` mutates a cached `*_Impl_` extern-wrapper class
 * in place or leaves dead cached wrapper statics under `-dce std`/`-dce no`
 * (genes-f8vc.21).
 *
 * Why:
 * 1. When a warm build first takes an extern class's inline method as a value
 *    on an already-cached extern module, or later adds a second wrapped method
 *    without editing the extern file, Haxe mutates `*_Impl_` in place without
 *    updating `cl_restore` (`filters.ml:924`). The next warm request either
 *    erases the added static via stale `cl_restore()` or leaks `@:keep` and
 *    nulls `cf_expr` under `-dce full` (`dce.ml:810`, `tasks.ml:40`).
 * 2. When a caller under `-dce std` or `-dce no` (`keep_whole_class == true`)
 *    later removes a wrapped value-use without editing the extern file, Haxe
 *    retains the dead `*_Impl_` static (or empty wrapper class) in its cache
 *    while a cold build omits it.
 *
 * How:
 * - On normal projects with no extern-wrapper classes, `onAfterTyping` only
 *   records plain extern module names in memory (with zero `fields.get()`,
 *   `statics.get()`, disk, or env work on steady-state warm builds) and
 *   `onGenerateUnwrapped` returns immediately.
 * - Whenever a wave-1 `*_Impl_` extern-wrapper class appears in
 *   `onAfterTyping`, this guard checks whether an existing wrapper grew OR an
 *   unseen wrapper (including a 1-static wrapper) was synthesized onto an
 *   extern module already cached in an earlier request, and queues a one-shot
 *   `CompilationServer.invalidateFiles` refresh for the next full request.
 * - On warm full requests under `-dce std` or `-dce no` when a wrapper is
 *   present, `onGenerateUnwrapped` scans post-DCE live expressions (plus a
 *   transitive worklist over live wrapper statics) to prune unreferenced
 *   cached wrapper statics/classes for this request and queue a one-shot
 *   invalidation for the next warm build.
 * - No Haxe `Type`, `ClassType`, `Ref`, or `TypedExpr` survives across
 *   requests.
 */
class WarmExternWrapperGuard {
  static inline final MAX_SCOPES = 16;
  static inline final ENV_SCOPES_KEY = 'GENES_INTERNAL_WARM_EXTERN_WRAPPER_SCOPES';
  static inline final MAX_ENV_BYTES = 16384;

  @:persistent static var scopes: Map<String, ExternWrapperScope> = new Map();
  @:persistent static var scopeOrder: Array<String> = [];
  @:persistent static var envHydrated = false;

  static var activeScopeKey: Null<String> = null;
  static var enabledForRequest = false;
  static var isWarmForRequest = false;
  static var isModuleForRequest = false;
  static var afterTypingWave = 0;
  static var invalidatedThisRequest: Map<String, Bool> = new Map();
  static var posFileCache: Map<String, Null<String>> = new Map();
  static var waveWrappers: Map<String, WaveWrapper> = new Map();
  static var liveWrapperStatics: Null<Map<String, Map<String, Bool>>> = null;
  static var prunedWrapperClasses: Null<Map<String, Bool>> = null;

  /**
   * Resets request-local state at the start of `Generator.use()` and, on a
   * full request whose previous build observed an in-place extern-wrapper
   * growth or dead cached wrapper pruning, invalidates the affected extern
   * file(s) once before typing starts.
   */
  public static function beginInit(isWarmRequest: Bool,
      isModuleRequest: Bool): Void {
    activeScopeKey = null;
    enabledForRequest = false;
    isWarmForRequest = isWarmRequest;
    isModuleForRequest = isModuleRequest;
    afterTypingWave = 0;
    invalidatedThisRequest = new Map();
    posFileCache = new Map();
    waveWrappers = new Map();
    liveWrapperStatics = null;
    prunedWrapperClasses = null;

    if (Context.defined('display'))
      return;

    enabledForRequest = true;
    hydrateScopesFromEnv();
    final scopeKey = computeScopeKey();
    activeScopeKey = scopeKey;

    if (isModuleRequest)
      return;

    final scope = scopes.get(scopeKey);
    if (scope == null)
      return;
    touchScope(scopeKey);

    if (scope.pendingInvalidations.length == 0)
      return;

    final pending = scope.pendingInvalidations.copy();
    scope.pendingInvalidations.resize(0);
    final clearedFiles = new Map<String, Bool>();
    final toInvalidate: Array<String> = [];
    for (file in pending) {
      clearedFiles.set(file, true);
      invalidatedThisRequest.set(file, true);
      if (FileSystem.exists(file) && !FileSystem.isDirectory(file))
        toInvalidate.push(file);
    }

    final removeKeys: Array<String> = [];
    final clearedModules = new Map<String, Bool>();
    for (key => entry in scope.wrappers) {
      if (entry.file != null && clearedFiles.exists(entry.file)) {
        removeKeys.push(key);
        final sep = key.indexOf('::');
        if (sep > 0)
          clearedModules.set(key.substr(0, sep), true);
      }
    }
    for (key in removeKeys)
      scope.wrappers.remove(key);
    for (modName in clearedModules.keys())
      scope.externModules.remove(modName);

    if (!hasEntries(scope.wrappers) && !hasEntries(scope.externModules)
      && scope.pendingInvalidations.length == 0)
      removeScope(scopeKey);
    else
      persistScopesToEnv();

    if (toInvalidate.length > 0)
      CompilationServer.invalidateFiles(toInvalidate);
  }

  /** True when this guard is active for the current compilation request. */
  public static function isEnabled(): Bool {
    return enabledForRequest;
  }

  /**
   * True when every static of the cached extern-wrapper class `cls` was
   * pruned as unreferenced in this warm `-dce std`/`-dce no` request.
   */
  public static inline function isClassPruned(cls: ClassType): Bool {
    return prunedWrapperClasses != null
      && prunedWrapperClasses.exists(wrapperKeyOf(cls));
  }

  /**
   * Filters `statics` of an extern-wrapper class `cls` to those actually
   * referenced in this request when warm `-dce std`/`-dce no` pruning is
   * active; otherwise returns `statics` untouched in O(1).
   */
  public static function filterLiveStatics(cls: ClassType,
      statics: Array<ClassField>): Array<ClassField> {
    final map = liveWrapperStatics;
    if (map == null)
      return statics;
    final live = map.get(wrapperKeyOf(cls));
    if (live == null)
      return statics;
    return [for (field in statics) if (live.exists(field.name)) field];
  }

  /**
   * Observes wave-1 extern-wrapper classes and extern-declaring modules on an
   * already-unwrapped declaration list and queues a one-shot file invalidation
   * whenever a cached extern module gains a wrapper or an existing wrapper
   * gains a new static method.
   */
  public static function onAfterTypingUnwrapped(unwrapped: Array<genes.incremental.ModuleFingerprint.UnwrappedDeclaration>): Void {
    if (!enabledForRequest)
      return;
    afterTypingWave++;
    if (afterTypingWave > 1)
      return;
    final scopeKey = activeScopeKey;
    if (scopeKey == null)
      return;

    var scope = scopes.get(scopeKey);
    var dirty = false;
    final seenExternModules: Array<String> = [];
    final foundWrappers: Array<{cls: ClassType, statics: Array<ClassField>}> = [];

    for (decl in unwrapped) {
      switch decl {
        case UDClass(cls):
          if (cls.isExtern) {
            seenExternModules.push(cls.module);
            continue;
          }
          if (!Module.mayBeExternWrapperClass(cls))
            continue;
          final statics = cls.statics.get();
          if (statics.length == 0
            || !Module.isExternWrapperClass(cls, statics, null))
            continue;
          foundWrappers.push({cls: cls, statics: statics});
        default:
      }
    }

    for (item in foundWrappers) {
      final cls = item.cls;
      final statics = item.statics;
      final names = [for (field in statics) field.name];
      names.sort((a, b) -> a < b ? -1 : (a > b ? 1 : 0));
      final file = resolveWrapperFile(cls, statics);
      final key = wrapperKeyOf(cls);

      if (scope == null)
        scope = emptyScope();
      final prev = scope.wrappers.get(key);
      final justInvalidated = file != null
        && invalidatedThisRequest.exists(file);
      final wasCachedExtern = scope.externModules.exists(cls.module);
      final grew = if (prev != null) {
        hasAddedName(prev.statics, names);
      } else {
        !justInvalidated && (wasCachedExtern
          || (isWarmForRequest && names.length >= 2));
      };

      waveWrappers.set(key, {
        key: key,
        file: file,
        statics: names
      });

      if (prev == null || prev.file != file
        || !stringArraysEqual(prev.statics, names)) {
        scope.wrappers.set(key, {
          file: file,
          statics: names
        });
        dirty = true;
      }

      if (grew
        && file != null
        && !justInvalidated
        && scope.pendingInvalidations.indexOf(file) < 0) {
        scope.pendingInvalidations.push(file);
        dirty = true;
      }
    }

    if (seenExternModules.length > 0) {
      if (scope == null)
        scope = emptyScope();
      for (modName in seenExternModules) {
        if (!scope.externModules.exists(modName)) {
          scope.externModules.set(modName, true);
          dirty = true;
        }
      }
    }

    if (dirty && scope != null)
      putScope(scopeKey, scope);
  }

  /**
   * Pre-DCE pass (`Context.onGenerate(..., false)`) running before
   * `ModuleRequest.afterSave` on warm full requests under `-dce std`/`-dce no`
   * so `isClassPruned` and `filterLiveStatics` are already populated when
   * `ModuleRequest` computes `externOnlyModules`, `shapeOf`, and records
   * (genes-f8vc.21).
   */
  public static function onBeforeDceTypes(types: Array<Type>): Void {
    if (!enabledForRequest
      || !isWarmForRequest
      || isModuleForRequest
      || Context.definedValue('dce') == 'full'
      || !hasEntries(waveWrappers))
      return;
    scanLiveWrapperStatics(genes.incremental.ModuleFingerprint.unwrapTypes(types),
      false);
  }

  /**
   * On warm full requests under `-dce std` or `-dce no` where at least one
   * extern-wrapper class is present, finds which wrapper statics are actually
   * referenced by post-DCE typed bodies so dead cached wrapper statics/classes
   * are omitted in this request and invalidated once for the next warm build.
   */
  public static function onGenerateUnwrapped(unwrapped: Array<genes.incremental.ModuleFingerprint.UnwrappedDeclaration>): Void {
    liveWrapperStatics = null;
    prunedWrapperClasses = null;
    if (!enabledForRequest
      || !isWarmForRequest
      || isModuleForRequest
      || Context.definedValue('dce') == 'full'
      || !hasEntries(waveWrappers))
      return;
    scanLiveWrapperStatics(unwrapped, true);
  }

  static inline function isInlineExternField(field: ClassField): Bool {
    return switch field.kind {
      case FMethod(MethInline) | FVar(AccInline, _): true;
      default: false;
    };
  }

  static function shouldVisitExternInlineBodies(cls: ClassType,
      isDceNo: Bool): Bool {
    if (isDceNo)
      return true;
    if (cls.meta.has(':dce'))
      return false;
    return !genes.incremental.DceStdUses.isStdFile(Context.getPosInfos(cls.pos)
      .file);
  }

  static function scanLiveWrapperStatics(unwrapped: Array<genes.incremental.ModuleFingerprint.UnwrappedDeclaration>,
      queueInvalidations: Bool): Void {
    liveWrapperStatics = null;
    prunedWrapperClasses = null;
    final isDceNo = Context.definedValue('dce') == 'no';

    final wrapperClasses = new Map<String, ClassType>();
    final wrapperFields = new Map<String, Map<String, ClassField>>();
    final liveByKey = new Map<String, Map<String, Bool>>();

    for (decl in unwrapped) {
      switch decl {
        case UDClass(cls):
          if (!Module.mayBeExternWrapperClass(cls))
            continue;
          final key = wrapperKeyOf(cls);
          if (!waveWrappers.exists(key))
            continue;
          final statics = cls.statics.get();
          final fieldMap = new Map<String, ClassField>();
          for (field in statics)
            fieldMap.set(field.name, field);
          wrapperClasses.set(key, cls);
          wrapperFields.set(key, fieldMap);
          liveByKey.set(key, new Map());
        default:
      }
    }

    if (!hasEntries(wrapperClasses))
      return;

    final classRefCache = new Map<String, Null<String>>();
    function resolveWrapperKey(classRef: Ref<ClassType>): Null<String> {
      final refId = classRef.toString();
      if (classRefCache.exists(refId))
        return classRefCache.get(refId);
      final cls = classRef.get();
      final key = wrapperKeyOf(cls);
      final found = wrapperClasses.exists(key) ? key : null;
      classRefCache.set(refId, found);
      return found;
    }

    final queue: Array<{key: String, field: String}> = [];
    function markLive(key: String, fieldName: String): Void {
      final live = liveByKey.get(key);
      if (live == null || live.exists(fieldName))
        return;
      live.set(fieldName, true);
      queue.push({key: key, field: fieldName});
    }
    function markAllLive(key: String): Void {
      final fields = wrapperFields.get(key);
      if (fields == null)
        return;
      for (name in fields.keys())
        markLive(key, name);
    }

    function visitExpr(expr: TypedExpr): Void {
      switch expr.expr {
        case TField(target, FStatic(classRef, fieldRef)):
          final key = resolveWrapperKey(classRef);
          if (key != null) {
            markLive(key, fieldRef.get().name);
            switch target.expr {
              case TTypeExpr(TClassDecl(_)):
                return;
              default:
            }
          }
          visitExpr(target);
          return;
        case TField(target, FClosure(classAccess, fieldRef))
          if (classAccess != null):
          final key = resolveWrapperKey(classAccess.c);
          if (key != null)
            markLive(key, fieldRef.get().name);
          visitExpr(target);
          return;
        case TTypeExpr(TClassDecl(classRef)):
          final key = resolveWrapperKey(classRef);
          if (key != null)
            markAllLive(key);
          return;
        default:
      }
      TypedExprTools.iter(expr, visitExpr);
    }

    function visitField(field: ClassField): Void {
      final body = field.expr();
      if (body != null)
        visitExpr(body);
      for (sig in field.overloads.get()) {
        final other = sig.expr();
        if (other != null)
          visitExpr(other);
      }
    }

    for (decl in unwrapped) {
      switch decl {
        case UDClass(cls):
          if (cls.isExtern) {
            if (!shouldVisitExternInlineBodies(cls, isDceNo))
              continue;
            for (field in cls.statics.get())
              if (isInlineExternField(field))
                visitField(field);
            for (field in cls.fields.get())
              if (isInlineExternField(field))
                visitField(field);
            final ctor = cls.constructor;
            if (ctor != null) {
              final ctorField = ctor.get();
              if (isInlineExternField(ctorField))
                visitField(ctorField);
            }
            final init = cls.init;
            if (init != null)
              visitExpr(init);
            continue;
          }
          if (Module.mayBeExternWrapperClass(cls)
            && wrapperClasses.exists(wrapperKeyOf(cls)))
            continue;
          for (field in cls.statics.get())
            visitField(field);
          for (field in cls.fields.get())
            visitField(field);
          final ctor = cls.constructor;
          if (ctor != null)
            visitField(ctor.get());
          final init = cls.init;
          if (init != null)
            visitExpr(init);
        default:
      }
    }

    // Transitively mark any wrapper static referenced from a live wrapper body.
    var cursor = 0;
    while (cursor < queue.length) {
      final item = queue[cursor++];
      final fields = wrapperFields.get(item.key);
      final field = fields == null ? null : fields.get(item.field);
      if (field != null)
        visitField(field);
    }

    final scopeKey = activeScopeKey;
    var scope = scopeKey == null ? null : scopes.get(scopeKey);
    var dirty = false;

    for (key => fields in wrapperFields) {
      final live = liveByKey.get(key);
      if (live == null)
        continue;
      var total = 0;
      var liveCount = 0;
      for (name in fields.keys()) {
        total++;
        if (live.exists(name))
          liveCount++;
      }
      if (liveCount == total)
        continue;

      if (liveWrapperStatics == null)
        liveWrapperStatics = new Map();
      liveWrapperStatics.set(key, live);

      if (liveCount == 0) {
        if (prunedWrapperClasses == null)
          prunedWrapperClasses = new Map();
        prunedWrapperClasses.set(key, true);
      }

      if (!queueInvalidations)
        continue;
      final wave = waveWrappers.get(key);
      final file = wave == null ? null : wave.file;
      if (scopeKey != null && file != null) {
        if (scope == null)
          scope = emptyScope();
        if (scope.pendingInvalidations.indexOf(file) < 0) {
          scope.pendingInvalidations.push(file);
          dirty = true;
        }
      }
    }

    if (queueInvalidations && dirty && scopeKey != null && scope != null)
      putScope(scopeKey, scope);
  }

  static inline function wrapperKeyOf(cls: ClassType): String {
    return cls.module + '::' + TypeUtil.baseTypeFullName(cls);
  }

  static function emptyScope(): ExternWrapperScope {
    return {
      wrappers: new Map(),
      externModules: new Map(),
      pendingInvalidations: []
    };
  }

  static function resolveWrapperFile(cls: ClassType,
      statics: Array<ClassField>): Null<String> {
    final fromClass = resolvePosFile(cls.pos);
    if (fromClass != null)
      return fromClass;
    for (field in statics) {
      final fromField = resolvePosFile(field.pos);
      if (fromField != null)
        return fromField;
    }
    return resolveRawFile(cls.module.split('.').join('/') + '.hx');
  }

  static function resolvePosFile(pos: Position): Null<String> {
    return resolveRawFile(Context.getPosInfos(pos).file);
  }

  static function resolveRawFile(raw: Null<String>): Null<String> {
    if (raw == null || raw.length == 0 || raw == '?')
      return null;
    if (posFileCache.exists(raw))
      return posFileCache.get(raw);
    final resolved = try {
      FileSystem.exists(raw) ? raw : Context.resolvePath(raw);
    } catch (_:haxe.Exception) {
      raw;
    };
    final result = if (!FileSystem.exists(resolved)
      || FileSystem.isDirectory(resolved)) null else
      PathUtil.normalize(FileSystem.fullPath(resolved));
    posFileCache.set(raw, result);
    return result;
  }

  static function hasAddedName(previous: Array<String>,
      current: Array<String>): Bool {
    for (name in current) {
      if (previous.indexOf(name) < 0)
        return true;
    }
    return false;
  }

  static function stringArraysEqual(left: Array<String>,
      right: Array<String>): Bool {
    if (left.length != right.length)
      return false;
    for (i in 0...left.length) {
      if (left[i] != right[i])
        return false;
    }
    return true;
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
    return haxe.crypto.Sha1.encode(cwd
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

  static function putScope(key: String, scope: ExternWrapperScope): Void {
    scopes.set(key, scope);
    touchScope(key);
    while (scopeOrder.length > MAX_SCOPES) {
      final oldest = scopeOrder.shift();
      if (oldest != null && oldest != key)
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
      final wrappers = new Map<String, WrapperEntry>();
      final rawWrappers: Dynamic = Reflect.field(entry, 'w');
      if (Std.isOfType(rawWrappers, Array)) {
        final list: Array<Dynamic> = rawWrappers;
        for (item in list) {
          if (item == null)
            continue;
          final wk = asString(Reflect.field(item, 'k'));
          if (wk == null || wk.length == 0)
            continue;
          wrappers.set(wk, {
            file: asString(Reflect.field(item, 'f')),
            statics: asStringArray(Reflect.field(item, 's'))
          });
        }
      }
      final externModules = new Map<String, Bool>();
      for (modName in asStringArray(Reflect.field(entry, 'e')))
        externModules.set(modName, true);
      final scope: ExternWrapperScope = {
        wrappers: wrappers,
        externModules: externModules,
        pendingInvalidations: asStringArray(Reflect.field(entry, 'p'))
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

  static function encodeScopesPayload(includeExternModules: Bool): Null<String> {
    final payload: Array<{
      k: String,
      p: Array<String>,
      w: Array<{
        k: String,
        f: Null<String>,
        s: Array<String>
      }>,
      ?e: Array<String>
    }> = [];
    for (key in scopeOrder) {
      final scope = scopes.get(key);
      if (scope == null)
        continue;
      final wList = [];
      for (wk => entry in scope.wrappers) {
        wList.push({
          k: wk,
          f: entry.file,
          s: entry.statics
        });
      }
      if (includeExternModules) {
        final eList = [for (modName in scope.externModules.keys()) modName];
        payload.push({
          k: key,
          p: scope.pendingInvalidations,
          w: wList,
          e: eList
        });
      } else {
        payload.push({
          k: key,
          p: scope.pendingInvalidations,
          w: wList
        });
      }
    }
    return try haxe.Json.stringify(payload) catch (_:haxe.Exception) null;
  }

  static function persistScopesToEnv(): Void {
    if (scopeOrder.length == 0) {
      try
        Sys.putEnv(ENV_SCOPES_KEY, '[]')
      catch (_:haxe.Exception) {}
      return;
    }
    while (scopeOrder.length > 0) {
      final full = encodeScopesPayload(true);
      if (full != null && full.length <= MAX_ENV_BYTES) {
        try
          Sys.putEnv(ENV_SCOPES_KEY, full)
        catch (_:haxe.Exception) {}
        return;
      }
      if (scopeOrder.length == 1) {
        final compact = encodeScopesPayload(false);
        if (compact != null && compact.length <= MAX_ENV_BYTES) {
          try
            Sys.putEnv(ENV_SCOPES_KEY, compact)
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

  static function hasEntries<T>(map: Map<String, T>): Bool {
    for (_ in map.keys())
      return true;
    return false;
  }
}
#end
