import type {ReactElement} from "./web/classic-src-gen/todo/web/ReactTypes.js";
import {
  TodoListPage,
  type PrettyButtonProps
} from "./web/classic-src-gen/todo/web/pages/TodoListPage.js";
import {
  WorkspaceContext,
  WorkspaceProvider,
  useWorkspace,
  type WorkspaceContextValue,
  type WorkspaceProviderProps
} from "./web/classic-src-gen/todo/web/WorkspaceContext.js";
import {
  LedgerBadge,
  type LedgerBadgeProps
} from "./web/classic-src-gen/todo/web/components/LedgerBadge.js";
import {
  ChoiceGroup,
  type ChoiceGroupProps
} from "./web/classic-src-gen/todo/web/components/ChoiceGroup.js";
import {Store} from "./server/classic-src-gen/todo/server/Store.js";
import type {Todo} from "./server/classic-src-gen/todo/shared/Todo.js";
import type {UpdateTodoBody} from "./server/classic-src-gen/todo/shared/Api.js";

const store = new Store("/tmp/genes-todoapp-example.json");
const loaded: Promise<void> = store.load();
const found: Todo | null = store.get("todo-1");
const element: ReactElement = TodoListPage.Component();
const props: PrettyButtonProps = {
  label: "Add",
  onClick: () => undefined,
  variant: "primary"
};
const submitButtonProps: PrettyButtonProps = {
  label: "Save",
  buttonType: "submit",
  variant: "primary",
  disabled: false
};
const badgeProps: LedgerBadgeProps = {
  label: "Open",
  tone: "open"
};
const badgeElement: ReactElement = LedgerBadge(badgeProps);
const workspaceProviderProps: WorkspaceProviderProps = { children: element };
const providerElement: ReactElement = WorkspaceProvider(workspaceProviderProps);
const workspaceContextRef: import("react").Context<WorkspaceContextValue> = WorkspaceContext;
const readWorkspace: () => WorkspaceContextValue = useWorkspace;
const choiceProps: ChoiceGroupProps<string> = {
  ariaLabel: "Filter",
  items: ["all"],
  isSelected: (item) => item === "all",
  getKey: (item) => item,
  getLabel: (item) => item,
  getCount: () => 1,
  onSelect: () => undefined
};
const choiceElement: ReactElement = ChoiceGroup.View(choiceProps);
const titlePatch: UpdateTodoBody = {title: "Renamed"};
const completedPatch: UpdateTodoBody = {completed: true};
const completePatch: UpdateTodoBody = {title: "Renamed", completed: true};
const created: Promise<Todo> = store.create("Created");
const titleUpdate: Promise<Todo | null> = store.updateTitle("todo-1", "Renamed");
const completedUpdate: Promise<Todo | null> = store.updateCompleted("todo-1", true);
const completeUpdate: Promise<Todo | null> = store.updateBoth("todo-1", "Renamed", true);
const removed: Promise<boolean> = store.remove("todo-1");

// @ts-expect-error the emitted Store surface is closed.
store.nonexistentMethod();
// @ts-expect-error raw metadata must retain the literal variant union.
const invalidProps: PrettyButtonProps = {...props, variant: "warning"};
// @ts-expect-error raw metadata must retain the literal buttonType union.
const invalidButtonType: PrettyButtonProps = {...submitButtonProps, buttonType: "reset"};
// @ts-expect-error badge tone must stay within the closed string union.
const invalidBadgeProps: LedgerBadgeProps = {label: "Open", tone: "warning"};
// @ts-expect-error the server rejects explicit JSON null for a boolean field.
const nullPatch: UpdateTodoBody = {completed: null};
// @ts-expect-error a PATCH must change at least one Todo field.
const emptyPatch: UpdateTodoBody = {};
// @ts-expect-error Store mutation accepts a checked boolean, never null.
store.updateCompleted("todo-1", null);
// @ts-expect-error callers cannot bypass the decoder with a loose patch object.
store.update("todo-1", {completed: null});
// @ts-expect-error nullable update mechanics are not part of the public Store API.
store.updateFields("todo-1", null, null);

void loaded;
void found;
void element;
void badgeElement;
void providerElement;
void workspaceContextRef;
void readWorkspace;
void choiceElement;
void invalidProps;
void invalidButtonType;
void invalidBadgeProps;
void titlePatch;
void completedPatch;
void completePatch;
void created;
void titleUpdate;
void completedUpdate;
void completeUpdate;
void removed;
