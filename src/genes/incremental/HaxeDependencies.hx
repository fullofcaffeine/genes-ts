package genes.incremental;

#if macro
import haxe.io.Bytes;
import haxe.io.Path;
import haxe.macro.Compiler;
import haxe.macro.Context;
import haxe.macro.Type;
import sys.FileSystem;
import sys.io.File;
import genes.util.PathUtil;

/**
 * Haxe's own list of the modules that each module makes it load, for the
 * `module-may-leave` rule of a module request (`ModuleRequest`,
 * genes-f8vc.14.26).
 *
 * Why: under `-dce std` a module stays in the program, and keeps its output
 * file, as long as a module that stays loads it. `DceStdUses.dependenciesOf`
 * reads the typed bodies, but Haxe types some references away:
 *
 * - an inline function call: `Json.checkedValue` calls the inline
 *   `JsonCodec.unsafeAssumeJson(value)`, and the typed body holds only
 *   `value`;
 * - an inline constant: `GraphReferenceCard.CitationProperty` becomes the
 *   string `'citation'`;
 * - a macro call: `genes.ts.TypeArguments.call(...)` becomes the code that
 *   the macro returns.
 *
 * Haxe still loads the callee's module, and a full build writes its file.
 * Without these edges no module that stays was known to load it, so every
 * `-dce std` module request of such a program was refused (Caffeine: 0 of
 * 18 edits previewed).
 *
 * What: Haxe keeps, for each module, the modules that it loaded while it
 * typed it (`m_deps`). Its compilation server adds the program modules of
 * that list back with the module when it reuses the module from its cache
 * (`add_modules` in `server.ml`), so such a module stays loaded while its
 * dependent does. Haxe 4.3.7 gives macros no call that reads the list, but
 * `-D dump-dependencies` writes it before Haxe calls the generator
 * (`generate.ml`): `<dump-path>/js/dependencies.dump` for the program and
 * `<dump-path>/macro/dependencies.dump` for Haxe's macro context. Haxe
 * copies the defines into its macro context before any init macro runs
 * (`Common.clone`), so the macro list goes to the `dump-path` of the command
 * line. The Genes development session gives one
 * (`<request folder>/haxe-dependencies`, `bindHaxeInvocation`), so both
 * lists go to that folder and Genes deletes nothing there. Without it (a
 * hand-run request), Genes sets its own `dump-path` for the program's list,
 * and the macro list goes to `dump/macro` of the working folder; Genes then
 * deletes those two files after it reads them and leaves the folders. Only
 * `dump-path` is part of the compilation signature, and it stays the same
 * for every request of one process, so the module cache stays shared.
 *
 * How: `prepare` sets the defines; `noteModules` reads, before dead-code
 * elimination, which modules have a macro function; `edges` reads both
 * lists once in the generator and returns, by module, each dependency that
 * counts.
 *
 * The list names a module by its file, and four kinds of module can have
 * the file `F` of a program module `X`: `X` itself; the module of `F` in
 * Haxe's macro context, when the dependent called a macro of a class of `F`
 * (`load_macro'` in `macroContext.ml`: expression macros, build macros and
 * generic builds); a module that `Context.registerModuleDependency` made for
 * `F` (`create_fake_module`); and a module that a macro defined with the
 * file of `F` (`Context.defineType`, `defineModule`). Haxe adds the last
 * two to the program's list with their dependent (`module_lut`), so they
 * show as a second entry `F:` of the program's list; a macro module never
 * does. A line `F` of a dependent `A` counts as "`A` loads `X`" when:
 *
 * - `F` is the file of exactly one module `X` of the program, `F` ends with
 *   that module's path, `X` is not in Haxe's standard library (see
 *   `collect`), and `F` is an entry of the program's list exactly once, or
 *   once more than the `genes.ts.Imports` holders that `X`'s typing made
 *   (each holder has `X`'s file; the line then names `X` or one of its
 *   holders, and a holder exists only after Haxe typed `X`);
 *   when the file of `A` is an entry more than once, its blocks count
 *   together for `A` only when every other entry is a `genes.ts.Imports`
 *   holder that `A`'s typing made, as each holder records
 *   (`Imports.HOLDER_DEFINER_META`, genes-f8vc.14.41); a block of any other
 *   type with that file can be another module's, so then no block counts,
 *   whatever the order of the list (`collect`);
 * - and either `X` has a macro function and `F` is listed at least twice
 *   for `A` (a macro module and `X` itself: a macro call also resolves the
 *   class of `X` in the program), or `X` has no macro function, has a
 *   class or enum in the program, and `F` was not a module of Haxe's macro
 *   context when Haxe typed `A` (the macro fact below).
 *
 * The macro fact. Haxe loads each macro module of `A` while it types `A`,
 * and adds its types to the macro interpreter (`flush_macro_context`),
 * which keeps them while it lives. So for a module that Haxe typed in this
 * request, `F` is a macro module when `F` is an entry of this request's
 * macro list, or when a class or enum of `X` is known to the interpreter
 * (`Type.resolveClass`). The interpreter cannot see a module whose program
 * part has no class or enum (only typedefs, with a macro-only class), so a
 * line listed once never counts for such a module; an inline call or an
 * inline constant always has a class behind it. When the macro list cannot be read, the fact is
 * unknown. Genes keeps the fact of each module by the digest of its epochs
 * (`GenerationChangeSet.epochs`), also in a file beside the descriptor that
 * outlives a new macro state of Genes, because a later request reuses the
 * module from Haxe's cache without loading its macro modules again. An
 * unknown fact counts no line listed once.
 *
 * The assumption: a module that arrives without a Genes stamp
 * (`GenerationChangeSet.retypedModules`) was typed in this request, so its
 * lines are judged against this request's interpreter and macro list. It
 * can be wrong: a request that Genes does not stamp (an editor request
 * with the session's defines, which shares the module cache because Haxe
 * leaves `display` out of the signature) can type a module, and a module
 * that a macro types after the after-typing step is saved without a stamp
 * too. Such a module arrives unstamped in each later request. Its macro
 * modules were loaded into the interpreter of that earlier request, and an
 * interpreter keeps them, so the judgement holds while the interpreter is
 * the same. Genes marks each macro state with a name, keeps the first name
 * of the process in the process environment, and trusts the assumption
 * only while every request of the process ran in that macro state. After a
 * new macro state (a macro error, a changed macro module), the fact of a
 * module that arrives unstamped is unknown for the rest of the process;
 * kept facts of modules that keep their stamps still count. Example: an
 * editor request types `mr.reach.Built`, whose build macro loads
 * `mr.reach.Model` in the macro context; a macro error starts a new
 * interpreter; the next full request reuses `mr.reach.Built` unstamped, and
 * its line `mr/reach/Model.hx` does not count.
 *
 * Example: `genes/ts/Json.hx` lists `genes/ts/JsonCodec.hx` once;
 * `genes.ts.JsonCodec` has no macro function and was no macro module when
 * Haxe typed `genes.ts.Json`, so `genes.ts.Json` loads `genes.ts.JsonCodec`.
 * A module that calls `TypeArguments.call` lists
 * `genes/ts/TypeArguments.hx` twice, and `TypeArguments` has a macro
 * function. A class with `@:build(mr.reach.Model.build())` lists
 * `mr/reach/Model.hx` once, also when the build macro removes its own
 * metadata, and that file was a macro module in the request that typed the
 * class, so the line does not count.
 *
 * Why it is safe: an edge (`result.edges`) only lets `module-may-leave` count
 * one more module as staying, so a wrong edge could hide a module that leaves.
 * Every edge above is a program module that Haxe loads with its dependent. A
 * line that does not pass is dropped from `edges`, which can only refuse a
 * preview (`module-may-leave`).
 *
 * `result.macroModules` works in the opposite direction: `ModuleRequest` uses
 * it to refuse a structural edit with `opaque-macro` when the module calls a
 * project macro without an `import` line, through `@:using`, or through a
 * build macro that removes `:build`. Dropping a line from `macroModules`
 * would accept a stale preview instead of refusing one. So `collect` merges
 * every block of a file into `macroModules` and keeps every listed dependency
 * with a macro function even when the dependent's file or the dependency's
 * file is an entry of the program's list more than once. An extra macro module
 * from another block of the same file can only refuse a preview
 * (`opaque-macro`).
 *
 * Limits: for `edges`, a module whose file also holds a macro-defined type
 * other than the `genes.ts.Imports` holders that its own typing made (a
 * `Context.defineType` of a project macro or a library, also one with an
 * explicit `moduleDependency` that names the module) carries no edge from
 * Haxe's list, and is the target of no edge from it, so a module that only
 * such a line reaches makes previews refuse; `macroModules` still merges
 * every block of that file so `opaque-macro` refusals keep working. A module
 * whose only extra entries are its own holders keeps its edges in both
 * directions (`probe9i-importer-reached-through-inline-constant`). A holder
 * made by an older Genes without the definer metadata counts as such a type
 * until Haxe types its module again. A session `dump-path` folder that two
 * Haxe processes share at the same time can give one of them the other's
 * lists (the development session runs one server for its folder). On Windows,
 * `scan` reads Haxe's text-mode lists (`\r\n`, `\`), but a file whose full
 * path Haxe spells otherwise than `fullPath` (for example the drive letter's
 * case) gives no edge; this was checked only with `HaxeDependenciesProbe`,
 * not on Windows. Haxe also writes `dependants.dump` for both contexts, which
 * Genes does not read; Haxe 4.3.7 has no define that
 * leaves it out. A hand-run request without a session `dump-path` reads the
 * shared `dump/macro` list of the working folder, which can hold another
 * process's list; that only adds suspects.
 */
