package genes.incremental;

#if macro
import genes.incremental.HaxeArguments.HaxeArgument;
import genes.incremental.ModuleRequest.SourceContent;
import genes.incremental.ModuleRequest.SourceStat;
import haxe.macro.Context;
import haxe.macro.Expr;
import sys.FileSystem;

/**
 * A module that an `include` line adds but that has no declaration in the
 * program, with the content digest of its file. Example: a file that is
 * all `#if macro ... #end`. Haxe parses it and adds nothing, so no other
 * fact of the stored program names its file.
 */
typedef EmptyIncludedModule = {
  final module: String;
  final file: String;
  final digest: String;
}

/**
 * One directory path probed while listing an `include` line
 * (`genes-f8vc.14.29`): `stat` is `null` when the path did not exist or was
 * not a directory when listed; otherwise it holds the settled directory status
 * (`size`, `mtime`, `ctime`, `ino`, `readAt`) read around `readDirectory`.
 */
typedef IncludeFolderCheck = {
  final path: String;
  final stat: Null<SourceStat>;
}

/**
 * One `--macro include(...)` line of a full request, with the arguments
 * that Genes read from its text and the modules that it adds to the
 * program.
 *
 * Example: `include('app.domain', false)` with the class paths `src` and
 * `lib` gives `pack: "app.domain"`, `recursive: false`, `ignore: null`,
 * `classPaths: ["src", "lib"]`, and `modules` such as
 * `["app.domain.Note", "app.domain.Store"]`.
 */
typedef IncludeRoot = {
  /** The text after `--macro`, as the request gave it. */
  final text: String;

  final pack: String;
  final recursive: Bool;

  /** The `ignore` argument; `null` when the line gives none. */
  final ignore: Null<Array<String>>;

  /**
   * The class paths that `include` searched: its `classPaths` argument, or
   * the class paths of the request, normalized as `include` normalizes
   * them. A module request lists the same folders again.
   */
  final classPaths: Array<String>;

  /** The modules that `include` adds (`Context.getModule`), sorted. */
  final modules: Array<String>;

  /** The modules of `modules` without a declaration in the program. */
  final empty: Array<EmptyIncludedModule>;

  /**
   * Directory statuses observed when listing this `include` line, or `null`
   * if a directory changed while listing it. A later module request skips the
   * directory walk when every entry is settled and unchanged
   * (`genes-f8vc.14.29`). Refreshed after an unchanged live re-walk once the
   * folders settle. Not included in `ProgramRoots.text`.
   */
  var folders: Null<Array<IncludeFolderCheck>>;
}

/**
 * The roots of a full request beside `--main` (genes-f8vc.14.12): what a
 * module request needs to know about them.
 */
typedef ProgramRootsFacts = {
  /** The class-name arguments (`app.Tool` in `haxe ... app.Tool`), in order. */
  final classNames: Array<String>;

  /** Every `include` line that Genes could read. */
  final includes: Array<IncludeRoot>;

  /**
   * Why Genes cannot know every root, one text per reason; empty when it
   * knows them. Example: an argument out of its place
   * (`include('app', ['x'])`, where Haxe skips the optional `Bool`), or an
   * option that Genes does not know.
   */
  final unknown: Array<String>;
}

/**
 * One file that the `include` lines of a full request listed when
 * `genes.Generator.use()` ran (`ProgramRoots.beginRequest`): its module, the
 * content read then, and whether Genes made Haxe parse it again because it
 * held no proven digest of it (`again`).
 */
private typedef ListedFile = {
  final module: String;
  final content: SourceContent;
  final again: Bool;
}

/** The literal arguments of one `include` call. */
private typedef IncludeCall = {
  final pack: String;
  final recursive: Bool;
  final ignore: Null<Array<String>>;
  final classPaths: Array<String>;

  /** False when `include` adds nothing (a display request other than `usage`). */
  final active: Bool;
}

