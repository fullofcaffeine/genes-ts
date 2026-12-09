package;

import genes.LeadingComment;

/** Only NO-BREAK SPACE characters: the comment would print as blank text. */
class BlankComment {
  static function main(): Void {
    trace(LeadingComment.value("\u00a0\u00a0", "value"));
  }
}
