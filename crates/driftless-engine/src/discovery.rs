use crate::transport::{stopped, Worker};
use if_addrs::IfAddr;
use mdns_sd::{ResolvedService, ServiceDaemon, ServiceEvent, ServiceInfo};
use serde::{Deserialize, Serialize};
use socket2::{Domain, Protocol, Socket, Type};
use std::collections::HashMap;
use std::io;
use std::net::{IpAddr, Ipv4Addr, Ipv6Addr, SocketAddr, SocketAddrV4, UdpSocket};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex, RwLock};
use std::thread;
use std::time::{Duration, Instant};

pub const MDNS_SERVICE_TYPE: &str = "_driftless._tcp.local.";
pub const DISCOVERY_UDP_PORT: u16 = 19481;
const EVENT_TIMEOUT: Duration = Duration::from_millis(150);
const UDP_POLL_INTERVAL: Duration = Duration::from_millis(20);
const PROBE_RETRY: Duration = Duration::from_millis(300);
const PROBE_INTERVAL: Duration = Duration::from_millis(2500);
const ANNOUNCE_INTERVAL: Duration = Duration::from_secs(4);
const UDP_EXPIRY: Duration = Duration::from_secs(10);
const MAX_PACKET_SIZE: usize = 1024;
const PROBE: &[u8] = br#"{"kind":"probe","v":1}"#;

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
pub struct DiscoveredReceiver {
    pub fullname: String,
    pub name: String,
    pub host: String,
    pub port: u16,
    pub fingerprint: String,
    pub pubkey_b64: String,
    pub trusted: bool,
}

/// Latest announce datagram shared with the UDP responder so a rename takes effect immediately.
struct Announce {
    packet: Mutex<Vec<u8>>,
    resend: AtomicBool,
}

pub struct MdnsAdvertiser {
    daemon: Option<ServiceDaemon>,
    fullname: Arc<Mutex<String>>,
    udp_worker: Option<Worker>,
    rename_worker: Option<Worker>,
}

fn sanitize_instance(name: &str) -> String {
    let mut instance = name.trim().replace(['.', '\\'], "-");
    instance.retain(|ch| !ch.is_control());
    instance.truncate(instance.floor_char_boundary(48));
    if instance.trim().is_empty() {
        instance = "Driftless".into();
    }
    instance
}

fn truncate_device_name(name: &str) -> &str {
    &name[..name.floor_char_boundary(250)]
}

impl MdnsAdvertiser {
    /// `name` is polled so renaming the device re-announces over UDP and mDNS without a restart.
    pub fn start(
        name: impl Fn() -> String + Send + 'static,
        port: u16,
        fingerprint: &str,
        pubkey_b64: &str,
    ) -> io::Result<Self> {
        let initial = name();
        let instance = sanitize_instance(&initial);
        let local_ipv4 = detect_local_ipv4();
        let mut receiver = DiscoveredReceiver {
            fullname: format!("{instance}.{MDNS_SERVICE_TYPE}"),
            name: truncate_device_name(&initial).into(),
            host: local_ipv4.map(|ip| ip.to_string()).unwrap_or_default(),
            port,
            fingerprint: fingerprint.into(),
            pubkey_b64: pubkey_b64.into(),
            trusted: false,
        };
        let udp = start_udp_responder(
            SocketAddrV4::new(Ipv4Addr::UNSPECIFIED, DISCOVERY_UDP_PORT),
            SocketAddrV4::new(Ipv4Addr::BROADCAST, DISCOVERY_UDP_PORT),
            &receiver,
        );
        let (udp_worker, announce) = match udp {
            Ok((worker, _, announce)) => (Some(worker), Some(announce)),
            Err(_) => (None, None),
        };
        let (daemon, fullname) = match Self::register_mdns(&instance, &receiver) {
            Ok((daemon, fullname)) => (Some(daemon), fullname),
            Err(error) if udp_worker.is_none() => return Err(error),
            Err(_) => (None, receiver.fullname.clone()),
        };
        let fullname = Arc::new(Mutex::new(fullname));
        let rename_worker = Worker::spawn("discovery-rename", {
            let daemon = daemon.clone();
            let fullname = Arc::clone(&fullname);
            move |stop| {
                while !stopped(stop) {
                    thread::sleep(UDP_POLL_INTERVAL);
                    let current = name();
                    let device_name = truncate_device_name(&current);
                    if device_name == receiver.name {
                        continue;
                    }
                    let instance = sanitize_instance(&current);
                    receiver.name = device_name.into();
                    receiver.fullname = format!("{instance}.{MDNS_SERVICE_TYPE}");
                    if let Some(announce) = &announce {
                        if let Ok(packet) = build_announce(&receiver) {
                            *announce.packet.lock().unwrap() = packet;
                            announce.resend.store(true, Ordering::Release);
                        }
                    }
                    if let Some(daemon) = &daemon {
                        let mut fullname = fullname.lock().unwrap();
                        if let Ok(done) = daemon.unregister(&fullname) {
                            let _ = done.recv_timeout(EVENT_TIMEOUT);
                        }
                        if let Ok(next) = register_service(daemon, &instance, &receiver) {
                            *fullname = next;
                        }
                    }
                }
            }
        })
        .ok();
        Ok(Self {
            daemon,
            fullname,
            udp_worker,
            rename_worker,
        })
    }

