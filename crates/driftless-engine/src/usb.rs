use std::collections::HashMap;
use std::io::{self, Read, Write};
use std::net::{Ipv4Addr, SocketAddr, TcpStream};
use std::sync::{Mutex, OnceLock};
use std::time::{Duration, Instant};

const ADB_SERVER: SocketAddr = SocketAddr::new(std::net::IpAddr::V4(Ipv4Addr::LOCALHOST), 5037);
const QUERY_TIMEOUT: Duration = Duration::from_millis(250);
const SHELL_TIMEOUT: Duration = Duration::from_secs(2);
const LAN_IP_TTL: Duration = Duration::from_secs(20);

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct UsbDevice {
    pub serial: String,
    pub model: String,
    pub state: String,
    pub known_name: Option<String>,
    /// IPv4 addresses the device itself reports (via `adb shell ip`), used to recognise that a
    /// USB device and a LAN-discovered receiver are the same machine. Filled in asynchronously:
    /// empty until the first lookup for this serial completes.
    pub lan_ips: Vec<String>,
}

pub fn list_usb_devices() -> Vec<UsbDevice> {
    attach_lan_ips(query_devices(), lan_ip_cache())
}

struct LanIps {
    ips: Vec<String>,
    checked: Option<Instant>,
    refreshing: bool,
}

fn lan_ip_cache() -> &'static Mutex<HashMap<String, LanIps>> {
    static CACHE: OnceLock<Mutex<HashMap<String, LanIps>>> = OnceLock::new();
    CACHE.get_or_init(Default::default)
}

/// Returns cached addresses immediately and refreshes stale ones on a background thread, so the
/// 0.5 Hz UI poll never waits on an `adb shell` round trip.
fn attach_lan_ips(
    devices: io::Result<Vec<UsbDevice>>,
    cache: &'static Mutex<HashMap<String, LanIps>>,
) -> Vec<UsbDevice> {
    let Ok(mut devices) = devices else {
        return Vec::new();
    };
    let mut entries = cache.lock().unwrap();
    entries.retain(|serial, _| devices.iter().any(|device| device.serial == *serial));
    for device in devices.iter_mut().filter(|device| device.state == "device") {
        let entry = entries.entry(device.serial.clone()).or_insert(LanIps {
            ips: Vec::new(),
            checked: None,
            refreshing: false,
        });
        if !entry.refreshing && entry.checked.is_none_or(|at| at.elapsed() >= LAN_IP_TTL) {
            entry.refreshing = true;
            let serial = device.serial.clone();
            let spawned = std::thread::Builder::new()
                .name("usb-lan-ips".into())
                .spawn(move || {
                    let ips = query_lan_ips(&serial);
                    if let Some(entry) = cache.lock().unwrap().get_mut(&serial) {
                        if let Ok(ips) = ips {
                            entry.ips = ips;
                        }
                        entry.checked = Some(Instant::now());
                        entry.refreshing = false;
                    }
                });
            if spawned.is_err() {
                entry.refreshing = false;
            }
        }
        device.lan_ips = entry.ips.clone();
    }
    devices
}

fn query_lan_ips(serial: &str) -> io::Result<Vec<String>> {
    let mut socket = connect_server(SHELL_TIMEOUT, false)?;
    send_request(&mut socket, &format!("host:transport:{serial}"))?;
    read_status(&mut socket)?;
    send_request(&mut socket, "shell:ip -o -4 addr show")?;
    read_status(&mut socket)?;
    let mut output = String::new();
    socket.take(64 * 1024).read_to_string(&mut output)?;
    Ok(parse_ipv4_addrs(&output))
}

/// Parses `ip -o -4 addr show` lines such as
/// `20: wlan0    inet 192.168.31.168/24 brd 192.168.31.255 scope global wlan0`.
fn parse_ipv4_addrs(output: &str) -> Vec<String> {
    let mut ips = Vec::new();
    for line in output.lines() {
        let mut fields = line.split_whitespace();
        while let Some(field) = fields.next() {
            if field != "inet" {
                continue;
            }
            let ip = fields
                .next()
                .and_then(|addr| addr.split('/').next())
                .and_then(|addr| addr.parse::<Ipv4Addr>().ok())
                .filter(|ip| !ip.is_loopback() && !ip.is_link_local() && !ip.is_unspecified());
            if let Some(ip) = ip.map(|ip| ip.to_string()).filter(|ip| !ips.contains(ip)) {
                ips.push(ip);
            }
        }
    }
    ips
}

