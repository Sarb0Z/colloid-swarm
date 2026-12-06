# Clean-up and behavior-impact review

Scope: only files touched in this session.

## 1. Clean-up on touched files

Treat each touched file as in scope in full, pre-existing faults included:
remove unused imports, dead branches, unused variables, comments describing
removed behavior, session TODOs, and throwaway iteration scripts or fixtures.
Stop browser contexts, dev servers, watchers, containers, and compose stacks
started for the unit, naming any kept process with its reason.

## 2. Behavior-impact review on touched files

Compare new behavior against prior behavior, report regressions or unintended
side effects, and update affected callers, tests, docs, and instruction files in
the touched domain.
