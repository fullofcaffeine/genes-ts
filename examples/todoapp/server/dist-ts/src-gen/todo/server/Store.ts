import * as FsPromises from "fs/promises"
import {Exception} from "../../haxe/Exception.js"
import {TodoId} from "../shared/TodoId.js"
import {StringTools} from "../../StringTools.js"
import * as Path from "path"
import {PersistenceError} from "./PersistenceError.js"
import {Register} from "../../genes/Register.js"
import type {Todo} from "../shared/Todo.js"

export type PersistedStore = {
	todos: Todo[]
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
export class Store extends Register.inherits() {
	constructor(dataPath: string | null = null) {
		super(dataPath);
	}
	declare todos: Todo[];
	declare dataPath: string | null;
	declare processId: number;
	declare failBeforePublishTitle: string | null;
	declare pending: globalThis.Promise<void>;
	declare static writeSequence: number;
	[Register.new](...args: never[]): void;
	[Register.new](dataPath: string | null = null): void {
		this.pending = globalThis.Promise.resolve();
		this.todos = [];
		this.dataPath = dataPath;
		const nodeProcess: NodeJS.Process = process;
		this.processId = nodeProcess.pid;
		this.failBeforePublishTitle = (dataPath == null) ? null : Store.readOptionalEnv((nodeProcess.env["TODOAPP_TEST_FAIL_PERSISTENCE_TITLE"] ?? null));
	}
	list(): Todo[] {
		return this.todos.slice();
	}
	get(id: string): Todo | null {
		let _g: number = 0;
		const _g1: Todo[] = this.todos;
		while (_g < _g1.length) {
			const t: Todo = _g1[_g]!;
			++_g;
			if (t.id == id) {
				return t;
			};
		};
		return null;
	}
	load(): globalThis.Promise<void> {
		const _gthis: Store = this;
		return this.enqueue(async function () {
			const path: string | null = _gthis.dataPath;
			if (path == null) {
				return;
			};
			try {
				const raw: string = await FsPromises.readFile(path, "utf8");
				const parsed: PersistedStore = JSON.parse(raw);
				const arr: Todo[] = parsed.todos;
				const loaded: Todo[] = [];
				if (arr != null) {
					let _g_1: number = 0;
					while (_g_1 < arr.length) {
						const t: Todo = arr[_g_1]!;
						++_g_1;
						loaded.push(t);
					};
				};
				_gthis.todos = loaded;
			}catch (_g_2) {
				const e: Exception = Exception.caught(_g_2);
				if (Store.isNotFoundError(e)) {
					_gthis.todos = [];
					return;
				};
				throw Exception.thrown(e);
			};
			return;
		});
	}
	create(title: string): globalThis.Promise<Todo> {
		const _gthis: Store = this;
		return this.enqueue(async function () {
			const now: string = Store.nowIso();
			const todo: Todo = {"id": TodoId.create(), "title": title, "completed": false, "createdAt": now, "updatedAt": now};
			const nextTodos: Todo[] = _gthis.todos.slice();
			nextTodos.push(todo);
			await _gthis.publish(nextTodos, title);
			_gthis.todos = nextTodos;
			return todo;
		});
	}
	updateTitle(id: string, title: string): globalThis.Promise<Todo | null> {
		const _gthis: Store = this;
		return this.enqueue(async function () {
			if (StringTools.trim(title).length == 0) {
				return null;
			};
			const index: number = _gthis.findIndex(id);
			if (index < 0) {
				return null;
			};
			const existing: Todo = _gthis.todos[index]!;
			const updated: Todo = {"id": existing.id, "title": title, "completed": existing.completed, "createdAt": existing.createdAt, "updatedAt": Store.nowIso()};
			const nextTodos: Todo[] = _gthis.todos.slice();
			nextTodos[index] = updated;
			await _gthis.publish(nextTodos, title);
			_gthis.todos = nextTodos;
			return updated;
		});
	}
	updateCompleted(id: string, completed: boolean): globalThis.Promise<Todo | null> {
		const _gthis: Store = this;
		return this.enqueue(async function () {
			const index: number = _gthis.findIndex(id);
			if (index < 0) {
				return null;
			};
			const existing: Todo = _gthis.todos[index]!;
			const updated: Todo = {"id": existing.id, "title": existing.title, "completed": completed, "createdAt": existing.createdAt, "updatedAt": Store.nowIso()};
			const nextTodos: Todo[] = _gthis.todos.slice();
			nextTodos[index] = updated;
			await _gthis.publish(nextTodos);
			_gthis.todos = nextTodos;
			return updated;
		});
	}
	updateBoth(id: string, title: string, completed: boolean): globalThis.Promise<Todo | null> {
		const _gthis: Store = this;
		return this.enqueue(async function () {
			if (StringTools.trim(title).length == 0) {
				return null;
			};
			const index: number = _gthis.findIndex(id);
			if (index < 0) {
				return null;
			};
			const existing: Todo = _gthis.todos[index]!;
			const updated: Todo = {"id": existing.id, "title": title, "completed": completed, "createdAt": existing.createdAt, "updatedAt": Store.nowIso()};
			const nextTodos: Todo[] = _gthis.todos.slice();
			nextTodos[index] = updated;
			await _gthis.publish(nextTodos, title);
			_gthis.todos = nextTodos;
			return updated;
		});
	}
	remove(id: string): globalThis.Promise<boolean> {
		const _gthis: Store = this;
		return this.enqueue(async function () {
			const index: number = _gthis.findIndex(id);
			if (index < 0) {
				return false;
			};
			const nextTodos: Todo[] = _gthis.todos.slice();
			nextTodos.splice(index, 1);
			await _gthis.publish(nextTodos);
			_gthis.todos = nextTodos;
			return true;
		});
	}
	findIndex(id: string): number {
		let _g_3: number = 0;
		const _g1_1: number = this.todos.length;
		while (_g_3 < _g1_1) {
			const i: number = _g_3++;
			if (this.todos[i]!.id == id) {
				return i;
			};
		};
		return -1;
	}
	enqueue<T>(operation: (() => globalThis.Promise<T>)): globalThis.Promise<T> {
		const previous: globalThis.Promise<void> = this.pending;
		const result: globalThis.Promise<T> = Store.runAfter(previous, operation);
		this.pending = Store.settle(result);
		return result;
	}
	async publish(nextTodos: Todo[], candidateTitle: string | null = null): globalThis.Promise<void> {
		const path: string | null = this.dataPath;
		if (path == null) {
			return;
		};
		const dir: string = Path.dirname(path);
		const base: string = Path.basename(path);
		Store.writeSequence++;
		const tempPath: string = Path.join(dir, "." + base + "." + this.processId + "." + Store.writeSequence + ".tmp");
		const payload: PersistedStore = {"todos": nextTodos};
		const serialized: string = JSON.stringify(payload, null, "  ");
		try {
			await FsPromises.mkdir(dir, {"recursive": true});
			await FsPromises.writeFile(tempPath, serialized, "utf8");
			if (this.shouldFailBeforePublish(candidateTitle)) {
				throw new PersistenceError("Injected persistence failure before atomic publish for \"" + path + "\"");
			};
			await FsPromises.rename(tempPath, path);
		}catch (_g_4) {
			const e: Exception = Exception.caught(_g_4);
			try {
				await FsPromises.unlink(tempPath);
			}catch (_g_5) {
			};
			if (((e) instanceof PersistenceError)) {
				throw Exception.thrown(e);
			};
			throw new PersistenceError("Failed to persist todos to \"" + path + "\": " + e.get_message(), e);
		};
		return;
	}
	shouldFailBeforePublish(candidateTitle: string | null): boolean {
		const target: string | null = this.failBeforePublishTitle;
		if (target != null && candidateTitle != null) {
			return candidateTitle == target;
		} else {
			return false;
		};
	}
	static nowIso(): string {
		return new Date().toISOString();
	}
	static async runAfter<T>(previous: globalThis.Promise<void>, operation: (() => globalThis.Promise<T>)): globalThis.Promise<T> {
		await previous;
		return await operation();
	}
	static async settle<T>(promise: globalThis.Promise<T>): globalThis.Promise<void> {
		try {
			await promise;
		}catch (_g_6) {
		};
		return;
	}
	static readOptionalEnv(raw: string | null): string | null {
		if (raw == null) {
			return null;
		};
		const trimmed: string = StringTools.trim(raw);
		if (trimmed.length == 0) {
			return null;
		} else {
			return trimmed;
		};
	}
	static isNotFoundError(error: Exception): boolean {
		return (() => { const native = error.get_native(); return typeof native === "object" && native !== null && "code" in native && native.code === "ENOENT"; })();
	}
	static get __name__(): string {
		return "todo.server.Store"
	}
	get __class__(): Function {
		return Store
	}
}
Register.setHxClass("todo.server.Store", Store);

Register.seedProtoField(Store, "todos");

Register.seedProtoField(Store, "dataPath");

Register.seedProtoField(Store, "processId");

Register.seedProtoField(Store, "failBeforePublishTitle");

Register.seedProtoField(Store, "pending");


Store.writeSequence = 0