/**
 * Reads the roots of a full request that are not its `--main` class, and
 * checks in a later module request that the `include` lines still add the
 * same modules (genes-f8vc.14.12).
 *
 * Why: a module request has no `--main` and no other root of the program;
 * the session leaves them out, because they make Haxe type the modules that
 * import the edited one. Under `-dce std` a module request refuses when a
 * module with an output file may leave the program (`module-may-leave`,
 * `ModuleRequest.modulesThatMayLeave`). It used to count as staying only the
 * modules that the `--main` class reaches. A module that only a class-name
 * argument or an `include` line brings into the program was then never
 * reached, so every module request of such a program was refused. Example:
 * Caffeine's development build has `--main caffeine.ui.Main` and four
 * `include(pack, false)` lines.
 *
 * What: the full request stores the class-name arguments and, for each
 * `include` line, the modules that it adds. Haxe loads every one of these
 * modules in every full build with the same arguments and the same files,
 * so a module request counts them, and every module that they load, as
 * staying. An edit can change which modules an `include` line adds only by
 * changing the files in the included folders (a new or removed file, or a
 * file without a declaration that gets one), so a module request lists the
 * folders again and refuses when the list differs (`include-changed`,
 * `includeFailure`). A changed argument of the program changes
 * `programDigest`, which the session key holds, so such a request is
 * refused with `session-changed`.
 *
 * The contract with the client: a module request may leave out only the
 * roots that this class reads: `--main`, class-name arguments and
 * `--macro include(...)` lines with literal arguments. Every other macro
 * that adds modules must stay in the module request.
 *
 * How it reads the arguments: `Compiler.getConfiguration().args`, with HXML
 * files and `-lib` arguments already expanded, through `HaxeArguments.read`,
 * which knows every Haxe 4.3.7 option and both forms of a value
 * (`--macro include('app')` and `--macro=include('app')`). The roots are
 * unknown, so every module request is refused (`include-changed`), when an
 * argument is not readable (an option outside the table), when the list has
 * `--next`, `--each` or `--run`, or when an `include` line has an argument
 * that Genes cannot read in its place (Haxe 4.3.7 takes only constant
 * arguments in an init macro, but it skips an optional argument whose type
 * does not fit: `include('app', ['x'])` takes `['x']` as `ignore`). Under `-dce full` a missed `include` line would
 * not be refused by another rule: a new `@:keep` class in its folder can
 * keep a field of the requested module.
 *
 * How it finds the modules of an `include` line: `includedFiles` is a port
 * of the file walk of `haxe.macro.Compiler.include` in Haxe 4.3.7. Haxe
 * runs that walk after every init macro (`Context.onAfterInitMacros`), so
 * the place of the line before or after `genes.Generator.use()` does not
 * change it. Genes walks the folders when `genes.Generator.use()` runs
 * (`beginRequest`, before Haxe's walk): it reads each listed file, and it
 * makes Haxe parse again each one whose typed content it has not proven
 * (`typedDigests`), such as a file without a declaration that it sees for
 * the first time. It walks them again after the commit (`read`). A listed
 * module with declarations in the program was added, and its file is a
 * source of the stored program. A listed module without one must have the
 * same digest and status as in the first walk, so Haxe parsed what Genes
 * read; Genes keeps its digest, and a module request refuses when the file
 * changes. Any other listed module (a file added while the request ran)
 * makes the roots unknown until the next full request.
 *
 * A listed file without a declaration (genes-f8vc.14.24): after typing,
 * `ModuleRequest.noteDeclarationless` notes what Haxe parsed for each one
 * (`declarationless`) in `typedDigests`: the content of the first walk when
 * the file did not change since, else `unknown`. Only a full request with
 * module records notes it; a module request, an editor request or a full
 * request without records notes nothing. Example: `mr/inc/Late.hx`
 * holds a `@:keep` class; a save removes the class after the first walk and
 * before Haxe's walk, and a second save puts it back inside the same whole
 * second, without `server/invalidate`. Haxe keeps the parse without the
 * class; the change time of the second save makes the file `unknown`, so
 * the next full request makes Haxe parse it again (before, the digest with
 * the class stayed proven, and every later full request differed from
 * cold). With an init macro before `genes.Generator.use()` that can type a
 * module (`ModuleRequest.typingMacrosBeforeGenes`), such a macro can load a
 * listed module from an old parse before the first walk: a listed module
 * without a declaration whose file Genes had not proven then makes the
 * roots unknown, and its file is `unknown`.
 *
 * Limits: the status check between the two walks is the status rule of
 * `ModuleRequest` (size, modification time, change time and inode), so it
 * trusts that the file system moves the change time at every change (FAT
 * and exFAT may not) and that nobody restores a file below the file
 * system. A file without a declaration is parsed again in a full request
 * only when Genes has not proven its content (the first time, or after it
 * changed). A module request trusts settled, unchanged included folders by
 * directory status (re-listing any unsettled or changed folder) and still
 * checks each file without a declaration by content digest. A full request
 * that fails before typing
 * ends (a type error) notes nothing, as for every other file that changes
 * while Haxe reads it.
 *
 * What it does not claim: an init macro other than `include` that loads a
 * module by name is not read; such a module is not counted as staying, so
 * the request is refused under `-dce std` (`module-may-leave`).
 */
