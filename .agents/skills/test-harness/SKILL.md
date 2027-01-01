---
name: test-harness
description: Builds, audits and repairs the machinery around a test suite so its verdict can be trusted and it runs fast enough to gate every push. Covers the one command that is the suite, isolation, waiting and clocks, the parallel runner and how it stops, measuring and cutting suite time, CI parity, flaky tests, and the gate before a push. Use when setting up tests for a project, when a suite is slow, flaky, hangs, passes alone but fails in the full run, fails only in CI, or skips silently, when adding a test runner, CI test job, pre-push gate or test seam, and when asked to audit or speed up a test suite.
---

# Test harness

The harness is everything around the tests: the command that runs them, the environment each one gets, how waits and clocks work, how a hung test is stopped, what CI runs, and what gates a push. Its job is a verdict you can trust, fast enough that it runs before every push. How to write one test (independent expected values, test through the public interface, mock at boundaries, mutate each new test once) is `.agents/rules/testing.md`; this skill does not repeat it.

## Contents

- Start with the audit table
- 1. The verdict
- 2. Isolation
- 3. Waiting and time
- 4. The runner
- 5. Measure, then cut
- 6. Reworking a slow test without losing coverage
- 7. CI parity
- 8. Flaky tests
- 9. The gate before a push
- Report

## Start with the audit table

Before changing a harness, write the audit table in your reply, one row per numbered property below, with the columns `property`, `status` and `evidence`. The status is `holds`, `fails`, `unknown`, or `n/a (<why>)` for a property the project has no use for (no emulator, no visual baseline); the evidence is a `path:line`, a command and its output, or a CI run. Read the runner's config, the CI workflows, the pre-push or deploy scripts and the slowest test files; run the suite once and time it, unless running it is the problem. Fix in this order: the verdict (section 1), then isolation (2), then time (3), then speed (4 and 5). A fast suite whose verdict lies is worse than a slow accurate one.

## 1. The verdict

1.1 **One command is the suite, and every gate runs it.** CI, the deploy script, the pre-push step and any merge tool run the same list, not copies of it. Where two systems must run the suite (two CI providers, a hand deploy and CI), a test compares what each runs and fails on drift: tool versions, the check command, the list.

1.2 **The exit status is the verdict, and the last lines name every failure.** End with `all checks passed` or one `FAILED: <check>` line per failure, so a log tail is enough. Printing `PASS` means nothing; the process status counts. A pipeline returns its last command's status, so `run-tests | tee log` passes whatever the tests did unless the shell runs with `set -o pipefail`.

1.3 **A gate counts what it ran and fails on zero.** A smoke script that hit end-of-file under `set -e` printed its header, ran no checks and let two production deploys through. A gate that passes what it never opened is worse than no gate, because its exit code looks the same.

1.4 **A skip or a retry is printed and counted, or it is a failure.** A test that skips when a tool is missing runs nowhere once every machine lacks the tool. Make a missing tool fail, with an opt-in such as `--needs browser`, or print `skip <what> (<why>)` and the count in the summary. Skip a platform-only case by name, never by silently passing it. A rerun plugin that turns a flaky failure green hides it the same way: print each retry and count it. A quarantined test (`tests.quarantine` in `.agents/policy.json`, set only by the operator for a sanctioned test) still runs, prints its result and is counted; it stops failing the gate only until its expiry date.

1.5 **Check with the settings the build uses.** A strict type check passed while the deploy type-checked without `strictNullChecks`, and two errors reached a production build. A validator that reports type errors as warnings and exits 0 needs its output read (`grep 'error TS'`) or it gates nothing.

1.6 **A gate's own tests run inside the gate**, so a commit that breaks the gate fails it. And every change that can break a check starts that check: a path filter that omits a folder silently drops its tests, so test the filter.

1.7 **A test runs somewhere, or it is not a test.** For every test file, name the command and the CI job that runs it. Tests "written but never run" and suites that need a build plus emulators no job provides are common; mark them `fails`.

## 2. Isolation

2.1 **Each test gets its own temporary folder, HOME and config folders**, a pinned timezone and locale, no stdin, and none of the caller's tool variables (clear `GIT_DIR`, `GIT_WORK_TREE` and the rest before a test runs git). A test that writes relative to its own script writes the checkout; run the suite in a copy of the tree, and fail the run when a test changed the checkout's settings or a tracked file.

2.2 **No test reaches production.** Guard every client with a loopback or demo-project check in one shared helper (three copies of such a guard drift apart). A test of a third party's live data is marked `live` and excluded by marker, not by ignoring its file: one such file held 60 offline tests that had been excluded with it.

2.3 **A shared service is shared state.** A second emulator deleted the first one's files; a shared emulator killed for memory made every later run in the batch invalid; fixtures seeded once vanished. Give each run its own instance, or reseed in the suite's global setup and treat a connection refused as the run's failure, not the test's. Bind a test server to port 0 or a per-worker port; a fixed port collides as soon as checks run in parallel.

