# Haptic feedback

Haptics mark a few key moments and nothing else. The app talks to one `HapticsGateway`; the
composition root plays feedback for data results, views play it for taps on their own controls.
`UIKitHapticsGateway` uses UIKit feedback generators so feedback survives a sheet that dismisses
on save, and drops light ticks that follow another haptic within 0.12 s (`HapticThrottle`).

## Where it plays

| Moment | Feedback | Played in |
|--------|----------|-----------|
| Tap Add a gift or Add person (floating button, or the iPad toolbar button), a button of the welcome card on Home, People or Insights, Try again after a failed load, Not now on the iCloud restore offer, the address for agents (which copies it), or the year review's gift button on Home | soft impact (0.5) | `FloatingActionButton`, `ToolbarAddButton`, `WelcomeCard`, `RetryButton`, `RestoreOfferCard`, `AgentAddressRow`, `YearReviewButton` |
| A gift is saved, create or edit | success | `AppComposition.saveGift` |
| A new person is created (an existing name returns that person and plays nothing) | success | `AppComposition.createPerson` |
| A person is edited and saved | success | `AppComposition.updatePerson` |
| The person editor alert for a duplicate name | warning | `PersonEditorSheet.save()` |
| The person editor alert for any other failure | error | `PersonEditorSheet.save()` |
| Saving a gift, deleting a gift or person, or turning on This is me fails | error | `AppComposition` |
| Restoring a backup ends | success; soft impact when it added nothing; error when it fails | `AppComposition.restore` |
| `Segmented` changes to a different segment | selection | `Segmented` |
| Insights: a different person picked for Balances for, Person A or Person B | selection | `InsightsView` |
| Insights: swap button | selection | `InsightsView` |
| Year review: the gift box shakes before it opens | selection, one per shake | `YearReviewGiftBox` |
| Year review: a firework or a confetti burst goes off | heavy impact | `YearReviewCelebrationView` |
| Year review: a page without fireworks or confetti comes forward, or any page with Reduce Motion | soft impact (0.5) | `YearReviewStory` |
| Gift form: the button that swaps From and To | selection | `GiftSwapButton` |

## Silent by design

System toggles (iOS plays its own switch haptic), swipe actions, successful deletes and
confirmation dialogs, the Add Gift From, To, occasion, icon and date picks and quick-date pills, typing, AI icon
and price suggestions arriving, the Details disclosure, the Settings
currency list, the Insights year menu, the photo picker, crop and Use photo, tab switches,
navigation, sheet present and dismiss, `onAppear`, `onChange` and reloads.

## Rules

- One haptic per deliberate action. The year review is the one exception: it is a show, and its haptics follow what is on screen. Reduce Motion replaces the shaking, the fireworks and the confetti with one soft tap per page.
- Never on programmatic changes, initial values or keystrokes.
- Never stack on a haptic iOS already plays.
- Warning and error only alongside a visible message.
- Light ticks are throttled; a dropped request is not queued.
