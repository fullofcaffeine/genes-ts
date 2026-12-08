package todo.e2e;

import haxe.extern.EitherType;
import js.lib.Promise;
import js.lib.RegExp;

@:ts.type("import('playwright').Response")
typedef Response = {};

typedef WaitForUrlOptions = {
  @:optional var waitUntil: String;
}

@:ts.type("import('@playwright/test').GetByRoleOptions")
typedef GetByRoleOptions = {
  @:optional var name: String;
}

typedef ViewportSize = {
  final width: Int;
  final height: Int;
}

typedef ScreenshotOptions = {
  final path: String;
  @:optional var fullPage: Bool;
  @:optional var animations: String;
  @:optional var mask: Array<Locator>;
  @:optional var maskColor: String;
}

typedef ConsoleMessage = {
  function type(): String;
  function text(): String;
}

typedef Request = {
  function url(): String;
}

typedef Keyboard = {
  function press(key: String): Promise<Void>;
  function type(text: String): Promise<Void>;
}

@:ts.type("import('@playwright/test').Locator")
typedef Locator = {
  function fill(value: String): Promise<Void>;
  function click(): Promise<Void>;
  function check(): Promise<Void>;
  function count(): Promise<Int>;
  function waitFor(): Promise<Void>;
  function nth(index: Int): Locator;
  function isChecked(): Promise<Bool>;
  function inputValue(): Promise<String>;
  function getAttribute(name: String): Promise<Null<String>>;
  function press(key: String): Promise<Void>;
  function focus(): Promise<Void>;
}

typedef RouteFulfillOptions = {
  final status: Int;
  @:optional var contentType: String;
  @:optional var body: String;
}

@:ts.type("import('@playwright/test').Route")
typedef Route = {
  function fulfill(options: RouteFulfillOptions): Promise<Void>;
  function fallback(): Promise<Void>;
  function request(): RouteRequest;
}

typedef RouteRequest = {
  function method(): String;
}

@:ts.type("import('@playwright/test').Page")
typedef Page = {
  final keyboard: Keyboard;
  function on<T>(event: String, listener: T->Void): Void;
  function route(url: String, handler: Route->Promise<Void>): Promise<Void>;
  function unroute(url: String): Promise<Void>;
  function goto(url: String): Promise<Null<Response>>;
  function getByPlaceholder(text: String): Locator;
  function getByRole(role: String,
    @:optional options: GetByRoleOptions): Locator;
  function getByText(text: String): Locator;
  function waitForURL(url: EitherType<String, RegExp>, @:optional
    options: WaitForUrlOptions): Promise<Void>;
  function url(): String;
  function locator(selector: String): Locator;
  function setViewportSize(viewport: ViewportSize): Promise<Void>;
  function screenshot(options: ScreenshotOptions): Promise<Void>;
  function evaluate<T>(fn: Void->T): Promise<T>;
}
