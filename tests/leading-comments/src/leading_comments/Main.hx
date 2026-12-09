package leading_comments;

import genes.LeadingComment;

/**
 * Leading block comments on emitted expressions, in both output profiles.
 *
 * Why: tools such as gettext extractors read a comment just before one call
 * in the generated JavaScript, so the comment must lead exactly that call and
 * nothing else may change: the value keeps its type, runs once where it was
 * written, and keeps its meaning when it is an operand.
 *
 * What: `translated` marks a call; `plain` is an unmarked call right after
 * it; `grouped` marks a non-primary value that must stay one operand;
 * `statement` marks a call used as a statement; `chosen` marks one branch of
 * a conditional. `main` prints one report that both profiles must match.
 */
class Main {
  static var events: Array<String> = [];

  static function greet(name: String): String {
    events.push(name);
    return 'Hello $name';
  }

  @:keep
  public static function translated(name: String): String {
    return LeadingComment.value("translators: %1$s: a person's name",
      greet(name));
  }

  @:keep
  public static function plain(): String {
    return greet("plain");
  }

  @:keep
  public static function grouped(a: Int, b: Int): Int {
    return 2 * LeadingComment.value("a sum, kept as one operand", a + b);
  }

  @:keep
  public static function statement(): Void {
    LeadingComment.value("called for its effect", greet("statement"));
  }

  @:keep
  public static function chosen(flag: Bool): String {
    return flag ? LeadingComment.value("translators: the first choice",
      greet("first")) : greet("second");
  }

  /**
   * Prints one deterministic report.
   *
   * `js.Syntax.code` is confined to this fixture statement because Haxe has no
   * target-neutral Node console value. Its sole argument is an already
   * serialized `String`; it does not take part in the feature under test.
   */
  public static function main(): Void {
    final report = {
      translated: translated("Ada"),
      plain: plain(),
      grouped: grouped(3, 4),
      chosen: chosen(true) + "|" + chosen(false),
      events: {
        statement();
        events.copy();
      }
    };
    js.Syntax.code('console.log({0})', haxe.Json.stringify(report));
  }
}
