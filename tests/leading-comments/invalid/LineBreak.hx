package;

import genes.LeadingComment;

class LineBreak {
  static function main(): Void {
    trace(LeadingComment.value("first line\nsecond line", "value"));
  }
}
