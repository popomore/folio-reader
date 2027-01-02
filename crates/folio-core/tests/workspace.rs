use folio_core::{
    Error, FileKind, Workspace, read_plaintext_preview, render_markdown, sanitize_html,
};
use std::{fs, path::Path};
use tempfile::tempdir;

#[test]
fn rich_preview_is_readable_and_escapes_author_html() {
    let preview = render_markdown(
        "# 中文 标题\n\n# 中文 标题\n\n- [x] Checked\n\n![test](image.png)\n\n<iframe src=\"x\"></iframe>",
    );
    assert_eq!(preview.headings[0].id, "中文-标题");
    assert_eq!(preview.headings[1].id, "中文-标题-1");
    assert!(preview.html.contains("disabled"));
    assert!(preview.html.contains("checked"));
    assert!(preview.html.contains("image.png"));
    assert!(!preview.html.contains("<iframe"));
    let html = sanitize_html(
        "<head><title>Metadata title</title></head><p onclick='doBad()'>text</p><script>bad()</script><a href='javascript:bad()'>link</a>",
    );
    for removed in ["onclick", "script", "bad()", "Metadata title"] {
        assert!(!html.contains(removed));
    }
}

#[test]
fn html_edits_preserve_source_and_keep_the_fragment_inert() -> Result<(), Error> {
    let root = tempdir()?;
    let workspace = Workspace::open(root.path())?;
    let source = "<html><head><link rel='stylesheet' href='theme.css'></head>\r\n<body onload='run()'><script>run()</script><h1>Original</h1></body></html>";
    for name in ["index.html", "page.HTM", "chapter.xhtml", "page.xht"] {
        let file = root.path().join(name);
        fs::write(&file, format!("\u{feff}{source}"))?;
        let document = workspace.read(name)?;
        assert_eq!(document.kind, FileKind::Html);
        assert_eq!(document.source.as_deref(), Some(source));
        let fragment = document.preview.unwrap().html;
        assert!(fragment.contains("Original"));
        assert!(!fragment.contains("run()") && !fragment.contains("<link"));
        let revision = document.revision.unwrap();
        assert!(matches!(
            workspace.save(name, &revision, "<p>A\0B</p>"),
            Err(Error::Encoding)
        ));
        assert_eq!(workspace.read(name)?.source.as_deref(), Some(source));
        let changed = source.replace("Original", "Edited");
        workspace.save(name, &revision, &changed.replace("\r\n", "\n"))?;
        assert_eq!(fs::read_to_string(&file)?, format!("\u{feff}{changed}"));
        assert!(matches!(
            workspace.save(name, &revision, "stale"),
            Err(Error::Conflict)
        ));
    }
    Ok(())
}

#[test]
fn save_preserves_text_format_and_detects_conflicts() -> Result<(), Error> {
    let root = tempdir()?;
    let file = root.path().join("note.md");
    fs::write(&file, b"\xef\xbb\xbf# Note\r\nOriginal\r\n")?;
    let workspace = Workspace::open(root.path())?;
    let original = workspace.read("note.md")?.revision.unwrap();
    let updated = workspace.save("note.md", &original, "# Change\nUpdated\n")?;
    assert_eq!(fs::read(&file)?, b"\xef\xbb\xbf# Change\r\nUpdated\r\n");
    fs::write(&file, b"Changed elsewhere")?;
    assert!(matches!(
        workspace.save("note.md", &updated, "draft"),
        Err(Error::Conflict)
    ));
    assert_eq!(fs::read(file)?, b"Changed elsewhere");
    Ok(())
}

#[cfg(unix)]
#[test]
fn save_conflicts_with_a_locked_file() -> Result<(), Error> {
    let root = tempdir()?;
    let path = root.path().join("note.md");
    fs::write(&path, "# Original")?;
    let workspace = Workspace::open(root.path())?;
    let revision = workspace.read("note.md")?.revision.unwrap();
    let writer = fs::OpenOptions::new().read(true).write(true).open(&path)?;
    writer.lock()?;
    assert!(matches!(
        workspace.save("note.md", &revision, "# Draft"),
        Err(Error::Conflict)
    ));
    assert_eq!(fs::read_to_string(&path)?, "# Original");
    // A concurrently spawned child can briefly inherit the descriptor on Unix.
    writer.unlock()?;
    workspace.save("note.md", &revision, "# Draft")?;
    assert_eq!(fs::read_to_string(path)?, "# Draft");
    Ok(())
}

