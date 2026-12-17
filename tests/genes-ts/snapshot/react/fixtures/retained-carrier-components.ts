import { createElement, type ReactElement, type ReactNode } from "react";

interface FakeButton {
  readonly disabled: boolean;
  focus(): void;
}

type ButtonRefCallback = (element: FakeButton | null) => void;

interface ButtonRefObject {
  current: FakeButton | null;
}

type ButtonRefValue = ButtonRefCallback | ButtonRefObject | null | undefined;

interface ButtonElementProps {
  readonly ref?: ButtonRefValue;
}

interface FakeKeyboardEvent {
  readonly key: string;
  readonly code: string;
  readonly shiftKey: boolean;
  readonly altKey: boolean;
  readonly ctrlKey: boolean;
  readonly metaKey: boolean;
  preventDefault(): void;
  stopPropagation(): void;
}

interface KeyboardElementProps {
  readonly onKeyDown?: (event: FakeKeyboardEvent) => void;
}

const order: string[] = [];

export function recordCarrierProp(value: string): string {
  order.push("prop");
  return value.toUpperCase();
}

export function recordCarrierChild(value: string): string {
  order.push("child");
  return value.toLowerCase();
}

export function carrierTranscript(): string {
  return order.join(",");
}

export function observeButtonRefFocus(element: ReactElement<ButtonElementProps>): boolean {
  const ref = element.props.ref;
  let focused = false;
  const fakeButton: FakeButton = {
    disabled: false,
    focus(): void {
      focused = true;
    }
  };
  if (typeof ref === "function") {
    ref(fakeButton);
    return focused;
  }
  if (ref != null && typeof ref === "object" && "current" in ref) {
    ref.current = fakeButton;
    fakeButton.focus();
    return focused && ref.current === fakeButton;
  }
  return false;
}

export function observeKeyboardModifiers(
  element: ReactElement<KeyboardElementProps>
): string {
  const onKeyDown = element.props.onKeyDown;
  if (typeof onKeyDown !== "function") {
    return "missing";
  }
  const cases = [
    { key: "Enter", code: "Enter", shiftKey: true, altKey: false, ctrlKey: false, metaKey: false },
    { key: "Enter", code: "Enter", shiftKey: false, altKey: true, ctrlKey: false, metaKey: false },
    { key: "k", code: "KeyK", shiftKey: false, altKey: false, ctrlKey: true, metaKey: false },
    { key: "k", code: "KeyK", shiftKey: false, altKey: false, ctrlKey: false, metaKey: true },
    { key: "Enter", code: "Enter", shiftKey: false, altKey: false, ctrlKey: false, metaKey: false }
  ];
  const prevented: string[] = [];
  for (const sample of cases) {
    let didPrevent = false;
    onKeyDown({
      ...sample,
      preventDefault(): void {
        didPrevent = true;
      },
      stopPropagation(): void {}
    });
    prevented.push(didPrevent ? "prevented" : "allowed");
  }
  return prevented.join(",");
}

function Child(): ReactNode {
  order.push("child-render");
  return createElement("span", null, "child");
}

interface ParentProps {
  readonly children?: ReactNode;
  readonly label?: string;
  readonly value?: string;
}

export function DirectParent(props: ParentProps): ReactNode {
  order.push("parent-render");
  return createElement("section", { "data-carrier": "retained" }, props.children);
}

export default new Proxy({ Child }, {
  get(target, property, receiver) {
    if (property === "Child") {
      order.push("child-tag");
    }
    return Reflect.get(target, property, receiver);
  }
});
