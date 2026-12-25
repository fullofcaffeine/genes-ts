package colliding.subA;

@:keep
class LocalHelper {
  public final a: String;

  public function new(a: String) {
    this.a = a;
  }
}

@:ts.type("LocalHelper")
extern class InlineLocalRefA {}

@:ts.type("import('./RelMod.js').Token")
extern class RelativeImportRefA {}

@:ts.type("import('/root-mod').Token")
extern class RootImportRefA {}

@:keep
class LocalScopeA {
  public static function makeLocalRef(): InlineLocalRefA {
    return cast new LocalHelper("from-a");
  }

  public static function makeRelativeRef(): RelativeImportRefA {
    return cast RelMod.makeToken();
  }
}
