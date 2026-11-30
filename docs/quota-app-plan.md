# Codex Quota

A menu-bar app for pacing Codex weekly allowance. This is the decided design for the first version. There is no follow-up question left open in this plan.

## Stack

Swift 6 and SwiftUI on macOS 14, with an AppKit status item. The package is `CodexQuotaCore` (pacing, history, app-server client) and the `CodexQuota` executable (menu-bar panel).

GPUI is not the UI. `~/testingapp` shows a GPUI 0.2.2 window and a CEF browser, and it does not create a menu-bar status item. This Mac has Swift and does not have `rustc` or `cargo`, so a GPUI app would not compile here. Login does not need that embedded browser.

The Dock icon stays hidden while the app is running. `LSUIElement` is true, and the process uses the accessory activation policy. The status item stays visible and shows the usage figure. Clicking it shows a borderless panel under that item, and clicking it again hides the panel. There is no desktop window and no title-bar traffic lights.

Build and test from `~/CodexQuota`:

```sh
swift run CodexQuotaChecks
./scripts/build-app.sh
```

`CodexQuotaChecks` talks only to the local mock in `Tests/Fixtures/mock_app_server.py` and controlled application-model dependencies backed by task-scoped temporary storage. It does not call OpenAI, open a browser, deliver system notifications, or read a Codex home that already has a login. This Mac's command-line tools do not include XCTest, so the checks are a small executable rather than an XCTest bundle.

## Account model

Any number of accounts. Personal and Work are just the first two suggested names. Every account is an id, a label, and its own `CODEX_HOME`. The app creates that home at:

```text
~/Library/Application Support/CodexQuota/homes/<account-id>
```

That is the same model as `~/codex-router`: one Codex app-server process per account, `CODEX_HOME` pointed at that account's directory, and no reading or copying of token files. Activity also lists local sessions through a separate app-server session pointed at the existing `CODEX_HOME`, or `~/.codex` by default, using `thread/list` with `useStateDbOnly: true`. This local list may span accounts; usage requests still use the selected account's home. Missing local history is reported without creating a new home. Titles, metadata and pagination are kept in memory, with independent active/archived caches per source and selected account. To reuse a home that is already signed in, change that account's `codexHome` in `store.json` to the absolute path (for example `~/.ai-router/work` expanded) and leave the directory alone. The app still will not scrape tokens out of it.

Login matches `codex-router`'s `AccountManager.login`:

1. Spawn `codex app-server --listen stdio://` with `CODEX_HOME` set. No `-c` overrides, so this app does not write feature flags into the home.
2. `initialize`, then the `initialized` notification.
3. `account/login/start` with:

```json
{
  "type": "chatgpt",
  "codexStreamlinedLogin": true,
  "useHostedLoginSuccessPage": true,
  "appBrand": "codex"
}
```

4. If the result is `type: chatgpt` and `authUrl` is `https`, open it with `NSWorkspace` (the external browser). Any other scheme is rejected.
5. Poll `account/read` with `refreshToken: false` until `account` is non-null, or until three minutes pass. A notification `account/login/completed` with `success: false` stops the wait.
6. One `account/read` with `refreshToken: true`, then the usage reads below.

Sign-out is `account/logout` for that home only. "Remove from this Mac" deletes a home only when it lives under the app's `homes` directory.

There are no credentials in the repo, the library, or the tests.

## Usage source

The read path matches `OpenDevEngine`'s `CodexProvider.inspect` and the generated app-server types in `~/codex-router`.

After `initialize`, the client sends:

```json
{
  "clientInfo": {"name": "codexquota", "title": "Codex Quota", "version": "0.1.0"},
  "capabilities": {"experimentalApi": true, "requestAttestation": false}
}
```

`requestAttestation` stays false. This app never calls `attestation/generate` and it declines every server request (approvals, tool calls) with JSON-RPC `-32601`. It does not start threads or turns.

Then, for a signed-in account:

| Method | Params | Fields that are used |
| --- | --- | --- |
| `account/read` | `{"refreshToken": false}` on a poll. `true` only once after a new sign-in. | `account.type`, `account.email`, `account.planType`. `account: null` means signed out. |
| `account/rateLimits/read` | `{}` | See the window rules below. |
| `account/usage/read` | `{}` (no `threadId`, so this is the account-wide read) | `summary.lifetimeTokens`, `summary.peakDailyTokens`, `dailyUsageBuckets[].startDate`, `dailyUsageBuckets[].tokens`. |

