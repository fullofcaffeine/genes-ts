package genes.react;

/**
 * Property contract for rendering a React context provider in HXX.
 *
 * `Context.Provider` accepts the context's typed `value` and renderable React
 * children. Both annotations keep this helper compile-time-only so generated
 * TypeScript and classic declarations stay free of wrapper types.
 */
@:genes.compilerInternal
@:genes.semanticOnly
typedef ContextProviderProps<Value> = {
  final value: Value;
  @:optional final children: Node;
}

/**
 * Type-only view of one React context.
 *
 * `createContext` creates the runtime value. This declaration preserves its
 * selected value type in Haxe, exposes its typed `Provider` component to HXX,
 * and projects React's canonical public type in generated TypeScript without
 * emitting a wrapper class.
 */
@:ts.type("import('react').Context<$0>")
extern class Context<Value> {
  public final Provider: ComponentType<ContextProviderProps<Value>>;
}
