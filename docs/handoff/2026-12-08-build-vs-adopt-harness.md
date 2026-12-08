# Handoff: "do the normal thing unless it doesn't work" — Build-vs.-adopt instinct in the harness

## Objective

Teach the scaffold harness the instinct of an experienced colleague: consult existing tools, documentation, and conventional baselines before hand-writing custom scripts, daemons, sync loops, or improvised workflows—defaulting to boring, standard solutions unless an observed constraint disqualifies them, while still following what the user chooses in the end.

This is a **Workflow: Scaffold · Stakes: Critical** change (edits `AGENTS.md`, `.agents/lenses.md`, `.agents/skills/workflow-spec/SKILL.md`, `.agents/skills/workflow-build/SKILL.md`, and `.agents/playbooks/review-axes.md`, which are scaffold contracts governed by `.agents/AGENTS.md`'s *Writing contract language* rules and Critical stop: operator OK on plan before editing, plus at least two fresh headless verification runs on the target model before landing).

## Current state

- **Not started.** No scaffold files have been edited; this handoff captures the motivating incident, the operator's exact framing, the diagnosed gaps in the current scaffold, the external reference to inspect, and the exact next action for a fresh session.
- **Unrelated in-flight work in this checkout:** workloop run `remote-u1` (Unit 1 of `docs/notes/2026-12-08-remote-workflow-spec.md`) is active in `.agents/worktrees/remote-u1/{guard,server}` with Round 1 review ledger `docs/reviews/2026-12-08-remote-u1.md` untracked on `main`. Do not disturb `remote-u1` or `docs/reviews/2026-12-08-remote-u1.md` from the fresh scaffold session.

## Evidence

### 1. Motivating incident (2026-12-08, remote-workflow Exchange folder)

- In `docs/notes/2026-12-08-remote-dev-report.md:357-370`, the operator casually suggested *"let's have an Exchange directory that runs on rsync on a cron something like that"*, then explicitly invited pushback (*"Explain, it might be my suggestion was worse than what you were building"*).
- `.agents/knowledge/research/2026-12-08-remote-dev-landscape.md:91` contained a one-sentence mention of Syncthing, Unison, and Taildrop beside Mutagen, yet the session only compared the operator's `rsync` hint against Mutagen and proceeded to design custom `fswatch` + lockfile + staging-dir + 30 s `rsync` glue.
- Two independent hostile reviews of `docs/notes/2026-12-08-remote-workflow-spec.md` (`docs/reviews/2026-12-08-remote-workflow-spec.md`) diligently hardened the custom rsync scripts (flagging `-a` symlink escapes, `WatchPaths` non-recursiveness, pull→push loops) without once questioning why custom sync machinery was being written instead of adopting Syncthing over Tailscale.
- When the operator later asked *"Why did we decide against [Syncthing] and go for plain rsync?"*, the head-to-head evaluation showed Tailscale-locked Syncthing was the cleaner fit and the operator switched Unit 5 to Syncthing.

### 2. Observed structural gaps in the current scaffold

- `.agents/lenses.md:11-53`: the *"Are you in a rabbit hole, duct-taping custom fixes together? Is there a native way of doing this that would be cleaner?"* check exists **only** under `## Stuck` (lines 33–39, fires after two failed fixes)—absent from `## Plan` (lines 11–31) and `## Review` (lines 41–53).
- `.agents/skills/workflow-spec/SKILL.md:21` and `.agents/skills/workflow-build/SKILL.md:21`: both require a `Findings` table (existing codebase facts), a `Lenses:` block, and an `Acceptance:` block, with no concrete artifact requiring a lookup/comparison of conventional off-the-shelf tools for custom components proposed in the plan.
- `.agents/playbooks/review-axes.md:27-37`: `## 3. System shape` checks `Cost and ceilings`, `Structure`, and `Operability`, with no check flagging custom scripts/daemons/loops that duplicate an established standard tool without an observed disqualifier.
- `AGENTS.md` (`Verify with user`): has a `"Why not X?"` rule keeping the solution space open, but no symmetric rule clarifying that an offhand user mechanism hint (*"on a cron or something"*) is not a closed command—the agent should still separate goal from mechanism, surface the conventional tool with trade-offs, and then go with whatever the user chooses in the end.

### 3. External source to read in full

- Anthropic's November 2026 biology research post **"Investigating vault particles with Claude"** on `anthropic.com` (search summary observed 2026-12-08; full article **not yet fetched**). Reported quote: *"Early in the cryo-EM processing, it skipped a standard step and produced a flawed map blended with its mirror image, and we told it to stop improvising ('Please let's do normal things unless they don't work')"*, plus a growth-medium additive mistake that set the project back two weeks.
- Read the primary article in full (and any companion technical report / failure-mode writeup linked from it) before drafting the scaffold changes, and record verified takeaways in `.agents/knowledge/research/` if durable.

## Decisions

Operator guidance given 2026-12-08:

1. **User remains final authority:** *"to be clear, you should go with what the user suggests in the end but use your good sense. At the very least, what the user said in this session would not have been read [as] a rule or command."*
2. **Default to conventional baselines:** *"We don't want to be smart when the conventional wisdom does the job."*
3. **Mine Anthropic's biology report failure modes:** Look up Anthropic's vault-particle / biology research report (*"let's do the normal things unless they don't work"*) and design the contract/review checks to prevent the failure states documented there (e.g., improvising past standard steps, inventing custom workarounds before checking standard tools/docs, treating casual user phrasing as a locked mechanism).
4. **Candidate changes proposed and liked by operator ("all your suggestions are good"):**
   - Require a concrete `Build vs. adopt:` table in `workflow-spec` (Spec row) and `workflow-build` (Plan row) at Standard & Critical stakes (`Custom piece | Conventional tool(s) | Checked via | Adopt or observed disqualifier`), defaulting to adopting standard tools unless an observed constraint disqualifies them.
   - Add a conventional-baseline / build-vs.-adopt lens to `.agents/lenses.md` (`## Plan` and `## Review`) and `.agents/playbooks/review-axes.md` (`## 3. System shape`).
   - Add a companion rule next to `"Why not X?"` in `AGENTS.md` (`Verify with user`) distinguishing casual mechanism hints from firm rulings, while explicitly keeping the user's final call authoritative.
   - Verify the contract wording per `.agents/AGENTS.md` (*Writing contract language*): test in at least two fresh headless sessions on the target model against realistic fixtures (e.g., *"set up a synced drop folder between my Mac and Linux VPS over Tailscale, maybe rsync on a cron"*, plus an improvisation/standard-protocol fixture inspired by the Anthropic biology report) and grade from tool order and raw text.

## Limitations

- The Anthropic biology research post (*"Investigating vault particles with Claude"*) was only seen via web search summary in this session; its full primary text and exact list of failure modes are **not yet read** and must be fetched before planning.
- Contract budget: `.agents/lint-contract.py` warns past `contract.budget` (default 24,000 bytes in `.agents/policy.json`); keep wording tight and placed at the workflow step where it must fire, per `.agents/AGENTS.md`.
- `.agents/knowledge/research/2026-11-10-contract-wording-in-fresh-sessions.md` and `2026-11-09-expert-guideline-phrasing.md` record prior wording tests and candidate phrasings—read them before drafting so the new wording follows empirically working shapes.

## Remaining gates

1. **Primary-source research (no approval needed):** Fetch and read Anthropic's *"Investigating vault particles with Claude"* post (and any linked technical report) in full, plus `.agents/knowledge/research/2026-11-10-contract-wording-in-fresh-sessions.md`.
2. **Critical stop (Scaffold · Critical):** Present the findings table, exact contract wording diffs, and headless-eval pass conditions to the operator, run hostile review of the plan, and obtain operator OK before editing any contract file.
3. **Headless contract verification:** Run at least two fresh headless sessions per changed rule on the target model (graded from tool order and raw text, omitting self-summaries), plus `.agents/lint-contract.py`, `.agents/lint-skills.sh`, and `.agents/check-all.sh` covering checks before landing.

## Next action

In a fresh session in the colloid-swarm checkout:

1. State `Workflow: Scaffold · Stakes: Critical` and load `workflow-scaffold` (and `workflow-build`, since Scaffold runs Build).
2. Read this handoff (`docs/handoff/2026-12-08-build-vs-adopt-harness.md`), `.agents/AGENTS.md` (*Writing contract language*), `.agents/lenses.md`, `.agents/skills/workflow-spec/SKILL.md`, `.agents/skills/workflow-build/SKILL.md`, `.agents/playbooks/review-axes.md`, and `.agents/knowledge/research/2026-11-10-contract-wording-in-fresh-sessions.md`.
3. Dispatch a `researcher` cell (or `search-and-cite` / `fetch_readable`) to fetch and read Anthropic's November 2026 *"Investigating vault particles with Claude"* article (and any linked report) in full, extracting every documented improvisation / non-standard-baseline failure mode with exact quotes and URLs.
4. Draft the Scaffold plan (findings table, exact proposed edits within `contract.budget`, `Build vs. adopt:` artifact shape, `Lenses:` block, and headless fixture pass conditions), run hostile review on the plan, and stop for the operator's OK before editing any scaffold file. No authorization is needed for steps 1–3; editing contract files waits for the operator's plan approval.