`GetAccountRateLimitsResponse` has `rateLimits` (the legacy single snapshot) and `rateLimitsByLimitId`. When the map is non-empty, its snapshots are searched first. The legacy snapshot is used only if that search has no weekly window.

Each snapshot has `primary` and `secondary` windows. A window is `usedPercent`, `windowDurationMins`, and `resetsAt`. Also read from the snapshot: `limitId`, `limitName`, `planType`, `rateLimitReachedType`.

The weekly allowance is the window whose `windowDurationMins` is closest to 10080 and lies in 8640...11520 (six to eight days). A snapshot whose id or name is Codex wins over any other weekly window. `usedPercent` is clamped to 0...100, the same ceiling OpenDevEngine applies. The five-hour window (usually `primary` at 300 minutes) is not the pace. If a window of 60...720 minutes exists, the closest one to 300 minutes is shown as a single extra line and is not part of the math.

`resetsAt` below `1e11` is Unix seconds. `resetsAt` at or above `1e11` is Unix milliseconds. The OpenDevEngine fixture uses `1800000000`, which is seconds. Token counts are JSON numbers or integer strings. They are totals, never a remaining-token balance. OpenDevEngine is explicit that quota windows are not an invented token remainder, and this app keeps that split: percents pace the week, tokens are history.

The Codex binary is `CODEX_BIN`, then `~/.local/bin/codex`, `/opt/homebrew/bin/codex`, `/usr/local/bin/codex`, `/usr/bin/codex`, then `which codex`. A set but unusable `CODEX_BIN` is an error, not a silent fallback.

RPC timeout is 30 seconds. The menu refreshes every 5 minutes. Each automatic cycle snapshots the current library and selection, refreshes the selected account to a result first, then refreshes the remaining distinct accounts with at most two active at once. Per-account phase guards prevent automatic refresh from overlapping a manual refresh or sign-in for that account. Automatic requests received while a cycle is active coalesce into at most one follow-up cycle, which takes a fresh snapshot. A reading older than 15 minutes is stale. Server error text is dropped; the window says which method was refused.

## Pacing

Timezone: `Europe/London`, including the reset label and the clock, whatever the Mac's zone is.

The weekly window is the half-open interval `[resetsAt - duration, resetsAt)`. `duration` is `windowDurationMins * 60` seconds. Split that interval at every Europe/London midnight. Each slice is a calendar day clipped to the weekly window, labelled with its actual London date. A seven-day window with an afternoon reset spans eight calendar dates. The first and last dates have shorter budgets. Calendar arithmetic preserves midnight boundaries over the spring and autumn clock changes.

`now == resetsAt` is outside the window. The app asks for a refresh instead of inventing the next week.

A day's budget in weekly percentage points is `day seconds inside this window / window seconds * 100`. For a 168-hour window, a full 24-hour day gets `100 / 7` points; a final day ending at 17:00 gets `17 / 168 * 100` points. Daylight-saving days use their actual 23 or 25 hours. The budgets over the complete window total 100 points. “Today” is the London calendar day containing `now`, within the current weekly window.

Today's weekly points, in order:

1. **Measured.** Last sample at or before midnight, subtracted from the last sample inside the day, for the same `resetsAt`. For the first partial day, the weekly reset is a known zero baseline.
2. **Partial.** No sample at or before the start, but two samples inside the day. The difference is a minimum. It counts as ahead only when that minimum is already over the expected pace. Otherwise today stays unknown.
3. **Estimated.** No samples for that day. If `dailyUsageBuckets` has this day's London date, today's points are `usedPercent * todayTokens / sum(tokens for bucket dates that match a day in this window)`. A missing bucket is not zero. Measured data wins when both exist. Token estimates cannot distinguish the two portions of a reset date.
4. **Unknown.** The daily figure stays unavailable; the menu falls back to the weekly percent until another check lands in the window.

Expected points so far today are `elapsed seconds in today's part of the window / window seconds * 100`. Tolerance is 0.5 weekly points. Above that, today is ahead. Below `expected - 0.5`, today is inside the daily budget. Between them, today is on pace.

The week is on an even split by the same tolerance against `elapsed fraction of the whole window * 100`.

The rest of the week has room when `100 - usedPercent` covers the budgets of all future calendar days. The final day is prorated to its reset time, rather than charged as a full day.

