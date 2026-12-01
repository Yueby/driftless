use crate::pairing::{sanitize_peer_name, AwaitingPairNotice};
use crate::transport::{
    now_us, read_noise, set_format, stopped, write_tcp_media_frame, Control, Worker,
    HANDSHAKE_TIMEOUT,
};
use crate::trust::TrustStore;
use crate::usb::UsbForwardGuard;
use crate::{EngineState, Status};
use base64::{engine::general_purpose::STANDARD, Engine as _};
use driftless_core::crypto::{generate_media_key, MediaCipher, NoiseHandshake, NoisePairPayload};
use driftless_core::pcm::{compute_rms_peak_dbfs, pack_f32_to_wire, TpdfDither};
use driftless_core::protocol::{
    encode_tcp_media_prefix, flags, AudioFormat, ControlMessage, MediaHeader, MediaTransport,
    SampleFormat, AEAD_TAG_LEN, MAX_SAFE_UDP_PAYLOAD, MAX_TCP_MEDIA_FRAME_LEN, MEDIA_HEADER_LEN,
    PROTOCOL_VERSION,
};
use rtrb::{Consumer, Producer, RingBuffer};
use serde::{Deserialize, Serialize};
use std::hash::BuildHasher;
use std::io;
use std::net::{SocketAddr, TcpStream, UdpSocket};
use std::sync::atomic::{AtomicBool, AtomicU32, AtomicU64, Ordering};
use std::sync::{mpsc, Arc, Mutex, RwLock};
use std::thread;
use std::time::{Duration, Instant};

#[derive(Debug)]
struct ConnectFailure(io::Error);

impl std::fmt::Display for ConnectFailure {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        self.0.fmt(f)
    }
}

impl std::error::Error for ConnectFailure {
    fn source(&self) -> Option<&(dyn std::error::Error + 'static)> {
        Some(&self.0)
    }
}

pub fn is_sender_connect_failure(error: &io::Error) -> bool {
    error
        .get_ref()
        .is_some_and(|cause| cause.is::<ConnectFailure>())
}

#[derive(Clone, Debug)]
pub enum SenderCaptureMode {
    ProcessLoopback,
    AndroidPlayback,
    EndpointLoopback {
        device_id: Option<String>,
        shrink_period: bool,
    },
    TestTone {
        freq_hz: f32,
        sample_rate: u32,
    },
}

impl SenderCaptureMode {
    fn name(&self) -> &'static str {
        match self {
            Self::ProcessLoopback => "ProcessLoopback",
            Self::AndroidPlayback => "AndroidPlayback",
            Self::EndpointLoopback { .. } => "EndpointLoopback",
            Self::TestTone { .. } => "TestTone",
        }
    }
}

#[derive(Debug)]
pub struct SenderConfig {
    pub target_addr: SocketAddr,
    pub media_transport: MediaTransport,
    pub usb_serial: Option<String>,
    pub capture_mode: SenderCaptureMode,
    pub sample_format: SampleFormat,
    pub encrypted: bool,
    pub expected_peer_pubkey_b64: Option<String>,
    pub redundancy_mode: RedundancyMode,
    pub auto_reconnect: bool,
    pub mute_local_on_stream: bool,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Deserialize, Serialize)]
pub enum RedundancyMode {
    Off,
    #[default]
    Auto,
    Always,
}

impl RedundancyMode {
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Off => "off",
            Self::Auto => "auto",
            Self::Always => "always",
        }
    }
}

type PacketBytes = [u8; MEDIA_HEADER_LEN + MAX_SAFE_UDP_PAYLOAD + AEAD_TAG_LEN];

enum MediaOutput {
    Udp(UdpSocket),
    Tcp(Arc<Mutex<TcpStream>>),
}

struct UdpPacketSlot {
    bytes: PacketBytes,
    len: u16,
    generation: u16,
    first_frame_at: Option<Instant>,
}

struct SenderLatency {
    generation: u16,
    measured_at: Instant,
    ms: f64,
}

#[derive(Default)]
struct MediaState {
    requested_format: AtomicU64,
    approved_gen_and_port: AtomicU32,
    packets_sent: AtomicU64,
    overruns: AtomicU64,
    levels: AtomicU64,
    redundancy_active: AtomicBool,
    qos_active: AtomicBool,
    latency: Mutex<Option<SenderLatency>>,
}

impl MediaState {
    fn sender_latency_ms(&self, generation: u16) -> Option<f64> {
        self.latency
            .lock()
            .unwrap()
            .as_ref()
            .filter(|sample| {
                sample.generation == generation
                    && sample.measured_at.elapsed() < Duration::from_secs(2)
            })
            .map(|sample| sample.ms)
    }

    fn record_sent(&self, packet: &UdpPacketSlot) {
        let Some(first_frame_at) = packet.first_frame_at else {
            return;
        };
        let now = Instant::now();
        // Age of the oldest frame at socket-write completion includes capture
        // buffering, packet fill, encoding and the media worker's queue.
        let ms = now.saturating_duration_since(first_frame_at).as_secs_f64() * 1_000.0;
        let mut latency = self.latency.lock().unwrap();
        let ms = latency
            .as_ref()
            .filter(|previous| {
                previous.generation == packet.generation
                    && now.duration_since(previous.measured_at) < Duration::from_secs(2)
            })
            .map_or(ms, |previous| previous.ms * 0.95 + ms * 0.05);
        *latency = Some(SenderLatency {
            generation: packet.generation,
            measured_at: now,
            ms,
        });
    }
}

struct Packetizer {
    producer: Producer<UdpPacketSlot>,
    shared: Arc<MediaState>,
    origin: Instant,
    sample_format: SampleFormat,
    stream_id: u32,
    seq: u32,
    sample_counter: u64,
    format: Option<(u32, u16)>,
    frames_per_packet: u16,
    samples: [f32; MAX_SAFE_UDP_PAYLOAD / 2],
    filled: usize,
    first_frame_at: Option<Instant>,
    silent: bool,
    discontinuity: bool,
    dither: TpdfDither,
}

