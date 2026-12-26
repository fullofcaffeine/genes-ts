declare module "override-host" {
  export interface Metadata {
    title?: string;
    robots?: "index" | "noindex";
  }
  export interface Options {
    name: string;
    href: `/x/${string}`;
    mode: boolean | "lax" | "strict";
    optionalHref?: `/x/${string}` | undefined;
    headers?: [string, string][] | Record<string, string> | undefined;
    sameSite?: boolean | "lax" | "strict" | undefined;
    nullableHref?: `/x/${string}` | null | undefined;
  }
  export function send(options: Options): string;
  export class Client {
    constructor(path: string, mode?: "layout" | "page");
  }
  export function localMode(path: string, mode?: "layout" | "page"): string;
  export function required(mode: "lax" | "strict"): string;
  export function optional(path: string, mode?: "lax" | "strict"): string;
  export function either(value: boolean | "lax" | "strict"): string;
  export function profile(name: "hours" | "days"): string;
  export function profile(options: { stale: number }): string;
}