class ProgramRoots {
  static final STOP_OPTIONS = ['--run', '--next', '--each'];

  static final INCLUDE_CALL = 'haxe.macro.Compiler.include';

  /**
   * Each file that the `include` lines of this request listed when
   * `genes.Generator.use()` ran (`beginRequest`), with its module, the
   * content read then, and whether Genes made Haxe parse it again.
   * Request-local: `beginRequest` replaces it.
   */
  static var beginListed: Map<String, ListedFile> = new Map();

  /** Count of `include` entries trusted via directory status in the last `includeFailure` call (`genes-f8vc.14.29`). */
  public static var lastTrustedIncludes(default, null) = 0;

  /** Count of `include` entries that walked their directories in the last `includeFailure` call (`genes-f8vc.14.29`). */
  public static var lastWalkedIncludes(default, null) = 0;

  /** Resets per-request include folder cache counters at the start of a request. */
  public static function resetMetrics(): Void {
    lastTrustedIncludes = 0;
    lastWalkedIncludes = 0;
  }

  /**
   * Walks the folders of the `include` lines of this request, reads each
   * listed file (`beginListed`), and returns each listed file with the
   * content read and whether Haxe must parse it again (`again`): when
   * `proven` does not name it (by `Path.normalize`), that is, when Genes
   * holds no proven digest of what Haxe typed (`typedDigests`).
   * `ModuleRequest.beginRequest` calls it for a full request with module
   * records while `genes.Generator.use()` runs, before Haxe's own walk,
   * which runs after every init macro, and makes Haxe parse those files
   * again.
   *
   * Why (review of #269): a file with no declaration (for example one that
   * is all `#if macro`) gets a proven digest only after a full request
   * noted it (`ModuleRequest.noteDeclarationless`), so without this Haxe
   * could keep an old parse of a file that Genes has not proven. Example:
   * a client that sends no `server/invalidate` saves `#if !acro` over
   * `#if macro` in the same second; Haxe's file-time check misses it, and a
   * full build would keep the file without its class. A listed file that
   * Genes proved is already compared, and parsed again when it changed, by
   * `beginRequest`.
   */
  public static function beginRequest(proven: Map<String, Bool>): Array<{
    file: String,
    content: SourceContent,
    again: Bool
  }> {
    beginListed = new Map();
    final configuration = haxe.macro.Compiler.getConfiguration();
    if (configuration == null)
      return [];
    final listed = [];
    for (argument in HaxeArguments.read(configuration.args))
      switch argument {
        case Option('--macro', text)
          if (text != null && ModuleRequest.initMacroCall(text) == INCLUDE_CALL):
          final call = includeCallOf(text);
          if (call != null && call.active)
            for (found in includedFiles(call)) {
              if (beginListed.exists(found.file))
                continue;
              final content = ModuleRequest.readSource(found.file);
              final again = !proven.exists(haxe.io.Path.normalize(found.file));
              beginListed.set(found.file, {
                module: found.module,
                content: content,
                again: again
              });
              listed.push({file: found.file, content: content, again: again});
            }
        default:
      }
    return listed;
  }

