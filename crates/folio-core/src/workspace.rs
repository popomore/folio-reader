use crate::{Document, Error, FileKind, Revision, document};
use serde::Serialize;
use std::{
    fs,
    io::{Read, Seek, SeekFrom, Write},
    path::{Component, Path, PathBuf},
    sync::Mutex,
};

const MAX_TEXT_BYTES: u64 = 8 * 1024 * 1024;
const MAX_ENTRIES: usize = 5_000;
static WRITE_LOCK: Mutex<()> = Mutex::new(());

#[derive(Debug, Clone)]
pub struct Workspace {
    root: PathBuf,
}

#[derive(Debug, Serialize)]
pub struct Entry {
    pub name: String,
    pub path: String,
    pub directory: bool,
    pub kind: Option<FileKind>,
}

impl Workspace {
    pub fn open(root: impl AsRef<Path>) -> Result<Self, Error> {
        let root = root.as_ref().canonicalize()?;
        if !root.is_dir() {
            return Err(Error::InvalidPath);
        }
        Ok(Self { root })
    }

    pub fn root(&self) -> &Path {
        &self.root
    }

    /// Resolve an existing relative path inside this workspace. Symlinks are
    /// allowed to resolve inside the workspace, but are never writable aliases.
    pub fn resolve(&self, path: impl AsRef<Path>) -> Result<PathBuf, Error> {
        let path = path.as_ref();
        if path
            .components()
            .any(|part| !matches!(part, Component::Normal(_)))
        {
            return Err(Error::OutsideWorkspace);
        }
        if path
            .components()
            .any(|part| part.as_os_str().eq_ignore_ascii_case(".git"))
        {
            return Err(Error::OutsideWorkspace);
        }
        let resolved = self.root.join(path).canonicalize()?;
        if !resolved.starts_with(&self.root) {
            return Err(Error::OutsideWorkspace);
        }
        if resolved.strip_prefix(&self.root).is_ok_and(|path| {
            path.components()
                .any(|part| part.as_os_str().eq_ignore_ascii_case(".git"))
        }) {
            return Err(Error::OutsideWorkspace);
        }
        Ok(resolved)
    }

    /// List one directory. Hidden files are excluded. Excessive collections
    /// return an error so a host never presents a silently truncated directory.
    pub fn list(&self, path: impl AsRef<Path>) -> Result<Vec<Entry>, Error> {
        let folder = self.resolve(path)?;
        let mut entries = Vec::new();
        for entry in fs::read_dir(folder)? {
            let entry = entry?;
            let name = entry.file_name();
            let Some(name) = name.to_str().filter(|name| !name.starts_with('.')) else {
                continue;
            };
            let file_type = entry.file_type()?;
            if !file_type.is_dir() && !file_type.is_file() {
                continue;
            }
            if entries.len() == MAX_ENTRIES {
                return Err(Error::TooLarge);
            }
            let path = entry.path();
            let relative = path
                .strip_prefix(&self.root)
                .map_err(|_| Error::OutsideWorkspace)?;
            entries.push(Entry {
                name: name.to_owned(),
                path: relative.to_str().ok_or(Error::InvalidPath)?.to_owned(),
                directory: file_type.is_dir(),
                kind: file_type.is_file().then(|| FileKind::from_path(&path)),
            });
        }
        entries.sort_by_cached_key(|entry| (!entry.directory, entry.name.to_lowercase()));
        Ok(entries)
    }

    pub fn read(&self, path: impl AsRef<Path>) -> Result<Document, Error> {
        let path = path.as_ref();
        let resolved = self.resolve(path)?;
        let metadata = resolved.metadata()?;
        if !metadata.is_file() {
            return Err(Error::InvalidPath);
        }
        let kind = FileKind::from_path(&resolved);
        let mut document = Document::new(kind, metadata.len());
        if kind.has_text() {
            let file = fs::File::open(&resolved)?;
            if is_transport_stream(&resolved, &file)? {
                return Ok(Document::new(FileKind::Video, metadata.len()));
            }
            let bytes = read_file(&file)?;
            document.load_text(&bytes, &resolved)?;
            if kind.editable() && resolved == self.root.join(path) {
                document.revision = Some(Revision::of(&bytes));
            }
        }
        Ok(document)
    }

