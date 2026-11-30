use base64::{engine::general_purpose::STANDARD, Engine as _};
use driftless_core::crypto::NoiseHandshake;
use driftless_core::protocol::{
    decode_tcp_frame_header, write_control_message, AudioFormat, ControlMessage, TcpFrameHeader,
    MAX_CONTROL_JSON_LEN,
};
use driftless_core::sync::ClockOffsetEstimator;
use socket2::{Domain, Protocol, Socket, Type};
use std::io::{self, Read, Write};
use std::net::{IpAddr, Ipv4Addr, Ipv6Addr, Shutdown, SocketAddr, TcpListener, TcpStream};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::thread::{self, JoinHandle};
use std::time::{Duration, Instant};

pub(crate) const POLL: Duration = Duration::from_millis(10);
pub(crate) const HANDSHAKE_TIMEOUT: Duration = Duration::from_secs(5);

pub(crate) struct Worker {
    done: Arc<AtomicBool>,
    thread: Option<JoinHandle<()>>,
}

impl Worker {
    pub(crate) fn spawn(
        name: &str,
        run: impl FnOnce(&AtomicBool) + Send + 'static,
    ) -> io::Result<Self> {
        let done = Arc::new(AtomicBool::new(false));
        let stop = Arc::clone(&done);
        let thread = thread::Builder::new()
            .name(name.into())
            .spawn(move || run(&stop))?;
        Ok(Self {
            done,
            thread: Some(thread),
        })
    }

    pub(crate) fn is_finished(&self) -> bool {
        self.thread.as_ref().is_none_or(JoinHandle::is_finished)
    }

    pub(crate) fn stop(mut self) -> io::Result<()> {
        self.finish()
    }

    pub(crate) fn stop_flag(&self) -> &Arc<AtomicBool> {
        &self.done
    }

    fn finish(&mut self) -> io::Result<()> {
        self.done.store(true, Ordering::Release);
        if let Some(thread) = self.thread.take() {
            thread
                .join()
                .map_err(|_| io::Error::other("streaming worker panicked"))?;
        }
        Ok(())
    }
}

impl Drop for Worker {
    fn drop(&mut self) {
        let _ = self.finish();
    }
}

pub(crate) fn stopped(stop: &AtomicBool) -> bool {
    stop.load(Ordering::Acquire)
}

pub(crate) fn now_us(origin: Instant) -> u64 {
    origin.elapsed().as_micros() as u64
}

pub(crate) fn canonical_ip(ip: IpAddr) -> IpAddr {
    match ip {
        IpAddr::V6(ip) => ip.to_ipv4_mapped().map_or(IpAddr::V6(ip), IpAddr::V4),
        ip => ip,
    }
}

pub(crate) fn bind_tcp(port: u16) -> io::Result<TcpListener> {
    let bind = |domain, address: SocketAddr| -> io::Result<TcpListener> {
        let socket = Socket::new(domain, Type::STREAM, Some(Protocol::TCP))?;
        if domain == Domain::IPV6 {
            socket.set_only_v6(false)?;
        }
        socket.set_nonblocking(true)?;
        // Restarting the receiver while the peer's old connection is still closing (TIME_WAIT or
        // not yet torn down) must not fail with EADDRINUSE. On Unix this does not let two
        // listeners share a port; on Windows SO_REUSEADDR would, so it stays off there.
        #[cfg(not(windows))]
        socket.set_reuse_address(true)?;
        socket.bind(&address.into())?;
        socket.listen(4)?;
        Ok(socket.into())
    };
    match bind(Domain::IPV6, (Ipv6Addr::UNSPECIFIED, port).into()) {
        Ok(listener) => Ok(listener),
        Err(error) if error.kind() == io::ErrorKind::AddrInUse => Err(error),
        Err(_) => bind(Domain::IPV4, (Ipv4Addr::UNSPECIFIED, port).into()),
    }
}

