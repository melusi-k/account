# account App Icon

The app icon is the lowercase word "account" in a bold, tight-spaced sans wordmark with a thin ledger line beneath it, near-black ink on a clean white canvas. Text only, no glyph. iOS applies the platform icon mask; the source artwork therefore remains a full-bleed square with no baked-in rounded corners.

Direction approved by the owner on 2026-12-01 (iMessage): text-only logo, the word "account" (lowercase, matching the PRD-001 product name), clean white background; chosen wireframe option 3 (bold, tight spacing) with the ledger line from option 4.

## Source and build output

- `Sources/Account/Assets.xcassets/AppIcon.appiconset/Account-AppIcon.svg` is the build source. It wraps the owner-approved 1024 x 1024 raster artwork embedded as base64 data, so the pipeline output matches the approved icon exactly; the artwork is not meant to be hand-edited as vectors.
- `Sources/Account/Assets.xcassets/AppIcon.appiconset/Account-AppIcon.png` is committed at 1024 x 1024 pixels and generated from the SVG for the iOS app icon asset catalog.
- `Contents.json` declares the universal iOS 1024 x 1024 icon entry.

Run `bash scripts/generate-app-icon.sh` after changing the SVG. It uses CairoSVG (pinned 2.7.1) to regenerate the PNG. The `package-sideloadly-ipa` job in `.github/workflows/build-and-test.yml` runs this script before XcodeGen and the Xcode archive, so a shipped IPA always carries the approved artwork. (This is the Feed-Good #120 lesson: the committed source, not a loose PNG, is what the pipeline renders from.)

The 1024 x 1024 universal asset is the current Xcode asset-catalog format; Xcode generates the device-specific renditions. Separate legacy 20/29/40/60-point files are not required for this format.
