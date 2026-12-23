# Decisions: lead

## L-1: How many lanes to run at once
- **Question:** Start all lanes now, or hold some back for the storm build?
- **Options:** (a) everything at once, as spec 24 says; (b) storm lanes plus the drift map and icons first, the rest
  as soon as the storm lanes have open pull requests.
- **What I picked, and why:** (b). All lanes share one small machine and one usage limit. Ten at once would slow the
  storm build and could use up the limit before it's published.
- **Assumptions:** the storm build matters more than how much of Stages 2 and 3 is done by morning.
- **How sure:** medium.
- **What I did:** started 1A (split in two so it finishes sooner), 1B, 1C, 2D and 3A first.
- **To change it:** nothing to change; it only affects the order.

## L-2: Publishing the fixed road files before merging the fix
- **Question:** Merge the road file fix first, or publish from its branch?
- **Options:** (a) merge, then publish; (b) publish from the checked branch, merge after the storm pull requests.
- **What I picked, and why:** (b). Merging anything makes the waiting storm pull requests out of date and sends them to the back of the line for GitHub's Mac machines.
- **Assumptions:** the branch won't change before it merges.
- **How sure:** high.
- **What I did:** published all six states from `fix/24-1c-tiles` (PR #46), after ND and NE test builds had every road in them.
- **To change it:** re-run the Data layers workflow on `main`.
