package todo.web.components;

import genes.react.Element;
import genes.react.JSX.*;

typedef ChoiceGroupProps<T> = {
  final ariaLabel: String;
  final items: Array<T>;
  final isSelected: T->Bool;
  final getKey: T->String;
  final getLabel: T->String;
  final getCount: T->Int;
  final onSelect: T->Void;
}

/**
 * Generic selectable pill group that gives callers contextual callback typing.
 *
 * Call sites supply `items: Array<T>` once and Haxe infers `T` for `getKey`,
 * `getLabel`, `getCount`, `isSelected`, and `onSelect` before TSX or classic
 * JavaScript output is emitted.
 */
class ChoiceGroup {
  public static function View<T>(props: ChoiceGroupProps<T>): Element {
    final buttons = [
      for (item in props.items) {
        final selected = props.isSelected(item);
        <button
          key={props.getKey(item)}
          type="button"
          className="choice-pill"
          aria-pressed={selected}
          onClick={() -> props.onSelect(item)}
        >
          <span>{props.getLabel(item)}</span>
          <span className="choice-count">{props.getCount(item)}</span>
        </button>;
      }
    ];

    return <div className="choice-group" role="group"
      aria-label={props.ariaLabel}>
      {buttons}
    </div>;
  }
}