  /**
   * Reads the class-name arguments and the `include` lines of this request,
   * and lists the modules that each `include` line adds. `observed` names
   * every module of the program (`GenerationChangeSet.observedModules`).
   *
   * Example: `--main app.Main app.Tool --macro include('app.views')` gives
   * the class name `app.Tool` and one include with the modules of
   * `app/views` and its subfolders.
   */
  public static function read(observed: Array<String>): ProgramRootsFacts {
    final configuration = haxe.macro.Compiler.getConfiguration();
    if (configuration == null)
      return {
        classNames: [],
        includes: [],
        unknown: ['the compiler arguments are not known']
      };
    final inProgram = new Map<String, Bool>();
    for (name in observed)
      inProgram.set(name, true);
    final earlyMacros = ModuleRequest.typingMacrosBeforeGenes().length > 0;
    final classNames = [];
    final includes = [];
    final unknown = [];
    for (argument in HaxeArguments.read(configuration.args)) {
      switch argument {
        case Unreadable(text, reason):
          unknown.push('Genes cannot read the argument `$text`: $reason');
        case Option(name, _) if (STOP_OPTIONS.indexOf(name) >= 0):
          unknown.push('Genes does not read the arguments after $name');
        case Option('--macro', text) if (text != null):
          final call = ModuleRequest.initMacroCall(text);
          if (call == INCLUDE_CALL) {
            final include = includeOf(text, inProgram, earlyMacros);
            switch include {
              case Left(reason):
                unknown.push(reason);
              case Right(root):
                includes.push(root);
            }
          } else if (call == null && text.indexOf('include') >= 0)
            unknown.push('Genes cannot read the call of `$text`');
        case Option(_, _):
        case Plain(text):
          if (StringTools.endsWith(text, '.hxml'))
            unknown.push('Genes cannot read the HXML file $text');
          else if (isDottedPath(text))
            classNames.push(text);
      }
    }
    beginListed = new Map();
    return {classNames: classNames, includes: includes, unknown: unknown};
  }

  /** True when `beginRequest` listed at least one file from `--macro include(...)`. */
  public static function hasBeginListed(): Bool {
    return beginListed.keys().hasNext();
  }

  /**
   * Returns each file that the `include` lines listed when
   * `genes.Generator.use()` ran (`beginRequest`) and whose module has no
   * declaration in the program (`observed`, as in `read`), with its module
   * and whether Genes made Haxe parse it again (`again`). `ModuleRequest`
   * notes what Haxe parsed for each one (`noteDeclarationless`) after
   * typing, in a full request with module records.
   *
   * Why (genes-f8vc.14.24): no other record names such a file. Example:
   * `mr/inc/Late.hx` holds a `@:keep` class, and a save removes the class
   * after Genes read the file and before Haxe's own walk parses it; a
   * second save puts the class back in the same whole second, without
   * `server/invalidate`. Haxe keeps the parse without the class. Genes must
   * then stop treating the digest with the class as proven, or every later
   * full request keeps that parse and differs from cold.
   */
  public static function declarationless(observed: Array<String>): Array<{
    file: String,
    module: String,
    again: Bool
  }> {
    if (!beginListed.keys().hasNext())
      return [];
    final inProgram = new Map<String, Bool>();
    for (name in observed)
      inProgram.set(name, true);
    final files = [for (file in beginListed.keys()) file];
    files.sort(compareStrings);
    return [
      for (file in files) {
        final listed = beginListed.get(file);
        if (listed != null && !inProgram.exists(listed.module)) {
          file: file,
          module: listed.module,
          again: listed.again
        };
      }
    ];
  }

  /**
   * Returns every module that the full request's roots beside `--main`
   * bring into the program: the class names and the modules of every
   * `include` line.
   */
  public static function modulesOf(facts: ProgramRootsFacts): Array<String> {
    final names = facts.classNames.copy();
    for (include in facts.includes)
      for (name in include.modules)
        names.push(name);
    return names;
  }

  /**
   * Returns why the `include` lines of the stored full request may add
   * other modules now, or `null` (`include-changed`). When every directory
   * probed for an `include` line has a settled, unchanged status
   * (`foldersUnchanged`, `genes-f8vc.14.29`), the directory walk is skipped
   * while still checking every listed module without a declaration (`empty`)
   * for in-place content edits. Otherwise it walks the folders again, compares
   * the modules, and refreshes the cached folder statuses when unchanged.
   * Example: a new file `app/domain/Tag.hx` under
   * `include('app.domain', false)` changes the folder's status, triggers a
   * re-walk, and gives "`include('app.domain', false)` now adds
   * app.domain.Tag".
   */
  public static function includeFailure(facts: ProgramRootsFacts): Null<String> {
    resetMetrics();
    if (facts.unknown.length > 0)
      return facts.unknown[0];
    for (include in facts.includes) {
      if (foldersUnchanged(include.folders)) {
        lastTrustedIncludes++;
      } else {
        lastWalkedIncludes++;
        final walked = includedFilesWithFolders({
          pack: include.pack,
          recursive: include.recursive,
          ignore: include.ignore,
          classPaths: include.classPaths,
          active: true
        });
        final now = [for (found in walked.files) found.module];
        final before = new Map<String, Bool>();
        for (name in include.modules)
          before.set(name, true);
        final after = new Map<String, Bool>();
        for (name in now)
          after.set(name, true);
        for (name in now)
          if (!before.exists(name))
            return '`' + include.text + '` now adds $name';
        for (name in include.modules)
          if (!after.exists(name))
            return '`' + include.text + '` no longer adds $name';
        include.folders = walked.folders;
      }
      for (empty in include.empty)
        if (ModuleRequest.readSource(empty.file).digest != empty.digest)
          return '`'
            + include.text
            + '` adds '
            + empty.module
            + ', which had no '
            + 'declaration, and its file changed';
    }
    return null;
  }

