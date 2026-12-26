package shelf;

/**
 * Declares an enum abstract whose value name (`Tally`) collides with the
 * sibling component `shelf.Tally`, used by positive remediation controls for
 * `GTS-HXX-TAG-007` (genes-562s.13).
 */
enum abstract ButtonVariant(String) to String {
  final Tally = "section";
}

class Button {
  public static function label(): String {
    return "button";
  }
}
