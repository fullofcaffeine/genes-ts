package kepttypes;

/**
 * A class with an inline constructor and an `Array<Phase>` field. Haxe
 * replaces each use of `new Phases(...)` with one local for each field.
 */
class Phases {
  public final all: Array<Phase>;

  public inline function new(all: Array<Phase>) {
    this.all = all;
  }
}

/**
 * No module imports this one; the after-typing gate names it on the command
 * line. Its methods exercise Haxe's post-typing `Filters.inline_constructors`
 * local scalarization on an inline constructor (`phases_all`), an object
 * literal (`obj_items`), a `TBlock` object initializer (`blockObj_items`), a
 * bare inline object access (`inlobj_items`), a bare indexed array literal
 * (`picked`), and an array literal (`lit_0` / `lit_1`).
 *
 * `SignatureCache.onGenerateTypes` captures those post-filter locals before
 * Haxe saves class state or runs DCE, so cold and warm builds (`plain`,
 * `measure`, `reuse`, and `compare`) emit the exact same closed literal types
 * byte for byte (genes-f8vc.15).
 */
@:keep
class Looper {
  public static function done(idx: Int = 0): Int {
    final phases = new Phases([Draft, Done]);
    final obj = {items: [Phase.Draft, Phase.Done]};
    final blockObj = {
      final dummy = 1;
      {items: [Phase.Draft, Phase.Done]};
    };
    final lit = [Phase.Draft, Phase.Done];
    var count = 0;
    for (phase in phases.all)
      if (phase == Done)
        count++;
    for (phase in obj.items)
      if (phase == Done)
        count++;
    for (phase in blockObj.items)
      if (phase == Done)
        count++;
    for (phase in ({items: [Phase.Draft, Phase.Done]}).items)
      if (phase == Done)
        count++;
    final picked = ([[Phase.Draft], [Phase.Done]])[idx];
    if (picked != null && picked.length > 0 && picked[0] == Phase.Done)
      count++;
    if (lit[0] == Phase.Draft && lit[1] == Phase.Done)
      count++;
    return count;
  }
}
