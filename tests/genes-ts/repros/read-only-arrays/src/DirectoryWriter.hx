import Directory.WritableDirectory;

/**
 * Writes through a cast to an object type of another module.
 *
 * The assertion must print the name `WritableDirectory`. Its fields would name
 * `Member`, which this module does not import.
 */
@:keep
class DirectoryWriter {
  public static function clear(): Int {
    (cast Directory.frozen : WritableDirectory).items.pop();
    (cast Directory.frozen : WritableDirectory).items = [];
    return Directory.frozen.items.length;
  }
}
