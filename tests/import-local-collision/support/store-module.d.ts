export interface Jar {
  get(name: string): string | null;
}

export function jar(): Promise<Jar>;
export function label(): string;
