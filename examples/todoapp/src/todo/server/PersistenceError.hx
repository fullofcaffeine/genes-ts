package todo.server;

/**
 * Typed error raised when Todo persistence cannot atomically publish a
 * snapshot to disk.
 */
class PersistenceError extends haxe.Exception {
  public static inline var CODE = "persistence_failed";

  public function new(message: String, ?previous: haxe.Exception) {
    super(message, previous);
  }
}