The Overview chart uses `DailyBudgetGuide` to divide that remaining allowance across future calendar days in proportion to their actual hours. This includes today's unspent share and the net surplus or overspend from earlier days, using the authoritative weekly percentage even when individual daily readings are missing. Each future day's guide is `remainingPercent * daySeconds / futureSeconds`. All future guides together equal the remaining weekly allowance; none is generated after the reset. A base day is `86400 / windowSeconds * 100` weekly points. Chart values are normalized to this full-day budget, so partial reset days and clock-change days keep their different lengths. Solid bars show recorded use; dashed future bars show the guide, with grey up to the base budget and green for any extra buffer. A deficit reduces the guide below the base rather than creating extra allowance. The visible chart includes every calendar day in the current weekly window, with past use, today, and future guides shown together. No guide headline or conditional-finish copy is displayed; the chart has a compact legend and reset/units caption.

Samples for a different `resetsAt` belong to another week.

### Example

Reset Wednesday 25 November 2026, 17:00 Europe/London. In November that zone is GMT, so the instant is `2026-11-25T17:00:00Z`. Duration 10080 minutes. The window starts 18 November 2026, 17:00.

| Dates | Interval (London) | Budget in weekly points |
| --- | --- | --- |
| 18 Nov | 17:00 → midnight | 7 / 168 × 100 = 4.1667 |
| 19–24 Nov | Each midnight → next midnight | 24 / 168 × 100 = 14.2857 each |
| 25 Nov | Midnight → 17:00 reset | 17 / 168 × 100 = 10.1190 |

Now is Tuesday 24 November 2026, 12:00 London. A sample at midnight says 55% used. The reading now says 62% used.

- Today's weekly points = 62 − 55 = 7.
- Today's share of the daily budget = 7 / (100/7) × 100 = 49%.
- Expected by 12:00 = 12 / 168 × 100 = 7.1429 points.
- 7 is within 0.5 points of 7.1429, so today is on pace.
- Remaining = 38. Tomorrow has 17 hours before the reset and costs 10.1190 points. 38 covers that budget, so the rest of the week has room.

The menu shows `49%`. If those 7 points were 22 instead (40% at midnight, 62% now), today would be 154% of its budget and the menu would show `154% over`, while 38 points would still cover the final day's budget. At midnight the next day, a new daily calculation begins. At the weekly reset, the new window's first day gets only the hours from reset until midnight.

## Local storage

`~/Library/Application Support/CodexQuota/store.json`, mode `0600`. The directory is mode `0700`. Writes are atomic. `CODEX_QUOTA_DIR` overrides the directory for a local smoke launch. The override is how the build check avoids touching a real library.

Version is `1`. A newer or older version is left byte-for-byte unchanged and blocks all library-backed actions. The panel shows the library location and asks the user to move it or install a compatible app version, then relaunch.

A file that is not JSON is moved to `store.json.unreadable-<time>` before the app starts with a writable empty library. The panel reports where the original was kept. If that move fails, the source stays byte-for-byte unchanged, all library-backed actions remain unavailable, and the panel explains that Codex Quota could not safely preserve and replace the library. Recovery is to resolve or move the file at the displayed location and relaunch. Launch-at-login settings and Quit remain available because they do not write the library.

```json
{
  "version": 1,
  "selectedAccountId": "uuid",
  "accounts": [
    {
      "id": "uuid",
      "label": "Personal",
      "codexHome": "/Users/dev/Library/Application Support/CodexQuota/homes/uuid",
      "createdAt": "2026-11-24T23:00:00Z"
    }
  ],
  "samples": [
    {
      "accountId": "uuid",
      "sampledAt": "2026-11-24T12:00:00Z",
      "email": "person@example.com",
      "planType": "plus",
      "limitId": "codex",
      "limitName": "Codex",
      "usedPercent": 62,
      "windowDurationMins": 10080,
      "resetsAt": "2026-11-25T17:00:00Z",
      "reached": null,
      "lifetimeTokens": 1200,
      "peakDailyTokens": 300,
      "shortUsedPercent": 25,
      "shortDurationMins": 300,
      "dailyBuckets": [{ "startDate": "2026-11-24", "tokens": 700 }]
    }
  ]
}
```

Dates in the file are ISO-8601. `resetsAt` on the wire is the Unix number described above.

History is kept for 26 weeks, capped at 4000 samples. A new sample replaces the previous one for that account when it arrives within 2 minutes and the used percent, reset, and lifetime token count are unchanged, so the checked time moves without a duplicate row.

