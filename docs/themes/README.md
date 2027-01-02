# Mac theme files

Open **Customize Themes…** from **Aa** or **Settings → Appearance → Themes**.
Use **Import…** for one JSON file at a time. To transfer a setup, export each
custom reader and code theme first, then **Saved Settings…**. Import the theme
files before the settings on the other Mac. Settings contain references to
themes, so missing IDs must be resolved before applying them.

## Theme format

Each [theme](theme.schema.json) uses `schemaVersion` 1, a `kind`, a stable `id`
starting with `reader.` or `code.`, a display `name` and two font families.
Colors use `#RRGGBB` or `#RRGGBBAA`. The file size limit is 64 KiB.
Start with [Vellum](../../apps/macos/Resources/ReadingThemes/reader.vellum.json)
or [Indigo](../../apps/macos/Resources/ReadingThemes/code.indigo.json).

| Section | Controls |
| --- | --- |
| Reader `colors` | Paper, ink, muted text, links, rules, table headings and inline code background |
| Reader `fonts` | `prose` and `inline` |
| Code `editor` | Source background, foreground, cursor, selection, current line and line numbers |
| Code `syntax` | Nine token colors shared with fenced code blocks |
| Code `block` | Background, foreground and border of fenced code blocks |
| Code `blockSyntax` | Overrides for individual token colors in fenced code blocks |
| Code `fonts` | `editor` and `block` |

For example, set `"blockSyntax": {"keyword": "#ffcfcb"}` in Indigo to make
keywords pink in articles. Use `{}` to follow all the source syntax colors.
Empty or unavailable font families fall back to the reading style or platform
default. The Reading font preference overrides `prose` and the Code font
preference overrides both `inline` and `block`.

**Export → Reader Theme…** or **Code Theme…** exports the current valid draft.
When importing, identical files reuse their ID. A different theme with an
existing ID gets a new ID. **Save Copy…** always creates a new ID.
If another editor changed a file on disk, save a copy or reload and review
the other version before editing again.

## Workspace colors

Choose **Settings → Appearance → Themes → Workspace Colors…**. Compare the
same window before and after an edit, including selected and hovered rows.
Choose **Match Reader** or **Match Code** for a starting palette based on the
current preview. **Default** loads the original palette for this appearance
into the draft. **Revert** returns to the last applied colors.

| Fields | Preview |
| --- | --- |
| `surface`, `paper`, `inset` | Sidebar, active tab and toolbars |
| `ink`, `secondary-text` | Primary labels, section headings and status text |
| `focus`, `selection`, `hover`, `line` | Accent, selected row, hovered row and dividers |

**Apply to Light** or **Apply to Dark** writes just that appearance's workspace
palette to settings. The JSON editor here accepts a flat map of the nine colors.
Use **Saved Settings…** to move workspace colors to another Mac.

## Settings and earlier versions

**Settings → Appearance → Theme Files → Open Theme Folder** opens the directory
containing [folio-light.json](../../apps/macos/Themes/folio-light.json) and
[folio-dark.json](../../apps/macos/Themes/folio-dark.json). These files supply the workspace defaults until
you apply custom colors for that appearance. Folio fills omitted values from the bundled palette.
It derives reader and code defaults from the old files without rewriting them.
A legacy import splits one palette for the selected appearance and keeps the
existing workspace colors.

The `Library` subfolder holds custom files named `<id>.json` and
[settings.json](settings.schema.json). Use **Reload Themes** after external edits.
Each appearance has a `reader` and a `code` ID. Exported settings also capture
the current appearance mode and workspace colors. Applying settings restores
the mode and four references. Select **Include workspace colors for Light and
Dark** to replace the local palettes too. Earlier settings without `paper` and
`inset` still load and use the legacy tab and toolbar defaults.

**Legacy Folio Format…** exports the saved pair for older versions. They share
a background for table headings and code blocks and a single code font.
Independent block colors, source fonts and IDs cannot all be represented.
Use the individual exports to keep these choices.