class HaxeDependencies {
  /** The start of the environment variables of this class (`prepare`). */
  static inline final VARIABLE_PREFIX = 'GENES_HAXE_DEPENDENCIES_';

  /** True on Windows, where Haxe writes the lists with `\r\n` and `\` (`scan`). */
  static final WINDOWS = Sys.systemName() == 'Windows';

  /** Folders and files of other processes beside the descriptor that are older than this are deleted (`removeStale`). */
  static inline final STALE_SECONDS = 3600.0;

  /** Maximum dump byte size kept in `@:persistent` caches (32 MB). */
  static inline final MAX_CACHED_BYTES = 32 * 1024 * 1024;

  /** Chunk size for byte-level prefix/suffix comparisons (64 KB). */
  static inline final DIFF_CHUNK_BYTES = 65536;

  /** The folder of this request's program list, or `null` when no list is read. */
  static var folder: Null<String> = null;

  /** True when Genes chose `folder` and deletes its files after reading them. */
  static var owned = false;

  /** The folder of the macro context's list (see the class comment), or `null`. */
  static var macroFolder: Null<String> = null;

  /** True when the macro list is the shared `dump/macro` of the working folder, whose two files Genes deletes. */
  static var macroShared = false;

  /** The file that keeps `macroFiles` for this process, or `null` (`prepare`). */
  static var factsFile: Null<String> = null;

  /** True when every request of this process ran in this macro state (the assumption of the class comment). */
  static var sameMacroState = false;

  /** The full paths of the classes and enums of each module of this request (`noteModules`). */
  static var typeNames: Map<String, Array<String>> = new Map();

  /** The result of `edges` in this request, once read. */
  static var read: Null<HaxeDependencyEdges> = null;

  /** Time spent reading and parsing Haxe's lists in this request, in seconds. */
  public static var seconds(default, null) = 0.0;

  /**
   * The modules typed again with an unknown macro fact: modules of this
   * request with an entry in Haxe's list that Haxe typed again, while the
   * process had already run in another macro state (the limit of the class
   * comment). A line listed once does not count for them; a module that
   * lists no such line counts too. Both reports give it
   * (`newMacroStateModules`), so a measurement shows whether that limit
   * happens.
   */
  public static var newMacroStateModules(default, null) = 0;

  /** A name for this macro state of Genes, made on first use (`prepare`). */
  @:persistent static var macroState: Null<String> = null;

  /**
   * Whether each module has a macro function, by module, with the epochs
   * that it was read for (`GenerationChangeSet.epochs`), so a module that
   * Haxe did not type again is not walked again.
   */
  @:persistent static var noted: Map<String,
    {epochs: String, macroFunction: Bool}> = new Map();

  /**
   * For each module, the digest of its epochs when Haxe typed it in a
   * request with the lists, and its lines that were modules of Haxe's macro
   * context then. `null` until `loadFacts` read the file of this process (a
   * new macro state of Genes starts without it).
   */
  @:persistent static var macroFiles: Null<Map<String,
    {epochs: String, files: Array<String>}>> = null;

  /** `fullPath` of each file that Haxe positions name, kept between requests. */
  @:persistent static var fullPaths: Map<String, String> = new Map();

  /** Scope (`descriptorPath`, working folder, `factsFile`) owning the `@:persistent` caches below. */
  @:persistent static var cacheScope: Null<String> = null;

  /** Cached header-only byte index of `macro/dependencies.dump`. */
  @:persistent static var cachedMacroDump: Null<IndexedDump> = null;

  /** Cached full byte index (with deduplicated block lines) of `js/dependencies.dump` for full requests. */
  @:persistent static var cachedFullDump: Null<IndexedDump> = null;

  /** Cached header-only byte index of `js/dependencies.dump` for module requests. */
  @:persistent static var cachedModuleDump: Null<IndexedDump> = null;

  /** Cached `Context.signature(rawEpochs)` digests so unchanged modules skip hashing. */
  @:persistent static var epochSignatures: Map<String, String> = new Map();

  /** Cached per-module `collect()` output from the last full request (`only == null`). */
  @:persistent static var cachedFullCollect: Null<FullCollectCache> = null;

  /** The modules of this request with their files (`noteModules`). */
  static var files: Map<String, String> = new Map();

  /** Whether each module of this request has a macro function (`noteModules`). */
  static var macroFunctions: Map<String, Bool> = new Map();

  /**
   * For each module of this request, how many `genes.ts.Imports` holders
   * name it as the module whose typing made them
   * (`Imports.HOLDER_DEFINER_META`, `noteModules`).
   */
  static var holdersMadeBy: Map<String, Int> = new Map();

  /**
   * Makes Haxe write its dependency lists for this request when `wanted`
   * (a full request with module records or a module request, under every
   * `-dce` profile; genes-f8vc.14.26, genes-f8vc.14.46), and deletes Genes'
   * own lists of an earlier request.
   * `ModuleRequest.begin` calls it in every request with the incremental
   * define, before Genes reads the defines (`ModuleRequest.definesKey`).
   *
   * With a session `dump-path` (or `dump-dependencies`), Genes changes
   * neither define, only adds `dump-dependencies` when it wants the lists,
   * and never deletes the files. Without one, Genes sets `dump-path` to
   * `<descriptor>.haxe-dependencies/<name>`, beside the descriptor and never
   * in the output tree. `dump-path` is part of Haxe's compilation
   * signature, so Genes sets it in every request with the define, also when
   * no list is wanted, and the process environment keeps `<name>` for the
   * life of one Haxe process: every request of a session shares one module
   * cache, and another process with the same descriptor (a cold build)
   * writes into its own folder. The first request of a process deletes the
   * folders and files of other processes there that did not change for an
   * hour (`removeStale`). `<name>.macro-files` keeps the macro facts in both
   * cases.
   */
  public static function prepare(descriptorPath: String, wanted: Bool): Void {
    read = null;
    seconds = 0.0;
    newMacroStateModules = 0;
    files = new Map();
    macroFunctions = new Map();
    holdersMadeBy = new Map();
    typeNames = new Map();
    folder = null;
    owned = false;
    macroFolder = null;
    macroShared = false;
    final parent = '$descriptorPath.haxe-dependencies';
    final key = haxe.crypto.Sha1.encode(descriptorPath).substr(0, 16);
    final nameVariable = VARIABLE_PREFIX + key;
    var name = Sys.getEnv(nameVariable);
    if (name == null || name.length == 0) {
      name = randomName();
      Sys.putEnv(nameVariable, name);
      removeStale(parent);
    }
    factsFile = '$parent/$name.macro-files';
    final scope = descriptorPath + '\n' + Sys.getCwd() + '\n' + factsFile;
    if (cacheScope != scope) {
      cacheScope = scope;
      noted = new Map();
      macroFiles = null;
      fullPaths = new Map();
      cachedMacroDump = null;
      cachedFullDump = null;
      cachedModuleDump = null;
      epochSignatures = new Map();
      cachedFullCollect = null;
    }
    // The first macro state of the process, or `*` once another one ran.
    var state = macroState;
    if (state == null) {
      state = randomName();
      macroState = state;
    }
    final stateVariable = VARIABLE_PREFIX + 'STATE_' + key;
    final first = Sys.getEnv(stateVariable);
    if (first == null || first.length == 0)
      Sys.putEnv(stateVariable, state);
    else if (first != state && first != '*')
      Sys.putEnv(stateVariable, '*');
    sameMacroState = Sys.getEnv(stateVariable) == state;
    if (Context.defined('dump-path') || Context.defined('dump-dependencies')) {
      if (!wanted)
        return;
      if (!Context.defined('dump-dependencies'))
        Compiler.define('dump-dependencies');
      folder = Context.definedValue('dump-path') ?? 'dump';
      macroFolder = folder;
      return;
    }
    final chosen = '$parent/$name';
    Compiler.define('dump-path', chosen);
    folder = chosen;
    owned = true;
    macroFolder = 'dump';
    macroShared = true;
    removeFiles();
    if (!wanted) {
      folder = null;
      macroFolder = null;
      return;
    }
    Compiler.define('dump-dependencies');
    // Haxe 4.3.7 makes only the folders below `dump-path`, not the folders
    // that the path itself names.
    try
      FileSystem.createDirectory(chosen)
    catch (_:haxe.Exception) {}
  }

