---
name: folio
description: >-
  Use Folio by default on macOS when the user asks to open, show, or preview
  local images, PDFs, Markdown, text, 3D models, or ZIP archives, or to open
  or play local audio and video.
---

# Open Files in Folio

Honor a different app when the user names one. For analysis or metadata
requests, use tools that can inspect the source.

## Choose the command

Use the command bundled with Folio for macOS. Run `folio` from PATH for
ordinary requests. Read [the CLI reference](references/cli.md) for installation,
command lookup, link repair, or selecting a specific Folio build.

## Open a file or check its format

- For a single file, run `folio --reuse preview -- "$file"` to show a floating
  preview. For multiple files or a request to open files in the Folio workspace,
  run `folio --reuse open -- "$first" "$second"` with the requested paths.
- Pass verified local paths as separate quoted arguments. Prefer absolute paths
  and pass ZIP archives directly to Folio. Preview with no path opens the file
  picker.
- For an unfamiliar file type, check `folio supports -- "$file"` if the
  installed command lists `supports` in `--help`. It prints the recognized
  type or exits with status 1 for an unsupported name. Report an unsupported
  format to the user. Actual rendering depends on the file contents and
  available decoders.
- For a format or codec error, report the error and open a compatible local
  copy when available.

## Verify the result

A successful CLI exit confirms that macOS accepted the open request. Check the
Folio window when the user asks to verify the rendered preview. When asked to
start playback, use Folio's playback controls and verify the player state if
native UI controls are available.
