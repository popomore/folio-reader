---
name: folio
description: >-
  Use Folio by default on macOS when the user asks to open, show, or preview
  local images, PDFs, Markdown, text, 3D models, or ZIP archives, or to open
  or play local audio and video.
compatibility: Requires macOS with Folio installed.
---

# Open Files in Folio

Honor a different app when the user names one. For analysis or metadata
requests, use tools that can inspect the source.

- For a single file, run `folio --reuse preview -- "$file"` to show a floating
  preview. For multiple files or a request to open files in the Folio workspace,
  run `folio --reuse open -- "$first" "$second"` with the requested paths.
- Pass verified local paths as separate quoted arguments, preferably absolute
  paths. Supply the path when the file is known. Preview with no path opens
  Folio's file picker.
- For an unfamiliar file type, check `folio supports -- "$file"` if the
  installed command lists `supports` in `--help`. It prints the recognized
  type or exits with status 1 for an unsupported name. Report an unsupported
  format to the user. Actual rendering depends on the file contents and
  available decoders.
- Open a supported original or a prepared local result, including extracted
  `.txt` or `.md`, rendered pages, frames, and clips. For a format or codec
  error, report it and use a compatible copy when available.
- For ZIP archives, pass the archive path to Folio to browse its contents.
- If `folio` is missing from PATH, use
  `/Applications/Folio.app/Contents/Helpers/folio` with the same arguments. Pass
  `--app "/path/to/Folio.app"` before the command when the user selects a
  specific bundle. Report when Folio is unavailable.

A successful CLI exit confirms that macOS accepted the open request. Check the
Folio window when the user asks to verify the rendered preview. When asked to
start playback, use Folio's playback controls and verify the player state if
native UI controls are available.