  /** Returns a new random name of 16 hexadecimal digits. */
  static function randomName(): String {
    return haxe.crypto.Sha1.encode(Std.string(Sys.time())
      + ':'
      + Std.string(Std.random(0x3FFFFFFF))
      + ':'
      + Std.string(Std.random(0x3FFFFFFF)))
      .substr(0, 16);
  }

  /**
   * Notes the modules of this request with their files, the full paths of
   * their classes and enums, and whether each one has a macro function.
   * `grouped` holds every declaration by module, before dead-code
   * elimination (which can remove a macro function); `moduleFiles` holds
   * each module's file.
   */
  public static function noteModules(grouped: Map<String, Array<Type>>,
      moduleFiles: Map<String, String>): Void {
    final namesByModule = new Map<String, Array<String>>();
    final holders = new Map<String, Int>();
    final macros = new Map<String, Bool>();
    for (module => types in grouped) {
      final names = [];
      for (type in types)
        switch type {
          case TInst(reference, _):
            final cls = reference.get();
            names.push(cls.pack.concat([cls.name]).join('.'));
            final definer = holderDefiner(cls);
            if (definer != null)
              holders.set(definer, (holders.get(definer) ?? 0) + 1);
          case TEnum(reference, _):
            final enm = reference.get();
            names.push(enm.pack.concat([enm.name]).join('.'));
          default:
        }
      namesByModule.set(module, names);
      final epochs = GenerationChangeSet.epochs(module);
      final known = noted.get(module);
      final has = if (known != null && epochs.length > 0
        && known.epochs == epochs) known.macroFunction else {
        final found = hasMacroField(types);
        if (epochs.length > 0)
          noted.set(module, {epochs: epochs, macroFunction: found});
        found;
      }
      macros.set(module, has);
    }
    notePreparedModules(moduleFiles, namesByModule, holders, macros);
  }

  /**
   * Records module facts already extracted during `ModuleRequest.afterSaveSteps`
   * so declarations are not unwrapped a second time.
   */
  public static function notePreparedModules(moduleFiles: Map<String, String>,
      namesByModule: Map<String, Array<String>>, holders: Map<String, Int>,
      macros: Map<String, Bool>): Void {
    files = moduleFiles;
    typeNames = namesByModule;
    holdersMadeBy = holders;
    macroFunctions = macros;
  }

  /**
   * Returns the cached macro-function flag for `module` when its `epochs`
   * match `noted`, or `null` on a cache miss.
   */
  public static function cachedMacroFunction(module: String,
      epochs: String): Null<Bool> {
    if (epochs.length == 0)
      return null;
    final known = noted.get(module);
    return known != null && known.epochs == epochs ? known.macroFunction : null;
  }

  /** Caches the computed macro-function flag for `module` under `epochs`. */
  public static function rememberMacroFunction(module: String, epochs: String,
      hasMacro: Bool): Void {
    if (epochs.length > 0)
      noted.set(module, {epochs: epochs, macroFunction: hasMacro});
  }

  /** Returns true when any static or instance field in `parts` is a macro function. */
  public static function partsHaveMacroField(parts: ModuleFingerprint.ClassParts): Bool {
    for (field in parts.statics)
      if (field.kind.match(FMethod(MethMacro)))
        return true;
    for (field in parts.fields)
      if (field.kind.match(FMethod(MethMacro)))
        return true;
    return false;
  }

  /** Returns true when any static or instance field of `cls` is a macro function. */
  public static function classHasMacroField(cls: ClassType): Bool {
    for (field in cls.statics.get())
      if (field.kind.match(FMethod(MethMacro)))
        return true;
    for (field in cls.fields.get())
      if (field.kind.match(FMethod(MethMacro)))
        return true;
    return false;
  }

  /** Segments of `genes.ts.Imports.HOLDER_PACKAGE`, split once for zero-allocation matching. */
  static final HOLDER_PACKAGE_PARTS = genes.ts.Imports.HOLDER_PACKAGE.split('.');

  /**
   * Returns the module whose typing made the `genes.ts.Imports` holder
   * `cls` (`@:genes.importDefiner("app.ui.Card")`), or `null` for any other
   * class, or a holder whose metadata cannot be read. Only a class of the
   * package `genes.ts.imports` counts, where `Imports.hx` defines its
   * holders: the same metadata written on another class (for example a
   * type that a project macro defines with an explicit `moduleDependency`)
   * must not balance its extra entry
   * (`probe9-hand-written-definer-metadata`). `ModuleRequest.holderOf`
   * reads it too, for the holder rule of module requests.
   */
  public static function holderDefiner(cls: ClassType): Null<String> {
    final pack = cls.pack;
    if (pack.length != HOLDER_PACKAGE_PARTS.length)
      return null;
    for (i in 0...pack.length)
      if (pack[i] != HOLDER_PACKAGE_PARTS[i])
        return null;
    final entries = cls.meta.extract(genes.ts.Imports.HOLDER_DEFINER_META);
    if (entries.length != 1)
      return null;
    final params = entries[0].params ?? [];
    return switch params {
      case [{expr: EConst(CString(module, _))}]: module;
      default: null;
    }
  }

  /**
   * Returns true when a class of `types` (also an abstract's implementation)
   * has a macro function, such as `public static macro function twice(...)`.
   */
  static function hasMacroField(types: Array<Type>): Bool {
    function inClass(cls: ClassType): Bool {
      for (field in cls.statics.get().concat(cls.fields.get()))
        if (field.kind.match(FMethod(MethMacro)))
          return true;
      return false;
    }
    for (type in types)
      switch type {
        case TInst(reference, _):
          if (inClass(reference.get()))
            return true;
        case TAbstract(reference, _):
          final impl = reference.get().impl;
          if (impl != null && inClass(impl.get()))
            return true;
        default:
      }
    return false;
  }

  /**
   * Returns Haxe's dependencies of this request that count (see the class
   * comment), by module, each list sorted, and, by module, the listed
   * modules with a macro function (`HaxeDependencyEdges`). `only` limits
   * both to one module: a module request needs only the requested module,
   * and Genes then reads only that module's entry of the program's list.
   * Empty when Haxe wrote no list (the request did not generate, or the file
   * cannot be read). Reads the files once per request, in the generator,
   * after Haxe wrote them, and deletes the files that Genes owns.
   *
   * Example: `edges.get("genes.ts.Json")` holds `"genes.ts.JsonCodec"`.
   */
  public static function edges(only: Null<String>,
      ?extra: Array<String>): HaxeDependencyEdges {
    final known = read;
    if (known != null)
      return known;
    final endMeasure = RequestMeasure.open('genes.module.dependency-list');
    final started = haxe.Timer.stamp();
    final base = folder;
    final macroBase = macroFolder;
    final mainBytes = base == null ? null : readBytes(Path.join([base, 'js', 'dependencies.dump']));
    final macroBytes = macroBase == null ? null : readBytes(Path.join([macroBase, 'macro', 'dependencies.dump']));
    if (base != null && macroBase != null)
      removeFiles();
    final result: HaxeDependencyEdges = {
      edges: new Map(),
      macroModules: new Map(),
      macroFiles: new Map(),
      hasMacroList: macroBytes != null
    };
    read = result;
    if (mainBytes != null)
      collect(result, mainBytes, macroBytes, only, extra);
    seconds += haxe.Timer.stamp() - started;
    endMeasure();
    return result;
  }

  /** Returns the text of `file`, or `null` when it cannot be read. */
  static function readText(file: String): Null<String> {
    return try File.getContent(file) catch (_:haxe.Exception) null;
  }

  /** Returns the raw bytes of `file`, or `null` when it cannot be read. */
  static function readBytes(file: String): Null<Bytes> {
    return try File.getBytes(file) catch (_:haxe.Exception) null;
  }

