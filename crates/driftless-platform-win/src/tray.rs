use std::mem::size_of;
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::sync::{mpsc, Arc, Mutex, MutexGuard};
use std::thread::{self, JoinHandle};

use windows::core::{w, Error, BOOL, PCWSTR};
use windows::Win32::Foundation::{HANDLE, HINSTANCE, HWND, LPARAM, LRESULT, POINT, WPARAM};
use windows::Win32::System::Com::{CoInitializeEx, CoUninitialize, COINIT_APARTMENTTHREADED};
use windows::Win32::System::LibraryLoader::{GetModuleFileNameW, GetModuleHandleW};
use windows::Win32::System::Threading::{GetCurrentProcessId, GetCurrentThreadId};
use windows::Win32::UI::Shell::{
    ExtractIconExW, Shell_NotifyIconW, NIF_ICON, NIF_MESSAGE, NIF_TIP, NIM_ADD, NIM_DELETE,
    NIM_MODIFY, NOTIFYICONDATAW,
};
use windows::Win32::UI::WindowsAndMessaging::*;

use crate::{Result, WinTrayAction};

const TRAY_EVENT: u32 = WM_APP + 1;
const UPDATE_TOOLTIP: u32 = WM_APP + 2;
const SHOW_WINDOW: usize = 1;
const STOP_STREAMING: usize = 2;
const QUIT_APP: usize = 3;
const TOGGLE_AUTO_STOP: usize = 4;
const CLOSE_TO_TRAY_PROP: PCWSTR = w!("DriftlessCloseToTray");

struct Shared {
    tooltip: String,
    hwnd: Option<isize>,
    quitting: bool,
    auto_stop_checked: bool,
}

fn lock_shared(shared: &Mutex<Shared>) -> MutexGuard<'_, Shared> {
    shared.lock().unwrap_or_else(|error| error.into_inner())
}

impl Shared {
    fn post(&self, message: u32) {
        if let Some(hwnd) = self.hwnd {
            let _ = unsafe { PostMessageW(Some(HWND(hwnd as _)), message, WPARAM(0), LPARAM(0)) };
        }
    }
}

pub struct WinTrayHandle {
    shared: Arc<Mutex<Shared>>,
    worker: Option<JoinHandle<()>>,
}

impl WinTrayHandle {
    pub fn start<F>(initial_tooltip: &str, on_action: F) -> Result<Self>
    where
        F: Fn(WinTrayAction) + Send + Sync + 'static,
    {
        let shared = Arc::new(Mutex::new(Shared {
            tooltip: initial_tooltip.to_owned(),
            hwnd: None,
            quitting: false,
            auto_stop_checked: false,
        }));
        let thread_shared = Arc::clone(&shared);
        let (ready, started) = mpsc::sync_channel(1);
        let worker = thread::Builder::new()
            .name("win-system-tray".to_owned())
            .spawn(move || {
                if let Err(error) = run_tray(thread_shared, &on_action, &ready) {
                    let _ = ready.send(Err(error));
                }
            })?;

        let startup = started
            .recv()
            .map_err(|_| "Windows tray thread exited during startup".into())
            .and_then(|result| result);
        match startup {
            Ok(()) => Ok(Self {
                shared,
                worker: Some(worker),
            }),
            Err(error) => {
                let _ = worker.join();
                Err(error)
            }
        }
    }

    pub fn set_auto_stop_checked(&self, enabled: bool) {
        lock_shared(&self.shared).auto_stop_checked = enabled;
    }

    pub fn set_tooltip(&self, tooltip: &str) {
        let mut shared = lock_shared(&self.shared);
        tooltip.clone_into(&mut shared.tooltip);
        shared.post(UPDATE_TOOLTIP);
    }

    pub fn stop(self) {}

    pub fn set_close_to_tray(&self, enabled: bool) {
        let shared = lock_shared(&self.shared);
        if let Some(hwnd) = flutter_window() {
            unsafe {
                if enabled && !shared.quitting {
                    let _ = SetPropW(hwnd, CLOSE_TO_TRAY_PROP, Some(HANDLE(1 as _)));
                } else {
                    let _ = RemovePropW(hwnd, CLOSE_TO_TRAY_PROP);
                }
            }
        }
    }
}

