package genes;

#if macro
import haxe.io.Path;
import haxe.macro.CompilationServer;
import haxe.macro.Compiler;
import haxe.macro.Context;
import haxe.macro.Expr.Position;
import haxe.macro.Type;
import sys.FileSystem;
import sys.io.File;
import genes.incremental.DceStdUses;
import genes.incremental.GenerationChangeSet;
import genes.util.PathUtil;

private typedef FileStatSnapshot = {
  final exists: Bool;
  final size: Int;
  final mtime: Float;
  final ctime: Float;
}

private typedef OpenMonomorphOwner = {
  final file: String;
  final symbols: Array<String>;
  final consumers: Map<String, Bool>;
}

private typedef ScopeState = {
  final owners: Map<String, OpenMonomorphOwner>;
  var trackedFiles: Map<String, FileStatSnapshot>;
  var lastArgsKey: String;
}

/**
 * Keeps warm Haxe compilation-server output equal to a cold build when a
 * cached module declares open monomorphs (for example `static var items = []`
 * or `static function keep(value) return value`) whose types are later bound
 * or unbound by edits in another module (genes-f8vc.15).
 *
 * Why: when Haxe 4.3.7 caches a module whose field signatures still hold
 * unbound monomorphs (`TMono(null)`), it closes them to `Dynamic` when saving
 * the module. If a later warm request edits another module (`HolderUser`) to
 * bind those fields (for example `Holder.items.push(Phase.Done)`), Haxe does
 * not retype `Holder` because `Holder` does not depend on `HolderUser`, so a
 * warm build prints `any[]` / `any` where a cold build prints the bound types.
 * The reverse edit (removing the binding call) leaves the cached bound types
 * behind unless `Holder` is retyped alongside the edited consumer.
 *
 * How:
 * - During `onAfterTyping` of a full request (skipping Haxe's `std/`, Genes'
 *   own `src/genes/`, externs, and already-kept incremental modules), this
 *   guard scans class field signatures (never reading `field.expr()`) for
 *   unbound `TMono(null)` and records the owning file's canonical path and
 *   symbol names in `@:persistent` plain-data state scoped to the project's
 *   working directory and classpaths.
 * - When a project has no open-monomorph files, no stats, file reads, or
 *   invalidations occur.
 * - On a warm full request where at least one open-monomorph owner exists,
 *   `beginInit` runs before typing. If neither typing-relevant CLI arguments
 *   nor any tracked project file changed on disk, nothing is invalidated so
 *   no-edit requests stay settled (`typedAgain == 0`). When CLI arguments
 *   changed, or when a changed file is a recorded consumer, `import.hx`, or
 *   mentions an owner's type or open-field identifier in non-comment,
 *   non-metadata-tag code (or imports a new file that does), the owning file
 *   is invalidated via `CompilationServer.invalidateFiles` so Haxe retypes it
 *   fresh together with the edited consumer.
 * - Tracked file stats and consumer sets commit only in `onAfterGenerate`
 *   (after a successful build), so edits from a failed request remain pending
 *   for the repaired request.
 * - No Haxe `Type`, `ClassType`, `Ref`, or `TypedExpr` survives across
 *   requests.
 */
class WarmMonomorphGuard {
  static inline final MAX_SCOPES = 16;
  static inline final MAX_TYPE_DEPTH = 32;
  static inline final MAX_NEW_FILES_SCANNED = 64;

  @:persistent static var scopes: Map<String, ScopeState> = new Map();
  @:persistent static var scopeOrder: Array<String> = [];

  static var activeScopeKey: Null<String> = null;
  static var activeArgsKey = '';
  static var requestFiles: Map<String, Bool> = new Map();
  static var deferredRequestPositions: Array<Position> = [];
  static var discoveredOwners: Map<String, Array<String>> = new Map();
  static var requestChangedFiles: Array<String> = [];
  static var requestArgsChanged = false;
  static var enabledForRequest = false;
  static var commitRegistered = false;
  static var genesRootCached: Null<String> = null;
  static var genesRootChecked = false;
  static var posFileCache: Map<String, Null<String>> = new Map();
  static var transparentFileCache: Map<String, Bool> = new Map();

