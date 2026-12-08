package todo.web;

import genes.react.Context;
import genes.react.Element;
import genes.react.JSX.*;
import genes.react.React.createContext;
import genes.react.React.deps;
import genes.react.React.useCallback;
import genes.react.React.useContext;
import genes.react.React.useMemo;
import todo.extern.ReactReducer.useReducer;

/**
 * Row spacing density for the task ledger workspace.
 */
enum WorkspaceDensity {
  Comfortable;
  Compact;
}

/**
 * Typed transitions owned by the workspace reducer.
 */
enum WorkspaceAction {
  ToggleDensity;
  Announce(message: String);
  DismissNotice;
}

typedef WorkspaceState = {
  final density: WorkspaceDensity;
  final notice: Null<String>;
}

typedef WorkspaceContextValue = {
  final density: WorkspaceDensity;
  final notice: Null<String>;
  final toggleDensity: Void->Void;
  final announce: String->Void;
  final dismissNotice: Void->Void;
}

typedef WorkspaceProviderProps = {
  final children: Element;
}

private function defaultNoop(): Void {}
private function defaultAnnounce(_: String): Void {}

private final defaultWorkspaceValue: WorkspaceContextValue = {
  density: WorkspaceDensity.Comfortable,
  notice: null,
  toggleDensity: defaultNoop,
  announce: defaultAnnounce,
  dismissNotice: defaultNoop
};

final WorkspaceContext: Context<WorkspaceContextValue> = createContext(defaultWorkspaceValue);

function reduceWorkspace(state: WorkspaceState,
    action: WorkspaceAction): WorkspaceState {
  return switch action {
    case ToggleDensity: {
        density: switch state.density {
          case Comfortable: WorkspaceDensity.Compact;
          case Compact: WorkspaceDensity.Comfortable;
        },
        notice: state.notice
      };
    case Announce(message): {
        density: state.density,
        notice: message
      };
    case DismissNotice: {
        density: state.density,
        notice: null
      };
  };
}

function densityAttribute(density: WorkspaceDensity): String {
  return switch density {
    case Comfortable: "comfortable";
    case Compact: "compact";
  };
}

function densityLabel(density: WorkspaceDensity): String {
  return switch density {
    case Comfortable: "Comfortable";
    case Compact: "Compact";
  };
}

@:genes.reactComponent
function WorkspaceProvider(props: WorkspaceProviderProps): Element {
  final initial: WorkspaceState = {
    density: WorkspaceDensity.Comfortable,
    notice: null
  };
  final reducerState = useReducer(reduceWorkspace, initial);
  final state = reducerState.first;
  final dispatch = reducerState.second;

  final toggleDensity = useCallback(() ->
    dispatch(WorkspaceAction.ToggleDensity), deps(dispatch));
  final announce = useCallback((message: String) ->
    dispatch(WorkspaceAction.Announce(message)),
    deps(dispatch));
  final dismissNotice = useCallback(() ->
    dispatch(WorkspaceAction.DismissNotice), deps(dispatch));

  final value: WorkspaceContextValue = useMemo(function(currentState,
      onToggle, onAnnounce, onDismiss): WorkspaceContextValue {
    return {
      density: currentState.density,
      notice: currentState.notice,
      toggleDensity: onToggle,
      announce: onAnnounce,
      dismissNotice: onDismiss
    };
  },
    deps(state, toggleDensity, announce, dismissNotice));

  return <WorkspaceContext.Provider value={value}>
    {props.children}
  </WorkspaceContext.Provider>;
}

@:genes.reactHook
function useWorkspace(): WorkspaceContextValue {
  return useContext(WorkspaceContext);
}
