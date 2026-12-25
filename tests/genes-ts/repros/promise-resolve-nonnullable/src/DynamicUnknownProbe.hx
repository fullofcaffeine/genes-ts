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

  @:ts.type("() => number")
  public static var makeNumericDynamic: Void->Dynamic = () -> 7;

  public static function completedUnknownFromNullNarrowedDynamic(raw: Dynamic): Promise<Unknown> {
    if (raw == null) {
      return pairPromise(Promise.resolve(Unknown.fromBoundary(raw)),
        Unknown.fromBoundary(42));
    }
    return Promise.resolve(Unknown.fromBoundary(raw));
  }

  public static function completedUnknownAfterEarlyReturnDynamic(raw: Dynamic): Promise<Unknown> {
    if (raw != null) {
      return Promise.resolve(Unknown.fromBoundary("non-null"));
    }
    return pairPromise(Promise.resolve(Unknown.fromBoundary(raw)),
      Unknown.fromBoundary(42));
  }

  public static function completedUnknownFromTypeofDynamic(raw: Dynamic): Promise<Unknown> {
    if (js.Syntax.typeof(raw) == "string") {
      return pairPromise(Promise.resolve(Unknown.fromBoundary(raw)),
        Unknown.fromBoundary(42));
    }
    return Promise.resolve(Unknown.fromBoundary(raw));
  }

  public static function completedUnknownFromOptionalDynamicField(holder: {
    ?opt: Dynamic
  }): Promise<Unknown> {
    return pairPromise(Promise.resolve(Unknown.fromBoundary(holder.opt)),
      Unknown.fromBoundary(js.Lib.undefined));
  }

  public static function completedUnknownFromOverriddenCallableVar(): Promise<Unknown> {
    return
      pairPromise(Promise.resolve(Unknown.fromBoundary(makeNumericDynamic())),
      Unknown.fromBoundary("fallback"));
  }

  public static function completedUnknownFromBoundaryString(s: String): Promise<Unknown> {
    return pairPromise(Promise.resolve(Unknown.fromBoundary(s)),
      Unknown.fromBoundary(42));
  }

  static function main() {
    final _ = completedUnknownFromTypedNullUnknown();
  }
}
