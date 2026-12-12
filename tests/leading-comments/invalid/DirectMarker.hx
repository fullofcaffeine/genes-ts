package;

/**
 * Calls the internal marker directly with text the public macro refuses, so
 * the emitter's own check must stop the build before output is published.
 */
class DirectMarker {
  static function main(): Void {
    trace(genes.internal.LeadingCommentMarker.__emit("closes */ early",
      "value"));
  }
}