    fn register_mdns(
        instance: &str,
        receiver: &DiscoveredReceiver,
    ) -> io::Result<(ServiceDaemon, String)> {
        let daemon = mdns_daemon()?;
        match register_service(&daemon, instance, receiver) {
            Ok(fullname) => Ok((daemon, fullname)),
            Err(error) => {
                shutdown(&daemon);
                Err(error)
            }
        }
    }
}

fn register_service(
    daemon: &ServiceDaemon,
    instance: &str,
    receiver: &DiscoveredReceiver,
) -> io::Result<String> {
    let host_name = format!(
        "driftless-{}.local.",
        receiver.fingerprint.to_ascii_lowercase()
    );
    let local_ipv4 = receiver.host.as_str();
    let mut properties = vec![
        ("ver", "1"),
        ("name", receiver.name.as_str()),
        ("fp", receiver.fingerprint.as_str()),
        ("pk", receiver.pubkey_b64.as_str()),
    ];
    if !local_ipv4.is_empty() {
        properties.push(("ip4", local_ipv4));
    }
    let mut service = ServiceInfo::new(
        MDNS_SERVICE_TYPE,
        instance,
        &host_name,
        local_ipv4,
        receiver.port,
        &properties[..],
    )
    .map_err(io::Error::other)?;
    if local_ipv4.is_empty() {
        service = service.enable_addr_auto();
    }
    let fullname = service.get_fullname().into();
    daemon.register(service).map_err(io::Error::other)?;
    Ok(fullname)
}

impl Drop for MdnsAdvertiser {
    fn drop(&mut self) {
        drop(self.rename_worker.take());
        drop(self.udp_worker.take());
        if let Some(daemon) = &self.daemon {
            if let Ok(done) = daemon.unregister(&self.fullname.lock().unwrap()) {
                let _ = done.recv_timeout(EVENT_TIMEOUT);
            }
            shutdown(daemon);
        }
    }
}

pub struct MdnsBrowser {
    mdns: Option<(ServiceDaemon, Worker)>,
    _udp_worker: Worker,
    refresh_requested: Arc<AtomicBool>,
    receivers: Receivers,
}

#[derive(Default)]
struct DiscoveredEntry {
    mdns: Option<DiscoveredReceiver>,
    udp: Option<(Instant, DiscoveredReceiver)>,
}

type Receivers = Arc<RwLock<HashMap<String, DiscoveredEntry>>>;

fn receiver_key(receiver: &DiscoveredReceiver) -> &str {
    if receiver.pubkey_b64.is_empty() {
        &receiver.fullname
    } else {
        &receiver.pubkey_b64
    }
}

