package todo.server;

import genes.js.Async.await;
import js.lib.Promise;
import js.node.Path;
import todo.extern.Express;
import todo.extern.Express.ExpressAsync;
import todo.extern.FsPromises;
import todo.shared.Api;
import todo.shared.Api.ErrorResponse;
import todo.shared.Api.TodoListResponse;
import todo.shared.Api.TodoResponse;
import todo.shared.TodoId;

class Main {
  static function main() {
    start();
  }

  @:async
  static function start(): Promise<Void> {
    // Typed access to Node globals without triggering `__js__` deprecation warnings.
    // See `todo.server.NodeGlobals` for the rationale and details.
    final nodeProcess = NodeGlobals.process();
    final nodeConsole = NodeGlobals.console();

    try {
      final port = parsePort(nodeProcess.env.get("PORT"), 8787);
      final dataPath = switch nodeProcess.env.get("TODOAPP_DATA_PATH") {
        case null:
          Path.join(nodeProcess.cwd(), "examples", "todoapp", "server",
            "data.json");
        case v:
          v;
      }

      // Both compiler profiles use this source. The environment override keeps
      // generated trees isolated during differential QA while preserving the
      // ordinary default path used by `npm run example:todoapp`.
      final webDist = switch nodeProcess.env.get("TODOAPP_WEB_DIST") {
        case null:
          Path.join(nodeProcess.cwd(), "examples", "todoapp", "web", "dist");
        case configured:
          Path.resolve(configured);
      }

      final store = new Store(dataPath);
      await(store.load());

      final app = Express.call();
      // Express normally rejects primitive JSON before a route can inspect it.
      // Let the Todo decoder own every valid JSON shape so arrays, numbers, and
      // objects all receive the same stable API error envelope.
      app.use(Express.json({strict: false}));

      app.get("/api/health", (_, res) -> {
        // Express accepts any JSON-compatible object. Haxe 4.3.7's null checker
        // cannot prove an anonymous literal satisfies this host-extern boundary.
        @:nullSafety(Off)
        res.json({ok: true});
      });

      app.get(Api.TODOS, (_, res) -> {
        final body: TodoListResponse = {todos: store.list()};
        res.json(body);
      });

      app.get("/api/todos/:id", (req, res) -> {
        final decodedId = ApiRequestDecoder.todoId(req.params.get("id"));
        final id = decodedId.value;
        if (id == null) {
          sendError(res, 400, decodedId.error);
          return;
        }
        switch store.get(id) {
          case null:
            sendError(res, 404, "not_found");
          case todo:
            // Haxe 4.3.7 loses this switch narrowing when the value enters an
            // anonymous response record. The null case above is exhaustive.
            @:nullSafety(Off)
            final body: TodoResponse = {todo: todo};
            res.json(body);
        }
      });

      app.post(Api.TODOS, ExpressAsync.route(@:async function(req: ExpressRequest,
        res: ExpressResponse): Promise<Void> {
        final decodedBody = ApiRequestDecoder.create(req.body);
        final body = decodedBody.value;
        if (body == null) {
          sendError(res, 400, decodedBody.error);
          return;
        }
        final todo = await(store.create(body.title));
        final out: TodoResponse = {todo: todo};
        res.status(201).json(out);
      }));

      app.patch("/api/todos/:id", ExpressAsync.route(@:async function(req: ExpressRequest,
        res: ExpressResponse): Promise<Void> {
        final decodedId = ApiRequestDecoder.todoId(req.params.get("id"));
        final id = decodedId.value;
        if (id == null) {
          sendError(res, 400, decodedId.error);
          return;
        }
        final decodedPatch = ApiRequestDecoder.update(req.body);
        final patch = decodedPatch.value;
        if (patch == null) {
          sendError(res, 400, decodedPatch.error);
          return;
        }
        final title = patch.title;
        final completed = patch.completed;
        final todo = if (title != null) {
          if (completed != null)
            await(store.updateBoth(id, title, completed));
          else
            await(store.updateTitle(id, title));
        } else if (completed != null) {
          await(store.updateCompleted(id, completed));
        } else {
          // The decoder rejects empty objects. Keep this branch fail-closed if a
          // future decoder change ever violates that invariant.
          sendError(res, 400, "invalid_patch");
          return;
        }
        switch todo {
          case null:
            sendError(res, 404, "not_found");
          case updated:
            // Same Haxe 4.3.7 anonymous-record narrowing limitation as GET.
            @:nullSafety(Off)
            final out: TodoResponse = {todo: updated};
            res.json(out);
        }
      }));

      app.delete("/api/todos/:id", ExpressAsync.route(@:async function(req: ExpressRequest,
        res: ExpressResponse): Promise<Void> {
        final decodedId = ApiRequestDecoder.todoId(req.params.get("id"));
        final id = decodedId.value;
        if (id == null) {
          sendError(res, 400, decodedId.error);
          return;
        }
        final ok = await(store.remove(id));
        if (!ok) {
          sendError(res, 404, "not_found");
          return;
        }
        res.status(204).send("");
      }));

      // Serve the built web frontend (React Router SPA).
      if (await(hasDirectory(webDist))) {
        app.use(Express.static_(webDist));
      }

      final indexPath = Path.join(webDist, "index.html");
      final indexHtml = await(readOptionalText(indexPath));

      app.get("*", (req, res) -> {
        if (StringTools.startsWith(req.path, "/api")) {
          final err: ErrorResponse = {error: "not_found"};
          res.status(404).json(err);
          return;
        }
        if (indexHtml == null) {
          res.status(404)
            .set("Content-Type", "text/plain; charset=utf-8")
            .send("Todoapp frontend not built. Run: npm run example:todoapp");
          return;
        }
        res.set("Content-Type", "text/html; charset=utf-8").send(indexHtml);
      });

      // Express parses JSON before route handlers run. A syntax error therefore
      // cannot reach ApiRequestDecoder, but it is still part of the same public
      // HTTP boundary. Recognize only body-parser's documented parse-failure
      // identity; unrelated middleware errors continue through Express to the
      // typed application error boundary below.
      app.useError(ApiRequestDecoder.handleMalformedJson);
      app.useError(ExpressAsync.errorHandler(handleServerError));

      app.listen(port, () -> {
        nodeConsole.log('todoapp listening on http://localhost:$port');
      });
    } catch (error) {
      nodeConsole.error("Failed to start todoapp:", error);
      nodeProcess.exit(1);
    }
  }