  /** Returns `Context.signature(raw)` using a persistent digest cache. */
  static function epochSignature(raw: String): String {
    final known = epochSignatures.get(raw);
    if (known != null)
      return known;
    final computed = Context.signature(raw);
    epochSignatures.set(raw, computed);
    return computed;
  }

  static inline function cleanPath(path: String, windows: Bool): String {
    return windows
      && path.indexOf('\\') >= 0 ? path.split('\\').join('/') : path;
  }

  /**
   * Finds the first byte offset where `left` and `right` differ, scanning in
   * 64 KB chunks so identical spans run inside native `Bytes.compare`.
   */
  static function firstDiffByte(left: Bytes, right: Bytes): Int {
    final limit = left.length < right.length ? left.length : right.length;
    var pos = 0;
    while (pos < limit) {
      final n = limit - pos < DIFF_CHUNK_BYTES ? limit - pos : DIFF_CHUNK_BYTES;
      if (left.sub(pos, n).compare(right.sub(pos, n)) != 0) {
        for (i in 0...n)
          if (left.get(pos + i) != right.get(pos + i))
            return pos + i;
      }
      pos += n;
    }
    return limit;
  }

  /**
   * Finds how many trailing bytes `left` and `right` share after `prefixBytes`,
   * scanning backwards in 64 KB chunks.
   */
  static function commonSuffixBytes(left: Bytes, right: Bytes,
      prefixBytes: Int): Int {
    final leftRem = left.length - prefixBytes;
    final rightRem = right.length - prefixBytes;
    final maxSuffix = leftRem < rightRem ? leftRem : rightRem;
    var matched = 0;
    while (matched < maxSuffix) {
      final n = maxSuffix
        - matched < DIFF_CHUNK_BYTES ? maxSuffix - matched : DIFF_CHUNK_BYTES;
      final leftOff = left.length - matched - n;
      final rightOff = right.length - matched - n;
      if (left.sub(leftOff, n).compare(right.sub(rightOff, n)) != 0) {
        var i = n - 1;
        while (i >= 0 && left.get(leftOff + i) == right.get(rightOff + i)) {
          matched++;
          i--;
        }
        return matched;
      }
      matched += n;
    }
    return matched;
  }

  /** Parses deduplicated `\t` dependency lines from a raw block body string. */
  static function parseBodyLineCounts(body: String,
      windows: Bool): Array<CountedLine> {
    final counts = new Map<String, Int>();
    final order: Array<String> = [];
    var at = 0;
    final length = body.length;
    while (at < length) {
      final next = body.indexOf('\n', at);
      final stop = next < 0 ? length : next;
      var end = stop;
      if (end > at && StringTools.fastCodeAt(body, end - 1) == '\r'.code)
        end--;
      if (end > at) {
        if (StringTools.fastCodeAt(body, at) == '\t'.code) {
          final line = cleanPath(body.substring(at + 1, end), windows);
          final prev = counts.get(line);
          if (prev == null) {
            counts.set(line, 1);
            order.push(line);
          } else {
            counts.set(line, prev + 1);
          }
        } else {
          // A non-empty non-`\t` line ends the active block (`scan` sets `lines = null`).
          break;
        }
      }
      at = stop + 1;
    }
    return [for (line in order) {line: line, count: counts.get(line) ?? 1}];
  }

  /** Parses deduplicated dependency lines for one block slice `[start, end)` in `bytes`. */
  static function parseBlockLinesFromBytes(bytes: Bytes, start: Int, end: Int,
      windows: Bool): Array<CountedLine> {
    if (end <= start)
      return [];
    final text = bytes.getString(start, end - start);
    final firstNl = text.indexOf('\n');
    if (firstNl < 0 || firstNl + 1 >= text.length)
      return [];
    return parseBodyLineCounts(text.substring(firstNl + 1), windows);
  }

  /**
   * Parses deduplicated dependency lines for one `ScannedBlock` from raw dump
   * `bytes`. Exposed for `HaxeDependenciesProbe` parity checks of the
   * header-only (`withLines == false`) module-request path.
   */
  public static function parseBlockLines(bytes: Bytes, block: ScannedBlock,
      windows: Bool): Array<CountedLine> {
    return parseBlockLinesFromBytes(bytes, block.start, block.end, windows);
  }

  /**
   * Scans byte range `[sliceStart, sliceStart + sliceLen)` into `ScannedBlock`
   * entries. Each block's `[start, end)` starts at its `<file>:` header and
   * extends to the next header (or `sliceStart + sliceLen`); any intervening
   * non-empty non-`\t` line stops line collection inside `parseBodyLineCounts`
   * and `scanBlocksGeneral`.
   *
   * Uses a single native `String.split(':\n')` pass on header-only ASCII Unix
   * dumps (skipping all `\t` lines inside OCaml) and falls back to exact
   * line-by-line byte offset scanning when `withLines`, Windows (`\r\n` / `\`),
   * or non-ASCII UTF-8 bytes are present.
   */
  static function scanBlocksSlice(bytes: Bytes, sliceStart: Int,
      sliceLen: Int, windows: Bool, withLines: Bool): Array<ScannedBlock> {
    if (sliceLen <= 0)
      return [];
    final text = sliceStart == 0
      && sliceLen == bytes.length ? bytes.toString() : bytes.getString(sliceStart,
        sliceLen);
    final ascii = text.length == sliceLen;
    if (!windows && ascii && !withLines && text.indexOf('\r') < 0)
      return scanBlocksAsciiUnix(text, sliceStart);
    return scanBlocksGeneral(text, sliceStart, sliceLen, ascii, windows,
      withLines);
  }

  /**
   * Fast ASCII Unix header-only block scanner built on one native
   * `text.split(':\n')` call. Handles `\t` lines that happen to end with `:`,
   * empty lines, non-header lines, and a final header at EOF without `\n`.
   */
  static function scanBlocksAsciiUnix(text: String,
      sliceStart: Int): Array<ScannedBlock> {
    final blocks: Array<ScannedBlock> = [];
    final parts = text.split(':\n');
    final sliceEnd = sliceStart + text.length;
    if (parts.length == 1) {
      // No `:\n` in the slice; check for a single trailing header without `\n`.
      return scanBlocksGeneral(text, sliceStart, text.length, true, false,
        false);
    }
    // Walk `parts`, merging any split caused by a `\t...:\n` dependency line.
    var activeFile: Null<String> = null;
    var activeStart = sliceStart;
    var cursor = sliceStart;

    inline function emitActive(endByte: Int): Void {
      final file = activeFile;
      if (file == null)
        return;
      blocks.push({
        file: file,
        start: activeStart,
        end: endByte,
        lineCounts: null
      });
    }

    // First segment before the first `:\n`: extract the candidate header on its last line.
    final p0 = parts[0];
    final p0Nl = p0.lastIndexOf('\n');
    final firstHeaderOffset = p0Nl < 0 ? 0 : p0Nl + 1;
    final firstCandidate = p0Nl < 0 ? p0 : p0.substring(p0Nl + 1);
    cursor = sliceStart + p0.length + 2;
    if (firstCandidate.length == 0
      || StringTools.fastCodeAt(firstCandidate, 0) != '\t'.code) {
      activeFile = firstCandidate;
      activeStart = sliceStart + firstHeaderOffset;
    }

    final last = parts.length - 1;
    for (i in 1...parts.length) {
      final chunk = parts[i];
      final chunkStart = cursor;
      final chunkEnd = chunkStart + chunk.length;
      if (i < last) {
        final nl = chunk.lastIndexOf('\n');
        final candidateStartInChunk = nl < 0 ? 0 : nl + 1;
        final candidate = nl < 0 ? chunk : chunk.substring(candidateStartInChunk);
        if (candidate.length == 0
          || StringTools.fastCodeAt(candidate, 0) != '\t'.code) {
          final nextHeaderStart = chunkStart + candidateStartInChunk;
          emitActive(nextHeaderStart);
          activeFile = candidate;
          activeStart = nextHeaderStart;
        }
        // Else `candidate` started with `\t` (a dependency line ending in `:`);
        // leave `activeFile` open.
        cursor = chunkEnd + 2;
      } else {
        // Final chunk after the last `:\n`: check if a trailing header without `\n`
        // appears on its last line (e.g., `A.hx:\n\tB.hx\nC.hx:`).
        final lastNl = chunk.lastIndexOf('\n');
        final tailStartInChunk = lastNl < 0 ? 0 : lastNl + 1;
        final tailLen = chunk.length - tailStartInChunk;
        if (tailLen >= 1
          && StringTools.fastCodeAt(chunk, tailStartInChunk) != '\t'.code
          && StringTools.fastCodeAt(chunk, chunk.length - 1) == ':'.code) {
          final nextHeaderStart = chunkStart + tailStartInChunk;
          emitActive(nextHeaderStart);
          activeFile = chunk.substring(tailStartInChunk, chunk.length - 1);
          activeStart = nextHeaderStart;
          emitActive(sliceEnd);
        } else {
          emitActive(sliceEnd);
        }
      }
    }
    return blocks;
  }

