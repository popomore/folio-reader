# iCloud sharing and manual cleanup

Status: implemented in the shared Swift sources and native macOS/iOS interfaces.
Live synchronization requires [provisioned iCloud-enabled builds](icloud-setup.md).
Automated local-library checks do not establish physical-device cloud or Handoff
acceptance.

## Inbox and folders

**Recent** shows reading history. **Inbox** collects pasted items on all devices, shares on iPhone and iPad
and copies from **Save to Inbox**, file selection, or drag and drop on Mac.
Opening a Quick Preview alone does not add an Inbox item. **Files** keeps
long-lived folders and explicitly imported files.

- Choose **+ → New File** inside Inbox to start editing a Markdown or plain text
  document. On Mac, **File → New File in Inbox…** (Command-N) also works.
- Choose **File → Paste to Inbox** (Option-Command-V) or **+ → Paste to Inbox**
  in Inbox on Mac. On iPhone and iPad, open **Inbox** and tap **+ → Paste**.
  Folio suggests a paste based on the available types. It only reads the
  contents when you paste. Repeated pastes skip files with the same name and
  contents in the destination, including numbered copies. Folio skips the
  comparison for iCloud files that haven’t downloaded. Editing or deleting
  the previous copy lets you paste the original again.
- Copied files keep their names. For pasted text, Folio recognizes Markdown,
  HTML, SVG, XML, JSON, Vega-Lite, Mermaid and tabular data (CSV or TSV).
  Other text becomes a plain text file. A single HTTP or HTTPS address becomes
  a Markdown link. Use the iOS share sheet to import an article instead.
- Start locally. To send future items to iCloud, turn on **Settings → iCloud → Inbox → Save new files to iCloud** on
  each collecting device. Existing local files stay local. Other devices with
  the same account and build environment can read the iCloud Inbox even if
  their own default destination is local.
- The first sync records existing Inbox files without downloading the backlog.
  Subsequent refreshes request new and changed files, including Markdown
  companion images. Keep Folio open for downloads and retries. Under **Settings
  → iCloud → Storage**, review the count and size, then choose **Remove Inbox
  Downloads…** to release local copies. Open files, drafts, conflicts and
  unconfirmed uploads are excluded. Originals stay in iCloud. Refreshing
  leaves cleared versions online until you open them again.
- On iOS the share extension records the chosen account with the local receipt.
  Launch Folio to finish processing it. Pending shares wait for that account,
  successful web extraction and closed readers before moving. Leave the app
  open for retries or pull to refresh. A failed web import retains its local link.
- Choose **Files → Add → New iCloud Folder** to create a folder that automatically
  appears on the other devices. Existing external iCloud Drive folders can be
  opened in place using **Add Folder** on each device. Local folders and access
  bookmarks stay on their device.
- Use the Inbox context menu to move a file into a folder. Name collisions
  receive a numeric suffix. Swipe left on a row to reveal **Delete**. On
  Mac, swipe with two fingers on the trackpad. You can also right-click on
  Mac or open the file menu on iPhone and iPad. Choose **Delete** and confirm.
  Deleting an iCloud Inbox file deletes that file
  across devices. The original used to create a Preview copy is unchanged.
- Inbox files and folders are ordinary documents in the Folio iCloud container,
  separated by build environment. Reading-copy cleanup never manages them.

For physical acceptance, share a file and a link from iPhone, open Folio,
check both files on Mac, create a folder there and move one file into it.
Verify the change on iPhone. Save a different Quick Preview fixture to Inbox,
check that its source bytes are unchanged, then delete just the Inbox file
and check the result on both devices. Repeat with iCloud disabled and verify
that new local items remain private to their device.

## Cross-device reading

Support one person's devices using the same Apple account. A person reading on a
Mac can open Folio on their iPhone or iPad, select the item in **Shared**,
and resume the corresponding document and reading location.

Files already in an accessible iCloud Drive folder stay in that folder. Files
outside iCloud use **Read on Other Devices** to create a reading copy in
Folio's iCloud library. Keep that copy explicitly distinct from its source file.
For Markdown with relative assets and links, allow adding the document folder so
the selected content retains its structure.

A sender publishes a reading copy only after iCloud reports its manifest and
payload files uploaded. Until then, it remains marked as uploading on that device.
Receivers request a bounded window of files ahead of reading, while still
checking each file's hash before publishing a complete local download.

Reading copies are read-only snapshots. Shared shows All, Sent, and Received relative to this device.
Sending the same local path and scope again reuses the published snapshot when
its contents are unchanged. A changed snapshot replaces the row in Shared.
Moving the source or sending from another device starts a separate entry.
New and Updated badges count unread incoming items on this device. During
reading, choose Update and Continue or Later. The old copy remains available
in Manage Reading Copies until explicitly removed.

Choose Copy to Local Folder from the row menu to keep an independent copy.
Mac prompts for a destination. iPhone and iPad use Saved from Shared in Files.
Existing names gain a numeric suffix and folder copies include their assets.
Stop Sharing confirms removal of all versions of that sent copy across devices.
Local exports and originals are preserved.
Already-linked iCloud documents remain editable in their original folders.
Saves refuse unresolved iCloud versions and preserve recovery drafts.

