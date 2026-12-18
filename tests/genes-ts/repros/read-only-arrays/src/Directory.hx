import haxe.ds.ReadOnlyArray;

typedef FrozenDirectory = {final items: ReadOnlyArray<Member>;}
typedef WritableDirectory = {var items: Array<Member>;}

/** Returns a read-only list, so callers need not name `Member` themselves. */
class Directory {
  static final entries: Array<Member> = [new Member("ada"), new Member("lin")];

  public static function all(): ReadOnlyArray<Member>
    return entries;

  public static final frozen: FrozenDirectory = {items: entries.copy()};
}