  @:async
  static function hasDirectory(dirPath: String): Promise<Bool> {
    try {
      final stats = await(FsPromises.stat(dirPath));
      return stats.isDirectory();
    } catch (_) {
      return false;
    }
  }

  @:async
  static function readOptionalText(filePath: String): Promise<Null<String>> {
    try {
      return await(FsPromises.readFile(filePath, "utf8"));
    } catch (_) {
      return null;
    }
  }

  static function parsePort(v: Null<String>, fallback: Int): Int {
    if (v == null)
      return fallback;
    final n = Std.parseInt(v);
    return n == null ? fallback : n;
  }

  static function handleServerError(error: haxe.Exception,
      req: ExpressRequest, res: ExpressResponse): Void {
    final headerId = ExpressAsync.requestId(req);
    final requestId: String = headerId != null ? headerId : TodoId.create();
    final errorCode = Std.isOfType(error,
      PersistenceError) ? PersistenceError.CODE : "internal_error";
    NodeGlobals.console()
      .error('[todoapp] request=$requestId ${req.method} ${req.path} -> 500 $errorCode: ${error.message}');
    res.set("X-Request-Id", requestId);
    sendError(res, 500, errorCode);
  }

  static function sendError(res: ExpressResponse, status: Int,
      error: String): Void {
    final body: ErrorResponse = {error: error};
    res.status(status).json(body);
  }
}