Use iCloud Drive for content and a shared CloudKit private container for portable
document identities and reading records. Local paths and permission bookmarks
remain device-local. Handoff provides a nearby continuation entry using the same
portable identity; the persistent library remains available without Handoff.
Store heading or paragraph locations and PDF page positions, with reading
progress as a fallback for different screen sizes.

## Entry point

Use **Shared > Manage Reading Copies** directly from the library on all three
platforms. iPhone uses bottom tabs, iPad an adaptive sidebar, and Mac its existing
sidebar. Retain **Settings > iCloud > Manage Reading Copies** as another entry. On iOS,
use general settings, retaining its appearance and reading sections. On macOS, add an
iCloud settings page alongside the existing settings pages.

The entry opens a native **Reading Copies** list on iPhone, iPad, and Mac.
Each row identifies a Folio-created reading copy and shows its filename, source
device, size when known, last-read date, and any pending operation. Allow sorting
by size or last read, selecting individual rows, and selecting all eligible rows.
Show the known size of the selection without treating unknown sizes as zero.

Only Folio-created cloud reading copies are eligible for deletion here. Existing
user-owned iCloud documents and saved folder permissions are outside this list.
The first version uses manual cleanup. Do not add automatic expiry as part of
this entry point.

## Actions and scope

| Action | Effect |
| --- | --- |
| **Delete iCloud Copy** | Delete the selected Folio-created reading copy and retire its entry across synced Folio libraries. Keep the source file. |
| **Delete Selected Copies** | Apply the same operation to the explicitly selected copies. |
| **Remove Download** | Evict only a clean local download or private reading cache. Keep cloud content and the library entry. |
| Remove a recent-reading entry | Change the recent-reading list only. Keep all files. |

For a copied folder, show that the selection includes its contained documents
and assets, and delete the managed copy as one unit. Never expand a selection
into source directories or other user-owned iCloud folders.

Before cloud deletion, show the selected names or count and a confirmation such
as **Delete 3 iCloud Reading Copies?** Explain: **These reading copies and included
assets will be removed from iCloud and your other devices. Original files will be
kept.** Provide **Cancel** and **Delete Copies**, with the latter
marked as destructive. Do not promise recovery or a specific space-reclamation
time until the implementation and device tests establish that behavior.

An item with unsaved edits, a recovery draft, or a pending save must first offer
review, save, or explicit discard. Cloud cleanup and local-download eviction
must not silently destroy those edits.
The copy manifest records every included file and its hash. Changed or additional
files in a managed copy or private download stop cleanup for review.

## Progress and failures

Show loading, empty, unavailable-account, pending-deletion, and per-item failure
states. If offline, retain an explicit pending operation and allow cancellation
before cloud deletion starts. Report completion only after the cloud operation
succeeds. A partial failure keeps failed items visible with a retry action;
successful deletions remain complete.
An unpublished copy can also be deleted without publishing it on reconnection.
Cancelling an unsent deletion retains the original upload request. Once a deletion
request has been sent, cancellation is unavailable because its outcome can be
uncertain. Refresh or retry to check its status; do not claim that a server check
can cancel an in-flight request or restore a retired generation.

Use a portable copy ID and generation for deletion. Reject a stale selection if
the copy was replaced or changed, and request review of the current item. Keep
a synchronized deletion record so stale clients, old reading sessions, and
queued uploads cannot recreate a deleted generation. A later explicit
**Read on Other Devices** action can create a new copy generation.
Retired copies that arrive late from iCloud Drive are cleaned again after their
ownership and content are verified. Account and CloudKit environment changes
isolate cached files and queued work.

Deleting a reading copy must also retire its continuation entry. Other devices
must not offer a broken **Continue Reading** action after receiving the deletion.
They can show pending synchronization while their cached state catches up.
Refresh on foreground activation, iCloud document-query changes, and every
30 seconds while active. The initial implementation does not use background
CloudKit push subscriptions.

## Acceptance before shipping

- Open the management screen on iPhone, iPad, and Mac; verify native selection,
  large text, VoiceOver labels, sizes, and last-read ordering.
- Create a reading copy on Mac, read it on a signed-in physical iPhone, delete
  the copy manually, and verify cloud deletion and both devices' library state.
- Verify the source file's bytes and location are unchanged after copy deletion.
  Verify user-owned iCloud documents never become cleanup candidates.
- Exercise single-copy, batch, and copied-folder deletion, including assets,
  unknown sizes, partial failures, retries, and repeated deletion requests.
- Verify **Cancel** performs no deletion, and **Remove Download** allows the
  cloud copy to be downloaded and read again.
- Verify offline pending deletion, account changes, an outdated selection, an
  offline second device, and a queued upload cannot delete or resurrect the
  wrong generation.
- Verify open editors and recovery drafts survive until explicitly resolved;
  deleting a cloud entry cannot trigger a later stale-session upload.

## Platform references

- [Synchronizing documents in the iCloud environment](https://developer.apple.com/documentation/uikit/synchronizing-documents-in-the-icloud-environment)
- [Implementing Handoff in Your App](https://developer.apple.com/documentation/foundation/implementing-handoff-in-your-app)
- [CloudKit private database](https://developer.apple.com/documentation/cloudkit/ckcontainer/privateclouddatabase)
