use windows::Win32::Foundation::CloseHandle;
use windows::Win32::System::Diagnostics::ToolHelp::{
    CreateToolhelp32Snapshot, Process32FirstW, Process32NextW, PROCESSENTRY32W, TH32CS_SNAPPROCESS,
};
use windows::Win32::System::Threading::{
    OpenProcess, SetPriorityClass, HIGH_PRIORITY_CLASS, PROCESS_CREATION_FLAGS,
    PROCESS_SET_INFORMATION,
};

/// Raises every running `adb.exe` to High priority and returns how many were changed.
///
/// Over USB all audio crosses the adb server's forward relay, and a busy desktop delaying that
/// process shows up as 20 ms+ arrival gaps on the receiver. Measured: High priority cut those
/// gaps from 15 to 3-6 per 120 s. The change lasts until the process exits, so call it after
/// the server is running.
pub fn raise_adb_server_priority() -> usize {
    raise_priority_of("adb.exe", HIGH_PRIORITY_CLASS)
}

fn raise_priority_of(exe_name: &str, class: PROCESS_CREATION_FLAGS) -> usize {
    let Ok(snapshot) = (unsafe { CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0) }) else {
        return 0;
    };
    let mut entry = PROCESSENTRY32W {
        dwSize: std::mem::size_of::<PROCESSENTRY32W>() as u32,
        ..Default::default()
    };
    let mut changed = 0;
    let mut more = unsafe { Process32FirstW(snapshot, &mut entry) }.is_ok();
    while more {
        let len = entry
            .szExeFile
            .iter()
            .position(|&unit| unit == 0)
            .unwrap_or(entry.szExeFile.len());
        let name = String::from_utf16_lossy(&entry.szExeFile[..len]);
        if name.eq_ignore_ascii_case(exe_name) {
            if let Ok(process) =
                unsafe { OpenProcess(PROCESS_SET_INFORMATION, false, entry.th32ProcessID) }
            {
                if unsafe { SetPriorityClass(process, class) }.is_ok() {
                    changed += 1;
                }
                let _ = unsafe { CloseHandle(process) };
            }
        }
        more = unsafe { Process32NextW(snapshot, &mut entry) }.is_ok();
    }
    let _ = unsafe { CloseHandle(snapshot) };
    changed
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn unknown_process_name_changes_nothing() {
        assert_eq!(
            raise_priority_of("driftless-no-such-process.exe", HIGH_PRIORITY_CLASS),
            0
        );
    }
}
