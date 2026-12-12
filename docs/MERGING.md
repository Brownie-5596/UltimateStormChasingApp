# Merging safely (every session)

Sessions merge their own pull requests into `main`. These rules make sure `main` always builds and that nothing can
ever be lost: every merge can be undone, and earlier versions always stay in the history.

> This replaces the old line "Don't merge your own pull request" in CLAUDE.md / docs/RULES.md.

## Never
- Never put the owner's personal name in a commit message, branch name, pull request, issue or comment (see the
  privacy rules in `docs/RULES.md`).
- Never force-push, rebase or rewrite `main`'s history, and never delete `main`, `restore/*` branches or other
  sessions' branches.
- Never commit straight to `main`. Always merge through a pull request.
- Never merge with red checks, failing tests or unresolved conflicts.

## Before merging
1. Bring your branch up to date: `git fetch origin main` and **merge** `origin/main` into your branch (no rebase).
   Fix any conflicts (keep every module's registrations in shared files).
2. Run every Swift package's tests (`swift test`) and the Python tests for folders you touched.
3. Push, and wait for the iOS build on that exact commit to pass:
   `gh api repos/Brownie-5596/UltimateStormChasingApp/commits/<sha>/check-runs` until the build is
   `completed/success`. (GraphQL isn't available in cloud sessions; use these REST calls.)
   The build skips changes that only touch `*.md`, `docs/`, `tools/`, `engine/`, `data/` or `research/`. If that's
   all your branch changes, there's no build to wait for: your own tests for those folders are the check.

## Merge only if all are true
- The build passed on your branch's latest commit, and all tests pass.
- GitHub says the pull request merges cleanly:
  `gh api repos/Brownie-5596/UltimateStormChasingApp/pulls/<n> --jq '.mergeable_state'` is `clean`.
- You stayed in the folders your spec owns; any shared-file changes are small and listed in the pull request.
- You did **not** change: the audio session or the radio's existing behavior (outside spec 12's hooks), the build
  workflow or release setup, or another module's folders.

Then merge with a **merge commit** (so it can be undone as one piece):
`gh api -X PUT repos/Brownie-5596/UltimateStormChasingApp/pulls/<n>/merge -f merge_method=merge`
If `main` moved while you were waiting, go back to "Before merging" step 1.

## After merging
- Check the build on the merge commit on `main` (same check-runs call with the merge commit's sha).
- If it fails, **undo your merge right away**: on a new branch `revert/<your-branch>`, run
  `git revert -m 1 <merge sha>`, push, open a pull request, and merge it (it's allowed even while `main` is red).
  Then comment on your original pull request with what broke, and fix it on your branch.
- Add a short comment on your pull request: merged, build result, and the iPad test steps (written the way
  `docs/TEST_STEPS.md` says).

## When not to merge
Leave the pull request open for the Integration session (spec 99), with a comment saying why, if: the build won't go
green, conflicts in shared files aren't clear-cut, you had to touch another module's folder, or you're unsure.

## Restore points
After each wave, the Integration session saves the last good commit as a branch named `restore/wave-<N>-good`
(cloud sessions can't push tags, so restore points are branches):
`git push origin <sha>:refs/heads/restore/wave-<N>-good`. Never delete or move these branches.
If something goes badly wrong, undo back to a restore point with revert commits
(`git revert --no-commit restore/wave-<N>-good..HEAD`, then commit on a branch and merge it through a pull request).
Never reset `main`.
