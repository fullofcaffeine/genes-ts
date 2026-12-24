package stdliboverrides;

import haxe.Exception;

/**
  Checks `EReg.matchSub`, which searches one part of a string.

  Why: `matchSub` has two implementations. A pattern with the global `g` flag
  searches the complete string from a start index. A pattern without that flag
  searches a copied substring and then moves the stored match position back
  into the complete string. Only the second path writes `r.m.index += pos`,
  the statement that strict TypeScript rejected before Genes owned
  `src/EReg.js.hx`.

  What: every expected value below is written by hand from the documented
  `EReg` contract. It is not computed by another regular-expression call, so
  the same table is a valid oracle for official Haxe JavaScript, classic Genes
  JavaScript, and Genes TypeScript.

  How: each case runs with and without the `g` flag, because both
  implementations must report the same position in the complete string. A
  mismatch throws and fails the runtime check of `yarn test:stdlib-overrides`.

  See also: `docs/STDLIB_OVERRIDES.md`, section "Substring matches without a
  hidden null".
**/
final class SubstringMatching {
  public static function verify(): Void {
    for (global in [false, true]) {
      final label = global ? "global" : "non-global";
      // Each case builds a new pattern. A reused pattern would keep the
      // match of an earlier case and could hide a wrong position.
      // No length: search from index 3 to the end of the string.
      expectMatch(label + " without len", pattern(global), "abbcbb", 3, -1, {
        text: "bb",
        pos: 4,
        len: 2,
        left: "abbc",
        right: ""
      });
      // With a length: search only "cb". The text to the right still comes
      // from the complete string.
      expectMatch(label + " with len", pattern(global), "abbcbbb", 3, 2, {
        text: "b",
        pos: 4,
        len: 1,
        left: "abbc",
        right: "bb"
      });
      // A zero start index must not move the position.
      expectMatch(label + " at index 0", pattern(global), "bbc", 0, -1, {
        text: "bb",
        pos: 0,
        len: 2,
        left: "",
        right: "c"
      });
      expectNoMatch(label + " without len", pattern(global), "abbc", 3, -1);
      expectNoMatch(label + " with len", pattern(global), "abbcab", 3, 2);
    }

    // `EReg.map` finds every match through `matchSub` and `matchedPos`.
    expectText("global map", ~/b+/g.map("abbcb", _ -> "X"), "aXcX");
    expectText("non-global map", ~/b+/.map("abbcb", _ -> "X"), "aXcb");

    // A plain `match` with capture groups reads the same stored state.
    final groups = ~/(a+)(b+)/;
    if (!groups.match("xaabbby"))
      throw "groups: expected a match";
    expectText("groups whole", groups.matched(0), "aabbb");
    expectText("groups second", groups.matched(2), "bbb");
    expectText("groups left", groups.matchedLeft(), "x");
    expectText("groups right", groups.matchedRight(), "y");
    expectText("replace", ~/b+/g.replace("abbcb", "X"), "aXcX");
    // `EReg.split` and `EReg.escape` are deliberately not called. The test
    // script requires the default `-dce std` mode to remove both from the
    // generated class, as it does for the official module.
  }

  static function pattern(global: Bool): EReg {
    return global ? ~/b+/g : ~/b+/;
  }

  static function expectMatch(label: String, regex: EReg, subject: String,
      pos: Int, len: Int, expected: ExpectedMatch): Void {
    final found = len < 0 ? regex.matchSub(subject,
      pos) : regex.matchSub(subject, pos, len);
    if (!found)
      throw label + ": expected a match";
    final position = regex.matchedPos();
    expectText(label + " matched", regex.matched(0), expected.text);
    expectText(label + " pos", "" + position.pos, "" + expected.pos);
    expectText(label + " len", "" + position.len, "" + expected.len);
    expectText(label + " left", regex.matchedLeft(), expected.left);
    expectText(label + " right", regex.matchedRight(), expected.right);
  }

  static function expectNoMatch(label: String, regex: EReg, subject: String,
      pos: Int, len: Int): Void {
    final found = len < 0 ? regex.matchSub(subject,
      pos) : regex.matchSub(subject, pos, len);
    if (found)
      throw label + ": expected no match";
    // After a failed search there is no stored match to describe.
    var message = "";
    try {
      regex.matchedPos();
    } catch (error:Exception) {
      message = error.message;
    }
    expectText(label + " matchedPos failure", message, "No string matched");
  }

  static function expectText(label: String, actual: String,
      expected: String): Void {
    if (actual != expected)
      throw label + ": expected " + expected + " but found " + actual;
  }
}

/** The hand-written result of one successful `matchSub` call. **/
typedef ExpectedMatch = {
  final text: String;
  final pos: Int;
  final len: Int;
  final left: String;
  final right: String;
}
