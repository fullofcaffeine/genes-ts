package genes;

import haxe.crypto.Base64;
import haxe.crypto.Sha256;
import haxe.io.Bytes;
import haxe.io.Path;
import sys.FileSystem;
import sys.io.File;
import genes.util.PathUtil;

using StringTools;

/**
 * Owns one compilation's generated files and publishes them as a transaction.
 *
 * Why: per-file buffering prevents a half-written module, but it still allows
 * an emitter failure in module N to leave modules 1..N-1 from the new build
 * beside modules N..end from the previous build. Source maps historically
 * bypassed `Writer` as well, so they could drift independently.
 *
 * What: each emitter buffers one complete file, then its writer closes into a
 * private staging directory. `commit()` snapshots every public target it will
 * mutate, publishes the complete owned set, removes stale owned paths, and
 * rolls all mutations back if publication fails. A deterministic manifest per
 * exact `-js` filename is the sole authority for stale-file deletion; files
 * absent from that manifest are never removed.
 *
 * How: paths are canonicalized beneath the output directory before admission,
 * and every existing component is checked with `FileSystem.fullPath` before it
 * is read, removed, or replaced. That second check matters because a lexical
 * child can be a symbolic link to an unrelated directory. The staging
 * directory lives on the same filesystem as the destination, so each final
 * move is a rename. The whole set is failure-atomic through backup and rollback
 * rather than a directory swap, because output directories may also contain
 * user assets or artifacts owned by another tool. This class owns filesystem
 * policy only; TS/classic/declaration semantics remain in their existing
 * planners and emitters. Manifest v2 stores the exact owner identity as well as
 * a collision-resistant scope. Older v1 manifests did not record enough
 * identity to migrate safely, so they are preserved rather than guessed from a
 * lossy filename.
 *
 * The full-path comparison rejects links that exist when a transaction checks
 * them; it is not an operating-system no-follow file handle. Callers must keep
 * the existing rule that writers to the same destination are serialized.
 */
class OutputTransaction {
  static inline final MANIFEST_HEADER = 'genes-output-manifest-v2';
  static inline final MANIFEST_OWNER_PREFIX = 'owner-base64:';
  static inline final READABLE_SCOPE_LIMIT = 48;
  static inline final SAFE_SCOPE_CACHE_LIMIT = 64;

  @:persistent static var safeScopeCache: Map<String, String> = new Map();
  @:persistent static var safeScopeCacheCount = 0;

  final outputRoot: String;
  final outputPrefix: String;
  final comparableOutputRoot: String;
  final comparableOutputPrefix: String;
  final ownerIdentity: String;
  final manifestRelative: String;
  final stageRelative: String;
  final stageRootPath: String;
  final outputRootExisted: Bool;
  final staged: Map<String, Bool> = new Map();

  /**
   * Directories already created under this transaction's private staging root.
   * Cleared whenever the stage root is reset, committed, aborted, or rolled back.
   */
  final createdStageDirs: Map<String, Bool> = new Map();

  var stagePrepared = false;
  var committed = false;

  /**
   * True for a scratch transaction (`scratch`): files are given to
   * `onRegister` and kept nowhere else, and the transaction can never be
   * committed.
   */
  var memoryOnly = false;

  /**
   * Receives the relative path and the final text of each registered file,
   * or `null` (the default) for no observer.
   *
   * Why: the incremental shadow stores and compares the exact staged text of
   * each module (interface I4 of the Stage 3 review). The text is the one
   * that this transaction publishes, after `canonicalSourceEof` for emitter
   * source. The observer cannot change what is staged.
   */
  public var onRegister: Null<(relative: String,
      content: String) -> Void> = null;

