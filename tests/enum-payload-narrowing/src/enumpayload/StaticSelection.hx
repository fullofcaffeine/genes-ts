package enumpayload;

private enum Selection<T> {
  Selected(value: T);
  Rejected(message: String);
}

private enum abstract Mode(String) to String {
  var Fast = "fast";
  var Safe = "safe";
}

private typedef NativeRecord = {
  @:native("my-key") final myKey: String;
}

/** Static and instance value expressions must keep branch selection, types, and single evaluation. */
class StaticSelection {
  static var calls = 0;
  static final selected = switch choose(#if static_selection_failure false #else true #end) {
      case Selected(value): value;
      case Rejected(message): throw message;
    };
  static final rejected = switch choose(false) {
      case Selected(_): (throw "wrong branch");
      case Rejected(message): message;
    };
  static final modeLabel: String = switch pickMode() {
      case Fast: "fast-mode";
      case Safe: "safe-mode";
    };
  static final chosenMode: Mode = switch choose(true) {
      case Selected(_): Fast;
      case Rejected(message): throw message;
    };
  static final optionalMode: Null<Mode> = switch choose(true) {
      case Selected(_): Safe;
      case Rejected(message): throw message;
    };
  static final nativeRecord: NativeRecord = switch choose(true) {
      case Selected(value): {myKey: value};
      case Rejected(message): throw message;
    };
  static final guarded: String = calls > 0 ? "guarded" : throw "no calls";

  final tag: String;

  function new(tag: String) {
    this.tag = tag;
  }

  @:analyzer(ignore)
  static function returnMode(accept: Bool): Mode {
    return switch choose(accept) {
      case Selected(_): Fast;
      case Rejected(message): throw message;
    };
  }

  /** Preserves lexical `this`, closed enum-abstract return types, and value `try/catch` under `@:analyzer(ignore)`. */
  @:analyzer(ignore)
  function instanceSummary(accept: Bool): String {
    final mode: Mode = returnMode(accept);
    final recovered = try {
      final prefix = this.tag;
      prefix + ":" + mode;
    } catch (e:Dynamic) {
      "err:" + Std.string(e);
    };
    return recovered;
  }

  static function choose(accept: Bool): Selection<String> {
    calls++;
    return accept ? Selected("selected" + calls) : Rejected("rejected" + calls);
  }

  static function pickMode(): Mode {
    return Fast;
  }

  public static function result(): String {
    final inst = new StaticSelection("inst");
    return [
      selected,
      rejected,
      modeLabel,
      chosenMode,
      optionalMode == null ? "null" : (optionalMode : String),
      nativeRecord.myKey,
      guarded,
      inst.instanceSummary(true),
      Std.string(calls)
    ].join(":");
  }
}
