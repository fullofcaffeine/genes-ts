package todo.extern;

/**
 * Minimal Express externs for the todoapp example.
 *
 * Why:
 * - The todoapp is meant to showcase genes-ts output and interop patterns, not
 *   ship/maintain a full Haxe Express binding.
 * - Express already ships excellent TypeScript types; we want the generated
 *   `.ts` output to refer to those canonical types.
 *
 * What:
 * - We declare the smallest extern surface the example needs (routing + JSON +
 *   static hosting).
 *
 * How:
 * - `@:jsRequire("express")` ensures the emitted TS/JS imports Express.
 * - `@:ts.type("import('express').X")` pins the generated TS types to Express'
 *   real typing definitions (no “fake” Haxe-side re-declarations).
 */
import genes.js.Async.await;
import genes.ts.Unknown;
import haxe.Constraints.Function;
import haxe.DynamicAccess;
import js.lib.Promise;

@:jsRequire("express")
extern class Express {
  @:selfCall public static function call(): ExpressApp;

  public static function json(?options: ExpressJsonOptions): Function;

  @:native("static") public static function static_(root: String): Function;
}

/** Options used by the Todoapp's JSON parser boundary. */
typedef ExpressJsonOptions = {
  final strict: Bool;
};

typedef ExpressNext = Unknown->Void;
typedef ExpressHandler = (req: ExpressRequest, res: ExpressResponse) -> Void;

typedef ExpressRouteHandler = (req: ExpressRequest, res: ExpressResponse,
  next: ExpressNext) -> Void;

typedef ExpressAsyncHandler = (req: ExpressRequest,
  res: ExpressResponse) -> Promise<Void>;

typedef ExpressTypedErrorHandler = (error: haxe.Exception,
  req: ExpressRequest, res: ExpressResponse) -> Void;

/**
 * Express' four-argument error-handler shape.
 *
 * Express uses the callback arity at runtime to distinguish this from an
 * ordinary route. `error` stays unknown until the application identifies the
 * specific middleware failure, and `next` preserves errors it does not own.
 */
typedef ExpressErrorHandler = (error: Unknown, req: ExpressRequest,
  res: ExpressResponse, next: ExpressNext) -> Void;

/**
 * Adapts async Haxe route handlers to Express 4's callback error boundary.
 *
 * Express 4 ignores Promises returned from route callbacks; awaiting inside
 * this boundary forwards rejected Promises to `next` without leaking `unknown`
 * into ordinary application modules.
 */
class ExpressAsync {
  public static function route(handler: ExpressAsyncHandler): ExpressRouteHandler {
    return (req: ExpressRequest, res: ExpressResponse, next: ExpressNext) -> {
      runRoute(handler, req, res, next);
    };
  }

  /**
   * Adapts a typed Haxe error handler to Express 4's four-argument error
   * middleware boundary.
   *
   * If headers were already sent, Express owns closing the response stream via
   * `next(error)`. Otherwise the untrusted host error is normalized once into
   * a `haxe.Exception` before entering application code.
   */
  @:access(haxe.Exception.caught)
  public static function errorHandler(onError: ExpressTypedErrorHandler): ExpressErrorHandler {
    return (error: Unknown, req: ExpressRequest, res: ExpressResponse,
      next: ExpressNext) -> {
        if (res.headersSent) {
          next(error);
          return;
        }
        onError(haxe.Exception.caught(cast error), req, res);
      };
  }

  /**
   * Reads a trimmed optional `X-Request-Id` header for error-log correlation.
   */
  public static function requestId(req: ExpressRequest): Null<String> {
    final raw: Null<String> = js.Syntax.code("({0}.header(\"x-request-id\") ?? null)",
      req);
    if (raw == null)
      return null;
    final trimmed = StringTools.trim(raw);
    return trimmed.length == 0 ? null : trimmed;
  }

  @:async
  static function runRoute(handler: ExpressAsyncHandler, req: ExpressRequest,
      res: ExpressResponse, next: ExpressNext): Promise<Void> {
    try {
      await(handler(req, res));
    } catch (error) {
      next(error.native);
    }
  }
}

/**
 * Express application interface.
 *
 * `@:ts.type(...)` is critical here:
 * - It makes the generated TS refer to the real `express.Application` type.
 * - This keeps the example idiomatic for TS consumers and avoids `any`.
 */
@:ts.type("import('express').Application")
typedef ExpressApp = {
  function use(middleware: Function): Void;
  @:native("use") function useError(handler: ExpressErrorHandler): Void;
  function get(path: String, handler: ExpressHandler): Void;
  function post(path: String, handler: ExpressRouteHandler): Void;
  function patch(path: String, handler: ExpressRouteHandler): Void;
  function delete(path: String, handler: ExpressRouteHandler): Void;
  function listen(port: Int, cb: Void->Void): Void;
};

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
@:ts.type("import('express').Request<Record<string, string>, unknown, unknown>")
typedef ExpressRequest = {
  var params: DynamicAccess<String>;
  var body: Unknown;
  var path: String;
  var method: String;
};

/**
 * Response object (subset).
 *
 * Typed fluent interface so code stays ergonomic and TS output stays typed.
 */
@:ts.type("import('express').Response")
typedef ExpressResponse = {
  final headersSent: Bool;
  function status(code: Int): ExpressResponse;
  function set(name: String, value: String): ExpressResponse;
  function json(body: {}): ExpressResponse;
  function send(body: String): ExpressResponse;
};