#[test]
fn hides_only_sibling_markdown_companion_directories() -> Result<(), Error> {
    let root = tempdir()?;
    let workspace = Workspace::open(root.path())?;
    let notes = root.path().join("notes");
    fs::create_dir(&notes)?;
    for name in [
        "Field.notes.assets",
        "草稿.assets",
        "Photo.assets",
        "Orphan.assets",
    ] {
        fs::create_dir(notes.join(name))?;
    }
    fs::write(
        notes.join("Field.notes.MD"),
        "![Pic](Field.notes.assets/a.png)",
    )?;
    fs::write(notes.join("Field.notes.assets/a.png"), b"picture")?;
    for name in ["草稿.markdown", "Photo.txt", "Index.mkd", "Index.assets"] {
        fs::write(notes.join(name), "text")?;
    }
    fs::write(root.path().join("Orphan.md"), "different directory")?;
    let entries = workspace.list("notes")?;
    let names: Vec<_> = entries.iter().map(|entry| entry.name.as_str()).collect();
    assert_eq!(
        names,
        [
            "Orphan.assets",
            "Photo.assets",
            "Field.notes.MD",
            "Index.assets",
            "Index.mkd",
            "Photo.txt",
            "草稿.markdown"
        ]
    );
    assert_eq!(
        fs::read(workspace.resolve("notes/Field.notes.assets/a.png")?)?,
        b"picture"
    );
    fs::remove_file(notes.join("Field.notes.MD"))?;
    assert!(
        workspace
            .list("notes")?
            .iter()
            .any(|entry| entry.name == "Field.notes.assets")
    );
    Ok(())
}

#[test]
fn file_selection_respects_scope_and_format() -> Result<(), Error> {
    let root = tempdir()?;
    let workspace = Workspace::open(root.path())?;
    fs::create_dir(root.path().join("notes"))?;
    fs::write(
        root.path().join("sample.csv"),
        "Title,Value\n\"Name\twith tab\",<script>",
    )?;
    fs::write(root.path().join(".hidden"), "Invisible")?;
    let entries = workspace.list("")?;
    assert_eq!(entries.len(), 2);
    assert!(entries[0].directory);
    let table = workspace.read("sample.csv")?;
    assert_eq!(table.kind, FileKind::Table);
    assert!(table.preview.unwrap().html.contains("&lt;script&gt;"));
    assert!(table.revision.is_none());
    assert!(matches!(
        workspace.read("../outside.md"),
        Err(Error::OutsideWorkspace)
    ));
    assert!(matches!(
        workspace.read(Path::new("/etc/hosts")),
        Err(Error::OutsideWorkspace)
    ));
    #[cfg(unix)]
    {
        std::os::unix::fs::symlink("/etc/hosts", root.path().join("external"))?;
        assert!(matches!(
            workspace.read("external"),
            Err(Error::OutsideWorkspace)
        ));
    }
    Ok(())
}

#[test]
fn svg_files_are_read_only_images() -> Result<(), Error> {
    let root = tempdir()?;
    let svg = br#"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1 1"><rect width="1" height="1"/></svg>"#;
    fs::write(root.path().join("diagram.SVG"), svg)?;
    let document = Workspace::open(root.path())?.read("diagram.SVG")?;
    assert_eq!(document.kind, FileKind::Image);
    assert_eq!(document.bytes, svg.len() as u64);
    assert!(document.source.is_none() && document.revision.is_none() && document.preview.is_none());
    Ok(())
}

#[test]
fn models_are_read_only_even_when_the_format_is_text() -> Result<(), Error> {
    let root = tempdir()?;
    let workspace = Workspace::open(root.path())?;
    for name in [
        "part.STL",
        "part.obj",
        "scan.ply",
        "scene.gltf",
        "scene.glb",
        "print.3MF",
    ] {
        fs::write(root.path().join(name), b"model fixture\0")?;
        let document = workspace.read(name)?;
        assert_eq!(document.kind, FileKind::Model, "{name}");
        assert!(!document.kind.editable());
        assert_eq!(document.bytes, 14);
        assert!(
            document.source.is_none() && document.revision.is_none() && document.preview.is_none()
        );
    }
    assert!(
        workspace
            .list("")?
            .iter()
            .all(|entry| entry.kind == Some(FileKind::Model))
    );
    Ok(())
}

