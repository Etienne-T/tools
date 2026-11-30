//! The host's network interface for the USB Ethernet function of a device.
//!
//! Every Orchard system on USB has the same address on its own little
//! network (172.16.42.1), so with two devices on the cable the address alone
//! does not say which one answers. The interface does: it is found by the
//! device's USB location, as its serial port is.
use crate::{Device, Mode};

/// The network interface of each device running Linux, in the order given.
/// None for any other device, for one without a network function, and when
/// the host cannot tell.
pub fn network_interfaces(devices: &[Device]) -> Vec<Option<String>> {
    if !devices.iter().any(|d| d.mode == Mode::Linux) {
        return vec![None; devices.len()];
    }
    let lookup = lookup();
    devices
        .iter()
        .map(|d| (d.mode == Mode::Linux).then(|| lookup(&d.location)).flatten())
        .collect()
}

/// A name the host gives a network interface, never something a shell or
/// `ssh` would read as more than a word.
pub fn interface_name(name: &str) -> bool {
    name.len() <= 15
        && name.starts_with(|c: char| c.is_ascii_alphabetic())
        && name.chars().all(|c| c.is_ascii_alphanumeric() || c == '_')
}

/// The name macOS gives an Ethernet interface: `en` and a number. Other
/// things below a USB device have BSD names too (`disk4`).
#[cfg_attr(not(target_os = "macos"), allow(dead_code))]
pub(crate) fn ethernet_name(name: &str) -> bool {
    name.strip_prefix("en").is_some_and(|n| !n.is_empty() && n.chars().all(|c| c.is_ascii_digit()))
}

#[cfg(target_os = "macos")]
fn lookup() -> impl Fn(&str) -> Option<String> {
    let registry = crate::serial_port::registry::read().ok();
    move |location| {
        let location = u64::from_str_radix(location.strip_prefix("0x")?, 16).ok()?;
        crate::serial_port::registry::network_interface(registry.as_ref()?, location)
    }
}

/// On Linux each interface's `device` link ends in the USB interface it
/// belongs to.
#[cfg(all(unix, not(target_os = "macos")))]
fn lookup() -> impl Fn(&str) -> Option<String> {
    let mut interfaces = Vec::new();
    for entry in std::fs::read_dir("/sys/class/net").into_iter().flatten().flatten() {
        let name = entry.file_name().to_string_lossy().into_owned();
        let usb = std::fs::canonicalize(entry.path().join("device"))
            .ok()
            .and_then(|path| path.file_name().map(|n| n.to_string_lossy().into_owned()));
        if let Some(usb) = usb.filter(|_| interface_name(&name)) {
            interfaces.push((usb, name));
        }
    }
    interfaces.sort();
    move |location| {
        interfaces
            .iter()
            .find(|(usb, _)| crate::serial_port::sysfs_interface(usb, location).is_some())
            .map(|(_, name)| name.clone())
    }
}

#[cfg(not(unix))]
fn lookup() -> impl Fn(&str) -> Option<String> {
    |_| None
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn interface_names() {
        assert!(interface_name("en7"));
        assert!(interface_name("en12"));
        assert!(interface_name("usb0") && interface_name("enx0a1b2c3d4e5f") && interface_name("lo0"));
        for bad in ["", "7", "en7 -oX", "en7;x", "-en7", "averyveryverylongname"] {
            assert!(!interface_name(bad), "{bad}");
        }
        assert!(ethernet_name("en7") && ethernet_name("en12"));
        for other in ["en", "disk4", "disk4s1", "lo0", "en7x"] {
            assert!(!ethernet_name(other), "{other}");
        }
    }
}