  /**
   * Resets request-local state at the start of `Generator.use()` and, on a
   * warm full request with known open-monomorph owners, invalidates any owner
   * whose consumer or typing arguments changed before Haxe starts typing.
   */
  public static function beginInit(isWarmRequest: Bool,
      isModuleRequest: Bool): Void {
    activeScopeKey = null;
    activeArgsKey = '';
    requestFiles = new Map();
    deferredRequestPositions = [];
    discoveredOwners = new Map();
    requestChangedFiles = [];
    requestArgsChanged = false;
    enabledForRequest = false;
    commitRegistered = false;
    genesRootCached = null;
    genesRootChecked = false;
    posFileCache = new Map();
    transparentFileCache = new Map();

    if (isModuleRequest || Context.defined('display'))
      return;

    enabledForRequest = true;
    final scopeKey = computeScopeKey();
    final argsKey = computeArgsKey();
    activeScopeKey = scopeKey;
    activeArgsKey = argsKey;

    if (!isWarmRequest)
      return;

    final scope = scopes.get(scopeKey);
    if (scope == null || !hasEntries(scope.owners))
      return;
    touchScope(scopeKey);

    pruneMissingOwners(scope);
    if (!hasEntries(scope.owners)) {
      removeScope(scopeKey);
      return;
    }

    final argsChanged = scope.lastArgsKey != argsKey;
    requestArgsChanged = argsChanged;
    final changedFiles = detectChangedFiles(scope.trackedFiles);
    requestChangedFiles = changedFiles;

    if (!argsChanged && changedFiles.length == 0)
      return;

    final toInvalidate = selectOwnersToInvalidate(scope, argsChanged,
      changedFiles);
    if (toInvalidate.length > 0)
      CompilationServer.invalidateFiles(toInvalidate);
  }

  /** True when this guard is active for the current full request. */
  public static function isEnabled(): Bool {
    return enabledForRequest;
  }

  /**
   * Registers the post-generation commit hook once per eligible full request;
   * `Generator.use()` drives `onAfterTypingUnwrapped` from a shared callback.
   */
  public static function installCommitOnly(): Void {
    if (!enabledForRequest)
      return;
    if (!commitRegistered) {
      commitRegistered = true;
      Context.onAfterGenerate(commitRequest);
    }
  }

  /** Runs the after-typing open-monomorph scan on an already-unwrapped wave. */
  public static function onAfterTypingUnwrapped(unwrapped: Array<genes.incremental.ModuleFingerprint.UnwrappedDeclaration>): Void {
    if (!enabledForRequest)
      return;
    // Scope `posFileCache` to one `onAfterTyping` wave so a forged missing-file
    // position in wave 1 cannot hide a file created on disk before wave 2.
    posFileCache = new Map();
    final scopeKey = activeScopeKey;
    final hasActiveScope = scopeKey != null && scopes.exists(scopeKey);
    var collectRequestFiles = hasActiveScope || hasEntries(discoveredOwners);
    final keptModules = new Map<String, Bool>();
    for (module in GenerationChangeSet.keptModules())
      keptModules.set(module, true);

    for (decl in unwrapped) {
      switch decl {
        case UDClass(cls):
          if (!collectRequestFiles) {
            deferredRequestPositions.push(cls.pos);
            if (cls.isExtern || keptModules.exists(cls.module))
              continue;
            final file = posFile(cls.pos);
            if (file == null || isTransparentFile(file))
              continue;
            final openFields = collectOpenMonomorphFields(cls);
            if (openFields.length > 0) {
              recordDiscoveredOwner(file, cls, openFields);
              collectRequestFiles = true;
            }
          } else {
            final file = posFile(cls.pos);
            if (file == null || isTransparentFile(file))
              continue;
            requestFiles.set(file, true);
            if (cls.isExtern || keptModules.exists(cls.module))
              continue;
            final openFields = collectOpenMonomorphFields(cls);
            if (openFields.length > 0)
              recordDiscoveredOwner(file, cls, openFields);
          }
        case UDEnum(enm):
          if (collectRequestFiles) {
            final file = posFile(enm.pos);
            if (file != null && !isTransparentFile(file))
              requestFiles.set(file, true);
          } else {
            deferredRequestPositions.push(enm.pos);
          }
        case UDTypedef(def):
          if (collectRequestFiles) {
            final file = posFile(def.pos);
            if (file != null && !isTransparentFile(file))
              requestFiles.set(file, true);
          } else {
            deferredRequestPositions.push(def.pos);
          }
        case UDAbstract(abs):
          if (collectRequestFiles) {
            final file = posFile(abs.pos);
            if (file != null && !isTransparentFile(file))
              requestFiles.set(file, true);
          } else {
            deferredRequestPositions.push(abs.pos);
          }
        case UDOther:
      }
    }
  }