impl MdnsBrowser {
    pub fn start(local_pubkey_b64: String) -> io::Result<Self> {
        let passive = udp_socket(Ipv4Addr::UNSPECIFIED, DISCOVERY_UDP_PORT, true).ok();
        Self::start_on_port(
            local_pubkey_b64,
            SocketAddrV4::new(Ipv4Addr::BROADCAST, DISCOVERY_UDP_PORT),
            passive,
            true,
        )
    }

    fn start_on_port(
        local_pubkey_b64: String,
        target: SocketAddrV4,
        passive: Option<UdpSocket>,
        enable_mdns: bool,
    ) -> io::Result<Self> {
        let receivers = Receivers::default();
        let refresh_requested = Arc::new(AtomicBool::new(false));
        let fallback = udp_socket(Ipv4Addr::UNSPECIFIED, 0, false)?;
        let udp_worker = Worker::spawn("udp-discovery-browser", {
            let receivers = Arc::clone(&receivers);
            let refresh_requested = Arc::clone(&refresh_requested);
            let local_pubkey_b64 = local_pubkey_b64.clone();
            move |stop| {
                run_udp_browser(
                    stop,
                    &refresh_requested,
                    &receivers,
                    &local_pubkey_b64,
                    target,
                    &fallback,
                    passive.as_ref(),
                );
            }
        })?;
        let mdns = enable_mdns
            .then(|| Self::browse_mdns(local_pubkey_b64, Arc::clone(&receivers)).ok())
            .flatten();
        Ok(Self {
            mdns,
            _udp_worker: udp_worker,
            refresh_requested,
            receivers,
        })
    }

    fn browse_mdns(
        local_pubkey_b64: String,
        receivers: Receivers,
    ) -> io::Result<(ServiceDaemon, Worker)> {
        let daemon = mdns_daemon()?;
        let events = match daemon.browse(MDNS_SERVICE_TYPE) {
            Ok(events) => events,
            Err(error) => {
                shutdown(&daemon);
                return Err(io::Error::other(error));
            }
        };
        let worker = Worker::spawn("mdns-browser", move |stop| {
            while !stopped(stop) {
                match events.recv_timeout(EVENT_TIMEOUT) {
                    Ok(ServiceEvent::ServiceResolved(info)) => {
                        if let Some(receiver) = resolved(&info, &local_pubkey_b64) {
                            let key = receiver_key(&receiver).to_owned();
                            receivers.write().unwrap().entry(key).or_default().mdns =
                                Some(receiver);
                        }
                    }
                    Ok(ServiceEvent::ServiceRemoved(_, fullname)) => {
                        receivers.write().unwrap().retain(|_, entry| {
                            if entry
                                .mdns
                                .as_ref()
                                .is_some_and(|receiver| receiver.fullname == fullname)
                            {
                                entry.mdns = None;
                            }
                            entry.mdns.is_some() || entry.udp.is_some()
                        });
                    }
                    Ok(ServiceEvent::SearchStopped(_)) => break,
                    _ => {}
                }
            }
        })
        .inspect_err(|_| shutdown(&daemon))?;
        Ok((daemon, worker))
    }

    pub fn refresh(&self) {
        self.refresh_requested.store(true, Ordering::Release);
    }

    pub fn list(&self) -> Vec<DiscoveredReceiver> {
        let mut receivers: Vec<_> = self
            .receivers
            .read()
            .unwrap()
            .values()
            .filter_map(|entry| {
                if let Some((_, receiver)) = &entry.udp {
                    let mut receiver = receiver.clone();
                    if let Some(mdns) = &entry.mdns {
                        receiver.fullname.clone_from(&mdns.fullname);
                    }
                    Some(receiver)
                } else {
                    entry.mdns.clone()
                }
            })
            .collect();
        receivers.sort_by(|a, b| a.name.cmp(&b.name).then_with(|| a.host.cmp(&b.host)));
        receivers
    }
}

