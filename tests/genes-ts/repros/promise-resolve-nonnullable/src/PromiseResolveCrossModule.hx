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
