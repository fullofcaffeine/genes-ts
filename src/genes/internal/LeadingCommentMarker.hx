package genes.internal;

/**
 * Typed carrier consumed by Genes leading-comment emission.
 *
 * `genes.LeadingComment.value` is the only producer. The generic signature
 * lets Haxe type the value exactly as written, and the extern declaration
 * creates no runtime value: both emitters print the literal comment and then
 * the value in place of the call. Seeing this member in generated output is
 * always a compiler defect.
 */
@:noCompletion
extern class LeadingCommentMarker {
  public static function __emit<T>(comment: String, value: T): T;
}
