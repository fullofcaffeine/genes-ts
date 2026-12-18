/**
 * Reads a list without naming its element type.
 *
 * Haxe inlines `iterator()` onto the plain array, so the generated assertion
 * is the only place in this module that names `Member`. The module must still
 * import it.
 */
@:keep
class DirectoryReader {
  public static function hasEntries(): Bool
    return isIterator(Directory.all().iterator());

  static function isIterator(value: Any): Bool
    return Reflect.hasField(value, "current");
}
