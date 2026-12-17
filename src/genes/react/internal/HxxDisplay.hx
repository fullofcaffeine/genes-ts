package genes.react.internal;

#if macro
import haxe.macro.Compiler;
import haxe.macro.Context;
import haxe.macro.Expr;
import haxe.macro.ExprTools;

/**
 * Lets editor requests reach the Haxe expressions inside HXX markup.
 *
 * Why: an editor asks the Haxe compiler about one cursor position: hover,
 * go-to-definition, find references, or completion. Before Haxe types the
 * function that holds the cursor, it marks the innermost expression under
 * the cursor with `EDisplay` (`Display.ExprPreprocessing.find_before_pos` in
 * Haxe 4.3). For inline markup, that innermost expression is the markup
 * string literal: Haxe cannot see the `{expr}` sections, tag names, and
 * attribute values that `genes.react.JSX` later parses out of it. Without
 * this helper, every hover or definition request inside markup failed with
 * "jsx() expects a string literal", and the expressions that the macro built
 * carried no marker, so the compiler had nothing to answer with.
 *
 * What: for one markup template, `forTemplate` returns a helper only when the
 * current compilation is an editor request whose cursor lies inside that
 * template. `mark` then repeats Haxe's marking on one authored expression,
 * the way Haxe itself does for the `${expr}` parts of an interpolated string
 * (`format_string` in Haxe's typer). Normal builds never create a helper, so
 * their parsed expressions and generated output do not change.
 *
 * How: the macro calls `mark` on each expression that the author wrote and
 * that `Context.parseInlineString` parsed: a component tag, an `{expr}`
 * child, an attribute value, or a spread. These source ranges do not
 * overlap, so at most one of them contains the cursor. `mark` finds the
 * innermost sub-expression that contains the cursor and wraps it in place,
 * so the expression objects and the positions of the names they hold (which
 * Haxe keeps in fields that macro code does not declare) are unchanged. The
 * rules follow `find_before_pos`:
 *
 * - hover uses `min <= cursor < max`; the other requests use
 *   `min <= cursor <= max`, so that completion at the end of `Bad|` works;
 * - an expression that already holds an `EDisplay` is left alone: in
 *   completion mode the parser has placed the marker itself (`props.|`);
 * - a function expression that contains the cursor is marked as a whole.
 *   Typing a marked expression sets Haxe's display flag (`handle_display`),
 *   and a local function typed under that flag has its arguments and body
 *   marked by Haxe itself (`type_local_function` calls `type_function` with
 *   `do_display`), with the complete `find_before_pos` rules for statements.
 *   The inner marker raises the answer first; the outer one only answers
 *   when the cursor is on no inner expression, as in plain Haxe;
 * - nested `@:markup` is left alone: its own `jsx()` call repeats this pass;
 * - in completion mode, a string or regular-expression literal is left alone
 *   (no completion inside a literal); an empty argument slot of a call, an
 *   array, or a block receives a marked `null`, so the editor gets
 *   completion for that slot; and an object literal or `{}` is marked as a
 *   structure.
 *
 * Not handled yet: signature help (`display/signatureHelp`), which uses a
 * different Haxe algorithm (`find_display_call`); prop names (`label` in
 * `<Badge label={x} />`), which are strings in the generated records, not
 * expressions; and intrinsic tag names such as `div`.
 *
 * See also: the "Editor support" section of
 * `docs/typescript-target/REACT_HXX.md`, and `yarn test:display-protocol`.
 */
class HxxDisplay {
  /** Whether the request is a completion request. */
  public final completion: Bool;

  final hover: Bool;

  /** The cursor offset of the request. Haxe display positions have zero width. */
  final cursor: Int;

  function new(completion: Bool, hover: Bool, cursor: Int) {
    this.completion = completion;
    this.hover = hover;
    this.cursor = cursor;
  }

  /**
   * Returns a helper for the markup template at `template`, or `null` when
   * this compilation is not an editor request whose cursor is inside it.
   *
   * Only the requests for which Haxe marks the expression under the cursor
   * qualify: completion, hover, definition, type definition, implementation,
   * and references. Diagnostics and symbol requests have no cursor.
   */
  public static function forTemplate(template: Position): Null<HxxDisplay> {
    if (!Context.defined('display')
      || !Context.containsDisplayPosition(template))
      return null;
    final mode = Context.getDisplayMode();
    final completion = switch mode {
      case Default:
        true;
      case Definition | TypeDefinition | Implementation | Hover |
        References(_, _, _):
        false;
      case None | Package | ModuleSymbols | WorkspaceSymbols(_) | Signature:
        return null;
    };
    final displayPosition = Compiler.getDisplayPos();
    if (displayPosition == null)
      return null;
    return new HxxDisplay(completion, mode.match(Hover), displayPosition.pos);
  }