  /**
   * Returns true when every probed path in `folders` still has the exact same
   * settled directory status as when the `include` listing was built
   * (`genes-f8vc.14.29`). Uses the same racily-clean status rule as
   * `ModuleRequest.holdsContent`: unsettled folders (modified within
   * `TIME_GRAIN_MS` of reading) and Windows hosts always return false so a
   * live walk runs instead.
   */
  static function foldersUnchanged(folders: Null<Array<IncludeFolderCheck>>): Bool {
    if (folders == null || !ModuleRequest.statusRuleApplies())
      return false;
    final readAt = Sys.time() * 1000;
    for (entry in folders) {
      final kept = entry.stat;
      if (kept == null) {
        if (FileSystem.exists(entry.path) && FileSystem.isDirectory(entry.path))
          return false;
      } else {
        if (!ModuleRequest.olderThanGrain(kept, kept.readAt))
          return false;
        if (!FileSystem.exists(entry.path)
          || !FileSystem.isDirectory(entry.path))
          return false;
        final now = ModuleRequest.statusOf(entry.path, readAt);
        if (now == null || !ModuleRequest.sameStatus(kept, now))
          return false;
      }
    }
    return true;
  }

  /** One text per root, sorted by kind, for the records text (`ModuleRequest.recordsText`). */
  public static function text(facts: ProgramRootsFacts): String {
    final buffer = new StringBuf();
    for (name in facts.classNames)
      buffer.add('root class $name\n');
    for (include in facts.includes) {
      buffer.add('root include '
        + include.text
        + ' '
        + include.modules.join(' ')
        + '\n');
      for (empty in include.empty)
        buffer.add('root empty ' + empty.module + ' ' + empty.digest + '\n');
    }
    for (reason in facts.unknown)
      buffer.add('root unknown $reason\n');
    return buffer.toString();
  }

  /**
   * Reads the `include` line `text` and lists its modules (`Right`), or
   * returns why Genes cannot know them (`Left`). A listed module must have
   * a declaration in the program (`inProgram`), or a file that did not
   * change since `beginRequest` (its digest is kept). With `earlyMacros`
   * (an init macro before `genes.Generator.use()` that can type a module,
   * `ModuleRequest.typingMacrosBeforeGenes`), a listed module without a
   * declaration must also have a file whose content Genes had proven when
   * `beginRequest` ran: such a macro can make Haxe load the module from an
   * old parse before Genes makes Haxe parse the file again.
   */
  static function includeOf(text: String, inProgram: Map<String, Bool>,
      earlyMacros: Bool): haxe.ds.Either<String, IncludeRoot> {
    final call = includeCallOf(text);
    if (call == null)
      return Left('Genes cannot read the arguments of `$text`');
    final walked = call.active ? includedFilesWithFolders(call) : {
      files: [],
      folders: ([] : Array<IncludeFolderCheck>)
    };
    final files = walked.files;
    final modules = [];
    final empty = [];
    for (found in files) {
      modules.push(found.module);
      if (inProgram.exists(found.module))
        continue;
      // Haxe parsed the file after `beginRequest` read it (it made Haxe
      // parse it again, or Haxe's parse is the proven one), so the content
      // that it parsed is the one read then, when the file is the same now.
      final listed = beginListed.get(found.file);
      if (earlyMacros && (listed == null || listed.again))
        return Left('`$text` lists '
          + found.module
          + ', which is not in the '
          + 'program, and an init macro given before '
          + '`--macro genes.Generator.use()` can have loaded it from a parse '
          + 'that Genes has not proven');
      final before = listed == null ? null : listed.content;
      final content = ModuleRequest.readSource(found.file);
      final beforeStat = before == null ? null : before.stat;
      final stat = content.stat;
      if (before == null
        || beforeStat == null
        || stat == null
        || before.digest != content.digest
        || !ModuleRequest.sameStatus(beforeStat, stat))
        return Left('`$text` lists '
          + found.module
          + ', which is not in the program, '
          + 'and its file changed while the request ran');
      empty.push({
        module: found.module,
        file: found.file,
        digest: content.digest
      });
    }
    modules.sort(compareStrings);
    // By module, so that the records text does not depend on the order in
    // which the file system lists a folder.
    empty.sort((left, right) -> compareStrings(left.module, right.module));
    return Right({
      text: text,
      pack: call.pack,
      recursive: call.recursive,
      ignore: call.ignore,
      classPaths: call.classPaths,
      modules: modules,
      empty: empty,
      folders: walked.folders
    });
  }

