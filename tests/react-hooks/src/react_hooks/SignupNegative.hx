package react_hooks;

import genes.react.Element;
import genes.react.JSX.*;
import genes.react.React.useActionState;
import genes.react.React.useId;
import genes.react.React.useSyncExternalStore;
import genes.react.Suspense;

/**
 * Wrong uses of the items that `Signup.hx` uses correctly.
 *
 * Each `-D` define in `scripts/test-react-hooks.ts` selects one case, and the
 * build must fail with the named diagnostic. The default case (no define)
 * calls `useId` inside an event callback.
 */
class SignupNegative {
  static function main(): Void {
    #if react_signup_store_outside
    final retained = ordinaryVisitorCount;
    #elseif react_signup_action_conditional
    final retained = useConditionalSignup;
    #elseif react_signup_action_state_type
    final retained = useMismatchedSignup;
    #elseif (react_signup_suspense_unknown || react_signup_suspense_name
      || react_signup_suspense_null)
    final retained = InvalidBoundary;
    #else
    final retained = NestedId;
    #end
    if (retained == null)
      throw "signup negative fixture was not retained";
  }
}

#if react_signup_store_outside
/** Hooks may run only inside a component or custom Hook. */
function ordinaryVisitorCount(): Int {
  return useSyncExternalStore(Signup.subscribeVisitors, Signup.readVisitors);
}

#elseif react_signup_action_conditional
/** Hooks may not run inside a conditional branch. */
@:genes.reactHook
function useConditionalSignup(enabled: Bool): Bool {
  if (enabled) {
    return useActionState(Signup.acceptSignup,
      {accepted: 0, message: ""}).pending;
  }
  return false;
}

#elseif react_signup_action_state_type
/** The initial state must have the type that the action returns. */
@:genes.reactHook
function useMismatchedSignup(): Bool {
  return useActionState(Signup.acceptSignup, "not a SignupResult").pending;
}

#elseif react_signup_suspense_unknown
/** `Suspense` has no `timeoutMs` property. */
@:genes.reactComponent
function InvalidBoundary(): Element {
  return <Suspense timeoutMs={100}><p>Ready</p></Suspense>;
}

#elseif react_signup_suspense_null
/** Omitting a label is valid. A supplied null is outside React's name type. */
@:genes.reactComponent
function InvalidBoundary(): Element {
  return <Suspense name={null}><p>Ready</p></Suspense>;
}

#elseif react_signup_suspense_name
/** `Suspense` takes a `String` name. */
@:genes.reactComponent
function InvalidBoundary(): Element {
  return <Suspense name={42}><p>Ready</p></Suspense>;
}
#else

/** Hooks may not run inside an event callback. */
@:genes.reactComponent
function NestedId(): Element {
  return <button onClick={() -> trace(useId())}>Show id</button>;
}
#end
