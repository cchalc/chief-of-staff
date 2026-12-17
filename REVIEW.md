# How to review a change

Every change gets an independent review before it merges. The reviewer reads the diff and the code
it touches, not the author's summary.

## Passes

Read the change four times, once per pass. Each pass has one question.

1. **Correctness.** Does it do what was asked, on every path? Check error paths, empty and missing
   cases, and anything that fails open. A kill, gate or control that passes when it cannot read its
   input is a Must-fix.
2. **Public-repo hygiene.** Does anything private reach a tracked file, a commit message, a fixture
   or a PR? No employer, client or colleague names, internal tools, real paths, IDs or emails. See
   `.agents/behaviors/public-repo-hygiene/`.
3. **Tests.** A bug fix starts with a failing test, and the fix changes code, not the test. No test
   is deleted, skipped or weakened without a stated reason. Tests run offline.
4. **Simplicity.** Could it be smaller? Dead code, a second way to do the same thing, a misleading
   name, a contract change without an ADR?

## Severity

| Severity | Meaning |
| :-- | :-- |
| Must-fix | Wrong, unsafe, leaks, or weakens a test or control. Does not merge until fixed |
| Should-fix | A real problem, not dangerous. Fix it here, or open an issue and link it |
| Nit | Taste. At most 5 per review |

## Findings never approve

A review lists findings; it never approves. The merge decision is separate and comes after
reading the findings and running `just check`.

## The report

One line per finding, most severe first:

```
<severity> <file>:<line> <problem>. Fix: <fix>.
```

End with a count line, for example `1 Must-fix, 0 Should-fix, 2 Nit`. A re-review lists only what
is still open.
