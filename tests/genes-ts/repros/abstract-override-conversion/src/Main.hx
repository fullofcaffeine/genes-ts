import Conversions;
import Types;

class Main {
  static function main() {
    final values: Array<String> = [
      Conversions.constructed(),
      Conversions.choice(false),
      Conversions.inlineMethod(),
      Conversions.converted(),
      Conversions.generic(),
      Conversions.argument(),
      Href.home(),
      Casts.text("a"),
      Casts.typed("b"),
      Casts.commented("f"),
      Casts.typeChecked("i"),
      Casts.typeCheckedText("j"),
      Casts.typeCheckedGeneric("k"),
      Casts.typeCheckedTwice("l"),
      Casts.doubleParentheses("n"),
      Casts.innerParentheses("o"),
      Casts.regexParenthesis("p)"),
      Casts.regexQuote("q\""),
      Casts.regexComment("r//("),
      Casts.stringOverride({
        text: "s"
      }),
      Started.constructed,
      Started.casted,
      Casts.choice(true, "m"),
      Casts.inlineCall("g"),
      Casts.fromMacro("h"),
      Casts.call("c"),
      Casts.from("d"),
      Casts.argument("e"),
      Casts.once()
    ];
    final other = new Other("other");
    final same = (cast Casts.unrelated(other) : Other) == other;
    final level: Int = Conversions.level();
    js.Browser.console.log(haxe.Json.stringify({
      values: values,
      level: level,
      reads: Casts.readCount(),
      same: same,
      metadata: Conversions.metadata
    }));
  }
}
