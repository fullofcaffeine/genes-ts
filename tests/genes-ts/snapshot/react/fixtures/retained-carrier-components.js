import { createElement } from "react";

const order = [];

export function recordCarrierProp(value) {
  order.push("prop");
  return value.toUpperCase();
}

export function recordCarrierChild(value) {
  order.push("child");
  return value.toLowerCase();
}

export function carrierTranscript() {
  return order.join(",");
}

export function observeButtonRefFocus(element) {
  if (element == null || typeof element !== "object") {
    return false;
  }
  const ref = element.props?.ref;
  let focused = false;
  const fakeButton = {
    disabled: false,
    focus() {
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

export function observeKeyboardModifiers(element) {
  if (element == null || typeof element !== "object") {
    return "missing";
  }
  const onKeyDown = element.props?.onKeyDown;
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
  const prevented = [];
  for (const sample of cases) {
    let didPrevent = false;
    onKeyDown({
      ...sample,
      preventDefault() {
        didPrevent = true;
      },
      stopPropagation() {}
    });
    prevented.push(didPrevent ? "prevented" : "allowed");
  }
  return prevented.join(",");
}

function Child() {
  order.push("child-render");
  return createElement("span", null, "child");
}

export function DirectParent(props) {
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
