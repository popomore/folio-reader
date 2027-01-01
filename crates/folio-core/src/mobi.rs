//! Read the classic text stream of an unencrypted Mobipocket book.
//! Format references: https://wiki.mobileread.com/wiki/MOBI and /wiki/PalmDOC.
use crate::{Error, Preview, document};
use std::io::{Read, Seek, SeekFrom};

const INVALID: Error = Error::Mobi("This MOBI book is damaged or incomplete.");
const PROTECTED: Error = Error::Mobi("Encrypted or DRM-protected MOBI books are not supported.");
const MAX_FILE: u64 = 128 * 1024 * 1024;
const MAX_RECORD: usize = 1024 * 1024;

fn word(data: &[u8], offset: usize) -> u16 {
    u16::from_be_bytes([data[offset], data[offset + 1]])
}

fn long(data: &[u8], offset: usize) -> u32 {
    u32::from(word(data, offset)) << 16 | u32::from(word(data, offset + 2))
}

pub(super) fn preview(mut file: impl Read + Seek) -> Result<Preview, Error> {
    let size = file.seek(SeekFrom::End(0))?;
    if size > MAX_FILE {
        return Err(Error::TooLarge);
    }
    if size < 78 {
        return Err(INVALID);
    }
    file.rewind()?;
    let mut pdb = [0; 78];
    file.read_exact(&mut pdb)?;
    let count = usize::from(word(&pdb, 76));
    if &pdb[60..68] != b"BOOKMOBI" || count < 2 || long(&pdb, 72) != 0 {
        return Err(INVALID);
    }

    // Validate the directory before seeking. Never load the image or index records.
    let mut directory = vec![0; count * 8];
    file.read_exact(&mut directory)?;
    let mut offsets: Vec<_> = directory
        .as_chunks::<8>()
        .0
        .iter()
        .map(|row| long(row, 0) as usize)
        .collect();
    offsets.push(size as usize);
    if offsets[0] < 78 + directory.len() || offsets.windows(2).any(|pair| pair[0] >= pair[1]) {
        return Err(INVALID);
    }
    let header_size = offsets[1] - offsets[0];
    if header_size < 40 {
        return Err(INVALID);
    }
    file.seek(SeekFrom::Start(offsets[0] as u64))?;
    let mut header = vec![0; header_size.min(244)];
    file.read_exact(&mut header)?;
    let mobi_len = long(&header, 20) as usize;
    if &header[16..20] != b"MOBI" || !(24..=header_size - 16).contains(&mobi_len) {
        return Err(INVALID);
    }
    if word(&header, 12) != 0
        || (mobi_len >= 164
            && [168, 172, 176]
                .iter()
                .any(|&offset| !matches!(long(&header, offset), 0 | u32::MAX)))
    {
        return Err(PROTECTED);
    }
    let compression = word(&header, 0);
    let version = long(&header, 36);
    if version >= 8 {
        return Err(Error::Mobi("Kindle Format 8 books are not supported."));
    }
    if !matches!(compression, 1 | 2) {
        return Err(Error::Mobi(
            "This MOBI compression method is not supported.",
        ));
    }
    let encoding = long(&header, 28);
    if !matches!(encoding, 65001 | 1252) {
        return Err(Error::Mobi("This MOBI text encoding is not supported."));
    }
    let length = long(&header, 4) as usize;
    let records = usize::from(word(&header, 8));
    let block = usize::from(word(&header, 10));
    if length > document::MAX_TEXT_BYTES as usize {
        return Err(Error::TooLarge);
    }
    if length == 0 || records == 0 || records >= count || block == 0 || length > records * block {
        return Err(INVALID);
    }
    let flags = if version >= 5 && mobi_len >= 228 {
        word(&header, 242)
    } else {
        0
    };
    let mut text = Vec::with_capacity(length);
    file.seek(SeekFrom::Start(offsets[1] as u64))?;
    let mut data = Vec::new();
    for pair in offsets[1..=records + 1].windows(2) {
        let bytes = pair[1] - pair[0];
        if bytes > MAX_RECORD {
            return Err(Error::TooLarge);
        }
        data.resize(bytes, 0);
        file.read_exact(&mut data)?;
        let payload = strip_trailers(&data, flags)?;
        let limit = (length - text.len()).min(block);
        if compression == 2 {
            palm_doc(payload, &mut text, limit)?;
        } else if payload.len() <= limit {
            text.extend_from_slice(payload);
        } else {
            return Err(INVALID);
        }
    }
    if text.len() != length || text.contains(&0) {
        return Err(INVALID);
    }
    let source = if encoding == 1252 {
        text.into_iter().map(windows_1252).collect()
    } else {
        String::from_utf8(text).map_err(|_| Error::Encoding)?
    };
    if source.len() > document::MAX_TEXT_BYTES as usize {
        return Err(Error::TooLarge);
    }
    // Book links and images refer to internal records, never files next to the book.
    let html = document::html_sanitizer()
        .rm_tags(["a", "img", "area"])
        .rm_generic_attributes(["class"])
        .clean(source.trim_start_matches('\u{feff}'))
        .to_string();
    Ok(Preview {
        html,
        headings: Vec::new(),
    })
}

