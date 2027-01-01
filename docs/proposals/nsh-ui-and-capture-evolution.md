# Proposal: NSH v0.9.0 UI Alignment, Capture Extensions, and Open Interoperability

## Overview

Folio already provides a shared Rust document engine (`crates/folio-core`, `crates/folio-bridge`), native macOS and iOS readers, Finder Quick Look, local/iCloud Inbox, and `folio-reader://preview` deep links. This proposal outlines the next incremental evolution while preserving every core boundary in [`PRODUCT.md`](../../PRODUCT.md):

- Selected folders and open files remain the single source of truth.
- `folio-core` remains strictly UI-agnostic so any host (macOS, iOS, Quick Look, CLI, or external Rust consumer) can reuse it without UI coupling.
- Folio stays focused on fast reading, light annotations/edits, and clean handoff rather than becoming a monolithic knowledge base.

## 1. Lightweight Capture Surfaces (Share Sheet & Browser Clipper)

- **iOS Share Extension**: Capture URLs, selections, Markdown snippets, and files directly into Folio's existing Inbox (local or iCloud Drive) via a compact native bottom sheet without switching apps. Fall back cleanly to preserving the URL and user selection when pages block extraction.
- **Safari / Browser Web Extension**: Pair a lightweight monochrome toolbar extension with existing `folio install-clipper` / Inbox workflows for readable offline snapshots, tag selection, and optional short notes, with local queue buffering when the desktop host is closed.

## 2. Optional NSH v0.9.0 Chrome & Native Content Panes

- If adopting Native Shell (NSH v0.9.0) for shared workspace chrome (folder tree, tab bar, outline, annotation rail, settings), keep `folio-core` completely decoupled from NSH.
- Keep specialized document rendering surfaces (`PDFKit`, `AVKit`, `WebKit` Mermaid/Vega-Lite charts, and Finder `QLPreviewExtension`) as native platform views embedded inside the host layout rather than rewriting media or PDF decoders.
- Preserve the existing macOS Sparkle update channel to avoid competing updaters.

## 3. Open Interoperability & Structured Metadata Hooks

- **Keep document bodies in open files**: Markdown, PDFs, HTML, and media stay directly readable and editable in Finder and the Files app.
- **Optional structured metadata layer**: Bookmarks, paragraph highlights/annotations, reading progress, and inbox routing state can be represented via an open JSON Schema contract (and exposed via an optional read-only MCP adapter or local CLI) so external workflows can search annotations or pass drafts into Folio Inbox without hard-coding sibling apps into Folio's UI.
- **URL & OS bridges**: Continue standardizing `folio-reader://preview?path=...`, Finder Quick Look, and OS Share Sheet / Open With as the primary handoff boundaries.

## Non-Goals

- Do not replace user-owned folders with a proprietary opaque database.
- Do not embed third-party assistant UIs or unrelated editors inside Folio.
- Do not introduce account walls or mandatory cloud services.
