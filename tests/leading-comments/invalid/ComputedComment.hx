package;

import genes.LeadingComment;

class ComputedComment {
  static function label(note: String): String {
    return LeadingComment.value(note, "value");
  }

  static function main(): Void {
    label("not a literal");
  }
}
