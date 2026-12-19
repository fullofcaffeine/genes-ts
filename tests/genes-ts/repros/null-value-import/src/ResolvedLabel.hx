import js.lib.Promise;
import lib.Types;

/** Here the null has the type of the class, so the output names it. */
class ResolvedLabel {
  public static function run(): String
    return Promise.resolve((null : Label)) == null ? "nothing" : "a promise";
}
