import {ValueException} from "./ValueException.js"
import {Register} from "../genes/Register.js"

/**
 * Base class for exceptions.
 *
 * If this class (or derivatives) is used to catch an exception, then
 * `haxe.CallStack.exceptionStack()` will not return a stack for the exception
 * caught. Use `haxe.Exception.stack` property instead:
 * ```haxe
 * try {
 * throwSomething();
 * } catch(e:Exception) {
 * trace(e.stack);
 * }
 * ```
 *
 * Custom exceptions should extend this class:
 * ```haxe
 * class MyException extends haxe.Exception {}
 * //...
 * throw new MyException('terrible exception');
 * ```
 *
 * `haxe.Exception` is also a wildcard type to catch any exception:
 * ```haxe
 * try {
 * throw 'Catch me!';
 * } catch(e:haxe.Exception) {
 * trace(e.message); // Output: Catch me!
 * }
 * ```
 *
 * To rethrow an exception just throw it again.
 * Haxe will try to rethrow an original native exception whenever possible.
 * ```haxe
 * try {
 * var a:Array<Int> = null;
 * a.push(1); // generates target-specific null-pointer exception
 * } catch(e:haxe.Exception) {
 * throw e; // rethrows native exception instead of haxe.Exception
 * }
 * ```
 */
export class Exception extends (Register.inherits(() => globalThis.Error, true) as typeof globalThis.Error) {
	constructor(message: string, previous: Exception | null = null, $native: unknown | null = null) {
		// @ts-ignore
		super(message, previous, $native);
	}
	declare message: string;
	declare ["native"]: unknown;
	declare __skipStack: number;
	declare __nativeException: unknown;
	declare __previousException: Exception | null;
	[Register.new](...args: never[]): void;
	[Register.new](message: string, previous: Exception | null = null, $native: unknown | null = null): void {
		globalThis.Error.call(this, message);
		this.message = message;
		this.__previousException = previous;
		this.__nativeException = ($native != null) ? $native : this;
	}

	/**
	 * Returns exception message.
	 */
	toString(): string {
		return this.get_message();
	}
	get_message(): string {
		return this.message;
	}
	get_native(): unknown {
		return this.__nativeException;
	}
	static caught(value: unknown): Exception {
		if (((value) instanceof Exception)) {
			return value;
		} else if (((value) instanceof globalThis.Error)) {
			return new Exception(value.message, null, value);
		} else {
			return new ValueException(value, null, value);
		};
	}
	static thrown(value: unknown): unknown {
		if (((value) instanceof Exception)) {
			return value.get_native();
		} else if (((value) instanceof globalThis.Error)) {
			return value;
		} else {
			const e: ValueException = new ValueException(value);
			return e;
		};
	}
	static get __name__(): string {
		return "haxe.Exception"
	}
	static get __super__(): Function {
		return globalThis.Error
	}
	get __class__(): Function {
		return Exception
	}
}
Register.setHxClass("haxe.Exception", Exception);

Register.seedProtoField(Exception, "message");

Register.seedProtoField(Exception, "native");

Register.seedProtoField(Exception, "__skipStack");

Register.seedProtoField(Exception, "__nativeException");

Register.seedProtoField(Exception, "__previousException");