fn query_devices() -> io::Result<Vec<UsbDevice>> {
    let mut socket = connect_server(QUERY_TIMEOUT, true)?;
    send_request(&mut socket, "host:devices-l")?;
    read_status(&mut socket)?;
    Ok(parse_devices_l(&read_string(&mut socket)?))
}

fn parse_devices_l(devices: &str) -> Vec<UsbDevice> {
    devices
        .lines()
        .filter_map(|line| {
            let mut fields = line.split_whitespace();
            let serial = fields.next()?;
            let state = fields.next()?;
            if !is_usb_serial(serial) {
                return None;
            }
            let mut model = None;
            let mut device = None;
            for field in fields {
                if let Some(value) = field
                    .strip_prefix("model:")
                    .filter(|value| !value.is_empty())
                {
                    model = Some(value);
                } else if let Some(value) = field
                    .strip_prefix("device:")
                    .filter(|value| !value.is_empty())
                {
                    device = Some(value);
                }
            }
            Some(UsbDevice {
                serial: serial.into(),
                model: model
                    .or(device)
                    .map_or_else(|| serial.into(), |value| value.replace('_', " ")),
                state: state.into(),
                known_name: None,
                lan_ips: Vec::new(),
            })
        })
        .collect()
}

fn is_usb_serial(serial: &str) -> bool {
    !serial.is_empty()
        && !serial.chars().any(char::is_whitespace)
        && !serial.contains(':')
        && !serial.contains("._adb-tls-")
        && !serial.contains("._adb._tcp")
        && !serial.starts_with("emulator-")
}

pub struct UsbForwardGuard {
    serial: String,
    local_port: u16,
}

impl UsbForwardGuard {
    pub fn open(serial: &str, remote_port: u16) -> io::Result<Self> {
        if !is_usb_serial(serial) {
            return Err(io::Error::new(
                io::ErrorKind::InvalidInput,
                "invalid USB ADB serial",
            ));
        }
        let mut socket = connect_server(QUERY_TIMEOUT, true)?;
        send_request(
            &mut socket,
            &format!("host-serial:{serial}:forward:tcp:0;tcp:{remote_port}"),
        )?;
        let local_port = read_forward_port(&mut socket)?;
        Ok(Self {
            serial: serial.into(),
            local_port,
        })
    }

    pub fn local_addr(&self) -> SocketAddr {
        (Ipv4Addr::LOCALHOST, self.local_port).into()
    }
}

impl Drop for UsbForwardGuard {
    fn drop(&mut self) {
        if let Ok(mut socket) = connect_server(Duration::from_millis(200), false) {
            let request = format!(
                "host-serial:{}:killforward:tcp:{}",
                self.serial, self.local_port
            );
            if send_request(&mut socket, &request).is_ok() && read_status(&mut socket).is_ok() {
                let _ = read_status(&mut socket);
            }
        }
    }
}

fn connect_server(timeout: Duration, start_if_refused: bool) -> io::Result<TcpStream> {
    let connect = || TcpStream::connect_timeout(&ADB_SERVER, timeout);
    let socket = match connect() {
        Err(error) if start_if_refused && error.kind() == io::ErrorKind::ConnectionRefused => {
            if try_start_server() {
                connect()?
            } else {
                return Err(error);
            }
        }
        result => result?,
    };
    socket.set_read_timeout(Some(timeout))?;
    socket.set_write_timeout(Some(timeout))?;
    Ok(socket)
}

fn send_request(socket: &mut TcpStream, request: &str) -> io::Result<()> {
    let len = u16::try_from(request.len())
        .map_err(|_| io::Error::new(io::ErrorKind::InvalidInput, "ADB request too long"))?;
    socket.write_all(format!("{len:04X}{request}").as_bytes())
}

fn read_word(reader: &mut impl Read) -> io::Result<[u8; 4]> {
    let mut bytes = [0; 4];
    reader.read_exact(&mut bytes)?;
    Ok(bytes)
}

fn read_status(reader: &mut impl Read) -> io::Result<()> {
    match &read_word(reader)? {
        b"OKAY" => Ok(()),
        b"FAIL" => Err(adb_error(read_string(reader)?)),
        _ => Err(io::Error::new(
            io::ErrorKind::InvalidData,
            "invalid ADB status",
        )),
    }
}

