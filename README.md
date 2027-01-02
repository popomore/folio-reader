<p align="center">
  <img src="assets/folio.png" width="112" height="112" alt="Folio app icon">
</p>

<h1 align="center">Folio</h1>

[Folio for Mac](https://folio.chuo.me/) · [中文官网](https://folio.chuo.me/zh)

Folio is an open-source reader for local project files. Browse saved folders, read documents, and make small edits without leaving the workspace. The macOS app supports tabs and split panes; the iPhone and iPad app uses native folder navigation and currently builds from source. The Rust core can also be embedded in other applications.

## Highlights

- **Read local files.** Preview Markdown, text, static HTML, RTF, PDF, EPUB books, images, audio, video, and 3D models. Browse archives, view CSV and TSV as tables, and render Mermaid or Vega-Lite diagrams.
- **Create and organize in Inbox.** Choose **+ → New File** (Command-N on Mac) to write Markdown or use a .txt extension for plain text. Swipe left on a file to reveal **Delete**, then confirm. On Mac, use two fingers on the trackpad or right-click the file.
- **Paste to Inbox.** Folio suggests a paste when it detects a supported clipboard type. Open **+** in Inbox and choose **Paste to Inbox** (Option-Command-V) on Mac or **Paste** on iPhone and iPad. Repeating a paste skips identical copies. You can also use the iOS share sheet or save a copy from Quick Preview on Mac.
- **Name files on Mac.** Pasted text uses a heading or the first nonempty line. Pasted links use the host name. Imported files keep their names. Right-click a file and choose **Rename…**, or use the pencil in Quick Preview. The extension stays the same. Save pending edits first. When only the file was opened, macOS may ask for access to its containing folder.
- **Copy paths and share files on Mac.** Press Option-Command-C or choose **File → Copy File Path** for the absolute path on this Mac. Right-click a file to copy its path without opening it. Use **Share File…** for the macOS share sheet or **Read on Other Devices** for your own iCloud devices.
- **Browse on Mac.** Choose a source or folder on the left, browse its files in the middle and read on the right. Search **Recent** by name or source. Narrow windows show a back button for switching sources.
- **Keep related files together.** Save multiple folders, open tabs and split panes, jump to Markdown headings, and inspect Git history and diffs.
- **Customize reading.** Use **Aa** in the Mac status bar to adjust text size, choose a reading style and mix reader and code themes. Preview your own colors and fonts in **Customize Themes…**.
- **Listen to articles.** [Read Aloud](#read-aloud) speaks Markdown, plain text and static HTML on your device using NeuTTS Mini 1.
- **Edit in place.** On Mac, click the file type in the status bar to switch between reading, source, and source with live preview. Use Command-E to toggle editing and Command-S to save.
- **Continue on another device.** In an [iCloud-enabled build](docs/icloud-setup.md), choose **Read on Other Devices** and open **Shared** on the receiving device. Filter by **Sent** or **Received**, resume reading, or choose **Copy to Local Folder** for an independent copy.
- **Preview from Finder or Raycast.** Press Space in Finder for Quick Look, or use the bundled CLI to open a floating Folio preview.

## Install on macOS

Folio builds for Apple Silicon and requires macOS 14 or later. Download a build from [GitHub Releases](https://github.com/popomore/folio-reader/releases), open the DMG, and drag the app to Applications. Releases marked **Pre-release** are preview builds.

Open Folio once to register its Finder extension. Manage it under **System Settings → General → Login Items & Extensions → Quick Look**. macOS chooses the provider when multiple apps support the same file type.

## Themes

On Mac, open **Aa** or **Settings → Appearance → Themes**. Choose a **Reader Theme**
for the page, links, tables and inline code. Choose a **Code Theme** for source
files and fenced code blocks. For example, combine Vellum with Indigo to read
on warm white paper with dark blue code blocks.

Choose **Customize Themes…** to edit colors and fonts or work directly in JSON.
**Edit Light** and **Edit Dark** switch between independent pairs without changing
the workspace appearance. Select **Reader**, **Code** or **Workspace** on the left.
**Compare** shows the same content twice. **Before** on the left keeps the
original colors and **After** on the right previews your changes. Choose
either view on its own in a narrow window. **Revert** discards only the current draft.

To coordinate window colors with a document, open **Workspace**, choose
**Match Reader** or **Match Code**, then check the sample sidebar, tabs and
toolbar. Adjust individual colors and choose **Apply to Light** or **Apply to Dark**.
Matching copies the colors once. Later document changes leave the workspace alone.

Use **Save Copy…** to make a personal theme for the selected appearance.
**Save** updates a custom theme wherever it is selected. See the
[theme file guide](docs/themes/README.md) for importing, exporting and upgrading.
Finder Quick Look continues to use bundled colors.

## Read Aloud

On Mac, open an article in Reading mode and click the speaker in the status
bar. On iPhone or iPad, choose **Document Actions → Read Aloud**. Choose
**Chinese Voice** in the same menu (the arrow beside the speaker on Mac) to
switch between Lin, Wei and Jun before starting playback.

The first use asks to download about 79 MB from the
[Brevitech mirror](https://huggingface.co/brevitech/neutts-mini-1-web).
Folio verifies both files against the SHA-256 digests of
[Neuphonic's model](https://huggingface.co/neuphonic/neutts-mini-1).
The runtime may cache additional CPU-specific data. Once installed, speech
runs offline. Folio sends no article text to the download host and builds the
runtime with telemetry disabled.

Folio reads from the beginning of the rendered article, skipping code blocks,
navigation and the source URL of saved web clips. It detects Chinese, English,
French, German, Italian, Korean, Portuguese and Spanish. Pause, resume or stop
at the bottom of the reader. Switching documents or editing ends playback.

## Local HTML pages

Open a project folder to preview an HTML page with its own layout, styles,
images and fonts. Relative paths in the page resolve from the HTML file.
CSS imports and background images resolve from the stylesheet that refers to
them. For a page that uses `../`, open the folder containing both the page and
its assets. A standalone Mac preview can only read assets in the file's folder
and its subfolders.

Folio displays static HTML offline. Page scripts, remote resources, embedded
frames and form submissions are blocked. Finder Quick Look and EPUB chapters
keep the reader's simplified layout.

On Mac, click **HTML** in the workspace status bar and choose **Source** or
**Source and Preview**. Press Command-E to switch between reading and editing.
The editor keeps the original markup, including scripts omitted from the
preview. Press Command-S to save.

## 3D models and printing

Open **STL, OBJ, PLY, glTF, GLB, and 3MF** files in a workspace or floating preview.
Drag to rotate, scroll to zoom, and right-drag to pan. Use **Reset view** or **R**
to fit the model and **Wireframe** or **W** to inspect its mesh. Finder Quick Look
shows a still image of self-contained models. If a glTF or GLB needs sibling
buffers or textures, Quick Look reports that it must be opened in Folio; the
workspace and floating preview can load those files from the model folder.

Gaussian splats render from binary little-endian PLY with standard Float32
attributes or Adobe NeuralCG half floats. The viewer projects the ellipsoids
and blends them in depth order. It uses the base color without view-dependent
higher-order shading. The limit is one million Gaussians. Select **Model
details** for controls and format notes.

3MF previews include mesh geometry, component and build transforms, physical
units, base materials, vertex colors, and production-extension references to
other model parts in the archive, including common Bambu Studio and PrusaSlicer
projects. Texture maps, slicer paint, printer settings, and toolpaths are not
shown. A sliced `.gcode.3mf` without model geometry reports that no model is
available. This preview does not check whether a model can be printed.

Models render offline. glTF buffers and textures must be embedded or stored in
the model's folder or its subfolders; network resources and parent-directory
references are blocked. OBJ previews show geometry and vertex colors without
external MTL materials. glTF extensions that need separate compression decoders
are not supported. Preview limits are 128 MiB per file, 256 MiB of local resources
or unpacked 3MF model XML, and two million displayed triangles.

## EPUB and MOBI books

Open DRM-free **EPUB 2 and EPUB 3** books on Mac, iPhone and iPad.
Use **Contents** to jump to a section, the arrow buttons to move through the
book's reading order, and **Find in Chapter** to search the current chapter.
Folio displays the book title, author, local images, and chapter links. It keeps
chapter scroll positions while the book is open and uses your reading font,
width, colors, and appearance settings.

Books are read only and unpack into a private temporary folder that is removed
when the reader closes. Scripts and remote resources are blocked. Publisher CSS,
embedded fonts, interactive content, media overlays, and fixed-layout pagination
are not reproduced. DRM-protected books are not supported. The archive limits
below also apply; package and navigation XML are limited to 4 MiB each, and
chapters to 8 MiB each. EPUB reading is available in Folio; Finder Quick Look
registration is unchanged.

Classic **MOBI** books open as a continuous, read-only text preview. Folio
supports uncompressed and PalmDOC-compressed text in UTF-8 or Windows-1252,
up to 8 MiB of decoded text in a file up to 128 MiB. The preview omits images
and links. Encrypted books, KF8 and HUFF/CDIC compression are unsupported.

## Archives

Open ZIP, TAR, 7Z, and RAR archives, including TAR compressed with gzip, bzip2,
or xz (`.tar.gz`, `.tgz`, `.tar.bz2`, `.tbz`, `.tbz2`, `.tar.xz`, and `.txz`).
Standalone `.gz`, `.bz2`, and `.xz` files are also supported. Browse the file
tree or filter by path, then select a file to preview it. Relative links and
local images work within the archive. Floating previews use the same browser;
Finder Quick Look shows a file listing.

Archive contents are read only. Folio unpacks them into a private temporary
folder and removes it when the preview is released, without changing the
archive or writing into its original folder. Password-protected archives are
not supported. Links, special files, and Git metadata are not previewed.
Limits are 128 MiB per input archive or unpacked file, 256 MiB total unpacked,
10,000 entries including parent directories, and three nested archive levels.
Quick Look lists up to 500 entries and identifies longer listings.

## Clip web pages from Chrome on Mac

1. Run `"/Applications/Folio.app/Contents/Helpers/folio" install-clipper` once.
   Use the path to your Folio app. The command registers a local Chrome
   native messaging host for that copy of Folio.
2. Open `chrome://extensions`, enable **Developer mode** and click
   **Load unpacked**. Select the folder printed by the command. In the
   folder picker, press Command-Shift-G to paste the full path.
3. On an HTTP or HTTPS page, click **Clip to Folio**. Edit the title,
   choose **Article**, **Selection**, **Link**, **Image** or **Video**, then click **Save to Inbox**.
   Selecting text before opening the extension selects **Selection** by default.
   To save a specific image or video, right-click it and choose **Save image to Folio**
   or **Save video to Folio**. The toolbar badge shows the result.

The extension reads the active page when you open it and extracts the
article locally. Each clip is a Markdown file with the source URL in
**Inbox · On This Mac**, even when iCloud is enabled or Folio is closed.
Articles use the same extraction and image handling as iOS sharing. Folio saves
up to 30 images in a sibling `.assets` folder, up to 4 MiB each and 24 MiB
in total. Images that cannot be downloaded become links. The extension accepts
up to 4 MiB of page HTML and 4 MiB per native message.

Standalone images and videos are saved as files up to 128 MiB each. Use a
direct HTTP or HTTPS URL for a supported raster image or MP4, M4V or MOV video.
Folio downloads the file without browser cookies. Protected files, streaming
playlists and browser-only blob URLs are unsupported.

If you move the app, run the command again and load the new extension folder.
To disconnect, remove the extension in Chrome and delete
`~/Library/Application Support/Google/Chrome/NativeMessagingHosts/org.popomore.folio.clipper.json`.

## Command line

Choose **Settings → Command Line → Install Command Line Tool** to create or
repair the link at `~/.local/bin/folio`. In TestFlight, select a folder on
your PATH, such as `~/.local/bin`, when macOS asks for access. To install
from Terminal, use the path for your copy of Folio.

```sh
# Disk image
"/Applications/Folio.app/Contents/Helpers/folio" install
# TestFlight
"/Applications/Folio.app/Contents/Resources/folio" install
```

If the shell cannot find `folio`, add `~/.local/bin` to `PATH`. Check the
selected command with `command -v folio` and the app version with
`folio -v` or `folio --version`. See [CLI setup and app lookup](skills/folio/references/cli.md)
for custom app locations, command conflicts, and bundle selection.

```sh
folio .                        # Open the current folder
folio "Project Notes.md"       # Open a file in the workspace
folio preview "Project Notes.md"
folio supports -- "Archive.zip"
folio --reuse .                # Use an existing Folio instance if available
folio --help
```

By default, `folio` and `folio preview` start a separate Folio process with an independent workspace. `-n` and `--new-instance` also select that behavior.

`folio supports` prints the recognized file type, such as `archive`, or exits
with status 1 for an unsupported name. It uses the file name and works even
before the file exists. Actual previews depend on readable contents and
available decoders.

To use Raycast, add [integrations/raycast](integrations/raycast) to its Script Commands and run **Preview in Folio**.

## Agent skill

Install [Folio for macOS](#install-on-macos), then add the [`folio` skill](skills/folio/SKILL.md) to your agent.

```sh
npx skills add popomore/folio-reader --skill folio
```

Add `--global` to make the skill available across projects. You can also
invoke `$folio` directly in Codex.

When you ask to see a supported local file, the agent opens a floating
preview in Folio. For example, to show you a Markdown report it just
generated, the agent runs

```sh
folio --reuse preview -- '/tmp/Report #1.md'
```

For later viewing, the agent shares the command without running it. If
`folio` is missing from your `PATH`, the command uses the full path to
[Folio's bundled helper](skills/folio/references/cli.md#find-a-working-command).

The command includes the full local file path. If you ask to keep it
private or the audience should not see it, the agent describes the file
and omits the path, file link, and command.

The agent skips the Folio preview if you ask for just a link or path,
ask to leave the file closed, or choose another app. To use the Folio
workspace, ask to open a folder or several files together.

## Build macOS from source

Use an Apple Silicon Mac with Xcode 27.2 and the Rust and Node toolchains pinned in the repository.
Both native apps also require CMake 3.20 or later. On the first build for
each platform, `scripts/prepare-neutts` fetches the pinned NeuTTS source,
builds the framework and caches it under `.build`. Building needs no model
weights or Hugging Face account.

```sh
app="$(scripts/build-macos)"
open "$app"
cargo fmt --all -- --check
cargo clippy --locked --workspace --all-targets -- -D warnings
cargo test --locked --workspace
cargo test --locked -p folio-core --no-default-features
npm run check --prefix renderer
npm test --prefix renderer
scripts/check-consumer
scripts/check-quicklook "$app"
scripts/check-model-preview "$app"
scripts/check-archive-preview "$app"
scripts/check-ebook-preview "$app"
```

To include real speech playback in the native reader check, set
`FOLIO_SPEECH_MODELS` to the folder containing `neutts-backbone-q8_0.gguf`
and `neutts-decoder-q8_0.gguf`. The check uses temporary copies of both files.

The renderer uses npm 11.20.0 and Vite Plus 1.8.0. Its format, lint, type-aware
checks, Safari 17 packing and task cache are configured in
`renderer/vite.config.ts`. `npm run --prefix renderer build -- <resources>`
restores portable bundles to `renderer/dist/`, then copies them into each native
build's resources directory. The build includes all dependencies and inline
legal notices; the WebKit host needs no module loader or network downloads.
The parser fixture used by `check-model-preview` uses the same pack configuration.
Source, lockfile, configuration and `NODE_ENV` changes invalidate the cache.
Tests and the per-build resource copy always run. The task cache is local;
CI does not currently persist it between jobs.

## Build iOS from source

The iOS app supports iPhone and iPad on iOS 17 or later. Add a folder from Files
to read and edit in place, or import individual files to keep a copy in Folio.
It includes Markdown, source text, HTML, tables, Mermaid and Vega-Lite previews,
PDF, EPUB, classic MOBI, image and media readers, ZIP browsing, interactive 3D previews, and
revision-checked Markdown, HTML and text editing with recovery drafts. Git history remains
a macOS feature.

```sh
rustup target add aarch64-apple-ios aarch64-apple-ios-sim
scripts/build-ios simulator
scripts/check-ios
scripts/build-ios device
```

Open `apps/ios/Folio.xcodeproj` and select the **Folio** scheme to run from Xcode.
Device installation needs your signing team; the command-line device build only
checks compilation. See the [iOS development guide](docs/ios.md) for setup,
simulator selection, file-access behavior, and validation boundaries.

## Embed the Rust core

Use [folio-core](crates/folio-core) as a Cargo `path` or `git` dependency. The default `git` feature adds local read-only history and change inspection. Set `default-features = false` to use document and workspace APIs without Git support.

```rust
use folio_core::Workspace;

let folder = Workspace::open("/path/to/workspace")?;
let document = folder.read("notes/readme.md")?;
if let Some(preview) = document.preview {
    for heading in preview.headings {
        println!("{}", heading.title);
    }
}
# Ok::<(), folio_core::Error>(())
```

The caller grants access to a workspace and decides how to present its files. The macOS app supplies its own renderer and chart engines.

## Contribute

Open an [issue](https://github.com/popomore/folio-reader/issues) for a bug or feature request. Include your macOS version, Folio version, and a sample file you can share when the issue depends on specific file content. Send changes through pull requests. Use English for commit messages and pull request titles and descriptions. [Contributor instructions](AGENTS.md)

[macOS release and update guide](docs/macos-updates.md)

## License

Folio is released under the [MIT License](LICENSE). Third-party dependencies and bundled assets retain their respective licenses.

The NeuTTS runtime and model use the [NeuTTS Open License 1.1](https://github.com/neuphonic/neutts/blob/dfd1c3c88297c190f69ca6b7f7b3431373a211fa/LICENSE),
which limits commercial use. The native apps include the license and third-party
notices in NeuTTS.framework and voice attribution in NeuTTSVoices/VOICES.md.

## Product website

The bilingual public website is maintained in [site/](site/README.md), including its build, checks and Cloudflare release workflow.