  /**
   * Creates one filesystem owner for an exact configured output filename.
   *
   * Why: a stem-only name loses the extension, while replacing punctuation
   * with `_` maps distinct entrypoints such as `entry@one.ts` and
   * `entry#one.ts` to the same manifest and stage. One build can then delete
   * files owned by the other as if they were stale.
   *
   * What/How: `entrypointIdentity` is the normalized basename including its
   * extension. The output root already owns the directory part, so this is the
   * complete identity within that root without making generated filenames
   * depend on a machine-local absolute path. A readable prefix is paired with
   * the full SHA-256 digest for filesystem names, and the exact identity is
   * stored inside the manifest for mismatch detection.
   */
  public function new(outputDirectory: String, entrypointIdentity: String) {
    outputRoot = absolutePath(outputDirectory.length == 0 ? '.' : outputDirectory);
    outputRootExisted = FileSystem.exists(outputRoot);
    outputPrefix = outputRoot.endsWith('/') ? outputRoot : outputRoot + '/';
    comparableOutputRoot = comparableNormal(outputRoot);
    comparableOutputPrefix = comparableOutputRoot.endsWith('/') ? comparableOutputRoot : comparableOutputRoot
      + '/';
    ownerIdentity = validateOwnerIdentity(entrypointIdentity);
    final scope = safeScope(ownerIdentity);
    manifestRelative = '.genes-output-$scope.manifest';
    stageRelative = '.genes-output-$scope.stage';
    stageRootPath = outputPrefix + stageRelative;
  }

  /**
   * Returns a scratch transaction for the same output folder and entry file:
   * writers and `writeContent` work as in a real transaction and give each
   * final file text to `onRegister`, but nothing is written to disk, and
   * `commit` refuses.
   *
   * Why: the rolling replay audit (`genes.incremental.IncrementalShadow
   * .auditModule`) prints a module again after the real transaction has
   * published the tree. It needs the exact bytes that a real print stages,
   * with the same relative paths and the same end-of-file rule, without a
   * second staging folder beside the published output.
   *
   * Example: `OutputTransaction.scratch('out', 'index.tsx')` with
   * `onRegister` set; `writer('out/inc/A.tsx')` then reports `inc/A.tsx`.
   */
  public static function scratch(outputDirectory: String,
      entrypointIdentity: String): OutputTransaction {
    final transaction = new OutputTransaction(outputDirectory,
      entrypointIdentity);
    transaction.memoryOnly = true;
    return transaction;
  }

  /**
   * Creates a writer whose close operation stages text outside the public tree.
   *
   * Why: emitters finish through several syntax-specific paths. Some leave
   * blank lines at EOF, while a source-map footer historically left no final
   * newline. Generated source should have one stable publication format.
   *
   * What/How: close removes trailing ASCII line-ending whitespace from the
   * complete non-empty source and appends exactly one LF before staging it.
   * This writer is the shared boundary for implementation and declaration
   * source. `writeContent()` deliberately leaves maps, manifests, and other
   * non-emitter artifacts unchanged. An emitter that writes nothing still owns
   * no path. Closing twice is harmless, while writes after close diagnose an
   * emitter lifecycle bug.
   */
  public function writer(path: String): Writer {
    final relative = relativePath(path);
    final buffer = new StringBuf();
    var closed = false;
    return new Writer(data -> {
      if (closed)
        throw new haxe.Exception('Genes output writer is already closed: $relative');
      buffer.add(data);
    }, () -> {
      if (closed)
        return;
      closed = true;
      if (buffer.length > 0)
        register(relative, canonicalSourceEof(buffer.toString()));
    });
  }

  /** Registers a complete non-emitter artifact such as a source map. */
  public function writeContent(path: String, content: String): Void {
    register(relativePath(path), content);
  }

  /**
   * Abandons an uncommitted generation and removes private staging artifacts.
   *
   * Registered emitter content exists only under the private stage. The
   * configured Haxe output is a separate sentinel owned by `Generator`, so no
   * user-visible file needs repair before `commit()`. Cleanup is idempotent
   * after a failed commit rollback.
   */
  public function abort(): Void {
    if (committed || memoryOnly)
      return;
    // A rejected pre-existing stage link is not compiler-owned cleanup. Skip
    // it instead of following it and turning a safe diagnostic into data loss.
    deleteTree(stagePath(''), false);
    createdStageDirs.clear();
    stagePrepared = false;
    removeNewEmptyRoot();
  }

