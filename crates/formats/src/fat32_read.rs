//! Reading files from a FAT32 filesystem: the boot partition of a disk file
//! (`launch --disk`), whatever wrote it last (the install system, or Linux's
//! vfat after a kernel update). Long names are read; names compare without
//! case, as FAT does.
use crate::{Error, Result};

const DIRECTORY: u8 = 0x10;
const LONG_NAME: u8 = 0x0f;
const VOLUME: u8 = 0x08;

/// A FAT32 filesystem behind `read(offset, buffer)`, offsets from the start
/// of its partition.
pub struct Volume<'a> {
    read: &'a dyn Fn(u64, &mut [u8]) -> std::io::Result<()>,
    sector: u64,
    cluster: u64,
    fat: u64,
    data: u64,
    root: u32,
    clusters: u32,
}

/// One entry of a directory.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Entry {
    pub name: String,
    pub directory: bool,
    pub first: u32,
    pub size: u32,
}

fn le16(b: &[u8], at: usize) -> u16 {
    u16::from_le_bytes([b[at], b[at + 1]])
}

fn le32(b: &[u8], at: usize) -> u32 {
    u32::from_le_bytes(b[at..at + 4].try_into().unwrap())
}

impl<'a> Volume<'a> {
    pub fn open(read: &'a dyn Fn(u64, &mut [u8]) -> std::io::Result<()>) -> Result<Volume<'a>> {
        let mut boot = [0u8; 512];
        read(0, &mut boot).map_err(|_| Error("the boot partition can't be read"))?;
        let sector = le16(&boot, 11) as u64;
        let per_cluster = boot[13] as u64;
        let reserved = le16(&boot, 14) as u64;
        let fats = boot[16] as u64;
        let fat_sectors = le32(&boot, 36) as u64;
        let total = match le16(&boot, 19) {
            0 => le32(&boot, 32) as u64,
            n => n as u64,
        };
        if boot[510..512] != [0x55, 0xaa] || !sector.is_power_of_two() || !(512..=4096).contains(&sector) || per_cluster == 0 || fats == 0 || fat_sectors == 0 {
            return Err(Error("not a FAT32 filesystem"));
        }
        let data_sector = reserved + fats * fat_sectors;
        let clusters = total.saturating_sub(data_sector) / per_cluster;
        Ok(Volume {
            read,
            sector,
            cluster: sector * per_cluster,
            fat: reserved * sector,
            data: data_sector * sector,
            root: le32(&boot, 44),
            clusters: clusters.min(0x0fff_fff0) as u32,
        })
    }

    fn next(&self, cluster: u32) -> Result<Option<u32>> {
        let mut entry = [0u8; 4];
        (self.read)(self.fat + cluster as u64 * 4, &mut entry).map_err(|_| Error("the FAT can't be read"))?;
        let next = u32::from_le_bytes(entry) & 0x0fff_ffff;
        Ok((2..self.clusters + 2).contains(&next).then_some(next))
    }

    /// The clusters of a chain, read whole; at most `limit` bytes.
    fn chain(&self, first: u32, limit: u64) -> Result<Vec<u8>> {
        let mut out = Vec::new();
        let mut cluster = Some(first).filter(|c| (2..self.clusters + 2).contains(c));
        let mut steps = 0u32;
        while let Some(c) = cluster {
            if out.len() as u64 >= limit {
                break;
            }
            steps += 1;
            if steps > self.clusters {
                return Err(Error("a FAT chain loops"));
            }
            let at = out.len();
            out.resize(at + self.cluster as usize, 0);
            (self.read)(self.data + (c as u64 - 2) * self.cluster, &mut out[at..]).map_err(|_| Error("a cluster can't be read"))?;
            cluster = self.next(c)?;
        }
        Ok(out)
    }

    /// The entries of the directory starting at `first` (the root: its cluster).
    pub fn list(&self, first: u32) -> Result<Vec<Entry>> {
        let raw = self.chain(first, 64 << 20)?;
        let mut out = Vec::new();
        let mut long: Vec<(u8, [u16; 13])> = Vec::new();
        for e in raw.chunks_exact(32) {
            match e[0] {
                0 => break,
                0xe5 => {
                    long.clear();
                    continue;
                }
                _ => {}
            }
            let attributes = e[11];
            if attributes == LONG_NAME {
                let mut units = [0u16; 13];
                for (i, at) in [1, 3, 5, 7, 9, 14, 16, 18, 20, 22, 24, 28, 30].iter().enumerate() {
                    units[i] = le16(e, *at);
                }
                long.push((e[0] & 0x1f, units));
                continue;
            }
            if attributes & VOLUME != 0 {
                long.clear();
                continue;
            }
            let name = if long.is_empty() {
                let base = String::from_utf8_lossy(&e[..8]).trim_end().to_owned();
                let ext = String::from_utf8_lossy(&e[8..11]).trim_end().to_owned();
                if ext.is_empty() { base } else { format!("{base}.{ext}") }
            } else {
                long.sort_by_key(|(order, _)| *order);
                let units: Vec<u16> = long.iter().flat_map(|(_, u)| u.iter().copied()).take_while(|u| *u != 0 && *u != 0xffff).collect();
                String::from_utf16_lossy(&units)
            };
            long.clear();
            if name == "." || name == ".." {
                continue;
            }
            let first = ((le16(e, 20) as u32) << 16) | le16(e, 26) as u32;
            out.push(Entry { name, directory: attributes & DIRECTORY != 0, first, size: le32(e, 28) });
        }
        Ok(out)
    }

    /// The entry at `path` (`/`-separated, from the root), if it is there.
    pub fn find(&self, path: &str) -> Result<Option<Entry>> {
        let mut dir = self.root;
        let parts: Vec<&str> = path.split('/').filter(|p| !p.is_empty()).collect();
        for (i, part) in parts.iter().enumerate() {
            let Some(entry) = self.list(dir)?.into_iter().find(|e| e.name.eq_ignore_ascii_case(part)) else {
                return Ok(None);
            };
            if i + 1 == parts.len() {
                return Ok(Some(entry));
            }
            if !entry.directory {
                return Ok(None);
            }
            dir = entry.first;
        }
        Ok(None)
    }

    /// The names in the directory at `path` (empty: the root).
    pub fn names(&self, path: &str) -> Result<Vec<String>> {
        let first = match path.trim_matches('/') {
            "" => self.root,
            p => match self.find(p)? {
                Some(e) if e.directory => e.first,
                _ => return Ok(Vec::new()),
            },
        };
        Ok(self.list(first)?.into_iter().map(|e| e.name).collect())
    }

    /// The file at `path`, if it is there.
    pub fn file(&self, path: &str) -> Result<Option<Vec<u8>>> {
        match self.find(path)? {
            Some(e) if !e.directory => {
                if e.size == 0 {
                    return Ok(Some(Vec::new()));
                }
                let mut data = self.chain(e.first, e.size as u64)?;
                if (data.len() as u64) < e.size as u64 {
                    return Err(Error("a file is shorter than its directory entry says"));
                }
                data.truncate(e.size as usize);
                Ok(Some(data))
            }
            _ => Ok(None),
        }
    }

    pub fn sector_size(&self) -> u64 {
        self.sector
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::fat32::{build, File, Stamp};

    /// The writer's filesystem reads back: the round trip `launch --disk` relies on.
    #[test]
    fn files_written_by_the_writer_read_back_by_name() {
        let (blocks, sector) = (70_000u64, 512u32);
        let big = vec![7u8; 20_000];
        let files = [
            File { path: "loader/loader.conf", data: b"default omarchy-a-*\n" },
            File { path: "loader/entries/omarchy-a-1a2b3c4d-7.3.0.conf", data: b"title Omarchy A\n" },
            File { path: "omarchy-a-1a2b3c4d/7.3.0/vmlinuz", data: &big },
            File { path: "orchard/disk.json", data: b"{}\n" },
        ];
        let regions = build(blocks, sector, 0x1234_5678, b"BOOT       ", &files, Stamp::new(2026, 11, 30, 12, 0)).unwrap();
        let mut image = vec![0u8; (blocks * sector as u64) as usize];
        for (at, data) in regions {
            image[at as usize..at as usize + data.len()].copy_from_slice(&data);
        }
        let read = |at: u64, out: &mut [u8]| -> std::io::Result<()> {
            out.copy_from_slice(&image[at as usize..at as usize + out.len()]);
            Ok(())
        };
        let volume = Volume::open(&read).unwrap();
        assert_eq!(volume.file("LOADER/loader.conf").unwrap().unwrap(), b"default omarchy-a-*\n");
        assert_eq!(volume.names("loader/entries").unwrap(), ["omarchy-a-1a2b3c4d-7.3.0.conf"]);
        assert_eq!(volume.file("omarchy-a-1a2b3c4d/7.3.0/vmlinuz").unwrap().unwrap(), big);
        assert_eq!(volume.file("nothing/here").unwrap(), None);
        assert_eq!(volume.file("loader").unwrap(), None, "a directory is no file");
    }

    #[test]
    fn something_else_is_not_fat32() {
        let read = |_: u64, out: &mut [u8]| -> std::io::Result<()> {
            out.fill(0);
            Ok(())
        };
        assert!(Volume::open(&read).is_err());
    }
}
