# Folio native application design

## Product surface

A person opens a project folder on an iPhone while travelling, or reads reference
material beside other work on an iPad or Mac. Ambient light varies, so follow system
appearance and allow an explicit override.

## Color strategy

Use the bundled warm editorial **Vellum** (light) and **Espresso** (dark) palettes for
the paper (`#fcfbf8` / `#211e1c`), chrome surface (`#f3efe9` / `#181615`), hairline
rules, and selection. Use the warm terracotta accent (`#a3482e` / `#dc7c5c`) for
actions, links, selected states, and the open book beside the Folio name. File badges
pair a distinct symbol with a category color. Keep storage and status information
available through text and accessibility labels.

## Typography

Use the system font and Dynamic Type for navigation and controls. Render prose at
17 points on macOS and iOS before Dynamic Type and reader-size
adjustments, with reading width scaling proportionally to text size from a 700-point
standard measure at 16 points. Source uses a system monospaced font. Provide three
built-in reading styles — Default (system serif headings and italic quotations,
SF Pro / PingFang SC prose and SF Mono code), Editorial
(Newsreader / New York / Songti SC with IBM Plex Mono), and Quattro (iA Writer
Quattro with SF Mono) — plus optional independent prose and code font overrides in
macOS settings and theme files.

## Navigation and layout

Use two primary spaces — **Inbox** and **Folders / Files** — plus a weakened **Recent**
shortcut for resuming active reading on the current device:

- **Inbox** is the single staging queue for all incoming items: clipboard pastes, iOS
  system shares, extracted web clips, files saved from macOS Quick Preview, and single
  files sent from another device via **Send to iCloud Inbox**. Items in Inbox can be
  read, edited, filed with **Move to Folder**, or deleted directly (freeing local or
  iCloud storage). Keep the default destination for new Inbox items in Settings → iCloud
  on each platform.
- **Folders / Files** is the unified permanent library of local folders, iCloud folders
  (**New iCloud Folder…**), and individual imported files. Multi-file projects that sync
  across devices live in iCloud folders and edit in place; there is no separate **Shared**
  tab or read-only **Reading Copies** layer.
- **Recent** stays scoped to successful opens on this device without claiming a top-level
  column or bottom tab:
  - **macOS** uses a calm **two-column** workspace: a single unified sidebar (top
    **Inbox** entry card + inline expandable **Folders** tree + optional **Saved Files** +
    bottom **Settings**) beside the reading tabs/split panes and optional outline
    inspector. Recent files live in a sidebar-header clock popover, empty-pane
    **Continue Reading** suggestions, and **File → Open Recent**.
  - **iPhone** uses a **single-root** `NavigationStack` with no bottom tab bar: a compact
    **Continue Reading** card (with **Recent ›** disclosure to searchable Today /
    Yesterday / Earlier history), a highlighted **Inbox** entry card, and **Folders &
    Files** with source (`All Sources`, `On This Device`, `iCloud Drive`, `Web Clips`) and
    `Downloaded Only` filters.
  - **iPad** uses a calm **two-column** `NavigationSplitView`: the same unified library
    root on the left beside the reading detail pane on the right.

## Reading

On Mac, keep outline, share (**Share File…** and **Send to iCloud Inbox**), and split
controls beside the tabs and the file path below them. Use the status bar's file type
menu for document modes and file actions. Put text size and style under **Aa**. On iOS,
keep outline, **Aa**, sharing, and **Document Actions** (including **Edit Document**,
**Send to iCloud Inbox**, **Read Aloud**, and **Reload Document**) in the toolbar.
Use the accent rule for quotations and scroll wide tables independently of the page.
Show Markdown, text, HTML, CSV/TSV, Mermaid, and Vega-Lite with the shared offline
renderer. Use PDFKit, image and media views for native formats. Share the bounded offline
3D renderer between platforms, with touch controls on iOS. ZIP previews browse
entries read-only, retaining relative links and assets. Unsupported types
have an honest explanation and a system share action.

## Editing and state

A focused native editor has explicit Cancel and Save actions. Disable interactive
dismissal while a draft is dirty. Confirm discarding a draft, keep a failed save
visible, and preserve recoverable drafts. Show errors with a specific recovery
action. Loading, empty folders, missing permissions, and unsupported previews each
have a useful state.

## Motion and assets