  /** Exact line-by-line block scanner supporting Windows (`\r\n`, `\`) and UTF-8. */
  static function scanBlocksGeneral(text: String, sliceStart: Int,
      sliceLen: Int, ascii: Bool, windows: Bool,
      withLines: Bool): Array<ScannedBlock> {
    final blocks: Array<ScannedBlock> = [];
    final sliceEnd = sliceStart + sliceLen;
    var activeFile: Null<String> = null;
    var activeStart = sliceStart;
    var activeCounts: Null<Map<String, Int>> = null;
    var activeOrder: Null<Array<String>> = null;
    var collecting = false;

    inline function emitActive(endByte: Int): Void {
      final file = activeFile;
      if (file == null)
        return;
      final counts = activeCounts;
      final order = activeOrder;
      final lineCounts = if (!withLines) null else if (counts == null
        || order == null) [] else [
        for (line in order)
          {line: line, count: counts.get(line) ?? 1}
      ];
      blocks.push({
        file: file,
        start: activeStart,
        end: endByte,
        lineCounts: lineCounts
      });
    }

    var at = 0;
    var bytePos = sliceStart;
    final length = text.length;
    while (at < length) {
      final next = text.indexOf('\n', at);
      final stop = next < 0 ? length : next;
      final lineByteStart = bytePos;
      final nextAt = stop + 1;
      if (ascii) {
        bytePos = sliceStart + (next < 0 ? length : nextAt);
      } else {
        final rawLine = next < 0 ? text.substring(at,
          length) : text.substring(at, nextAt);
        bytePos += Bytes.ofString(rawLine).length;
      }
      var end = stop;
      if (end > at && StringTools.fastCodeAt(text, end - 1) == '\r'.code)
        end--;
      if (end > at) {
        if (StringTools.fastCodeAt(text, at) == '\t'.code) {
          if (collecting
            && withLines
            && activeCounts != null
            && activeOrder != null) {
            final line = cleanPath(text.substring(at + 1, end), windows);
            final prev = activeCounts.get(line);
            if (prev == null) {
              activeCounts.set(line, 1);
              activeOrder.push(line);
            } else {
              activeCounts.set(line, prev + 1);
            }
          }
        } else if (StringTools.fastCodeAt(text, end - 1) == ':'.code) {
          final file = cleanPath(text.substring(at, end - 1), windows);
          emitActive(lineByteStart);
          activeFile = file;
          activeStart = lineByteStart;
          if (withLines) {
            activeCounts = new Map();
            activeOrder = [];
          } else {
            activeCounts = null;
            activeOrder = null;
          }
          collecting = true;
        } else {
          collecting = false;
        }
      }
      at = nextAt;
    }
    emitActive(sliceEnd);
    return blocks;
  }

  /**
   * Builds or incrementally updates an `IndexedDump` from raw `bytes`.
   *
   * - Byte-identical dumps return `prev` directly in O(N) native `Bytes.compare`
   *   with zero allocations.
   * - Partially changed dumps locate unchanged prefix and suffix blocks via
   *   chunked byte diffs and reparse only the changed middle byte span,
   *   guaranteeing identical entries and block lines to a full scan from scratch.
   */
  public static function updateIndexedDump(prev: Null<IndexedDump>,
      bytes: Bytes, windows: Bool, withLines: Bool): IndexedDump {
    if (prev != null && prev.windows == windows && prev.withLines == withLines) {
      if (prev.bytes.length == bytes.length && prev.bytes.compare(bytes) == 0)
        return prev;
      final prevBlocks = prev.blocks;
      final n = prevBlocks.length;
      if (n > 0 && bytes.length > 0) {
        final diff = firstDiffByte(prev.bytes, bytes);
        // Strict `<` guarantees byte `prevBlocks[pCount - 1].end` itself is
        // unchanged in `bytes`, so `bytes` cannot have appended a `\t` line
        // or blank-line continuation to `prevBlocks[pCount - 1]`.
        var lo = 0;
        var hi = n;
        while (lo < hi) {
          final mid = (lo + hi + 1) >> 1;
          if (prevBlocks[mid - 1].end < diff)
            lo = mid;
          else
            hi = mid - 1;
        }
        var pCount = lo;
        while (pCount > 0) {
          final bEnd = prevBlocks[pCount - 1].end;
          if (bEnd > 0 && bytes.get(bEnd - 1) == '\n'.code)
            break;
          pCount--;
        }
        final midStart = pCount > 0 ? prevBlocks[pCount - 1].end : 0;
        final suffixBytes = commonSuffixBytes(prev.bytes, bytes, midStart);
        final minPrevStart = prev.bytes.length - suffixBytes;
        final delta = bytes.length - prev.bytes.length;
        // Binary search smallest suffix index >= pCount with start >= minPrevStart.
        var sLo = pCount;
        var sHi = n;
        while (sLo < sHi) {
          final mid = (sLo + sHi) >> 1;
          if (prevBlocks[mid].start >= minPrevStart)
            sHi = mid;
          else
            sLo = mid + 1;
        }
        var suffixIdx = sLo;
        // Suffix start must sit on a true line boundary in `bytes` so the
        // preceding middle slice cannot merge into the suffix header line.
        while (suffixIdx < n) {
          final startCur = prevBlocks[suffixIdx].start + delta;
          if (startCur >= midStart
            && (startCur == 0 || bytes.get(startCur - 1) == '\n'.code))
            break;
          suffixIdx++;
        }
        final sCount = n - suffixIdx;
        if (pCount > 0 || sCount > 0) {
          final midEndPrev = sCount > 0 ? prevBlocks[suffixIdx].start : prev.bytes.length;
          final midEndCur = midEndPrev + delta;
          final reparsed = scanBlocksSlice(bytes, midStart,
            midEndCur - midStart, windows, withLines);
          final blocks: Array<ScannedBlock> = [];
          for (i in 0...pCount)
            blocks.push(prevBlocks[i]);
          for (block in reparsed)
            blocks.push(block);
          if (delta == 0) {
            for (i in suffixIdx...n)
              blocks.push(prevBlocks[i]);
          } else {
            for (i in suffixIdx...n) {
              final b = prevBlocks[i];
              blocks.push({
                file: b.file,
                start: b.start + delta,
                end: b.end + delta,
                lineCounts: b.lineCounts
              });
            }
          }
          final entries = prev.entries.copy();
          for (i in pCount...suffixIdx) {
            final removedFile = prevBlocks[i].file;
            final left = (entries.get(removedFile) ?? 0) - 1;
            if (left <= 0)
              entries.remove(removedFile);
            else
              entries.set(removedFile, left);
          }
          for (block in reparsed)
            entries.set(block.file, (entries.get(block.file) ?? 0) + 1);
          return {
            bytes: bytes,
            windows: windows,
            withLines: withLines,
            blocks: blocks,
            entries: entries
          };
        }
      }
    }
    final blocks = scanBlocksSlice(bytes, 0, bytes.length, windows, withLines);
    final entries = new Map<String, Int>();
    for (block in blocks)
      entries.set(block.file, (entries.get(block.file) ?? 0) + 1);
    return {
      bytes: bytes,
      windows: windows,
      withLines: withLines,
      blocks: blocks,
      entries: entries
    };
  }

  /**
   * Scans `bytes` from scratch into an `IndexedDump`. Exposed for
   * `HaxeDependenciesProbe` parity checks against `scan`.
   */
  public static function scanBytes(bytes: Bytes, windows: Bool,
      withLines: Bool): IndexedDump {
    return updateIndexedDump(null, bytes, windows, withLines);
  }

