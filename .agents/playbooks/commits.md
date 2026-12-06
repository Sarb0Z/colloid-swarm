# Commits

Read before any commit, fixup, or rebase. Commit timing is governed by the
output style, or by repository instructions when they override it. Because Claude Code's built-in git
section is disabled (`includeGitInstructions: false`), its remaining rules live
here:

- Format subjects as `type(scope): what changed` (`feat`, `fix`, `docs`, `test`,
  `chore`) in plain words, stating observable effect before mechanism so a
  reader outside the session can follow it.
- A commit that deletes or rewrites a test file names each such file in its
  message with a one-line reason: the behaviour it pinned was replaced, a type
  now guarantees it, or it tested glue (`.agents/rules/testing.md`).
- Omit interactive flags (`git rebase -i`, `git add -i`).
- Use `gh` for GitHub pull requests, issues, and API calls.
- Put non-recipient `@name` tokens (`@reviewer`, `@types/node`) in backticks so
  GitHub notifies only intended logins.

## Split by logical change

Land multi-part work as small commits, one logical change per commit instead of
splitting by file or layer:

- Commit a preparatory refactor before the feature that uses it.
- Isolate any incidental bug fix in its own commit.
- Separate behavior changes to existing code from preparatory refactors and
  exposing features so `git log` / `git bisect` isolates them.
- Commit vendored drops alone.
- Keep coupled parts (co-dependent code halves, data and its loader) in one
  commit.

Every commit must build and pass its narrowest covering check (test, file,
package, or workloop `--verify`). The lead runs the declared full suite once on
the tree about to be pushed (and reruns it if a fold or trailing fix changes
that tree); cells run the full suite only when briefed, and uncovered changes
(such as CI config) wait for the pre-push run, so history bisects by build and
covering checks while distant test breakage surfaces at push. State in the
report when a repository declares no suite, or propose the commit split when
leaving work uncommitted.

## Folding a review fix

Fold review fixes into the commit they correct when that commit is unpushed,
unintegrated by `workloop`, and in a tree with no concurrent writer:

```sh
git commit --fixup=<sha>
GIT_SEQUENCE_EDITOR=true git rebase --autosquash -x '<checks>' <upstream>
```

`<checks>` are the covering checks of the replayed commits. Inside `-x`,
`unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_PREFIX` before invoking git or
test suites so they do not target the repository under rebase. If any precondition fails or the rebase conflicts
(`git rebase --abort`), commit a trailing fix naming the commit it corrects.
