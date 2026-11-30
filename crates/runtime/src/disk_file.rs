//! An install into a disk file on this computer instead of the device's own
//! storage (`install --disk`, orchard's `docs/live-root.md`). The install
//! system attaches the file over USB (`orchard-disk-usb` and
//! `orchard_usb::disk`) and installs onto it as onto its own storage; this
//! module names and makes the file and serves it while the install runs.
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc::Receiver;
use std::sync::{Arc, Mutex};
use std::time::Duration;

/// What to do when the disk file's name is taken.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Clash {
    /// Ask (the flow's `DiskExists`), and wait for the answer.
    Ask,
    /// Erase the one there and install onto a fresh one in its place.
    Replace,
    /// Make a second one beside it: `-2`, then `-3` …
    Another,
}

/// The disk file an install goes into.
#[derive(Debug, Clone)]
pub struct DiskFile {
    /// Where; None: `<distribution>-<board>.img` in the disks folder.
    pub file: Option<PathBuf>,
    pub clash: Clash,
    /// The answers to `DiskExists`, when `clash` is `Ask`.
    pub answers: Option<Arc<Mutex<Receiver<Clash>>>>,
}

/// Orchard's disks folder: the user's own data, so not in the cache.
pub fn folder() -> PathBuf {
    let home = std::env::var_os("HOME").map(PathBuf::from).unwrap_or_default();
    if cfg!(target_os = "macos") {
        home.join("Library/Application Support/Orchard/disks")
    } else {
        std::env::var_os("XDG_DATA_HOME").map(PathBuf::from).unwrap_or_else(|| home.join(".local/share")).join("orchard/disks")
    }
}

/// `Omarchy A` → `omarchy-a`.
pub fn slug(name: &str) -> String {
    let mut out = String::new();
    for c in name.chars() {
        if c.is_ascii_alphanumeric() {
            out.push(c.to_ascii_lowercase());
        } else if !out.ends_with('-') && !out.is_empty() {
            out.push('-');
        }
    }
    out.trim_end_matches('-').to_owned()
}

/// The default file for a distribution on a board.
pub fn default_path(distribution: &str, board: &str) -> PathBuf {
    folder().join(format!("{}-{}.img", slug(distribution), slug(board)))
}

/// The first free name beside `path`: `name-2.img`, `name-3.img` …
pub fn another(path: &Path) -> PathBuf {
    let stem = path.file_stem().map(|s| s.to_string_lossy().into_owned()).unwrap_or_default();
    let extension = path.extension().map(|e| format!(".{}", e.to_string_lossy())).unwrap_or_default();
    (2..).map(|n| path.with_file_name(format!("{stem}-{n}{extension}"))).find(|p| !p.exists()).expect("a free name")
}

/// How large a new disk file is: ORCHARD_DISK_GB, else 32. Sparse: it takes
/// only what is written.
pub fn size() -> u64 {
    let gb = std::env::var("ORCHARD_DISK_GB").ok().and_then(|s| s.trim().parse::<u64>().ok()).filter(|g| (4..=4096).contains(g));
    gb.unwrap_or(32) * 1_000_000_000 / 4096 * 4096
}

/// A new disk file at `path` of `bytes` (whole 4 KiB blocks) with an empty
/// GPT, replacing what is there. Made beside it and moved into place, so a
/// half-made file never has the name.
pub fn create(path: &Path, bytes: u64) -> std::io::Result<()> {
    use std::os::unix::fs::FileExt;
    let dir = path.parent().filter(|d| !d.as_os_str().is_empty()).unwrap_or(Path::new("."));
    std::fs::create_dir_all(dir)?;
    let name = path.file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_default();
    let fresh = dir.join(format!(".{name}.new-{}", std::process::id()));
    let made = (|| {
        let file = std::fs::OpenOptions::new().write(true).create_new(true).open(&fresh)?;
        file.set_len(bytes)?;
        let mut guid = [0u8; 16];
        getrandom::fill(&mut guid).map_err(|e| std::io::Error::other(e.to_string()))?;
        guid[7] = (guid[7] & 0x0f) | 0x40;
        guid[8] = (guid[8] & 0x3f) | 0x80;
        let table = orchard_formats::gpt::empty(4096, bytes / 4096, guid).map_err(|e| std::io::Error::other(e.0))?;
        for (at, data) in table {
            file.write_all_at(&data, at)?;
        }
        file.sync_all()?;
        std::fs::rename(&fresh, path)
    })();
    if made.is_err() {
        let _ = std::fs::remove_file(&fresh);
    }
    made
}

/// Serves the disk file to the device on `usb` until `stop` is set, the
/// device lets it go, or refuses it. A dropped link is opened again: the
/// device sends again what it still owes.
pub fn serve(usb: orchard_usb::Device, path: PathBuf, stop: Arc<AtomicBool>) -> std::thread::JoinHandle<()> {
    std::thread::spawn(move || {
        let disk = match orchard_usb::disk::Disk::open(&path) {
            Ok(disk) => disk,
            Err(e) => return eprintln!("disk: {e}"),
        };
        let mut said = false;
        while !stop.load(Ordering::SeqCst) {
            match orchard_usb::disk::serve(&usb, &disk) {
                orchard_usb::disk::End::Detached => return eprintln!("disk: the device let {} go", path.display()),
                orchard_usb::disk::End::Refused(status) => return eprintln!("disk: the device refused {}: {status:?}", path.display()),
                orchard_usb::disk::End::Lost(e) => {
                    if !said {
                        eprintln!("disk: {e} (trying again)");
                        said = true;
                    }
                    std::thread::sleep(Duration::from_millis(500));
                }
            }
        }
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_default_name_is_the_distribution_and_board() {
        assert_eq!(default_path("Omarchy A", "j71b").file_name().unwrap(), "omarchy-a-j71b.img");
        assert_eq!(slug(" Minimal  Linux! "), "minimal-linux");
    }

    #[test]
    fn another_disk_takes_the_first_free_number() {
        let dir = tempfile::tempdir().unwrap();
        let first = dir.path().join("omarchy-a-j71b.img");
        std::fs::write(&first, b"").unwrap();
        assert_eq!(another(&first).file_name().unwrap(), "omarchy-a-j71b-2.img");
        std::fs::write(dir.path().join("omarchy-a-j71b-2.img"), b"").unwrap();
        assert_eq!(another(&first).file_name().unwrap(), "omarchy-a-j71b-3.img");
    }

    #[test]
    fn a_new_disk_file_is_sparse_with_an_empty_table_the_server_takes() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("disks/test.img");
        create(&path, 1 << 30).unwrap();
        let disk = orchard_usb::disk::Disk::open(&path).unwrap();
        assert_eq!(disk.size, 1 << 30);
        use std::os::unix::fs::MetadataExt;
        assert!(std::fs::metadata(&path).unwrap().blocks() * 512 < 1 << 20, "sparse");
        // Replacing makes a new one: another disk id.
        create(&path, 1 << 30).unwrap();
        assert_ne!(orchard_usb::disk::Disk::open(&path).unwrap().id, disk.id);
        assert_eq!(std::fs::read_dir(path.parent().unwrap()).unwrap().count(), 1, "nothing left beside it");
    }
}
