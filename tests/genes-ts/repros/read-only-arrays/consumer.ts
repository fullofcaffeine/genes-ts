import { ReadOnlyArrays, Roster } from "output/ReadOnlyArrays";
import type { Holder, Names } from "output/ReadOnlyArrays";

// A read-only list from TypeScript is accepted without a copy or a cast.
const fixed = ["a", "b"] as const;
const view: readonly string[] = fixed;
const first: string = ReadOnlyArrays.first(view);
const generic: "a" | "b" | null = ReadOnlyArrays.generic(fixed);
const names: Names = view;
const roster = new Roster(view);

// An ordinary array is still accepted.
const total: number = ReadOnlyArrays.loop([1, 2]);

const holder: Holder = ReadOnlyArrays.make();
const item: string | undefined = holder.items[0];
// @ts-expect-error A read-only list has no `push`.
holder.items.push("x");
// @ts-expect-error A read-only list does not accept an indexed write.
holder.items[0] = "x";
// @ts-expect-error The outer list is read-only.
holder.nested.push([1]);
// @ts-expect-error The inner lists are read-only.
holder.nested[0]!.push(1);
// @ts-expect-error A typedef of a read-only list is read-only.
holder.names.push("x");
// @ts-expect-error The value under a nullable type is read-only.
holder.maybe?.push("x");
// @ts-expect-error A class field keeps the read-only type.
roster.members.push("x");
// @ts-expect-error A result is not a writable array.
const writable: string[] = ReadOnlyArrays.fromArray(["a"]);

// Only the declared level is read-only.
holder.rows.push([1]);
holder.views[0]!.push(1);
// @ts-expect-error The rows of a writable list are read-only here.
holder.rows[0]!.push(1);

// An abstract of a read-only list keeps the same rule inside another list.
holder.tagLists.push(view);
// @ts-expect-error The inner lists are read-only.
holder.tagLists[0]!.push("x");
// @ts-expect-error Both levels are read-only.
holder.frozenTagLists.push(view);
// @ts-expect-error The inner lists are read-only.
holder.unknownLists[0]!.push(1);

// Control: an ordinary Haxe array stays writable.
const appended: string[] = ReadOnlyArrays.append(["a"]);
appended.push("b");
// @ts-expect-error An ordinary Haxe array does not accept a read-only list.
ReadOnlyArrays.append(view);

void [first, generic, names, total, item, writable];
