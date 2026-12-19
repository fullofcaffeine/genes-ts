import lib.Types;

/** An assignment. */
class Assign {
  public static function run(): String {
    Use.current = null;
    return Use.describe(Use.current);
  }
}
