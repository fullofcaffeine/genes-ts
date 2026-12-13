import {Register} from "../genes/Register.js"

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
 * a conditional; `awaited` marks a native `await`, which prints as a unary
 * expression and must stay grouped under `.length`. `main` prints one report
 * that both profiles must match.
 */
export const Main = Register.hxClasses()["leading_comments.Main"] =
class Main {
	static greet(name) {
		Main.events.push(name);
		return "Hello " + name;
	}
	static translated(name) {
		return /* translators: %1$s: a person's name */ Main.greet(name);
	}
	static plain() {
		return Main.greet("plain");
	}
	static grouped(a, b) {
		return 2 * /* a sum, kept as one operand */ (a + b);
	}
	static kindLength(value) {
		return /* kind */ (typeof(value)).length;
	}
	static rawSum() {
		return 2 * /* raw sum */ (3 + 4);
	}
	static statement() {
		/* called for its effect */ Main.greet("statement");
	}
	static chosen(flag) {
		if (flag) {
			return /* translators: the first choice */ Main.greet("first");
		} else {
			return Main.greet("second");
		};
	}
	static async awaited() {
		return /* an awaited value */ (await Promise.resolve("abcd")).length;
	}

	/**
	 * Prints one deterministic report.
	 *
	 * This final `js.Syntax.code` prints the report because Haxe has no
	 * target-neutral Node console value. Its sole argument is an already
	 * serialized `String`; it does not take part in the feature under test.
	 */
	static main() {
		const translated = Main.translated("Ada");
		const plain = Main.plain();
		const grouped = Main.grouped(3, 4);
		const chosen = Main.chosen(true) + "|" + Main.chosen(false);
		Main.statement();
		const events = Main.events.slice();
		Main.awaited().then(function (length) {
			const report = {"translated": translated, "plain": plain, "grouped": grouped, "kindLength": Main.kindLength("x"), "rawSum": Main.rawSum(), "chosen": chosen, "awaited": length, "events": events};
			return console.log(JSON.stringify(report));
		});
	}
	static get __name__() {
		return "leading_comments.Main"
	}
	get __class__() {
		return Main
	}
}


Main.events = []
