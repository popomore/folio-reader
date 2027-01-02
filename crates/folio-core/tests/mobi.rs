use folio_core::{Document, Error, FileKind, Workspace};
use std::fs;
use tempfile::tempdir;

// A minimal BOOKMOBI database with two text records and a non-text resource.
const HEADER: usize = 78 + 4 * 8 + 2;
fn book(records: [&[u8]; 2], length: u32, compression: u16) -> Vec<u8> {
    let mut data = vec![0; HEADER + 244];
    data[60..68].copy_from_slice(b"BOOKMOBI");
    data[76..78].copy_from_slice(&4_u16.to_be_bytes());
    data[78..82].copy_from_slice(&(HEADER as u32).to_be_bytes());
    let first = &mut data[HEADER..];
    first[..2].copy_from_slice(&compression.to_be_bytes());
    first[4..8].copy_from_slice(&length.to_be_bytes());
    first[8..10].copy_from_slice(&2_u16.to_be_bytes());
    first[10..12].copy_from_slice(&4096_u16.to_be_bytes());
    first[16..20].copy_from_slice(b"MOBI");
    for (at, value) in [
        (20, 228_u32),
        (24, 2),
        (28, 65001),
        (36, 6),
        (168, u32::MAX),
    ] {
        first[at..at + 4].copy_from_slice(&value.to_be_bytes());
    }
    for (at, record) in [(86, records[0]), (94, records[1]), (102, &b"resource"[..])] {
        let offset = data.len() as u32;
        data[at..at + 4].copy_from_slice(&offset.to_be_bytes());
        data.extend_from_slice(record);
    }
    data
}

fn read(data: &[u8]) -> Result<Document, Error> {
    let root = tempdir()?;
    fs::write(root.path().join("Book.MOBI"), data)?;
    Workspace::open(root.path())?.read("Book.MOBI")
}

#[test]
fn mobi_is_read_only_and_does_not_load_scripts_or_files_beside_the_book() {
    let first = "<html><h1>Harbor Lights</h1><p onclick='evil()'>灯塔</p>";
    let second = "<script>evil()</script><img src='other.png'><a href='private.md'>Link</a></html>";
    let file = book(
        [first.as_bytes(), second.as_bytes()],
        (first.len() + second.len()) as u32,
        1,
    );
    let doc = read(&file).unwrap();
    assert_eq!(doc.kind, FileKind::Ebook);
    assert_eq!(doc.bytes, file.len() as u64);
    assert!(!doc.kind.editable() && doc.source.is_none() && doc.revision.is_none());
    let html = doc.preview.unwrap().html;
    assert!(
        html.contains("<h1>Harbor Lights</h1>") && html.contains("灯塔") && html.contains("Link")
    );
    for omitted in [
        "evil",
        "onclick",
        "script",
        "other.png",
        "private.md",
        "resource",
    ] {
        assert!(!html.contains(omitted));
    }
}

#[test]
fn palmdoc_decodes_overlapping_copies_space_pairs_and_unicode_across_records() {
    // Distance 2, length 4. The UTF-8 character is split after the first byte.
    let first = b"ab\x80\x11\xc1\x01\xe7\x81\xaf\x02ab\x83xyz\x84";
    let second = b"\x02\x81\xaf\x00\x81\x81";
    let expected = "ababab A灯";
    let mut data = book([first, second], expected.len() as u32, 2);
    data[HEADER + 243] = 7;
    assert_eq!(read(&data).unwrap().preview.unwrap().html, expected);
}

#[test]
fn windows_1252_text_retains_punctuation_and_accents() {
    let mut data = book([b"\x93Caf\xe9", b"\x94 \x80"], 8, 1);
    data[HEADER + 28..HEADER + 32].copy_from_slice(&1252_u32.to_be_bytes());
    assert_eq!(read(&data).unwrap().preview.unwrap().html, "“Café” €");
}

#[test]
fn rejects_encryption_unsupported_formats_corruption_and_excessive_text() {
    let valid = book([b"first", b"last"], 9, 1);
    for (at, byte, message) in [
        (13, 2, "DRM"),
        (168, 4, "DRM"),
        (175, 1, "DRM"),
        (39, 8, "Kindle"),
        (1, 3, "compression"),
        (31, 0, "encoding"),
        (9, 4, "damaged"),
        (16, 0, "damaged"),
        (23, 1, "damaged"),
        (7, 7, "damaged"),
        (4, 1, "large"),
        (243, 4, "damaged"),
    ] {
        let mut data = valid.clone();
        data[HEADER + at] = byte;
        assert!(
            read(&data).unwrap_err().to_string().contains(message),
            "header offset {at}"
        );
    }
    for end in [0, 77, HEADER, HEADER + 20, valid.len() - 8] {
        assert!(read(&valid[..end]).is_err());
    }
    for at in [78, 86, 94, 102] {
        let mut data = valid.clone();
        data[at..at + 4].fill(0xff);
        assert!(read(&data).is_err());
    }
    for bad in [
        &b"\x80"[..],
        b"\x80\x00",
        b"\x80\x08",
        b"\x03x",
        b"\xc0\xc0\xc0",
    ] {
        assert!(read(&book([b"first", bad], 8, 2)).is_err());
    }
}
