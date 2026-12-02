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