  /**
   * Reads the literal arguments of the `include` call in `text`, or returns
   * `null` when an argument is not a literal that Genes can read: a string,
   * `true`, `false`, `null`, or an array of strings, each in its place.
   * Example: `include('p', ['x'])` gives `null`, because the second
   * argument must be a `Bool`.
   */
  static function includeCallOf(text: String): Null<IncludeCall> {
    final parsed = try Context.parse(text,
      Context.currentPos()) catch (_:haxe.Exception) null;
    final params = parsed == null ? null : switch parsed.expr {
      case ECall(_, params): params;
      default: null;
    }
    if (params == null || params.length == 0 || params.length > 5)
      return null;
    final pack = stringOf(params[0]);
    if (pack == null)
      return null;
    final recursive = params.length > 1 ? boolOf(params[1]) : Absent;
    final ignore = params.length > 2 ? stringsOf(params[2]) : Absent;
    final paths = params.length > 3 ? stringsOf(params[3]) : Absent;
    final strict = params.length > 4 ? boolOf(params[4]) : Absent;
    final recursiveValue = switch recursive {
      case Absent | IsNull: true;
      case Given(value): value;
      case NotLiteral: return null;
    };
    final ignoreValue = switch ignore {
      case Absent | IsNull: null;
      case Given(value): value;
      case NotLiteral: return null;
    };
    final classPaths = switch paths {
      case Absent | IsNull: normalizedClassPaths();
      case Given(value): value;
      case NotLiteral: return null;
    };
    switch strict {
      case NotLiteral:
        return null;
      default:
    }
    // Without `classPaths`, `include` adds nothing in a display request
    // other than `usage`.
    final display = Context.definedValue('display');
    final active = switch paths {
      case Absent | IsNull if (display != null && display != 'usage'): false;
      default: true;
    };
    return {
      pack: pack,
      recursive: recursiveValue,
      ignore: ignoreValue,
      classPaths: classPaths,
      active: active
    };
  }

  /**
   * The class paths of the request as `include` normalizes them: `\` becomes
   * `/`, a last `/` goes, and an empty path is `.`.
   */
  static function normalizedClassPaths(): Array<String> {
    return [
      for (path in Context.getClassPath()) {
        var cp = StringTools.replace(path, '\\', '/');
        if (StringTools.endsWith(cp, '/')) cp = cp.substr(0, cp.length - 1);
        cp == '' ? '.' : cp;
      }
    ];
  }

  /**
   * Returns the modules that `haxe.macro.Compiler.include` loads with
   * `Context.getModule` for `call`, each with its file, in the order of the
   * walk: a port of its file walk in Haxe 4.3.7. Each `.hx` file whose name
   * has no other dot, other than `import.hx`, is a module; with `recursive`,
   * each subfolder is included too. An `ignore` entry that ends with `*`
   * skips every module and folder whose path starts with the rest; another
   * entry skips that exact path. Example: `include('app', true, ['app.old*'])`
   * leaves out `app.old.Tool` and `app.oldest.Tool`.
   */
  static function includedFiles(call: IncludeCall): Array<{
    module: String,
    file: String
  }> {
    return includedFilesWithFolders(call).files;
  }

