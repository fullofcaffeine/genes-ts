package importlocal;

import js.lib.Promise;

/** The value that `Store.jar()` resolves to. */
typedef Jar = {
  function get(name: String): Null<String>;
}

/**
 * Two functions of a plain ESM module, `./store-module.js`.
 *
 * Why: a field-level `@:jsRequire` makes Genes import the export under its own
 * name, so `Store.jar()` is emitted as a call of the import binding `jar`. A
 * Haxe local can have the same name as that binding. The fixture proves that
 * the local then does not hide the import.
 *
 * What/How: each field names one export. The module has no default export and
 * no class, so the generated import is `import {jar, label} from ...`.
 */
extern class Store {
  @:jsRequire("./store-module.js", "jar")
  static function jar(): Promise<Jar>;

  @:jsRequire("./store-module.js", "label")
  static function label(): String;
}