impl Drop for MdnsBrowser {
    fn drop(&mut self) {
        if let Some((daemon, worker)) = self.mdns.take() {
            drop(worker);
            shutdown(&daemon);
        }
    }
}

#[derive(Deserialize, Serialize)]
#[serde(tag = "kind", rename_all = "lowercase")]
enum DiscoveryMessage {
    Probe {
        v: u8,
    },
    Announce {
        v: u8,
        name: String,
        port: u16,
        fp: String,
        pk: String,
        #[serde(skip_serializing_if = "Option::is_none")]
        ip4: Option<String>,
    },
    Bye {
        v: u8,
        pk: String,
    },
}

fn udp_socket(ip: Ipv4Addr, port: u16, reuse: bool) -> io::Result<UdpSocket> {
    let socket = Socket::new(Domain::IPV4, Type::DGRAM, Some(Protocol::UDP))?;
    socket.set_reuse_address(reuse)?;
    socket.set_broadcast(true)?;
    socket.set_nonblocking(true)?;
    socket.bind(&SocketAddrV4::new(ip, port).into())?;
    Ok(socket.into())
}

fn read_packets(socket: &UdpSocket, mut handle: impl FnMut(DiscoveryMessage, SocketAddr)) {
    let mut packet = [0; MAX_PACKET_SIZE + 1];
    for _ in 0..32 {
        let Ok((len, src)) = socket.recv_from(&mut packet) else {
            break;
        };
        if len <= MAX_PACKET_SIZE {
            if let Ok(message) = serde_json::from_slice(&packet[..len]) {
                handle(message, src);
            }
        }
    }
}

fn broadcast_packet(socket: &UdpSocket, target: SocketAddrV4, packet: &[u8]) {
    for (_, broadcast) in discovery_interfaces(target) {
        if broadcast != *target.ip() {
            let _ = socket.send_to(packet, (broadcast, target.port()));
        }
    }
    let _ = socket.send_to(packet, target);
}

fn build_announce(receiver: &DiscoveredReceiver) -> io::Result<Vec<u8>> {
    let mut name = receiver.name.as_str();
    let announce = loop {
        let packet = serde_json::to_vec(&DiscoveryMessage::Announce {
            v: 1,
            name: name.into(),
            port: receiver.port,
            fp: receiver.fingerprint.clone(),
            pk: receiver.pubkey_b64.clone(),
            ip4: (!receiver.host.is_empty()).then(|| receiver.host.clone()),
        })?;
        if packet.len() <= MAX_PACKET_SIZE || name.is_empty() {
            break packet;
        }
        // JSON escapes can expand the name beyond the datagram budget.
        name = &name[..name.floor_char_boundary(name.len() / 2)];
    };
    if announce.len() > MAX_PACKET_SIZE {
        return Err(io::Error::new(
            io::ErrorKind::InvalidInput,
            "discovery message exceeds 1024 bytes",
        ));
    }
    Ok(announce)
}

fn start_udp_responder(
    bind: SocketAddrV4,
    target: SocketAddrV4,
    receiver: &DiscoveredReceiver,
) -> io::Result<(Worker, SocketAddr, Arc<Announce>)> {
    let announce = Arc::new(Announce {
        packet: Mutex::new(build_announce(receiver)?),
        resend: AtomicBool::new(false),
    });
    let bye = serde_json::to_vec(&DiscoveryMessage::Bye {
        v: 1,
        pk: receiver.pubkey_b64.clone(),
    })?;
    if bye.len() > MAX_PACKET_SIZE {
        return Err(io::Error::new(
            io::ErrorKind::InvalidInput,
            "discovery message exceeds 1024 bytes",
        ));
    }
    let socket = udp_socket(*bind.ip(), bind.port(), true)?;
    let local_addr = socket.local_addr()?;
    let worker = Worker::spawn("udp-discovery-responder", {
        let announce = Arc::clone(&announce);
        move |stop| {
            let mut next_announce = Instant::now();
            while !stopped(stop) {
                read_packets(&socket, |message, src| {
                    if matches!(message, DiscoveryMessage::Probe { v: 1 }) {
                        let packet = announce.packet.lock().unwrap().clone();
                        let _ = socket.send_to(&packet, src);
                    }
                });
                if announce.resend.swap(false, Ordering::AcqRel) || Instant::now() >= next_announce
                {
                    let packet = announce.packet.lock().unwrap().clone();
                    broadcast_packet(&socket, target, &packet);
                    next_announce = Instant::now() + ANNOUNCE_INTERVAL;
                }
                thread::sleep(UDP_POLL_INTERVAL);
            }
            broadcast_packet(&socket, target, &bye);
        }
    })?;
    Ok((worker, local_addr, announce))
}