  /**
   * One pass over a dependency list: how often each file is an entry (a
   * line `<file>:`), and, when `wanted` is not `null`, the lines of the
   * entries whose file is in `wanted`. It allocates one string per entry
   * line and per kept line, and none for the other lines.
   *
   * `windows`: Haxe writes the list in text mode, so on Windows each line
   * ends with `\r\n` and a path uses `\`. The `\r` is dropped on every
   * system, and on Windows each `\` becomes `/`, the separator of
   * `fullPath`. Example: `C:\app\src\mr\A.hx:\r\n` gives the entry
   * `C:/app/src/mr/A.hx`. A file that still differs from `fullPath` (for
   * example a drive letter in another case) gives no edge, which can only
   * refuse a preview. `HaxeDependenciesProbe` checks both forms.
   */
  public static function scan(text: String, wanted: Null<Map<String, Bool>>,
      windows: Bool): {
    entries: Map<String, Int>,
    blocks: Array<{file: String, lines: Array<String>}>
  } {
    function clean(path: String): String {
      return windows
        && path.indexOf('\\') >= 0 ? path.split('\\').join('/') : path;
    }
    final entries = new Map<String, Int>();
    final blocks = [];
    var lines: Null<Array<String>> = null;
    var at = 0;
    final length = text.length;
    while (at < length) {
      final next = text.indexOf('\n', at);
      final stop = next < 0 ? length : next;
      var end = stop;
      if (end > at && StringTools.fastCodeAt(text, end - 1) == '\r'.code)
        end--;
      if (end > at) {
        if (StringTools.fastCodeAt(text, at) == '\t'.code) {
          if (lines != null)
            lines.push(clean(text.substring(at + 1, end)));
        } else if (StringTools.fastCodeAt(text, end - 1) == ':'.code) {
          final file = clean(text.substring(at, end - 1));
          entries.set(file, (entries.get(file) ?? 0) + 1);
          lines = null;
          if (wanted == null || wanted.exists(file)) {
            final kept = [];
            blocks.push({file: file, lines: kept});
            lines = kept;
          }
        } else {
          lines = null;
        }
      }
      at = stop + 1;
    }
    return {entries: entries, blocks: blocks};
  }

  static function sameBlockLineCounts(left: Array<ScannedBlock>,
      right: Array<ScannedBlock>): Bool {
    if (left.length != right.length)
      return false;
    for (i in 0...left.length)
      if (left[i].lineCounts != right[i].lineCounts)
        return false;
    return true;
  }

