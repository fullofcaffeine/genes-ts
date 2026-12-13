# Leading block comments

`genes.LeadingComment.value(comment, value)` prints `comment` as a block
comment directly before `value` in both output profiles. Tools that read the
generated JavaScript attach such a comment to the expression right after it:
gettext extractors read `translators:` comments before translation calls, and
bundlers read `@__PURE__` before calls.

`src/leading_comments/Main.hx` marks a call, leaves the next call unmarked,
marks a non-primary value that must stay one operand (`2 * (a + b)`), marks a
call used as a statement, marks one branch of a conditional, and marks a
native `await`, which must stay grouped under `.length`.
`kindLength` reads the length of the string that `typeof` returns. `rawSum`
multiplies a sum that a literal `js.Syntax.code` template supplies. Both
calls emit operators, so the marked value must stay grouped.
`scripts/test-leading-comments.ts` compares the generated TypeScript and
classic JavaScript with the reviewed files under `intended/`, type-checks the
TypeScript on every supported TypeScript lane, and runs both profiles against
a hand-written report: the same values, and each marked call evaluated once.

The `invalid/` programs must each fail with a source-positioned diagnostic: a
computed comment, an interpolated single-quoted comment, `*/` in the comment,
a line break, U+2028 and U+2029 (JavaScript line terminators, which would end
a `return` inside the comment), an empty comment, a comment of only no-break
spaces, a build without the Genes generator, and a direct call of the internal marker with
text the public macro refuses (`GENES-LEADING-COMMENT-MARKER-001`, reported by
the emitter before the output transaction publishes anything).
