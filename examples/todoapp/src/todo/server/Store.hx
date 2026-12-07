package todo.server;

import genes.js.Async.await;
import js.lib.Promise;
import js.node.Path;
import todo.extern.FsPromises;
import todo.shared.Todo;
import todo.shared.TodoId;

private typedef PersistedStore = {
  final todos: Array<Todo>;
}

/**
 * Serialized asynchronous persistence owner for Todoapp items.
 *
 * All load and mutation operations execute in FIFO call order through one
 * Promise queue. Every accepted mutation serializes a complete candidate store
 * snapshot, writes a hidden sibling temporary file, atomically renames it over
 * `dataPath`, and commits the in-memory snapshot only after publication
 * succeeds.
 */
class Store {
  static inline var FAIL_PERSISTENCE_TITLE_ENV = "TODOAPP_TEST_FAIL_PERSISTENCE_TITLE";
  static var writeSequence: Int = 0;

  var todos: Array<Todo> = [];
  final dataPath: Null<String>;
  final processId: Int;
  final failBeforePublishTitle: Null<String>;
  var pending: Promise<Void> = Promise.resolve();

  public function new(?dataPath: String) {
    this.dataPath = dataPath;
    // Use the warning-free global binding (see `todo.server.NodeGlobals`).
    final nodeProcess = NodeGlobals.process();
    this.processId = nodeProcess.pid;
    this.failBeforePublishTitle = dataPath == null ? null : readOptionalEnv(nodeProcess.env.get(FAIL_PERSISTENCE_TITLE_ENV));
  }

  static function nowIso(): String
    return cast js.Syntax.code("new Date().toISOString()");

  public function list(): Array<Todo>
    return todos.copy();

  public function get(id: TodoId): Null<Todo> {
    for (t in todos)
      if (t.id == id)
        return t;
    return null;
  }

  public function load(): Promise<Void> {
    return enqueue(@:async function(): Promise<Void> {
      final path = dataPath;
      if (path == null)
        return;
      try {
        final raw = await(FsPromises.readFile(path, "utf8"));
        final parsed: PersistedStore = cast haxe.Json.parse(raw);
        final arr = parsed.todos;
        final loaded: Array<Todo> = [];
        if (arr != null) {
          for (t in arr)
            loaded.push(t);
        }
        todos = loaded;
      } catch (e) {
        if (isNotFoundError(e)) {
          todos = [];
          return;
        }
        throw e;
      }
    });
  }

  public function create(title: String): Promise<Todo> {
    return enqueue(@:async function(): Promise<Todo> {
      final now = nowIso();
      final todo: Todo = {
        id: TodoId.create(),
        title: title,
        completed: false,
        createdAt: now,
        updatedAt: now
      };
      final nextTodos = todos.copy();
      nextTodos.push(todo);
      await(publish(nextTodos, title));
      todos = nextTodos;
      return todo;
    });
  }

  public function updateTitle(id: TodoId, title: String): Promise<Null<Todo>> {
    return enqueue(@:async function(): Promise<Null<Todo>> {
      // Store is emitted as an importable class. Preserve the domain invariant
      // even when a target-language consumer calls it without the HTTP decoder.
      if (StringTools.trim(title).length == 0)
        return null;
      final index = findIndex(id);
      if (index < 0)
        return null;
      final existing = todos[index];
      final updated: Todo = {
        id: existing.id,
        title: title,
        completed: existing.completed,
        createdAt: existing.createdAt,
        updatedAt: nowIso()
      };
      final nextTodos = todos.copy();
      nextTodos[index] = updated;
      await(publish(nextTodos, title));
      todos = nextTodos;
      return updated;
    });
  }

  public function updateCompleted(id: TodoId,
      completed: Bool): Promise<Null<Todo>> {
    return enqueue(@:async function(): Promise<Null<Todo>> {
      final index = findIndex(id);
      if (index < 0)
        return null;
      final existing = todos[index];
      final updated: Todo = {
        id: existing.id,
        title: existing.title,
        completed: completed,
        createdAt: existing.createdAt,
        updatedAt: nowIso()
      };
      final nextTodos = todos.copy();
      nextTodos[index] = updated;
      await(publish(nextTodos));
      todos = nextTodos;
      return updated;
    });
  }

  public function updateBoth(id: TodoId, title: String,
      completed: Bool): Promise<Null<Todo>> {
    return enqueue(@:async function(): Promise<Null<Todo>> {
      if (StringTools.trim(title).length == 0)
        return null;
      final index = findIndex(id);
      if (index < 0)
        return null;
      final existing = todos[index];
      final updated: Todo = {
        id: existing.id,
        title: title,
        completed: completed,
        createdAt: existing.createdAt,
        updatedAt: nowIso()
      };
      final nextTodos = todos.copy();
      nextTodos[index] = updated;
      await(publish(nextTodos, title));
      todos = nextTodos;
      return updated;
    });
  }

  public function remove(id: TodoId): Promise<Bool> {
    return enqueue(@:async function(): Promise<Bool> {
      final index = findIndex(id);
      if (index < 0)
        return false;
      final nextTodos = todos.copy();
      nextTodos.splice(index, 1);
      await(publish(nextTodos));
      todos = nextTodos;
      return true;
    });
  }

  function findIndex(id: TodoId): Int {
    for (i in 0...todos.length) {
      if (todos[i].id == id)
        return i;
    }
    return -1;
  }

  function enqueue<T>(operation: () -> Promise<T>): Promise<T> {
    final previous = pending;
    final result = runAfter(previous, operation);
    pending = settle(result);
    return result;
  }

  @:async
  static function runAfter<T>(previous: Promise<Void>,
      operation: () -> Promise<T>): Promise<T> {
    await(previous);
    return await(operation());
  }

  @:async
  static function settle<T>(promise: Promise<T>): Promise<Void> {
    try {
      await(promise);
    } catch (_) {}
  }

  @:async
  function publish(nextTodos: Array<Todo>,
      ?candidateTitle: String): Promise<Void> {
    final path = dataPath;
    if (path == null)
      return;
    final dir = Path.dirname(path);
    final base = Path.basename(path);
    writeSequence++;
    final tempPath = Path.join(dir, '.$base.$processId.$writeSequence.tmp');
    final payload: PersistedStore = {todos: nextTodos};
    final serialized = haxe.Json.stringify(payload, null, "  ");
    try {
      await(FsPromises.mkdir(dir, {recursive: true}));
      await(FsPromises.writeFile(tempPath, serialized, "utf8"));
      if (shouldFailBeforePublish(candidateTitle)) {
        throw new PersistenceError('Injected persistence failure before atomic publish for "$path"');
      }
      await(FsPromises.rename(tempPath, path));
    } catch (e) {
      try {
        await(FsPromises.unlink(tempPath));
      } catch (_) {}
      if (Std.isOfType(e, PersistenceError))
        throw e;
      throw new PersistenceError('Failed to persist todos to "$path": ${e.message}',
        e);
    }
  }

  function shouldFailBeforePublish(candidateTitle: Null<String>): Bool {
    final target = failBeforePublishTitle;
    return target != null && candidateTitle != null && candidateTitle == target;
  }

  static function readOptionalEnv(raw: Null<String>): Null<String> {
    if (raw == null)
      return null;
    final trimmed = StringTools.trim(raw);
    return trimmed.length == 0 ? null : trimmed;
  }

  static function isNotFoundError(error: haxe.Exception): Bool {
    return
      js.Syntax.code("(() => { const native = {0}; return typeof native === \"object\" && native !== null && \"code\" in native && native.code === \"ENOENT\"; })()",
      error.native);
  }
}