impl Packetizer {
    fn capture(
        &mut self,
        samples: &[f32],
        format: (u32, u16),
        frames: usize,
        (silent, discontinuity): (bool, bool),
        levels: (f32, f32),
        first_frame_at: Option<Instant>,
    ) {
        let (rate, gen) = format;
        if self.format != Some(format) {
            self.format = Some(format);
            self.frames_per_packet =
                AudioFormat::recommended_frames_per_packet(rate, 2, self.sample_format);
            self.filled = 0;
            self.silent = true;
            self.discontinuity = true;
            self.shared
                .requested_format
                .store((u64::from(rate) << 16) | u64::from(gen), Ordering::Release);
        }
        if discontinuity {
            self.filled = 0;
            self.silent = true;
            self.discontinuity = true;
        }
        self.shared.levels.store(
            (u64::from(levels.0.to_bits()) << 32) | u64::from(levels.1.to_bits()),
            Ordering::Relaxed,
        );
        let packet_samples = usize::from(self.frames_per_packet) * 2;
        if packet_samples == 0 {
            return;
        }
        // WASAPI supplies frame counts but no sample slice for silent chunks.
        let sample_count = frames * 2;
        let mut offset = 0;
        while offset < sample_count {
            if self.filled == 0 {
                self.first_frame_at = first_frame_at.and_then(|at| {
                    at.checked_add(Duration::from_secs_f64(
                        (offset / 2) as f64 / f64::from(rate),
                    ))
                });
            }
            let count = (sample_count - offset).min(packet_samples - self.filled);
            let dest = &mut self.samples[self.filled..self.filled + count];
            if silent {
                dest.fill(0.0);
            } else {
                dest.copy_from_slice(&samples[offset..offset + count]);
                self.silent = false;
            }
            self.filled += count;
            offset += count;
            if self.filled == packet_samples {
                self.emit(gen);
            }
        }
    }

    fn emit(&mut self, gen: u16) {
        let approved = self.shared.approved_gen_and_port.load(Ordering::Acquire);
        if approved != 0 && gen == (approved >> 16) as u16 {
            self.enqueue(gen);
        }
        self.seq = self.seq.wrapping_add(1);
        self.sample_counter = self
            .sample_counter
            .wrapping_add(u64::from(self.frames_per_packet));
        self.filled = 0;
        self.silent = true;
    }

    fn enqueue(&mut self, gen: u16) {
        let payload_len = if self.silent {
            0
        } else {
            self.filled * self.sample_format.bytes_per_sample()
        };
        let mut slot = UdpPacketSlot {
            bytes: [0; MEDIA_HEADER_LEN + MAX_SAFE_UDP_PAYLOAD + AEAD_TAG_LEN],
            len: (MEDIA_HEADER_LEN + payload_len + AEAD_TAG_LEN) as u16,
            generation: gen,
            first_frame_at: self.first_frame_at,
        };
        let mut packet_flags = if self.silent { flags::SILENCE } else { 0 };
        if self.discontinuity {
            packet_flags |= flags::DISCONTINUITY;
        }
        MediaHeader {
            flags: packet_flags,
            stream_id: self.stream_id,
            format_gen: gen,
            payload_len: payload_len as u16,
            seq: self.seq,
            sample_counter: self.sample_counter,
            tx_timestamp_us: now_us(self.origin) as u32,
        }
        .encode(&mut slot.bytes)
        .expect("packet size is bounded by AudioFormat");
        if !self.silent {
            pack_f32_to_wire(
                self.sample_format,
                &self.samples[..self.filled],
                &mut slot.bytes[MEDIA_HEADER_LEN..MEDIA_HEADER_LEN + payload_len],
                &mut self.dither,
            );
        }
        if self.producer.push(slot).is_ok() {
            self.discontinuity = false;
        } else {
            self.shared.overruns.fetch_add(1, Ordering::Relaxed);
            self.discontinuity = true;
        }
    }
}

enum Capture {
    Tone(Worker),
    #[cfg(target_os = "android")]
    Android(Worker),
    #[cfg(target_os = "windows")]
    Windows(driftless_platform_win::WinCaptureStream),
}

impl Capture {
    fn stop(self) -> io::Result<()> {
        match self {
            Self::Tone(worker) => worker.stop(),
            #[cfg(target_os = "android")]
            Self::Android(worker) => worker.stop(),
            #[cfg(target_os = "windows")]
            Self::Windows(stream) => stream
                .stop()
                .map_err(|error| io::Error::other(error.to_string())),
        }
    }
}

