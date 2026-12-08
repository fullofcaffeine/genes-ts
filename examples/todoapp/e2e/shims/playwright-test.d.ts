declare module "@playwright/test" {
  export type Response = import("playwright").Response;
  export type ConsoleMessage = import("playwright").ConsoleMessage;
  export type Request = import("playwright").Request;

  export type WaitForUrlOptions = { waitUntil?: string };
  export type GetByRoleOptions = { name?: string };
  export type ViewportSize = { width: number; height: number };
  export type ScreenshotOptions = {
    path: string;
    fullPage?: boolean;
    animations?: string;
    mask?: Locator[];
    maskColor?: string;
  };

  export interface Keyboard {
    press(key: string): Promise<void>;
    type(text: string): Promise<void>;
  }

  export interface Locator {
    fill(value: string): Promise<void>;
    click(): Promise<void>;
    check(): Promise<void>;
    count(): Promise<number>;
    waitFor(): Promise<void>;
    nth(index: number): Locator;
    isChecked(): Promise<boolean>;
    inputValue(): Promise<string>;
    getAttribute(name: string): Promise<string | null>;
    press(key: string): Promise<void>;
    focus(): Promise<void>;
  }

  export interface RouteFulfillOptions {
    status: number;
    contentType?: string;
    body?: string;
  }

  export interface RouteRequest {
    method(): string;
  }

  export interface Route {
    fulfill(options: RouteFulfillOptions): Promise<void>;
    fallback(): Promise<void>;
    request(): RouteRequest;
  }

  export interface Page {
    readonly keyboard: Keyboard;
    on(event: "pageerror", listener: (err: Error) => void): void;
    on(event: "console", listener: (msg: ConsoleMessage) => void): void;
    on(event: "request", listener: (req: Request) => void): void;
    on(event: string, listener: (...args: unknown[]) => void): void;
    route(url: string, handler: (route: Route) => Promise<void>): Promise<void>;
    unroute(url: string): Promise<void>;
    goto(url: string): Promise<Response | null>;
    getByPlaceholder(text: string): Locator;
    getByRole(role: string, options?: GetByRoleOptions): Locator;
    getByText(text: string): Locator;
    waitForURL(url: string | RegExp, options?: WaitForUrlOptions): Promise<void>;
    url(): string;
    locator(selector: string): Locator;
    setViewportSize(viewport: ViewportSize): Promise<void>;
    screenshot(options: ScreenshotOptions): Promise<unknown>;
    evaluate<T>(fn: () => T | Promise<T>): Promise<T>;
  }

  export type TestArgs = { page: Page };
  export const test: (name: string, fn: (args: TestArgs) => Promise<void>) => void;
  export const expect: unknown;
  export function defineConfig(config: unknown): unknown;
}
