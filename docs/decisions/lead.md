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

## L-3: Storm messages will be spoken for different storms after a fix
- **Question:** NOAA's storm file cuts each storm's east-west position to a whole degree, so the app placed radar storms up to 55 miles off. Fixing it changes which storms the radio's storm messages mention. Is that "changing how the radio speaks warnings"?
- **Options:** (a) stop and ask; (b) fix it now.
- **What I picked, and why:** (b). No wording, limit or setting changes, and N W S warnings don't use this data. The old messages named the wrong direction and distance.
- **Assumptions:** nobody relies on the wrong positions.
- **How sure:** high.
- **What I did:** merged the fix through PR #56 (details in PR #60).
- **To change it:** undo PR #60's change, or turn the storm messages off in the radio's settings.

## L-4: Keeping a copy of the storm-ready version
- **Question:** The release page moves on with every merge. How do you still get exactly 0.3.73?
- **Options:** (a) stop merging app changes until after the storm; (b) keep a copy somewhere else.
- **What I picked, and why:** (b). This session isn't allowed to create releases, so the file was sent in the chat, and the code is saved as the branch `restore/storm-ready`.
- **Assumptions:** you can save the file from the chat.
- **How sure:** medium.
- **What I did:** sent the file and said so in the storm test issue.
- **To change it:** the branch can be built again at any time.

## L-5: What a post about a reopened road may do
- **Question:** The PC program still misreads some posts as "reopened" (4 of 27 real posts it hadn't seen). Should a trusted agency's post be able to show a road as open?
- **Options:** (a) yes, with better wording rules; (b) show it as "a post says", and keep the closure until the state 511 feed drops it or it ages out.
- **What I picked, and why:** (b). A road wrongly shown as open can strand you; a road shown closed a little too long only costs a look at 511.
- **Assumptions:** you can check 511 when a post says a road reopened.
- **How sure:** high.
- **What I did:** asked for it in PR #61. A reopening on its own is never spoken or sent to your phone. The first version could mix up two roads, so it's simpler now: 511 dropping a closure doesn't clear a post's closure either. It stays until it ages out.
- **To change it:** ask a session to let official posts clear a closure.