Use standard platform transitions and respect Reduce Motion. Reuse assets/folio.png
and SF Symbols. Compare the test project's **Notes/Field Notes.md** across
platforms to check headings, quotations, lists, and tables together.

## Cross-device iCloud workflow

- **Single ad-hoc files**: Choose **Send to iCloud Inbox** from the Share menu (Mac) or
  **Document Actions** (iOS/iPadOS). Folio copies the file (and any companion `.assets`
  directory) into iCloud Inbox while leaving the original untouched. On another device,
  read, edit, **Move to Folder**, or delete it directly from Inbox.
- **Synced projects**: Create or open an **iCloud Folder** (**New iCloud Folder…**) so
  documents stay editable in place across Mac, iPhone, and iPad.
- See [iCloud setup](docs/icloud-setup.md) for signing and physical-device acceptance.
  Local fixtures do not establish live cloud synchronization.

## Creating and deleting Inbox files

Group creation and paste actions under **+** in Inbox. Keep the clipboard hint
visible when the menu is closed. **New File** opens a blank document in the
editor. Names without an extension default to Markdown. Use **.txt** for plain
text. Keep existing files on name collisions. On Mac, **File → New File in
Inbox…** also works with Command-N.
Use a native trailing swipe action on Mac, iPhone and iPad. A left swipe
reveals **Delete**. Even a full swipe must leave the file in place until
the user chooses **Delete** and confirms. Keep the file menu available.
Confirm the file name and whether deletion affects this device or all devices
through iCloud. Protect unsaved drafts and files that changed during confirmation.

## Pasting to Inbox

While the library is active, use the clipboard change count and advertised
types to suggest a paste on the Inbox card and inside Inbox. Hide the suggestion
after a successful paste until the clipboard changes. Skip concealed and
transient clipboard items. Never save a file from detection alone. On paste,
skip existing files with the same name and bytes in the chosen Inbox,
including numbered copies. Compare only locally available files. Preserve
same-name files with different content.

Read clipboard contents only when the user chooses **Paste to Inbox** on Mac
or taps the system **Paste** button in Inbox on iPhone or iPad. Keep ordinary
paste available to the active editor or search field. Show the saved files in
Inbox without replacing the active document or draft. Use the same local or
iCloud destination as other new Inbox items. Store pasted links as Markdown
without fetching the page.

## Receiving system shares

Use a native Share Extension with a short Save to Folio confirmation. Show native
grouped item previews with a supplied title or filename, a web URL or file type,
and the current local or iCloud Inbox destination. Show future-tense copy
before Save. Inset the confirmation header 16 points below the host's safe area
so its actions clear the rounded sheet edge. Keep both actions inside the sheet
and separate from its title on iPhone, in landscape, and on iPad. Show
progress during copying and a recoverable inline failure. Save files,
text, and web links durably on this device, then dismiss the host's
share sheet. Read the saved files after opening Folio; do not use private APIs to
force a foreground launch. Retain source files, resolve naming collisions, and
publish each batch only after all selected items have copied successfully. Share
receipt stays local unless the user enabled iCloud for new Inbox items.

## Web import

A shared HTTP(S) link is saved durably before article extraction. The main app
fetches up to 4 MiB using an ephemeral session, extracts title/source/body from an
inert document with all parser network requests blocked, and saves Markdown for
offline reading. Preserve the source URL and never execute page scripts. Images
remain source links in this text-first import. Failed, login-only, unsupported,
and dynamic-only pages retain the original link and offer Retry Web Import.
Never overwrite a saved link edited while extraction was in progress.

Recognize a site's verification page as requiring user action. Offer **Open Page
to Import** for saved links that could not be extracted automatically. This
user-opened browser uses a nonpersistent website store and normal page behavior,
so the person can complete verification. Only **Save Article** captures the visible
page. Keep Close and the title in the top bar, and put Save Article in a separate
bottom action area with 16-point side margins and a large native button. Keep the
website viewport above the actions, including on iPad and in phone landscape.
Check inline verification markers before pruning page controls. Capture a
detached copy without scripts, styles, embeds, or comments before
applying the 4 MiB bound; never change the live page. Explicit manual saves allow
short news items while automatic extraction retains its stricter content guard.
Pass the captured HTML through the same inert, network-blocked parser and preserve
the original shared source URL. Never solve or bypass verification automatically,
and never replace an edited saved link or an unsaved draft. Closing the browser
keeps the saved link and discards the browser session.
