# Parity with the Android release

Reference: [`VeigaPunk/minerva-app`](https://github.com/VeigaPunk/minerva-app) release **v1.3.0** (`minerva.apk`,
`applicationId com.minervaapk`). The iOS port carries the same version number (`1.3.0`, bundle id `com.minervaapk`).

Status key: **ported** = same behaviour, re-implemented natively · **adapted** = same intent, iOS mechanism differs ·
**deferred** = not in this prototype, with the reason.

## Search

| # | Feature in the released APK | Status | iOS notes |
|---|---|---|---|
| 1 | One search bar, keyboard *Search* action and a search button | ported | `SearchBar`, `.submitLabel(.search)` |
| 2 | Books / Papers switch; switching re-runs the current query, or resets to welcome when there is none | ported | `SearchModel.selectCategory` |
| 3 | Clearing the field cancels the in-flight search and returns to the welcome state | ported | `SearchModel.queryChanged` |
| 4 | Query validation: empty → "Enter a search term.", > 512 characters → message, empty submit → inline helper error | ported | `CatalogRepository.queryText`, helper line |
| 5 | Books: LibGen search on `libgen.li` → `libgen.bz` → `libgen.vg`; a mirror that fails or has no EPUB/PDF rows falls through | adapted | `CatalogRepository.books`, same URLs (`/index.php?req=…&res=25`), order and Gutenberg fallback. Each mirror's failure (timeout, HTTP status, unreachable, unreadable) is kept and listed under a failed search; when every mirror failed and Gutenberg has no match, the search reports that instead of "Nothing found" |
| 6 | LibGen result parsing: EPUB rows before PDF rows, de-duplicated by md5, at most 20, longest edition title, `LibGen · year` | ported | `LibgenHtml` on SwiftSoup (jsoup port), same selectors |
| 7 | Books fallback: Project Gutenberg through Gutendex (public-domain EPUB only, Gutenberg hosts only) | ported | `CatalogJson.books` |
| 8 | Papers with a DOI (`10.x/…`, `doi:`, `https://doi.org/…`): Sci-Hub PDF probe on `sci.bban.top`, Crossref for title/authors/year, bare Sci-Hub entry when Crossref has nothing | ported | `CatalogRepository.papers`, `hasPdf` |
| 9 | DOI fallback: arXiv (by id for `10.48550/arXiv.*`, else `doi:` query) → Semantic Scholar open-access PDF (GOLD/GREEN/HYBRID/BRONZE) → "No open-access PDF was found for this DOI." | ported | `ArxivFeed`, `CatalogJson.semanticScholar` |
| 10 | Keyword papers: Crossref bibliographic search (8 rows) → Sci-Hub probe per candidate → arXiv `all:` search (20) when nothing is on Sci-Hub; unreachable Crossref still searches arXiv | ported | same order and limits |
| 11 | arXiv id / `arXiv:` / `arxiv.org/abs/` detection | ported | `CatalogUrls.papers` |
| 12 | Network hygiene: HTTPS only, redirects followed by hand against per-source host allow-lists (max 4, probes 3), 2 MiB response cap, per-source timeouts, 429/HTTP-status/too-large/unreadable/unreachable/timeout messages | ported | `HTTPTransport` never follows redirects; `URLSessionTransport` refuses them in its task delegate. Java's separate connect timeout has no URLSession equivalent: the read timeout is used as the request idle timeout, and a 90 s total cap per request bounds a server that trickles bytes |
| 13 | Request identity: browser User-Agent for LibGen/Sci-Hub, app User-Agent for the open APIs | adapted | Browser and LibGen-resolver agents are byte-identical to the APK (that is what the mirrors were proven against); the app agent is `MinervaIPA/1.3.0 (+https://github.com/VeigaPunk/minerva-app)` |
| 14 | A new search or a cancel supersedes the running one; a stale result is never shown | adapted | Swift `Task` cancellation plus a generation counter replace the single-thread executor and `Future.cancel` |
| 15 | Arabic/RTL-safe display text: whitespace collapsed, control and bidi-override characters stripped | ported | `DisplayText.clean` |

## Downloads

