# Review: plain-words run, both lanes (2026-12-06)

Reviewer: `reviewer` persona on Opus, one round over both lanes at Critical
stakes. Renames `a923321..cd8d58a`; label-warning `a923321..fc76d31`. The
serious findings follow as returned; the minor ones are condensed to location,
defect and fix. Findings carry anchors for citation.

CONFORMANCE: no — the renames lane meets the plan apart from wording slips. The label-warning lane has three serious gaps. (a) No live session has ever fired the hook, and its turn boundary rests on a host write order nobody has observed. (b) It exempts labels found in the wrong prompt. (c) It adds an exemption the plan does not list, with no test, and that exemption lets bare-label status lists through.
EFFECTS: none. This was a static review. I ran only read-only git, grep and status commands, plus one read of an operator transcript to check how UserPromptSubmit rows are ordered.

## Lane: label-warning

### finding-1
`[serious / done-evidence, turn boundary] .agents/hooks/lib/turn-text.py:107-109 (read_turn), .agents/hooks/policy/label-warn.sh:30, .agents/test-label-warn.sh:20-23` — evidence:inspection; recurrence:not-found (run events, test files); trigger: the host writes the just-submitted prompt row to the transcript before it runs UserPromptSubmit hooks (in the real transcript the prompt row comes before the hook-context attachment rows, 0.46–3.66 s earlier by timestamp, which fits either write order); `read_turn` stops at the newest typed user row, so if that row is the new prompt, `last-message.py` prints "" and the hook never warns; the fixture `write_transcript` never appends the new prompt row, QA's Acceptance 6 ran only through that fixture, and the writer says the hook never fired live; risk: the feature does nothing in production while every check stays green; fix: skip a trailing typed row whose text equals the payload `prompt` before reading the turn, add a fixture row with the new prompt already present, then fire one real prompt in a live session; next: the disprove pass plus one live prompt; residual: the host's write order is unknown; cost: about 10 lines plus 1 test row; recommendation: fix

### finding-2
`[serious / contract: user-supplied names] .agents/hooks/policy/label-warn.sh:25-27,34; .agents/hooks/lib/bare-labels.py:112` — evidence:inspection; recurrence:not-found; trigger: the operator writes "status of slice 5a?", the reply says "slice 5a is done", and the next prompt is "thanks" — the exemption checks only the new prompt, never the prompt the judged reply answered; risk: the session is told to gloss labels the operator wrote, against root `AGENTS.md:113` ("A name the user supplied needs no gloss") and the plan's "any label present in the operator's prompt"; the Acceptance 5 "question 8" row passes only because the detector test hands the prompt in directly; fix: return the text of the typed row that opened the judged turn from `read_turn` and pass it with the new prompt; next: lane correction; residual: how far back "recent" reaches; cost: small; recommendation: fix

### finding-3
`[serious / concession drift, measurement integrity] .agents/hooks/lib/bare-labels.py:96-101 (defined), used at :111` — evidence:inspection, traced through the regexes: at line start, "- 5a: done", "5b. in review", "**5c** — blocked" and "- lane H: done" all match `defined()` and are dropped; recurrence:not-found; trigger: any status list in a reply, the shape the operator complained about, and the shape Acceptance 8 asks for; risk: an exemption outside the plan's list, with no test row, that lets the main failure through and lets the writing-rule trial pass replies that break the rule; fix: delete `defined()`, or get the operator's ruling plus a test row per form; next: lane correction, then rerun Acceptance 5 and 8; residual: none; cost: about 6 lines; recommendation: fix

### finding-4
`[minor / boundary: gloss detection] .agents/hooks/lib/bare-labels.py:90-91` — any opening bracket after a label counts as a gloss, so "5a (merged), 5b (in review)" passes clean; the first branch needs a letter right before "(", so "**the approval gate** (5b)", `"approval gate" (5b)` and "the gate (5a, 5b)" are flagged; fix: let the name before the bracket end in a markdown or quote character, accept comma lists inside the bracket, require a gloss of at least two words; recommendation: fix

### finding-5
`[minor / boundary: prompt exemption too broad] .agents/hooks/lib/bare-labels.py:112` — `mentioned(prompt, token)` matches the bare token, so "slice 3" is exempt whenever the prompt contains "3", and "cell A" or "lane A" whenever it uses the article "A"; fix: for noun labels, match the full label; recommendation: fix

### finding-6
`[minor / false alarms] .agents/hooks/lib/bare-labels.py:42-44` — flagged: "7d", "30d", "27B", "7b", "3D", "1080p", the commit hash "318501d", "Q3", "P50", "R2", "L2", "F1", "M5"; the unit list and allow list are closed lists; growing them per complaint is the concession drift the plan names; one option is to flag number-letter and capital-digit forms only when two or more of the same shape appear in one reply; next: operator ruling; recommendation: defer