  /**
   * Publishes every registered artifact or restores the exact prior contents.
   *
   * The manifest is moved last. A reader can therefore never observe a new
   * ownership declaration before its files exist. Rollback uses byte backups,
   * so it does not depend on text encoding or on regenerating the previous
   * compiler output.
   */
  public function commit(): Void {
    if (committed)
      throw new haxe.Exception('Genes output transaction was already committed');
    if (memoryOnly)
      throw new haxe.Exception('A Genes scratch transaction cannot be committed');

    final mutated: Map<String, Bool> = new Map();
    final backups: Map<String, Bytes> = new Map();
    var originalError: Null<haxe.Exception> = null;

    try {
      final previous = readManifest();
      final current = sortedKeys(staged);
      final staleSet: Map<String, Bool> = new Map();
      for (relative in previous)
        if (!staged.exists(relative))
          staleSet.set(relative, true);
      final stale = sortedKeys(staleSet);

      // The ownership declaration is the commit marker and must be visible
      // only after every file it names has been published.
      final publicationPaths = current.copy();
      publicationPaths.push(manifestRelative);

      final affected: Map<String, Bool> = new Map();
      for (relative in stale)
        affected.set(relative, true);
      for (relative in publicationPaths)
        affected.set(relative, true);

      // Validate the complete public mutation set before the first backup,
      // deletion, or rename. Stale manifest paths need this check too: they may
      // not have appeared in the current emitter run.
      final affectedSorted = sortedKeys(affected);
      final verifiedDirs: Map<String, Bool> = new Map();
      for (relative in affectedSorted)
        assertNoSymlinkTraversalNormalized(targetPath(relative), verifiedDirs);

      stageManifest(current);
      for (relative in affectedSorted) {
        final target = targetPath(relative);
        if (!FileSystem.exists(target))
          continue;
        if (FileSystem.isDirectory(target))
          throw new haxe.Exception('Genes output path is a directory: $target');
        backups.set(relative, File.getBytes(target));
      }

      for (relative in stale) {
        final target = targetPath(relative);
        if (!FileSystem.exists(target))
          continue;
        mutated.set(relative, true);
        FileSystem.deleteFile(target);
      }

      var published = 0;
      for (relative in publicationPaths) {
        final target = targetPath(relative);
        #if genes.unchanged_no_rewrite
        // Re-check `FileSystem.exists(target)` after the stale-deletion loop:
        // on a case-insensitive filesystem, a case-only rename (`Api.ts` ->
        // `API.ts`) backs up the same file under both keys, then deletes the
        // stale name, removing the only copy on disk. Skipping then would lose
        // the published file.
        final backup = backups.get(relative);
        if (backup != null && FileSystem.exists(target)) {
          final stagedBytes = File.getBytes(stagePath(relative));
          if (backup.length == stagedBytes.length
            && backup.compare(stagedBytes) == 0)
            continue;
        }
        #end

        mutated.set(relative, true);
        ensureDirectory(Path.directory(target));
        if (FileSystem.exists(target))
          FileSystem.deleteFile(target);
        FileSystem.rename(stagePath(relative), target);
        published++;

        // This private define exists only for the rollback harness. It fails
        // after a real rename so the test exercises restoration, not merely
        // the easier pre-publication staging path.
        #if genes.output_transaction_test_fail_during_commit
        if (published == 1)
          throw new haxe.Exception('Genes output transaction test failure during publication');
        #end
      }

      deleteTree(stagePath(''), true);
      createdStageDirs.clear();
      stagePrepared = false;
      pruneEmptyParents(stale);
      committed = true;
      return;
    } catch (error:haxe.Exception) {
      originalError = error;
    }

    var rollbackError: Null<haxe.Exception> = null;
    try {
      rollback(mutated, backups);
    } catch (error:haxe.Exception) {
      rollbackError = error;
    }
    try {
      deleteTree(stagePath(''), false);
      createdStageDirs.clear();
      stagePrepared = false;
      removeNewEmptyRoot();
    } catch (error:haxe.Exception) {
      if (rollbackError == null)
        rollbackError = error;
    }

    if (rollbackError != null)
      throw new haxe.Exception('Genes output rollback failed after "'
        + originalError.message
        + '": '
        + rollbackError.message,
        rollbackError);
    throw originalError;
  }