| # | Feature in the released APK | Status | iOS notes |
|---|---|---|---|
| 16 | LibGen download resolution: `ads.php` page → download key → keyed `get.php` → redirect to the CDN file (`*.booksdl.lc`), 2 attempts per mirror, mirror rotation starting with the result's own mirror | ported | `LibgenResolver` |
| 17 | Tap **Download**: the file is fetched by Android's Download Manager into the shared *Downloads* folder | adapted | iOS has no Download Manager. A background `URLSession` download task (`com.minervaapk.downloads`) keeps transferring while the app is suspended; the file is moved into the app's **Documents** folder, which is exposed in the Files app as *On My iPhone › Minerva* (`UIFileSharingEnabled` + `LSSupportsOpeningDocumentsInPlace`) |
| 18 | Download progress and completion shown by the system notification | adapted | Progress (percent bar, or byte count when the server sends no length) is shown in the result card; a finished card shows **Open** for a PDF (read inside the app, Quick Look) or **Open in…** for an EPUB (the system sheet: Books, Save to Files, AirDrop); a failed one shows **Try again** |
| 19 | Safe file names from titles (NFKC, no path or reserved characters, ≤ 200 UTF-8 bytes, `.epub`/`.pdf`) | ported | `DownloadNames`; name collisions get ` (1)`, ` (2)` … (Download Manager did this itself) |
| 20 | Only `https` EPUB/PDF URLs are handed to the downloader | ported | `CatalogUrls.isDownloadUrl` |
| 21 | Toasts: "Preparing download…", "Download started · Downloads", failure text mentioning Download Manager | adapted | In-app toast overlay; wording changed to "Download started · Files › Minerva". A failure names its reason: what each LibGen mirror answered when the file could not be resolved, an HTTP status, a web page instead of the file, a timeout, a dropped connection, or storage. A second message covers a transfer that fails after it started (Android left that to the notification) |
| 22 | Download Manager saves whatever the server returns | adapted | A non-2xx answer, a `text/html` Content-Type or body bytes that do not match PDF/EPUB (a captcha or error page served as `application/octet-stream`, `application/xhtml+xml` or with no Content-Type) is reported as a failed download instead of being saved as a broken `.pdf` or `.epub` |
| 23 | System "download complete" notification that opens the file | deferred | Would need a notification-permission prompt; the Android app asks for no runtime permission. The card's Open action and the Files app cover the flow; VoiceOver also announces when a download finishes |

### Added in Android 1.2.1 and 1.3.0

| Feature in the released APK | Status | iOS notes |
|---|---|---|
| A Semantic Scholar link is checked for the `%PDF-` header before it is offered; a landing page counts as no open-access PDF | adapted | `CatalogRepository.servesPdf`; a host that is down, slow or busy is reported with **Try again** instead |
| A result's button follows its download, then opens the file; a second tap does not download twice | ported | `DownloadControl`, `DownloadLedger` |
| **Open Downloads** on the start screen | adapted | Opens the Files app at the Minerva folder |
| Clear button in the search field | ported | `SearchBar`; it also returns to the start screen, which Back does on Android |
| Metadata on its own line at large text sizes | ported | `ResultCard`, from Dynamic Type xxLarge |
| Google Play edition without LibGen and Sci-Hub | deferred | Android distribution only |

## Look and feel

| # | Feature in the released APK | Status | iOS notes |
|---|---|---|---|
| 24 | OLED-black canvas, always dark, grey hairlines, off-white type (palette from `colors.xml`) | ported | `Palette`, `UIUserInterfaceStyle = Dark`, black launch screen |
| 25 | JetBrains Mono NL Nerd Font Regular/Medium for all text | ported | Same two TTF files bundled (`UIAppFonts`); sizes from `dimens.xml` (sp → pt, scaling with Dynamic Type) |
| 26 | Screen structure: brand + tagline, segmented track, search field, source helper line, "How it works", results or state panel | ported | `ContentView` |
| 27 | States: welcome with the Wisdom Owl medallion, loading (spinner revealed after 180 ms, 160 ms fades), empty, error with **Try again** | adapted | `StatePanel`; Android's message stays verbatim, with the LibGen mirror failures and network advice beneath |
| 28 | Result cards: title (3 lines), authors (2 lines), `source · year · EXT`, tonal Download pill; results header with match count; fading list edge | ported | `ResultsList`, `ResultCard`; empty creators are hidden, and a creator that repeats the title is not shown again |
| 29 | Portrait / landscape / short-window layouts (tighter spacing, inline "How it works", owl and tagline hidden under 480 dp height), 600 dp max content width | adapted | `Metrics`, measured from the window size; compact landscape scrolls the page with the state panel not scrolling itself, and at accessibility text sizes hides the tagline and "How it works" |
| 30 | Edge-to-edge drawing with system-bar, cutout and keyboard insets | adapted | SwiftUI safe areas and keyboard avoidance; the list scrolls and dismisses the keyboard interactively |
| 31 | Ripple feedback on buttons | adapted | Translucent press highlight in the same tint |
| 32 | "How it works" text: "…then find it in Downloads." | adapted | "…then open it here or from Files › On My iPhone › Minerva." |
| 33 | Launcher icon: Wisdom Owl adaptive icon (white background) | adapted | Single 1024 px iOS app icon composed from the same artwork on white |
| 34 | TalkBack: headings, radio semantics on the segments, polite live regions, per-result download descriptions | adapted | VoiceOver header/selected traits, announcements for state changes, toasts and finished downloads, the same per-result labels |

