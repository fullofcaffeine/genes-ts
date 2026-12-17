package genes.react;

#if macro
import haxe.macro.CompilationServer;
import haxe.macro.Compiler;
import haxe.macro.Context;
import haxe.macro.Expr;
import haxe.macro.ExprTools;
#end

/**
 * InlineMarkup
 *
 * WHAT
 * - Enables Haxe inline markup (`return <div>...</div>`) as the preferred
 *   HXX-style authoring surface for React/TSX output.
 * - Rewrites parser-produced `@:markup "<div>...</div>"` expressions into
 *   `genes.react.JSX.jsx("...")`, which then lowers into typed JSX marker calls.
 *
 * WHY
 * - Haxe parses inline markup, but leaves it as `@:markup` metadata wrapped
 *   around a string payload. The normal typer rejects that expression unless a
 *   build macro rewrites it first.
 * - Keeping markup at Haxe expression level lets `{...}` children and attribute
 *   values become real Haxe expressions, so Haxe validates the component/prop
 *   surface before TypeScript independently checks generated output parity.
 *
 * HOW
 * - `extraParams.hxml` installs this build macro globally.
 * - In genes-ts builds (`-D genes.ts`), inline markup is default-on for every
 *   module and can be disabled with `-D genes.react.no_inline_markup` or
 *   `@:jsx_no_inline_markup`.
 * - Outside genes-ts, `@:jsx_inline_markup` remains a narrow opt-in, while
 *   `-D genes.react.inline_markup_all` keeps the old force-enable escape hatch.
 *
 * The explicit `genes.react.JSX.jsx("...")` string macro remains supported for
 * generated code, migration cases, and fragment roots that Haxe's XML-ish
 * inline-markup lexer cannot parse directly.
 *
 * LIMITATIONS
 * - Haxe 4 inline markup requires a named XML-like root tag, so React fragment
 *   roots (`<>...</>`) still need `jsx('<>...</>')` until the authoring syntax
 *   grows a dedicated fragment form.
 */
class InlineMarkup {
  public static function enable(): Void {
    if (Context.defined('genes.react.no_inline_markup'))
      return;
    Compiler.addGlobalMetadata('',
      '@:build(genes.react.InlineMarkup.build())', true, true, false);
    retypeDisplayFileWithBuildMacros();
  }

  /**
   * Makes a compilation server answer editor requests inside markup.
   *
   * Why: editors run the Haxe compilation server (`haxe --wait`). After a
   * build, the server keeps the typed module of each file. For an editor
   * request in such a file, Haxe types only the field under the cursor
   * again, from its unprocessed syntax, and does not run build macros
   * (`DisplayTexpr.check_display_file` in Haxe 4.3). This build macro never
   * sees that field, so its inline markup stays a raw `@:markup` literal,
   * and every hover, definition, or completion inside markup failed with
   * "Markup literals must be processed by a macro", also with an edited
   * buffer.
   *
   * What: for an editor request with a cursor (completion, hover,
   * definition, type definition, implementation, references, or signature
   * help) in a file whose classes held inline markup when Haxe last built
   * them (`markupClassesByFile`), the file is invalidated. Haxe then types
   * its module again with its build macros, as it does without a server,
   * and the markup reaches `jsx()` and `HxxDisplay`. Other files keep Haxe's
   * fast one-field path. Normal builds and requests without a cursor
   * (diagnostics, symbols) are unchanged.
   *
   * Cost: such a request retypes the display file's module, and the next
   * build retypes the modules that depend on it, as after an edit of that
   * file. Markup typed into a file that had none at its last build is not
   * covered until the file is built again.
   *
   * How: `CompilationServer.invalidateFiles` removes the file from the
   * server cache; Haxe then finds no cached file and types the module in
   * full. Without a server it has no effect.
   */
  static function retypeDisplayFileWithBuildMacros(): Void {
    if (!Context.defined('display'))
      return;
    switch Context.getDisplayMode() {
      case Default | Definition | TypeDefinition | Implementation | Hover |
        References(_, _, _) | Signature:
      case None | Package | ModuleSymbols | WorkspaceSymbols(_):
        return;
    }
    final position = Compiler.getDisplayPos();
    if (position == null)
      return;
    final classes = markupClassesByFile.get(fileKey(position.file));
    if (classes != null && classes.iterator().hasNext())
      CompilationServer.invalidateFiles([position.file]);
  }

  /**
   * The classes whose fields held inline markup when Haxe last built them,
   * keyed by `fileKey` of their source file. Only
   * `retypeDisplayFileWithBuildMacros` reads it.
   *
   * Lifetime: `@:persistent` keeps it across the requests of one
   * compilation server, because the editor request that needs it does not
   * build those classes. It holds only file and class names, never typed
   * compiler objects. Every build of a class replaces that class's entry,
   * so the map follows edits; an entry of a deleted class only costs one
   * extra retype of its file in an editor request.
   */
  @:persistent static var markupClassesByFile: Map<String, Map<String,
    Bool>> = new Map();

