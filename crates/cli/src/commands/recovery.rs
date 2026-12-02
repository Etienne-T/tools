use super::{read_file, session, Done};
use crate::args::{Global, OnOff, RecoveryCommand};
use crate::output::{Output, Report};
use orchard_cache::Result;
use orchard_device::usb;
use orchard_runtime::recovery_mode::{set_auto_boot, Kept};
use orchard_usb::{Mode, Sent};
use serde::Serialize;
use std::time::Duration;

#[derive(Serialize)]
struct Variable {
    name: String,
    value: String,
}

impl Report for Variable {
    fn human(&self) -> Vec<u8> {
        format!("{}\n", self.value).into_bytes()
    }
}

#[derive(Serialize)]
struct AutoBoot {
    auto_boot: bool,
    /// False when iBoot rejected `saveenv` (iOS 18): the setting holds
    /// until the device next restarts.
    saved: bool,
    /// The restart, when one was sent.
    #[serde(skip_serializing_if = "Option::is_none")]
    reboot: Option<Sent>,
}

impl Report for AutoBoot {
    fn human(&self) -> Vec<u8> {
        let state = if self.auto_boot { "on" } else { "off" };
        let mut text = if self.saved {
            format!("auto-boot is {state} and saved\n")
        } else {
            format!(
                "auto-boot is {state} until the device next restarts: this iBoot doesn't save settings (it rejected saveenv)\n"
            )
        };
        if self.reboot.is_some() {
            text.push_str("the device restarts into iOS\n");
        }
        text.into_bytes()
    }
}

pub fn run(global: &Global, timeout: Duration, command: &RecoveryCommand) -> Result<Output> {
    // Read the file first, so a wrong path never opens the device.
    let image = match command {
        RecoveryCommand::Send { file } => read_file(file)?,
        _ => Vec::new(),
    };
    let mut session = session(global, Mode::Recovery)?;
    let mut recovery = session.recovery()?;
    let timeout = session.timeout(timeout)?;
    Ok(match command {
        RecoveryCommand::Send { .. } => {
            recovery.send(&image, timeout).map_err(usb::error)?;
            Done::sent("send", &image).into()
        }
        RecoveryCommand::Command { command } => {
            Done::command(recovery.command(command, timeout).map_err(usb::error)?).into()
        }
        RecoveryCommand::Getenv { name } => Variable {
            name: name.clone(),
            value: recovery.getenv(name, timeout).map_err(usb::error)?,
        }
        .into(),
        RecoveryCommand::AutoBoot { state, no_reboot } => {
            let on = matches!(state, OnOff::On);
            let kept = set_auto_boot(|c| recovery.command(c, timeout), on).map_err(usb::error)?;
            let reboot = if on && !no_reboot {
                Some(recovery.command("reboot", timeout).map_err(usb::error)?)
            } else {
                None
            };
            AutoBoot { auto_boot: on, saved: kept == Kept::Saved, reboot }.into()
        }
    })
}