  /**
   * Whether the cursor is inside `pos`, by the rule that Haxe uses for the
   * current request (`encloses_position`, or `encloses_position_gt` for
   * hover).
   */
  public function encloses(pos: Position): Bool {
    if (!Context.containsDisplayPosition(pos))
      return false;
    return !hover || Context.getPosInfos(pos).max > cursor;
  }

  /**
   * Marks the innermost sub-expression of the authored expression `expr`
   * that contains the cursor. Changes `expr` in place and returns it.
   */
  public function mark(expr: Expr): Expr {
    if (encloses(expr.pos) && !containsDisplayMarker(expr))
      markInnermost(expr);
    return expr;
  }

  /**
   * Returns `true` when `expr` contains the cursor, after it has marked the
   * innermost sub-expression or left the cursor to Haxe on purpose.
   * Authored expressions nest their children's ranges, so a child can only
   * contain the cursor when its parent does.
   */
  function markInnermost(expr: Expr): Bool {
    if (!encloses(expr.pos))
      return false;
    switch expr.expr {
      case EFunction(_, _):
        wrap(expr, DKMarked);
        return true;
      case EMeta({name: ':markup' | 'markup'}, _):
        return true;
      case EMeta({name: ':storedTypedExpr'}, _):
        // A component tag that `HxxComponentTag` resolved to a module
        // field. It stands for one authored name, so it is marked whole;
        // its inner number is an id, not source.
        wrap(expr, DKMarked);
        return true;
      case EConst(CString(_, _) | CRegexp(_, _)) if (completion):
        return true;
      default:
    }
    var found = false;
    ExprTools.iter(expr, child -> {
      if (!found && markInnermost(child))
        found = true;
    });
    if (!found)
      annotate(expr);
    return true;
  }

  function annotate(expr: Expr): Void {
    switch expr.expr {
      case EBlock([]):
        wrap(expr, DKStructure);
      case EObjectDecl(_) if (completion):
        wrap(expr, DKStructure);
      case ECall(callee, arguments) if (completion):
        expr.expr = ECall(callee, withCursorSlot(arguments, expr.pos));
      case EArrayDecl(values) if (completion):
        expr.expr = EArrayDecl(withCursorSlot(values, expr.pos));
      case EBlock(statements) if (completion):
        expr.expr = EBlock(withCursorSlot(statements, expr.pos));
      default:
        wrap(expr, DKMarked);
    }
  }

  /**
   * Returns a marked `null` for the empty `{}` section at `pos` when the
   * cursor is inside it, or `null` otherwise. An editor commonly closes a
   * brace as soon as it is typed, so `{|}` is the normal state in which
   * completion is asked for a new child or attribute value; the marked
   * `null` asks Haxe for completion of a new expression, as Haxe itself does
   * for an empty argument list (`loop_el`). A normal build still reports the
   * empty section as an error.
   */
  public function emptySection(pos: Position): Null<Expr> {
    if (!completion || !encloses(pos))
      return null;
    return cursorMarker(Context.getPosInfos(pos).file);
  }

  function cursorMarker(file: String): Expr {
    final slot = Context.makePosition({file: file, min: cursor, max: cursor});
    return {
      expr: EDisplay({expr: EConst(CIdent('null')), pos: slot}, DKMarked),
      pos: slot
    };
  }

  /**
   * Inserts a marked `null` at the cursor, before the first element that
   * starts after it (`loop_el` in `find_before_pos`). The cursor lies in this
   * list but in none of its elements, for example `format(|)` or `[a, |]`.
   */
  function withCursorSlot(elements: Array<Expr>, owner: Position): Array<Expr> {
    final marker = cursorMarker(Context.getPosInfos(owner).file);
    final out: Array<Expr> = [];
    var inserted = false;
    for (element in elements) {
      if (!inserted && Context.getPosInfos(element.pos).min >= cursor) {
        out.push(marker);
        inserted = true;
      }
      out.push(element);
    }
    if (!inserted)
      out.push(marker);
    return out;
  }

  static function wrap(expr: Expr, kind: DisplayKind): Void {
    expr.expr = EDisplay({expr: expr.expr, pos: expr.pos}, kind);
  }

  static function containsDisplayMarker(expr: Expr): Bool {
    var found = false;
    function visit(child: Expr): Void {
      if (found)
        return;
      switch child.expr {
        case EDisplay(_, _):
          found = true;
        default:
          ExprTools.iter(child, visit);
      }
    }
    visit(expr);
    return found;
  }
}
#end
