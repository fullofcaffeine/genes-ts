import {Exception} from "../../haxe/Exception.js"
import {Register} from "../../genes/Register.js"

/**
 * Typed error raised when Todo persistence cannot atomically publish a
 * snapshot to disk.
 */
export class PersistenceError extends (Register.inherits(Exception) as typeof Exception) {
	constructor(message: string, previous: Exception | null = null) {
		// @ts-ignore
		super(message, previous);
	}
	[Register.new](...args: never[]): void;
	[Register.new](message: string, previous: Exception | null = null): void {
		Register.unsafeCast<Function>(super[Register.new]).call(this, message, previous);
	}
	static get __name__(): string {
		return "todo.server.PersistenceError"
	}
	static get __super__(): Function {
		return Exception
	}
	get __class__(): Function {
		return PersistenceError
	}
}
Register.setHxClass("todo.server.PersistenceError", PersistenceError);
