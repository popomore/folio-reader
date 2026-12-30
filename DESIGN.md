# Folio native application design

## Product surface

A person opens a project folder on an iPhone while travelling, or reads reference
material beside other work on an iPad. Ambient light varies, so follow system
appearance and allow an explicit override.

## Color strategy

Use the bundled light and dark palettes for the paper, source sidebar, and
selection. Keep the blue accent for actions, selected text, and the open book
beside the Folio name. The file browser and document share a paper background.
File badges pair a distinct symbol with a category color. Keep storage and
read-only information available through text and accessibility labels.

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

Use **Recent**, **Inbox**, **Shared**, and **Files**. Recent contains successful opens
on this device, including cloud originals and read-only copies, without importing
other devices' unread activity. Inbox collects pasted documents, shares, web clips, and files
saved from Quick Preview. Files contains saved folders and individual imports. Shared shows the latest version of each cross-device reading item, with All, Sent, and Received filters. Keep each project's
directory structure and each original/copy identity. A temporary single-file open
does not add its parent folder to the library.

Give iPhone a native bottom tab bar with independent navigation and reading
sessions. iPad uses an adaptive sidebar, browser, and reading detail. Mac uses three
columns. The first contains Recent, Inbox, Shared, Saved Files and folder roots.
The second lists only the chosen source, including expandable subfolders.
The third keeps reading tabs, split panes and drafts across source changes.
Recent supports search by name and source. Show the file badge on the left,
the source below the name, and a storage symbol on the right. iPhone and iPad
group recent files by local calendar day under Today, Yesterday, and Earlier.
Mac switches to compact rows in narrow file browsers. Keep unread markers
visible and provide secondary details on hover. Drop the Inbox date when space
is tight.
In narrow windows the source list and file browser share a column with a back
button. Keep the default destination
for new Inbox items in Settings → iCloud on each platform.
Files supports source filtering, a Downloaded Only filter, search, and Clear
Filters. Rows disclose original/imported-copy/reading-copy relationships and named
source devices. Download progress and cancellation belong to the affected item.
Cloud connection status lives in Settings, while failures appear near the item.
Expose explicit **Manage Reading Copies** from Shared and Settings.

## Reading

On Mac, keep outline, share, and split controls beside the tabs and the file
path below them. Use the status bar's file type menu for document modes and
file actions. Put text size and style under **Aa**. On iOS, keep outline,
**Aa**, sharing, and more actions in the toolbar. Show **Edit Document** in
**Document Actions** only for editable files.
Use a blue rule for quotations and scroll wide tables independently of the page.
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

## iCloud copy management

Provide **Shared > Manage Reading Copies** directly from the library on iPhone,
iPad, and Mac in iCloud-enabled builds. Retain the same entry in Settings. Show the copies Folio created for
cross-device reading, their sizes, source devices, and last-read dates. Support
selection and explicit cloud deletion, with a confirmation that names the scope
and preserves the source files. Keep removing a local download a separate action.
The initial design uses manual cleanup with no automatic expiry.

The management screen uses the shorter title **Reading Copies**. Files
opens read-only snapshots for Folio-created copies; explicitly linked iCloud
documents remain editable in their original folder. See
[iCloud sharing and manual cleanup](docs/icloud-sharing.md) for the interaction
contract and [iCloud setup](docs/icloud-setup.md) for signing and physical-device
acceptance. Local fixtures do not establish live cloud synchronization.

## Pasting to Inbox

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