fn start_capture(
    mode: SenderCaptureMode,
    media_transport: MediaTransport,
    mut packetizer: Packetizer,
) -> io::Result<(Capture, u32, u16)> {
    match mode {
        SenderCaptureMode::TestTone {
            freq_hz,
            sample_rate,
        } => {
            if !(100..=384_000).contains(&sample_rate)
                || !freq_hz.is_finite()
                || freq_hz <= 0.0
                || freq_hz >= sample_rate as f32 / 2.0
            {
                return Err(io::Error::new(
                    io::ErrorKind::InvalidInput,
                    "invalid test tone frequency or rate",
                ));
            }
            let tone = Worker::spawn("audio-test-tone", move |stop| {
                let batches_per_second = match media_transport {
                    MediaTransport::Udp => 100,
                    MediaTransport::TcpFramed => 400,
                };
                let period = Duration::from_micros(1_000_000 / u64::from(batches_per_second));
                let mut next = Instant::now();
                let mut scratch = vec![0.0; sample_rate.div_ceil(batches_per_second) as usize * 2];
                let mut remainder = 0;
                let mut phase = 0.0_f64;
                let step = f64::from(freq_hz) * std::f64::consts::TAU / f64::from(sample_rate);
                let amplitude = 10.0_f32.powf(-18.0 / 20.0);
                while !stopped(stop) {
                    remainder += sample_rate;
                    let frames = (remainder / batches_per_second) as usize;
                    remainder %= batches_per_second;
                    let samples = &mut scratch[..frames * 2];
                    for frame in samples.chunks_exact_mut(2) {
                        frame.fill(phase.sin() as f32 * amplitude);
                        phase = (phase + step) % std::f64::consts::TAU;
                    }
                    packetizer.capture(
                        samples,
                        (sample_rate, 1),
                        frames,
                        (false, false),
                        compute_rms_peak_dbfs(samples),
                        next.checked_sub(period),
                    );
                    next += period;
                    if let Some(delay) = next.checked_duration_since(Instant::now()) {
                        thread::sleep(delay);
                    }
                }
            })?;
            Ok((Capture::Tone(tone), sample_rate, 1))
        }
        SenderCaptureMode::AndroidPlayback => {
            #[cfg(target_os = "android")]
            {
                start_android_capture(media_transport, packetizer)
            }
            #[cfg(not(target_os = "android"))]
            Err(io::Error::new(
                io::ErrorKind::Unsupported,
                "播放音频捕获仅支持 Android",
            ))
        }
        #[cfg(target_os = "windows")]
        mode => {
            use driftless_platform_win::{WinCaptureConfig, WinCaptureMode, WinCaptureStream};
            let (mode, device_id, shrink_period) = match mode {
                SenderCaptureMode::ProcessLoopback => {
                    (WinCaptureMode::ProcessLoopbackExcludeSelf, None, false)
                }
                SenderCaptureMode::EndpointLoopback {
                    device_id,
                    shrink_period,
                } => (WinCaptureMode::EndpointLoopback, device_id, shrink_period),
                SenderCaptureMode::TestTone { .. } | SenderCaptureMode::AndroidPlayback => {
                    unreachable!()
                }
            };
            let stream = WinCaptureStream::start(
                WinCaptureConfig {
                    mode,
                    device_id,
                    shrink_period,
                    clock_origin: packetizer.origin,
                },
                move |samples, meta| {
                    packetizer.capture(
                        samples,
                        (meta.sample_rate, meta.format_gen),
                        meta.frames as usize,
                        (meta.silent, meta.discontinuity),
                        (meta.rms_dbfs, meta.peak_dbfs),
                        meta.first_frame_at,
                    )
                },
            )
            .map_err(|error| io::Error::other(error.to_string()))?;
            let format = stream.initial_format();
            Ok((
                Capture::Windows(stream),
                format.sample_rate,
                format.format_gen,
            ))
        }
        #[cfg(not(target_os = "windows"))]
        _ => Err(io::Error::new(
            io::ErrorKind::Unsupported,
            "WASAPI capture requires Windows",
        )),
    }
}

#[cfg(target_os = "android")]
fn start_android_capture(
    media_transport: MediaTransport,
    mut packetizer: Packetizer,
) -> io::Result<(Capture, u32, u16)> {
    use driftless_core::pcm::sanitize_and_limit_f32;
    use driftless_platform_android::AndroidCapture;

    let mut input =
        AndroidCapture::attach().ok_or_else(|| io::Error::other("请先启动平板声音捕获"))?;
    let rate = input.rate();
    let batches_per_second = match media_transport {
        MediaTransport::Udp => 100,
        MediaTransport::TcpFramed => 400,
    };
    let mut scratch = vec![0.0; rate.div_ceil(batches_per_second) as usize * 2];
    let fade_frames = (rate / 100).max(1) as usize;
    let worker = Worker::spawn("android-playback-capture", move |stop| {
        let duration = |frames| Duration::from_secs_f64(frames as f64 / f64::from(rate));
        let mut fade = 0;
        let mut next_frame_at = None;
        let mut discontinuity = false;
        while !stopped(stop) {
            let (frames, queued, overrun) = input.read(&mut scratch);
            if overrun {
                packetizer.shared.overruns.fetch_add(1, Ordering::Relaxed);
                discontinuity = true;
                fade = 0;
            }
            if frames == 0 {
                thread::sleep(Duration::from_millis(1));
                continue;
            }
            let samples = &mut scratch[..frames * 2];
            sanitize_and_limit_f32(samples);
            for frame in samples.chunks_exact_mut(2).take(fade_frames - fade) {
                let gain = fade as f32 / fade_frames as f32;
                frame[0] *= gain;
                frame[1] *= gain;
                fade += 1;
            }
            let observed = Instant::now()
                .checked_sub(duration(queued))
                .unwrap_or(packetizer.origin);
            let first = next_frame_at.map_or(observed, |next| observed.max(next));
            next_frame_at = Some(first + duration(frames));
            packetizer.capture(
                samples,
                (rate, 1),
                frames,
                (false, discontinuity),
                compute_rms_peak_dbfs(samples),
                Some(first),
            );
            discontinuity = false;
        }
    })?;
    Ok((Capture::Android(worker), rate, 1))
}

