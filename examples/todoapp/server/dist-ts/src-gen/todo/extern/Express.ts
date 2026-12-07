import {Exception} from "../../haxe/Exception.js"
import {Register} from "../../genes/Register.js"

/**
 * Options used by the Todoapp's JSON parser boundary.
 */
export type ExpressJsonOptions = {
	strict: boolean
}

export type ExpressNext = ((arg0: unknown) => void)

export type ExpressHandler = ((req: ExpressRequest, res: ExpressResponse) => void)

export type ExpressRouteHandler = ((req: ExpressRequest, res: ExpressResponse, next: ExpressNext) => void)

export type ExpressAsyncHandler = ((req: ExpressRequest, res: ExpressResponse) => globalThis.Promise<void>)

/**
 * Express' four-argument error-handler shape.
 *
 * Express uses the callback arity at runtime to distinguish this from an
 * ordinary route. `error` stays unknown until the application identifies the
 * specific middleware failure, and `next` preserves errors it does not own.
 */
export type ExpressErrorHandler = ((error: unknown, req: ExpressRequest, res: ExpressResponse, next: ExpressNext) => void)

/**
 * Adapts async Haxe route handlers to Express 4's callback error boundary.
 *
 * Express 4 ignores Promises returned from route callbacks; awaiting inside
 * this boundary forwards rejected Promises to `next` without leaking `unknown`
 * into ordinary application modules.
 */
export class ExpressAsync {
	static route(handler: ExpressAsyncHandler): ExpressRouteHandler {
		return function (req: ExpressRequest, res: ExpressResponse, next: ExpressNext) {
			ExpressAsync.runRoute(handler, req, res, next);
		};
	}
	static async runRoute(handler: ExpressAsyncHandler, req: ExpressRequest, res: ExpressResponse, next: ExpressNext): globalThis.Promise<void> {
		try {
			await handler(req, res);
		}catch (_g) {
			const error: Exception = Exception.caught(_g);
			next(error.get_native());
		};
		return;
	}
	static get __name__(): string {
		return "todo.extern.ExpressAsync"
	}
	get __class__(): Function {
		return ExpressAsync
	}
}
Register.setHxClass("todo.extern.ExpressAsync", ExpressAsync);

/**
 * Express application interface.
 *
 * `@:ts.type(...)` is critical here:
 * - It makes the generated TS refer to the real `express.Application` type.
 * - This keeps the example idiomatic for TS consumers and avoids `any`.
 */
export type ExpressApp = import('express').Application

/**
 * Request object (subset).
 *
 * Notes:
 * - We keep `params` as a `DynamicAccess<String>` because Express exposes it as a
 *   string-keyed bag.
 * - `body` stays `Unknown` until the route's decoder has checked its runtime
 *   shape. This prevents an Express `any` default from leaking into ordinary
 *   Haxe application code or generated TypeScript.
 */
export type ExpressRequest = import('express').Request<Record<string, string>, unknown, unknown>

/**
 * Response object (subset).
 *
 * Typed fluent interface so code stays ergonomic and TS output stays typed.
 */
export type ExpressResponse = import('express').Response
