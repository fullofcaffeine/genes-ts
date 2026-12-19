import lib.Types;

/** A comparison prints a plain null, so it needs no import. */
class Compare {
  public static function run(): String
    return Use.current == null ? "nothing" : "something";
}