fn discovery_interfaces(target: SocketAddrV4) -> Vec<(Ipv4Addr, Ipv4Addr)> {
    #[cfg(test)]
    if target.ip().is_loopback() {
        return vec![(*target.ip(), *target.ip())];
    }
    let _ = target;
    lan_ipv4_interfaces()
}

fn send_probes(
    target: SocketAddrV4,
    sockets: &mut HashMap<Ipv4Addr, UdpSocket>,
    fallback: &UdpSocket,
) {
    let interfaces = discovery_interfaces(target);
    sockets.retain(|ip, _| interfaces.iter().any(|(local, _)| local == ip));
    for (ip, broadcast) in interfaces {
        if let std::collections::hash_map::Entry::Vacant(entry) = sockets.entry(ip) {
            if let Ok(socket) = udp_socket(ip, 0, false) {
                entry.insert(socket);
            }
        }
        if let Some(socket) = sockets.get(&ip) {
            if broadcast != *target.ip() {
                let _ = socket.send_to(PROBE, (broadcast, target.port()));
            }
            let _ = socket.send_to(PROBE, target);
        }
    }
    if sockets.is_empty() {
        // Android can restrict interface enumeration while allowing IPv4 sockets.
        let _ = fallback.send_to(PROBE, target);
    }
}

fn run_udp_browser(
    stop: &AtomicBool,
    refresh_requested: &AtomicBool,
    receivers: &Receivers,
    local_pubkey_b64: &str,
    target: SocketAddrV4,
    fallback: &UdpSocket,
    passive: Option<&UdpSocket>,
) {
    let mut sockets = HashMap::new();
    let mut next_probe = Instant::now();
    let mut startup_retry = Some(next_probe + PROBE_RETRY);
    while !stopped(stop) {
        let now = Instant::now();
        let periodic = now >= next_probe;
        if periodic {
            next_probe = now + PROBE_INTERVAL;
        }
        let retry = startup_retry.is_some_and(|deadline| now >= deadline);
        if retry {
            startup_retry = None;
        }
        if refresh_requested.swap(false, Ordering::AcqRel) || periodic || retry {
            send_probes(target, &mut sockets, fallback);
        }
        for socket in sockets.values().chain([fallback]).chain(passive) {
            read_packets(socket, |message, src| {
                handle_discovery_message(message, src, local_pubkey_b64, target, receivers);
            });
        }
        receivers.write().unwrap().retain(|_, entry| {
            if entry
                .udp
                .as_ref()
                .is_some_and(|(last_seen, _)| last_seen.elapsed() >= UDP_EXPIRY)
            {
                entry.udp = None;
            }
            entry.mdns.is_some() || entry.udp.is_some()
        });
        thread::sleep(UDP_POLL_INTERVAL);
    }
}

