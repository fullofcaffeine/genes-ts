package enumpayload;

private enum Selection<T> {
  Selected(value: T);
  Rejected(message: String);
}

private enum abstract Mode(String) {
  var Fast = "fast";
  var Safe = "safe";
}

/** Static value expressions must keep branch selection, types, and single evaluation. */
class StaticSelection {
  static var calls = 0;
  static final selected = switch choose(#if static_selection_failure false #else true #end) {
      case Selected(value): value;
      case Rejected(message): throw message;
    };
  static final rejected = switch choose(false) {
      case Selected(_): throw "wrong branch";
      case Rejected(message): message;
    };
  static final modeLabel: String = switch pickMode() {
      case Fast: "fast-mode";
      case Safe: "safe-mode";
    };
  static final guarded: String = calls > 0 ? "guarded" : throw "no calls";

  static function choose(accept: Bool): Selection<String> {
    calls++;
    return accept ? Selected("selected" + calls) : Rejected("rejected" + calls);
  }

  static function pickMode(): Mode {
    return Fast;
  }

  public static function result(): String {
    return
      [selected, rejected, modeLabel, guarded, Std.string(calls)].join(":");
  }
}
