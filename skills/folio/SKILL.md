---
name: folio
description: >-
  Use folio --reuse preview to show supported local files on macOS,
  including files generated for the user in chat. For later viewing,
  provide the preview command if the local path can be shared. Also use
  Folio to open local files or play local audio and video on request.
---

# Preview Files in Folio

## Show a file or share it in chat

To show the user a supported local file, run `folio --reuse preview -- "$file"`.
Use this floating preview for existing files and for newly generated
results, even when the user does not name Folio.

If you are only handing off a file in a message, give the user a copyable
preview command with the actual, shell-quoted absolute path. Leave it for
the user to run. If `command -v folio` finds the CLI, share a generated
report with a command like this one.

```sh
folio --reuse preview -- '/tmp/Report #1.md'
```

Otherwise, [locate the bundled helper](references/cli.md#find-a-working-command)
and replace `folio` in the command with its quoted absolute path, such as
`"/Applications/Folio.app/Contents/Helpers/folio"` for a disk image build or
`"/Applications/Folio.app/Contents/Resources/folio"` for TestFlight.

If the user asks to keep the path private or the audience should not see
it, describe the file in the reply. Omit the local path, file link, and
command.

Use one preview command per file. Skip previews for internal analysis and
intermediate files. Keep web links unchanged. Honor requests for a
specific app, just a link or path, or no preview.

## Use the CLI

Use the command bundled with Folio for macOS. Run `folio` from PATH for
ordinary requests. Read [the CLI reference](references/cli.md) for installation,
command lookup, link repair, or selecting a specific Folio build.

Folio supports images, PDFs, Markdown, text, 3D models, ZIP archives, audio,
and video.

- To open a folder, several files together, or a file in the Folio workspace,
  use `folio --reuse open -- "$first" "$second"` with the requested paths.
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