#[test]
fn archives_are_read_only_and_models_keep_their_preview_kind() -> Result<(), Error> {
    let root = tempdir()?;
    let workspace = Workspace::open(root.path())?;
    for name in [
        "notes.ZIP",
        "files.tar",
        "files.tar.gz",
        "files.tgz",
        "files.tar.bz2",
        "files.tbz",
        "files.tbz2",
        "files.tar.xz",
        "files.txz",
        "files.7z",
        "files.rar",
        "note.md.gz",
        "note.md.bz2",
        "note.md.xz",
    ] {
        fs::write(root.path().join(name), b"archive fixture\0")?;
        let document = workspace.read(name)?;
        assert_eq!(document.kind, FileKind::Archive, "{name}");
        assert!(!document.kind.editable());
        assert_eq!(document.bytes, 16);
        assert!(
            document.source.is_none() && document.revision.is_none() && document.preview.is_none()
        );
    }
    assert!(
        workspace
            .list("")?
            .iter()
            .all(|entry| entry.kind == Some(FileKind::Archive))
    );
    assert_eq!(
        FileKind::from_path(Path::new("project.gcode.3mf")),
        FileKind::Model
    );
    Ok(())
}

#[test]
fn ebooks_are_read_only_and_xhtml_is_sanitized() -> Result<(), Error> {
    let root = tempdir()?;
    fs::write(root.path().join("book.EPUB"), b"EPUB fixture\0")?;
    fs::write(
        root.path().join("chapter.xhtml"),
        "<h1 id=\"chapter\">Chapter</h1><script>evil()</script>",
    )?;
    let workspace = Workspace::open(root.path())?;
    let book = workspace.read("book.EPUB")?;
    assert_eq!(book.kind, FileKind::Ebook);
    assert!(!book.kind.editable());
    assert!(book.source.is_none() && book.revision.is_none() && book.preview.is_none());
    assert!(
        workspace
            .list("")?
            .iter()
            .any(|entry| entry.kind == Some(FileKind::Ebook))
    );
    let chapter = workspace.read("chapter.xhtml")?;
    assert_eq!(chapter.kind, FileKind::Html);
    let html = chapter.preview.unwrap().html;
    assert!(html.contains("Chapter") && html.contains("chapter"));
    assert!(!html.contains("script") && !html.contains("evil"));
    Ok(())
}

#[cfg(feature = "git")]
#[test]
fn file_history_and_staged_and_unstaged_patches() -> Result<(), Error> {
    let root = tempdir()?;
    let repo = git2::Repository::init(root.path())?;
    let file = root.path().join("name [with brackets].md");
    fs::write(&file, "# Original\n")?;
    let path = Path::new("name [with brackets].md");
    let mut index = repo.index()?;
    index.add_path(path)?;
    index.write()?;
    let tree = repo.find_tree(index.write_tree()?)?;
    let sig = git2::Signature::now("Folio QA", "local@example.invalid")?;
    let commit = repo.commit(Some("HEAD"), &sig, &sig, "Initial note", &tree, &[])?;
    fs::write(&file, "# Staged\n")?;
    index.add_path(path)?;
    index.write()?;
    fs::write(file, "# Working tree\n")?;
    let workspace = Workspace::open(root.path())?;
    let history = workspace.git_file(path)?.unwrap();
    assert_eq!(history.staged.as_deref(), Some("Modified"));
    assert_eq!(history.unstaged.as_deref(), Some("Modified"));
    assert_eq!(history.commits[0].id, commit.to_string());
    let patch = workspace.git_patch(path, None)?.unwrap();
    assert!(patch.text.contains("+# Staged"));
    assert!(patch.text.contains("+# Working tree"));
    let patch = workspace
        .git_patch(path, Some(&commit.to_string()))?
        .unwrap();
    assert!(patch.text.contains("+# Original"));
    Ok(())
}

#[cfg(target_os = "macos")]
#[test]
fn save_keeps_macos_extended_attributes() -> Result<(), Error> {
    use std::process::Command;
    let root = tempdir()?;
    let file = root.path().join("note.md");
    fs::write(&file, "# Original")?;
    let attr = "org.popomore.folio.test";
    assert!(
        Command::new("/usr/bin/xattr")
            .args(["-w", attr, "keep-me"])
            .arg(&file)
            .status()?
            .success()
    );
    let workspace = Workspace::open(root.path())?;
    workspace.save(
        "note.md",
        &workspace.read("note.md")?.revision.unwrap(),
        "# Revised",
    )?;
    let output = Command::new("/usr/bin/xattr")
        .args(["-p", attr])
        .arg(&file)
        .output()?;
    assert!(output.status.success());
    assert_eq!(String::from_utf8_lossy(&output.stdout).trim(), "keep-me");
    Ok(())
}

