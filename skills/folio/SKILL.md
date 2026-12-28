---
name: folio
description: >-
  Use folio:// links for local files shared in chat on macOS.
  Include files you generate for the user. Let the user click to preview.
  Open or play a file directly only when requested.
---

# Link to Files in Folio

## Share files in a reply

Use a `folio://preview?path=` URL for each local file, including generated
files. In clients that support custom schemes, use a Markdown link with the
filename or a descriptive label. Do not launch Folio when sharing files.

In the Codex terminal or when a chat client displays the URL as plain text,
put the Folio URL on its own line without parentheses or trailing punctuation.
Include the encoded `file://` URL on a separate line as a fallback. It uses
the Mac's default app for that file. If neither link is clickable, offer
`folio --reuse preview -- "$file"` with the actual path shell-quoted for the
user to run. Do not run it on their behalf unless asked.

Encode the absolute path once as a UTF-8 query value. For example,
`/tmp/Report #1.md` becomes
`[Report #1.md](folio://preview?path=%2Ftmp%2FReport%20%231.md)`.
This command prints both URLs without opening the file.

```sh
python3 -c 'from pathlib import Path
from sys import argv
from urllib.parse import quote
path = Path(argv[1]).expanduser().resolve(strict=True)
print("folio://preview?path=" + quote(str(path), safe=""))
print(path.as_uri())' "$file"
```

Keep web URLs and remote download links unchanged. Honor requests for a
different app, link format, or plain path.

## Open a file on request

Use the command bundled with Folio for macOS. Run `folio` from PATH for
ordinary requests. Read [the CLI reference](references/cli.md) for installation,
command lookup, link repair, or selecting a specific Folio build.

Folio supports images, PDFs, Markdown, text, 3D models, ZIP archives, audio,
and video.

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
