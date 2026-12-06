# Processes

Read before starting background processes, containers, emulators, or long-running
stateful workflows.

## Long-running work

Design stateful workflows to survive interruption: preserve completed work,
resume from checkpoints, make retries idempotent where practical, isolate
partial failures, never consume their own output, and expose phase, progress,
recovery state, and errors.

Where the host notifies on completion (background shells, subagents), end the
turn instead of polling or sleeping. Otherwise poll a condition with a cap
(`timeout 120 sh -c 'until <check>; do sleep 2; done'`) instead of a fixed
sleep. Run commands within the foreground timeout in the foreground, and inspect
resulting state rather than trusting exit code 0 alone.

## Tear down what you start

Time teardown by restart cost:

| Started | Stop it |
|---|---|
| Browser page or device session | After its last observed interaction |
| Dev server or background shell | At the end of the turn that needed it |
| Container, compose stack, or emulator | Once the unit's work finishes |

Keep a process running longer only when the user asked or the next step needs
it, stating why. `teardown-gate.sh` blocks turn end once on leftover browsers,
device sessions, dev servers, or watchers, and blocks on containers, build
watchers, and emulators after the next `git push`.
