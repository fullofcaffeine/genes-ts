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
export class Main {
	declare static events: string[];
	static greet(name: string): string {
		Main.events.push(name);
		return "Hello " + name;
	}
	static translated(name: string): string {
		return /* translators: %1$s: a person's name */ Main.greet(name);
	}
	static plain(): string {
		return Main.greet("plain");
	}
	static grouped(a: number, b: number): number {
		return 2 * /* a sum, kept as one operand */ (a + b);
	}
	static statement(): void {
		/* called for its effect */ Main.greet("statement");
	}
	static chosen(flag: boolean): string {
		if (flag) {
			return /* translators: the first choice */ Main.greet("first");
		} else {
			return Main.greet("second");
		};
	}
	static async awaited(): globalThis.Promise<number> {
		return /* an awaited value */ (await globalThis.Promise.resolve("abcd")).length;
	}

	/**
	 * Prints one deterministic report.
	 *
	 * `js.Syntax.code` is confined to this fixture statement because Haxe has no
	 * target-neutral Node console value. Its sole argument is an already
	 * serialized `String`; it does not take part in the feature under test.
	 */
	static main(): void {
		const translated: string = Main.translated("Ada");
		const plain: string = Main.plain();
		const grouped: number = Main.grouped(3, 4);
		const chosen: string = Main.chosen(true) + "|" + Main.chosen(false);
		Main.statement();
		const events: string[] = Main.events.slice();
		Main.awaited().then(function (length: number) {
			const report: {
				awaited: number,
				chosen: string,
				events: string[],
				grouped: number,
				plain: string,
				translated: string
			} = {"translated": translated, "plain": plain, "grouped": grouped, "chosen": chosen, "awaited": length, "events": events};
			return console.log(JSON.stringify(report));
		});
	}
	static get __name__(): string {
		return "leading_comments.Main"
	}
	get __class__(): Function {
		return Main
	}
}
Register.setHxClass("leading_comments.Main", Main);


Main.events = []