pub(super) fn start(
    config: SenderConfig,
    status: Arc<RwLock<Status>>,
    trust: Arc<Mutex<TrustStore>>,
) -> io::Result<(Worker, mpsc::Receiver<io::Result<()>>)> {
    if matches!(config.capture_mode, SenderCaptureMode::AndroidPlayback) && !config.encrypted {
        return Err(io::Error::new(
            io::ErrorKind::InvalidInput,
            "平板声音共享需要加密连接",
        ));
    }
    let (ready, waiting) = mpsc::sync_channel(1);
    // Let trust revocation use the same stop flag as an explicit engine stop.
    let (stop_tx, stop_rx) = mpsc::sync_channel(1);
    let worker = Worker::spawn("audio-sender-control", move |_| {
        let Ok(stop) = stop_rx.recv() else { return };
        let result = run(config, &status, &trust, &stop, &ready);
        let mut status = status.write().unwrap();
        let result = if stopped(&stop) {
            status.reset(EngineState::Idle, "Idle");
            Err(io::Error::new(io::ErrorKind::Interrupted, "已取消连接"))
        } else {
            result
        };
        match result {
            Ok(()) => status.reset(EngineState::Idle, "Idle"),
            Err(error) => {
                if !stopped(&stop) {
                    status.socket_error(&error);
                }
                let _ = ready.try_send(Err(error));
            }
        }
    })?;
    let _ = stop_tx.send(Arc::clone(worker.stop_flag()));
    Ok((worker, waiting))
}

fn run(
    mut config: SenderConfig,
    status: &RwLock<Status>,
    trust: &Mutex<TrustStore>,
    stop: &Arc<AtomicBool>,
    ready: &mpsc::SyncSender<io::Result<()>>,
) -> io::Result<()> {
    if let Some(key) = config
        .expected_peer_pubkey_b64
        .as_ref()
        .filter(|_| config.encrypted)
    {
        trust.lock().unwrap().watch_revocation(key, stop);
    }
    let mut ready = Some(ready);
    let mut attempt = 0_u32;
    while !stopped(stop) {
        let mut authenticated_key = None;
        let result = run_session(&config, status, trust, stop, attempt, |peer_key| {
            authenticated_key = peer_key;
            attempt = 0;
            if let Some(ready) = ready.take() {
                let _ = ready.send(Ok(()));
            }
        });
        if ready.is_some() {
            return result;
        }
        if stopped(stop) {
            return Ok(());
        }
        let Err(error) = result else { return Ok(()) };
        if !is_transient(&error) {
            return Err(error);
        }
        if !config.auto_reconnect {
            return match error.kind() {
                io::ErrorKind::BrokenPipe
                | io::ErrorKind::ConnectionAborted
                | io::ErrorKind::ConnectionReset
                | io::ErrorKind::NotConnected
                | io::ErrorKind::UnexpectedEof => Ok(()),
                _ => Err(error),
            };
        }
        if let Some(key) = authenticated_key {
            config.expected_peer_pubkey_b64 = Some(key);
        }
        attempt = attempt.saturating_add(1);
        {
            let mut status = status.write().unwrap();
            status.set_state(EngineState::Reconnecting);
            status.snapshot.reconnect_attempt = attempt;
            status.snapshot.last_error = Some(format!("连接中断，正在第 {attempt} 次重连…"));
        }
        let backoff = [1, 2, 4, 5][attempt.saturating_sub(1).min(3) as usize];
        let deadline = Instant::now() + Duration::from_secs(backoff);
        while !stopped(stop) {
            let Some(remaining) = deadline.checked_duration_since(Instant::now()) else {
                break;
            };
            thread::sleep(remaining.min(Duration::from_millis(50)));
        }
    }
    Ok(())
}

fn is_transient(error: &io::Error) -> bool {
    matches!(
        error.kind(),
        io::ErrorKind::BrokenPipe
            | io::ErrorKind::ConnectionAborted
            | io::ErrorKind::ConnectionReset
            | io::ErrorKind::NotConnected
            | io::ErrorKind::UnexpectedEof
            | io::ErrorKind::TimedOut
            | io::ErrorKind::WouldBlock
            | io::ErrorKind::ConnectionRefused
            | io::ErrorKind::AddrNotAvailable
            | io::ErrorKind::NetworkDown
            | io::ErrorKind::NetworkUnreachable
            | io::ErrorKind::HostUnreachable
    )
}