#[cfg(feature = "git")]
#[test]
fn git_changes_are_scoped_and_show_removed_file_patches() -> Result<(), Error> {
    let root = tempdir()?;
    let repo = git2::Repository::init(root.path())?;
    fs::create_dir(root.path().join("project"))?;
    fs::write(root.path().join("project/deleted.md"), "Previous content\n")?;
    fs::write(root.path().join("outside.md"), "Outside the workspace\n")?;
    let workspace = Workspace::open(root.path().join("project"))?;
    let initial = workspace.git_changes("")?.unwrap();
    assert_eq!(initial.total, 1);
    assert_eq!(initial.changes[0].unstaged.as_deref(), Some("Untracked"));

    let mut index = repo.index()?;
    let path = Path::new("project/deleted.md");
    index.add_path(path)?;
    index.write()?;
    let tree = repo.find_tree(index.write_tree()?)?;
    let sig = git2::Signature::now("Folio QA", "local@example.invalid")?;
    let id = repo.commit(Some("HEAD"), &sig, &sig, "Initial note", &tree, &[])?;
    fs::remove_file(root.path().join(path))?;

    let changes = workspace.git_changes("deleted.md")?.unwrap();
    assert_eq!(changes.total, 1);
    assert_eq!(changes.changes[0].path, "deleted.md");
    assert_eq!(changes.changes[0].unstaged.as_deref(), Some("Deleted"));
    assert!(
        workspace
            .git_patch("deleted.md", None)?
            .unwrap()
            .text
            .contains("-Previous content")
    );
    assert_eq!(
        workspace.git_file("deleted.md")?.unwrap().commits[0].id,
        id.to_string()
    );
    assert!(matches!(
        workspace.git_patch("../outside.md", None),
        Err(Error::OutsideWorkspace)
    ));
    Ok(())
}

