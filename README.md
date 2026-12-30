# Minerva for iOS

**A small, quiet way to find something good to read — now on iPhone and iPad.**

Minerva for iOS is a native SwiftUI port of [Minerva](https://github.com/VeigaPunk/minerva-app) v1.3 for Android.
Same sources, same search, same OLED-black JetBrains Mono interface. No account, no tracking, no saved search history.
iOS 16 or later.

## Get the app: [download minerva.ipa](https://github.com/VeigaPunk/minerva-ipa/releases/latest/download/minerva.ipa)

> [!IMPORTANT]
> **[Download minerva.ipa](https://github.com/VeigaPunk/minerva-ipa/releases/latest/download/minerva.ipa)**.
> Always the latest release; iOS 16 or later. [Release notes and checksums](https://github.com/VeigaPunk/minerva-ipa/releases).

Minerva is not on the App Store. Load the file with any sideloading tool that takes an `.ipa` (IPA Pal,
[AltStore Classic](https://altstore.io), [SideStore](https://sidestore.io), [Sideloadly](https://sideloadly.io)):

1. Download `minerva.ipa` on the phone (Safari saves it to Files › Downloads) or on the computer that runs the tool.
2. In the tool, add the IPA and let it sign and install. AltStore Classic / SideStore: My Apps → **+** → pick the file.
   Sideloadly: connect the iPhone, drag the file in, enter your Apple ID, Start.
3. If iOS will not open the app: Settings › General › VPN & Device Management → trust the developer profile, and turn on
   Settings › Privacy & Security › Developer Mode if asked. Then open **Minerva**.

AltStore Classic and SideStore can also install it from a source, without handling the file: Sources → **+** → paste
`https://raw.githubusercontent.com/VeigaPunk/minerva-ipa/main/altstore-source.json`.

The IPA is ad-hoc signed and carries no entitlements, so the tool can sign it with any account and nothing needs a paid
developer account. With a free Apple ID the app expires after **7 days**; AltStore/SideStore refresh it, Sideloadly
needs a re-install.

## How it works

1. Type a book title, author, paper topic, arXiv ID, or DOI.
2. Choose a result and tap **Download**.
3. Tap **Open**: a PDF opens in Minerva, an EPUB in Books or another reading app. The file also stays in
   **Files › On My iPhone › Minerva** (On My iPad on iPad); **Open Downloads** on the start screen goes there.

**Books** come from LibGen first, with Project Gutenberg's public-domain collection as a fallback. **Papers** with a DOI
are fetched from Sci-Hub first, then from arXiv and Semantic Scholar's open-access links. Keyword paper searches resolve
candidate DOIs through Crossref and then try Sci-Hub, falling back to arXiv. Mirrors rotate, can be blocked by a network or region, and availability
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
