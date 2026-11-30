package inc;

import inc.AliasShape as InlinePt;

/**
 * Imports `inc.AliasShape` under the same alias name (`InlinePt`) as
 * `inc.AliasInline`. Used to verify that `TypedModuleInventory.collectTypeImportAliases`
 * checks `def.module == module` rather than deduplicating by `ref.toString()`,
 * which collides across modules that choose the same alias name in Haxe 4.3.7.
 */
class AliasInlinePeer {
  public static function peer(): InlinePt {
    return {id: 5};
  }
}