  function register(relative: String, content: String): Void {
    if (committed)
      throw new haxe.Exception('Cannot register output after commit: $relative');
    if (staged.exists(relative))
      throw new haxe.Exception('Two emitters own the same output path: $relative');
    if (memoryOnly) {
      // A scratch transaction keeps no file: the observer gets the text.
      staged.set(relative, true);
      final observer = onRegister;
      if (observer != null)
        observer(relative, content);
      return;
    }
    // Staging writes the complete file. Its own timer in `haxe --times`
    // (`genes.publish.stage`, beside `genes.publish.transaction`) shows what
    // a request pays to stage files, also files whose text did not change.
    final endStageTimer = genes.util.Timer.timer('genes.publish.stage');
    prepareStageRoot();
    final path = stagePath(relative);
    ensureStageDirectory(Path.directory(path));
    File.saveContent(path, content);
    endStageTimer();
    staged.set(relative, true);
    final observer = onRegister;
    if (observer != null)
      observer(relative, content);
  }

  function readManifest(): Array<String> {
    final path = targetPath(manifestRelative);
    assertNoSymlinkTraversal(path);
    if (!FileSystem.exists(path))
      return [];
    if (FileSystem.isDirectory(path))
      throw new haxe.Exception('Genes output manifest is a directory: $path');

    final lines = File.getContent(path).split('\n');
    if (lines.length == 0 || withoutCarriageReturn(lines[0]) != MANIFEST_HEADER)
      throw new haxe.Exception('Unsupported Genes output manifest: $path');
    if (lines.length < 2
      || withoutCarriageReturn(lines[1]) != manifestOwnerLine())
      throw new haxe.Exception('Genes output manifest owner does not match "$ownerIdentity": $path');

    final seen: Map<String, Bool> = new Map();
    final result = [];
    for (index in 2...lines.length) {
      final line = withoutCarriageReturn(lines[index]);
      if (line.length == 0)
        continue;
      final relative = validateRelative(line);
      if (seen.exists(relative))
        throw new haxe.Exception('Duplicate Genes output manifest path: $relative');
      seen.set(relative, true);
      result.push(relative);
    }
    result.sort(Reflect.compare);
    return result;
  }

  function manifestText(paths: Array<String>): String {
    return MANIFEST_HEADER
      + '\n'
      + manifestOwnerLine()
      + '\n'
      + (paths.length == 0 ? '' : paths.join('\n') + '\n');
  }

  function manifestOwnerLine(): String {
    return MANIFEST_OWNER_PREFIX + Base64.encode(Bytes.ofString(ownerIdentity));
  }

  function prepareStageRoot(): Void {
    if (stagePrepared)
      return;
    final root = stagePath('');
    deleteTree(root, true);
    createdStageDirs.clear();
    ensureDirectory(root);
    assertNoSymlinkTraversalNormalized(root);
    createdStageDirs.set(root, true);
    stagePrepared = true;
  }

  /**
   * Ensures a directory inside the private stage root exists, skipping repeated
   * filesystem checks for directories already created in this transaction.
   */
  function ensureStageDirectory(dir: String): Void {
    if (dir.length == 0 || createdStageDirs.exists(dir))
      return;
    ensureDirectory(dir);
    createdStageDirs.set(dir, true);
  }

  function stageManifest(paths: Array<String>): Void {
    prepareStageRoot();
    File.saveContent(stagePath(manifestRelative), manifestText(paths));
  }

