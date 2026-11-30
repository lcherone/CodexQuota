# Brand and showcase assets

[← Back to the project](../README.md)

## Direction

**Pace the week, one slice a day.** Codex Quota is a quiet native utility for people working with a weekly Codex allowance. Its presentation should feel useful and calm: readable numbers, a clear daily share, and enough context to decide when to keep going or ease off.

The existing incomplete-ring mark is retained. Seven equal blocks extend that idea into the hero and social preview, echoing the quota-day slices without pretending to be another application control. There are no invented testimonials, usage claims or popularity metrics.

| Role | Colour |
| --- | --- |
| Brand emerald | `#145245` |
| Cream | `#F5F0E3` |
| Deep background | `#10221D` |
| Mint highlight | `#64CE9A` |

The app keeps its own adaptive surface, ink, emerald meter and amber warning colours. Artwork uses system sans-serif typography with explicit SVG fallback fonts. Native icons remain SF Symbols. Do not embed a font file or replace the app icon merely to change a README graphic.

## Asset map

| Asset | Purpose |
| --- | --- |
| `assets/branding/mark.svg`, `mark.png` | Existing icon-only identity; PNG is 512 × 512. |
| `assets/branding/wordmark-light.svg`, `wordmark-dark.svg` | Scalable wordmarks with explicit foreground colours. |
| `assets/branding/wordmark-light.png`, `wordmark-dark.png` | Raster wordmark exports, 960 × 160. |
| `assets/branding/hero-light.png`, `hero-dark.png` | README artwork with a genuine app capture, 1600 × 900. |
| `assets/branding/hero-light.svg`, `hero-dark.svg` | Editable hero sources, with the same screenshot embedded. |
| `assets/branding/hero.png` | Light hero alias for existing links. |
| `assets/branding/badge-*.svg` | Local, factual platform/build badges; no hosted badge service. |
| `assets/branding/social-preview.png`, `social-preview.svg` | Social artwork, 1280 × 640; PNG is well below 1 MB. |
| `assets/screenshots/overview-*.png`, `usage-*.png`, `statistics-*.png` | Real app captures for pacing, token history and statistics. |
| `assets/screenshots/budget-chart-*.png`, `budget-chart-detail-*.png` | Full-panel buffer-chart captures and unaltered chart-region crops for the README explanation. |
| `assets/screenshots/limits-*.png`, `credits-*.png` | Quota windows and optional credit/monthly-limit details. |
| `assets/screenshots/activity-*.png`, `conversation-*.png`, `workspace-*.png` | Real conversation, estimate and Workspace views. |
| `assets/screenshots/settings-*.png` | Actual styled checkboxes and appearance choices. |
| `assets/demos/product-tour.gif` | A 400 × 640, eight-frame, approximately 18-second tour assembled from real captures. |

Screenshot variants use `light` and `dark` suffixes. All captures were refreshed on 30 November 2026. The `panel-*` and `stats-*` files are compatibility aliases of the current Overview and statistics captures. Empty and signed-out states use their own isolated demo scenarios. Earlier design boards are design references, not product screenshots.

## Capture safe demo material

Requirements for this documentation workflow: macOS, Swift, Python 3, and the built app bundle. These are authoring tools, not new application dependencies.

```sh
./scripts/build-app.sh
python3 scripts/readme-demo.py
# Optional extra states, each with its own temporary library and bundle identity:
python3 scripts/readme-demo.py --scenario empty
python3 scripts/readme-demo.py --scenario signed-out
```

The second command prints the paths to a temporary **Codex Quota Demo.app**, its library and its response data. Open that exact demo bundle in Finder or through computer use. It has a separate bundle identifier from the regular app and does not replace the installed app.

The helper:

1. Creates a fresh temporary directory and account homes.
2. Seeds reserved `example.com` identities, daily token records and midnight-aligned quota history. The normal fixture shows 35% daily use, 24% weekly use, and the accumulated unused buffer; the reset is four calendar days ahead at 17:24 UK.
3. Copies the built app without changing its production executable.
4. Wraps that copy with `CODEX_QUOTA_DIR` pointing to the temporary library, `CODEX_BIN` pointing to the offline responder, and `CODEX_HOME` pointing to a fresh local-history directory. The title-based This Mac list therefore also stays isolated.
5. Supplies sample conversations, estimates, credits and Workspace messages through the same protocol the real app consumes.

The responder contains no network client and does not launch the real Codex CLI. It never opens a login browser. Demo alerts start disabled; do not request OS notification permission or register the demo as a login item just to make a screenshot look populated. The startup checkbox is correctly disabled while this temporary app is outside Applications.

Capture the actual window at the consistent 400 × 640-point viewport. The saved captures are 800 × 1280 pixels at 2× density. Wait for refresh or details loading to finish; inspect every frame before accepting it. Show the main task rather than recording every route. Capture matching themes, and label optional backend data as examples.

