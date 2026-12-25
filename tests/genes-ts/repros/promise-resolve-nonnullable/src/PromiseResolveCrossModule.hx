import js.lib.Promise;

typedef CrossReply = {
  final status: Int;
}

typedef CrossUnnarrowedReply = {
  final code: Int;
}

typedef HostReply = {
  @:ts.type("'ok' | 'fail'")
  final status: String;
}

typedef TsOptReply = {
  final status: Int;
  @:ts.optional
  final ?note: String;
}

typedef NativeRenamedReply = {
  @:native("http_status")
  final status: Int;
}

enum abstract Mode(String) {
  var Fast = "fast";
  var Safe = "safe";
}

typedef ModeReply = {
  final mode: Mode;
}

typedef ModeAlias = Mode;

@:ts.type("{ readonly status: 'ok' | 'fail' }")
typedef HostShellReply = {
  final status: String;
}

typedef HostShellReplyAlias = HostShellReply;

typedef GenericSlot<T> = {
  final mode: T;
}

typedef ModeSlot = {
  > GenericSlot<Mode>,
  final ok: Bool;
}

typedef StringSlot = {
  > GenericSlot<String>,
  final ok: Bool;
}

enum abstract Tone(String) {
  var Warm = "warm";
  var Cool = "cool";
}

typedef DualNestedSlot = {
  final a: {
    > GenericSlot<Mode>, final ok: Bool;
  };
  final b: {
    > GenericSlot<Tone>, final ok: Bool;
  };
}

typedef DualNestedStringSlot = {
  final a: {
    > GenericSlot<String>, final ok: Bool;
  };
  final b: {
    > GenericSlot<String>, final ok: Bool;
  };
}

typedef NullableModeSlotAlias = Null<ModeSlot>;

@:ts.type("{ readonly kind: 'widget'; readonly id: string }")
extern class ExternalWidgetA {
  public final kind: String;
  public final id: String;
}

@:ts.type("{ readonly kind: 'widget'; readonly id: string }")
extern class ExternalWidgetB {
  public final kind: String;
  public final id: String;
}

@:ts.type("{ readonly kind: 'other'; readonly id: string }")
extern class ExternalOtherWidget {
  public final kind: String;
  public final id: String;
}

@:keep
class BaseItem {
  public final kind: String;

  public function new(kind: String) {
    this.kind = kind;
  }
}

@:keep
class SubItem extends BaseItem {
  public final extra: Int;

  public function new(kind: String, extra: Int) {
    super(kind);
    this.extra = extra;
  }
}

@:ts.type("((arg: $0) => void)")
extern class ConsumerA<T> {}

@:ts.type("((arg: $0) => void)")
extern class ConsumerB<T> {}

/** Cross-module consumer and contract types for `Promise.resolve` boundary tests. */
@:keep
class PromiseResolveCrossModule {
  public static function consumeToStatus(pending: Promise<CrossReply>): Promise<Int> {
    return pending.then(reply -> reply.status);
  }

  public static function consumeToCode(pending: Promise<CrossUnnarrowedReply>): Promise<Int> {
    return pending.then(reply -> reply.code);
  }
}
