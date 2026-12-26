import Types;

/** Inline functions outside the abstract, each with a cast of the author. */
class Routes {
  public final path: String;

  public function new(path: String)
    this.path = path;

  public static inline function of(id: String): Href
    return cast "/x/" + id;

  public inline function href(): Href
    return cast path;
}