impl Drop for WinTrayHandle {
    fn drop(&mut self) {
        self.set_close_to_tray(false);
        lock_shared(&self.shared).post(WM_CLOSE);
        if let Some(worker) = self
            .worker
            .take()
            .filter(|worker| worker.thread().id() != thread::current().id())
        {
            let _ = worker.join();
        }
    }
}

struct TrayIcon {
    handle: HICON,
    owned: bool,
}

impl TrayIcon {
    fn load() -> Result<Self> {
        let mut path = [0u16; 32_768];
        let mut handle = HICON::default();
        let len = unsafe { GetModuleFileNameW(None, &mut path) } as usize;
        if len > 0
            && len < path.len()
            && unsafe { ExtractIconExW(PCWSTR(path.as_ptr()), 0, None, Some(&mut handle), 1) } == 1
            && !handle.is_invalid()
        {
            return Ok(Self {
                handle,
                owned: true,
            });
        }

        Ok(Self {
            handle: unsafe { LoadIconW(None, IDI_APPLICATION) }?,
            owned: false,
        })
    }
}

impl Drop for TrayIcon {
    fn drop(&mut self) {
        if self.owned {
            let _ = unsafe { DestroyIcon(self.handle) };
        }
    }
}

struct TrayState<'a> {
    shared: Arc<Mutex<Shared>>,
    on_action: &'a dyn Fn(WinTrayAction),
    taskbar_created: u32,
    icon: TrayIcon,
}

impl TrayState<'_> {
    fn icon_data(&self, hwnd: HWND) -> NOTIFYICONDATAW {
        let mut data = NOTIFYICONDATAW {
            cbSize: size_of::<NOTIFYICONDATAW>() as u32,
            hWnd: hwnd,
            uID: 1,
            uFlags: NIF_ICON | NIF_MESSAGE | NIF_TIP,
            uCallbackMessage: TRAY_EVENT,
            hIcon: self.icon.handle,
            ..Default::default()
        };
        let shared = lock_shared(&self.shared);
        fill_tooltip(&shared.tooltip, &mut data.szTip);
        data
    }

    fn dispatch(&self, action: WinTrayAction) {
        if action == WinTrayAction::ShowWindow {
            restore_flutter_window();
        }
        // Keep caller panics from escaping the Win32 window procedure.
        let _ = catch_unwind(AssertUnwindSafe(|| (self.on_action)(action)));
        if let WinTrayAction::QuitApp = action {
            lock_shared(&self.shared).quitting = true;
            if let Some(hwnd) = flutter_window() {
                let _ = unsafe { RemovePropW(hwnd, CLOSE_TO_TRAY_PROP) };
                let _ = unsafe { PostMessageW(Some(hwnd), WM_CLOSE, WPARAM(0), LPARAM(0)) };
            }
        }
    }
}

fn fill_tooltip(tooltip: &str, buffer: &mut [u16; 128]) {
    let mut remaining = &mut buffer[..127];
    for ch in tooltip.chars().take_while(|&ch| ch != '\0') {
        if ch.len_utf16() > remaining.len() {
            break;
        }
        ch.encode_utf16(remaining);
        remaining = &mut remaining[ch.len_utf16()..];
    }
}

struct ComStaGuard(bool);

impl ComStaGuard {
    fn enter() -> Self {
        Self(unsafe { CoInitializeEx(None, COINIT_APARTMENTTHREADED) }.is_ok())
    }
}

impl Drop for ComStaGuard {
    fn drop(&mut self) {
        if self.0 {
            unsafe { CoUninitialize() };
        }
    }
}

