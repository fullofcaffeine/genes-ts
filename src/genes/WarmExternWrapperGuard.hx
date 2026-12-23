package genes;

#if macro
import haxe.macro.CompilationServer;
import haxe.macro.Compiler;
import haxe.macro.Context;
import haxe.macro.Expr.Position;
import haxe.macro.Type;
import sys.FileSystem;
import genes.util.PathUtil;
import genes.util.TypeUtil;

private typedef WrapperEntry = {
  final file: Null<String>;
  final statics: Array<String>;
}

private typedef ExternWrapperScope = {
  final wrappers: Map<String, WrapperEntry>;
  final pendingInvalidations: Array<String>;
}

/**
 * Keeps warm Haxe compilation-server output equal to a cold build when
 * Haxe 4.3.7's `wrap_extern` mutates a cached `*_Impl_` extern-wrapper class
 * in place to add a new static method without refreshing its saved
 * `cl_restore` closure (genes-f8vc.21).
 *
 * Why: when a warm build first takes an extern class's inline method as a
 * value (`final f = inc.FableTwo.one;`), Haxe creates `FableTwo_Impl_` inside
 * `inc.FableTwo` and captures `cl_restore = [one]` when caching the module.
 * If a later warm request edits a caller to also take `inc.FableTwo.two` as a
 * value without editing `FableTwo.hx`, `wrap_extern` prepends `two` onto the
 * cached `FableTwo_Impl_` in place without updating `cl_restore`. The request
 * that added `two` sees both statics (ordered deterministically by
 * `Module.orderedClassStatics`), but the **next** warm request restores
 * `FableTwo_Impl_` via `cl_restore()`, erasing `static two` while cached
 * callers still reference `FableTwo_Impl_.two`.
 *
 * How:
 * - On normal projects with no extern-wrapper classes, `onAfterTyping` rejects
 *   every non-wrapper class via `Module.mayBeExternWrapperClass` with zero
 *   `fields.get()`, `statics.get()`, disk, or env operations.
 * - Whenever a wave-1 `*_Impl_` extern-wrapper class appears in `onAfterTyping`,
 *   this guard records its sorted static names and source file in
 *   `@:persistent` plain-string state scoped by normalized `(cwd, classpaths,
 *   typing-relevant args)` (mirrored in a bounded 16 KiB process-memory env
 *   slot so state survives macro-interpreter resets across `-D` switches).
 * - When an existing wrapper gains a new static (or an unseen wrapper with at
 *   least two statics first appears on an already-warm build that did not just
 *   invalidate its file, covering the case where a prior warm build cached one
 *   static before failing prior to `onAfterTyping`), the extern module's source
 *   file is queued in `pendingInvalidations` immediately (so even `--no-output`
 *   or post-typing failures keep the refresh pending).
 * - On the next warm full build (never on display or module-preview requests,
 *   though module previews still observe growth), `beginInit` calls
 *   `CompilationServer.invalidateFiles` once for queued files and clears their
 *   entries, so Haxe retypes the extern module and its dependents fresh and
 *   captures a complete `cl_restore`. Subsequent no-edit builds perform zero
 *   invalidations and settle incrementally (`typedAgain == 0`).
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
  static var afterTypingWave = 0;
  static var invalidatedThisRequest: Map<String, Bool> = new Map();
  static var posFileCache: Map<String, Null<String>> = new Map();

  /**
   * Resets request-local state at the start of `Generator.use()` and, on a
   * full request whose previous build observed an in-place extern-wrapper
   * growth, invalidates the affected extern file(s) once before typing starts.
   */
  public static function beginInit(isWarmRequest: Bool,
      isModuleRequest: Bool): Void {
    activeScopeKey = null;
    enabledForRequest = false;
    isWarmForRequest = isWarmRequest;
    afterTypingWave = 0;
    invalidatedThisRequest = new Map();
    posFileCache = new Map();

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
    for (key => entry in scope.wrappers) {
      if (entry.file != null && clearedFiles.exists(entry.file))
        removeKeys.push(key);
    }
    for (key in removeKeys)
      scope.wrappers.remove(key);

    if (!hasEntries(scope.wrappers) && scope.pendingInvalidations.length == 0)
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
   * Observes wave-1 extern-wrapper classes on an already-unwrapped declaration
   * list and queues a one-shot file invalidation whenever a cached wrapper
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

    for (decl in unwrapped) {
      switch decl {
        case UDClass(cls):
          if (!Module.mayBeExternWrapperClass(cls))
            continue;
          final statics = cls.statics.get();
          if (statics.length == 0
            || !Module.isExternWrapperClass(cls, statics, null))
            continue;
          final names = [for (field in statics) field.name];
          names.sort((a, b) -> a < b ? -1 : (a > b ? 1 : 0));
          final file = resolveWrapperFile(cls, statics);
          final wrapperKey = cls.module + '::' + TypeUtil.baseTypeFullName(cls);

          if (scope == null) {
            scope = {
              wrappers: new Map(),
              pendingInvalidations: []
            };
          }
          final prev = scope.wrappers.get(wrapperKey);
          final justInvalidated = file != null
            && invalidatedThisRequest.exists(file);
          final grew = if (prev != null) {
            hasAddedName(prev.statics, names);
          } else {
            isWarmForRequest && names.length >= 2 && !justInvalidated;
          };

          if (prev == null || prev.file != file
            || !stringArraysEqual(prev.statics, names)) {
            scope.wrappers.set(wrapperKey, {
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
        default:
      }
    }

    if (dirty && scope != null)
      putScope(scopeKey, scope);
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
      final scope: ExternWrapperScope = {
        wrappers: wrappers,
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
        p: Array<String>,
        w: Array<{
          k: String,
          f: Null<String>,
          s: Array<String>
        }>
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
        payload.push({
          k: key,
          p: scope.pendingInvalidations,
          w: wList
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

  static function hasEntries<T>(map: Map<String, T>): Bool {
    for (_ in map.keys())
      return true;
    return false;
  }
}
#end