  function removeNewEmptyRoot(): Void {
    if (!outputRootExisted
      && FileSystem.exists(outputRoot)
      && FileSystem.isDirectory(outputRoot)
      && FileSystem.readDirectory(outputRoot).length == 0)
      FileSystem.deleteDirectory(outputRoot);
  }

  function rollback(mutated: Map<String, Bool>,
      backups: Map<String, Bytes>): Void {
    final paths = sortedKeys(mutated);
    paths.reverse();
    for (relative in paths) {
      final target = targetPath(relative);
      if (FileSystem.exists(target)) {
        if (FileSystem.isDirectory(target))
          throw new haxe.Exception('Cannot roll back output file replaced by a directory: $target');
        FileSystem.deleteFile(target);
      }
      if (backups.exists(relative)) {
        ensureDirectory(Path.directory(target));
        File.saveBytes(target, backups.get(relative));
      }
    }
    pruneEmptyParents(paths);
  }

  function pruneEmptyParents(relativePaths: Array<String>): Void {
    final candidates: Map<String, Bool> = new Map();
    for (relative in relativePaths) {
      var directory = Path.directory(targetPath(relative));
      while (directory.length > outputRoot.length
        && directory.startsWith(outputPrefix)) {
        candidates.set(directory, true);
        directory = Path.directory(directory);
      }
    }
    final directories = sortedKeys(candidates);
    directories.sort((left, right) -> right.length - left.length);
    for (directory in directories) {
      if (!FileSystem.exists(directory) || !FileSystem.isDirectory(directory))
        continue;
      assertNoSymlinkTraversal(directory);
      if (FileSystem.readDirectory(directory).length == 0)
        FileSystem.deleteDirectory(directory);
    }
  }

  function relativePath(path: String): String {
    final absolute = absolutePath(path);
    if (!absolute.startsWith(outputPrefix))
      throw new haxe.Exception('Genes output path escapes $outputRoot: $absolute');
    assertNoSymlinkTraversalNormalized(absolute);
    return validateRelative(absolute.substr(outputPrefix.length));
  }

  /**
   * Rejects an existing path component that resolves outside its lexical name.
   *
   * Why: `absolutePath` normalizes `.` and `..` but intentionally does not
   * follow links. That is useful for nonexistent destinations, yet insufficient
   * before filesystem mutation because `out/pkg` may point somewhere outside
   * `out`.
   *
   * What/How: walk from the candidate back to this transaction's output root.
   * For each existing path, compare its lexical absolute path with
   * `FileSystem.fullPath`, which resolves links on the POSIX implementations
   * exercised by the transaction fixture. A difference fails closed before
   * publication. Windows comparison is case-insensitive; junction-specific
   * behavior remains owned by its platform fixture rather than inferred from
   * POSIX evidence. This preflight does not replace the compiler's existing
   * same-destination serialization contract.
   */
  function assertNoSymlinkTraversal(path: String): Void {
    final link = firstSymlinkTraversal(path);
    if (link != null)
      throw new haxe.Exception('Genes output path traverses a symbolic link: $link');
  }

  function assertNoSymlinkTraversalNormalized(normalizedPath: String,
      ?verifiedDirs: Map<String, Bool>): Void {
    final link = firstSymlinkTraversalNormalized(normalizedPath, verifiedDirs);
    if (link != null)
      throw new haxe.Exception('Genes output path traverses a symbolic link: $link');
  }

  /**
   * Returns the first existing path from `path` up to the output root whose
   * resolved form differs from its lexical form, or `null` when there is
   * none. See `assertNoSymlinkTraversal`.
   *
   * Each path of the walk is made absolute and normal once (`absolutePath`),
   * and its comparable form is made from that text (`comparableNormal`).
   * Before genes-gz0l the loop normalized the same texts again for each
   * comparison: about 30 normalizations for each staged file, and about 0.3 s
   * of a warm Caffeine request that stages 760 files.
   */
  function firstSymlinkTraversal(path: String): Null<String> {
    return firstSymlinkTraversalNormalized(absolutePath(path));
  }

