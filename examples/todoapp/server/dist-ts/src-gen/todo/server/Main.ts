import * as Path from "path"
import {Store} from "./Store.js"
import Express from "express"
import {ApiRequestDecoder} from "./ApiRequestDecoder.js"
import {ExpressAsync} from "../extern/Express.js"
import {Exception} from "../../haxe/Exception.js"
import * as FsPromises from "fs/promises"
import {Std} from "../../Std.js"
import {TodoId} from "../shared/TodoId.js"
import {PersistenceError} from "./PersistenceError.js"
import {Register} from "../../genes/Register.js"
import type {ExpressRequest, ExpressResponse, ExpressApp} from "../extern/Express.js"
import type {Console} from "console"
import type {TodoListResponse, TodoResponse, CreateTodoBody, ErrorResponse} from "../shared/Api.js"
import type {ApiDecode, DecodedTodoUpdate} from "./ApiRequestDecoder.js"
import type {Todo} from "../shared/Todo.js"
import type {FsStats} from "../extern/FsPromises.js"

export class Main {
	static main(): void {
		Main.start();
	}
	static async start(): globalThis.Promise<void> {
		const nodeProcess: NodeJS.Process = process;
		const nodeConsole: Console = console;
		try {
			const port: number = Main.parsePort((nodeProcess.env["PORT"] ?? null), 8787);
			let dataPath: string | null;
			const _g: string | null = (nodeProcess.env["TODOAPP_DATA_PATH"] ?? null);
			if (_g == null) {
				dataPath = Path.join(nodeProcess.cwd(), "examples", "todoapp", "server", "data.json");
			} else {
				const v: string = _g;
				dataPath = v;
			};
			let webDist: string;
			const _g1: string | null = (nodeProcess.env["TODOAPP_WEB_DIST"] ?? null);
			if (_g1 == null) {
				webDist = Path.join(nodeProcess.cwd(), "examples", "todoapp", "web", "dist");
			} else {
				const configured: string = _g1;
				webDist = Path.resolve(configured);
			};
			const store: Store = new Store(dataPath);
			await store.load();
			const app: ExpressApp = Express();
			app.use(Express.json({"strict": false}));
			app.get("/api/health", function (_: ExpressRequest, res: ExpressResponse) {
				res.json({"ok": true});
			});
			app.get("/api/todos", function (_: ExpressRequest, res: ExpressResponse) {
				const body: TodoListResponse = {"todos": store.list()};
				res.json(body);
			});
			app.get("/api/todos/:id", function (req: ExpressRequest, res: ExpressResponse) {
				const decodedId: ApiDecode<string> = ApiRequestDecoder.todoId((req.params["id"] ?? null));
				const id: string | null = decodedId.value;
				if (id == null) {
					Main.sendError(res, 400, decodedId.error);
					return;
				};
				const _g_1: Todo | null = store.get(id);
				if (_g_1 == null) {
					Main.sendError(res, 404, "not_found");
				} else {
					const todo: Todo = _g_1;
					const body: TodoResponse = {"todo": todo};
					res.json(body);
				};
			});
			app.post("/api/todos", ExpressAsync.route(async function (req: ExpressRequest, res: ExpressResponse) {
				const decodedBody: ApiDecode<CreateTodoBody> = ApiRequestDecoder.create(req.body);
				const body: CreateTodoBody | null = decodedBody.value;
				if (body == null) {
					Main.sendError(res, 400, decodedBody.error);
					return;
				};
				const todo: Todo = await store.create(body.title);
				const out: TodoResponse = {"todo": todo};
				res.status(201).json(out);
				return;
			}));
			app.patch("/api/todos/:id", ExpressAsync.route(async function (req: ExpressRequest, res: ExpressResponse) {
				const decodedId: ApiDecode<string> = ApiRequestDecoder.todoId((req.params["id"] ?? null));
				const id: string | null = decodedId.value;
				if (id == null) {
					Main.sendError(res, 400, decodedId.error);
					return;
				};
				const decodedPatch: ApiDecode<DecodedTodoUpdate> = ApiRequestDecoder.update(req.body);
				const patch: DecodedTodoUpdate | null = decodedPatch.value;
				if (patch == null) {
					Main.sendError(res, 400, decodedPatch.error);
					return;
				};
				const title: string | null = (patch.title ?? null);
				const completed: boolean | null = (patch.completed ?? null);
				let todo: {
					completed: boolean,
					createdAt: string,
					id: string,
					title: string,
					updatedAt: string
				} | null;
				if (title != null) {
					todo = (completed != null) ? await store.updateBoth(id, title, completed) : await store.updateTitle(id, title);
				} else if (completed != null) {
					todo = await store.updateCompleted(id, completed);
				} else {
					Main.sendError(res, 400, "invalid_patch");
					return;
				};
				if (todo == null) {
					Main.sendError(res, 404, "not_found");
				} else {
					const updated: {
						completed: boolean,
						createdAt: string,
						id: string,
						title: string,
						updatedAt: string
					} = todo;
					const out: TodoResponse = {"todo": updated};
					res.json(out);
				};
				return;
			}));
			app["delete"]("/api/todos/:id", ExpressAsync.route(async function (req: ExpressRequest, res: ExpressResponse) {
				const decodedId: ApiDecode<string> = ApiRequestDecoder.todoId((req.params["id"] ?? null));
				const id: string | null = decodedId.value;
				if (id == null) {
					Main.sendError(res, 400, decodedId.error);
					return;
				};
				const ok: boolean = await store.remove(id);
				if (!ok) {
					Main.sendError(res, 404, "not_found");
					return;
				};
				res.status(204).send("");
				return;
			}));
			if (await Main.hasDirectory(webDist)) {
				app.use(Express["static"](webDist));
			};
			const indexPath: string = Path.join(webDist, "index.html");
			const indexHtml: string | null = await Main.readOptionalText(indexPath);
			app.get("*", function (req: ExpressRequest, res: ExpressResponse) {
				if (req.path.startsWith("/api")) {
					const err: ErrorResponse = {"error": "not_found"};
					res.status(404).json(err);
					return;
				};
				if (indexHtml == null) {
					res.status(404).set("Content-Type", "text/plain; charset=utf-8").send("Todoapp frontend not built. Run: npm run example:todoapp");
					return;
				};
				res.set("Content-Type", "text/html; charset=utf-8").send(indexHtml);
			});
			app.use(ApiRequestDecoder.handleMalformedJson);
			app.use(ExpressAsync.errorHandler(Main.handleServerError));
			app.listen(port, function () {
				nodeConsole.log("todoapp listening on http://localhost:" + port);
			});
		}catch (_g_2) {
			const error: Exception = Exception.caught(_g_2);
			nodeConsole.error("Failed to start todoapp:", error);
			nodeProcess.exit(1);
		};
		return;
	}
	static async hasDirectory(dirPath: string): globalThis.Promise<boolean> {
		try {
			const stats: FsStats = await FsPromises.stat(dirPath);
			return stats.isDirectory();
		}catch (_g_3) {
			return false;
		};
	}
	static async readOptionalText(filePath: string): globalThis.Promise<string | null> {
		try {
			return await FsPromises.readFile(filePath, "utf8");
		}catch (_g_4) {
			return null;
		};
	}
	static parsePort(v: string | null, fallback: number): number {
		if (v == null) {
			return fallback;
		};
		const n: number | null = Std.parseInt(v);
		if (n == null) {
			return fallback;
		} else {
			return n;
		};
	}
	static handleServerError(error: Exception, req: ExpressRequest, res: ExpressResponse): void {
		const headerId: string | null = ExpressAsync.requestId(req);
		const requestId: string = (headerId != null) ? headerId : TodoId.create();
		const errorCode: string = (((error) instanceof PersistenceError)) ? "persistence_failed" : "internal_error";
		console.error("[todoapp] request=" + requestId + " " + req.method + " " + req.path + " -> 500 " + errorCode + ": " + error.get_message());
		res.set("X-Request-Id", requestId);
		Main.sendError(res, 500, errorCode);
	}
	static sendError(res: ExpressResponse, status: number, error: string): void {
		const body: ErrorResponse = {"error": error};
		res.status(status).json(body);
	}
	static get __name__(): string {
		return "todo.server.Main"
	}
	get __class__(): Function {
		return Main
	}
}
Register.setHxClass("todo.server.Main", Main);
