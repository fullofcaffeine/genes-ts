package;

import genes.LeadingComment;

/** U+2028 LINE SEPARATOR is a line terminator in JavaScript. */
class LineSeparator {
  static function main(): Void {
    trace(LeadingComment.value("a\u2028b", "value"));
  }
}
