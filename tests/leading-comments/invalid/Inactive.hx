package;

import genes.LeadingComment;

/** Built with `-D genes.disable`: without the Genes generator nothing would print the comment. */
class Inactive {
  static function main(): Void {
    trace(LeadingComment.value("a note", "value"));
  }
}