fn run_session(
    config: &SenderConfig,
    status: &RwLock<Status>,
    trust: &Mutex<TrustStore>,
    stop: &Arc<AtomicBool>,
    attempt: u32,
    on_connected: impl FnOnce(Option<String>),
) -> io::Result<()> {
    let origin = Instant::now();
    let usb_guard = config
        .usb_serial
        .as_deref()
        .map(|serial| UsbForwardGuard::open(serial, config.target_addr.port()))
        .transpose()?;
    // The adb server relays all USB audio; a starved relay shows up as arrival gaps on the tablet.
    #[cfg(target_os = "windows")]
    if usb_guard.is_some() {
        driftless_platform_win::raise_adb_server_priority();
    }
    let peer = usb_guard
        .as_ref()
        .map_or(config.target_addr, UsbForwardGuard::local_addr);
    let media_transport = if usb_guard.is_some() {
        MediaTransport::TcpFramed
    } else {
        config.media_transport
    };
    let udp_mode = media_transport == MediaTransport::Udp;
    let name = config.capture_mode.name();
    let tcp = connect_control(peer, attempt, stop)
        .map_err(|error| io::Error::new(error.kind(), ConnectFailure(error)))?;
    if stopped(stop) {
        return Err(io::Error::new(io::ErrorKind::Interrupted, "已取消连接"));
    }
    let mut control = Control::new(tcp, origin)?;
    control
        .writer()
        .lock()
        .unwrap()
        .set_write_timeout(Some(Duration::from_millis(100)))?;
    control.send(ControlMessage::Hello {
        version: PROTOCOL_VERSION,
    })?;
    let (cipher, sas_code, peer_name, peer_key) = if config.encrypted {
        let (cipher, sas, name, key) = authenticate(&mut control, config, status, trust, stop)?;
        (Some(cipher), Some(sas), Some(name), Some(key))
    } else {
        (None, None, None, None)
    };
    let media_output = if udp_mode {
        let udp = UdpSocket::bind(if peer.is_ipv4() {
            "0.0.0.0:0"
        } else {
            "[::]:0"
        })?;
        udp.set_nonblocking(true)?;
        MediaOutput::Udp(udp)
    } else {
        MediaOutput::Tcp(control.writer())
    };
    let shared = Arc::new(MediaState::default());
    shared.redundancy_active.store(
        udp_mode && config.redundancy_mode == RedundancyMode::Always,
        Ordering::Relaxed,
    );
    let (producer, consumer) = RingBuffer::new(128);
    let stream_id = std::collections::hash_map::RandomState::new().hash_one(origin) as u32;
    let packetizer = Packetizer {
        producer,
        shared: Arc::clone(&shared),
        origin,
        sample_format: config.sample_format,
        stream_id,
        seq: 0,
        sample_counter: 0,
        format: None,
        frames_per_packet: 0,
        samples: [0.0; MAX_SAFE_UDP_PAYLOAD / 2],
        filled: 0,
        first_frame_at: None,
        silent: true,
        discontinuity: true,
        dither: TpdfDither::default(),
    };
    let (capture, rate, gen) =
        start_capture(config.capture_mode.clone(), media_transport, packetizer)?;
    let mut format = audio_format(rate, config.sample_format);
    let mut generation = gen;
    let Some((port, rate, burst)) =
        negotiate(&mut control, format, generation, media_transport, stop)?
    else {
        return if attempt == 0 {
            Err(io::Error::new(
                io::ErrorKind::ConnectionAborted,
                "receiver stopped",
            ))
        } else {
            Ok(())
        };
    };
    #[cfg(target_os = "windows")]
    let mute_guard = if config.mute_local_on_stream
        && matches!(config.capture_mode, SenderCaptureMode::ProcessLoopback)
    {
        Some(
            driftless_platform_win::LocalSpeakerMuteGuard::mute_default()
                .map_err(io::Error::other)?,
        )
    } else {
        None
    };
    let media = {
        let shared = Arc::clone(&shared);
        let worker_name = if udp_mode {
            "audio-udp-tx"
        } else {
            "audio-tcp-tx"
        };
        Worker::spawn(worker_name, move |stop| {
            send_media(
                &media_output,
                peer,
                consumer,
                &shared,
                cipher.as_ref(),
                stop,
            )
        })?
    };
    {
        let mut status = status.write().unwrap();
        status.reset(EngineState::Sending, "Sender");
        let snapshot = &mut status.snapshot;
        snapshot.peer_addr = Some(peer.to_string());
        snapshot.transport_mode = media_transport.as_str().into();
        snapshot.capture_mode = Some(name.into());
        snapshot.encrypted = config.encrypted;
        snapshot.sas_code = sas_code;
        snapshot.peer_name = peer_name;
        snapshot.redundancy_mode = config.redundancy_mode.as_str().into();
        snapshot.redundancy_active = shared.redundancy_active.load(Ordering::Relaxed);
        set_format(snapshot, format, generation);
        snapshot.dst_sample_rate = rate;
        snapshot.aaudio_burst_frames = burst;
    }
    approve(&shared, generation, port);
    on_connected(peer_key);
    let mut previous_lost = 0;
    let mut redundancy_until = None;
    let mut last_received = Instant::now();
    let result = (|| {
        while !stopped(stop) {
            let requested = shared.requested_format.load(Ordering::Acquire);
            if requested != 0 && requested as u16 != generation {
                generation = requested as u16;
                format = audio_format((requested >> 16) as u32, config.sample_format);
                shared.approved_gen_and_port.store(0, Ordering::Release);
                let Some((port, rate, burst)) =
                    negotiate(&mut control, format, generation, media_transport, stop)?
                else {
                    return Ok(());
                };
                approve(&shared, generation, port);
                last_received = Instant::now();
                previous_lost = 0;
                let mut status = status.write().unwrap();
                set_format(&mut status.snapshot, format, generation);
                status.snapshot.dst_sample_rate = rate;
                status.snapshot.aaudio_burst_frames = burst;
                status.snapshot.set_latency(Default::default());
            }
            let message = control.read()?;
            if message == Some(ControlMessage::Stop) {
                return Ok(());
            }
            if let Some(message) = &message {
                last_received = Instant::now();
                control.handle_clock(message)?;
            } else if last_received.elapsed() >= HANDSHAKE_TIMEOUT {
                return Err(io::Error::new(
                    io::ErrorKind::TimedOut,
                    "receiver control connection timed out",
                ));
            }
            let sender_latency_ms = shared.sender_latency_ms(generation);
            control.sync(sender_latency_ms)?;
            let mut status = status.write().unwrap();
            let snapshot = &mut status.snapshot;
            let levels = shared.levels.load(Ordering::Relaxed);
            snapshot.rms_dbfs = f32::from_bits((levels >> 32) as u32);
            snapshot.peak_dbfs = f32::from_bits(levels as u32);
            snapshot.packets_sent = shared.packets_sent.load(Ordering::Relaxed);
            snapshot.rtt_ms = control.rtt_ms();
            snapshot.qos_active = shared.qos_active.load(Ordering::Relaxed);
            let now = Instant::now();
            if let Some(ControlMessage::Telemetry {
                packets_received,
                packets_lost,
                underruns,
                overruns,
                buffer_level_ms,
                drift_ppm,
                jitter_p99_ms,
                output_latency_ms,
                estimated_e2e_latency_ms,
                redundancy_recovered,
                adaptive_target_ms,
                latency,
            }) = message
            {
                if udp_mode
                    && config.redundancy_mode == RedundancyMode::Auto
                    && (packets_lost > previous_lost || jitter_p99_ms > 10.0)
                {
                    redundancy_until = Some(now + Duration::from_secs(15));
                }
                previous_lost = packets_lost;
                snapshot.packets_received = packets_received;
                snapshot.packets_lost = packets_lost;
                snapshot.underruns = underruns;
                snapshot.overruns = overruns + shared.overruns.load(Ordering::Relaxed);
                snapshot.buffer_level_ms = buffer_level_ms;
                snapshot.drift_ppm = drift_ppm;
                snapshot.jitter_p99_ms = jitter_p99_ms;
                snapshot.output_latency_ms = output_latency_ms;
                if let Some(latency) = latency {
                    snapshot.set_latency(latency);
                } else {
                    // Legacy receivers report an aggregate without queue/resampler splits.
                    let sender_ms = sender_latency_ms.unwrap_or_default();
                    snapshot.set_latency(driftless_core::protocol::LatencyBreakdown {
                        output_ms: output_latency_ms,
                        sender_ms,
                        ..Default::default()
                    });
                    snapshot.estimated_e2e_latency_ms = estimated_e2e_latency_ms + sender_ms;
                }
                snapshot.redundancy_recovered = redundancy_recovered;
                snapshot.adaptive_target_ms = adaptive_target_ms;
            }
            if udp_mode && config.redundancy_mode == RedundancyMode::Auto {
                let active = redundancy_until.is_some_and(|until| now < until);
                shared.redundancy_active.store(active, Ordering::Relaxed);
                snapshot.redundancy_active = active;
            }
        }
        Ok(())
    })();
    #[cfg(target_os = "windows")]
    drop(mute_guard);
    if stopped(stop) {
        let _ = control.send(ControlMessage::Stop);
    }
    let capture_result = capture.stop();
    let media_result = media.stop();
    result.and(capture_result).and(media_result)
}

