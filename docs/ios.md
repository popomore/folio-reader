# Folio for iPhone and iPad

The native iOS application uses SwiftUI for navigation and editing, WebKit for
offline rendered documents, PDFKit for PDFs, and AVKit for media. It shares
`folio-core`, the Foundation-only Swift bridge models, reader themes, and renderer
assets with macOS. It requires iOS 17 or later.

## Build and run

Use an Apple Silicon Mac, Xcode 27.2, and the repository's pinned Rust and Node
toolchains. Install the iOS Rust targets once:

```sh
rustup target add aarch64-apple-ios aarch64-apple-ios-sim
scripts/build-ios simulator
```

The build prints the path to `Folio.app`. Install it on a booted simulator with:

```sh
xcrun simctl install booted .build/ios/Build/Products/Debug-iphonesimulator/Folio.app
xcrun simctl launch booted org.popomore.folio.ios.dev
```

Alternatively, open `apps/ios/Folio.xcodeproj`, select **Folio**, and run on an
iPhone or iPad simulator. The build phase compiles the Rust bridge without Git
and bundles the offline renderer. No Xcode project generator is required.
Simulator builds and tests use temporary ad hoc signatures to exercise App Group
sharing without an Apple signing identity or provisioning profile.

```sh
scripts/build-ios device
```

This command produces an unsigned device build for compilation checks. To install
on a physical device, select your development team in Xcode's Signing &
Capabilities panel and run from Xcode. The development identifier is
`org.popomore.folio.ios.dev`; it does not change the macOS bundle identities.
The embedded `FolioShare` extension uses `org.popomore.folio.ios.dev.share`.
Both targets need the same development team and the App Group
`group.org.popomore.folio.ios.dev`. Only the containing app needs iCloud access.
## Internal TestFlight

