# Native SwiftUI / Liquid Glass build

This fork is based on https://github.com/tyrad/nodeseek and keeps its original license and attribution.

## Scope

The SwiftUI migration is incremental. The new main navigation and reading surfaces are native SwiftUI. Existing network, session, parsing and account logic are reused; secondary features may still display the upstream UIKit screens. This is **not** a claim of a complete UIKit-to-SwiftUI rewrite.

Liquid Glass requires iOS 26 or later. Older supported systems use material backgrounds instead. The current upstream source additionally uses iOS 27.1 APIs behind availability checks, so compilation requires Xcode 27.2 / iOS 27.2 SDK even when running on earlier iOS versions.

## Build on GitHub

1. Open Actions → **Build unsigned iOS IPA** → Run workflow.
2. The workflow uses GitHub's `xcode-27` runner and Xcode 27.2; no signing secrets are needed.
3. Once green, download `nodeseek-unsigned-ipa` under Artifacts, unzip it and obtain `nodeseek-unsigned.ipa`.
4. Re-sign with your own certificate/profile or trusted sideloading tool. An unsigned IPA cannot be installed directly.

The workflow does not upload to TestFlight, App Store Connect, the original author's crash-reporting project, or an external signing service. Runtime Crashlytics collection is disabled in this fork. Read the original project documentation for NodeSeek login and privacy details.

## Signing limitations

The upstream app includes a widget extension, push notification and iCloud/App Group capabilities tied to the upstream developer. Unsigned compilation does not grant those capabilities. Personal re-signing may require a unique bundle identifier, replacing/removing restricted entitlements and removing the widget extension if your signing tool cannot sign it. Push/iCloud/App Group features may not work with a free personal certificate. Preserve the IPA's nested frameworks during re-signing.

## Status

Only a green Actions archive confirms that the Swift code type-checks and builds against the Apple SDK. Linux syntax checks are not a substitute for Xcode compilation or device testing. Native SwiftUI areas and remaining UIKit areas should be listed in the final build notes.