fn read_string(reader: &mut impl Read) -> io::Result<String> {
    let prefix = read_word(reader)?;
    read_string_with_prefix(reader, prefix)
}

fn read_string_with_prefix(reader: &mut impl Read, prefix: [u8; 4]) -> io::Result<String> {
    let len = std::str::from_utf8(&prefix)
        .ok()
        .filter(|text| text.bytes().all(|byte| byte.is_ascii_hexdigit()))
        .and_then(|text| u16::from_str_radix(text, 16).ok())
        .ok_or_else(|| io::Error::new(io::ErrorKind::InvalidData, "invalid ADB response length"))?;
    let mut bytes = vec![0; usize::from(len)];
    reader.read_exact(&mut bytes)?;
    String::from_utf8(bytes).map_err(|error| io::Error::new(io::ErrorKind::InvalidData, error))
}

fn read_forward_port(reader: &mut impl Read) -> io::Result<u16> {
    read_status(reader)?;
    let port = match read_word(reader)? {
        prefix if &prefix == b"OKAY" => read_string(reader)?,
        prefix if &prefix == b"FAIL" => return Err(adb_error(read_string(reader)?)),
        prefix => read_string_with_prefix(reader, prefix)?,
    };
    port.parse::<u16>()
        .ok()
        .filter(|port| *port != 0)
        .ok_or_else(|| io::Error::new(io::ErrorKind::InvalidData, "invalid ADB forward port"))
}

fn adb_error(message: String) -> io::Error {
    // adb answers a forward for a device that was just unplugged with an empty FAIL, which
    // would otherwise be a fatal error with no text instead of a retryable disconnect.
    if message.is_empty() {
        return io::Error::new(
            io::ErrorKind::NotConnected,
            "USB 设备已断开，请检查数据线与 USB 调试",
        );
    }
    let kind = match message.as_str() {
        "device offline" | "no devices/emulators found" => io::ErrorKind::NotConnected,
        text if text.starts_with("device '") && text.ends_with("' not found") => {
            io::ErrorKind::NotConnected
        }
        _ => io::ErrorKind::Other,
    };
    io::Error::new(kind, message)
}

#[cfg(not(target_os = "windows"))]
fn try_start_server() -> bool {
    false
}

#[cfg(target_os = "windows")]
fn try_start_server() -> bool {
    use std::os::windows::process::CommandExt;
    use std::process::{Command, Stdio};
    use std::sync::Mutex;
    use std::time::Instant;

    const CREATE_NO_WINDOW: u32 = 0x0800_0000;
    static LAST_ATTEMPT: Mutex<Option<Instant>> = Mutex::new(None);
    let now = Instant::now();
    {
        let mut last = LAST_ATTEMPT.lock().unwrap();
        if last.is_some_and(|time| now.saturating_duration_since(time) < Duration::from_secs(30)) {
            return false;
        }
        *last = Some(now);
    }

    let Some(adb) = find_adb() else { return false };
    let Ok(mut child) = Command::new(adb)
        .arg("start-server")
        .creation_flags(CREATE_NO_WINDOW)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
    else {
        return false;
    };
    let deadline = Instant::now() + Duration::from_secs(3);
    while Instant::now() < deadline {
        match child.try_wait() {
            Ok(Some(_)) => return true,
            Ok(None) => std::thread::sleep(Duration::from_millis(25)),
            Err(_) => break,
        }
    }
    let _ = child.kill();
    let _ = child.wait();
    true
}