fn run_tray(
    shared: Arc<Mutex<Shared>>,
    on_action: &dyn Fn(WinTrayAction),
    ready: &mpsc::SyncSender<Result<()>>,
) -> Result<()> {
    let _com = ComStaGuard::enter();
    let instance = HINSTANCE(unsafe { GetModuleHandleW(None) }?.0);
    let taskbar_created = unsafe { RegisterWindowMessageW(w!("TaskbarCreated")) };
    if taskbar_created == 0 {
        return Err(Error::from_thread().into());
    }
    let state = TrayState {
        shared,
        on_action,
        taskbar_created,
        icon: TrayIcon::load()?,
    };
    let thread_id = unsafe { GetCurrentThreadId() };
    let class_name: Vec<u16> = format!("DriftlessTrayWindowClass_{thread_id}\0")
        .encode_utf16()
        .collect();
    let class_name = PCWSTR(class_name.as_ptr());
    let class = WNDCLASSW {
        lpfnWndProc: Some(tray_window_proc),
        hInstance: instance,
        lpszClassName: class_name,
        ..Default::default()
    };
    if unsafe { RegisterClassW(&class) } == 0 {
        return Err(Error::from_thread().into());
    }

    let window = unsafe {
        CreateWindowExW(
            WINDOW_EX_STYLE::default(),
            class_name,
            w!(""),
            WS_OVERLAPPED,
            0,
            0,
            0,
            0,
            None,
            None,
            Some(instance),
            Some(std::ptr::from_ref(&state).cast()),
        )
    };
    let result = window.map_err(Into::into).and_then(|hwnd| {
        let mut added = false;
        for attempt in 0..5 {
            if unsafe { Shell_NotifyIconW(NIM_ADD, &state.icon_data(hwnd)) }.as_bool() {
                added = true;
                break;
            }
            if attempt < 4 {
                thread::sleep(std::time::Duration::from_millis(100));
            }
        }
        if !added {
            let err = Error::from_thread();
            let _ = unsafe { DestroyWindow(hwnd) };
            return Err(
                format!("Shell_NotifyIconW failed to add the Driftless tray icon: {err}").into(),
            );
        }
        lock_shared(&state.shared).hwnd = Some(hwnd.0 as isize);
        if ready.send(Ok(())).is_ok() {
            let mut msg = MSG::default();
            while unsafe { GetMessageW(&mut msg, None, 0, 0) }.0 > 0 {
                unsafe {
                    let _ = TranslateMessage(&msg);
                    DispatchMessageW(&msg);
                }
            }
        }
        let alive = lock_shared(&state.shared).hwnd.is_some();
        if alive {
            let _ = unsafe { DestroyWindow(hwnd) };
        }
        Ok(())
    });
    let _ = unsafe { UnregisterClassW(class_name, Some(instance)) };
    result
}

unsafe extern "system" fn tray_window_proc(
    hwnd: HWND,
    message: u32,
    wparam: WPARAM,
    lparam: LPARAM,
) -> LRESULT {
    unsafe {
        if message == WM_NCCREATE {
            let create = &*(lparam.0 as *const CREATESTRUCTW);
            SetWindowLongPtrW(hwnd, GWLP_USERDATA, create.lpCreateParams as isize);
        }
        // The tray thread keeps this state alive through window destruction. Shared access also
        // permits reentrant messages from the popup menu's modal loop.
        let state = GetWindowLongPtrW(hwnd, GWLP_USERDATA) as *const TrayState<'_>;
        if let Some(state) = state.as_ref() {
            match message {
                TRAY_EVENT => match lparam.0 as u32 {
                    WM_LBUTTONUP | WM_LBUTTONDBLCLK => state.dispatch(WinTrayAction::ShowWindow),
                    WM_RBUTTONUP | WM_CONTEXTMENU => {
                        let checked = lock_shared(&state.shared).auto_stop_checked;
                        if let Some(action) = popup_action(hwnd, checked) {
                            state.dispatch(action);
                        }
                    }
                    _ => {}
                },
                UPDATE_TOOLTIP => {
                    let mut data = state.icon_data(hwnd);
                    data.uFlags = NIF_TIP;
                    let _ = Shell_NotifyIconW(NIM_MODIFY, &data);
                }
                WM_CLOSE => {
                    let _ = EndMenu();
                    let _ = DestroyWindow(hwnd);
                }
                WM_DESTROY => {
                    lock_shared(&state.shared).hwnd = None;
                    let _ = Shell_NotifyIconW(NIM_DELETE, &state.icon_data(hwnd));
                    PostQuitMessage(0);
                }
                msg if msg == state.taskbar_created => {
                    let _ = Shell_NotifyIconW(NIM_ADD, &state.icon_data(hwnd));
                }
                _ => return DefWindowProcW(hwnd, message, wparam, lparam),
            }
            return LRESULT(0);
        }
        DefWindowProcW(hwnd, message, wparam, lparam)
    }
}

