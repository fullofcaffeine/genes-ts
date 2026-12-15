import js.lib.Promise;
import js.lib.Promise.Thenable;

typedef Reply = {
  final status: Int;
}

typedef ReplyAlias = Reply;

typedef ReplyWithNote = {
  final status: Int;
  final ?note: String;
}

/**
 * Verifies non-nullable values, nullable values, explicit `null`, and thenables
 * flowing through `Promise.resolve`.
 */
@:keep
class PromiseResolveProbe {
  public static function completed(result: Reply): Promise<Reply> {
    return Promise.resolve(result);
  }

  public static function completedInline(result: {final status: Int;}): Promise<{final status: Int;}> {
    return Promise.resolve(result);
  }

  public static function completedLiteral(): Promise<Reply> {
    return Promise.resolve({status: 200});
  }

  public static function completedOptionalLiteral(): Promise<ReplyWithNote> {
    return Promise.resolve(({status: 201} : ReplyWithNote));
  }

  public static function completedAlias(result: ReplyAlias): Promise<Reply> {
    return Promise.resolve(result);
  }

  public static function completedArray(items: Array<{final status: Int;}>): Promise<Array<{final status: Int;}>> {
    return Promise.resolve(items);
  }

  public static function completedNarrowed(result: Null<Reply>): Promise<Reply> {
    if (result != null)
      return Promise.resolve(result);
    return Promise.resolve({status: 0});
  }

  public static function completedDynamic(raw: Dynamic): Promise<Reply> {
    return Promise.resolve(raw);
  }

  public static function completedNullable(result: Null<Reply>): Promise<Null<Reply>> {
    return Promise.resolve(result);
  }

  public static function completedExplicitNull(): Promise<Null<Reply>> {
    return Promise.resolve(null);
  }

  public static function completedThenable(thenable: Thenable<Reply>): Promise<Reply> {
    return Promise.resolve(thenable);
  }

  public static function completedPromise(pending: Promise<Reply>): Promise<Reply> {
    return Promise.resolve(pending);
  }

  static function main() {
    PromiseResolveBoundaryProbe.validate();
    final reply: Reply = {status: 200};
    final _ = completed(reply);
  }
}
