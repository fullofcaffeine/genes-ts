// A plain ESM package stand-in. Its two functions are the import bindings that
// the fixture's Haxe locals share names with.
export function jar() {
  return Promise.resolve({
    get(name) {
      return name === "session" ? "s-1" : null;
    }
  });
}

export function label() {
  return "L";
}
