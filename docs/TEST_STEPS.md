# How to write test steps for the owner

Every pull request's "How to test" section, every "What you must do by hand" section, and every "ready to test" issue
follows these rules. The owner reads them on the iPad while tapping through the app, so he must never have to guess
where something is.

## Rules
1. **Start from something he can see.** Every step begins at the tab bar (**Radio**, **Feed**, **Map**,
   **Dashboard**, **Chase**; top center of the screen on the iPad, bottom on the iPhone) or at the gear button that
   opens Settings (top-left corner of the Radio tab).
2. **Write every tap, in order, with the exact text on the button** in bold, separated by ›. Use the label exactly as
   it appears in the code (check the code before writing it; never write a path you haven't confirmed).
3. **Say where it is on the screen** whenever it isn't obvious: "the switch at the top", "the row of big buttons at the
   top", "top-right corner", "scroll to the bottom", "the gray Settings button".
4. **Say the gesture** when it isn't a plain tap: "press and hold", "swipe left on the row", "drag the slider".
5. **One action per line, then what he should see.** For example: "You should see a yellow star next to it."
6. **Setup first.** If a step needs something done before (a key, a release, a setting), put that step first and say why.
7. **Outside the app** (GitHub, Shortcuts, Settings app, the PC), give the same detail: the website or app, each
   button, and where it is. Link to the exact GitHub page when there is one.
8. Plain words. No code names, file names or programmer terms unless he has to type them.

## Example
Bad: "Who to call › Edit: add your spotter call-in lines and star your power utility."

Good:
1. Tap **Feed** (tab bar, top center) › **Local** (switch at the top) › **Who to call** (green button in the row at the top).
2. Scroll to the bottom › tap **Edit numbers**.
3. Under **NWS spotter lines**, type the office (for example `FGF`) and the spotter line › tap **Add**.
4. Tap **Back** to return to Who to call. Press and hold your power company's row › tap
   **Star as my power company here**. You should see a yellow star next to it.
