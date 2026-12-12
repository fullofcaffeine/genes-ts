package tests.interpolationcost;

#if macro
import haxe.io.Path;
import haxe.macro.Context;
import haxe.macro.Expr;
import sys.FileSystem;
import sys.io.File;
#end

/**
 * Fails `yarn test` when Genes compiler source has a `${...}` interpolation
 * group in a single-quoted string.
 *
 * Why: Haxe 4.3.7 types each `${...}` group by parsing it again with
 * `ParserEntry.parse_expr_string`, which first puts in front of it as many
 * spaces as the group's character offset in its file. So one group costs
 * work in proportion to how far into the file it is: about 400 instructions
 * for each character before it. A group near the end of a 300 KB file costs
 * about 120 million instructions. Genes loads about 100 of its own files into
 * the macro interpreter on every compile without a warm server. Before this
 * rule, Genes source held 710 such groups (61.57 million padding characters,
 * 46 million of them in `genes/incremental/ModuleRequest.hx`), and they took
 * 72% of the instructions of a one-class compile (genes-f8vc.25). 709 were
 * rewritten; the one in `genes/util/EsMap.hx` stays (see below). A `$name`
 * group does not take this path, and neither does ordinary concatenation.
 *
 * What: the probe reads every `.hx` file under the `genes` folder of the
 * Genes source that this test build uses. It skips comments, double-quoted
 * strings and regular expression literals, and reports each `${` inside a
 * single-quoted string, also inside a group of another string, with its file
 * and line. Write `'text ' + expr + ' more'` instead: that is the expression
 * Haxe builds for the group, so the result is the same (start with `'' + `
 * when the string starts with a group, and put a non-trivial expression in
 * parentheses). `$name` stays allowed.
 *
 * One file is exempt: `genes/util/EsMap.hx` is runtime code that Genes
 * compiles into generated programs. Its one group is near the start of a small
 * file, and a rewrite would move the source-map columns of generated output.
 *
 * The scan reads text, not syntax. It would also report a `${` in a
 * single-quoted metadata argument such as `@:meta('${x}')`. Haxe does not
 * type metadata arguments, so such a group costs nothing. Genes has no such
 * case; if one is ever needed, write it in double quotes.
 *
 * Before the scan, the probe checks its own scanner on small sources: it
 * must find groups in plain and nested strings and ignore `$name`, `$$`,
 * comments, double-quoted strings and regular expressions.
 *
 * `test.hxml` runs this probe, so `yarn test` fails when a case fails.
 * See also: the `${...}` rule in `src/genes/AGENTS.md`.
 */
class InterpolationCostProbe {
  #if macro
  /** Genes files that are compiled into generated programs; see the class comment. */
  static final RUNTIME_FILES = ['genes/util/EsMap.hx'];
  #end

  public static macro function validate(): Expr {
    checkScanner();
    final genesFolder = Path.directory(FileSystem.absolutePath(Context.resolvePath('genes/Generator.hx')));
    final root = Path.directory(genesFolder);
    final files = [];
    collect(genesFolder, files);
    if (files.length < 100)
      Context.fatalError('InterpolationCostProbe: expected the Genes compiler sources under '
        + genesFolder
        + ', found '
        + files.length
        + ' files',
        Context.currentPos());
    final found = [];
    for (file in files) {
      final relative = file.substr(root.length + 1);
      if (RUNTIME_FILES.indexOf(relative) != -1)
        continue;
      final source = File.getContent(file);
      // Most files hold no `${` text at all; reading them character by
      // character would make this probe cost about 0.5 s of `yarn test`.
      if (source.indexOf("${") == -1)
        continue;
      for (offset in groupOffsets(source))
        found.push(relative + ':' + lineOf(source, offset));
    }
    if (found.length > 0)
      Context.fatalError('InterpolationCostProbe: '
        + found.length
        + " `${...}` string interpolation group(s) in Genes compiler source. "
        +
        'Haxe 4.3.7 lexes as many spaces as the offset of each group in its file, '
        +
        "so these slow down every cold compile. Write 'text ' + expr instead, "
        + "or $name for a plain identifier (src/genes/AGENTS.md):\n  "
        + found.join('\n  '),
        Context.currentPos());
    return macro null;
  }

