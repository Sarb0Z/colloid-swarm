---
name: workflow-verify
description: "Verify workflow: QA of a deployed or built artifact. Load before its first step."
---

# Verify

## When

- **Covers.** QA of a deployed or built artifact against the environment the user reaches (never a local stand-in); it changes nothing there.

## Steps by stakes

| Step | Standard | Critical |
|---|---|---|
| Name the claims under test and the environment, with the build or commit it runs | Yes | Yes |
| **Delegate** each surface to a `qa-verifier` cell; it closes what it started before it reports | Yes | Yes |
| Observe, do not infer: every pass carries a command, response, screenshot, or log line | Yes | Yes |
| Writes against a live system need the operator's approval first, one scope each | Yes | Yes |
| Report passes, failures, and coverage gaps; a failure goes to Fix, not into the report as a workaround | Yes | Yes |
| A second, independent cell reproduces each high-stakes claim | — | Yes |

## Done when

- Each named claim has a pass with its evidence, a failure handed to Fix, or a coverage gap, and every cell closed what it started.