Recommended tour: Overview → scroll to the budget chart → Usage → scroll to statistics → Limits → Conversations → Settings → Overview. The GIF is a compact sequence of genuine states, not a fabricated or interpolated UI recording. The README keeps it inside a closed `<details>` section so motion is opt-in; the static gallery covers the same features.

When finished, quit the temporary demo. Its generated library and app remain in the printed temporary directory for inspection and normal temporary-file cleanup. Never copy a signed-in home or the regular library into a public asset folder.

## Regenerate the artwork

After updating the named screenshots:

```sh
swift -framework AppKit -framework ImageIO scripts/render-brand.swift "$PWD"
```

Run that command from the repository root. It generates the PNG/SVG hero and wordmarks, icon export, factual badges, social preview and GIF. The raw screenshot files remain unchanged; the hero fits the full window at its original aspect ratio and clips only the outer rounded presentation edge.

The PNGs are used in the README for predictable rendering. SVG sources use explicit colours and embedded screenshot data; they do not depend on remotely hosted images, scripts or fonts. Individual screenshot PNGs are below 200 KB. The chart detail crops preserve the original pixels within `(16, 736, 784, 1182)` of the matching 800 × 1280 full-panel captures; no UI is redrawn or painted over.

## Set the GitHub social preview

Use [social-preview.png](assets/branding/social-preview.png). In the repository’s **Settings → General → Social preview**, choose **Edit → Upload an image**. Saving this file in the repository does not configure that setting.

No GitHub settings were changed by this documentation work. See [GitHub’s social preview instructions](https://docs.github.com/en/repositories/managing-your-repositorys-settings-and-features/customizing-your-repository/customizing-your-repositorys-social-media-preview).

## Research and editorial choices

The following references informed the presentation strategy, not the brand artwork or product claims:

- [PostHog](https://github.com/PostHog/posthog): organise capabilities around outcomes and keep project resources accessible.
- [Astro](https://github.com/withastro/astro): clear product positioning and a direct installation path.
- [zoxide](https://github.com/ajeetdsouza/zoxide): explain the everyday benefit quickly and use concrete examples.
- [Appwrite](https://github.com/Appwrite/appwrite): group related capabilities and provide deeper documentation separately.
- [Awesome README](https://github.com/matiassingers/awesome-readme): purposeful screenshots, demonstrations and clear project entry points.
- [GitHub README guidance](https://docs.github.com/en/repositories/managing-your-repositorys-settings-and-features/customizing-your-repository/about-readmes): relative links, useful project context and section navigation.
- [GitHub advanced formatting](https://docs.github.com/en/get-started/writing-on-github/working-with-advanced-formatting): supported tables and collapsed sections.

The main README intentionally keeps the complete provider-field inventory in [FEATURES.md](FEATURES.md), installation mechanics in [GETTING-STARTED.md](GETTING-STARTED.md), and the mathematics in [quota-app-plan.md](quota-app-plan.md). Contribution guidance lives in [CONTRIBUTING.md](../CONTRIBUTING.md). No new license, download service, community destination or release was invented.

## Verification record

The screenshots and chart explanation were refreshed on 30 November 2026 against the current source and native demo. All 22 existing screenshot files were refreshed, with six additional chart/theme files. The public repository’s release list was last read on 28 November 2026 and returned no published releases; it was not rechecked during this screenshot refresh. The bundle metadata reports version 0.1.0 and macOS 14 minimum.

| Check | Result |
| --- | --- |
| Genuine, meaningful app captures | Passed: sample accounts, both themes, budgets, token chart, statistics, quota windows, credits, conversations, estimates, Workspace and Settings. |
| Isolation | Passed: separate temporary library, bundle identity and offline backend. Regular account data and OS settings were not changed. |
| Artwork | Passed: inspected light/dark heroes and social image; corrected the dark hero’s outer corner masking. No screenshot UI was invented or painted over. |
| Animation | Passed: eight genuine frames, 400 × 640, roughly 18 seconds, small file size; collapsed by default with static alternatives. |
| Markdown | Local Markdown rendering, relative file links, anchors and image references checked. The updated text was not submitted to GitHub’s Markdown API. |
| Browser layout | Blocked for this refresh: the in-app browser was unavailable, and Chrome attachment reported a missing network policy. No new browser layout or responsive-rendering pass is claimed. |
| Local files and anchors | Checked with the final documentation validation. |
| Publication | Not performed: no commit, push, release or social-preview upload. |

The local preview uses a Markdown renderer with HTML and tables enabled, heading IDs and GitHub-style article spacing. Local rendering checks and native screenshot review verify the files and assets, not their unpublished appearance on the live repository page. Browser verification from the earlier showcase is historical evidence only.

All native demo captures and the regenerated artwork were visually reviewed after rendering. The native app’s startup approval and notification delivery were not triggered for the showcase. The original application implementation’s verification is recorded separately in the local design QA report; this work does not claim new runtime behaviour or CI coverage.