fn connect_control(peer: SocketAddr, attempt: u32, stop: &AtomicBool) -> io::Result<TcpStream> {
    if attempt == 0 {
        return TcpStream::connect_timeout(&peer, HANDSHAKE_TIMEOUT);
    }
    let deadline = Instant::now() + Duration::from_secs(1);
    loop {
        if stopped(stop) {
            return Err(io::Error::new(io::ErrorKind::Interrupted, "已取消连接"));
        }
        let remaining = deadline.saturating_duration_since(Instant::now());
        if remaining.is_zero() {
            return Err(io::ErrorKind::TimedOut.into());
        }
        let result = TcpStream::connect_timeout(&peer, remaining.min(Duration::from_millis(100)));
        if !matches!(&result, Err(error) if error.kind() == io::ErrorKind::TimedOut) {
            return result;
        }
    }
}

fn authenticate(
    control: &mut Control,
    config: &SenderConfig,
    status: &RwLock<Status>,
    trust: &Mutex<TrustStore>,
    stop: &Arc<AtomicBool>,
) -> io::Result<(MediaCipher, String, String, String)> {
    let (mut handshake, device_name) = {
        let trust = trust.lock().unwrap();
        let handshake =
            NoiseHandshake::new_initiator(trust.identity()).map_err(io::Error::other)?;
        (handshake, trust.device_name().to_owned())
    };
    control.send_noise(1, handshake.write_message(&[]).map_err(io::Error::other)?)?;
    let remote_name = read_noise(&mut handshake, 2, control.read_handshake(stop)?)?;
    let remote_name = String::from_utf8(remote_name).map_err(io::Error::other)?;
    let display_name = sanitize_peer_name(&remote_name, &config.target_addr.ip().to_string());
    let media_key = generate_media_key().map_err(io::Error::other)?;
    let pair = NoisePairPayload {
        device_name,
        media_key_b64: STANDARD.encode(media_key),
    };
    let message = handshake
        .write_message(&serde_json::to_vec(&pair)?)
        .map_err(io::Error::other)?;
    let outcome = handshake.into_outcome().map_err(io::Error::other)?;
    // Step 3 carries the media key, so verify the responder before sending it.
    if config
        .expected_peer_pubkey_b64
        .as_ref()
        .is_some_and(|key| key != &outcome.remote_pubkey_b64)
    {
        return Err(io::Error::new(
            io::ErrorKind::PermissionDenied,
            "接收端身份公钥不匹配，已中止连接",
        ));
    }
    if config.expected_peer_pubkey_b64.is_none() {
        trust
            .lock()
            .unwrap()
            .watch_revocation(&outcome.remote_pubkey_b64, stop);
    }
    control.send_noise(3, message)?;
    let notice = AwaitingPairNotice {
        name: display_name.clone(),
        sas_code: outcome.sas_code.clone(),
    };
    let show_at = Instant::now() + Duration::from_millis(400);
    let mut notice = Some(notice);
    // The receiver owns the confirmation deadline and reports its decision on this socket.
    let result = loop {
        if stopped(stop) {
            break Err(io::Error::new(io::ErrorKind::Interrupted, "已取消连接"));
        }
        match control.read() {
            Ok(None) => {
                if Instant::now() >= show_at {
                    if let Some(notice) = notice.take() {
                        status.write().unwrap().snapshot.awaiting_pair_confirmation = Some(notice);
                    }
                }
            }
            Ok(Some(message)) => break Ok(message),
            Err(error) => break Err(error),
        }
    };
    if notice.is_none() {
        status.write().unwrap().snapshot.awaiting_pair_confirmation = None;
    }
    let (accepted, sas_code, reason) = match result? {
        ControlMessage::PairResult {
            accepted,
            sas_code,
            reason,
            ..
        } => (accepted, sas_code, reason),
        ControlMessage::Retry { reason } => {
            return Err(io::Error::new(io::ErrorKind::ConnectionAborted, reason));
        }
        _ => {
            return Err(io::Error::new(
                io::ErrorKind::InvalidData,
                "expected pairing result",
            ))
        }
    };
    if !accepted {
        return Err(io::Error::new(
            io::ErrorKind::PermissionDenied,
            reason.unwrap_or_else(|| "pairing rejected".into()),
        ));
    }
    if sas_code.as_deref() != Some(outcome.sas_code.as_str()) {
        return Err(io::Error::new(
            io::ErrorKind::InvalidData,
            "receiver SAS does not match the Noise handshake",
        ));
    }
    let mut trust = trust.lock().unwrap();
    if stopped(stop) {
        return Err(io::Error::new(io::ErrorKind::Interrupted, "已取消连接"));
    }
    trust.remember_peer(
        &outcome.remote_pubkey_b64,
        &outcome.remote_fingerprint,
        &display_name,
    );
    if let Some(serial) = &config.usb_serial {
        let _ = trust.save_usb_name(serial, &remote_name);
    }
    Ok((
        MediaCipher::new(&media_key),
        outcome.sas_code,
        display_name,
        outcome.remote_pubkey_b64,
    ))
}

