# mattpocock/skills

`.agents/skills/grilling/` and `.agents/skills/domain-modeling/` come from
https://github.com/mattpocock/skills (branch `main`, commit
`d81f3a183412e71a5b1e84ca21bc1a35eea03a60`) by Matt Pocock, under the MIT
License below.

| Local file | Upstream path |
| --- | --- |
| `grilling/SKILL.md` | `skills/productivity/grilling/SKILL.md` |
| `domain-modeling/SKILL.md` | `skills/engineering/domain-modeling/SKILL.md` |
| `domain-modeling/GLOSSARY-FORMAT.md` | `skills/engineering/domain-modeling/GLOSSARY-FORMAT.md` |

These upstream files are not carried:

- `skills/engineering/domain-modeling/ADR-FORMAT.md`. Decisions go to
  `.agents/decisions.md`, as the next list states.
- Each skill's `agents/openai.yaml`. It holds Codex display metadata, and Codex
  reads the `SKILL.md` frontmatter.
- The wrapper skills `grill-me` and `grill-with-docs`. Each one only invokes
  `grilling`, or `grilling` and `domain-modeling`, so `/grilling` starts the
  same interview.

`domain-modeling/GLOSSARY-FORMAT.md` is byte-identical to the source.
`grilling/SKILL.md` differs from the source in these ways:

- It asks each round through the host's question tool, with plain prose as the
  fallback, in place of the source's emoji-marked `Q1`/`Q2` template. Each
  question still carries its context and a recommended answer, now as the
  first option, and a round larger than the tool's per-call cap spans several
  calls.
- A question whose options are not exhaustive ends with an option to explore
  others, which keeps it open for a wider option set in the next round.

`domain-modeling/SKILL.md` differs from the source in these ways:

- It records a decision as an entry in `.agents/decisions.md`, and not as an
  ADR under `docs/adr/`. It states the entry shape inline, because a
  satellite's copy of that file may not state it. It keeps the source's three
  tests for when a decision earns a record.
- Its description and both file-structure diagrams name `.agents/decisions.md`
  in place of `docs/adr/`. In a repository with several contexts, one
  `.agents/decisions.md` holds the decisions for every context.

## Carried at a later commit

`.agents/skills/diagnosing-bugs/SKILL.md` comes from
`skills/engineering/diagnosing-bugs/SKILL.md` at commit
`4ae2317ddb22b046e26455e4f9c9b3aaaf62212d`. Its `agents/openai.yaml` and
`scripts/hitl-loop.template.sh` are not carried. `SKILL.md` differs from the
source in these ways:

- The tenth way to build a loop is human-run steps that print every value
  separating the hypotheses, in place of the HITL script, and the
  agent-runnable criterion points at those steps.
- It checks `.agents/decisions.md` for the area, in place of ADRs.
- Phase 3 ranks the most recent change first when something that worked has
  stopped working, and states the ranked list in an update and always
  proceeds, in place of showing it to the user and proceeding without an
  answer only when the user is away.
- Phase 5 notes a missing seam in the report, in place of flagging it for a
  later phase, and ends by sending the agent to the Stuck lens in
  `.agents/lenses.md` after two failed fixes.
- Phase 6 deletes throwaway prototypes, with no option to keep them.
- Its description adds three Fix triggers: no command that goes red on the
  defect can be built, its first run does not make the cause plain, or a fix
  has failed.
- Phase 1 drops the loop-forcing pep talk ("Be aggressive. Be creative. Refuse
  to give up.") and "genuinely" from the loop-exit heading; Phase 2 replaces
  "load-bearing" with "required" / "necessary".

## Adapted text at a later commit

`.agents/rules/testing.md` adapts lines from
`skills/engineering/tdd/SKILL.md` at commit
`4ae2317ddb22b046e26455e4f9c9b3aaaf62212d`: the tautological and
implementation-coupled anti-patterns, with the `add(a, b)` example and the
refactor tell. The rule carries no other part of `tdd`. Its seam agreement and
vertical slices are planning steps, which the rule leaves to the Build
workflow, and its loop and its pointer to `codebase-design` are not carried.

## License

```text
MIT License

Copyright (c) 2026 Matt Pocock

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```