  #if macro
  /** Requires the scanner to give the expected group count for small sources. */
  static function checkScanner(): Void {
    final cases: Array<{source: String, groups: Int, what: String}> = [
      {source: "var a = 'x ${y}';", groups: 1, what: 'one group'},
      {
        source: "var a = 'x $y and $$ and ${z.w(1)}';",
        groups: 1,
        what: "$name and $$"
      },
      {
        source: "var a = '${b ? 'p ${c}' : 'q'}';",
        groups: 2,
        what: 'a group inside a group'
      },
      {
        source: "// 'x ${y}'\n/* '${z}' */ var a = \"${w}\";",
        groups: 0,
        what: 'comments and double quotes'
      },
      {
        source: "var r = ~/it's/g; var a = 'b';",
        groups: 0,
        what: 'a regular expression with a quote'
      },
      {source: "var a = 'it\\'s ${b}';", groups: 1, what: 'an escaped quote'},
      {
        source: "var a = '{'; var b = '${c}';",
        groups: 1,
        what: 'a brace in a string'
      },
    ];
    for (check in cases) {
      final count = groupOffsets(check.source).length;
      if (count != check.groups)
        Context.fatalError('InterpolationCostProbe scanner: ' + check.what
          + ': expected ' + check.groups + ' group(s), found ' + count
          + ' in ' + check.source,
          Context.currentPos());
    }
  }

  /** Adds every `.hx` file under `folder` to `files`, in a stable order. */
  static function collect(folder: String, files: Array<String>): Void {
    final entries = FileSystem.readDirectory(folder);
    entries.sort((left, right) -> left < right ? -1 : left > right ? 1 : 0);
    for (entry in entries) {
      final path = folder + '/' + entry;
      if (FileSystem.isDirectory(path))
        collect(path, files);
      else if (StringTools.endsWith(entry, '.hx'))
        files.push(path);
    }
  }

  /** Returns the 1-based line of the character at `offset`. */
  static function lineOf(source: String, offset: Int): Int {
    var line = 1;
    for (index in 0...offset)
      if (StringTools.fastCodeAt(source, index) == '\n'.code)
        line++;
    return line;
  }

  /**
   * Returns the offset of the `{` of every `${` group inside a single-quoted
   * string of `source`, in source order, with groups inside groups.
   *
   * It reads Haxe source with the rules that decide where a string starts:
   * `//` and `/* *\/` comments, `"..."` (no interpolation), `'...'` with `\`
   * escapes, `$$`, and `~/.../` regular expressions. Inside a group it counts
   * braces and reads nested strings, as the Haxe lexer does.
   */
  static function groupOffsets(source: String): Array<Int> {
    final found = [];
    var index = 0;
    while (index < source.length) {
      final char = at(source, index);
      if (char == '/'.code && at(source, index + 1) == '/'.code) {
        final end = source.indexOf('\n', index);
        index = end < 0 ? source.length : end;
      } else if (char == '/'.code && at(source, index + 1) == '*'.code) {
        final end = source.indexOf('*/', index + 2);
        index = end < 0 ? source.length : end + 2;
      } else if (char == '"'.code || char == "'".code) {
        index = skipString(source, index + 1, char, found);
      } else if (char == '~'.code && at(source, index + 1) == '/'.code) {
        index += 2;
        while (index < source.length && at(source, index) != '/'.code
          && at(source, index) != '\n'.code)
          index += at(source, index) == '\\'.code ? 2 : 1;
        index++;
      } else {
        index++;
      }
    }
    return found;
  }

  /** Returns the character code at `index`, or -1 after the end. */
  static function at(source: String, index: Int): Int {
    return index < source.length ? StringTools.fastCodeAt(source, index) : -1;
  }

  /**
   * Skips a string that starts at `start` (after its quote) and returns the
   * offset after its closing quote; adds the groups of a single-quoted string
   * to `found`.
   */
  static function skipString(source: String, start: Int, quote: Int,
      found: Array<Int>): Int {
    var index = start;
    while (index < source.length) {
      final char = at(source, index);
      if (char == '\\'.code) {
        index += 2;
        continue;
      }
      if (char == quote)
        return index + 1;
      if (quote == "'".code && char == "$".code) {
        if (at(source, index + 1) == "$".code) {
          index += 2;
          continue;
        }
        if (at(source, index + 1) == '{'.code) {
          found.push(index + 1);
          index = skipGroup(source, index + 2, found);
          continue;
        }
      }
      index++;
    }
    return index;
  }

  /**
   * Skips the code of a group that starts at `start` (after its `{`) and
   * returns the offset after its closing `}`; nested strings and braces count.
   */
  static function skipGroup(source: String, start: Int,
      found: Array<Int>): Int {
    var depth = 1;
    var index = start;
    while (index < source.length) {
      final char = at(source, index);
      if (char == '"'.code || char == "'".code) {
        index = skipString(source, index + 1, char, found);
        continue;
      }
      if (char == '{'.code)
        depth++;
      else if (char == '}'.code) {
        depth--;
        if (depth == 0)
          return index + 1;
      }
      index++;
    }
    return index;
  }
  #end
}
