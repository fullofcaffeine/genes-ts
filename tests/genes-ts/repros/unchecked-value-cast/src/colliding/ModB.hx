package colliding;

import colliding.ModA.AliasDynamic as Bar;

private typedef Hidden = Int;

@:ts.type("LocalScopedType")
typedef ScopedAliasB = {
  final id: String;
}

class ModB {
  public static var intHidden: Hidden = 1;
  public static var aliasDynamicBar: Bar = null;
}
