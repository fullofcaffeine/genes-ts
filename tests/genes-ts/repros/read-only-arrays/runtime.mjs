import assert from "node:assert/strict";
import { pathToFileURL } from "node:url";
import path from "node:path";

// The fix changes only TypeScript types. Both generated runtimes must return
// the same values and must pass the same array on, not a copy.
const load = name => import(pathToFileURL(path.resolve(process.argv[2], name)).href);
const { ReadOnlyArrays: probe, Roster } = await load("ReadOnlyArrays.js");
const { Member } = await load("Member.js");
const { DirectoryReader } = await load("DirectoryReader.js");
const { DirectoryWriter } = await load("DirectoryWriter.js");

const list = Object.freeze(["a", "b", "c"]);
const numbers = Object.freeze([1, 2, 3]);
const drain = iterator => {
  const values = [];
  while (iterator.hasNext()) values.push(iterator.next());
  return values;
};

assert.equal(probe.first(list), "a");
assert.equal(probe.fromArray(list), list);
assert.equal(probe.members(new Roster(list)), list);
assert.equal(probe.loop(numbers), 6);
assert.equal(probe.indexed(list), "0a,1b,2c");
assert.deepEqual(drain(probe.iterator(list)), ["a", "b", "c"]);
assert.equal(probe.iterable(list), list);
assert.deepEqual(probe.viaLambda(list), ["A", "B", "C"]);
assert.deepEqual(probe.comprehension([[1], [2, 3]]), [2, 4, 6]);
assert.deepEqual(probe.methods(list),
  ["a!,b!,c!", "a,c", "a-b-c-z", "a,b,c,copy", "b,c", "has", "1", "3"]);
assert.deepEqual(probe.names([new Member("ada"), new Member("lin")]), ["ada", "lin"]);
assert.equal(probe.aliasLoop(list), "abc");
assert.equal(probe.tags(list), "3:#a #b #c");
assert.deepEqual(probe.concatenated(list, ["d"]), ["a", "b", "c", "d"]);
assert.equal(probe.nullableLoop(null), 0);
assert.equal(probe.nullableLoop(list), 3);
assert.equal(probe.lengthOrZero(null), 0);
// Haxe caches a bound method on its receiver, so this list cannot be frozen.
assert.equal(probe.methodValue([...list]), "a+b+c");
assert.equal(DirectoryReader.hasEntries(), true);

// An explicit cast writes to the array that the caller passed in.
const target = ["a"];
assert.equal(probe.explicitCast(target), target);
assert.deepEqual([...target], ["first", "cast", "inline", "bound"]);
assert.equal(probe.explicitNumberWrites([1]), 7);
assert.equal(probe.boundedSum(numbers), 6);
assert.equal(probe.boxSum(numbers), 6);
assert.equal(probe.restTags(list, list), 2);
assert.equal(probe.nullableLength(list), 3);
const resized = ["a", "b"];
probe.explicitResizeAndInsert(resized);
assert.deepEqual(resized, ["inserted", "a"]);
assert.deepEqual(probe.explicitChoice(["a"], 0), ["a", "x"]);
assert.deepEqual([...probe.triedValue], ["shared"]);
const rows = [[1]];
assert.equal(probe.explicitNestedWrites(rows), 2);
assert.deepEqual(rows, [[5, 4]]);
const page = { rows: [...list], title: "t" };
assert.equal(probe.explicitPageCast(page), page);
probe.explicitPageWrite(page);
assert.deepEqual(page.rows, ["a", "b", "c", "row"]);
assert.equal(probe.explicitSamePage(page, page), true);
const book = { part: { chapter: { page } } };
assert.equal(probe.explicitBookCast(book), book);
assert.equal(probe.explicitFunctionCast(values => values)(numbers), numbers);
assert.equal(probe.explicitConditional(false, [], list), list);
assert.equal(DirectoryWriter.clear(), 0);
assert.equal(probe.explicitEitherCast(list), list);
const nullable = [];
probe.nullableWrite(nullable);
assert.deepEqual(nullable, ["nullable"]);
