package;

import genes.LeadingComment;

class InterpolatedComment {
  static function label(name: String): String {
    return LeadingComment.value('translators: $name', "value");
  }

  static function main(): Void {
    label("interpolated");
  }
}