  /**
   * Same symlink-containment walk as `firstSymlinkTraversal`, taking a path
   * that is already normalized with `/` separators (`absolutePath`,
   * `targetPath`, or `stagePath('')`).
   *
   * When `verifiedDirs` is supplied (during `commit()`'s pre-mutation
   * preflight, while nothing mutates the filesystem):
   * - every leaf path is always checked itself and never inserted into
   *   `verifiedDirs`;
   * - interior ancestor directories are recorded into `verifiedDirs` only
   *   after the walk reaches `outputRoot` (or an already-verified parent)
   *   without finding a link;
   * - later paths in the same preflight stop walking once they hit a
   *   previously verified parent directory.
   */
  function firstSymlinkTraversalNormalized(normalizedPath: String,
      ?verifiedDirs: Map<String, Bool>): Null<String> {
    var current = normalizedPath;
    final comparableRoot = comparableOutputRoot;
    final comparablePrefix = comparableOutputPrefix;
    var comparableCurrent = comparableNormal(current);
    if (comparableCurrent != comparableRoot
      && !comparableCurrent.startsWith(comparablePrefix))
      throw new haxe.Exception('Genes output path escapes $outputRoot: $current');

    var pendingVerified: Null<Array<String>> = null;
    var isLeaf = true;
    while (true) {
      if (FileSystem.exists(current)) {
        final resolved = absolutePath(FileSystem.fullPath(current));
        if (comparableNormal(resolved) != comparableCurrent)
          return current;
      }
      if (!isLeaf && verifiedDirs != null) {
        if (pendingVerified == null)
          pendingVerified = [comparableCurrent];
        else
          pendingVerified.push(comparableCurrent);
      }
      if (comparableCurrent == comparableRoot) {
        if (verifiedDirs != null && pendingVerified != null)
          for (dir in pendingVerified)
            verifiedDirs.set(dir, true);
        return null;
      }
      final parent = absolutePath(Path.directory(current));
      final comparableParent = comparableNormal(parent);
      if (comparableParent == comparableCurrent)
        throw new haxe.Exception('Genes output path escapes $outputRoot: $normalizedPath');
      if (verifiedDirs != null && verifiedDirs.exists(comparableParent)) {
        if (pendingVerified != null)
          for (dir in pendingVerified)
            verifiedDirs.set(dir, true);
        return null;
      }
      current = parent;
      comparableCurrent = comparableParent;
      isLeaf = false;
    }
  }

  /**
   * Returns the comparable form of a path that `absolutePath` already
   * returned. `absolutePath` gives the same text again for such a path (it
   * is absolute, normal and uses `/`), so this skips that second pass.
   */
  static function comparableNormal(normalized: String): String {
    #if windows
    return normalized.toLowerCase();
    #else
    return normalized;
    #end
  }

  function targetPath(relative: String): String {
    return relative.length == 0 ? outputRoot : outputPrefix + relative;
  }

  function stagePath(relative: String): String {
    return relative.length == 0 ? stageRootPath : stageRootPath
      + '/'
      + relative;
  }

  static function validateRelative(path: String): String {
    final normalized = path.replace('\\', '/');
    if (normalized.length == 0 || normalized.startsWith('/')
      || normalized.indexOf('\x00') != -1 || normalized.indexOf('\n') != -1
      || normalized.indexOf('\r') != -1)
      throw new haxe.Exception('Invalid Genes output path: $path');
    final segments = normalized.split('/');
    for (segment in segments)
      if (segment.length == 0 || segment == '.' || segment == '..')
        throw new haxe.Exception('Invalid Genes output path: $path');
    if (segments[0].startsWith('.genes-output-'))
      throw new haxe.Exception('Genes output path uses a reserved name: $path');
    return normalized;
  }

  static function absolutePath(path: String): String {
    return PathUtil.normalize(FileSystem.absolutePath(path)).replace('\\', '/');
  }

