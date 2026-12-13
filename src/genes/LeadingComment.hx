package genes;

#if macro
import haxe.macro.Context;
import haxe.macro.Expr;
#end

/**
 * Prints a block comment directly before one emitted expression.
 *
 * Why: some tools read generated JavaScript and look for a comment attached
 * to one particular expression. A gettext extractor such as WordPress's
 * `wp i18n make-pot` reads a `translators:` comment just before a translation
 * call, and bundlers read `@__PURE__` just before a call. Haxe has no
 * expression comments, so until now the only way to write one was
 * `js.Syntax.code`, which bypasses typing for the whole expression.
 *
 * What: `LeadingComment.value("translators: %1$s: a name", greet(name))`
 * emits the text as a block comment, followed by a space and `greet(name)`,
 * in both TypeScript and classic JavaScript. The value keeps its Haxe type and
 * is evaluated exactly once, where it was written; no helper call, import, or
 * runtime value exists. A value that is not a primary expression, such as
 * `a + b`, is printed in parentheses so it stays one operand. The comment must
 * be a string literal on one line that holds text and cannot end the block
 * comment early.
 *
 * How: the macro checks the comment and returns a call of the typed extern
 * marker `genes.internal.LeadingCommentMarker.__emit`. Both emitters recognize
 * that exact marker and print the comment and the value in its place
 * (`ExprEmitter.emitLeadingCommentCall`).
 *
 * See also `docs/typescript-target/INTEROP.md#leading-comments`.
 */
class LeadingComment {
  /**
   * Returns `value`, printed after `comment` as a block comment.
   *
   * Errors at the call: a comment that is not a string literal (or is a
   * single-quoted string with `$`, which Haxe would interpolate), one that is
   * empty, one with a line break or other control character, one that would
   * end the block comment, and use without the active Genes JS generator.
   */
  public static macro function value(comment: ExprOf<String>,
      value: Expr): Expr {
    final callPos = Context.currentPos();
    if (!Context.defined('js')
      || !Context.defined(genes.CompilerInternal.GENERATOR_ACTIVE_DEFINE)) {
      Context.error('[GENES-LEADING-COMMENT-TARGET-001] LeadingComment.value requires the active Genes JS generator.',
        callPos);
    }
    final text = switch comment.expr {
      case EConst(CString(text, DoubleQuotes)): text;
      case EConst(CString(text, SingleQuotes)) if (text.indexOf("$") < 0): text;
      default:
        Context.error('[GENES-LEADING-COMMENT-AUTHORING-001] LeadingComment.value expects the comment as a string literal, '
          + 'not a computed or interpolated String.',
          comment.pos);
    };
    final problem = genes.CompilerInternal.leadingCommentProblem(text);
    if (problem != null)
      Context.error('[GENES-LEADING-COMMENT-AUTHORING-002] LeadingComment.value comment $problem.',
        comment.pos);
    return
      macro @:pos(callPos) genes.internal.LeadingCommentMarker.__emit($v{text},
        $value);
  }
}