fn approve(shared: &MediaState, generation: u16, port: u16) {
    shared.approved_gen_and_port.store(
        (u32::from(generation) << 16) | u32::from(port),
        Ordering::Release,
    );
}

fn audio_format(sample_rate: u32, sample_format: SampleFormat) -> AudioFormat {
    AudioFormat {
        sample_rate,
        channels: 2,
        sample_format,
        frames_per_packet: AudioFormat::recommended_frames_per_packet(
            sample_rate,
            2,
            sample_format,
        ),
    }
}

fn negotiate(
    control: &mut Control,
    format: AudioFormat,
    format_gen: u16,
    media_transport: MediaTransport,
    stop: &AtomicBool,
) -> io::Result<Option<(u16, u32, u32)>> {
    control.send(ControlMessage::FormatNegotiate {
        format,
        mtu: MAX_SAFE_UDP_PAYLOAD as u16,
        format_gen,
        media_transport,
    })?;
    let deadline = Instant::now() + HANDSHAKE_TIMEOUT;
    while !stopped(stop) && Instant::now() < deadline {
        let Some(message) = control.read()? else {
            continue;
        };
        match message {
            ControlMessage::FormatAck {
                accepted,
                format_gen: ack_gen,
                udp_port,
                device_sample_rate,
                device_burst_frames,
                reason,
                media_transport: ack_transport,
            } if ack_gen == format_gen => {
                if accepted && ack_transport != media_transport {
                    return Err(io::Error::new(
                        io::ErrorKind::InvalidData,
                        "receiver does not support the requested media transport",
                    ));
                }
                if accepted
                    && (ack_transport == MediaTransport::TcpFramed || udp_port != 0)
                    && device_sample_rate != 0
                    && device_burst_frames != 0
                {
                    return Ok(Some((udp_port, device_sample_rate, device_burst_frames)));
                }
                return Err(io::Error::new(
                    io::ErrorKind::InvalidData,
                    reason.unwrap_or_else(|| "receiver rejected the audio format".into()),
                ));
            }
            ControlMessage::Stop => return Ok(None),
            ControlMessage::Retry { reason } => {
                return Err(io::Error::new(io::ErrorKind::ConnectionAborted, reason));
            }
            other => control.handle_clock(&other)?,
        }
    }
    Err(io::Error::new(
        io::ErrorKind::TimedOut,
        "waiting for audio format acknowledgement",
    ))
}

fn send_media(
    output: &MediaOutput,
    mut peer: SocketAddr,
    mut consumer: Consumer<UdpPacketSlot>,
    shared: &MediaState,
    cipher: Option<&MediaCipher>,
    stop: &AtomicBool,
) {
    // Captured audio waits in the ring until this thread sends it, so a delayed wake-up here
    // shows up on the receiver as an arrival gap (observed up to ~40 ms under desktop load).
    #[cfg(target_os = "windows")]
    let _priority = driftless_platform_win::raise_media_thread_priority();
    let mut frame = [0; 4 + MAX_TCP_MEDIA_FRAME_LEN];
    let mut pending_dup: Option<(PacketBytes, usize, u16)> = None;
    let mut media_port = 0;
    #[cfg(target_os = "windows")]
    let mut qos_flow = None;
    while !stopped(stop) {
        let approved = shared.approved_gen_and_port.load(Ordering::Acquire);
        match output {
            MediaOutput::Udp(_udp) if approved != 0 && media_port != approved as u16 => {
                media_port = approved as u16;
                peer.set_port(media_port);
                pending_dup = None;
                #[cfg(target_os = "windows")]
                {
                    drop(qos_flow.take());
                    qos_flow = driftless_platform_win::WinQosFlow::attach_udp_socket(_udp, peer);
                    shared
                        .qos_active
                        .store(qos_flow.is_some(), Ordering::Relaxed);
                }
            }
            _ => {}
        }
        let Ok(packet) = consumer.pop() else {
            thread::sleep(Duration::from_millis(1));
            continue;
        };
        if approved == 0 || packet.generation != (approved >> 16) as u16 {
            continue;
        }
        let Ok(header) = MediaHeader::decode(&packet.bytes[..usize::from(packet.len)]) else {
            continue;
        };
        let (prefix, tx_buf) = frame.split_at_mut(4);
        if let Some(len) = prepare_packet(&packet, header, cipher, tx_buf) {
            let sent = match output {
                MediaOutput::Udp(udp) => udp.send_to(&tx_buf[..len], peer).is_ok(),
                MediaOutput::Tcp(writer) => {
                    prefix.copy_from_slice(
                        &encode_tcp_media_prefix(len).expect("bounded media packet"),
                    );
                    if write_tcp_media_frame(writer, &frame[..4 + len]).is_err() {
                        return;
                    }
                    true
                }
            };
            if sent {
                shared.record_sent(&packet);
                shared.packets_sent.fetch_add(1, Ordering::Relaxed);
            }
        }
        let MediaOutput::Udp(udp) = output else {
            continue;
        };
        if let Some((bytes, len, generation)) = pending_dup.take() {
            if generation == packet.generation && udp.send_to(&bytes[..len], peer).is_ok() {
                shared.packets_sent.fetch_add(1, Ordering::Relaxed);
            }
        }
        if shared.redundancy_active.load(Ordering::Relaxed) {
            let mut duplicate = [0; MEDIA_HEADER_LEN + MAX_SAFE_UDP_PAYLOAD + AEAD_TAG_LEN];
            let header = MediaHeader {
                flags: header.flags | flags::DUPLICATE,
                ..header
            };
            pending_dup = prepare_packet(&packet, header, cipher, &mut duplicate)
                .map(|len| (duplicate, len, packet.generation));
        }
    }
}

