use std::net::{SocketAddr, UdpSocket};
use std::os::windows::io::AsRawSocket;

use windows::core::{s, BOOL, PCWSTR};
use windows::Win32::Foundation::{FreeLibrary, HANDLE, HMODULE};
use windows::Win32::Networking::WinSock::{
    AF_INET, AF_INET6, IN6_ADDR, IN6_ADDR_0, IN_ADDR, IN_ADDR_0, SOCKADDR, SOCKADDR_IN,
    SOCKADDR_IN6, SOCKADDR_IN6_0, SOCKET,
};
use windows::Win32::System::LibraryLoader::{GetProcAddress, LoadLibraryW};
use windows::Win32::System::SystemInformation::GetSystemDirectoryW;

#[repr(C)]
struct QosVersion {
    major_version: u16,
    minor_version: u16,
}

const QOS_TRAFFIC_TYPE_AUDIO_VIDEO: i32 = 3;
const QOS_NON_ADAPTIVE_FLOW: u32 = 0x0000_0002;

type CreateHandle = unsafe extern "system" fn(*const QosVersion, *mut HANDLE) -> BOOL;
type CloseHandle = unsafe extern "system" fn(HANDLE) -> BOOL;
type AddSocketToFlow =
    unsafe extern "system" fn(HANDLE, SOCKET, *const SOCKADDR, i32, u32, *mut u32) -> BOOL;
type RemoveSocketFromFlow = unsafe extern "system" fn(HANDLE, SOCKET, u32, u32) -> BOOL;
type ProcAddress = unsafe extern "system" fn() -> isize;

struct QwaveLibrary(HMODULE);

impl QwaveLibrary {
    fn load() -> Option<Self> {
        let mut path = [0u16; 260];
        let suffix = "\\qwave.dll\0";
        let len = unsafe { GetSystemDirectoryW(Some(&mut path)) } as usize;
        if len == 0 || len > path.len() - suffix.len() {
            return None;
        }
        for (target, unit) in path[len..].iter_mut().zip(suffix.encode_utf16()) {
            *target = unit;
        }
        unsafe { LoadLibraryW(PCWSTR(path.as_ptr())) }
            .ok()
            .map(Self)
    }
}

impl Drop for QwaveLibrary {
    fn drop(&mut self) {
        let _ = unsafe { FreeLibrary(self.0) };
    }
}

/// A best-effort qWAVE flow for an existing UDP socket.
pub struct WinQosFlow {
    _library: QwaveLibrary,
    handle: HANDLE,
    socket: SOCKET,
    flow_id: u32,
    close_handle: CloseHandle,
    remove_socket: RemoveSocketFromFlow,
}

// Moving the flow transfers exclusive ownership of the qWAVE handle and its loaded DLL reference.
// Neither resource has thread affinity, and the socket is only used as an opaque WinSock handle.
unsafe impl Send for WinQosFlow {}

impl WinQosFlow {
    /// Keep the UDP socket alive until the flow has been dropped.
    pub fn attach_udp_socket(socket: &UdpSocket, dest: SocketAddr) -> Option<Self> {
        let library = QwaveLibrary::load()?;
        // The named qwave.dll exports use these signatures from qos2.h.
        unsafe {
            let create_handle = std::mem::transmute::<ProcAddress, CreateHandle>(GetProcAddress(
                library.0,
                s!("QOSCreateHandle"),
            )?);
            let close_handle = std::mem::transmute::<ProcAddress, CloseHandle>(GetProcAddress(
                library.0,
                s!("QOSCloseHandle"),
            )?);
            let add_socket = std::mem::transmute::<ProcAddress, AddSocketToFlow>(GetProcAddress(
                library.0,
                s!("QOSAddSocketToFlow"),
            )?);
            let remove_socket = std::mem::transmute::<ProcAddress, RemoveSocketFromFlow>(
                GetProcAddress(library.0, s!("QOSRemoveSocketFromFlow"))?,
            );

            let version = QosVersion {
                major_version: 1,
                minor_version: 0,
            };
            let mut handle = HANDLE::default();
            if !create_handle(&version, &mut handle).as_bool() {
                return None;
            }

            let socket = SOCKET(socket.as_raw_socket() as usize);
            let mut flow = Self {
                _library: library,
                handle,
                socket,
                flow_id: 0,
                close_handle,
                remove_socket,
            };
            let ipv4;
            let ipv6;
            let dest = match dest {
                SocketAddr::V4(addr) => {
                    ipv4 = SOCKADDR_IN {
                        sin_family: AF_INET,
                        sin_port: addr.port().to_be(),
                        sin_addr: IN_ADDR {
                            S_un: IN_ADDR_0 {
                                S_addr: u32::from_ne_bytes(addr.ip().octets()),
                            },
                        },
                        sin_zero: [0; 8],
                    };
                    std::ptr::from_ref(&ipv4).cast()
                }
                SocketAddr::V6(addr) => {
                    ipv6 = SOCKADDR_IN6 {
                        sin6_family: AF_INET6,
                        sin6_port: addr.port().to_be(),
                        sin6_flowinfo: addr.flowinfo().to_be(),
                        sin6_addr: IN6_ADDR {
                            u: IN6_ADDR_0 {
                                Byte: addr.ip().octets(),
                            },
                        },
                        Anonymous: SOCKADDR_IN6_0 {
                            sin6_scope_id: addr.scope_id(),
                        },
                    };
                    std::ptr::from_ref(&ipv6).cast()
                }
            };

            let mut flow_id = 0;
            if !add_socket(
                handle,
                socket,
                dest,
                QOS_TRAFFIC_TYPE_AUDIO_VIDEO,
                QOS_NON_ADAPTIVE_FLOW,
                &mut flow_id,
            )
            .as_bool()
            {
                return None;
            }
            flow.flow_id = flow_id;
            Some(flow)
        }
    }
}

impl Drop for WinQosFlow {
    fn drop(&mut self) {
        unsafe {
            if self.flow_id != 0 {
                let _ = (self.remove_socket)(self.handle, self.socket, self.flow_id, 0);
            }
            let _ = (self.close_handle)(self.handle);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn attaches_best_effort_to_ipv4_and_ipv6_loopback() {
        for addr in ["127.0.0.1:0", "[::1]:0"] {
            let receiver = UdpSocket::bind(addr).unwrap();
            let sender = UdpSocket::bind(addr).unwrap();
            drop(WinQosFlow::attach_udp_socket(
                &sender,
                receiver.local_addr().unwrap(),
            ));
        }
    }
}