Week stats group samples by `resetsAt`. Reset times within half an hour count as the same week. A finished week uses its highest `usedPercent`. The open week uses the latest sample. Recorded tokens keep, for each `startDate`, the count from the latest sample that mentioned it. Lifetime and peak day come from the latest sample that had them. The completed-week average is the mean of finished-week percents only, and the current open-week percent is shown separately. If there is no finished week, the current partial week is explicitly labelled as the fallback; if neither value exists, the stat stays unavailable.

## UI states

The panel footer offers System, Light, and Dark. System follows the Mac appearance. Light is a white panel with black text. Dark is a black panel with white text. Both have hairline rules and no coloured cards. The choice is `appearance` in `store.json` (`system`, `light`, or `dark`). A library written before that field existed stays on System. The status item is the glance: `49%`, `154% over`, `62% wk` when today is still unknown, `Sign in` when the selected account needs ChatGPT, and `Quota` when there is nothing to show. With exactly one account this wording stays compact. With multiple accounts it is prefixed by a selected-account identifier of at most 12 composed characters, for example `Work · 49%`; longer identifiers end in an ellipsis. A current reading keeps this title, tooltip, and accessibility wording unchanged. A reading older than 15 minutes adds `⚠︎` to the existing title and describes the reading as older than 15 minutes in the tooltip and accessibility label. If the selected account's latest refresh failed, the same marker is shown and those descriptions instead say that refresh failed and the retained reading is being shown; refresh failure takes precedence over age until that account refreshes successfully. Clicking the status item shows or hides the panel.

| State | What you see |
| --- | --- |
| No accounts | Empty panel. Add Personal, then Work, or any other name. |
| Added, never read | "No reading yet." Refresh reads the allowance. Sign in is there if Codex asks. |
| Signing in | The browser is open. The panel waits up to three minutes. |
| Signed out | The last reading stays, with its reset time. An open window is not called last week. |
| Ready | Today and the week sit side by side. Copy says whether today is ahead, on, or inside the slice, and whether the week is ahead of or behind an even split. Calendar-day figures are percent of the week, and the slice in progress is outlined and announced as current. The selected account is exposed to assistive technology as selected. |
| Estimated | Same layout, with "estimated from daily tokens". |
| Partial | Hero shows a minimum (`≥14%`) and does not call the day ahead unless that minimum already is. |
| No 7-day window | The account is signed in. The banner says the 7-day allowance was not included. Token stats can still update. |
| No reset time | Weekly percent shows. Today's slice stays hidden. |
| Limit reached | One sentence for the known `rateLimitReachedType` values (rate limit, workspace credits, workspace usage). Anything else is "The provider marked this allowance as reached." |
| Short window | One line, such as "Five-hour window 25% used." |
| Refreshing | The toolbar shows progress. Buttons wait. |
| Error | One calm sentence: missing CLI, timeout, app server stopped, unreadable response, or a refused method. The last good reading stays. |
| Library problem | An unsupported library or unreadable library that could not be moved stays unchanged. Account, authentication, refresh, removal, and appearance controls are unavailable until the file at the displayed location is resolved or moved and Codex Quota is relaunched. A successfully quarantined unreadable library instead starts writable and reports the preserved filename. |
| Stale | After 15 minutes: "This reading is getting old." |

Selecting a different idle account refreshes it immediately when it has no reading or its reading is more than 15 minutes old. The retained reading stays visible while that guarded refresh runs. Fresh accounts, the already-selected account, and accounts already refreshing or signing in do not start another refresh. This complements the existing startup and five-minute refresh cadence.

The weeks section is lifetime tokens, peak day, recorded tokens, completed-week average, current open-week usage, and retained week rows in newest-first order. It initially shows the six newest weeks; when more are retained, a disclosure reveals every retained week and can collapse the list to six again. Selecting another account restores the compact state. Removing an account confirms first, and only deletes a home the app created.

## Build sequence

1. Core types for the app-server JSON, the weekly-window parser, and London pacing. Locked with the numeric example above.
2. `store.json` history, 26-week retention, and `0600` writes.
3. Stdio session: `initialize`, `initialized`, the three reads, login, logout. `swift run CodexQuotaChecks` runs that against the mock, including the exact login and initialize fields.
4. Menu-bar panel and AppKit status item, including empty, signed-out, stale, and error presentation.
5. `./scripts/build-app.sh` produces `build/CodexQuota.app`, signed ad hoc, with no Dock icon.
6. On this Mac, add an account and choose Sign in. The browser completes ChatGPT login into that account's home. Refresh reads the live allowance through the user's own Codex CLI. This repo does not do that step.