  /**
   * Fills `result` from the program's list `mainBytes` and the macro context's
   * list `macroBytes` (`null` when it cannot be read), for `only` or for
   * every module (see `edges`).
   */
  static function collect(result: HaxeDependencyEdges, mainBytes: Bytes,
      macroBytes: Null<Bytes>, only: Null<String>,
      ?extra: Array<String>): Void {
    // The module of each file: exactly one module of the program, outside
    // the standard library, whose path the file ends with. A module of
    // Haxe's standard library is left out: Haxe adds some of them to
    // whichever class it is typing at the time (`haxe.Exception` in
    // `exceptions.ml`), so such a line depends on the order of a request,
    // and dead-code elimination, not loading, decides whether such a module
    // has a file.
    final byFile = new Map<String, String>();
    final shared = new Map<String, Bool>();
    for (module => source in files) {
      final full = fullPath(source);
      if (DceStdUses.isStdPath(full)
        || !StringTools.endsWith(full,
          '/' + module.split('.').join('/') + '.hx'))
        continue;
      if (byFile.exists(full))
        shared.set(full, true);
      byFile.set(full, module);
    }
    for (full in shared.keys())
      byFile.remove(full);
    // The files that were modules of Haxe's macro context in this request,
    // or `null` when the macro list cannot be read (then no fact of this
    // request is known).
    final macroWithinCap = macroBytes == null
      || macroBytes.length <= MAX_CACHED_BYTES;
    final macroIndexed = macroBytes == null ? null : updateIndexedDump(cachedMacroDump,
      macroBytes, WINDOWS, false);
    if (macroIndexed != null && macroWithinCap)
      cachedMacroDump = macroIndexed;
    else
      cachedMacroDump = null;
    if (!macroWithinCap)
      cachedFullCollect = null;
    final macroKeys = macroIndexed == null ? null : macroIndexed.entries;
    final loadedInMacro = new Map<String, Bool>();
    function macroModule(keys: Map<String, Int>, file: String): Bool {
      if (keys.exists(file))
        return true;
      final module = byFile.get(file);
      if (module == null)
        return true;
      final known = loadedInMacro.get(module);
      if (known != null)
        return known;
      var found = false;
      for (name in typeNames.get(module) ?? [])
        if (Type.resolveClass(name) != null || Type.resolveEnum(name) != null)
          found = true;
      loadedInMacro.set(module, found);
      return found;
    }
    final retyped = new Map<String, Bool>();
    for (module in GenerationChangeSet.retypedModules())
      retyped.set(module, true);
    var factsChanged = loadFacts();
    final facts = macroFiles;
    var wanted: Null<Map<String, Bool>> = null;
    if (only != null) {
      wanted = new Map();
      function addWanted(target: String): Void {
        final source = files.get(target);
        final file = source == null ? null : fullPath(source);
        if (file != null && byFile.get(file) == target)
          wanted.set(file, true);
      }
      addWanted(only);
      if (extra != null)
        for (target in extra)
          addWanted(target);
    }
    final isFull = only == null;
    final mainWithinCap = mainBytes.length <= MAX_CACHED_BYTES;
    final prevDump = isFull ? cachedFullDump : cachedModuleDump;
    final indexed = updateIndexedDump(prevDump, mainBytes, WINDOWS, isFull);
    if (mainWithinCap) {
      if (isFull)
        cachedFullDump = indexed;
      else
        cachedModuleDump = indexed;
    } else if (isFull) {
      cachedFullDump = null;
      cachedFullCollect = null;
    } else {
      cachedModuleDump = null;
    }
    final entries = indexed.entries;
    // The blocks of each file, in the order of the list.
    final blocksOfFile = new Map<String, Array<ScannedBlock>>();
    final order: Array<String> = [];
    for (block in indexed.blocks) {
      if (wanted != null && !wanted.exists(block.file))
        continue;
      final known = blocksOfFile.get(block.file);
      if (known == null) {
        blocksOfFile.set(block.file, [block]);
        order.push(block.file);
      } else {
        known.push(block);
      }
    }

    // Full-request incremental result cache: reuse exact per-module output
    // when neither the session, the module's blocks/epochs/facts, nor any
    // referenced file's global table entry changed since the last full request.
    final currentSessionKey = isFull ? GenerationChangeSet.sessionKey() : null;
    final prevCollect = isFull ? cachedFullCollect : null;
    final canReuseFull = isFull
      && mainWithinCap
      && macroWithinCap
      && prevCollect != null
      && currentSessionKey != null
      && prevCollect.sessionKey == currentSessionKey
      && prevCollect.hasMacroList == result.hasMacroList
      && prevCollect.sameMacroState == sameMacroState
      && prevCollect.macroKeys == macroKeys;
    final hasTypes = new Map<String, Bool>();
    final invalidatedModules = new Map<String, Bool>();
    if (isFull) {
      for (file => module in byFile) {
        hasTypes.set(module, (typeNames.get(module) ?? []).length > 0);
        if (macroKeys != null)
          macroModule(macroKeys, file);
      }
      if (canReuseFull && prevCollect != null) {
        final changedGlobalFiles = new Map<String, Bool>();
        function markGlobalChanged(file: String): Void {
          changedGlobalFiles.set(file, true);
        }
        // Check `byFile`, `holdersMadeBy`, `macroFunctions`, `hasTypes`, `loadedInMacro`.
        for (file => module in byFile) {
          final prevModule = prevCollect.byFile.get(file);
          if (prevModule != module
            || (prevCollect.holdersMadeBy.get(module) ?? 0) != (holdersMadeBy.get(module) ?? 0)
              || (prevCollect.macroFunctions.get(module) == true) != (macroFunctions.get(module) == true)
                || (prevCollect.hasTypes.get(module) == true) != (hasTypes.get(module) == true)
                  || (prevCollect.loadedInMacro.get(module) == true) != (loadedInMacro.get(module) == true))
            markGlobalChanged(file);
        }
        for (file in prevCollect.byFile.keys())
          if (!byFile.exists(file))
            markGlobalChanged(file);
        // Check `entries` counts (which can change for any file in the dump).
        for (file => count in entries)
          if ((prevCollect.entries.get(file) ?? 0) != count)
            markGlobalChanged(file);
        for (file in prevCollect.entries.keys())
          if (!entries.exists(file))
            markGlobalChanged(file);
        for (file in changedGlobalFiles.keys()) {
          final dependents = prevCollect.dependentsOfFile.get(file);
          if (dependents != null)
            for (depMod in dependents)
              invalidatedModules.set(depMod, true);
        }
      }
    }

    final recordFullCache = isFull
      && mainWithinCap
      && macroWithinCap
      && currentSessionKey != null;
    final nextFullModules = recordFullCache ? new Map<String,
      CachedFullModule>() : null;
    final nextDependents = recordFullCache ? new Map<String,
      Array<String>>() : null;
    final nextEpochSigs = isFull ? new Map<String, String>() : null;

    inline function recordDependent(depFile: String, module: String): Void {
      if (nextDependents == null)
        return;
      final list = nextDependents.get(depFile);
      if (list == null)
        nextDependents.set(depFile, [module]);
      else
        list.push(module);
    }

    for (file in order) {
      final module = byFile.get(file);
      final blocks = blocksOfFile.get(file);
      if (module == null || blocks == null)
        continue;
      final rawEpochs = GenerationChangeSet.epochs(module);
      final entryCount = entries.get(file) ?? 0;
      final holderCount = holdersMadeBy.get(module) ?? 0;
      final factRef = facts == null ? null : facts.get(module);

      if (canReuseFull
        && prevCollect != null
        && !retyped.exists(module)
        && !invalidatedModules.exists(module)) {
        final cached = prevCollect.modules.get(module);
        if (cached != null
          && cached.file == file
          && cached.rawEpochs == rawEpochs
          && cached.entryCount == entryCount
          && cached.holderCount == holderCount
          && cached.factRef == factRef
          && sameBlockLineCounts(cached.blocks, blocks)) {
          if (cached.edges != null)
            result.edges.set(module, cached.edges.copy());
          if (cached.macroModules != null)
            result.macroModules.set(module, cached.macroModules.copy());
          if (cached.macroFiles != null)
            result.macroFiles.set(module, cached.macroFiles.copy());
          if (nextEpochSigs != null) {
            final sig = epochSignatures.get(rawEpochs);
            if (sig != null)
              nextEpochSigs.set(rawEpochs, sig);
          }
          if (nextFullModules != null) {
            nextFullModules.set(module, cached);
            final seenDeps = new Map<String, Bool>();
            for (block in blocks) {
              final lc = block.lineCounts;
              if (lc != null)
                for (item in lc)
                  if (!seenDeps.exists(item.line)) {
                    seenDeps.set(item.line, true);
                    recordDependent(item.line, module);
                  }
            }
          }
          continue;
        }
      }

      // Decode block lines on demand for module requests (`withLines == false`);
      // full requests already carry deduplicated `lineCounts` on each block.
      final blockLineLists: Array<Array<CountedLine>> = [
        for (block in blocks) {
          final existing = block.lineCounts;
          existing != null ? existing : parseBlockLinesFromBytes(mainBytes,
            block.start, block.end, WINDOWS);
        }
      ];

      final macroSet = new Map<String, Bool>();
      final macroFileSet = new Map<String, Bool>();
      var hasMacroSet = false;
      var hasMacroFileSet = false;
      final seenDeps = nextDependents != null ? new Map<String, Bool>() : null;

      // `macroModules` feeds `opaque-macro` refusals rather than
      // `module-may-leave` reachability, so dropping lines from a file that
      // appears more than once would hide a project macro call and accept a
      // stale preview (review of #274: `probe8b-multi-entry-opaque-macro`).
      // Merge every block of `file` and keep every listed dependency with a
      // macro function regardless of caller or callee entry count.
      for (lineList in blockLineLists) {
        for (item in lineList) {
          final line = item.line;
          if (seenDeps != null && !seenDeps.exists(line)) {
            seenDeps.set(line, true);
            recordDependent(line, module);
          }
          final isImportHx = line == 'import.hx'
            || StringTools.endsWith(line, '/import.hx');
          final isMacroFile = macroKeys != null
            && line != file
            && !isImportHx
            && (macroKeys.exists(line)
              || (byFile.exists(line) && macroModule(macroKeys, line))
              || (!byFile.exists(line) && !DceStdUses.isStdPath(line)
                && StringTools.endsWith(line, '.hx')));
          if (isMacroFile) {
            macroFileSet.set(line, true);
            hasMacroFileSet = true;
          }
          final dependency = byFile.get(line);
          if (dependency == null || dependency == module
            || macroFunctions.get(dependency) != true)
            continue;
          macroSet.set(dependency, true);
          hasMacroSet = true;
        }
      }

      var moduleMacroMods: Null<Array<String>> = null;
      if (hasMacroSet) {
        final macros = [for (dependency in macroSet.keys()) dependency];
        macros.sort(compareStrings);
        result.macroModules.set(module, macros);
        moduleMacroMods = macros;
      }
      var moduleMacroFiles: Null<Array<String>> = null;
      if (hasMacroFileSet) {
        final list = [for (path in macroFileSet.keys()) path];
        list.sort(compareStrings);
        result.macroFiles.set(module, list);
        moduleMacroFiles = list;
      }

      // A file that is an entry more than once also names other modules: a
      // type that a macro defined with that file (`Context.defineType` takes
      // the file of the module being typed, or of the module that its
      // `moduleDependency` names), or a module that
      // `registerModuleDependency` made (`$DEP`). For `edges`, `facts`, and
      // `newMacroStateModules`, the blocks count only when every other entry
      // is a `genes.ts.Imports` holder that `module`'s typing made
      // (genes-f8vc.14.41).
      var moduleEdges: Null<Array<String>> = null;
      if (entryCount == blocks.length && entryCount == 1 + holderCount) {
        // `counts` holds the most times that one block lists a line: "listed
        // twice" means twice for one module (a macro module and the module
        // itself), never once in each of two blocks.
        final counts = new Map<String, Int>();
        if (blockLineLists.length == 1) {
          for (item in blockLineLists[0])
            if (byFile.exists(item.line))
              counts.set(item.line, item.count);
        } else {
          for (lineList in blockLineLists) {
            for (item in lineList)
              if (byFile.exists(item.line)
                && item.count > (counts.get(item.line) ?? 0))
                counts.set(item.line, item.count);
          }
        }
        // The macro fact of `module` (see the class comment): this request's
        // when Haxe typed it now, the macro list was read and every request of
        // the process ran in this macro state; else the kept fact for its
        // epochs; else unknown (`null`).
        final epochs = epochSignature(rawEpochs);
        if (nextEpochSigs != null)
          nextEpochSigs.set(rawEpochs, epochs);
        var suspects: Null<Map<String, Bool>> = null;
        if (retyped.exists(module)) {
          if (macroKeys != null && sameMacroState) {
            final found = [
              for (line in counts.keys())
                if (macroModule(macroKeys, line)) line
            ];
            found.sort(compareStrings);
            suspects = [for (line in found) line => true];
            if (facts != null) {
              facts.set(module, {epochs: epochs, files: found});
              factsChanged = true;
            }
          } else {
            if (macroKeys != null && !sameMacroState)
              newMacroStateModules++;
            if (facts != null && facts.exists(module)) {
              facts.remove(module);
              factsChanged = true;
            }
          }
        } else if (facts != null) {
          final kept = facts.get(module);
          if (kept != null && kept.epochs == epochs)
            suspects = [for (line in kept.files) line => true];
        }
        final found: Array<String> = [];
        for (line => count in counts) {
          final dependency = byFile.get(line);
          if (dependency == null || dependency == module)
            continue;
          final listed = entries.get(line) ?? 0;
          if (listed != 1 && listed != 1 + (holdersMadeBy.get(dependency) ?? 0))
            continue;
          if (macroFunctions.get(dependency) == true) {
            if (count >= 2)
              found.push(dependency);
          } else if (suspects != null && !suspects.exists(line)
            && (typeNames.get(dependency) ?? []).length > 0) {
            found.push(dependency);
          }
        }
        found.sort(compareStrings);
        result.edges.set(module, found);
        moduleEdges = found;
      }

      if (nextFullModules != null) {
        nextFullModules.set(module, {
          file: file,
          blocks: blocks,
          rawEpochs: rawEpochs,
          factRef: facts == null ? null : facts.get(module),
          entryCount: entryCount,
          holderCount: holderCount,
          edges: moduleEdges == null ? null : moduleEdges.copy(),
          macroModules: moduleMacroMods == null ? null : moduleMacroMods.copy(),
          macroFiles: moduleMacroFiles == null ? null : moduleMacroFiles.copy()
        });
      }
    }
    // Forget the facts of modules that are no longer in the program.
    if (isFull && facts != null)
      for (module in [for (key in facts.keys()) key])
        if (!files.exists(module)) {
          facts.remove(module);
          factsChanged = true;
        }
    if (factsChanged)
      storeFacts();
    if (isFull) {
      if (nextEpochSigs != null)
        epochSignatures = nextEpochSigs;
      if (recordFullCache
        && nextFullModules != null
        && nextDependents != null
        && currentSessionKey != null) {
        cachedFullCollect = {
          sessionKey: currentSessionKey,
          hasMacroList: result.hasMacroList,
          sameMacroState: sameMacroState,
          macroKeys: macroKeys,
          byFile: byFile,
          entries: entries,
          holdersMadeBy: holdersMadeBy,
          macroFunctions: macroFunctions,
          hasTypes: hasTypes,
          loadedInMacro: loadedInMacro,
          modules: nextFullModules,
          dependentsOfFile: nextDependents
        };
      } else {
        cachedFullCollect = null;
      }
    }
  }