  /**
   * Compilation-scoped canonical path cache for `fileKey`.
   *
   * Avoids repeating `sys.FileSystem.fullPath` syscalls across classes in the
   * same file during one compilation. Non-`@:persistent` so Haxe resets it
   * between compilations on a warm server.
   */
  static var fileKeyCache: Map<String, String> = new Map();

  static function recordMarkupClass(hasMarkup: Bool): Void {
    if (!hasMarkup && !markupClassesByFile.iterator().hasNext())
      return;
    final local = Context.getLocalClass();
    if (local == null)
      return;
    final cl = local.get();
    final file = fileKey(Context.getPosInfos(cl.pos).file);
    final name = cl.module + ':' + cl.name;
    var classes = markupClassesByFile.get(file);
    if (hasMarkup) {
      if (classes == null) {
        classes = new Map();
        markupClassesByFile.set(file, classes);
      }
      classes.set(name, true);
    } else if (classes != null) {
      classes.remove(name);
      if (!classes.iterator().hasNext())
        markupClassesByFile.remove(file);
    }
  }

  /**
   * One spelling for a source file: build positions may be relative to the
   * working directory, while Haxe reports the display file as an absolute
   * path.
   */
  static function fileKey(file: String): String {
    final cached = fileKeyCache.get(file);
    if (cached != null)
      return cached;
    final resolved = try sys.FileSystem.fullPath(file) catch (_) file;
    fileKeyCache.set(file, resolved);
    return resolved;
  }

  public static macro function build(): Array<Field> {
    final fields = Context.getBuildFields();
    if (!shouldProcessLocalType())
      return fields;
    var hasMarkup = false;
    for (field in fields)
      if (rewriteField(field))
        hasMarkup = true;
    recordMarkupClass(hasMarkup);
    return fields;
  }

  static function shouldProcessLocalType(): Bool {
    if (Context.defined('genes.react.no_inline_markup'))
      return false;

    if (Context.defined('genes.react.inline_markup_all'))
      return true;

    final local = Context.getLocalClass();
    if (local == null)
      return false;
    final cl = local.get();
    if (cl == null)
      return false;

    if (cl.meta != null
      && (cl.meta.has(':jsx_no_inline_markup')
        || cl.meta.has('jsx_no_inline_markup')))
      return false;

    if (Context.defined('genes.ts'))
      return true;

    if (cl.meta == null)
      return false;

    return cl.meta.has(':jsx_inline_markup')
      || cl.meta.has('jsx_inline_markup')
      || Context.defined('genes.react.inline_markup');
  }

  /** Rewrites the markup of one field; returns whether it held any. */
  static function rewriteField(field: Field): Bool {
    if (field == null)
      return false;
    return switch field.kind {
      case FFun(fn): fn != null && fn.expr != null && rewriteMarkupInPlace(fn.expr);
      case FVar(_, e) | FProp(_, _, _, e): e != null && rewriteMarkupInPlace(e);
    }
  }

  /**
   * Replaces each parser-produced `@:markup "..."` node inside `expr` with a
   * `genes.react.JSX.jsx("...")` call, in place.
   *
   * Why in place: Haxe keeps some source positions in fields that macro code
   * does not declare, such as the name position of a function argument.
   * Rebuilding the tree with `haxe.macro.ExprTools.map` copies only the
   * declared fields, so every local function in a genes-ts module lost its
   * argument name positions and editors answered go-to-definition on a
   * parameter with nothing. The Haxe 4.3 `map` also drops the metadata and
   * name position of local variables and arguments. Changing only the markup
   * nodes keeps every other object, and therefore every hidden field, as Haxe
   * created it; it also allocates nothing for a function without markup.
   * (`genes.js.Async` rebuilds function bodies with `NamePositions.map`,
   * which restores the name positions but still drops local-variable
   * metadata; Beads genes-dlru.)
   *
   * Callers pass expressions they own: the fresh fields of a build macro, or
   * the result of `Context.parseInlineString`. Returns whether `expr` held
   * any markup.
   */
  public static function rewriteMarkupInPlace(expr: Expr): Bool {
    var found = false;
    function visit(node: Expr): Void {
      switch node.expr {
        case EConst(_) | EContinue | EBreak:
          return;
        case EMeta(meta, inner)
          if (meta != null && (meta.name == ':markup' || meta.name == 'markup')):
          node.expr = (macro genes.react.JSX.jsx($inner)).expr;
          found = true;
        default:
          ExprTools.iter(node, visit);
      }
    }
    visit(expr);
    return found;
  }
}