fn prepare_packet(
    packet: &UdpPacketSlot,
    mut header: MediaHeader,
    cipher: Option<&MediaCipher>,
    tx_buf: &mut [u8],
) -> Option<usize> {
    let len = usize::from(packet.len);
    tx_buf[MEDIA_HEADER_LEN..len].copy_from_slice(&packet.bytes[MEDIA_HEADER_LEN..len]);
    match cipher {
        Some(cipher) => {
            header.flags |= flags::ENCRYPTED;
            cipher.encrypt_packet_in_place(&header, tx_buf).ok()
        }
        None => {
            header.encode(tx_buf).ok()?;
            Some(len)
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn wasapi_silence_without_a_sample_slice_advances_the_media_clock() {
        let (producer, mut consumer) = RingBuffer::new(4);
        let mut packetizer = Packetizer {
            producer,
            shared: Arc::new(MediaState::default()),
            origin: Instant::now(),
            sample_format: SampleFormat::S24Packed,
            stream_id: 1,
            seq: 0,
            sample_counter: 0,
            format: None,
            frames_per_packet: 0,
            samples: [0.0; MAX_SAFE_UDP_PAYLOAD / 2],
            filled: 0,
            first_frame_at: None,
            silent: true,
            discontinuity: true,
            dither: TpdfDither::default(),
        };
        approve(&packetizer.shared, 1, 19480);
        let first_frame_at = Instant::now();
        packetizer.capture(
            &[],
            (48_000, 1),
            240,
            (true, false),
            (-120.0, -120.0),
            Some(first_frame_at),
        );
        for (seq, sample_counter) in [(0, 0), (1, 120)] {
            let slot = consumer.pop().unwrap();
            assert_eq!(
                slot.first_frame_at,
                Some(first_frame_at + Duration::from_micros(u64::from(seq) * 2_500))
            );
            let packet = &slot.bytes[..usize::from(slot.len)];
            let header = MediaHeader::decode(packet).unwrap();
            assert_eq!(header.flags & flags::SILENCE, flags::SILENCE);
            assert_eq!(header.seq, seq);
            assert_eq!(header.sample_counter, sample_counter);
            assert_eq!(header.payload_len, 0);
            assert_eq!(&packet[MEDIA_HEADER_LEN..], &[0; AEAD_TAG_LEN]);
        }
        assert!(consumer.pop().is_err());
    }

    #[test]
    fn sends_an_authenticated_duplicate_after_the_next_primary() {
        let receiver = UdpSocket::bind("127.0.0.1:0").unwrap();
        receiver
            .set_read_timeout(Some(Duration::from_secs(2)))
            .unwrap();
        let peer = receiver.local_addr().unwrap();
        let udp = UdpSocket::bind("127.0.0.1:0").unwrap();
        let shared = Arc::new(MediaState::default());
        shared.redundancy_active.store(true, Ordering::Relaxed);
        approve(&shared, 1, peer.port());
        let (mut producer, consumer) = RingBuffer::new(4);
        for seq in 0..2 {
            let mut packet = UdpPacketSlot {
                bytes: [0; MEDIA_HEADER_LEN + MAX_SAFE_UDP_PAYLOAD + AEAD_TAG_LEN],
                len: (MEDIA_HEADER_LEN + 6 + AEAD_TAG_LEN) as u16,
                generation: 1,
                first_frame_at: None,
            };
            MediaHeader {
                flags: 0,
                stream_id: 1,
                format_gen: 1,
                payload_len: 6,
                seq,
                sample_counter: u64::from(seq),
                tx_timestamp_us: seq,
            }
            .encode(&mut packet.bytes)
            .unwrap();
            packet.bytes[MEDIA_HEADER_LEN..MEDIA_HEADER_LEN + 6].fill(seq as u8 + 1);
            assert!(producer.push(packet).is_ok());
        }
        let cipher = MediaCipher::new(&[7; 32]);
        let worker = {
            let cipher = cipher.clone();
            Worker::spawn("test-udp-tx", move |stop| {
                send_media(
                    &MediaOutput::Udp(udp),
                    peer,
                    consumer,
                    &shared,
                    Some(&cipher),
                    stop,
                );
            })
            .unwrap()
        };
        let mut primary_ciphertext = [0; 6];
        for (seq, duplicate) in [(0, false), (1, false), (0, true)] {
            let mut bytes = [0; MEDIA_HEADER_LEN + MAX_SAFE_UDP_PAYLOAD + AEAD_TAG_LEN];
            let len = receiver.recv(&mut bytes).unwrap();
            let header = MediaHeader::decode(&bytes[..len]).unwrap();
            assert_eq!(header.seq, seq);
            assert_eq!(header.flags & flags::DUPLICATE != 0, duplicate);
            let ciphertext = &bytes[MEDIA_HEADER_LEN..MEDIA_HEADER_LEN + 6];
            if seq == 0 && !duplicate {
                primary_ciphertext.copy_from_slice(ciphertext);
            } else if duplicate {
                assert_ne!(ciphertext, primary_ciphertext);
            }
            assert_eq!(
                cipher
                    .decrypt_packet_in_place(&header, &mut bytes[..len])
                    .unwrap(),
                6
            );
            assert_eq!(
                &bytes[MEDIA_HEADER_LEN..MEDIA_HEADER_LEN + 6],
                &[seq as u8 + 1; 6]
            );
        }
        worker.stop().unwrap();
    }
}