2.4 **Build expensive state once and copy it.** A private database per test module that replays every migration made a suite spend most of its time in setup, and setups timed out under memory pressure with nothing wrong in the code. Start one server for the run and give each test a database copied from a migrated template (`CREATE DATABASE ... TEMPLATE`), or roll back a transaction per test. Under parallel workers each worker is its own session, so a session-scoped fixture runs once per worker; build the shared server once behind a file lock keyed by the run, as pytest-xdist documents. A fixture repository is built once and copied with `cp -R`, not rebuilt per section.

2.5 **State that grows per worker overflows.** A shared test login gained a membership per test until one worker passed a limit; a test that raised the root logger's level made a later test capture nothing. Reset process-wide state in a fixture, and give each writing test its own records.

2.6 **A teardown that fails makes a loud failure**, or the test passes and poisons the next one. Track the processes a test starts by pid file, never by `pgrep -f <pattern>`: two copies of a test running at once killed each other's children that way.

2.7 **Held-out test data stays unreadable to the model.** When a suite validates parsers, billing, ML, or business rules against operator-only fixtures the agent must never see or overfit to:

- Point held-out tests at `HELDOUT_TEST_DATA_DIR`. When the variable is unset (ordinary agent runs and public CI), skip only the held-out tests, printing and counting each skip by name (1.4) without weakening visible tests. When `HELDOUT_TEST_DATA_DIR` is set but missing or unreadable, fail loudly so a broken vault path never passes silently.
- Keep held-out fixtures outside agent read scope — on macOS, inside the kernel-isolated vault `/private/var/colloid-vault/<project>` (owned `root:_colloidvault`, `0750`/`0640`, so operator-owned agent processes receive kernel `EACCES` and untrusted test runs executed as `_colloidvault` get read-only access), invoked only by the operator via `colloid-vault run <project> -- <test-cmd>`.
- For any additional local held-out directory a repository uses, list it in `.agents/policy.json` under `tests.heldout_paths` (tamper-protected by `tests_policy.py` and enforced as an agent-facing nudge by `heldout-data-guard.sh`). Agents never probe or request the contents of held-out paths.

## 3. Waiting and time

3.1 **Inside a test, wait on the condition, with a bounded deadline and a named failure.** Poll every 0.05 to 0.1 s with a generous limit, so the wait costs what the work costs and the limit trips only on real failure. A bare sleep is right only when the timing itself is under test, and then it starts after waiting for the trigger and carries a comment saying why.

3.2 **Classify every row whose result depends on wall-clock time**, in a table of `check:line`, what it waits for, its bound, and the bound's source, then give each its exit:

- A bound in product code gets a test seam: one environment variable, read where the bound is defined, validated (a value that is not a positive number falls back to the default with one stderr line), marked as a test seam, and set by the test to about 1 s with at least 2 s of stated slack. The test's own fake delay stays longer than the seamed bound, or the row stops catching the defect it was written for.
- Add one row with the seam unset that pins the production default on both sides. A floor-only row (`waited >= 1.4 s`) let a default of 6 s pass.
- A lower bound measures from before its own setup, so load cannot shorten the wait it measures.
- A test's own poll or window is lengthened to hold under the heaviest load the suite runs at.
- A deadline counted in loop passes changes when a seam shortens the poll: name the new effective deadline in a comment.

3.3 **Fake the clock instead of reading it.** Inject the clock (or pin `Date.now`) so a throttle test asserts exact values; one that compared real elapsed time flaked at 54 s against 55, and its first fix with real time flaked again. Fixtures anchored to calendar dates expire silently: anchor them to the injected clock, and run an advisory sweep with the clock moved a year ahead.

3.4 **A performance row inside a test counts work, not seconds.** A fixed budget fails on a loaded host; a ratio against a reference on the same host held better but still flaked. Count queries, launches or rows touched where the defect is "too much work". Budgets against a stored baseline (bundle size, start-up time) are the `perf-budget` skill's.

## 4. The runner

4.1 **Run checks in parallel by default**, with the job count from the CPU count and the load at start (fewer jobs under load, never below a floor), and `-j` to override. A check that cannot share the machine yet goes on a short serial list, each entry with the exit that removes it.

4.2 **Every check has a wall-clock limit, and the runner stops a check by its process tree**: snapshot the tree, TERM it, wait about 2 s, KILL what is left. Start every check in the runner's process group, so one group kill reaches every check; when the runner does not lead its group (`run-all | less`), a group kill also reaches processes it did not start, so it signals only its own tree. Never report a check as passed after signalling it.

4.3 **Every exit the runner can catch stops the checks and writes the record**: a normal end, INT, TERM, HUP, a closed output (`| head`, a closed terminal), an exception. Wrap the main loop once so any exception stops the checks first; fixing each trigger separately (a broken pipe, then a closed terminal, then an encoding error) took three review rounds and left the class open. Re-raise the signal afterwards, so the caller sees death by that signal. Name what is not covered: a SIGKILL or a crash of the runner itself needs an outer watchdog in the checks' session that kills them once the runner is gone; signals left at their default (QUIT, USR1) end it at once; and with no process listing it can signal only the checks it started, not their children.

4.4 **One full suite at a time per machine.** Two full runs halve each other's cores and trip each other's limits; queue the second behind a lock, or refuse it with a message naming the run in progress.

