//! The version a program reports: `--version`, the run logs and `orchard
//! update`'s comparison with the newest release.
//!
//! A published build doesn't compile its version in. The binaries carry a
//! fixed slot after a marker, empty when built, and packaging writes the
//! release's version into it (packaging/set-version.sh) before signing: a
//! release that only changes the version publishes binaries built earlier
//! for the same sources instead of compiling them again. A build that was
//! never packaged (cargo build, the tests) reports the workspace's version.

/// What packaging/set-version.sh looks for: unique in each binary.
pub const MARKER: &[u8; 24] = b"@@ORCHARD-VERSION-SLOT@@";
/// The version's room after the marker, padded with NUL bytes.
pub const SLOT: usize = 40;

#[used]
static STAMP: [u8; 24 + SLOT] = {
    let mut stamp = [0u8; 24 + SLOT];
    let mut i = 0;
    while i < MARKER.len() {
        stamp[i] = MARKER[i];
        i += 1;
    }
    stamp
};

/// The version this program was published as, or the workspace's version.
pub fn get() -> &'static str {
    static VERSION: std::sync::OnceLock<String> = std::sync::OnceLock::new();
    VERSION.get_or_init(|| {
        // Read at run time, from the file as packaging left it: never the
        // empty slot the compiler saw.
        let stamp = unsafe { std::ptr::read_volatile(&STAMP) };
        let slot = &stamp[MARKER.len()..];
        let end = slot.iter().position(|&b| b == 0).unwrap_or(SLOT);
        match std::str::from_utf8(&slot[..end]) {
            Ok(version) if !version.is_empty() => version.to_owned(),
            _ => env!("CARGO_PKG_VERSION").to_owned(),
        }
    })
}

/// The version, and in a published build the commit it was built from.
pub fn with_commit() -> &'static str {
    static FULL: std::sync::OnceLock<String> = std::sync::OnceLock::new();
    FULL.get_or_init(|| match option_env!("ORCHARD_BUILD") {
        Some(commit) => format!("{} ({})", get(), commit.get(..12).unwrap_or(commit)),
        None => get().to_owned(),
    })
}

#[cfg(test)]
mod tests {
    use std::path::Path;
    use std::process::Command;

    #[test]
    fn an_unpackaged_build_reports_the_workspace_version() {
        assert_eq!(super::get(), env!("CARGO_PKG_VERSION"));
    }

    /// Run by `packaging_sets_the_version` in a patched copy of this test
    /// program: prints what that copy reports.
    #[test]
    fn print_version() {
        if std::env::var_os("ORCHARD_VERSION_PRINT").is_some() {
            println!("version={}", super::get());
        }
    }

    /// packaging/set-version.sh on a built program, as packaging runs it:
    /// the copy reports the version it was given.
    #[test]
    fn packaging_sets_the_version() {
        let script = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../packaging/set-version.sh");
        let dir = std::env::temp_dir().join(format!("orchard-version-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let copy = dir.join("program");
        std::fs::copy(std::env::current_exe().unwrap(), &copy).unwrap();
        let set = Command::new("bash")
            .arg(&script)
            .arg("12.34.567")
            .arg(&copy)
            .status()
            .unwrap();
        assert!(set.success());
        // macOS runs only validly signed arm64 code: packaging signs after.
        if cfg!(target_os = "macos") {
            let signed = Command::new("codesign")
                .args(["--force", "--sign", "-"])
                .arg(&copy)
                .status()
                .unwrap();
            assert!(signed.success());
        }
        let out = Command::new(&copy)
            .args([
                "--exact",
                "tests::print_version",
                "--nocapture",
                "--test-threads=1",
            ])
            .env("ORCHARD_VERSION_PRINT", "1")
            .output()
            .unwrap();
        let _ = std::fs::remove_dir_all(&dir);
        let stdout = String::from_utf8_lossy(&out.stdout);
        assert!(stdout.contains("version=12.34.567\n"), "{stdout}");
        // Setting it again replaces it; a version that doesn't fit is refused.
        let long = "1".repeat(super::SLOT + 1);
        std::fs::create_dir_all(&dir).unwrap();
        std::fs::copy(std::env::current_exe().unwrap(), &copy).unwrap();
        assert!(
            Command::new("bash")
                .arg(&script)
                .arg(&long)
                .arg(&copy)
                .status()
                .unwrap()
                .code()
                != Some(0)
        );
        let _ = std::fs::remove_dir_all(&dir);
    }
}