  /**
   * Reads `macroFiles` from this process's file when this macro state of
   * Genes has none yet. Returns true when Genes keeps a file and could not
   * read it, so that the next write makes it again.
   */
  static function loadFacts(): Bool {
    if (macroFiles != null)
      return false;
    final loaded = new Map<String, {epochs: String, files: Array<String>}>();
    macroFiles = loaded;
    final file = factsFile;
    final text = file == null ? null : readText(file);
    if (text == null)
      return file != null;
    for (line in text.split('\n')) {
      final parts = line.split('\t');
      if (parts.length >= 2)
        loaded.set(parts[0], {epochs: parts[1], files: parts.slice(2)});
    }
    return false;
  }

  /**
   * Writes `macroFiles` to this process's file: a new file, then a rename,
   * so a reader never sees part of it. When it cannot be written, the older
   * file is deleted, so a new macro state never reads facts that are no
   * longer true (it then counts no line that needs them).
   */
  static function storeFacts(): Void {
    final file = factsFile;
    final facts = macroFiles;
    if (file == null || facts == null)
      return;
    final keys = [for (key in facts.keys()) key];
    keys.sort(compareStrings);
    final buffer = new StringBuf();
    for (module in keys) {
      final entry = facts.get(module);
      if (entry != null)
        buffer.add([module, entry.epochs].concat(entry.files).join('\t')
          + '\n');
    }
    final temporary = '$file.tmp';
    try {
      FileSystem.createDirectory(Path.directory(file));
      File.saveContent(temporary, buffer.toString());
      FileSystem.rename(temporary, file);
    } catch (_:haxe.Exception) {
      try {
        if (FileSystem.exists(file))
          FileSystem.deleteFile(file);
      } catch (_:haxe.Exception) {}
    }
  }

  /**
   * Returns true when `module` has a macro function (see `noteModules`).
   * `ModuleRequest` asks it for a dependency that only Haxe's list names,
   * to know whether that module is a project macro module.
   */
  public static function hasMacroFunction(module: String): Bool {
    return macroFunctions.get(module) == true;
  }

  /**
   * Returns `file` as Haxe 4.3.7 writes it in the list (`Path.get_full_path`
   * on Unix): absolute, with `.` and `..` resolved, symbolic links kept.
   * Kept between requests by the text of `file`: the working folder is
   * part of the session key, so the same text names the same path.
   */
  static function fullPath(file: String): String {
    final known = fullPaths.get(file);
    if (known != null)
      return known;
    final full = PathUtil.normalize(FileSystem.absolutePath(file));
    fullPaths.set(file, full);
    return full;
  }

  /**
   * Deletes the files that Genes owns: its own dump folder of the program's
   * list (the files and the folders), and, without a session `dump-path`,
   * the two files of the shared `dump/macro` of the working folder, whose
   * folders stay, so another process that writes there at the same time
   * never loses a folder. An old list is never read and no large file stays.
   */
  static function removeFiles(): Void {
    final base = folder;
    if (base != null && owned)
      removeDump(base);
    final shared = macroFolder;
    if (shared != null && macroShared)
      for (name in ['dependencies.dump', 'dependants.dump']) {
        final file = Path.join([shared, 'macro', name]);
        try {
          if (FileSystem.exists(file))
            FileSystem.deleteFile(file);
        } catch (_:haxe.Exception) {}
      }
  }

  /**
   * Deletes the two files that Haxe writes into each of the folders `js` and
   * `macro` of Genes' own dump folder `base`, then those folders and `base`,
   * each only when it is empty.
   */
  static function removeDump(base: String): Void {
    for (target in ['js', 'macro']) {
      final dir = Path.join([base, target]);
      for (name in ['dependencies.dump', 'dependants.dump']) {
        final file = Path.join([dir, name]);
        try {
          if (FileSystem.exists(file))
            FileSystem.deleteFile(file);
        } catch (_:haxe.Exception) {}
      }
      try {
        if (FileSystem.exists(dir))
          FileSystem.deleteDirectory(dir);
      } catch (_:haxe.Exception) {}
    }
    try {
      if (FileSystem.exists(base))
        FileSystem.deleteDirectory(base);
    } catch (_:haxe.Exception) {}
  }

  /**
   * Deletes, in `parent`, the dump folders and fact files of other
   * processes that did not change for an hour: a process that stopped
   * between Haxe's write and Genes' read leaves its dump folder, and every
   * process leaves its fact file. A live process makes its dump folder again
   * in each request; if its fact file is deleted, a new macro state of it
   * counts fewer lines, which can only refuse a preview.
   */
  static function removeStale(parent: String): Void {
    final names = try FileSystem.readDirectory(parent) catch (_:haxe.Exception)
      [];
    final now = Date.now().getTime();
    for (name in names) {
      final entry = Path.join([parent, name]);
      try {
        if (now - FileSystem.stat(entry).mtime.getTime() < STALE_SECONDS * 1000)
          continue;
        if (FileSystem.isDirectory(entry))
          removeDump(entry);
        else
          FileSystem.deleteFile(entry);
      } catch (_:haxe.Exception) {}
    }
  }

  static function compareStrings(left: String, right: String): Int {
    return left < right ? -1 : left > right ? 1 : 0;
  }
}

/** One deduplicated dependency line and its occurrence count inside a block. */
typedef CountedLine = {
  final line: String;
  final count: Int;
}

/** One header block indexed by exact byte offsets `[start, end)` in a dump. */
typedef ScannedBlock = {
  final file: String;
  final start: Int;
  final end: Int;
  final lineCounts: Null<Array<CountedLine>>;
}

/** Plain-data byte index of one dependency dump kept across requests. */
typedef IndexedDump = {
  final bytes: Bytes;
  final windows: Bool;
  final withLines: Bool;
  final blocks: Array<ScannedBlock>;
  final entries: Map<String, Int>;
}

/** Cached `collect()` result for one module from the last full request. */
private typedef CachedFullModule = {
  final file: String;
  final blocks: Array<ScannedBlock>;
  final rawEpochs: String;
  final factRef: Null<{epochs: String, files: Array<String>}>;
  final entryCount: Int;
  final holderCount: Int;
  final edges: Null<Array<String>>;
  final macroModules: Null<Array<String>>;
  final macroFiles: Null<Array<String>>;
}

/** Full-request cache snapshot kept across warm requests (`only == null`). */
private typedef FullCollectCache = {
  final sessionKey: String;
  final hasMacroList: Bool;
  final sameMacroState: Bool;
  final macroKeys: Null<Map<String, Int>>;
  final byFile: Map<String, String>;
  final entries: Map<String, Int>;
  final holdersMadeBy: Map<String, Int>;
  final macroFunctions: Map<String, Bool>;
  final hasTypes: Map<String, Bool>;
  final loadedInMacro: Map<String, Bool>;
  final modules: Map<String, CachedFullModule>;
  final dependentsOfFile: Map<String, Array<String>>;
}

/** The result of `HaxeDependencies.edges`. */
typedef HaxeDependencyEdges = {
  /** The dependencies that count, by dependent module, each list sorted. */
  final edges: Map<String, Array<String>>;

  /**
   * The listed modules with a macro function, by dependent module, each list
   * deduplicated and sorted: also those listed once (an instance macro, a
   * macro through `@:using`) and those read from or naming a file that is an
   * entry of the program's list more than once (merged across every block of
   * the module's file), which are no edge. `ModuleRequest` treats a project
   * macro module among them as opaque.
   */
  final macroModules: Map<String, Array<String>>;

  /**
   * Every file listed in a dependent module's program blocks that also
   * appeared in Haxe's macro dependency dump (including `#if macro`-only
   * classes with no JS declarations), deduplicated and sorted.
   */
  final macroFiles: Map<String, Array<String>>;

  /** True when Haxe's macro dependency dump was read in this request. */
  final hasMacroList: Bool;
}
#end