  static function commitRequest(): Void {
    if (!enabledForRequest)
      return;
    final scopeKey = activeScopeKey;
    if (scopeKey == null)
      return;

    var scope = scopes.get(scopeKey);
    final hasNewOwners = hasEntries(discoveredOwners);
    if (scope == null && !hasNewOwners) {
      deferredRequestPositions = [];
      return;
    }
    if (deferredRequestPositions.length > 0) {
      posFileCache = new Map();
      for (pos in deferredRequestPositions) {
        final file = posFile(pos);
        if (file != null && !isTransparentFile(file))
          requestFiles.set(file, true);
      }
      deferredRequestPositions = [];
    }

    if (scope == null) {
      scope = {
        owners: new Map(),
        trackedFiles: new Map(),
        lastArgsKey: activeArgsKey
      };
      putScope(scopeKey, scope);
    } else {
      touchScope(scopeKey);
    }

    final newlyAddedOwners: Array<OpenMonomorphOwner> = [];
    for (file => symbols in discoveredOwners) {
      if (!FileSystem.exists(file) || FileSystem.isDirectory(file))
        continue;
      final existing = scope.owners.get(file);
      if (existing == null) {
        final created: OpenMonomorphOwner = {
          file: file,
          symbols: symbols,
          consumers: new Map()
        };
        scope.owners.set(file, created);
        newlyAddedOwners.push(created);
      } else {
        for (sym in symbols) {
          if (existing.symbols.indexOf(sym) < 0)
            existing.symbols.push(sym);
        }
      }
    }

    pruneMissingOwners(scope);
    if (!hasEntries(scope.owners)) {
      removeScope(scopeKey);
      return;
    }

    final prevTracked = scope.trackedFiles;
    final nextTracked = new Map<String, FileStatSnapshot>();
    final addedFiles: Array<String> = [];
    final trackedDirs = new Map<String, Bool>();
    for (file in requestFiles.keys()) {
      final snap = statFile(file);
      if (snap.exists) {
        nextTracked.set(file, snap);
        trackedDirs.set(Path.directory(file), true);
        if (!prevTracked.exists(file))
          addedFiles.push(file);
      }
    }
    for (file => _ in scope.owners) {
      if (!nextTracked.exists(file)) {
        final snap = statFile(file);
        if (snap.exists) {
          nextTracked.set(file, snap);
          trackedDirs.set(Path.directory(file), true);
        }
      }
    }
    final projectRoots = projectClassPathRoots();
    final trackedImportHx: Array<String> = [];
    final visitedImportDirs = new Map<String, Bool>();
    for (dir in trackedDirs.keys()) {
      var cur = stripTrailingSlash(dir);
      while (cur.length > 0 && isUnderAnyRoot(cur, projectRoots)) {
        if (visitedImportDirs.exists(cur))
          break;
        visitedImportDirs.set(cur, true);
        final importHx = PathUtil.normalize(cur + '/import.hx');
        if (!nextTracked.exists(importHx)) {
          final snap = statFile(importHx);
          nextTracked.set(importHx, snap);
          if (snap.exists) {
            trackedImportHx.push(importHx);
            final prev = prevTracked.get(importHx);
            if (prev == null || !prev.exists)
              addedFiles.push(importHx);
          }
        }
        final parent = stripTrailingSlash(Path.directory(cur));
        if (parent == cur)
          break;
        cur = parent;
      }
    }

    // Update consumer maps: scan all tracked files once for newly discovered
    // owners; for existing owners, inspect only changed or newly added files.
    final codeCache = new Map<String, Null<String>>();
    function readSanitized(file: String): Null<String> {
      if (codeCache.exists(file))
        return codeCache.get(file);
      final text = readSanitizedSource(file);
      codeCache.set(file, text);
      return text;
    }

    final filesToRefresh = new Map<String, Bool>();
    for (file in requestChangedFiles)
      filesToRefresh.set(file, true);
    for (file in addedFiles)
      filesToRefresh.set(file, true);
    for (file in prevTracked.keys())
      if (!nextTracked.exists(file))
        filesToRefresh.set(file, true);

    // Harvest any `import ... as/in Alias` names from ancestor `import.hx`
    // files BEFORE scanning consumers so unedited `import.hx` aliases still
    // match consumer edits (and existing consumers using those aliases).
    final fullRescanOwners = new Map<String, Bool>();
    for (owner in newlyAddedOwners)
      fullRescanOwners.set(owner.file, true);
    for (owner in scope.owners) {
      final isNewOwner = fullRescanOwners.exists(owner.file);
      for (importFile in trackedImportHx) {
        if (!isNewOwner && !filesToRefresh.exists(importFile))
          continue;
        final text = readSanitized(importFile);
        if (text != null && addImportAliasesForOwner(text, owner.symbols))
          fullRescanOwners.set(owner.file, true);
      }
    }

    for (owner in scope.owners) {
      if (fullRescanOwners.exists(owner.file) || hasEntries(filesToRefresh)) {
        // Recompute direct consumers plus transitive reverse consumers (so if
        // `User` stops referencing `Helper`, which bound `Holder`, editing
        // `User` still invalidates `Holder`).
        for (k in [for (key in owner.consumers.keys()) key])
          owner.consumers.remove(k);
        final queue: Array<String> = [];
        for (file => snap in nextTracked) {
          if (!snap.exists || file == owner.file)
            continue;
          final text = readSanitized(file);
          if (text != null && mentionsAnySymbol(text, owner.symbols)) {
            owner.consumers.set(file, true);
            queue.push(file);
          }
        }
        var qIndex = 0;
        while (qIndex < queue.length) {
          final consumerFile = queue[qIndex++];
          final base = Path.withoutExtension(Path.withoutDirectory(consumerFile));
          if (base.length == 0 || base == 'import')
            continue;
          for (file => snap in nextTracked) {
            if (!snap.exists || file == owner.file
              || owner.consumers.exists(file))
              continue;
            final text = readSanitized(file);
            if (text != null && containsIdentifier(text, base)) {
              owner.consumers.set(file, true);
              queue.push(file);
            }
          }
        }
      }
    }

    scope.trackedFiles = nextTracked;
    scope.lastArgsKey = activeArgsKey;
  }

