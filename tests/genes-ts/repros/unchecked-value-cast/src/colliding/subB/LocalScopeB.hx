package colliding.subB;

import colliding.subA.LocalScopeA;

@:keep
class LocalHelper {
  public final b: Int;

  public function new(b: Int) {
    this.b = b;
  }
}

@:ts.type("LocalHelper")
extern class InlineLocalRefB {}

@:ts.type("import('./RelMod.js').Token")
extern class RelativeImportRefB {}

@:ts.type("import('/root-mod').Token")
extern class RootImportRefB {}

@:keep
class LocalScopeB {
  public static function acceptLocalRef(value: InlineLocalRefB): InlineLocalRefB {
    return value;
  }

  public static function bridgeCrossModuleLocalRef(): Bool {
    final bridged: InlineLocalRefB = acceptLocalRef(cast LocalScopeA.makeLocalRef());
    return bridged != null;
  }

  public static function acceptRelativeRef(value: RelativeImportRefB): RelativeImportRefB {
    return value;
  }

  public static function bridgeCrossModuleRelativeRef(): Bool {
    final _keepRelB = RelMod.makeToken();
    final bridged: RelativeImportRefB = acceptRelativeRef(cast LocalScopeA.makeRelativeRef());
    return bridged != null && _keepRelB != null;
  }
}
