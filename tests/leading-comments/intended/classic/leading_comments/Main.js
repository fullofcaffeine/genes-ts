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
 * a conditional. `main` prints one report that both profiles must match.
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

	/**
	 * Prints one deterministic report.
	 *
	 * `js.Syntax.code` is confined to this fixture statement because Haxe has no
	 * target-neutral Node console value. Its sole argument is an already
	 * serialized `String`; it does not take part in the feature under test.
	 */
	static main() {
		const report = Main.translated("Ada");
		const report1 = Main.plain();
		const report2 = Main.grouped(3, 4);
		const report3 = Main.chosen(true) + "|" + Main.chosen(false);
		Main.statement();
		const report4 = {"translated": report, "plain": report1, "grouped": report2, "chosen": report3, "events": Main.events.slice()};
		console.log(JSON.stringify(report4));
	}
	static get __name__() {
		return "leading_comments.Main"
	}
	get __class__() {
		return Main
	}
}


Main.events = []
