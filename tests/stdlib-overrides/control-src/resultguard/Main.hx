package resultguard;

import js.lib.RegExp;

@:native("console")
extern class NodeConsole {
  static function log(value: String): Void;
}

/**
  A JavaScript `RegExp` object that also carries the last match, as the
  private storage class of Haxe's `EReg` does.

  Haxe declares `m` as always present. The object has no `m` before the first
  search, and `exec` stores `null` when it finds nothing. Genes therefore
  prints the honest TypeScript type `RegExpExecArray | null` for an optional
  property.
**/
@:native("RegExp")
private extern class TaggedRegExp extends RegExp {
  var m: RegExpMatch;
  var s: String;
}

/**
  Negative control: the old `EReg.matchSub` construct under other names.

  Why: `search` stores a match that can be `null` and returns whether it found
  one. `shift` then writes through the stored match after it tests only that
  `Bool`. This is the statement shape that Haxe 4.3.7 has in `EReg.matchSub`.
  TypeScript cannot connect a `Bool` from another method to the stored value,
  and the typed Haxe program gives Genes no evidence to do so.

  What: `yarn test:stdlib-overrides` compiles this class with Genes and
  requires strict TypeScript to reject the write with one TS2533 error. Genes
  corrected `EReg` with an edit to Haxe source in `src/EReg.js.hx`. That
  correction must not become a compiler rule that accepts this user code
  because of a class name, a method name, a position, or the printed text.

  How: this file has its own classpath and output directory. The main fixture
  never compiles it, because it must fail the type check.
**/
final class Main {
  final tagged: TaggedRegExp;

  public function new(source: String) {
    tagged = new TaggedRegExp(source);
  }

  public function search(subject: String): Bool {
    tagged.m = tagged.exec(subject);
    tagged.s = subject;
    return tagged.m != null;
  }

  public function shift(subject: String, pos: Int): Bool {
    var found = search(subject.substr(pos));
    if (found) {
      tagged.s = subject;
      tagged.m.index += pos;
    }
    return found;
  }

  public static function main(): Void {
    NodeConsole.log("" + new Main("b+").shift("abbcbb", 3));
  }
}