#[cfg(target_os = "windows")]
fn find_adb() -> Option<std::path::PathBuf> {
    use std::{env, path::PathBuf};

    let path = env::var_os("PATH").unwrap_or_default();
    let sdk_roots = ["ANDROID_HOME", "ANDROID_SDK_ROOT"]
        .into_iter()
        .filter_map(env::var_os)
        .map(PathBuf::from)
        .chain(env::var_os("LOCALAPPDATA").map(|dir| PathBuf::from(dir).join("Android/Sdk")))
        .chain([PathBuf::from("D:/Develop/Android/Sdk")]);
    env::split_paths(&path)
        .chain(sdk_roots.map(|root| root.join("platform-tools")))
        .chain(
            env::current_exe()
                .ok()
                .and_then(|exe| exe.parent().map(PathBuf::from)),
        )
        .map(|dir| dir.join("adb.exe"))
        .find(|path| path.is_file())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn retains_cached_lan_ips_when_listing_devices_fails() {
        static CACHE: OnceLock<Mutex<HashMap<String, LanIps>>> = OnceLock::new();
        let cache = CACHE.get_or_init(|| {
            Mutex::new(HashMap::from([(
                "usb-device".into(),
                LanIps {
                    ips: vec!["192.168.0.10".into()],
                    checked: Some(Instant::now()),
                    refreshing: false,
                },
            )]))
        });
        assert!(attach_lan_ips(Err(io::ErrorKind::TimedOut.into()), cache).is_empty());
        assert_eq!(cache.lock().unwrap()["usb-device"].ips, ["192.168.0.10"]);
        assert!(attach_lan_ips(Ok(Vec::new()), cache).is_empty());
        assert!(cache.lock().unwrap().is_empty());
    }

    #[test]
    fn lists_usb_devices_with_state_and_model_fallback() {
        let devices = parse_devices_l(concat!(
            "8e831fb8\tdevice product:PKX110 model:PKX110 device:OP5D55L1\n",
            "adb-8e831fb8-HuwAhR._adb-tls-connect._tcp device model:PKX110\n",
            "wireless._adb._tcp device\n",
            "192.168.0.10:5555 device\n",
            "emulator-5554 device\n",
        ));
        assert_eq!(
            devices,
            [UsbDevice {
                serial: "8e831fb8".into(),
                model: "PKX110".into(),
                state: "device".into(),
                known_name: None,
                lan_ips: Vec::new(),
            }]
        );

        assert_eq!(
            parse_devices_l("unauth unauthorized\noffline offline device:Pixel_8\n"),
            [
                UsbDevice {
                    serial: "unauth".into(),
                    model: "unauth".into(),
                    state: "unauthorized".into(),
                    known_name: None,
                    lan_ips: Vec::new(),
                },
                UsbDevice {
                    serial: "offline".into(),
                    model: "Pixel 8".into(),
                    state: "offline".into(),
                    known_name: None,
                    lan_ips: Vec::new(),
                },
            ]
        );
    }

    #[test]
    fn parses_device_ipv4_addresses_and_skips_loopback_and_link_local() {
        let output = concat!(
            "1: lo    inet 127.0.0.1/8 scope host lo\\       valid_lft forever\n",
            "20: wlan0    inet 192.168.31.168/24 brd 192.168.31.255 scope global wlan0\n",
            "21: rndis0    inet 169.254.3.4/16 scope link rndis0\n",
            "22: wlan1    inet 192.168.31.168/24 scope global wlan1\n",
            "23: rndis1    inet 192.168.42.129/24 scope global rndis1\n",
        );
        assert_eq!(
            parse_ipv4_addrs(output),
            ["192.168.31.168", "192.168.42.129"]
        );
        assert!(parse_ipv4_addrs("").is_empty());
    }

    #[test]
    fn reads_both_adb_forward_success_responses() {
        for mut response in [b"OKAYOKAY000554321".as_slice(), b"OKAY000554321".as_slice()] {
            assert_eq!(read_forward_port(&mut response).unwrap(), 54321);
        }
    }

    #[test]
    fn reports_adb_forward_errors_and_invalid_ports() {
        for mut response in [b"FAIL0004oops".as_slice(), b"OKAYFAIL0004oops".as_slice()] {
            assert_eq!(
                read_forward_port(&mut response).unwrap_err().to_string(),
                "oops"
            );
        }
        let mut detached = b"OKAYFAIL001Bdevice '8e831fb8' not found".as_slice();
        assert_eq!(
            read_forward_port(&mut detached).unwrap_err().kind(),
            io::ErrorKind::NotConnected
        );
        let mut unplugged = b"FAIL0000".as_slice();
        let error = read_forward_port(&mut unplugged).unwrap_err();
        assert_eq!(error.kind(), io::ErrorKind::NotConnected);
        assert!(!error.to_string().is_empty());
        let mut offline = b"FAIL000Edevice offline".as_slice();
        assert_eq!(
            read_forward_port(&mut offline).unwrap_err().kind(),
            io::ErrorKind::NotConnected
        );
        for mut response in [
            b"OKAY00010".as_slice(),
            b"OKAY000565536".as_slice(),
            b"OKAYBAD!".as_slice(),
        ] {
            assert_eq!(
                read_forward_port(&mut response).unwrap_err().kind(),
                io::ErrorKind::InvalidData
            );
        }
    }
}
