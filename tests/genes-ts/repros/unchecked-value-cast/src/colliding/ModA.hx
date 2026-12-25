package colliding;

private typedef Hidden = Dynamic;
typedef AliasDynamic = Dynamic;

@:native("SameNativeTwin")
@:ts.type("unknown")
extern class NativeUnknown {}

@:native("SameNativeTwin")
extern class NativePlain {}

@:native("String")
@:ts.type("unknown")
extern class NativeStringUnknown {}

@:ts.type("LocalScopedType")
typedef ScopedAliasA = {
  final id: String;
}

class ModA {
  public static var dynamicHidden: Hidden = null;
  public static var publicIntBar: Bar = 1;
  public static var nativeUnknown: NativeUnknown;
  public static var nativePlain: NativePlain;
  public static var nativeStringUnknown: NativeStringUnknown;
}
