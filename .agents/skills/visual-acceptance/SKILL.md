---
name: visual-acceptance
description: Capture, inspect and attach WhoGaveWhat Simulator screenshots (and a requested clip) to pull requests. Use for user-visible features and UI fixes before merge or TestFlight deployment.
---

# Visual acceptance

- **Capture** and inspect screenshots that show the requested UI change, then attach them to the PR. For non-UI changes, report functional checks instead. CI runs no UI tests, so every PR capture is manual.
- **App:** wait for the PR head's `Tests` run to pass, then `scripts/simulator-app.sh PR_NUMBER` prints the Debug `WhoGaveWhat.app` that run built and tested; don't build your own copy. Being a Debug build it honours `KS_SAMPLE_DATA=1` and the other `KS_` launch variables (pass them at launch); like any simulator build it never reports analytics or crashes. Its bundle ID is `pro.ziganshin.WhoGaveWhat`. While waiting for CI, draft the scenario; for a PR opened early with `[skip ci]`, the app exists only after the final push.
- **Device:** everything about the simulator (which pool device, the queue, reaching MacPro from Linux, installing, data left by other threads, the keyboard, errors, the cloud fallback and cleanup) is in the Fleet `simulator-queue` skill (`~/workspace/home/fleet/skills/simulator-queue/SKILL.md`); follow it. Show a layout change on the default iPhone and, when the layout adapts, on the compact-height and regular-width pool devices too.
- **Show:** walk the changed scenario by hand and screenshot each state that proves it.
- **Limit:** use 2–6 screenshots. Skip duplicates and unrelated screens.
- **Clip:** record a short clip only when Danis asks to review the flow manually or motion can't be shown in stills.
- **Check:** confirm that the media shows the requested behavior, then attach it with `gh pr comment PR_NUMBER --attach 'PATH#alt text' --body "..."` naming the reviewed commit, and check that it displays clearly.
- **HTML page:** when Danis asks for the screenshots as a page (to open in T3 on iPhone), write one self-contained file in `~/.t3/userdata/attachments/` with the images embedded, and give him its absolute path. Reuse `PAGE_STYLE` and the `ZOOM` viewer from `scripts/store-screenshots.py`, or build it with that script's `render_review`. Tapping a screenshot must open it full screen inside the page, the arrow keys and a swipe must step through every shot, and a tap or Escape must close it; a plain link to an embedded `data:` image does nothing in T3. Before handing the page over, run `scripts/check-review-page.py PAGE`, which checks those interactions in headless Chrome.
- **Clean up:** release the simulator as the `simulator-queue` skill says, and remove the downloaded app and media after publishing.
