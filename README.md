<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/branding/hero-dark.png">
    <img src="docs/assets/branding/hero-light.png" alt="Codex Quota. Pace the week, one slice a day. A real Mac menu-bar panel shows a daily budget beside a weekly allowance, using offline sample data." width="960">
  </picture>
</p>

<h1 align="center">A little perspective on your Codex allowance.</h1>

<p align="center">
  A native Mac menu-bar app that puts today’s usage in the context of your week.<br>
  Keep personal and work accounts together, follow the history, and leave room for the next idea.
</p>

<p align="center">
  <a href="docs/GETTING-STARTED.md"><img src="docs/assets/branding/badge-platform.svg" alt="Requires macOS 14 or later" height="28"></a>
  <a href="Package.swift"><img src="docs/assets/branding/badge-swift.svg" alt="Built with Swift 6" height="28"></a>
  <a href="#get-started"><img src="docs/assets/branding/badge-source.svg" alt="Install by building from source" height="28"></a>
</p>

<p align="center">
  <a href="#get-started"><strong>Get started</strong></a> &nbsp;·&nbsp;
  <a href="#see-it-in-action">Take the tour</a> &nbsp;·&nbsp;
  <a href="#read-the-daily-usage-chart">Read the chart</a> &nbsp;·&nbsp;
  <a href="docs/FEATURES.md">Explore the features</a> &nbsp;·&nbsp;
  <a href="docs/GETTING-STARTED.md">Build and run</a>
</p>

## A weekly percentage only tells half the story

You can be comfortable for the week and already past today’s share. Codex Quota measures each day from midnight UK and puts today’s budget usage in your menu bar. The first and last days of a weekly window receive budgets proportional to their hours. Open the panel when you want the rest of the picture.

**A pacing guide, not another limit.** The daily budget comes from your weekly allowance. It does not create an extra provider-imposed cap or predict what you will use next.

## Today, the week, and everything in between

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/screenshots/overview-dark.png">
    <img src="docs/assets/screenshots/overview-light.png" alt="Sample Overview: Personal has used 35% of today’s daily budget and 24% of its weekly allowance. Work is separately at 34%." width="380">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/screenshots/usage-dark.png">
    <img src="docs/assets/screenshots/usage-light.png" alt="Sample Usage: dated daily-token bars, an open quota window at 24%, and completed windows at 81% and 48%." width="380">
  </picture>
</p>

**See how the day is going.** Daily and weekly budget bars stay separate. The daily figure turns amber above 100%; **≥** marks a partial reading. The daily chart separates recorded use from future guides, including any buffer available before the weekly reset.

**Keep your accounts in view.** Personal and work each get their own Codex home. The account rows show weekly usage, with refresh, sign-in and account management close by. No Dock icon. No desktop window to keep open.

**Look back without a spreadsheet.** A real-date token chart, weekly history and eight statistics make the library worth revisiting. Choose the latest 14 records or all available daily history; expand exact values when you need them. Missing readings stay missing.

<details>
<summary><strong>What lives in the four tabs?</strong></summary>

| Tab | What you can explore |
| --- | --- |
| **Overview** | Daily and weekly budgets, calendar-day usage, pacing guidance and reset time. |
| **Limits** | Quota windows, credits, monthly limits, spending-control status and earned resets, when supplied. |
| **Usage** | Daily-token chart, weekly history, token totals, streaks, longest turn and exact daily records. |
| **Activity** | Active or archived conversations, estimated conversation usage and Workspace messages. |

Optional account details are shown only when available. Earned resets are displayed for reference; the app does not redeem them. [See the full feature guide →](docs/FEATURES.md)

</details>

## Read the daily usage chart

The **Overview** chart shows every calendar day in the current weekly window: previous usage, today, and a guide for the days ahead. Scroll below the budget meters to see the whole chart.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/screenshots/budget-chart-detail-dark.png">
    <img src="docs/assets/screenshots/budget-chart-detail-light.png" alt="Sample full-week chart: solid recorded-use bars, Today marked on Monday, dashed future guides with grey base budgets and green Unused Buffer, and a shorter Friday ending at 17:24." width="768">
  </picture>
</p>

*A detail cropped from the real app’s offline demo. These are sample readings, not a forecast of your usage.*

| What you see | What it means |
| --- | --- |
| **Used** | Solid bars show the recorded allowance used on previous days and so far today. Today is labelled beneath its date. |
| **Base** | Grey shows the normal budget available for a future day, limited to the current remaining allowance when it is running low. |
| **Unused Buffer** | Green shows the extra room above that base, shared across the remaining hours before the weekly reset. |
| **Dashed outline** | A future pacing guide. It is not usage that has already happened or another provider-imposed limit. |
| **100% line** | One full 24-hour day’s base budget. All chart bars use this same scale. |

**Days start at midnight UK.** The first and last days are clipped to the weekly reset times, and their budgets reflect the hours available. Clock-change days use their actual 23 or 25 hours. A shorter reset-day bar can still exceed the 100% line when the accumulated buffer is large enough.

The large **Daily budget used** figure measures today against today’s own budget. The chart measures every day against a full 24-hour budget, so its percentage can differ from that large figure on a partial reset day or clock-change day. A normal day in a seven-day window gets one seventh of the weekly allowance.

### How unused budget carries forward

The guide uses **all remaining weekly allowance**, including the net unused budget from earlier days and the unspent share of today. It spreads that allowance over future days in proportion to their hours. More usage today reduces those guides; quieter days leave more room. Spending 115% of a full day’s base budget uses 15% of a day’s equivalent buffer. The buffer belongs to the current weekly window and does not roll past its reset.

