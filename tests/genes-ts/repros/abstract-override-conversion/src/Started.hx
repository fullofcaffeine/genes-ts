import Types;

/** A class initializer follows the same rules as a method. */
class Started {
  public static var constructed: Href;
  public static var casted: Href;

  static function __init__() {
    constructed = new Href("/x/start");
    casted = cast "authored";
  }
}
