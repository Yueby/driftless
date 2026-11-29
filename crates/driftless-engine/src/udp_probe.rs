use super::{EngineState, Status};
use driftless_core::protocol::{flags, MediaHeader};
use driftless_core::stats::{JitterReport, JitterStatsTracker};
use socket2::{Domain, Protocol, Socket, Type};
use std::io;
use std::net::{Ipv4Addr, Ipv6Addr, SocketAddr, UdpSocket};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, RwLock};
use std::thread::{self, JoinHandle};
use std::time::{Duration, Instant};

const PUBLISH_INTERVAL: Duration = Duration::from_millis(100);

pub(super) struct UdpProbe {
    stop: Arc<AtomicBool>,
    thread: JoinHandle<()>,
}

impl UdpProbe {
    pub(super) fn start(port: u16, status: Arc<RwLock<Status>>) -> io::Result<(Self, SocketAddr)> {
        let socket = bind_udp(port)?;
        let bind_addr = socket.local_addr()?;
        let stop = Arc::new(AtomicBool::new(false));
        let worker_stop = Arc::clone(&stop);
        let worker_status = Arc::clone(&status);
        let mut status = status.write().unwrap();
        let thread = thread::Builder::new()
            .name("udp-probe".into())
            .spawn(move || {
                receive(&socket, &worker_stop, &worker_status);
            })?;
        status.reset(EngineState::UdpProbeReceiving, "Probe");
        status.update_udp(JitterReport::default());
        status.snapshot.bind_addr = Some(bind_addr.to_string());
        status.snapshot.last_error = None;
        Ok((Self { stop, thread }, bind_addr))
    }

    pub(super) fn is_finished(&self) -> bool {
        self.thread.is_finished()
    }

    pub(super) fn stop(self) -> io::Result<()> {
        self.stop.store(true, Ordering::Release);
        self.thread
            .join()
            .map_err(|_| io::Error::other("UDP probe thread panicked"))
    }
}

pub(super) fn bind_udp(port: u16) -> io::Result<UdpSocket> {
    let bind_to = |domain, addr: SocketAddr| {
        let socket = Socket::new(domain, Type::DGRAM, Some(Protocol::UDP))?;
        if domain == Domain::IPV6 {
            socket.set_only_v6(false)?;
        }
        socket.set_recv_buffer_size(1024 * 1024)?;
        socket.set_read_timeout(Some(PUBLISH_INTERVAL))?;
        socket.bind(&addr.into())?;
        Ok::<UdpSocket, io::Error>(socket.into())
    };
    match bind_to(Domain::IPV6, (Ipv6Addr::UNSPECIFIED, port).into()) {
        Ok(socket) => Ok(socket),
        Err(error) if error.kind() == io::ErrorKind::AddrInUse => Err(error),
        Err(_) => bind_to(Domain::IPV4, (Ipv4Addr::UNSPECIFIED, port).into()),
    }
}

fn receive(socket: &UdpSocket, stop: &AtomicBool, status: &RwLock<Status>) {
    let start = Instant::now();
    let mut last_publish = start;
    let mut tracker = JitterStatsTracker::default();
    let mut packet = vec![0; 65_536];
    let mut unpublished = 0;
    let mut active_stream = None;
    let mut error = None;
    while !stop.load(Ordering::Acquire) {
        match socket.recv_from(&mut packet) {
            Ok((len, peer)) => {
                let arrival = start.elapsed().as_micros() as u64;
                if let Ok(header) = MediaHeader::decode(&packet[..len]) {
                    if header.flags & (flags::PROBE | flags::ENCRYPTED) == flags::PROBE {
                        let stream = (peer, header.stream_id);
                        // A sequence and a sender clock describe a single probe session.
                        if *active_stream.get_or_insert(stream) == stream {
                            tracker.record(header.seq, header.tx_timestamp_us, arrival);
                            unpublished += 1;
                        }
                    }
                }
            }
            Err(err)
                if matches!(
                    err.kind(),
                    io::ErrorKind::TimedOut
                        | io::ErrorKind::WouldBlock
                        | io::ErrorKind::Interrupted
                ) => {}
            Err(err) => {
                error = Some(err);
                break;
            }
        }
        if unpublished > 0 && (unpublished >= 50 || last_publish.elapsed() >= PUBLISH_INTERVAL) {
            let report = tracker.report();
            status.write().unwrap().update_udp(report);
            last_publish = Instant::now();
            unpublished = 0;
        }
    }
    let report = tracker.report();
    let mut status = status.write().unwrap();
    status.update_udp(report);
    if let Some(error) = error {
        status.socket_error(&error);
    }
}
