package importlocal;

import genes.js.Async.await;
import js.lib.Promise;

/**
 * Haxe locals that have the same names as import bindings of their module.
 *
 * Why: `Store.jar()` is emitted as `jar()`, a call of the import binding. A
 * local `jar` declared with `let` or `const` in the same JavaScript scope
 * hides that binding from its own initializer and from every nested closure.
 * `const jar = await jar();` then fails at run time with "Cannot access 'jar'
 * before initialization", and strict TypeScript reports TS2448.
 *
 * What: each method below is one case. The first four read the import while a
 * local of the same name is in scope: in an async function, in the same
 * scope, in a closure that declares its own local, only from a closure, and
 * with more than one colliding local. The last two are negative controls: the
 * local and the import read are in unrelated functions, so the local keeps
 * its Haxe name.
 */
class ImportCollision {
  /** The local and the awaited import call are in one async function. */
  @:async
  public static function read(): Promise<Null<String>> {
    final jar = await(Store.jar());
    return jar.get("session");
  }

  /** The outer function and its closure each declare a colliding local. */
  public static function nested(): String {
    final label = Store.label();
    final inner = () -> {
      final label = Store.label() + "!";
      return label;
    };
    return label + inner();
  }

  /** Only the closure reads the import, but the outer local encloses it. */
  public static function closureOnly(): String {
    final label = "outer:";
    final inner = () -> Store.label();
    return label + inner();
  }

  /**
   * Two locals of one function, in different blocks, collide with the same
   * import. Haxe keeps both names because neither block encloses the other.
   */
  public static function several(early: Bool): String {
    if (early) {
      final label = Store.label() + "a";
      return label;
    }
    final label = Store.label() + "b";
    return label;
  }

  /**
   * The renamed local must not take the name of a local declared later in
   * the same function. Classic keeps `label_1` as written, so the rename
   * skips it.
   */
  public static function laterSuffix(early: Bool): String {
    if (early)
      return Store.label();
    final label = "other";
    final label_1 = "x";
    return label + label_1;
  }

  /** The same, with the authored `label_1` declared first. */
  public static function earlierSuffix(): String {
    final label_1 = "x";
    final label = Store.label();
    return label + label_1;
  }

  /**
   * A closure declares `label_1` and reads the outer renamed local. The
   * outer rename must not give the closure's local a name it hides.
   */
  public static function closureSuffix(): String {
    final label = Store.label();
    final inner = () -> {
      final label_1 = "y";
      return label + label_1;
    };
    return inner();
  }

  /**
   * A closure renames its own local and reads the enclosing `label_1`. The
   * closure's rename must not hide that enclosing local.
   */
  public static function enclosingSuffix(): String {
    final label_1 = "x";
    final inner = () -> {
      final label = Store.label();
      return label + label_1;
    };
    return inner();
  }

  /** Negative control: no import read can see this local. */
  public static function unrelated(): String {
    final label = "plain";
    return label;
  }

  /** Negative control: the closure's local cannot see the outer read. */
  public static function innerLocalOnly(): String {
    final inner = () -> {
      final label = "inner";
      return label;
    };
    return Store.label() + inner();
  }
}