fn handle_discovery_message(
    message: DiscoveryMessage,
    src: SocketAddr,
    local_pubkey_b64: &str,
    target: SocketAddrV4,
    receivers: &Receivers,
) {
    match message {
        DiscoveryMessage::Announce {
            v: 1,
            name,
            port,
            fp,
            pk,
            ip4,
        } if pk != local_pubkey_b64 && !pk.is_empty() && port != 0 => {
            let IpAddr::V4(src_ip) = src.ip() else { return };
            let host = if is_usable_lan_ipv4(src_ip)
                || cfg!(test) && src_ip == *target.ip() && src_ip.is_loopback()
            {
                src_ip
            } else if let Some(ip) = ip4
                .and_then(|ip| ip.parse().ok())
                .filter(|ip| is_usable_lan_ipv4(*ip))
            {
                ip
            } else {
                return;
            };
            let receiver = DiscoveredReceiver {
                fullname: format!("{pk}.{MDNS_SERVICE_TYPE}"),
                name,
                host: host.to_string(),
                port,
                fingerprint: fp,
                pubkey_b64: pk.clone(),
                trusted: false,
            };
            receivers.write().unwrap().entry(pk).or_default().udp =
                Some((Instant::now(), receiver));
        }
        DiscoveryMessage::Bye { v: 1, pk } if pk != local_pubkey_b64 && !pk.is_empty() => {
            if let std::collections::hash_map::Entry::Occupied(mut entry) =
                receivers.write().unwrap().entry(pk)
            {
                entry.get_mut().udp = None;
                if entry.get().mdns.is_none() {
                    entry.remove();
                }
            }
        }
        _ => {}
    }
}

fn mdns_daemon() -> io::Result<ServiceDaemon> {
    let daemon = ServiceDaemon::new().map_err(io::Error::other)?;
    for interface in if_addrs::get_if_addrs().unwrap_or_default() {
        if let IpAddr::V4(ip) = interface.ip() {
            if !is_usable_lan_ipv4(ip) {
                let _ = daemon.disable_interface(IpAddr::V4(ip));
            }
        }
    }
    Ok(daemon)
}

fn shutdown(daemon: &ServiceDaemon) {
    if let Ok(done) = daemon.shutdown() {
        let _ = done.recv_timeout(EVENT_TIMEOUT);
    }
}

fn is_usable_lan_ipv4(ip: Ipv4Addr) -> bool {
    !ip.is_loopback()
        && !ip.is_link_local()
        && !ip.is_unspecified()
        && !ip.is_multicast()
        && !ip.is_broadcast()
        && !matches!(ip.octets(), [198, 18 | 19, ..])
}

fn lan_ipv4_interfaces() -> Vec<(Ipv4Addr, Ipv4Addr)> {
    let mut interfaces: Vec<_> = if_addrs::get_if_addrs()
        .unwrap_or_default()
        .into_iter()
        .filter(|interface| interface.is_oper_up() && !interface.is_loopback())
        .filter_map(|interface| match interface.addr {
            IfAddr::V4(addr) if is_usable_lan_ipv4(addr.ip) => {
                let broadcast = addr.broadcast.unwrap_or_else(|| {
                    Ipv4Addr::from(u32::from(addr.ip) | !u32::from(addr.netmask))
                });
                Some((addr.ip, broadcast))
            }
            _ => None,
        })
        .collect();
    interfaces.sort_unstable_by_key(|(ip, broadcast)| (ipv4_priority(*ip), *broadcast));
    interfaces.dedup();
    interfaces
}

fn detect_local_ipv4() -> Option<Ipv4Addr> {
    if let Some((ip, _)) = lan_ipv4_interfaces().first() {
        return Some(*ip);
    }
    for probe in ["192.0.2.1:80", "10.255.255.255:80"] {
        let Ok(socket) = UdpSocket::bind("0.0.0.0:0") else {
            continue;
        };
        if socket.connect(probe).is_ok() {
            if let Ok(addr) = socket.local_addr() {
                if let IpAddr::V4(ip) = addr.ip() {
                    if is_usable_lan_ipv4(ip) {
                        return Some(ip);
                    }
                }
            }
        }
    }
    None
}

fn ipv4_priority(ip: Ipv4Addr) -> (u8, Ipv4Addr) {
    let octets = ip.octets();
    let tier = match octets {
        [192, 168, ..] => 0,
        [10, ..] => 1,
        [172, b, ..] if (16..=31).contains(&b) => 2,
        _ => 3,
    };
    (tier, ip)
}