pub(crate) fn set_format(snapshot: &mut crate::EngineSnapshot, format: AudioFormat, gen: u16) {
    snapshot.src_sample_rate = format.sample_rate;
    snapshot.channels = format.channels;
    snapshot.wire_format = format!("{:?}", format.sample_format);
    snapshot.format_gen = gen;
}

pub(crate) struct Control {
    socket: TcpStream,
    writer: Arc<Mutex<TcpStream>>,
    pending: Vec<u8>,
    origin: Instant,
    next_sync: Instant,
    sync_sent: Option<u64>,
    clock: ClockOffsetEstimator,
}

pub(crate) enum TcpEvent {
    Control(ControlMessage),
    Media(usize),
}

pub(crate) fn write_tcp_media_frame(
    writer: &Mutex<TcpStream>,
    frame_with_4byte_prefix: &[u8],
) -> io::Result<()> {
    let mut socket = writer.lock().unwrap();
    let result = socket.write_all(frame_with_4byte_prefix);
    if result.is_err() {
        let _ = socket.shutdown(Shutdown::Both);
    }
    result
}

impl Control {
    pub(crate) fn new(socket: TcpStream, origin: Instant) -> io::Result<Self> {
        socket.set_nodelay(true)?;
        socket.set_read_timeout(Some(POLL))?;
        socket.set_write_timeout(Some(Duration::from_secs(1)))?;
        Ok(Self {
            writer: Arc::new(Mutex::new(socket.try_clone()?)),
            socket,
            pending: Vec::with_capacity(4 + MAX_CONTROL_JSON_LEN + 16384),
            origin,
            next_sync: Instant::now(),
            sync_sent: None,
            clock: ClockOffsetEstimator::new(),
        })
    }

    pub(crate) fn send(&mut self, message: ControlMessage) -> io::Result<()> {
        let mut socket = self.writer.lock().unwrap();
        let result = write_control_message(&mut *socket, &message);
        if result
            .as_ref()
            .is_err_and(|error| error.kind() != io::ErrorKind::InvalidInput)
        {
            let _ = socket.shutdown(Shutdown::Both);
        }
        result
    }

    pub(crate) fn writer(&self) -> Arc<Mutex<TcpStream>> {
        Arc::clone(&self.writer)
    }

    pub(crate) fn set_media_read_timeout(&self, tcp_media: bool) -> io::Result<()> {
        let timeout = if tcp_media {
            Duration::from_millis(2)
        } else {
            POLL
        };
        self.socket.set_read_timeout(Some(timeout))
    }

    pub(crate) fn send_noise(&mut self, step: u8, message: Vec<u8>) -> io::Result<()> {
        self.send(ControlMessage::NoiseHandshake {
            step,
            payload_b64: STANDARD.encode(message),
        })
    }

    pub(crate) fn read_handshake(&mut self, stop: &AtomicBool) -> io::Result<ControlMessage> {
        self.read_handshake_until(stop, Instant::now() + HANDSHAKE_TIMEOUT)
    }

    pub(crate) fn read_handshake_until(
        &mut self,
        stop: &AtomicBool,
        deadline: Instant,
    ) -> io::Result<ControlMessage> {
        while !stopped(stop) && Instant::now() < deadline {
            if let Some(message) = self.read()? {
                return Ok(message);
            }
        }
        Err(io::Error::new(
            io::ErrorKind::TimedOut,
            "waiting for Noise handshake",
        ))
    }

    pub(crate) fn read(&mut self) -> io::Result<Option<ControlMessage>> {
        match self.read_event(&mut [])? {
            Some(TcpEvent::Control(message)) => Ok(Some(message)),
            None => Ok(None),
            Some(TcpEvent::Media(_)) => Err(io::Error::new(
                io::ErrorKind::InvalidData,
                "unexpected media frame",
            )),
        }
    }

