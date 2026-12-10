package genes.react;

/** Exact positional result returned by React `useActionState`. */
typedef UseActionStateResult<State, Payload> = Tuple3<State, Dispatch<Payload>,
  Bool>;