In the sample above, **24% of the week is used**, leaving **76%**:

- Earlier days leave the equivalent of **94.5% of a full day** unused.
- Today is **35% used**, leaving another **65% of a full day**.
- The combined buffer is **159.5% of a day**, shared across **3.725 days’ worth of hours** before Friday’s 17:24 reset.
- **159.5 ÷ 3.725 ≈ 42.8% extra** per full day. That produces the rounded **143%** guides and **103.6%** for the shorter Friday.

The 65% left today is therefore only part of the green buffer. Future guides together stay within the remaining 76% of the weekly allowance; the same spare budget is not added in full to every day. The guide already includes today’s unused share, so it changes if you continue working today.

**Missing is not zero.** A dash means no daily reading is available. **0%** means a supplied reading recorded no increase. **≥** marks a lower bound from partial history; **~** marks an estimate based on daily token totals. The weekly reading still determines the remaining allowance when individual daily readings are missing. [Calculation rules and examples →](docs/quota-app-plan.md#pacing)

### Token history is a separate chart

The **Usage** tab shows supplied daily **token counts**, rather than percentages of the allowance. Choose **Latest 14** or **All history**, hover for exact values, and expand **Exact daily values** for the underlying records. Dates without readings remain gaps. Below it, weekly history and statistics keep open and completed windows separate. [Token history and statistics →](docs/FEATURES.md#usage-history-without-the-spreadsheet)

## See it in action

Open the panel, check today, look back at your history, then explore an account’s limits and conversations. Settings is one click away; Back takes you to the view you left.

<details>
<summary><strong>Play the 18-second product tour</strong> · animation inside</summary>

<p align="center">
  <img src="docs/assets/demos/product-tour.gif" alt="Tour of the real sample-data app: daily budgets, full-week unused-buffer chart, token history, statistics, Limits, conversation titles, Settings, then back to Overview." width="400">
</p>

This short, looping tour is assembled from genuine app captures. The static screenshots above and the [feature gallery](docs/FEATURES.md) cover the same experience without animation.

</details>

All product screenshots use an isolated offline demo with reserved example addresses and sample readings. They show the implemented app, not generated mockups. Optional provider data shown in the demo is not guaranteed for every account.

## Make it feel at home

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/screenshots/settings-dark.png">
    <img src="docs/assets/screenshots/settings-light.png" alt="Settings with styled checkboxes for Launch at login and Quota alerts, plus labelled System, Light and Dark appearance choices." width="400">
  </picture>
</p>

**Your Mac, your appearance.** System follows macOS; Light uses a warm white surface; Dark uses charcoal. The saved choice is also available in the main footer.

**Quiet until you need it.** Enable Launch at login after installing in Applications. Turn on Quota alerts to hear when an account crosses your weekly threshold, goes ahead of its daily slice or reaches an allowance. Alerts apply to all accounts and require macOS notification permission.

Settings saves automatically. **Back** or **Escape** returns to the previous account, tab and scroll position. The uninstalled demo pictured above correctly keeps startup registration disabled. [Settings and account details →](docs/FEATURES.md#settings)

## Get started

You need **macOS 14+**, **Swift 6** from Xcode or Command Line Tools, and **Codex CLI**, either standalone or bundled with the Visual Studio Code Codex extension. No API key is required by this utility.

```sh
git clone https://github.com/lcherone/CodexQuota.git
cd CodexQuota
./scripts/install-app.sh
open "$HOME/Applications/CodexQuota.app"
```

The installer builds and verifies the app, then places it in `~/Applications` without administrator access. Add an account, sign in with ChatGPT, and check the menu bar. For automatic startup, open **Settings → Launch at login**.

**Current availability:** this is an early app, version **0.1.0**, built from source. There is no published binary download. Local bundles are signed ad hoc, not Developer ID signed or notarized. [Installation, updates and troubleshooting →](docs/GETTING-STARTED.md)

<details>
<summary><strong>Build a bundle, or run from the checkout</strong></summary>

```sh
# Build the app bundle and ZIP for this Mac’s architecture.
./scripts/build-app.sh
open build/CodexQuota.app

# Run an unbundled development build.
swift run CodexQuota

# Run isolated, mock-backed checks.
swift run CodexQuotaChecks
```

The checks do not contact OpenAI, open a sign-in browser, deliver notifications or use your signed-in Codex homes. Quit the app before updating it. [Development and checks →](CONTRIBUTING.md)

</details>

## A small panel. A local library.

Readings stay on this Mac, along with account names and appearance preferences. Sign-in tokens stay in each account’s app-created Codex home, outside the usage-history library. Quota requests go through your installed Codex app server.

Signing out keeps the last reading. Removing an account is a separate, confirmed action that deletes its app-created home and recorded history. A stale reading is labelled; a failed refresh keeps the previous good result.

[How daily budgets work](docs/quota-app-plan.md) &nbsp;·&nbsp; [What stays on your Mac](docs/GETTING-STARTED.md#what-stays-on-this-mac)

## Explore further

- [Feature guide and screenshot gallery](docs/FEATURES.md)
- [Install, update, configure and troubleshoot](docs/GETTING-STARTED.md)
- [Pacing rules and worked examples](docs/quota-app-plan.md)
- [Contributing and reporting a bug](CONTRIBUTING.md)
- [Brand assets, capture workflow and social preview](docs/SHOWCASE.md)
- [Report a problem or suggest an improvement](https://github.com/lcherone/CodexQuota/issues)

No license file has been added yet; reuse and redistribution terms are not specified.

<p align="center">
  <img src="docs/assets/branding/mark.svg" alt="" width="48">
</p>
