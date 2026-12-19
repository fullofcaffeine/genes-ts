/** A host type that is wider and stricter than its Haxe view. */
export interface Style {
  color?: string;
  width?: number;
  /** Haxe does not know this field. */
  float?: "left" | "right";
  display?: "block" | "none";
}

/** Agrees with `Style` only in the fields that Haxe knows. */
export interface LabelStyle {
  color?: string;
  width?: number;
  float?: "start" | "end";
  display?: "block" | "none";
}

/** A host type with a type parameter. */
export interface Box<T> {
  value?: T;
}

/** A host type that holds other structures. */
export interface Theme {
  all?: { color?: string }[];
}
