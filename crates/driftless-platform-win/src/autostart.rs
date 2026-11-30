use std::ffi::OsString;
use std::os::windows::ffi::OsStrExt;
use std::path::Path;
use windows::core::{w, PCWSTR};
use windows::Win32::Foundation::{ERROR_FILE_NOT_FOUND, ERROR_SUCCESS};
use windows::Win32::System::Registry::{
    RegCloseKey, RegCreateKeyExW, RegDeleteValueW, RegOpenKeyExW, RegQueryValueExW, RegSetValueExW,
    HKEY, HKEY_CURRENT_USER, KEY_QUERY_VALUE, KEY_SET_VALUE, REG_OPTION_NON_VOLATILE, REG_SZ,
    REG_VALUE_TYPE,
};

use crate::Result;

const RUN_KEY: PCWSTR = w!(r"Software\Microsoft\Windows\CurrentVersion\Run");
const VALUE: PCWSTR = w!("Driftless");

#[derive(Default)]
struct RunKey(HKEY);

impl Drop for RunKey {
    fn drop(&mut self) {
        if !self.0.is_invalid() {
            let _ = unsafe { RegCloseKey(self.0) };
        }
    }
}

pub fn set_launch_at_startup(enabled: bool) -> Result<()> {
    let mut key = RunKey::default();
    if enabled {
        let command = encode_command(&startup_command(&std::env::current_exe()?));
        unsafe {
            RegCreateKeyExW(
                HKEY_CURRENT_USER,
                RUN_KEY,
                None,
                PCWSTR::null(),
                REG_OPTION_NON_VOLATILE,
                KEY_SET_VALUE,
                None,
                &mut key.0,
                None,
            )
            .ok()?;
            RegSetValueExW(key.0, VALUE, None, REG_SZ, Some(&command)).ok()?;
        }
    } else {
        let opened =
            unsafe { RegOpenKeyExW(HKEY_CURRENT_USER, RUN_KEY, None, KEY_SET_VALUE, &mut key.0) };
        if opened == ERROR_FILE_NOT_FOUND {
            return Ok(());
        }
        opened.ok()?;
        let deleted = unsafe { RegDeleteValueW(key.0, VALUE) };
        if deleted != ERROR_FILE_NOT_FOUND {
            deleted.ok()?;
        }
    }
    Ok(())
}

pub fn is_launch_at_startup_enabled() -> bool {
    let mut key = RunKey::default();
    let opened = unsafe {
        RegOpenKeyExW(
            HKEY_CURRENT_USER,
            RUN_KEY,
            None,
            KEY_QUERY_VALUE,
            &mut key.0,
        )
    };
    if opened != ERROR_SUCCESS {
        return false;
    }
    let mut kind = REG_VALUE_TYPE::default();
    let mut size = 0;
    let queried =
        unsafe { RegQueryValueExW(key.0, VALUE, None, Some(&mut kind), None, Some(&mut size)) };
    queried == ERROR_SUCCESS && kind == REG_SZ && size > 2
}

fn startup_command(executable: &Path) -> OsString {
    let mut command = OsString::from("\"");
    command.push(executable);
    command.push("\" --minimized");
    command
}

fn encode_command(command: &std::ffi::OsStr) -> Vec<u8> {
    command
        .encode_wide()
        .chain([0])
        .flat_map(u16::to_le_bytes)
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::ffi::OsStr;

    #[test]
    fn quotes_executable_and_appends_minimized_flag() {
        assert_eq!(
            startup_command(Path::new(r"C:\Program Files\Driftless\driftless.exe")),
            r#""C:\Program Files\Driftless\driftless.exe" --minimized"#,
        );
    }

    #[test]
    fn encodes_unicode_and_a_terminator_for_reg_sz() {
        assert_eq!(
            encode_command(OsStr::new("流💧")),
            [0x41, 0x6d, 0x3d, 0xd8, 0xa7, 0xdc, 0, 0]
        );
    }
}