  static function selectOwnersToInvalidate(scope: ScopeState,
      argsChanged: Bool, changedFiles: Array<String>): Array<String> {
    final result: Array<String> = [];
    if (argsChanged) {
      for (owner in scope.owners)
        if (FileSystem.exists(owner.file)
          && !FileSystem.isDirectory(owner.file))
          result.push(owner.file);
      return result;
    }

    final changedSet = new Map<String, Bool>();
    var hasImportHxChange = false;
    final inspectedTexts: Array<String> = [];
    final pendingToScan: Array<{file: String, text: String}> = [];
    final visitedNew = new Map<String, Bool>();
    final projectRoots = projectClassPathRoots();
    var newScannedCount = 0;

    for (file in changedFiles) {
      changedSet.set(file, true);
      if (Path.withoutDirectory(file) == 'import.hx')
        hasImportHxChange = true;
      final text = readSanitizedSource(file);
      if (text != null) {
        inspectedTexts.push(text);
        pendingToScan.push({file: file, text: text});
      }
    }

    function checkUntrackedAncestorImportHx(filePath: String): Void {
      var cur = stripTrailingSlash(Path.directory(filePath));
      while (cur.length > 0 && isUnderAnyRoot(cur, projectRoots)) {
        final importHx = PathUtil.normalize(cur + '/import.hx');
        final trackedSnap = scope.trackedFiles.get(importHx);
        if ((trackedSnap == null || !trackedSnap.exists)
          && FileSystem.exists(importHx) && !FileSystem.isDirectory(importHx)) {
          hasImportHxChange = true;
          return;
        }
        final parent = stripTrailingSlash(Path.directory(cur));
        if (parent == cur)
          break;
        cur = parent;
      }
    }

    function enqueueUntracked(abs: String): Void {
      if (newScannedCount >= MAX_NEW_FILES_SCANNED)
        return;
      final trackedSnap = scope.trackedFiles.get(abs);
      if (trackedSnap != null && trackedSnap.exists)
        return;
      if (visitedNew.exists(abs) || isTransparentFile(abs))
        return;
      if (!FileSystem.exists(abs) || FileSystem.isDirectory(abs))
        return;
      visitedNew.set(abs, true);
      newScannedCount++;
      if (!hasImportHxChange)
        checkUntrackedAncestorImportHx(abs);
      final text = readSanitizedSource(abs);
      if (text != null) {
        inspectedTexts.push(text);
        pendingToScan.push({file: abs, text: text});
      }
    }

    var scanIndex = 0;
    while (scanIndex < pendingToScan.length
      && newScannedCount < MAX_NEW_FILES_SCANNED) {
      final item = pendingToScan[scanIndex++];
      collectUntrackedImportedFiles(item.text, projectRoots, enqueueUntracked);
      collectUntrackedQualifiedFiles(item.text, enqueueUntracked);
      collectUntrackedSiblingFiles(item.file, item.text, enqueueUntracked);
    }

    for (owner in scope.owners) {
      if (changedSet.exists(owner.file))
        continue;
      if (!FileSystem.exists(owner.file) || FileSystem.isDirectory(owner.file))
        continue;
      var shouldInvalidate = hasImportHxChange;
      if (!shouldInvalidate) {
        for (file in changedFiles) {
          if (owner.consumers.exists(file)) {
            shouldInvalidate = true;
            break;
          }
        }
      }
      if (!shouldInvalidate) {
        for (text in inspectedTexts) {
          if (mentionsAnySymbol(text, owner.symbols)) {
            shouldInvalidate = true;
            break;
          }
        }
      }
      if (shouldInvalidate)
        result.push(owner.file);
    }
    return result;
  }