#[test]
fn unsupported_extensions_preview_plaintext_read_only_and_reject_binary() -> Result<(), Error> {
    let root = tempdir()?;
    let workspace = Workspace::open(root.path())?;

    let plain_path = root.path().join("notes.unknown-ext");
    fs::write(
        &plain_path,
        b"\xef\xbb\xbfHello <world>\t\x0c\x1b[32mok\x1b[0m\r\n",
    )?;
    let empty_path = root.path().join("empty.unknown-ext");
    fs::write(&empty_path, b"")?;
    let script_path = root.path().join("run-tool");
    fs::write(&script_path, "#!/usr/bin/env bash\necho hi\n")?;

    // Multibyte UTF-8 character ("中", 3 bytes) split across the 8 KiB sniff boundary.
    let mut split_utf8 = vec![b'a'; 8191];
    split_utf8.extend_from_slice("中文边界测试\n".as_bytes());
    let split_path = root.path().join("boundary.unknown-ext");
    fs::write(&split_path, &split_utf8)?;

    // Directory listing stays path-only without sniffing contents.
    let entries = workspace.list("")?;
    assert!(
        entries
            .iter()
            .all(|entry| entry.kind == Some(FileKind::Other))
    );

    let plain = workspace.read("notes.unknown-ext")?;
    assert_eq!(plain.kind, FileKind::Text);
    assert!(plain.source.is_none());
    assert!(plain.revision.is_none());
    let html = plain.preview.unwrap().html;
    assert!(html.contains("&lt;world&gt;"));
    assert!(!html.contains('\u{feff}'));
    assert_eq!(FileKind::detect(&plain_path)?, FileKind::Text);
    assert!(
        read_plaintext_preview(&plain_path, 1024)?
            .unwrap()
            .html
            .contains("Hello &lt;world&gt;")
    );

    // Fallback plaintext files remain read-only on save.
    let known = root.path().join("editable.md");
    fs::write(&known, "base")?;
    let revision = workspace.read("editable.md")?.revision.unwrap();
    assert!(matches!(
        workspace.save("notes.unknown-ext", &revision, "edited"),
        Err(Error::ReadOnly)
    ));

    let empty = workspace.read("empty.unknown-ext")?;
    assert_eq!(empty.kind, FileKind::Text);
    assert_eq!(empty.bytes, 0);
    assert!(empty.source.is_none() && empty.revision.is_none());
    assert_eq!(empty.preview.unwrap().html, "<pre class=\"plain\"></pre>");
    assert_eq!(FileKind::detect(&empty_path)?, FileKind::Text);
    assert_eq!(
        read_plaintext_preview(&empty_path, 1024)?.unwrap().html,
        "<pre class=\"plain\"></pre>"
    );

    let script = workspace.read("run-tool")?;
    assert_eq!(script.kind, FileKind::Text);
    assert!(script.source.is_none() && script.revision.is_none());
    assert!(script.preview.unwrap().html.contains("echo hi"));
    assert_eq!(FileKind::detect(&script_path)?, FileKind::Text);

    let boundary = workspace.read("boundary.unknown-ext")?;
    assert_eq!(boundary.kind, FileKind::Text);
    assert!(boundary.preview.unwrap().html.contains("中文边界测试"));
    assert_eq!(FileKind::detect(&split_path)?, FileKind::Text);

    let mut late_binary = vec![b'a'; 9000];
    late_binary.push(0x00);
    late_binary.extend_from_slice(b"tail");
    let binary_cases: [(&str, &[u8]); 7] = [
        ("nul.unknown-ext", b"hello\0world"),
        ("invalid-utf8.unknown-ext", b"\xff\xfehello"),
        ("utf16.unknown-ext", b"\xff\xfeH\x00i\x00"),
        ("c0-control.unknown-ext", b"\x01\x02\x03\x04"),
        ("bell.unknown-ext", b"abc\x07def"),
        ("elf.unknown-ext", b"\x7fELF"),
        ("incomplete-eof.unknown-ext", b"hello\xe4\xb8"),
    ];
    for (name, bytes) in binary_cases {
        let path = root.path().join(name);
        fs::write(&path, bytes)?;
        let document = workspace.read(name)?;
        assert_eq!(document.kind, FileKind::Other, "{name}");
        assert!(
            document.preview.is_none() && document.source.is_none(),
            "{name}"
        );
        assert_eq!(FileKind::detect(&path)?, FileKind::Other, "{name}");
        assert!(read_plaintext_preview(&path, 1024)?.is_none(), "{name}");
    }

    let late_path = root.path().join("late-binary.unknown-ext");
    fs::write(&late_path, &late_binary)?;
    let late = workspace.read("late-binary.unknown-ext")?;
    assert_eq!(late.kind, FileKind::Other);
    assert!(late.preview.is_none());
    assert_eq!(FileKind::detect(&late_path)?, FileKind::Other);
    assert!(read_plaintext_preview(&late_path, 16 * 1024)?.is_none());

    // Oversized binary files stay FileKind::Other instead of failing with TooLarge,
    // while oversized plaintext files report TooLarge on read and Text on detect.
    let large_binary_path = root.path().join("large-binary.unknown-ext");
    let mut large_binary = vec![0x00u8; 8 * 1024 * 1024 + 16];
    large_binary[..16].copy_from_slice(b"\x89PNG\r\n\x1a\n01234567");
    fs::write(&large_binary_path, &large_binary)?;
    let large_binary_doc = workspace.read("large-binary.unknown-ext")?;
    assert_eq!(large_binary_doc.kind, FileKind::Other);
    assert!(large_binary_doc.preview.is_none());
    assert_eq!(FileKind::detect(&large_binary_path)?, FileKind::Other);
    assert!(read_plaintext_preview(&large_binary_path, 16 * 1024)?.is_none());

    let late_large_binary_path = root.path().join("late-large-binary.unknown-ext");
    let mut late_large_binary = vec![b'a'; 8 * 1024 * 1024 + 16];
    late_large_binary[9000] = 0x00;
    fs::write(&late_large_binary_path, &late_large_binary)?;
    let late_large_doc = workspace.read("late-large-binary.unknown-ext")?;
    assert_eq!(late_large_doc.kind, FileKind::Other);
    assert_eq!(FileKind::detect(&late_large_binary_path)?, FileKind::Other);

    let large_text_path = root.path().join("large-text.unknown-ext");
    fs::write(&large_text_path, vec![b'x'; 8 * 1024 * 1024 + 1])?;
    assert!(matches!(
        workspace.read("large-text.unknown-ext"),
        Err(Error::TooLarge)
    ));
    assert_eq!(FileKind::detect(&large_text_path)?, FileKind::Text);
    assert!(matches!(
        read_plaintext_preview(&large_text_path, 16 * 1024),
        Err(Error::TooLarge)
    ));

    // Known extensions keep their path-based kind and directories return InvalidPath.
    let known_image = root.path().join("ascii.png");
    fs::write(&known_image, b"plain text inside png extension")?;
    assert_eq!(FileKind::detect(&known_image)?, FileKind::Image);
    assert!(matches!(
        FileKind::detect(root.path()),
        Err(Error::InvalidPath)
    ));
    assert!(matches!(
        read_plaintext_preview(root.path(), 1024),
        Err(Error::InvalidPath)
    ));
    Ok(())
}
