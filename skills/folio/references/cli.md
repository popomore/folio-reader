# CLI setup and app lookup

## Find a working command

If the user selected a build, follow [Select the app bundle](#select-the-app-bundle).
For ordinary requests, look up the command in this order.

1. Check `command -v folio` and `folio --version`.
2. If the shell cannot find `folio`, try `"$HOME/.local/bin/folio" --version`.
   If that works, invoke it by absolute path or add the directory to PATH.
3. If the link is missing or broken, look for `Contents/Helpers/folio` in a
   disk image build or `Contents/Resources/folio` in TestFlight. Check `/Applications/Folio.app` and
   `~/Applications/Folio.app`, then any app path the user supplied. Older builds
   may use the bundle name `Folio Preview.app`.

The bundled helper accepts the same commands as `folio` on PATH. Use it directly
for a one-off preview.

```sh
folio_cli="/Applications/Folio.app/Contents/Helpers/folio"
if [ -x /Applications/Folio.app/Contents/Resources/folio ]; then
  folio_cli="/Applications/Folio.app/Contents/Resources/folio"
fi
"$folio_cli" --reuse preview -- "$file"
```

If no compatible app is available, tell the user that the skill requires Folio
for macOS.

## Install or repair the command

When the user asks to install or repair the CLI, run `install` from the chosen
app bundle. For the usual installation in `/Applications`, use the following
commands. Substitute the actual app path for a custom installation.

```sh
folio_app="/Applications/Folio.app"
folio_cli="$folio_app/Contents/Helpers/folio"
if [ -x "$folio_app/Contents/Resources/folio" ]; then
  folio_cli="$folio_app/Contents/Resources/folio"
fi
"$folio_cli" --app "$folio_app" install
export PATH="$HOME/.local/bin:$PATH"
command -v folio
folio --version
```

`install` creates or repairs the user-level symlink at `~/.local/bin/folio`.
TestFlight prompts the user to select the installation directory.
The export updates the current shell. To make PATH persistent, add the export
to the appropriate shell startup file. With multiple commands named `folio`,
use the full path to the intended command.

If the shell cannot resolve `folio` or installation reports a conflict,
inspect `ls -l "$HOME/.local/bin/folio"`. The installer can repair a dangling link
to a missing app helper and preserves an existing file or a link to a different
working command. Resolve a conflict with the user before moving an entry.

## Select the app bundle

For `open`, `preview`, `install`, and `--version`, Folio chooses the first
app source in this order.

1. The app passed with `--app`.
2. The app path in `FOLIO_APP`.
3. The app containing the invoked helper, after resolving symlinks.
4. `/Applications/Folio.app`, then a registered stable, TestFlight, or preview app.

An invalid `--app` or `FOLIO_APP` path produces an error.
When a specific build matters, use its bundled helper and pass `--app` to
override any existing environment setting.

```sh
folio_app="/path/to/Folio.app"
folio_cli="$folio_app/Contents/Helpers/folio"
if [ -x "$folio_app/Contents/Resources/folio" ]; then
  folio_cli="$folio_app/Contents/Resources/folio"
fi
"$folio_cli" --app "$folio_app" --version
"$folio_cli" --app "$folio_app" --reuse preview -- "$file"
```

`supports` uses the format classifier in the invoked helper. Run
`"$folio_cli" supports -- "$file"` to check the selected build.
