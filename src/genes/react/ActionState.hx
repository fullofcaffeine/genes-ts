package genes.react;

/**
 * Named, allocation-free view of what React `useActionState` returns.
 *
 * Why: React returns a three-element array, `[state, dispatch, isPending]`.
 * Reading `result[2]` does not say what the value means, and swapping two
 * positions is an easy mistake.
 *
 * What: `state` is the result of the last finished action (or the initial
 * state), `dispatch` starts the action with one `Payload`, and `pending` is
 * `true` while an action runs. `dispatch` is a value, so it can be passed to
 * a form's `action` property or listed in `deps(...)`.
 *
 * How: like `State` and `Optimistic`, the abstract erases to React's own
 * array. Each property reads one position of it, so no wrapper object is
 * created.
 */
abstract ActionState<State, Payload>(UseActionStateResult<State, Payload>) {
  /** The result of the last finished action, or the initial state. */
  public var state(get, never): State;

  /** Starts the action with one payload, such as a form's `FormData`. */
  public var dispatch(get, never): Dispatch<Payload>;

  /** `true` while an action runs, and `false` when React has its result. */
  public var pending(get, never): Bool;

  inline function get_state(): State {
    return this.first;
  }

  inline function get_dispatch(): Dispatch<Payload> {
    return this.second;
  }

  inline function get_pending(): Bool {
    return this.third;
  }
}