    pub(crate) fn read_event(&mut self, media_out: &mut [u8]) -> io::Result<Option<TcpEvent>> {
        if let Some(event) = self.take_buffered_event(media_out)? {
            return Ok(Some(event));
        }
        let mut bytes = [0; 16384];
        match self.socket.read(&mut bytes) {
            Ok(0) => Err(io::Error::new(
                io::ErrorKind::UnexpectedEof,
                "control connection closed",
            )),
            Ok(count) => {
                self.pending.extend_from_slice(&bytes[..count]);
                self.take_buffered_event(media_out)
            }
            Err(error)
                if matches!(
                    error.kind(),
                    io::ErrorKind::WouldBlock
                        | io::ErrorKind::TimedOut
                        | io::ErrorKind::Interrupted
                ) =>
            {
                Ok(None)
            }
            Err(error) => Err(error),
        }
    }

    pub(crate) fn take_buffered_event(
        &mut self,
        media_out: &mut [u8],
    ) -> io::Result<Option<TcpEvent>> {
        let Some(prefix) = self.pending.get(..4) else {
            return Ok(None);
        };
        let header = decode_tcp_frame_header(prefix.try_into().unwrap())
            .map_err(|error| io::Error::new(io::ErrorKind::InvalidData, error))?;
        let (len, is_media) = match header {
            TcpFrameHeader::Control(len) => (len, false),
            TcpFrameHeader::Media(len) => (len, true),
        };
        if is_media && (media_out.is_empty() || len > media_out.len()) {
            return Err(io::Error::new(
                io::ErrorKind::InvalidData,
                "unexpected media frame",
            ));
        }
        let Some(frame) = self.pending.get(..len + 4) else {
            return Ok(None);
        };
        let event = if is_media {
            media_out[..len].copy_from_slice(&frame[4..]);
            TcpEvent::Media(len)
        } else {
            TcpEvent::Control(
                ControlMessage::decode(frame)
                    .map_err(|error| io::Error::new(io::ErrorKind::InvalidData, error))?,
            )
        };
        self.pending.drain(..len + 4);
        Ok(Some(event))
    }

    pub(crate) fn sync(&mut self, sender_latency_ms: Option<f64>) -> io::Result<()> {
        if Instant::now() >= self.next_sync {
            let t1_us = now_us(self.origin);
            self.send(ControlMessage::ClockSyncReq {
                t1_us,
                sender_latency_ms,
            })?;
            self.sync_sent = Some(t1_us);
            self.next_sync = Instant::now() + Duration::from_secs(1);
        }
        Ok(())
    }

    pub(crate) fn handle_clock(&mut self, message: &ControlMessage) -> io::Result<()> {
        let now = now_us(self.origin);
        match *message {
            ControlMessage::ClockSyncReq { t1_us, .. } => {
                self.send(ControlMessage::ClockSyncResp {
                    t1_us,
                    t2_us: now,
                    t3_us: now_us(self.origin),
                })
            }
            ControlMessage::ClockSyncResp {
                t1_us,
                t2_us,
                t3_us,
            } if self.sync_sent == Some(t1_us) => {
                self.sync_sent = None;
                self.clock.observe(t1_us, t2_us, t3_us, now);
                Ok(())
            }
            _ => Ok(()),
        }
    }

    pub(crate) fn rtt_ms(&self) -> f64 {
        self.clock.rtt_ms().unwrap_or_default()
    }
}
pub(crate) fn read_noise(
    handshake: &mut NoiseHandshake,
    expected_step: u8,
    message: ControlMessage,
) -> io::Result<Vec<u8>> {
    let ControlMessage::NoiseHandshake { step, payload_b64 } = message else {
        return Err(io::Error::new(
            io::ErrorKind::InvalidData,
            "expected Noise handshake",
        ));
    };
    if step != expected_step {
        return Err(io::Error::new(
            io::ErrorKind::InvalidData,
            "unexpected Noise handshake step",
        ));
    }
    let payload = STANDARD.decode(payload_b64).map_err(io::Error::other)?;
    handshake.read_message(&payload).map_err(io::Error::other)
}