4.5 **Each check logs to its own file**; print the tail of each failed check's log, keep the logs on failure, remove them on success. A failure in the full run that passes alone needs its full traceback from that run (`--tb=short`, not `-rf` alone), or it cannot be diagnosed.

4.6 **A hang is turned into a failure that names where it hung**: a per-test timeout that dumps stacks (`faulthandler_timeout`), larger than the test's own retry worst case so it does not hide which phase failed.

## 5. Measure, then cut

5.1 **Write one timing record per run**: each check's start and end offsets, elapsed, CPU seconds and outcome, and the load at start; keep the newest 50. Print the ten slowest and the total. Record wall-clock time beside the monotonic clock: on macOS the monotonic clock stops while the machine sleeps, so a run that crossed a closed lid reports normal durations while its wall-clock rows failed. A gap between the two means the run does not count; print it. `caffeinate -i` does not hold a closed lid.

5.2 **The longest check is the floor.** With j jobs, a run takes at least the larger of E/j and m, and at most `E/j + (1 - 1/j) * m`, plus the serial checks, where E is the parallel checks' summed time and m the longest. Cut the longest first, and measure the result rather than trusting the arithmetic: a check measured at about 22 s alone took 302 s, with 225 CPU-seconds, inside a run of 8 jobs, and became the run's longest.

5.3 **Profile before reworking**: time each section of the slow file and count its process launches and repository or database builds. When system CPU equals user CPU, the cost is process creation and file traffic, not computation.

5.4 **Size limits from measured runs**: a CI timeout from a trial (one used 712 of 900 s on a small runner), shards from recorded durations kept current as slow tests are added. Under parallel workers every worker must collect the same tests in the same order, so no random values in test names.

5.5 **Prove a timing change under load**: run each changed check alone, then two copies at once beside eight CPU-burning processes (`yes > /dev/null`). Stop the burners afterwards and confirm none is left (`pgrep -x yes`).

## 6. Reworking a slow test without losing coverage

6.1 **Record the named assertions first**: the pass lines a run prints and the patterns it checks, at a fixed commit. The reworked file keeps that set, and each removal is named with its reason in the commit that removes it.

6.2 **Call functions in one process where launching is not the behaviour under test**, and keep one launch row per entry point. One file went from 1,035 launches of its tool to 7, and from 287 s to 154 s on a quiet machine; another cut its CPU from 126 to 74 seconds by giving each section a fresh copy instead of judging every earlier section's leftovers.

6.3 **Break the behaviour once per kind of row you moved**, in a scratch copy of the product, and see the row fail. A reworked row that passes vacuously is the main risk; reworks also find rows that were already vacuous.

6.4 **Find order dependence on purpose**: run a reworked file alone and inside the suite, and run the suite in random order with the seed printed (`pytest-randomly`, a runner's shuffle flag), so a failure can be replayed.

## 7. CI parity

7.1 **Pin tool versions exactly and test the pin**: a test fails when CI's version drifts from the project's declared floor or version file.

7.2 **Expect OS differences** (`stat -f`, `shasum`, `sed -i`, GNU against BSD or uutils tools, line endings rewritten on Windows checkouts). Force LF checkouts, and skip a platform-only case by name with a printed count.

7.3 **Rendered output has one canonical platform**: visual baselines come from one pinned image, not each machine, and a baseline update is reviewed like code.

7.4 **Make CI runs cheap and bounded**: cache container images (anonymous pulls are rate-limited on shared runners), a timeout on every job, one trigger per change (push and pull_request together run everything twice), and cancel superseded runs.

7.5 **A required check means something only if nothing else is advisory by habit**: a non-required check failed 14 times in a month and every change merged anyway. Make it required, or delete it.

## 8. Flaky tests

8.1 **A flake is a defect with a cause.** Reproduce it under load (two copies and CPU burners, 5.5), capture its full output, and fix the cause; the usual ones are a wall-clock bound (3.2), shared state between tests (2.3 to 2.5), order dependence (6.4), and a wait on a guess instead of a condition (3.1). When a fix fails or the cause stays hidden, work the `diagnosing-bugs` skill.

8.2 **Ignored flakes hide real failures**: a suite that is often red trains everyone to rerun. A test that cannot be fixed now moves to a non-gating suite with a cap on its size and an owner, and leaves it fixed or deleted.

## 9. The gate before a push

9.1 **Run the full suite once on the exact tree about to be pushed**, in a copy, and record which tree passed; run narrow checks while editing. A suite too slow to run before a push gates nothing: a two-hour suite ran by convention and missed what it was meant to catch. Speed is what makes the gate possible.

9.2 **Before a deploy, the deploy script runs the gate itself** and refuses on failure, then smoke-tests what it deployed, counting the checks it ran (1.3).

## Report

Close the work with these, in this order:

1. The audit table again, each row's new status and evidence.
2. The suite's elapsed time before and after, each with the load at its start.
3. The ten slowest checks after.
4. Every skip and retry, each with its reason.
5. Each row still `fails` or `unknown`, with the one next action for it.
