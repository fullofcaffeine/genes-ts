import genes.ts.Unknown;
import js.lib.Promise;

@:keep
class DynamicUnknownProbe {
  public static var cachedDynamic: Dynamic = 123;

  public static function getDynamic(): Dynamic {
    return "dyn-call";
  }

  public static function pairPromise<T>(pending: Promise<T>,
      fallback: T): Promise<T> {
    return pending.then(value -> value == null ? fallback : value);
  }

  public static function completedUnknownFromBoundaryDynamic(raw: Dynamic): Promise<Unknown> {
    return pairPromise(Promise.resolve(Unknown.fromBoundary(raw)),
      Unknown.fromBoundary(42));
  }

  public static function completedUnknownFromDynamicField(): Promise<Unknown> {
    return pairPromise(Promise.resolve(Unknown.fromBoundary(cachedDynamic)),
      Unknown.fromBoundary(42));
  }

  public static function completedUnknownFromDynamicCall(): Promise<Unknown> {
    return pairPromise(Promise.resolve(Unknown.fromBoundary(getDynamic())),
      Unknown.fromBoundary(42));
  }

  public static function completedUnknownFromNarrowedDynamic(raw: Dynamic): Promise<Unknown> {
    if (raw != null) {
      return pairPromise(Promise.resolve(Unknown.fromBoundary(raw)),
        Unknown.fromBoundary(null));
    }
    return Promise.resolve(Unknown.fromBoundary(null));
  }

  public static function completedUnknownFromExternUndefined(): Promise<Unknown> {
    return pairPromise(Promise.resolve(Unknown.fromBoundary(js.Lib.undefined)),
      Unknown.fromBoundary(42));
  }

  public static function completedUnknownFromTypedNullUnknown(): Promise<Unknown> {
    return
      pairPromise(Promise.resolve(Unknown.fromBoundary((null : Null<Unknown>))),
      Unknown.fromBoundary(42));
  }

  public static function completedUnknownFromRawSyntax(): Promise<Unknown> {
    return
      pairPromise(Promise.resolve(Unknown.fromBoundary(js.Syntax.code("123"))),
      Unknown.fromBoundary("ok"));
  }

  public static function completedUnknownFromBoundaryNull(): Promise<Unknown> {
    return pairPromise(Promise.resolve(Unknown.fromBoundary(null)),
      Unknown.fromBoundary(42));
  }

  public static function completedUnknownFromBoundaryString(s: String): Promise<Unknown> {
    return pairPromise(Promise.resolve(Unknown.fromBoundary(s)),
      Unknown.fromBoundary(42));
  }

  static function main() {
    final _ = completedUnknownFromTypedNullUnknown();
  }
}
