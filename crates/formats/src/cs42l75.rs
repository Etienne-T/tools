//! The CS42L75 audio codec's speaker protection (CLP) firmware.
//!
//! Apple ships it in the IPSW as `Firmware/<board>_CallanFirmware.im4p`, an
//! IM4P whose payload is kernel-serialized XML. Its `HapticsFirmware`
//! dictionary lists the sections an iOS daemon hands the codec driver to
//! write into the codec's DSP memory: `Address` (in 32-bit words), `Length`
//! (bytes) and `Data`. Linux's driver takes the same sections in a flat
//! file: `CLP1`, the section count, then per section the address, the
//! length and the bytes, all integers 32-bit little-endian.

use crate::{osserialize, Error, Result};

/// The flat CLP firmware file from an IM4P payload.
pub fn clp_firmware(payload: &[u8]) -> Result<Vec<u8>> {
    let end = payload.iter().rposition(|&b| b != 0).map_or(0, |i| i + 1);
    let root = osserialize::xml(&payload[..end])?;
    let sections = root
        .get("HapticsFirmware")
        .and_then(|f| f.get("Sections"))
        .and_then(|s| s.as_array())
        .ok_or(Error("no HapticsFirmware sections"))?;
    if sections.is_empty() || sections.len() > 64 {
        return Err(Error("unexpected number of HapticsFirmware sections"));
    }
    let mut out = b"CLP1".to_vec();
    out.extend_from_slice(&(sections.len() as u32).to_le_bytes());
    for section in sections {
        let address = section.get("Address").and_then(|v| v.as_u64());
        let length = section.get("Length").and_then(|v| v.as_u64());
        let data = section.get("Data").and_then(|v| v.as_data());
        let (Some(address), Some(length), Some(data)) = (address, length, data) else {
            return Err(Error("CLP section lacks Address, Length or Data"));
        };
        // The driver writes 128-byte chunks of 32-bit words into a 24-bit
        // word address space.
        if length != data.len() as u64 || length == 0 || length % 128 != 0 || length > 0x40000 {
            return Err(Error("CLP section length does not match its data"));
        }
        if address >= 1 << 24 {
            return Err(Error("CLP section address out of range"));
        }
        out.extend_from_slice(&(address as u32).to_le_bytes());
        out.extend_from_slice(&(length as u32).to_le_bytes());
        out.extend_from_slice(data);
    }
    Ok(out)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn section(address: u32, data: &[u8]) -> String {
        use std::fmt::Write;
        const B64: &[u8] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
        let mut text = String::new();
        for chunk in data.chunks(3) {
            let n = chunk.iter().enumerate().fold(0u32, |n, (i, &b)| n | (b as u32) << (16 - 8 * i));
            for i in 0..4 {
                if i <= chunk.len() {
                    text.push(B64[(n >> (18 - 6 * i) & 63) as usize] as char);
                } else {
                    text.push('=');
                }
            }
        }
        let mut s = String::new();
        write!(
            s,
            "<dict><key>Length</key><integer size=\"64\">{:#x}</integer>\
             <key>Address</key><integer size=\"64\">{address:#x}</integer>\
             <key>Name</key><string>PRAM0</string><key>Data</key><data>{text}</data></dict>",
            data.len()
        )
        .unwrap();
        s
    }

    fn firmware(sections: &[String]) -> Vec<u8> {
        format!(
            "<dict><key>HapticsFirmware</key><dict><key>Checksum</key><integer size=\"64\">0x1</integer>\
             <key>Sections</key><array>{}</array></dict>\
             <key>AncFirmware</key><dict><key>Sections</key><array></array></dict></dict>\0\0",
            sections.concat()
        )
        .into_bytes()
    }

    #[test]
    fn sections_become_the_flat_file_in_order() {
        let a = vec![0x11u8; 128];
        let b = vec![0x22u8; 256];
        let out = clp_firmware(&firmware(&[section(0x800000, &a), section(0x810000, &b)])).unwrap();
        assert_eq!(&out[..8], b"CLP1\x02\0\0\0");
        assert_eq!(&out[8..16], &[0, 0, 0x80, 0, 128, 0, 0, 0]);
        assert_eq!(&out[16..144], &a[..]);
        assert_eq!(&out[144..152], &[0, 0, 0x81, 0, 0, 1, 0, 0]);
        assert_eq!(&out[152..], &b[..]);
    }

    #[test]
    fn wrong_or_odd_sections_are_refused() {
        assert!(clp_firmware(&firmware(&[])).is_err());
        assert!(clp_firmware(&firmware(&[section(0x800000, &[1; 100])])).is_err());
        assert!(clp_firmware(&firmware(&[section(1 << 24, &[1; 128])])).is_err());
        assert!(clp_firmware(b"<dict><key>Other</key><string>x</string></dict>").is_err());
    }
}
