/**
 * Only reads a list. These reads also exist on `readonly T[]`, so the output
 * needs no assertion and must not import `Member`.
 */
@:keep
class DirectorySize {
  public static function count(): Int
    return Directory.all().length;

  public static function firstName(): String
    return Directory.all()[0].name;
}