fn is_link_local_v6(ip: Ipv6Addr) -> bool {
    (ip.segments()[0] & 0xffc0) == 0xfe80
}

fn resolved(info: &ResolvedService, local_pubkey_b64: &str) -> Option<DiscoveredReceiver> {
    let pubkey_b64 = info.get_property_val_str("pk").unwrap_or_default();
    if !pubkey_b64.is_empty() && pubkey_b64 == local_pubkey_b64 {
        return None;
    }
    let host = info
        .get_addresses_v4()
        .into_iter()
        .filter(|ip| is_usable_lan_ipv4(*ip))
        .min_by_key(|ip| ipv4_priority(*ip))
        .map(|ip| ip.to_string())
        .or_else(|| {
            info.get_property_val_str("ip4")
                .and_then(|value| value.parse::<Ipv4Addr>().ok())
                .filter(|ip| is_usable_lan_ipv4(*ip))
                .map(|ip| ip.to_string())
        })
        .or_else(|| {
            info.get_addresses()
                .iter()
                .filter_map(|ip| match ip.to_ip_addr() {
                    IpAddr::V6(ip)
                        if !ip.is_loopback() && !ip.is_unspecified() && !is_link_local_v6(ip) =>
                    {
                        Some(ip.to_string())
                    }
                    _ => None,
                })
                .min()
        })?;
    Some(DiscoveredReceiver {
        fullname: info.get_fullname().into(),
        name: info
            .get_property_val_str("name")
            .unwrap_or(info.get_fullname())
            .into(),
        host,
        port: info.get_port(),
        fingerprint: info.get_property_val_str("fp").unwrap_or_default().into(),
        pubkey_b64: pubkey_b64.into(),
        trusted: false,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn lan_ipv4_filter_rejects_mihomo_tun_and_apipa() {
        for rejected in [
            "198.18.0.1",
            "198.19.255.254",
            "169.254.64.90",
            "127.0.0.1",
            "0.0.0.0",
            "224.0.0.1",
            "255.255.255.255",
        ] {
            assert!(
                !is_usable_lan_ipv4(rejected.parse().unwrap()),
                "accepted {rejected}"
            );
        }
        for accepted in ["192.168.31.215", "10.0.0.5"] {
            assert!(
                is_usable_lan_ipv4(accepted.parse().unwrap()),
                "rejected {accepted}"
            );
        }
    }

    #[test]
    fn udp_responder_reannounces_immediately_after_rename() {
        let mut receiver = DiscoveredReceiver {
            fullname: "Old._driftless._tcp.local.".into(),
            name: "Old".into(),
            host: "192.168.31.215".into(),
            port: 19480,
            fingerprint: "test-fp".into(),
            pubkey_b64: "test-pk".into(),
            trusted: false,
        };
        let passive = udp_socket(Ipv4Addr::LOCALHOST, 0, false).unwrap();
        let SocketAddr::V4(passive_addr) = passive.local_addr().unwrap() else {
            unreachable!()
        };
        let (responder, _, announce) = start_udp_responder(
            SocketAddrV4::new(Ipv4Addr::LOCALHOST, 0),
            passive_addr,
            &receiver,
        )
        .unwrap();
        let read_name = |expect: &str| {
            let started = Instant::now();
            let mut packet = [0; MAX_PACKET_SIZE];
            loop {
                assert!(
                    started.elapsed() < Duration::from_secs(1),
                    "no announce for {expect}"
                );
                if let Ok((len, _)) = passive.recv_from(&mut packet) {
                    if let Ok(DiscoveryMessage::Announce { name, .. }) =
                        serde_json::from_slice(&packet[..len])
                    {
                        if name == expect {
                            return;
                        }
                    }
                }
                thread::sleep(Duration::from_millis(5));
            }
        };
        read_name("Old");
        receiver.name = "New".into();
        *announce.packet.lock().unwrap() = build_announce(&receiver).unwrap();
        announce.resend.store(true, Ordering::Release);
        // Well under ANNOUNCE_INTERVAL: the rename must not wait for the periodic broadcast.
        read_name("New");
        drop(responder);
    }

    #[test]
    fn udp_bye_keeps_the_mdns_record_for_the_same_peer() {
        let record = DiscoveredReceiver {
            fullname: "Receiver._driftless._tcp.local.".into(),
            name: "Receiver".into(),
            host: "192.168.0.10".into(),
            port: 19480,
            fingerprint: "test-fp".into(),
            pubkey_b64: "test-pk".into(),
            trusted: false,
        };
        let target = SocketAddrV4::new(Ipv4Addr::LOCALHOST, 19480);
        let receivers = Receivers::default();
        receivers.write().unwrap().insert(
            record.pubkey_b64.clone(),
            DiscoveredEntry {
                mdns: Some(record.clone()),
                udp: Some((Instant::now(), record.clone())),
            },
        );
        handle_discovery_message(
            DiscoveryMessage::Bye {
                v: 1,
                pk: record.pubkey_b64.clone(),
            },
            target.into(),
            "local-pk",
            target,
            &receivers,
        );
        let entries = receivers.read().unwrap();
        let entry = &entries[&record.pubkey_b64];
        assert!(entry.udp.is_none());
        assert_eq!(entry.mdns.as_ref().unwrap().fullname, record.fullname);
    }

    #[test]
    fn udp_discovery_finds_receiver_and_removes_on_bye() {
        let receiver = DiscoveredReceiver {
            fullname: "Test receiver._driftless._tcp.local.".into(),
            name: "Test receiver".into(),
            host: "192.168.31.215".into(),
            port: 19480,
            fingerprint: "test-fp".into(),
            pubkey_b64: "test-pk".into(),
            trusted: false,
        };
        let passive = udp_socket(Ipv4Addr::LOCALHOST, 0, false).unwrap();
        let SocketAddr::V4(passive_addr) = passive.local_addr().unwrap() else {
            unreachable!()
        };
        let (responder, responder_addr, _) = start_udp_responder(
            SocketAddrV4::new(Ipv4Addr::LOCALHOST, 0),
            passive_addr,
            &receiver,
        )
        .unwrap();
        let SocketAddr::V4(responder_addr) = responder_addr else {
            unreachable!()
        };

        // Consume the startup announcement so the browser must discover the unicast probe reply.
        passive.set_nonblocking(false).unwrap();
        passive
            .set_read_timeout(Some(Duration::from_secs(1)))
            .unwrap();
        let mut packet = [0; MAX_PACKET_SIZE];
        let (len, _) = passive.recv_from(&mut packet).unwrap();
        assert!(matches!(
            serde_json::from_slice(&packet[..len]),
            Ok(DiscoveryMessage::Announce { v: 1, .. })
        ));
        passive.set_nonblocking(true).unwrap();

        let started = Instant::now();
        let browser =
            MdnsBrowser::start_on_port("browser-pk".into(), responder_addr, Some(passive), false)
                .unwrap();
        let found = loop {
            assert!(
                started.elapsed() < Duration::from_secs(1),
                "discovery timed out"
            );
            if let Some(found) = browser.list().into_iter().next() {
                break found;
            }
            thread::sleep(Duration::from_millis(5));
        };
        assert_eq!(found.name, receiver.name);
        assert_eq!(found.host, Ipv4Addr::LOCALHOST.to_string());
        assert_eq!(found.port, receiver.port);
        assert_eq!(found.fingerprint, receiver.fingerprint);
        assert_eq!(found.pubkey_b64, receiver.pubkey_b64);

        drop(responder);
        let stopped = Instant::now();
        while !browser.list().is_empty() {
            assert!(
                stopped.elapsed() < Duration::from_secs(1),
                "goodbye timed out"
            );
            thread::sleep(Duration::from_millis(5));
        }
    }
}