fn strip_trailers(mut record: &[u8], flags: u16) -> Result<&[u8], Error> {
    // Each index trailer ends in its own backwards-readable, inclusive size.
    for _ in 0..(flags >> 1).count_ones() {
        let mut length = 0;
        let mut tail = record.iter().rev().take(4);
        for shift in [0, 7, 14, 21] {
            let byte = *tail.next().ok_or(INVALID)?;
            length |= usize::from(byte & 0x7f) << shift;
            if byte & 0x80 != 0 {
                if length <= shift / 7 || length > record.len() {
                    return Err(INVALID);
                }
                record = &record[..record.len() - length];
                break;
            }
            if shift == 21 {
                return Err(INVALID);
            }
        }
    }
    if flags & 1 != 0 {
        let overlap = usize::from(record.last().ok_or(INVALID)? & 3) + 1;
        record = &record[..record.len().checked_sub(overlap).ok_or(INVALID)?];
    }
    Ok(record)
}

fn palm_doc(mut bytes: &[u8], output: &mut Vec<u8>, limit: usize) -> Result<(), Error> {
    // Back-references may overlap, but cannot cross a text record boundary.
    let start = output.len();
    while let Some((&byte, tail)) = bytes.split_first() {
        bytes = tail;
        match byte {
            1..=8 => {
                let (literals, rest) = bytes.split_at_checked(usize::from(byte)).ok_or(INVALID)?;
                output.extend_from_slice(literals);
                bytes = rest;
            }
            0x80..=0xbf => {
                let (&next, rest) = bytes.split_first().ok_or(INVALID)?;
                bytes = rest;
                let pair = usize::from(u16::from_be_bytes([byte & 0x3f, next]));
                let distance = pair >> 3;
                if distance == 0 || distance > output.len() - start {
                    return Err(INVALID);
                }
                for _ in 0..(pair & 7) + 3 {
                    output.push(output[output.len() - distance]);
                }
            }
            0xc0..=0xff => output.extend_from_slice(&[b' ', byte ^ 0x80]),
            _ => output.push(byte),
        }
        if output.len() - start > limit {
            return Err(INVALID);
        }
    }
    Ok(())
}

fn windows_1252(byte: u8) -> char {
    const EXTENDED: [char; 32] = [
        '€', '�', '‚', 'ƒ', '„', '…', '†', '‡', 'ˆ', '‰', 'Š', '‹', 'Œ', '�', 'Ž', '�', '�', '‘',
        '’', '“', '”', '•', '–', '—', '˜', '™', 'š', '›', 'œ', '�', 'ž', 'Ÿ',
    ];
    match byte {
        0x80..=0x9f => EXTENDED[(byte - 0x80) as usize],
        _ => char::from(byte),
    }
}
