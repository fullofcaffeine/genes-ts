package react_hooks;

import genes.react.ActionState;
import genes.react.Element;
import genes.react.JSX.*;
import genes.react.Node;
import genes.react.React.useActionState;
import genes.react.React.useId;
import genes.react.React.useSyncExternalStore;
import genes.react.Suspense;
import genes.ts.Undefinable;
import js.html.FormData;
import js.lib.Promise;

/*
 * A framework-neutral signup page that uses four React items together:
 * `useId`, `useSyncExternalStore`, `useActionState`, and `Suspense`.
 *
 * Nothing here belongs to a framework. The visitor counter is a plain module
 * store, the actions are ordinary functions, and `runtime.mjs` renders the
 * page with `react-dom/server`.
 */
/** What React keeps between two submissions of the signup form. */
typedef SignupResult = {
  final accepted: Int;
  final message: String;
}

typedef SignupFormProps = {
  final greeting: String;
}

typedef SignupPageProps = {
  final greeting: String;

  /** More content, such as a list that loads later. */
  final ?children: Node;
}

/** Components that read the visitor store; each is called after a change. */
private final visitorListeners: Array<Void->Void> = [];

/** Distinct from the server snapshot so the render test can detect a swap. */
private var visitorCount: Int = 7;

/** React calls this once per subscribed component; the result unsubscribes. */
function subscribeVisitors(listener: Void->Void): Void->Void {
  visitorListeners.push(listener);
  return () -> {
    visitorListeners.remove(listener);
  };
}

function readVisitors(): Int {
  return visitorCount;
}

/** Server rendering has no browser visitors yet, so it starts at zero. */
function readServerVisitors(): Int {
  return 0;
}

/** Action that finishes at once: its result becomes the next state. */
function acceptSignup(previous: SignupResult, form: FormData): SignupResult {
  return {
    accepted: previous.accepted + 1,
    message: form.has("email") ? "Welcome" : "Enter an email address"
  };
}

/** Action that finishes later: React reports `pending` until it resolves. */
function acceptSignupLater(previous: SignupResult,
    form: FormData): Promise<SignupResult> {
  return Promise.resolve(acceptSignup(previous, form));
}

/** React accepts an explicit undefined for an optional boundary name. */
function namedBoundary(label: Undefinable<String>): Element {
  return <Suspense name={label} />;
}

/** Reads the shared store during server and browser rendering. */
@:genes.reactHook
function useVisitorCount(): Int {
  return useSyncExternalStore(subscribeVisitors, readVisitors,
    readServerVisitors);
}

/** A browser-only Hook may leave out the server snapshot. */
@:genes.reactHook
function useBrowserVisitorCount(): Int {
  return useSyncExternalStore(subscribeVisitors, readVisitors);
}

/** Keeps the result of a synchronous action under a named view. */
@:genes.reactHook
function useInstantSignup(initial: SignupResult): ActionState<SignupResult,
  FormData> {
  return useActionState(acceptSignup, initial);
}

/**
 * Form whose label and input share one `useId` identifier.
 *
 * `signup.dispatch` is the form action, `signup.state` is the last result,
 * and `signup.pending` disables the button while an action runs.
 */
@:genes.reactComponent
function SignupForm(props: SignupFormProps): Element {
  final emailId = useId();
  final visitors = useVisitorCount();
  final signup = useActionState(acceptSignupLater,
    {accepted: 0, message: props.greeting}, "/signup");
  return <form action={signup.dispatch}>
    <label htmlFor={emailId}>Email</label>
    <input id={emailId} name="email" />
    <button disabled={signup.pending}>Join</button>
    <p>{signup.state.message}, {visitors} visitors</p>
  </form>;
}

/**
 * Shows the fallback until everything inside the boundary is ready.
 *
 * If a child is still loading (it "suspends"), React shows the fallback in
 * place of the whole boundary, the form included.
 */
@:genes.reactComponent
function SignupPage(props: SignupPageProps): Element {
  return <Suspense fallback={<p>Loading the signup form</p>} name="signup">
    <SignupForm greeting={props.greeting} />
    {props.children}
  </Suspense>;
}