  static function collectUntrackedImportedFiles(sourceText: String,
      projectRoots: Array<String>, enqueue: String->Void): Void {
    final wildcardPattern = ~/\bimport\s+([a-zA-Z_][a-zA-Z0-9_.]*)\.\*/;
    var wildRest = sourceText;
    while (wildcardPattern.match(wildRest)) {
      final pkgText = wildcardPattern.matched(1);
      wildRest = wildcardPattern.matchedRight();
      final relDir = pkgText.split('.').join('/');
      for (root in projectRoots) {
        final dir = PathUtil.normalize(relDir.length == 0 ? root : root
          + '/'
          + relDir);
        if (!FileSystem.exists(dir) || !FileSystem.isDirectory(dir))
          continue;
        final entries = try FileSystem.readDirectory(dir)
        catch (_:haxe.Exception) continue;
        for (entry in entries) {
          if (StringTools.endsWith(entry, '.hx'))
            enqueue(PathUtil.normalize(dir + '/' + entry));
        }
      }
    }

    final importPattern = ~/\b(?:import|using)\s+([a-zA-Z_][a-zA-Z0-9_.]*)/;
    var rest = sourceText;
    while (importPattern.match(rest)) {
      final pathText = importPattern.matched(1);
      rest = importPattern.matchedRight();
      final moduleParts = modulePathParts(pathText);
      if (moduleParts.length == 0)
        continue;
      final rel = moduleParts.join('/') + '.hx';
      final resolved = try Context.resolvePath(rel) catch (_:haxe.Exception)
        null;
      if (resolved != null)
        enqueue(normalizeFile(resolved));
    }
  }

  static function collectUntrackedQualifiedFiles(sourceText: String,
      enqueue: String->Void): Void {
    final qualifiedPattern = ~/\b([a-z_][a-zA-Z0-9_]*(?:\.[a-z_][a-zA-Z0-9_]*)*)\.([A-Z][a-zA-Z0-9_]*)\b/;
    var rest = sourceText;
    while (qualifiedPattern.match(rest)) {
      final pkg = qualifiedPattern.matched(1);
      final typeName = qualifiedPattern.matched(2);
      rest = qualifiedPattern.matchedRight();
      final rel = pkg.split('.').join('/') + '/' + typeName + '.hx';
      final resolved = try Context.resolvePath(rel) catch (_:haxe.Exception)
        null;
      if (resolved != null)
        enqueue(normalizeFile(resolved));
    }
  }

  static function collectUntrackedSiblingFiles(changedFile: String,
      changedText: String, enqueue: String->Void): Void {
    final dir = Path.directory(changedFile);
    if (!FileSystem.exists(dir) || !FileSystem.isDirectory(dir))
      return;
    final entries = try FileSystem.readDirectory(dir) catch (_:haxe.Exception)
      return;
    for (entry in entries) {
      if (!StringTools.endsWith(entry, '.hx'))
        continue;
      final baseName = entry.substr(0, entry.length - 3);
      if (!containsIdentifier(changedText, baseName))
        continue;
      enqueue(PathUtil.normalize(dir.length == 0 ? entry : dir + '/' + entry));
    }
  }