    /// Atomically replace an editable file after checking the revision observed
    /// at read time. On Unix, a file lock also coordinates concurrent saves
    /// through this library in separate processes.
    /// Filesystem metadata does not contribute to the content revision.
    pub fn save(
        &self,
        path: impl AsRef<Path>,
        expected: &Revision,
        source: &str,
    ) -> Result<Revision, Error> {
        let _guard = WRITE_LOCK
            .lock()
            .unwrap_or_else(|poison| poison.into_inner());
        let path = path.as_ref();
        let target = self.resolve(path)?;
        if target != self.root.join(path) || !FileKind::from_path(&target).editable() {
            return Err(Error::ReadOnly);
        }
        if !target.is_file() {
            return Err(Error::InvalidPath);
        }
        let original_file = fs::OpenOptions::new()
            .read(true)
            .write(true)
            .open(&target)?;
        #[cfg(unix)]
        {
            use std::os::unix::fs::MetadataExt;

            // Another process can replace the path while this descriptor still
            // refers to the old file. Check identity after acquiring the lock.
            match original_file.try_lock() {
                Ok(()) => {}
                Err(std::fs::TryLockError::WouldBlock) => return Err(Error::Conflict),
                Err(std::fs::TryLockError::Error(error)) => return Err(error.into()),
            }
            let locked = original_file.metadata()?;
            let current = target.metadata()?;
            if (locked.dev(), locked.ino()) != (current.dev(), current.ino()) {
                return Err(Error::Conflict);
            }
        }
        if is_transport_stream(&target, &original_file)? {
            return Err(Error::ReadOnly);
        }
        let original = read_file(&original_file)?;
        if Revision::of(&original) != *expected {
            return Err(Error::Conflict);
        }
        let (previous, bom) = document::decode_text(&original)?;
        let newline = if previous.contains("\r\n") && !previous.replace("\r\n", "").contains('\n') {
            source.replace("\r\n", "\n").replace('\n', "\r\n")
        } else {
            source.to_owned()
        };
        let mut bytes = Vec::new();
        if bom {
            bytes.extend_from_slice(b"\xEF\xBB\xBF");
        }
        bytes.extend_from_slice(newline.as_bytes());
        if bytes.len() as u64 > MAX_TEXT_BYTES {
            return Err(Error::TooLarge);
        }
        if bytes == original {
            return Ok(expected.clone());
        }
        let parent = target.parent().ok_or(Error::InvalidPath)?;
        let mut file = tempfile::NamedTempFile::new_in(parent)?;
        file.write_all(&bytes)?;
        preserve_metadata(&original_file, file.as_file())?;
        file.as_file().sync_all()?;
        if self.resolve(path)? != target || read_text_bytes(&target)? != original {
            return Err(Error::Conflict);
        }
        file.persist(target).map_err(|failure| failure.error)?;
        Ok(Revision::of(&bytes))
    }
}

fn is_transport_stream(path: &Path, mut file: &fs::File) -> Result<bool, Error> {
    if !path
        .extension()
        .is_some_and(|extension| extension.eq_ignore_ascii_case("ts"))
    {
        return Ok(false);
    }
    const PACKET_BYTES: usize = 188;
    const PROBE_BYTES: usize = 2 * PACKET_BYTES + 5;
    let mut header = Vec::with_capacity(PROBE_BYTES);
    file.take(PROBE_BYTES as u64).read_to_end(&mut header)?;
    // Check three packet headers. Text can contain the same sync bytes,
    // and a transport stream can start with text payload bytes.
    let transport = header.len() == PROBE_BYTES
        && header.chunks(PACKET_BYTES).all(|packet| {
            packet[0] == 0x47
                && match (packet[3] >> 4) & 0b11 {
                    0b01 => true,
                    0b10 => packet[4] == 183,
                    0b11 => packet[4] <= 182,
                    _ => false,
                }
        });
    if !transport {
        file.seek(SeekFrom::Start(0))?;
    }
    Ok(transport)
}

fn read_text_bytes(path: &Path) -> Result<Vec<u8>, Error> {
    read_file(&fs::File::open(path)?)
}

fn read_file(file: &fs::File) -> Result<Vec<u8>, Error> {
    if !file.metadata()?.is_file() {
        return Err(Error::InvalidPath);
    }
    let mut bytes = Vec::new();
    file.take(MAX_TEXT_BYTES + 1).read_to_end(&mut bytes)?;
    if bytes.len() as u64 > MAX_TEXT_BYTES {
        return Err(Error::TooLarge);
    }
    Ok(bytes)
}

fn preserve_metadata(source: &fs::File, target: &fs::File) -> std::io::Result<()> {
    #[cfg(target_os = "macos")]
    {
        use std::os::fd::AsRawFd;
        use std::os::unix::fs::MetadataExt;
        let source_metadata = source.metadata()?;
        let target_metadata = target.metadata()?;
        // Avoid changing the original owner and group during replacement.
        if (source_metadata.uid(), source_metadata.gid())
            != (target_metadata.uid(), target_metadata.gid())
        {
            // SAFETY: both file descriptors remain open for the duration of these calls.
            let result = unsafe {
                libc::fchown(
                    target.as_raw_fd(),
                    source_metadata.uid(),
                    source_metadata.gid(),
                )
            };
            if result != 0 {
                return Err(std::io::Error::last_os_error());
            }
        }
        // SAFETY: copy documented metadata only, between two live descriptors.
        let result = unsafe {
            libc::fcopyfile(
                source.as_raw_fd(),
                target.as_raw_fd(),
                std::ptr::null_mut(),
                libc::COPYFILE_ACL | libc::COPYFILE_XATTR,
            )
        };
        if result != 0 {
            return Err(std::io::Error::last_os_error());
        }
    }
    target.set_permissions(source.metadata()?.permissions())
}
