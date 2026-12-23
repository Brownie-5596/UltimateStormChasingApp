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