Folio CI can deliver changes to the iOS app, shared code, renderer, Rust bridge
and packaging tools after the full main push gate passes. PRs, manual runs,
test-only changes and documentation cannot upload. The [native Mac TestFlight build](macos-updates.md#internal-testflight) uses a separate delivery job and platform filter.

Set the **repository** variable `FOLIO_TESTFLIGHT_ENABLED=true` only after
configuring a `folio-ios-testflight` environment limited to the `main` branch.
Use the following environment secrets for team 7Y9NJ45G78.

- `ASC_KEY_ID`, `ASC_ISSUER_ID` and `ASC_PRIVATE_KEY` (raw multiline team key)
  authenticate uploads and manage builds in the existing Internal group.
- `IOS_DISTRIBUTION_P12` holds a Base64 Apple Distribution certificate with its
  private key. Set `IOS_DISTRIBUTION_PASSWORD` to its export password.
- `IOS_APP_PROFILE` and `IOS_SHARE_PROFILE` hold Base64 App Store profiles for
  `org.popomore.folio.ios.dev` and its `.share` extension. Both must include
  the same distribution certificate. Renew both when rotating the certificate.

CI archives without secrets. A separate step imports the identity into a
temporary keychain, exports with manual signing, and removes the profiles and
keychain before the upload step receives the API key.

The app and share extension inherit `MARKETING_VERSION` from the Xcode project
(currently 1.1.0). Update both project configurations when changing the release
line. Local builds default to build 9. CI uses the main commit's first-parent
count as the build number. This requires full, linear main history. Reserve
these numbers for the workflow. Rerun the original run to recover an upload.
If Apple has accepted an upload, wait for it to appear before retrying.

The job exports an internal-only IPA, verifies its signature, Production iCloud
container and App Group, checks for an existing build before uploading, and
waits for Apple to report `IN_BETA_TESTING` in Internal. It never adds testers,
enables public links, or submits an App Store release.

## Reading and editing

- iPhone has **Recent**, **Inbox**, **Shared**, and **Files** tabs, retaining independent browsing and
  reading state. iPad uses an adaptive sidebar, file browser, and reading detail.
  Recent groups successful opens on this device by day. Search by file name,
  folder, or shared source. Shared shows sent and received items. Files lists
  folders and imports and can include shared items when filtered. Source and Downloaded Only filters
  compose with search and offer Clear Filters. Each row identifies its source
  and original/copy relationship; downloads show item-level status and cancellation.
- **Add Folder** uses the system Files picker and opens the selected directory
  in place. Saved folders survive restarts through security-scoped bookmarks.
- **Import Files** copies only the selected files into Folio's Imported Files
  folder. Name collisions receive a numeric suffix. Editing the copy leaves the
  original unchanged. Opening an individual file directly in Folio uses this
  import flow. The system Share Extension uses the durable local inbox below.
- The shipping app contains no built-in sample project. Automated fixture files
  belong to the test bundle and simulator Debug UI automation only. Physical
  acceptance uses the real Production iCloud test project.
- Search from the library to include Inbox, imports and subfolders. Search
  inside a folder to limit results to its subtree. Inbox search stays within
  the selected Inbox filter. File names are searchable even for cloud-only
  files unless **Downloaded Only** is on. Folio searches downloaded text,
  including Markdown headings, up to 256 KiB per file and 16 MiB per search.
  A notice indicates incomplete results. Pull to refresh after external changes.
- Use **New Folder** inside an editable folder. Press and hold or swipe a row,
  choose **Move…**, browse to the destination and tap **Move Here**. Close
  open documents and resolve drafts before moving them or a containing folder.
  Markdown companion folders named `<stem>.assets` stay out of the listing.
  The reader can still load their images.
- DRM-free EPUB 2 and 3 support a table of contents, previous and next chapter,
  local illustrations, chapter links and Find in Chapter. Classic MOBI uses
  a continuous text preview. See [book formats and limits](../README.md#epub-and-mobi-books).
- Markdown, UTF-8 text/source, sanitized HTML, CSV/TSV, Mermaid, and Vega-Lite use
  the shared renderer. Relative document links and local images stay within the
  selected folder. HTML pages retain their own layout, inline styles and local
  stylesheets, including CSS imports, images and fonts. Use **Add Folder** to
  keep those assets together. Remote resources and page scripts are blocked.
  Tapped HTTP, HTTPS, and mail links open through the system.
- PDF, common images, RTF, audio, and video use native readers. Native previews
  use temporary private copies and do not hold a File Provider operation open.
  Media does not start automatically.
- **Share File** is available directly in the reader toolbar. For editable
  Markdown, HTML and plain text, choose **Document Actions → Edit Document**. **Save** checks
  the exact content revision read from disk, preserves UTF-8 BOM and CRLF, and
  refuses to replace a file changed elsewhere. The editor keeps its draft and
  offers a share action if saving fails.
- Recovery drafts are kept in Application Support, protected when the device is
  locked, and restored on reopening the document. Review the recovered draft,
  save it if the revision still matches, or explicitly discard it.
- Tap **Aa** in a document to open **Settings**. It controls appearance, text size, and reading style,
  and provides iCloud connection settings and the reading-copy manager. Native controls and
  document typography follow Dynamic Type.
- In an iCloud-enabled build, **Read on Other Devices** creates a reading copy or links an iCloud original;
  **Add Folder with Assets** preserves its relative documents and images.
  Opening the item in **Shared** resumes a read-only copy at its heading, paragraph, or
  PDF page. A separately linked iCloud document stays editable in its folder.
- **Shared > Manage Reading Copies** and the same entry in Settings support selection, cloud
  deletion, pending-operation retry/cancellation, and **Remove Download**.
  Cleanup keeps the original files and excludes linked user-owned documents.

The Rust core limits text previews and edits to 8 MiB and directory listings to
5,000 entries. Imports, exports, and native snapshots are limited to 128 MiB per
file, and inline images to 24 MiB. Hidden files and symbolic links are not listed.
STL, OBJ, PLY, glTF, GLB, and 3MF use the offline 3D renderer. Drag to rotate,
pinch to zoom, or use two fingers to pan. A glTF model's local buffers and textures
must remain beside it inside the selected folder, shared batch, or ZIP. Remote
and out-of-folder model resources are blocked. Model resources are limited to
128 MiB per file and 256 MiB total.

ZIP archives list folders and preview entries read-only, including relative
links, images, and 3D sidecars. Limits are 128 MiB compressed input, 128 MiB per
entry, 256 MiB expanded content, 10,000 paths, 30 seconds, and three archive
levels. Unsafe or conflicting paths, links, and Git metadata are not extracted.
Encrypted, split, ZIP64, and non-ZIP archives are not previewed on iOS. Unknown
formats retain a system share action. Git remains a macOS feature.

## Receive from other apps

Choose **Folio** in the system share sheet, then **Save**. The Share Extension
copies the selected files into an App Group inbox while the provider's temporary
URLs remain valid. Open Folio to find received items in **Inbox**. A single local
file opens directly when no document is selected. A batch is kept locally across relaunches and is acknowledged only after
its library bookmark is saved. The default destination is local. See
[Inbox and folders](icloud-sharing.md#inbox-and-folders) for opt-in synchronization.

A share accepts up to 20 files, with a 128 MiB per-file and 512 MiB total limit.
Duplicate filenames receive a numeric suffix. Text has a 1 MiB limit. Web links
are saved durably as Markdown links first. The main app then fetches article
HTML with an ephemeral, cookie-free session (4 MiB and 30-second limits), extracts
title, source URL, headings, and paragraphs with bundled Mozilla Readability, and
saves Markdown for offline reading. Page scripts and parser network requests are
blocked; image references remain source links. Login-only, dynamic-only, failed,
or unsupported pages retain their links and offer Retry Web Import. Edited files
are preserved. A failed web import stays local for review and retry.
Sharing directories
is not supported; use **Add Folder** or share a ZIP instead. Original files stay
unchanged.

## Validate

```sh
scripts/check-ios
FOLIO_IOS_SIMULATOR=<simulator-uuid> scripts/check-ios
FOLIO_IOS_RESULT_BUNDLE=/tmp/Folio-iOS.xcresult scripts/check-ios
cargo test --locked -p folio-bridge --no-default-features
```

`scripts/check-ios` uses a booted iPhone or another available iPhone when no UUID
is supplied, and waits for the selected simulator to finish booting before
starting XCTest. Set the UUID to an iPad to run the same suite against the split-view
layout. The suite includes coordinated read/write, content conflicts, selected
folder boundaries, import copies, persisted bookmarks, native snapshot limits,
draft recovery, and native UI navigation, rendering, saving, cancellation,
settings, and system picker presentation. UI tests use separate app-local fixture
directories, and retain screenshots in the Xcode test result.

The CI gate requires every selected check to pass. PRs select Rust, macOS, iOS,
and release checks using the [change scope configuration](../.github/change-scope.json).
Pushes to `main` and manual CI runs validate all four. When a push to `main`
selects both a macOS Preview and an enabled internal TestFlight delivery, one
`macos-26` runner checks macOS first and then iOS. Other runs keep the platform
checks independent. Signing and delivery still use separate jobs after the gate.

The iOS check compiles the device target and runs `FolioTests` on the simulator.
It retains the `.xcresult` bundle for seven days. When changing iOS UI behavior,
run the UI suite locally with `scripts/check-ios -only-testing:FolioUITests`.

Simulator checks do not establish physical-device performance, VoiceOver
acceptance, third-party or iCloud File Provider behavior, device signing, or
TestFlight availability. Those remain separate acceptance steps.

Cross-device reading and management are implemented in source. Follow
[iCloud setup](icloud-setup.md) to provision matching builds and validate actual
cloud synchronization and Handoff. The automated local library exercises the
[sharing and cleanup contract](icloud-sharing.md) without contacting iCloud.

The file-access implementation follows Apple's
[directory access guidance](https://developer.apple.com/documentation/uikit/providing-access-to-directories)
and uses a per-operation
[file coordinator](https://developer.apple.com/documentation/foundation/nsfilecoordinator).
Rust targets follow the official
[iOS platform support guide](https://doc.rust-lang.org/stable/rustc/platform-support/apple-ios.html).
