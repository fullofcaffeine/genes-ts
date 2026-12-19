import genes.react.AnimationEvent;
import genes.react.ClipboardEvent;
import genes.react.CompositionEvent;
import genes.react.DomElement;
import genes.react.DragEvent;
import genes.react.Element;
import genes.react.JSX.*;
import genes.react.InputEvent;
import genes.react.KeyboardEvent;
import genes.react.ModifierKey;
import genes.react.MouseEvent;
import genes.react.PointerEvent;
import genes.react.SyntheticEvent;
import genes.react.ToggleEvent;
import genes.react.Touch;
import genes.react.TouchEvent;
import genes.react.TouchList;
import genes.react.TransitionEvent;
import genes.react.UIEvent;
import genes.react.WheelEvent;

/** An application can give an event of React its own name. */
@:ts.type("import('react').MouseEvent<$0>")
private extern class AppClick<T> extends MouseEvent<T> {}

/** Attributes and events that each HTML element accepts. */
class SharedAttributes {
  public static function attributes(): Element
    return jsx('<div accessKey="s" autoCapitalize="none" autoCorrect="off" enterKeyHint="go" exportparts="a" inert inputMode="numeric"
      itemID="urn:1" itemProp="name" itemRef="x" itemScope itemType="https://schema.org/Thing" nonce="n" part="a" popover="auto" slot="s" translate="no">
      <b is="my-b">a</b>
      <button popoverTarget="p" popoverTargetAction="toggle" type="button">b</button>
      <input popoverTarget="p" popoverTargetAction="show" type="button" />
      <meta property="og:title" content="c" />
    </div>');

  static function log(text: String): Void {}

  static function flags(values: Array<Bool>): Void {}

  static function numbers(values: Array<Float>): Void {}

  static function texts(values: Array<String>): Void {}

  static function appClick(event: AppClick<DomElement>): Void
    numbers([event.clientX]);

  static function every(event: SyntheticEvent<DomElement>): Void {
    flags([
      event.bubbles,
      event.cancelable,
      event.defaultPrevented,
      event.isTrusted,
      event.isDefaultPrevented(),
      event.isPropagationStopped()
    ]);
    numbers([event.timeStamp]);
    texts([event.type, event.nativeEvent.type]);
    event.preventDefault();
    event.stopPropagation();
    event.currentTarget.focus();
  }

  static function mouse(event: MouseEvent<DomElement>): Void {
    flags([
      event.altKey,
      event.ctrlKey,
      event.metaKey,
      event.shiftKey,
      event.relatedTarget == null,
      event.target == event.currentTarget
    ]);
    numbers([
      event.button,
      event.buttons,
      event.clientX,
      event.clientY,
      event.detail,
      event.movementX,
      event.movementY,
      event.pageX,
      event.pageY,
      event.screenX,
      event.screenY
    ]);
  }

  static function key(event: KeyboardEvent<DomElement>): Void {
    flags([
      event.altKey,
      event.ctrlKey,
      event.metaKey,
      event.shiftKey,
      event.repeat,
      event.target == event.currentTarget
    ]);
    numbers([event.location]);
    texts([event.code, event.key]);
    flags([event.getModifierState(CapsLock)]);
  }

  static function pointer(event: PointerEvent<DomElement>): Void {
    flags([event.isPrimary]);
    numbers([
      event.height,
      event.pointerId,
      event.pressure,
      event.tangentialPressure,
      event.tiltX,
      event.tiltY,
      event.twist,
      event.width
    ]);
    texts([event.pointerType]);
  }

  static function held(event: KeyboardEvent<DomElement>, key: ModifierKey): Bool
    return event.getModifierState(key);

  /** No written return type, so the output shows what `item` gives. */
  static function firstFinger(touches: TouchList)
    return touches.item(0);

  static function fingers(touches: TouchList): Array<Null<Touch>>
    return [touches[0], firstFinger(touches)];

  static function touch(event: TouchEvent<DomElement>): Void {
    flags([event.altKey, event.ctrlKey, event.metaKey, event.shiftKey]);
    numbers([event.changedTouches.length, event.targetTouches.length, event.touches.length]);
    for (touch in fingers(event.touches))
      numbers([
        touch.clientX,
        touch.clientY,
        touch.identifier,
        touch.pageX,
        touch.pageY,
        touch.screenX,
        touch.screenY
      ]);
  }

  static function wheel(event: WheelEvent<DomElement>): Void
    numbers([event.deltaMode, event.deltaX, event.deltaY, event.deltaZ]);

  static function animation(event: AnimationEvent<DomElement>): Void {
    numbers([event.elapsedTime]);
    texts([event.animationName, event.pseudoElement]);
  }

  static function transition(event: TransitionEvent<DomElement>): Void {
    numbers([event.elapsedTime]);
    texts([event.propertyName, event.pseudoElement]);
  }

  static function toggle(event: ToggleEvent<DomElement>): Void
    texts([event.newState, event.oldState]);

  static function drop(event: DragEvent<DomElement>): Void
    numbers([event.dataTransfer.files.length]);

  static function paste(event: ClipboardEvent<DomElement>): Void
    numbers([event.clipboardData.files.length]);

  static function compose(event: CompositionEvent<DomElement>): Void
    texts([event.data]);

  static function input(event: InputEvent<DomElement>): Void
    texts([event.data ?? "deleted"]);

  static function scroll(event: UIEvent<DomElement>): Void
    numbers([event.detail, event.eventPhase]);

  /** Each member that only one event has is read with its type in Haxe. */
  public static function members(): Element
    return jsx('<div onInput={every} onMouseMove={mouse} onKeyUp={key} onPointerEnter={pointer} onTouchEnd={touch} onWheel={wheel} onAnimationStart={animation}
      onTransitionStart={transition} onBeforeToggle={toggle} onClick={appClick} onDragStart={drop} onCopy={paste} onCompositionStart={compose} onBeforeInput={input} onScroll={scroll} />');

  static function anyMouse(event: MouseEvent<DomElement>): Void
    log('${event.clientX} ${event.button}');

  static function anyEvent(event: SyntheticEvent<DomElement>): Void
    log('${event.type} ${event.timeStamp} ${event.nativeEvent.type}');

  /** Each handler reads the members that only its event has. */
  public static function events(): Element
    return jsx('<div
      onClick={event -> if (event.target == event.currentTarget && !event.metaKey) log("" + event.pageX)}
      onContextMenu={event -> event.preventDefault()}
      onKeyDown={event -> if ((event.metaKey || event.ctrlKey) && !event.repeat && event.key == "k") event.preventDefault()}
      onFocus={event -> if (event.relatedTarget == null) event.target.focus()}
      onPaste={event -> log(event.clipboardData.getData("text/plain"))}
      onDrop={event -> log(event.dataTransfer.getData("text/plain") + event.clientY)}
      onPointerMove={event -> log(event.pointerType + event.pressure + event.clientX)}
      onTouchStart={event -> log("" + event.touches.length + event.shiftKey)}
      onWheel={event -> log("" + event.deltaY + event.deltaMode)}
      onCompositionEnd={event -> log(event.data)}
      onAnimationEnd={event -> log(event.animationName + event.elapsedTime)}
      onTransitionEnd={event -> log(event.propertyName)}
      onToggle={event -> log(event.oldState + event.newState)}
      onPlay={event -> if (!event.isDefaultPrevented()) log(event.type)}
      onPointerDown={anyMouse}
      onDragOver={anyMouse}
      onScrollEnd={anyEvent}
      onPointerUp={anyEvent}
    />');

  /** A handler for any HTML element also works for an exact one. */
  public static function exactElements(): Element
    return jsx('<p>
      <input onPaste={paste} onPointerDown={anyMouse} onTouchEnd={touch} onWheel={anyEvent} />
      <button onClick={anyEvent} onDrop={drop} onToggle={toggle} type="button">a</button>
    </p>');
}
