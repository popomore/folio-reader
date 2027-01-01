# Folio website facts

English lives at `/`; Simplified Chinese lives at `/zh`. The site introduces the native application.

## Folio facts and sources

The format list describes the [linked macOS preview](https://github.com/popomore/folio-reader/tree/v0.1.1.1794846141-a710e4b). See the [current source](../../README.md) for features added since that release. The footer links to [instructions for building Folio from source for iPhone and iPad](../../README.md#build-ios-from-source).

- Saved local folders, file tree, multiple tabs, adjustable left/right panes, optional Markdown outline and focused reading.
- Markdown/GFM, UTF-8 text and code, PDF, static HTML, RTF, images, audio/video and CSV/TSV. Image and media decoding depends on macOS. Mermaid and Vega-Lite are supported in the application; avoid claiming all embedded HTML or remote chart resources are supported.
- Reading, source and source/preview modes; supported UTF-8 text can be edited and saved. PDF and other read-only formats are not advertised as editable.
- Independent read-only Git view for changes, file history and diffs. No staging, commit, push or workspace hosting claims.
- Finder Quick Look for Markdown and a bundled `folio` CLI. The preview app and formal distribution have different identities; follow the app's actual setup guide.
- The pinned preview predates EPUB support. The current source supports DRM-free EPUB books. A preview does not actively load online resources; do not generalize this to every app feature requiring no network.

The site links to preview release [v0.1.1.1794846141-a710e4b](https://github.com/popomore/folio-reader/releases/tag/v0.1.1.1794846141-a710e4b), `Folio-0.1.1-1794846141.ga710e4b-arm64.dmg`. The package targets Apple Silicon and macOS 14 or later, with a separate preview identity and update channel. The website does not claim notarization or stable distribution.

Use real application captures. See [asset provenance](assets.md). The build and release procedure is in [the site README](../README.md).

## Table guide

The [preview parser](https://github.com/popomore/folio-reader/blob/v0.1.1.1794846141-a710e4b/crates/folio-core/src/document.rs#L315-L348) chooses the separator by extension and renders the first record as column headings. The workspace reads up to [8 MiB of input](https://github.com/popomore/folio-reader/blob/v0.1.1.1794846141-a710e4b/crates/folio-core/src/workspace.rs#L197-L210). Its read-only table preview shows up to 500 data rows and 80 columns. These limits describe the workspace, not the Finder extension.

## HTML guide

The linked Mac preview [recognizes .html and .htm](https://github.com/popomore/folio-reader/blob/v0.1.1.1794846141-a710e4b/crates/folio-core/src/document.rs#L39-L76) as read-only files. It [renders a sanitized fragment](https://github.com/popomore/folio-reader/blob/v0.1.1.1794846141-a710e4b/crates/folio-core/src/document.rs#L121-L145) and [removes executable markup](https://github.com/popomore/folio-reader/blob/v0.1.1.1794846141-a710e4b/crates/folio-core/src/document.rs#L293-L306). The same workspace size limit applies to HTML and tables. Check the linked build before advertising HTML editing or additional extensions from the current source.