  static function addImportAliasesForOwner(importSource: String,
      symbols: Array<String>): Bool {
    final aliasPattern = ~/\bimport\s+([a-zA-Z_][a-zA-Z0-9_.]*)\s+(?:as|in)\s+([a-zA-Z_][a-zA-Z0-9_]*)\b/;
    var rest = importSource;
    var added = false;
    while (aliasPattern.match(rest)) {
      final target = aliasPattern.matched(1);
      final alias = aliasPattern.matched(2);
      rest = aliasPattern.matchedRight();
      if (mentionsAnySymbol(target, symbols) && symbols.indexOf(alias) < 0) {
        symbols.push(alias);
        added = true;
      }
    }
    return added;
  }

  static function projectClassPathRoots(): Array<String> {
    final roots: Array<String> = [];
    final seen = new Map<String, Bool>();
    for (cp in Context.getClassPath()) {
      if (cp == null)
        continue;
      final abs = stripTrailingSlash(normalizeFile(cp.length == 0 ? '.' : cp));
      if (abs.length == 0 || seen.exists(abs))
        continue;
      seen.set(abs, true);
      if (DceStdUses.isStdFile(abs + '/_probe.hx'))
        continue;
      final gRoot = genesRoot();
      if (gRoot != null
        && (abs == gRoot || StringTools.startsWith(abs, gRoot + '/')))
        continue;
      roots.push(abs);
    }
    return roots;
  }

  static function isUnderAnyRoot(dir: String, roots: Array<String>): Bool {
    for (root in roots)
      if (dir == root || StringTools.startsWith(dir, root + '/'))
        return true;
    return false;
  }

  static function stripTrailingSlash(path: String): String {
    var end = path.length;
    while (end > 1 && StringTools.fastCodeAt(path, end - 1) == '/'.code)
      end--;
    return end == path.length ? path : path.substr(0, end);
  }

  static function modulePathParts(pathText: String): Array<String> {
    final parts = pathText.split('.');
    final out: Array<String> = [];
    for (part in parts) {
      if (part.length == 0)
        continue;
      out.push(part);
      final first = StringTools.fastCodeAt(part, 0);
      if (first >= 'A'.code && first <= 'Z'.code)
        break;
    }
    return out;
  }

  static function collectOpenMonomorphFields(cls: ClassType): Array<String> {
    final found: Array<String> = [];
    for (field in cls.statics.get()) {
      if (hasOpenMonomorph(field.type))
        found.push(field.name);
    }
    for (field in cls.fields.get()) {
      if (hasOpenMonomorph(field.type))
        found.push(field.name);
    }
    final ctor = cls.constructor;
    if (ctor != null && hasOpenMonomorph(ctor.get().type))
      found.push('new');
    return found;
  }

  static function hasOpenMonomorph(type: Type, depth = 0): Bool {
    if (depth > MAX_TYPE_DEPTH)
      return false;
    return switch type {
      case TMono(ref):
        final inner = ref.get();
        inner == null ? true : hasOpenMonomorph(inner, depth + 1);
      case TLazy(f):
        hasOpenMonomorph(f(), depth + 1);
      case TInst(_, params) | TEnum(_, params) | TAbstract(_, params) |
        TType(_, params):
        var found = false;
        for (param in params) {
          if (hasOpenMonomorph(param, depth + 1)) {
            found = true;
            break;
          }
        }
        found;
      case TFun(args, ret):
        var found = hasOpenMonomorph(ret, depth + 1);
        if (!found) {
          for (arg in args) {
            if (hasOpenMonomorph(arg.t, depth + 1)) {
              found = true;
              break;
            }
          }
        }
        found;
      case TAnonymous(anonRef):
        var found = false;
        for (field in anonRef.get().fields) {
          if (hasOpenMonomorph(field.type, depth + 1)) {
            found = true;
            break;
          }
        }
        found;
      case TDynamic(inner) if (inner != null):
        hasOpenMonomorph(inner, depth + 1);
      default:
        false;
    };
  }

