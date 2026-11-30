# Release & Unsigned IPA Build Guide

ZXCode is compiled for ARM64 iPadOS using GitHub Actions (`.github/workflows/build-zxcode.yml`) with code signing disabled (`CODE_SIGNING_ALLOWED=NO`).

## Pipeline Steps

1. **Runner:** `macos-26` (Apple Silicon ARM64, Xcode 26.6, Swift 6.3, iOS 26 SDK).
2. **Project Generation:** `xcodegen generate` turns `project.yml` into `ZXCode.xcodeproj`.
3. **Dependency Resolution:** Resolves `ZIPFoundation`, `WasmKit`, and `SwiftGitX` via Swift Package Manager.
4. **Automated Tests:** Runs `ZXCodeTests` on an available iPad Simulator via `xcodebuild test`.
5. **Unsigned Archive:** Runs `xcodebuild archive -sdk iphoneos -destination "generic/platform=iOS" -configuration Release ARCHS=arm64 CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" DEVELOPMENT_TEAM=""`.
6. **IPA Packaging & Verification:**
   - Copies `Products/Applications/ZXCode.app` into `Payload/ZXCode.app`.
   - Zips `Payload` into `ZXCode-Unsigned.ipa`.
   - Verifies archive integrity (`unzip -t`), Mach-O `arm64` slice (`lipo -info` / `file`), `Info.plist` validity (`plutil -lint`), `CFBundleIdentifier == com.zxcode.ide`, `UIDeviceFamily` contains `2` (iPad), and absence of Apple distribution signatures.
   - Generates `ZXCode-Unsigned.ipa.sha256` and `verification-report.txt`.

## Installing the Unsigned IPA on iPad

- **AltStore / SideStore:** Import `ZXCode-Unsigned.ipa` to sign with your personal Apple ID provisioning profile (7-day free or 1-year paid developer account).
- **Sideloadly:** Drag `ZXCode-Unsigned.ipa` and sign for your connected iPad Pro M2.
- **TrollStore (supported iPadOS versions):** Install directly without re-signing.