### finding-7
`[minor / vacuous tests] .agents/test-label-warn.sh:93,94` — the "Step 3 of the runbook" and "question 8" rows pass only because "step" and "question" are not in `NOUNS`, so neither exercises the same-message definition or prompt exemption; the same-message definition exemption is not implemented, since "option B" and "Step 3" are never flagged; fix: use labels the detector does flag, or record that steps and options are never flagged; recommendation: fix

### finding-8
`[minor / state: Stop fallback meaning] .agents/hooks/lib/last-message.py:37 vs .agents/hooks/policy/stop-investigate.sh:15-17` — with an empty `last_assistant_message`, the fallback now returns an earlier message of the same turn, while the hook's header says "a mid-turn question the model then answered itself is not a punt"; fix: align the header comment with the plan's chosen behaviour; recommendation: accept, after updating the comment

### finding-9
`[minor / trigger scope] .agents/claude/settings.json (UserPromptSubmit registration)` — evidence: a `task-notification` user row is followed by `hook_additional_context`, so UserPromptSubmit fires on background-task notifications; risk: the warning fires when the operator did not write, and the notification text becomes the prompt exemption; fix: exit 0 when the prompt is a task notification; recommendation: fix

### finding-10
`[minor / operability] .agents/hooks/policy/label-warn.sh:40` — more than 8 labels are cut to 8 without saying so; fix: append "and N more"; recommendation: fix

## Lane: renames

### finding-11
`[minor / contract wording] .agents/playbooks/hostile-review.md:139,143` — "`unverified` stays blocking as `confirmed` does" and "so the operator sees every blocking finding" use "blocking" in its old sense, blocks the round, now also the name of one severity; line 143 reads as if only the top severity reaches the walk-through; fix: "stays in force as `confirmed` does" and "sees every finding that blocks the round"; recommendation: fix

### finding-12
`[minor / test strength] .agents/test-workloop.sh:1094` — the `--severity P0` check accepts any non-zero exit; fix: assert exit 2 and "invalid choice" on stderr; recommendation: fix

### finding-13
`[minor / internal contradiction] .agents/skills/market-researcher/SKILL.md:115,125; .agents/skills/market-researcher/AGENTS.md:13` — lines 115 and 125 mark claims bare `(unverified)` while the table requires the kind; `AGENTS.md:13` reads "are a provenance axis and does not replace"; fix: write the kind at 115 and 125, "does" to "do"; recommendation: fix

### finding-14
`[minor / seam wording] .agents/hooks/lib/workloop-inbox.py:224; test at .agents/test-workloop-inbox.sh:146` — the digest reads "db carries blocking"; fix: "carries a {severity} finding"; owned by neither lane; recommendation: fix

### finding-15
`[minor / wording] .agents/iterm/bin/pane-run:570` — "First probe" suggests a series where there is one `--probe`; fix: "Probe: …"; recommendation: fix

## Seams (not findings)

- `AGENTS.md:40` and `:113` contradict the renamed contract until the lead's edits land; land them in the same push.
- `demo/check-inventory.py` fails at both tips until the demo update: no card for `label-warn`, stale embedded copies. The run's `--verify` leaves it out, so `integrate` passes while `.agents/suite.sh` fails until then.
- The Codex and Kimi breadcrumb and the `decisions.md` lines are the lead's.
- `bare-labels.py` flags `P0`–`P2`, so the claims-app sync carries both lanes together.

AMBIGUITY: "a step or option defined in the same message" is exempt — (a) flagged unless defined in the same message; (b) never flagged; code: b.
AMBIGUITY: "the operator's recent prompt text" — (a) only the new prompt; (b) the prompt the judged reply answered, plus the new one; code: a.
HANDOFF: qa-verifier — one live attended prompt with label-warn registered: does a previous reply saying "lane H is done" produce the context? This settles finding-1.

## Dispositions (lead, 2026-12-06)

- finding-1, finding-2, finding-3: adopted; the label-warning lane reopens. Each fix lands with a test row shown failing first, which stands as the reproduction the disprove pass asks for; finding-1 also gets one live prompt after landing.
- finding-4, finding-5, finding-9, finding-10: adopted in the same correction.
- finding-7: adopted, ambiguity resolved as (b): steps and options are never flagged, and the test rows say so; the prompt-exemption row uses a label the detector flags.
- finding-6: to the operator's walk-through.
- finding-8: accepted; the lead aligns the `stop-investigate.sh` header comment.
- finding-11, finding-12, finding-13, finding-15 (renames, minor): filed; the renames lane is accepted, and the lead offers the operator the four fixes after landing.
- finding-14: filed for the lead after landing.
- Second ambiguity resolved as (b): the prompt the judged reply answered, plus the new one.
