package inc;

/**
 * Base class used to trigger a typed `cast(...)` (`js.Boot.__cast` ->
 * `js.Boot.__resolveNativeClass` -> `js.Lib.global`) and then remove it while
 * `js.Boot` stays loaded (`genes-f8vc.20`).
 */
class StickyFeatureBase {
  public final tag: String;

  public function new(tag: String) {
    this.tag = tag;
  }
}

/**
 * Covers both forms of Haxe 4.3.7's sticky `m_added_features` leak
 * (`genes-f8vc.20`):
 * - `keep` toggles a typed cast so `js.Boot` gains and loses `__resolveNativeClass`
 *   while staying loaded for `Std.string`.
 * - `rareGlobal` defines `js.Lib.global` and `customFeature` defines a custom
 *   `__define_feature__` inside an `@:overload`-bearing user class that stays
 *   loaded for `keep` when `inc.Leaf2` adds and removes its only calls.
 */
class StickyFeature {
  @:overload(function(v: String): String {})
  public static function overloadedTag(v: String, ?extra: Int): String {
    return extra != null ? '$v:$extra' : v;
  }

  public static function keep(v: StickyFeatureBase): String {
    final raw: Dynamic = v;
    final typed: StickyFeatureBase = /*STICKY_CAST*/ (raw : StickyFeatureBase) /*STICKY_CAST_END*/;
    return overloadedTag(typed.tag) + ':' + customFlag();
  }

  public static function rareGlobal(): String {
    return js.Lib.global != null ? ":g" : ":n";
  }

  public static function customFeature(): String {
    return untyped __define_feature__("inc.StickyFeature.custom", ":cf");
  }

  public static function customFlag(): String {
    return untyped __feature__("inc.StickyFeature.custom", "CF_ON", "CF_OFF");
  }
}
