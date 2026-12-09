package;

import genes.LeadingComment;

/** U+2029 PARAGRAPH SEPARATOR is a line terminator in JavaScript. */
class ParagraphSeparator {
  static function main(): Void {
    trace(LeadingComment.value("a\u2029b", "value"));
  }
}
