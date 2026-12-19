import lib.Types;

/** One branch of a condition. */
class Branch {
  public static function run(): String
    return Use.describe(Math.random() < 2 ? null : Use.current);
}