fn popup_action(hwnd: HWND, checked: bool) -> Option<WinTrayAction> {
    unsafe {
        let mut cursor = POINT::default();
        GetCursorPos(&mut cursor).ok()?;
        let menu = CreatePopupMenu().ok()?;
        let command = (|| {
            AppendMenuW(menu, MF_STRING, SHOW_WINDOW, w!("显示 Driftless")).ok()?;
            AppendMenuW(menu, MF_STRING, STOP_STREAMING, w!("停止推流")).ok()?;
            AppendMenuW(
                menu,
                MF_STRING | if checked { MF_CHECKED } else { MF_UNCHECKED },
                TOGGLE_AUTO_STOP,
                w!("连入耳机时自动断开"),
            )
            .ok()?;
            AppendMenuW(menu, MF_SEPARATOR, 0, PCWSTR::null()).ok()?;
            AppendMenuW(menu, MF_STRING, QUIT_APP, w!("退出")).ok()?;
            let _ = SetForegroundWindow(hwnd);
            let command = TrackPopupMenu(
                menu,
                TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON,
                cursor.x,
                cursor.y,
                None,
                hwnd,
                None,
            );
            let _ = PostMessageW(Some(hwnd), WM_NULL, WPARAM(0), LPARAM(0));
            Some(command.0 as usize)
        })();
        let _ = DestroyMenu(menu);
        match command? {
            SHOW_WINDOW => Some(WinTrayAction::ShowWindow),
            STOP_STREAMING => Some(WinTrayAction::StopStreaming),
            TOGGLE_AUTO_STOP => Some(WinTrayAction::ToggleAutoStopOnAudioDevice),
            QUIT_APP => Some(WinTrayAction::QuitApp),
            _ => None,
        }
    }
}

fn flutter_window() -> Option<HWND> {
    unsafe extern "system" fn find_window(hwnd: HWND, lparam: LPARAM) -> BOOL {
        unsafe {
            let mut pid = 0;
            GetWindowThreadProcessId(hwnd, Some(&mut pid));
            if pid == GetCurrentProcessId() {
                let mut class = [0u16; 64];
                let len = GetClassNameW(hwnd, &mut class) as usize;
                if &class[..len] == w!("FLUTTER_RUNNER_WIN32_WINDOW").as_wide() {
                    *(lparam.0 as *mut Option<HWND>) = Some(hwnd);
                    return BOOL(0);
                }
            }
            BOOL(1)
        }
    }

    let mut hwnd = None;
    let _ = unsafe {
        EnumWindows(
            Some(find_window),
            LPARAM(std::ptr::from_mut(&mut hwnd) as isize),
        )
    };
    hwnd
}

fn restore_flutter_window() {
    if let Some(hwnd) = flutter_window() {
        unsafe {
            let command = if IsIconic(hwnd).as_bool() {
                SW_RESTORE
            } else {
                SW_SHOW
            };
            let _ = ShowWindow(hwnd, command);
            let _ = SetForegroundWindow(hwnd);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn fill_tooltip_truncates_utf16_safely_and_stops_at_nul() {
        let mut buf = [0u16; 128];
        fill_tooltip("Driftless\0hidden", &mut buf);
        assert_eq!(
            &buf[..9],
            "Driftless".encode_utf16().collect::<Vec<_>>().as_slice()
        );
        assert_eq!(buf[9], 0);

        let mut long_buf = [0u16; 128];
        let long = "🎵".repeat(80); // 2 UTF-16 code units each -> max 63 emojis (126 code units)
        fill_tooltip(&long, &mut long_buf);
        assert_eq!(long_buf[126], 0);
        assert_eq!(long_buf[127], 0);
        assert_ne!(long_buf[125], 0);
    }

    #[test]
    fn starts_updates_and_stops() {
        let has_shell_tray = unsafe { FindWindowW(w!("Shell_TrayWnd"), PCWSTR::null()) }.is_ok();
        match WinTrayHandle::start("Driftless Test", |_| {}) {
            Ok(tray) => {
                tray.set_tooltip("Driftless Running");
                tray.stop();
            }
            Err(_) if !has_shell_tray => {
                // Headless or UI-isolated session without Explorer Shell_TrayWnd.
            }
            Err(error) => {
                panic!("unexpected tray startup failure with Shell_TrayWnd present: {error}")
            }
        }
    }
}
