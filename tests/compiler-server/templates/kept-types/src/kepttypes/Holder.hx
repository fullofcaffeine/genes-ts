package kepttypes;

/**
 * Three declarations with an open type: `items`, `cache`, and `keep` have no
 * written type, and nothing in this module fixes it. Haxe leaves a monomorph
 * (a type that is not known yet) there.
 *
 * No case edits this file. The after-typing gate edits `HolderUser`, which
 * fixes `items` and `keep` to `Phase` and `cache` to `String` from another
 * module (and later removes those calls again). `WarmMonomorphGuard`
 * invalidates this file when a consumer changes so warm builds match cold
 * byte for byte in both directions (genes-f8vc.15).
 */
@:keep
class Holder {
  public static var items = [];
  public static var cache = [];

  public static function keep(value) {
    return value;
  }
}