  static function safeScope(value: String): String {
    final cached = safeScopeCache.get(value);
    if (cached != null)
      return cached;
    final result = new StringBuf();
    for (index in 0...value.length) {
      final code = value.charCodeAt(index);
      final allowed = code >= 'a'.code && code <= 'z'.code
        || code >= 'A'.code && code <= 'Z'.code || code >= '0'.code
        && code <= '9'.code || code == '-'.code || code == '_'.code
        || code == '.'.code;
      result.addChar(allowed ? code : '_'.code);
    }
    final sanitized = result.toString();
    final readable = (sanitized.length == 0 ? 'output' : sanitized).substr(0,
      READABLE_SCOPE_LIMIT);
    final computed = readable + '-' + Sha256.encode(value);
    if (safeScopeCacheCount >= SAFE_SCOPE_CACHE_LIMIT) {
      safeScopeCache = new Map();
      safeScopeCacheCount = 0;
    }
    safeScopeCache.set(value, computed);
    safeScopeCacheCount++;
    return computed;
  }

  static function validateOwnerIdentity(value: String): String {
    final normalized = value.replace('\\', '/');
    if (normalized.length == 0 || normalized.indexOf('/') != -1
      || normalized.indexOf('\x00') != -1 || normalized.indexOf('\n') != -1
      || normalized.indexOf('\r') != -1 || normalized == '.'
      || normalized == '..')
      throw new haxe.Exception('Invalid Genes output transaction owner: $value');
    return normalized;
  }

  static function withoutCarriageReturn(value: String): String {
    return value.endsWith('\r') ? value.substr(0, value.length - 1) : value;
  }

  /**
   * Returns non-empty generated source with one LF and no trailing blank line.
   *
   * A small explicit ASCII scan keeps the rule narrower than a general string
   * trim: only spaces, tabs, CRs, and LFs at the physical end are publication
   * formatting. Source text and Unicode whitespace everywhere else remain
   * exact emitter output.
   */
  static function canonicalSourceEof(content: String): String {
    var end = content.length;
    while (end > 0 && isSourceEofWhitespace(content.charCodeAt(end - 1)))
      end--;
    return content.substr(0, end) + '\n';
  }

  static inline function isSourceEofWhitespace(code: Int): Bool {
    return code == ' '.code
      || code == '\t'.code
      || code == '\r'.code
      || code == '\n'.code;
  }

  static function sortedKeys<T>(values: Map<String, T>): Array<String> {
    final result = [for (key in values.keys()) key];
    result.sort(Reflect.compare);
    return result;
  }

  static function ensureDirectory(path: String): Void {
    if (path.length > 0 && !FileSystem.exists(path))
      FileSystem.createDirectory(path);
  }

  /**
   * Removes only an ordinary compiler-owned stage tree without following links.
   *
   * Strict cleanup is used before staging and after a successful commit, where
   * any link means private ownership was compromised and must diagnose.
   * Best-effort abort cleanup skips such entries so a hostile pre-existing link
   * cannot redirect recursive deletion into a user directory. Returning
   * `false` tells the parent to remain in place because it still contains an
   * entry the compiler deliberately did not own.
   */
  function deleteTree(path: String, rejectSymlinks: Bool): Bool {
    final link = firstSymlinkTraversal(path);
    if (link != null) {
      if (rejectSymlinks)
        throw new haxe.Exception('Genes output path traverses a symbolic link: $link');
      return false;
    }
    if (!FileSystem.exists(path))
      return true;
    if (!FileSystem.isDirectory(path)) {
      FileSystem.deleteFile(path);
      return true;
    }
    var removed = true;
    final childPrefix = path.endsWith('/')
      || path.endsWith('\\') ? path : path + '/';
    for (entry in FileSystem.readDirectory(path))
      if (!deleteTree(childPrefix + entry, rejectSymlinks))
        removed = false;
    if (removed)
      FileSystem.deleteDirectory(path);
    return removed;
  }
}
