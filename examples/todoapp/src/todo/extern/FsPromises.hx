package todo.extern;

import js.lib.Promise;

/** Options passed to `fs/promises.mkdir`. */
typedef FsMkdirOptions = {
  final recursive: Bool;
};

/** Subset of Node's `fs.Stats` needed to check static asset directories. */
typedef FsStats = {
  function isDirectory(): Bool;
};

/**
 * Minimal `fs/promises` extern for Todoapp's asynchronous persistence boundary.
 *
 * Keeps the server free of synchronous filesystem I/O while projecting directly
 * onto Node's built-in `fs/promises` module in both TypeScript and classic ESM.
 */
@:jsRequire("fs/promises")
extern class FsPromises {
  public static function readFile(path: String,
    encoding: String): Promise<String>;
  public static function writeFile(path: String, data: String,
    encoding: String): Promise<Void>;
  public static function rename(oldPath: String,
    newPath: String): Promise<Void>;
  public static function unlink(path: String): Promise<Void>;
  public static function mkdir(path: String,
    options: FsMkdirOptions): Promise<Null<String>>;
  public static function stat(path: String): Promise<FsStats>;
}
