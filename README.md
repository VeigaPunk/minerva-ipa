# Minerva for iOS

**A small, quiet way to find something good to read — now on iPhone and iPad.**

Minerva for iOS is a native SwiftUI port of [Minerva](https://github.com/VeigaPunk/minerva-app) v1.2 for Android.
Same sources, same search, same OLED-black JetBrains Mono interface. No account, no tracking, no saved search history.
iOS 16 or later.

## Install (sideload)

Minerva is not on the App Store. Download `minerva.ipa` from the
[`v0.1.0-proto` pre-release](../../releases/tag/v0.1.0-proto) (or the **minerva-ipa** artifact of the latest successful
[iOS workflow run](../../actions/workflows/ios.yml)) and install it with one of:

- [AltStore](https://altstore.io) or [SideStore](https://sidestore.io) — open the IPA from the Files app in AltStore/SideStore.
- [Sideloadly](https://sideloadly.io) — drag the IPA onto Sideloadly with your iPhone connected.

A free Apple ID works: the tool re-signs the app with your account. Free-account apps expire after **7 days**;
AltStore/SideStore refresh them automatically, Sideloadly needs a re-install. The IPA carries no entitlements,
so nothing needs a paid developer account.

## How it works

1. Type a book title, author, paper topic, arXiv ID, or DOI.
2. Choose a result and tap **Download**.
3. Find the file in **Files › On My iPhone › Minerva** (On My iPad on iPad), or share it straight to Books or another app.

**Books** come from LibGen first, with Project Gutenberg's public-domain collection as a fallback. **Papers** with a DOI
are fetched from Sci-Hub first. Keyword paper searches resolve candidate DOIs through Crossref and then try Sci-Hub,
falling back to arXiv and Semantic Scholar. Mirrors rotate, can be blocked by a network or region, and availability
varies, so not every title or paper can be fetched.

## Build

CI (`.github/workflows/ios.yml`, macOS runner, Xcode 26.6) runs the MinervaCore unit tests, builds an unsigned Release
app for `iphoneos`, packages and verifies the IPA, and runs simulator UI tests that capture screenshots.

Locally on a Mac with Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen) 2.49.0:

```sh
swift test --package-path MinervaCore
xcodegen generate
xcodebuild -project Minerva.xcodeproj -scheme Minerva -configuration Release \
  -sdk iphoneos -destination generic/platform=iOS -derivedDataPath build/dd \
  CODE_SIGNING_ALLOWED=NO build
scripts/package-ipa.sh build/dd/Build/Products/Release-iphoneos/Minerva.app build/minerva.ipa
scripts/verify-ipa.sh build/minerva.ipa
```

`scripts/verify-ipa.sh` also runs on Linux (python3 only).

## Legal

Minerva hosts no books or papers. It queries third-party services and downloads the files they point to. LibGen and
Sci-Hub are legally contested and blocked in some jurisdictions; availability varies. Use the app only for material you
may lawfully access.

## Credits

Minerva links to LibGen and Sci-Hub as sources, with public-domain and open-access fallbacks. **Wisdom Owl** artwork was
generated with ChatGPT and is released under CC0 1.0. **JetBrains Mono NL Nerd Font** by the JetBrains and Nerd Fonts
contributors is included under the SIL Open Font License 1.1. HTML parsing uses [SwiftSoup](https://github.com/scinfu/SwiftSoup)
(MIT). Licence texts are in [`LICENSES/`](LICENSES/) and ship in the app.

## Licence

Minerva's source code is free software under the GNU General Public License, version 3 or later
([`LICENSE`](LICENSE)). Third-party components keep their own licences.