  /**
   * Walks the directories of `call` (matching `haxe.macro.Compiler.include`)
   * and records the before/after status of every probed directory so a later
   * module request can skip `readDirectory` when all probed folders are
   * settled and unchanged (`genes-f8vc.14.29`).
   */
  static function includedFilesWithFolders(call: IncludeCall): {
    files: Array<{
      module: String,
      file: String
    }>,
    folders: Null<Array<IncludeFolderCheck>>
  } {
    final ignore = call.ignore;
    final ignoreWildcard = [];
    final ignoreString = [];
    if (ignore != null)
      for (rule in ignore)
        if (StringTools.endsWith(rule, '*'))
          ignoreWildcard.push(rule.substr(0, rule.length - 1));
        else
          ignoreString.push(rule);
    function skip(name: String): Bool {
      if (ignore == null)
        return false;
      if (ignoreString.indexOf(name) >= 0)
        return true;
      for (rule in ignoreWildcard)
        if (StringTools.startsWith(name, rule))
          return true;
      return false;
    }
    final readAt = Sys.time() * 1000;
    final folders: Array<IncludeFolderCheck> = [];
    final seenFolders = new Map<String, Bool>();
    var stable = true;
    final found = [];
    function recordFolder(path: String, stat: Null<SourceStat>): Void {
      if (!stable || seenFolders.exists(path))
        return;
      seenFolders.set(path, true);
      folders.push({path: path, stat: stat});
    }
    function walk(pack: String): Void {
      final prefix = pack == '' ? '' : pack + '.';
      for (cp in call.classPaths) {
        final path = pack == '' ? cp : cp + '/' + pack.split('.').join('/');
        if (!FileSystem.exists(path) || !FileSystem.isDirectory(path)) {
          recordFolder(path, null);
          continue;
        }
        final before = ModuleRequest.statusOf(path, readAt);
        final entries = FileSystem.readDirectory(path);
        final after = ModuleRequest.statusOf(path, readAt);
        if (before == null || after == null
          || !ModuleRequest.sameStatus(before, after))
          stable = false;
        else
          recordFolder(path, after);
        for (file in entries) {
          if (StringTools.endsWith(file, '.hx')
            && file.substr(0, file.length - 3).indexOf('.') < 0) {
            if (file == 'import.hx')
              continue;
            final name = prefix + file.substr(0, file.length - 3);
            if (skip(name))
              continue;
            found.push({module: name, file: path + '/' + file});
          } else if (call.recursive && !skip(prefix + file)) {
            final child = path + '/' + file;
            if (FileSystem.isDirectory(child))
              walk(prefix + file);
            else if (!FileSystem.exists(child) || file.indexOf('.') < 0)
              recordFolder(child, null);
          }
        }
      }
    }
    walk(call.pack);
    return {files: found, folders: stable ? folders : null};
  }

  /** A string literal without interpolation, or `null`. */
  static function stringOf(expr: Expr): Null<String> {
    return switch expr.expr {
      case EConst(CString(value, kind)): kind == SingleQuotes && value.indexOf('$') >= 0 ? null : value;
      default: null;
    }
  }

  static function boolOf(expr: Expr): Literal<Bool> {
    return switch expr.expr {
      case EConst(CIdent('true')): Given(true);
      case EConst(CIdent('false')): Given(false);
      case EConst(CIdent('null')): IsNull;
      default: NotLiteral;
    }
  }

  static function stringsOf(expr: Expr): Literal<Array<String>> {
    return switch expr.expr {
      case EConst(CIdent('null')): IsNull;
      case EArrayDecl(values):
        final strings = [];
        for (value in values) {
          final text = stringOf(value);
          if (text == null)
            return NotLiteral;
          strings.push(text);
        }
        Given(strings);
      default: NotLiteral;
    }
  }

  /** A class name as Haxe reads a plain argument: identifiers joined by dots. */
  static function isDottedPath(text: String): Bool {
    return ~/^[A-Za-z_][A-Za-z0-9_]*(\.[A-Za-z_][A-Za-z0-9_]*)*$/.match(text);
  }

  static function compareStrings(left: String, right: String): Int {
    return left < right ? -1 : left > right ? 1 : 0;
  }
}

/** An argument of an `include` call as Genes reads it. */
private enum Literal<T> {
  /** The call does not give the argument. */
  Absent;

  /** The argument is `null`: the default value. */
  IsNull;

  Given(value: T);

  /** The argument is not a literal that Genes can read. */
  NotLiteral;
}
#end
