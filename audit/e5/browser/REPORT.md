# E5 independent browser review: SITE-01–03, SITE-13–17

- **Reviewed commit:** `1568f61d26112582778464b050cd4754a43d856b` (merged trunk; goal ce2219b2, binding unchanged)
- **Contract sourceHash** (changeme-source-v1, from `dist/core/build-info.mjs`): `45455d738dc3859a230c64b8218889f4f61a00acecfd9c53172021b140f4b7b7`
- **src/ tree sha256:** `7fab14b2…0fede8`. **dist/ tree sha256** (30 files): `425535ea8ef147478f9cf8bf0c5390ab028a0611bcdedd8824b9274b8fb96eb5`. Rule: `find DIR -type f | LC_ALL=C sort | xargs sha256sum | sha256sum`.
- **Reviewer separation:** this worker wrote none of `dist/`, `web-checks/` or earlier audits. It wrote only `audit/e5/browser/**`.
- **No deployment, paid order, wallet signature or publication** was made. Hosting probes were read-only `HEAD` requests.

## Method

The browser was Chromium 131.0.6778.33 (Playwright 1.49.1 headless shell). The local static copy of `dist/` was served over HTTPS at 127.0.0.1 by `web-checks/integration/fixture.mjs`. That fixture provides a fake chain, `/rpc` and `/deployment.json`. Frame destinations were isolated: every non-local request was intercepted. The two saved CIDs were fulfilled with fixture documents, and every other host was aborted and logged. The driver is `review.mjs` and its raw output is `observations.json`. Captures are in `captures/`.

To reproduce, Chromium needs fonts. Without a fontconfig and font set, its renderer crashes on any button or input.

## Cases (local evidence)

| Case | Fixture state | Widths | Observation | Captures |
|---|---|---|---|---|
| A | no deployment configured | 1440, 390 | "no version yet", no iframe, "No deployment has been configured.", connect disabled, no wallet calls | A-* |
| B | round 1, 0 messages, 0 successes | 1440, 320 | empty state "No messages yet. Leave the first wish."; add · 0.200000000000000001 IMD; no build state | B-* |
| C | 3 senders, one 80-byte message | 320, 390, 1440 | every bubble shows its author's address above the text; scrollWidth equals the viewport at every width; chat panel has no horizontal scroll; the 80-byte message wraps | C-* |
| D | keyboard | 1440 | Enter toggles chat and aria-expanded; Tab reaches textarea, connect, refresh, chat, close; disabled controls skipped; focus outline visible | D-* |
| E | r1 saved, r2 failed+skipped, r3/r4 unsaved successes, r5 saved | 1440 | the skipped round is not counted. "version 4 of 4" goes to "1 of 4", with arrows bounded. Unsaved rounds show "Historical snapshot unavailable for this round." with no iframe and no live-alias substitution. Saved rounds frame `https://imd-ipfs.xyz/ipfs/<cid>/` | E-* |
| F | hostile saved publication | 1440 | details below the table | F-* |

Case F, hostile saved publication:
- The frame was `sandbox="allow-scripts"`, `referrerpolicy=no-referrer`, with all permissions in `allow` set to none.
- The publication's scripts ran, with origin `null` and no `window.ethereum`.
- Chromium blocked `window.open`, `top.location` (including from a timer), `target=_blank` and `_top` links (even on a trusted click), and form submit.
- `postMessage` caused no action.
- The shell URL never changed.
- A synthetic click on the exit link was ignored. A trusted click left in the same tab.

Look: the bar and background are #BFE3FF, with black 2 px outlines, monospace text and a white frame area. The fivewords reference was not compared pixel by pixel.

Hosting evidence (separate from local, read-only, 2026-12-02):
- `changeme.imd.site` returned **404**.
- `made-by-chat.imd.site` returned **404**.
- `fivewords.imd.site` returned **200**.
- All three are on server railway-hikari and send `frame-ancestors 'none'`.

## Requirement status

| Case | Status | Note |
|---|---|---|
| SITE-01 | partial pass (local) | layout, colour and overflow OK. BROWSER-03: tagline hidden under 600 px |
| SITE-02 | pass (local) | empty and read-only states explicit |
| SITE-03 | partial | toggle, keyboard and attribution OK. Card transfer and second-add rejection not exercised in the browser (BROWSER-06) |
| SITE-13 | pass (local) | ordinals, arrows and unavailable snapshots. A non-canonical stored CID makes the whole history read fail closed (`logs-incomplete`); the contract codec cannot store one |
| SITE-14 | not evidenced | the shell renders no cards (BROWSER-06) |
| SITE-15 | partial | only canonical CIDs and the alias reach the frame (unit level). Live redirects and hosting not testable: 404 |
| SITE-16 | partial (Chromium only) | sandbox holds. Child resources are not confined by the shell (BROWSER-02). Firefox/WebKit not run |
| SITE-17 | open | both hosts 404, and the inner host forbids framing (BROWSER-01) |

## Findings and disposition

See `findings.json`.

| ID | Severity | Summary | Disposition |
|---|---|---|---|
| FINAL-SITE-01 | High | publication, real wallet, cards and multi-browser evidence still missing | **preserved open** |
| BROWSER-01 | High | `made-by-chat.imd.site` is served with `frame-ancestors 'none'` | open (hosting) |
| BROWSER-02 | Medium | the publication's nested iframe and fetch to other hosts are not confined by the shell | open |
| BROWSER-03 | Low | "page by strangers" hidden on mobile | open |
| BROWSER-04 | Low | `web-checks/integration/browser.mjs:94` fails: `waitForFunction` is refused by the CSP | open (harness) |
| BROWSER-05 | Info | the exit link opens the publication unsandboxed at top level | accepted-risk proposal |
| BROWSER-06 | Low | evidence gaps for cards, card transfer and two distinct publications | open |

Deployment must not proceed while any of these remain open.