  static function recordDiscoveredOwner(file: String, cls: ClassType,
      openFields: Array<String>): Void {
    var symbols = discoveredOwners.get(file);
    if (symbols == null) {
      symbols = [];
      discoveredOwners.set(file, symbols);
    }
    function addSymbol(name: String): Void {
      if (name.length > 0 && name != 'new' && symbols.indexOf(name) < 0)
        symbols.push(name);
    }
    addSymbol(cls.name);
    final moduleShort = cls.module.split('.').pop();
    if (moduleShort != null)
      addSymbol(moduleShort);
    for (fieldName in openFields)
      addSymbol(fieldName);
  }

  static function detectChangedFiles(tracked: Map<String,
    FileStatSnapshot>): Array<String> {
    final changed: Array<String> = [];
    for (file => prev in tracked) {
      final now = statFile(file);
      if (now.exists != prev.exists
        || now.size != prev.size
        || now.mtime != prev.mtime
        || now.ctime != prev.ctime)
        changed.push(file);
    }
    return changed;
  }

  static function statFile(file: String): FileStatSnapshot {
    if (!FileSystem.exists(file) || FileSystem.isDirectory(file))
      return {
        exists: false,
        size: 0,
        mtime: 0.0,
        ctime: 0.0
      };
    return try {
      final s = FileSystem.stat(file);
      {
        exists: true,
        size: s.size,
        mtime: s.mtime.getTime(),
        ctime: s.ctime.getTime()
      };
    } catch (_:haxe.Exception) {
      {
        exists: false,
        size: 0,
        mtime: 0.0,
        ctime: 0.0
      };
    };
  }

  /**
   * Reads a source file and strips line/block comments plus `@:metaName`
   * metadata tags (preserving metadata arguments and string literals) so an
   * unrelated annotation such as `@:keep` does not trigger a false match
   * against an open-monomorph method named `keep`.
   */
  static function readSanitizedSource(file: String): Null<String> {
    if (!FileSystem.exists(file) || FileSystem.isDirectory(file))
      return null;
    final raw = try File.getContent(file) catch (_:haxe.Exception) return null;
    final buf = new StringBuf();
    final len = raw.length;
    var i = 0;
    while (i < len) {
      final c = StringTools.fastCodeAt(raw, i);
      final next = i + 1 < len ? StringTools.fastCodeAt(raw, i + 1) : 0;
      if (c == '~'.code && next == '/'.code) {
        buf.add('~/');
        i += 2;
        while (i < len) {
          final rc = StringTools.fastCodeAt(raw, i);
          buf.addChar(rc);
          i++;
          if (rc == '\\'.code && i < len) {
            buf.addChar(StringTools.fastCodeAt(raw, i));
            i++;
          } else if (rc == '/'.code) {
            break;
          }
        }
      } else if (c == '/'.code && next == '/'.code) {
        i += 2;
        while (i < len && StringTools.fastCodeAt(raw, i) != '\n'.code)
          i++;
        buf.add(' ');
      } else if (c == '/'.code && next == '*'.code) {
        i += 2;
        while (i + 1 < len
          && !(StringTools.fastCodeAt(raw, i) == '*'.code
            && StringTools.fastCodeAt(raw, i + 1) == '/'.code))
          i++;
        i = i + 2 <= len ? i + 2 : len;
        buf.add(' ');
      } else if (c == '"'.code || c == '\''.code) {
        final quote = c;
        buf.addChar(c);
        i++;
        while (i < len) {
          final sc = StringTools.fastCodeAt(raw, i);
          buf.addChar(sc);
          i++;
          if (sc == '\\'.code && i < len) {
            buf.addChar(StringTools.fastCodeAt(raw, i));
            i++;
          } else if (sc == quote) {
            break;
          }
        }
      } else if (c == '@'.code) {
        // Strip the metadata tag identifier (e.g. `@:keep`, `@:genes.foo`),
        // leaving any parenthesized argument list intact.
        i++;
        if (i < len && StringTools.fastCodeAt(raw, i) == ':'.code)
          i++;
        while (i < len) {
          final mc = StringTools.fastCodeAt(raw, i);
          if (isIdentChar(mc) || mc == '.'.code)
            i++;
          else
            break;
        }
        buf.add(' ');
      } else {
        buf.addChar(c);
        i++;
      }
    }
    return buf.toString();
  }

  static function mentionsAnySymbol(text: String,
      symbols: Array<String>): Bool {
    for (symbol in symbols)
      if (containsIdentifier(text, symbol))
        return true;
    return false;
  }