## Platform and privacy

| # | Feature in the released APK | Status | iOS notes |
|---|---|---|---|
| 35 | No account, no tracking, no ads, no analytics | ported | No third-party SDKs; the only dependency is SwiftSoup (HTML parsing) |
| 36 | No saved search history | ported | Queries and results live in memory only; nothing is written to `UserDefaults`, scene storage or disk. Catalog requests use an ephemeral session without cookies or cache |
| 37 | Internet permission only | ported | No entitlements, no usage-description keys, no permission prompts, no background modes |
| 38 | Cleartext traffic disabled | ported | App Transport Security defaults (no exceptions) plus the HTTPS-only checks above |
| 39 | `allowBackup="false"` | adapted | The app keeps no private data. Downloaded files in Documents are user files and follow the device's normal backup policy, like Android's shared Downloads folder |
| 40 | Rotation keeps query, results and scroll position | ported | SwiftUI state survives size changes; `ReadingSpot` carries the first visible card between the portrait list and the compact-landscape page |
| 41 | Restoring query/results after the system kills the process (saved instance state) | deferred | iOS state restoration writes to disk, which conflicts with "no saved search history"; the app starts at the welcome screen |
| 42 | Android 10+ (API 29), phone and tablet | adapted | iOS 16.0+, iPhone and iPad |
| 43 | Self-signed APK, installable from the browser | adapted | Unsigned-entitlement IPA for sideloading (AltStore / SideStore / Sideloadly re-sign it with the user's Apple ID) |
| 44 | F-Droid metadata, fastlane store listing | deferred | Android distribution only; nothing to port |

## Summary

- ported: 26
- adapted: 15
- deferred: 3 (#23 completion notification, #41 process-death state restoration, #44 F-Droid/fastlane metadata)

## Small differences inside ported/adapted features

- Downloads from Sci-Hub, arXiv, Gutenberg and publishers send the catalog's browser User-Agent; Android's Download
  Manager sent its own. LibGen CDN downloads send the system default.
- A LibGen `ads.php` page larger than 128 KiB counts as carrying no key (Android scanned its first 128 KiB). The live
  page is about 20 KiB.
- JSON nested deeper than 512 levels is rejected as an unreadable response. Android reached the same message through
  a stack overflow.
- One idle timeout per request replaces Android's connect + read timeout pair.
- A catalog error that already mentions retrying also explains that blocked mirrors may require another network, rather than replacing
  Android's error text.

## Evidence

The runs below checked 0.1.1. For 1.3.0 the unit tests and the fixture UI tests in `ios.yml` cover the additions.

- Unit tests (`MinervaCore/Tests`): the four Android test classes ported assertion for assertion, plus parser tests
  over responses captured live on 2026-12-05 (`Tests/MinervaCoreTests/Fixtures/`).
- Live probe from the build host on 2026-12-05 with the exact requests the app sends: LibGen search on all three
  mirrors (200, `#tablelibgen` present), LibGen `ads.php` → key → keyed `get.php` → 307 to `cdn3.booksdl.lc` → 206
  file bytes, Sci-Hub PDF probe (206 `application/pdf`), Crossref DOI and search (200), arXiv search and id lookup
  (200), Semantic Scholar (200). Gutendex answered once in 68 s and timed out once at 30 s: the fallback is as slow
  from here as it is for the Android app.
- CI (`.github/workflows/ios.yml`): device IPA build, IPA structure check, simulator UI tests with screenshots, and a
  non-gating live step that searches the real catalogs and downloads one book and one paper in the simulator.
  Fixture UI tests also open and dismiss the system Share sheet and cover timeout, unreachable/blocked mirrors, empty
  results, duplicate-title creators, landscape tagline, and large Dynamic Type. The fixture pauses only when explicitly
  launched for that test, so its toast assertion is strict; production keeps Android's two-second toast duration.
- Not verified: installation on a physical device. The build host has no macOS and no iOS device.
- Not verified: actual iPad hardware, VoiceOver interaction, or keyboard navigation. CI's simulator is iPhone 17;
  the 600 pt content-width cap and explicit iPad Share source are implemented, not a claim of an iPad simulator run.

### Published IPA in the iOS Simulator (`ipa-smoke`)

`.github/workflows/ipa-smoke.yml` runs on every published release and on demand (`gh workflow run ipa-smoke.yml -f
tag=<tag>`; no tag = the latest release). It downloads the `.ipa` asset over its public URL, fails unless its sha256
equals the release asset digest, runs `scripts/verify-ipa.sh`, and turns the device binary into a Simulator app without
rebuilding it (`scripts/ipa-to-simulator.sh`): `LC_BUILD_VERSION` platform iOS → iOS Simulator (same minos and SDK),
bundle id `com.minervaapk.releasesmoke`, `application-identifier` added in the `__TEXT,__entitlements` /
`__ents_der` sections the Simulator reads (`scripts/macho-sim-entitlements.py`; the same value Xcode links into its own
simulator build, `FAKETEAMID.<bundle id>`; without it nsurlsessiond refuses the background download session), ad-hoc
signature. The machine code is the published code. It installs that app with `simctl`, launches it, and drives it with
`MinervaUITests/ReleaseSmokeTests` (no launch arguments, no fixtures, live catalogs). Artifacts: screenshots, the
app's console log, `documents.txt` and `summary.json` (tag, asset sha256, what was changed in the binary, each step's
status).

Steps: 1 cold launch to the welcome screen (title, tagline, Books/Papers switch, search bar; OLED black and the owl
medallion checked on screenshot pixels, JetBrains Mono by eye); 2 Books `middlemarch` from the live catalog, download,
progress, Share; 3 Papers DOI `10.1038/nature14539`, download, Share; 4 every file in the app's Documents folder is a
real EPUB/PDF by its bytes; 5 a nonsense Books search ends in "Nothing found" with its guidance (up to two Try again
taps when Gutendex times out); 6 the system share sheet opens from a finished card and closes; 7 terminate and
relaunch shows the welcome screen with an empty field, then landscape and back. Steps 1, 5 and 7 always gate; 2, 3 and
6 count as "blocked by network", not failed, only when the app shows its own catalog or mirror failure message.

Run [47589547030](https://github.com/VeigaPunk/minerva-ipa/actions/runs/47589547030) on `v0.1.1-proto`
(`minerva.ipa`, sha256 `e0ea281a8eda21bbf1aff7533427e29cda092cbb78ff804562f8db08f69957d5`, iPhone 17, iOS 26.5
Simulator): every step passed. LibGen answered 18 matches; *Middlemarch, studio di vita provinciale* (LibGen · 1994 ·
EPUB) went Preparing… → 0–97 % → Share in 32 s; *Deep learning* (LeCun, Bengio, Hinton; Sci-Hub · 2015 · PDF)
finished at once. Documents held a 756 KB EPUB and a 2.1 MB, 9-page PDF. The empty search hit "The catalog took too
long to respond" twice (Gutendex) before "Nothing found". The first run, without the entitlement sections, launched
and searched but every download failed with "Download didn’t finish" (nsurlsessiond, NSCocoaErrorDomain 4097).

What it does not prove: the Simulator is not a device. The binary launches, renders, searches and downloads on iOS,
but a sideloader's signature (AltStore / SideStore / Sideloadly), device-only behaviour and real-device networking are
not exercised, and the entitlement the Simulator reads is supplied by the check, the way a sideloader would sign it.
iPad and other iOS versions are not covered.
