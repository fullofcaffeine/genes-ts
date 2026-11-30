package inc;

import inc.AliasShape as InlinePt;
import inc.AliasShape as InlineBodyPt;

/**
 * Exercises pre-DCE import-alias capture (genes-cil5). Only the inline helpers
 * `make` (in its return type) and `bodyOnly` (only inside its body) name
 * `InlinePt` and `InlineBodyPt`. When `inc.AliasUser` calls them, Haxe inlines
 * both and dead-code elimination removes them while keeping the class for
 * `label`. `SignatureCache` captures these module-owned typedef references
 * before DCE inside its `KeptBuckets` bucket so warm requests stay on the
 * recorded walk path and replay clean modules.
 */
class AliasInline {
  // Declared before `make()` so pre-DCE and post-DCE alias walks visit
  // `inc.AliasInlinePeer`'s `InlinePt` (same `ref.toString()`) before
  // `inc.AliasInline`'s own `InlinePt`.
  public static function peerShape() {
    return AliasInlinePeer.peer();
  }

  public static inline function make(): InlinePt {
    return {id: 3};
  }

  public static inline function bodyOnly(): Int {
    final local: InlineBodyPt = {id: 4};
    return local.id;
  }

  public static function label(): String {
    return "inline";
  }
}