  static function containsIdentifier(text: String, symbol: String): Bool {
    if (symbol.length == 0)
      return false;
    var start = 0;
    final symLen = symbol.length;
    final textLen = text.length;
    while (start <= textLen - symLen) {
      final idx = text.indexOf(symbol, start);
      if (idx < 0)
        return false;
      final beforeOk = idx == 0
        || !isIdentChar(StringTools.fastCodeAt(text, idx - 1));
      final afterIdx = idx + symLen;
      final afterOk = afterIdx >= textLen
        || !isIdentChar(StringTools.fastCodeAt(text, afterIdx));
      if (beforeOk && afterOk)
        return true;
      start = idx + 1;
    }
    return false;
  }

  static inline function isIdentChar(code: Int): Bool {
    return (code >= 'a'.code && code <= 'z'.code)
      || (code >= 'A'.code && code <= 'Z'.code)
      || (code >= '0'.code && code <= '9'.code)
      || code == '_'.code;
  }

  static function computeScopeKey(): String {
    final cwd = normalizeFile(Sys.getCwd());
    final cps = [
      for (cp in Context.getClassPath())
        normalizeFile(cp.length == 0 ? '.' : cp)
    ];
    return cwd + '\n' + cps.join('\n');
  }

  static function computeArgsKey(): String {
    final args = Compiler.getConfiguration().args;
    final kept: Array<String> = [];
    var i = 0;
    while (i < args.length) {
      final arg = args[i];
      if (arg == '-js' || arg == '--js') {
        i += 2;
        continue;
      }
      if ((arg == '-D' || arg == '--define') && i + 1 < args.length) {
        final def = args[i + 1];
        if (StringTools.startsWith(def, 'genes.output=')
          || StringTools.startsWith(def, 'genes.output_descriptor=')
          || StringTools.startsWith(def, 'genes.dev_incremental=')) {
          i += 2;
          continue;
        }
      }
      kept.push(arg);
      i++;
    }
    return kept.join('\x00');
  }

  static function posFile(pos: Position): Null<String> {
    final file = Context.getPosInfos(pos).file;
    if (file == null || file.length == 0 || file == '?')
      return null;
    if (posFileCache.exists(file))
      return posFileCache.get(file);
    final abs = normalizeFile(file);
    final resolved = (FileSystem.exists(abs) && !FileSystem.isDirectory(abs)) ? abs : null;
    posFileCache.set(file, resolved);
    return resolved;
  }

  static function normalizeFile(path: String): String {
    return PathUtil.normalize(FileSystem.absolutePath(path));
  }

  static function isTransparentFile(file: String): Bool {
    final cached = transparentFileCache.get(file);
    if (cached != null)
      return cached;
    final transparent = if (DceStdUses.isStdFile(file)) true else {
      final root = genesRoot();
      root != null && StringTools.startsWith(file, root + '/');
    };
    transparentFileCache.set(file, transparent);
    return transparent;
  }

  static function genesRoot(): Null<String> {
    if (!genesRootChecked) {
      genesRootChecked = true;
      final generator = try Context.resolvePath('genes/Generator.hx')
      catch (_:haxe.Exception) null;
      genesRootCached = generator == null ? null : PathUtil.normalize(Path.directory(Path.directory(FileSystem.absolutePath(generator))));
    }
    return genesRootCached;
  }

  static function pruneMissingOwners(scope: ScopeState): Void {
    final missing: Array<String> = [];
    for (file => _ in scope.owners)
      if (!FileSystem.exists(file) || FileSystem.isDirectory(file))
        missing.push(file);
    for (file in missing)
      scope.owners.remove(file);
  }

  static function touchScope(key: String): Void {
    scopeOrder.remove(key);
    scopeOrder.push(key);
  }

  static function putScope(key: String, state: ScopeState): Void {
    touchScope(key);
    while (scopeOrder.length > MAX_SCOPES) {
      final oldest = scopeOrder.shift();
      if (oldest != null && oldest != key)
        scopes.remove(oldest);
    }
    scopes.set(key, state);
  }

  static function removeScope(key: String): Void {
    scopes.remove(key);
    scopeOrder.remove(key);
  }

  static function hasEntries<T>(map: Map<String, T>): Bool {
    for (_ in map.keys())
      return true;
    return false;
  }
}
#end
