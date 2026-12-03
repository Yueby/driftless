use crate::discovery::MdnsAdvertiser;
use crate::latency_trace::{LatencyTrace, PacketSample, StateSample, TraceConfig};
use crate::pairing::{read_pair_request, record_incoming_pair, PairingGate, PendingPairNotice};
use crate::transport::{
    bind_tcp, canonical_ip, now_us, set_format, stopped, Control, TcpEvent, Worker,
    HANDSHAKE_TIMEOUT,
};
use crate::trust::TrustStore;
use crate::udp_probe::bind_udp;
use crate::usb::UsbReverseKeeper;
use crate::{EngineState, JitterSettings, LatencyBreakdown, MultiDevicePolicy, Status};
use base64::{engine::general_purpose::STANDARD, Engine as _};
use driftless_core::conceal::Concealer;
use driftless_core::crypto::{MediaCipher, MEDIA_KEY_LEN};
use driftless_core::dsp::{AudioResampler, OutputSafety};
use driftless_core::pcm::compute_rms_peak_dbfs;
use driftless_core::protocol::{
    flags, AudioFormat, ControlMessage, MediaHeader, MediaTransport, AEAD_TAG_LEN,
    MAX_SAFE_UDP_PAYLOAD, MAX_TCP_MEDIA_FRAME_LEN, MEDIA_HEADER_LEN, PROTOCOL_VERSION,
};
use driftless_core::stats::RecentJitter;
use driftless_core::sync::{
    AdaptiveJitterController, ClockDriftController, JitterBuffer, PopResult, PushResult,
};
use rtrb::{Consumer, Producer, RingBuffer};
use std::io;
use std::net::{IpAddr, SocketAddr, TcpListener, TcpStream, UdpSocket};
use std::sync::atomic::{AtomicBool, AtomicU32, AtomicU64, AtomicU8, Ordering};
use std::sync::{mpsc, Arc, Mutex, RwLock};
use std::thread;
use std::time::{Duration, Instant};

const CHANNELS: usize = 2;

/// Set when the OS refuses to raise a receiver thread's priority; published in the snapshot.
static PRIORITY_DENIED: AtomicBool = AtomicBool::new(false);

/// Raises the calling receiver thread's priority and records a refusal for diagnostics.
fn raise_receiver_thread_priority() {
    #[cfg(target_os = "android")]
    if driftless_platform_android::raise_audio_thread_priority().is_err() {
        PRIORITY_DENIED.store(true, Ordering::Relaxed);
    }
}

const HEADLESS_BURST: usize = 192;
const DSP_INTERVAL: Duration = Duration::from_millis(1);
const PUBLISH_INTERVAL: Duration = Duration::from_millis(50);
const TELEMETRY_INTERVAL: Duration = Duration::from_millis(250);

#[derive(Debug)]
pub struct ReceiverConfig {
    pub port: u16,
    pub target_buffer_ms: f64,
    pub try_exclusive: bool,
    /// WASAPI render endpoint ID. When absent, playback follows the system default.
    pub output_device_id: Option<String>,
    pub headless_sink_rate: Option<u32>,
    pub adaptive_jitter: bool,
    pub allow_unencrypted: bool,
    pub enable_mdns: bool,
    pub usb_reverse: bool,
    pub pair_confirm_timeout: Duration,
    pub pair_reject_cooldown: Duration,
}

#[derive(Clone)]
struct OutputInfo {
    rate: u32,
    burst: usize,
    sharing: Option<String>,
}

struct Receiver {
    bind_addr: SocketAddr,
    session: Mutex<Option<Session>>,
    output: RwLock<Option<OutputInfo>>,
    status: Arc<RwLock<Status>>,
    target: Arc<AtomicU64>,
    trust: Arc<Mutex<TrustStore>>,
    jitter_settings: Arc<JitterSettings>,
    policy: Arc<AtomicU8>,
    playback_muted: Arc<AtomicBool>,
    allow_unencrypted: bool,
    pairing: PairingGate,
    active_revision: AtomicU64,
    origin: Instant,
}

impl Receiver {
    fn target(&self) -> f64 {
        f64::from_bits(self.target.load(Ordering::Acquire))
    }

    fn can_handover(&self, peer: &AuthenticatedPeer) -> bool {
        self.trust.lock().unwrap().is_trusted(&peer.pubkey_b64)
            && (MultiDevicePolicy::from_u8(self.policy.load(Ordering::Acquire))
                == MultiDevicePolicy::PreemptTrusted
                || {
                    let status = self.status.read().unwrap();
                    status.snapshot.state != EngineState::ReceivingStreaming
                        || status.receiver_peer_pubkey_b64.as_ref() == Some(&peer.pubkey_b64)
                })
    }

    fn busy_reason(&self) -> Option<String> {
        let status = self.status.read().unwrap();
        (status.snapshot.state == EngineState::ReceivingStreaming).then(|| {
            let name = status
                .snapshot
                .peer_name
                .as_deref()
                .or(status.snapshot.peer_addr.as_deref())
                .unwrap_or("未知设备");
            format!("接收端正忙，正在接收 {name} 的音频")
        })
    }
}

struct Session {
    revision: u64,
    format: AudioFormat,
    media_transport: MediaTransport,
    jitter: JitterBuffer,
    drift: ClockDriftController,
    adaptive: AdaptiveJitterController,
    base_target_ms: f64,
    applied_target_ms: f64,
    recent_jitter: RecentJitter,
    adaptive_jitter_ms: f64,
    prepared: Option<Dsp>,
    rtt_ms: f64,
    sender_latency_ms: f64,
    trace: Arc<Mutex<LatencyTrace>>,
}

struct AuthenticatedPeer {
    cipher: MediaCipher,
    sas_code: String,
    name: String,
    pubkey_b64: String,
    revoked: Arc<AtomicBool>,
}

struct PreemptHandover {
    control: Control,
    peer: SocketAddr,
    authenticated: AuthenticatedPeer,
    format_offer: ControlMessage,
    format_gen: u16,
    queued_at: Instant,
}

enum SessionStart {
    Socket(TcpStream, SocketAddr),
    Handover(Box<PreemptHandover>),
}

struct ControlSessions<'a> {
    listener: &'a TcpListener,
    udp_port: u16,
    media: MediaSessions,
    tcp_packets: Producer<ReceivedPacket>,
    secondary_checks: [Option<Worker>; 2],
    handover_tx: mpsc::SyncSender<Box<PreemptHandover>>,
    handover_rx: mpsc::Receiver<Box<PreemptHandover>>,
    stop: &'a AtomicBool,
    dsp: &'a Worker,
}

struct ReceiveSession {
    peer_ip: IpAddr,
    media_peer: Option<(SocketAddr, u32)>,
    media: TcpMediaState,
}

struct TcpMediaState {
    revision: u64,
    format_gen: u16,
    payload_bytes: usize,
    cipher: Option<MediaCipher>,
}

struct MediaSessions {
    revision: u64,
    producer: Producer<ReceiveSession>,
}

struct ReceivedPacket {
    revision: u64,
    header: MediaHeader,
    arrival_us: u64,
    payload: [u8; MAX_SAFE_UDP_PAYLOAD],
}

struct Dsp {
    revision: u64,
    resampler: AudioResampler,
    input: Vec<f32>,
    output: Vec<f32>,
    concealer: Concealer,
    mute_gain: f32,
}

impl Dsp {
    fn new(revision: u64, src_rate: u32, output: &OutputInfo) -> io::Result<Self> {
        let chunk = output.burst.clamp(96, 256);
        // Bound scratch and ASRC allocation for the rate supplied by the peer.
        if u64::from(src_rate) > 64 * u64::from(output.rate) {
            return Err(io::Error::new(
                io::ErrorKind::InvalidData,
                "source rate exceeds ASRC range",
            ));
        }
        let resampler =
            AudioResampler::new(src_rate, output.rate, chunk).map_err(io::Error::other)?;
        let input_capacity = ((u64::from(src_rate) * chunk as u64 * 2)
            .div_ceil(u64::from(output.rate)) as usize
            + 128)
            * CHANNELS;
        Ok(Self {
            revision,
            resampler,
            input: vec![0.0; input_capacity],
            output: vec![0.0; chunk * CHANNELS],
            concealer: Concealer::new(src_rate),
            mute_gain: 1.0,
        })
    }
}

pub(super) fn validate_target(ms: f64) -> io::Result<()> {
    if ms.is_finite() && ms > 0.0 {
        Ok(())
    } else {
        Err(io::Error::new(
            io::ErrorKind::InvalidInput,
            "target buffer must be positive and finite",
        ))
    }
}

pub(super) fn start(
    config: ReceiverConfig,
    target: Arc<AtomicU64>,
    status: Arc<RwLock<Status>>,
    trust: Arc<Mutex<TrustStore>>,
    jitter_settings: Arc<JitterSettings>,
    policy: Arc<AtomicU8>,
    playback_muted: Arc<AtomicBool>,
) -> io::Result<(Worker, SocketAddr)> {
    let listener = bind_tcp(config.port)?;
    let address = listener.local_addr()?;
    let udp = match bind_udp(address.port()) {
        Err(error) if config.port == 0 && error.kind() == io::ErrorKind::AddrInUse => bind_udp(0)?,
        result => result?,
    };
    let udp_port = udp.local_addr()?.port();
    let receiver = Arc::new(Receiver {
        bind_addr: address,
        session: Mutex::new(None),
        output: RwLock::new(None),
        status,
        target,
        trust,
        jitter_settings,
        policy,
        playback_muted,
        allow_unencrypted: config.allow_unencrypted,
        pairing: PairingGate::new(config.pair_confirm_timeout, config.pair_reject_cooldown),
        active_revision: AtomicU64::new(0),
        origin: Instant::now(),
    });
    let (ready, waiting) = mpsc::sync_channel(1);
    let worker = Worker::spawn("audio-receiver-control", move |stop| {
        // Over USB this thread also reads the framed TCP media stream, so late wake-ups show up as
        // bursty packet arrival and extra buffering.
        raise_receiver_thread_priority();
        let result = run(&listener, udp, udp_port, &config, &receiver, stop, &ready);
        if let Err(error) = result {
            let _ = ready.try_send(Err(io::Error::new(error.kind(), error.to_string())));
            let mut status = receiver.status.write().unwrap();
            receiver.playback_muted.store(false, Ordering::Relaxed);
            status.snapshot.playback_muted = false;
            status.socket_error(&error);
        }
    })?;
    waiting
        .recv()
        .map_err(|_| io::Error::other("receiver worker exited during startup"))??;
    Ok((worker, address))
}

fn run(
    listener: &TcpListener,
    udp: UdpSocket,
    udp_port: u16,
    config: &ReceiverConfig,
    receiver: &Arc<Receiver>,
    stop: &AtomicBool,
    ready: &mpsc::SyncSender<io::Result<()>>,
) -> io::Result<()> {
    let _advertiser = if config.enable_mdns {
        let (fingerprint, pubkey) = {
            let trust = receiver.trust.lock().unwrap();
            (trust.local_fingerprint(), trust.local_pubkey_b64())
        };
        let live = Arc::clone(receiver);
        MdnsAdvertiser::start(
            move || live.trust.lock().unwrap().device_name().to_owned(),
            receiver.bind_addr.port(),
            &fingerprint,
            &pubkey,
        )
        .ok()
    } else {
        None
    };
    // The UDP worker owns peer validation and decryption. DSP consumes authenticated packets in batches.
    let (packet_tx, packet_rx) = RingBuffer::new(128);
    let (tcp_packet_tx, tcp_packet_rx) = RingBuffer::new(256);
    let (session_tx, session_rx) = RingBuffer::new(16);
    let (output_ready, output_waiting) = mpsc::sync_channel(1);
    let (output_error, output_errors) = mpsc::channel();
    let dsp = {
        let receiver = Arc::clone(receiver);
        let (headless_rate, try_exclusive) = (config.headless_sink_rate, config.try_exclusive);
        let output_device_id = config.output_device_id.clone();
        Worker::spawn("audio-dsp", move |stop| {
            // Scheduling stalls can empty the playback ring between refills.
            #[cfg(target_os = "windows")]
            let _priority = driftless_platform_win::raise_media_thread_priority();
            raise_receiver_thread_priority();
            let output_device_id = output_device_id.as_deref();
            let mut sink = match Sink::open(headless_rate, try_exclusive, output_device_id, 2048) {
                Ok(sink) => sink,
                Err(error) => {
                    let _ = output_ready.send(Err(error));
                    return;
                }
            };
            *receiver.output.write().unwrap() = Some(sink.info.clone());
            let _ = output_ready.send(Ok(()));
            if let Err(error) = run_dsp(
                &receiver,
                &mut sink,
                headless_rate,
                try_exclusive,
                output_device_id,
                [packet_rx, tcp_packet_rx],
                stop,
            ) {
                let _ = output_error.send(error);
            }
        })?
    };
    output_waiting
        .recv()
        .map_err(|_| io::Error::other("audio output worker exited during startup"))??;
    let media = {
        let receiver = Arc::clone(receiver);
        Worker::spawn("audio-udp-rx", move |stop| {
            #[cfg(target_os = "windows")]
            let _priority = driftless_platform_win::raise_media_thread_priority();
            raise_receiver_thread_priority();
            receive_media(&udp, &receiver, session_rx, packet_tx, stop)
        })?
    };
    {
        let output = receiver.output.read().unwrap();
        let mut status = receiver.status.write().unwrap();
        status.reset(EngineState::ReceivingWaiting, "Receiver");
        status.snapshot.bind_addr = Some(listener.local_addr()?.to_string());
        status.snapshot.target_buffer_ms = receiver.target();
        publish_output(&mut status, output.as_ref().unwrap());
    }
    let _usb_reverse = if config.usb_reverse {
        UsbReverseKeeper::start(receiver.bind_addr.port(), Arc::clone(&receiver.status))
            .inspect_err(|error| {
                receiver.status.write().unwrap().snapshot.usb_reverse_error =
                    Some(error.to_string());
            })
            .ok()
    } else {
        None
    };
    let _ = ready.send(Ok(()));
    let (handover_tx, handover_rx) = mpsc::sync_channel(2);
    let mut sessions = ControlSessions {
        listener,
        udp_port,
        stop,
        dsp: &dsp,
        media: MediaSessions {
            revision: 0,
            producer: session_tx,
        },
        tcp_packets: tcp_packet_tx,
        secondary_checks: [None, None],
        handover_tx,
        handover_rx,
    };
    let mut handover = None;
    while !stopped(stop) {
        if dsp.is_finished() {
            return Err(output_errors
                .try_recv()
                .unwrap_or_else(|_| io::Error::other("audio DSP worker exited")));
        }
        if media.is_finished() {
            return Err(io::Error::other("audio UDP receive worker exited"));
        }
        let start = if let Some(next) = handover
            .take()
            .or_else(|| take_handover(&sessions, receiver))
        {
            SessionStart::Handover(next)
        } else {
            match listener.accept() {
                Ok((socket, peer)) => SessionStart::Socket(socket, peer),
                Err(error) if error.kind() == io::ErrorKind::WouldBlock => {
                    thread::sleep(crate::transport::POLL);
                    continue;
                }
                Err(error) if error.kind() == io::ErrorKind::Interrupted => continue,
                Err(error) => return Err(error),
            }
        };
        handover = control_session(start, receiver, &mut sessions)
            .ok()
            .flatten();
        if handover.is_none() {
            receiver.active_revision.store(0, Ordering::Release);
            let mut session = receiver.session.lock().unwrap();
            *session = None;
            let mut status = receiver.status.write().unwrap();
            status.set_state(EngineState::ReceivingWaiting);
            status.receiver_peer_pubkey_b64 = None;
            status.snapshot.peer_addr = None;
            status.snapshot.transport_mode.clear();
            status.snapshot.encrypted = false;
            status.snapshot.sas_code = None;
            status.snapshot.peer_name = None;
            status.snapshot.adaptive_target_ms = 0.0;
            status.snapshot.buffer_level_ms = 0.0;
            status.snapshot.set_latency(LatencyBreakdown::default());
        }
    }
    drop(sessions.handover_rx);
    drop(sessions.secondary_checks);
    media.stop()?;
    dsp.stop()
}

fn control_session(
    start: SessionStart,
    receiver: &Arc<Receiver>,
    sessions: &mut ControlSessions<'_>,
) -> io::Result<Option<Box<PreemptHandover>>> {
    let (mut control, peer, mut authenticated, mut first_offer) = match start {
        SessionStart::Socket(socket, peer) => {
            socket.set_nonblocking(false)?;
            (receiver_control(socket, receiver.origin)?, peer, None, None)
        }
        SessionStart::Handover(next) => (
            next.control,
            next.peer,
            Some(next.authenticated),
            Some(next.format_offer),
        ),
    };
    let mut said_hello = first_offer.is_some();
    let mut negotiated = false;
    let mut tcp_media = None;
    let mut media_buf = [0; MAX_TCP_MEDIA_FRAME_LEN];
    let mut deadline = Instant::now() + HANDSHAKE_TIMEOUT;
    let mut next_telemetry = Instant::now() + TELEMETRY_INTERVAL;
    let stop = sessions.stop;
    let udp_port = sessions.udp_port;
    while !stopped(stop) && !sessions.dsp.is_finished() {
        if authenticated
            .as_ref()
            .is_some_and(|peer| stopped(&peer.revoked))
        {
            break;
        }
        if Instant::now() >= deadline {
            // Closing the socket on inactivity lets a sender with auto-reconnect recover.
            return Ok(None);
        }
        if negotiated {
            if let Some(next) = take_handover(sessions, receiver) {
                let _ = control.send(ControlMessage::Stop);
                return Ok(Some(next));
            }
            poll_secondary(sessions, receiver);
        }
        let mut event = match first_offer.take() {
            Some(offer) => Some(TcpEvent::Control(offer)),
            None if tcp_media.is_none() => control.read()?.map(TcpEvent::Control),
            None => control.read_event(&mut media_buf)?,
        };
        let arrival_us = now_us(receiver.origin);
        let message = loop {
            match event {
                Some(TcpEvent::Control(message)) => break Some(message),
                Some(TcpEvent::Media(len)) => {
                    let packet = &mut media_buf[..len];
                    if let Some(media) = &tcp_media {
                        if let Ok(header) = MediaHeader::decode(packet) {
                            if let Some(received) =
                                decode_media_packet(media, header, arrival_us, packet)
                            {
                                let _ = sessions.tcp_packets.push(received);
                            }
                        }
                    }
                    event = control.take_buffered_event(&mut media_buf)?;
                }
                None => break None,
            }
        };
        if let Some(message) = message {
            if negotiated {
                deadline = Instant::now() + HANDSHAKE_TIMEOUT;
            }
            match message {
                ControlMessage::Hello {
                    version: PROTOCOL_VERSION,
                } if !said_hello => {
                    said_hello = true;
                }
                message @ ControlMessage::NoiseHandshake { step: 1, .. }
                    if said_hello && !negotiated && authenticated.is_none() =>
                {
                    let mut handover = None;
                    let result = authenticate(
                        &mut control,
                        message,
                        receiver,
                        peer,
                        stop,
                        deadline,
                        Some(&mut || {
                            poll_secondary(sessions, receiver);
                            handover = take_handover(sessions, receiver);
                            handover.is_some()
                        }),
                    );
                    if handover.is_some() {
                        return Ok(handover);
                    }
                    authenticated = result?;
                    if authenticated.is_none() {
                        return Ok(None);
                    }
                    deadline = Instant::now() + HANDSHAKE_TIMEOUT;
                }
                ControlMessage::Stop => return Ok(None),
                ControlMessage::FormatNegotiate {
                    format,
                    mtu,
                    format_gen,
                    media_transport,
                } if said_hello => {
                    let media_sessions = &mut sessions.media;
                    media_sessions.revision += 1;
                    let revision = media_sessions.revision;
                    let tcp_mode = media_transport == MediaTransport::TcpFramed;
                    let media_port = if tcp_mode { 0 } else { udp_port };
                    let output_guard = receiver.output.read().unwrap();
                    let output = output_guard.as_ref().unwrap();
                    if authenticated.is_none() && !receiver.allow_unencrypted {
                        control.send(ControlMessage::FormatAck {
                            accepted: false,
                            format_gen,
                            udp_port: media_port,
                            media_transport,
                            device_sample_rate: output.rate,
                            device_burst_frames: output.burst as u32,
                            reason: Some("encryption required".into()),
                        })?;
                        return Ok(None);
                    }
                    let prepared = validate_format(format, mtu, output.rate)
                        .and_then(|()| Dsp::new(revision, format.sample_rate, output));
                    let reason = match prepared {
                        Ok(prepared) => {
                            let adaptive_enabled =
                                receiver.jitter_settings.adaptive.load(Ordering::Relaxed);
                            let base_target_ms = receiver.target();
                            let mut adaptive = AdaptiveJitterController::for_transport(
                                base_target_ms,
                                adaptive_enabled,
                                media_transport,
                            );
                            adaptive.set_screen_off(
                                !tcp_mode
                                    && receiver.jitter_settings.screen_off.load(Ordering::Relaxed),
                            );
                            let target = adaptive.effective_target_ms();
                            let media = TcpMediaState {
                                revision,
                                format_gen,
                                payload_bytes: format.payload_bytes(),
                                cipher: authenticated.as_ref().map(|peer| peer.cipher.clone()),
                            };
                            control.set_media_read_timeout(tcp_mode)?;
                            let udp_media = if tcp_mode {
                                tcp_media = Some(media);
                                TcpMediaState {
                                    revision: 0,
                                    format_gen,
                                    payload_bytes: 0,
                                    cipher: None,
                                }
                            } else {
                                tcp_media = None;
                                media
                            };
                            media_sessions
                                .producer
                                .push(ReceiveSession {
                                    peer_ip: canonical_ip(peer.ip()),
                                    media_peer: None,
                                    media: udp_media,
                                })
                                .map_err(|_| io::Error::other("UDP session queue is full"))?;
                            let trace = Arc::new(Mutex::new(LatencyTrace::new(TraceConfig {
                                format,
                                transport: media_transport,
                                output_rate: output.rate,
                                output_burst: output.burst,
                                base_target_ms,
                                adaptive: adaptive_enabled,
                                screen_off: adaptive.is_screen_off(),
                            })));
                            let next = Session {
                                revision,
                                format,
                                media_transport,
                                jitter: JitterBuffer::new(format, format_gen, target),
                                drift: ClockDriftController::new(
                                    format.sample_rate,
                                    output.rate,
                                    target,
                                ),
                                adaptive,
                                base_target_ms,
                                applied_target_ms: target,
                                recent_jitter: RecentJitter::default(),
                                adaptive_jitter_ms: 0.0,
                                prepared: Some(prepared),
                                rtt_ms: control.rtt_ms(),
                                sender_latency_ms: 0.0,
                                trace: Arc::clone(&trace),
                            };
                            let mut session = receiver.session.lock().unwrap();
                            *session = Some(next);
                            receiver.active_revision.store(revision, Ordering::Release);
                            let mut status = receiver.status.write().unwrap();
                            status.reset(EngineState::ReceivingStreaming, "Receiver");
                            status.latency_trace = Some(trace);
                            status.snapshot.playback_muted =
                                receiver.playback_muted.load(Ordering::Relaxed);
                            status.snapshot.bind_addr = Some(receiver.bind_addr.to_string());
                            status.snapshot.peer_addr = Some(peer.to_string());
                            status.snapshot.transport_mode = media_transport.as_str().into();
                            status.snapshot.target_buffer_ms = receiver.target();
                            status.snapshot.adaptive_target_ms = target;
                            status.snapshot.encrypted = authenticated.is_some();
                            if let Some(peer) = &authenticated {
                                status.receiver_peer_pubkey_b64 = Some(peer.pubkey_b64.clone());
                                status.snapshot.sas_code = Some(peer.sas_code.clone());
                                status.snapshot.peer_name = Some(peer.name.clone());
                            }
                            set_format(&mut status.snapshot, format, format_gen);
                            publish_output(&mut status, output);
                            if !negotiated {
                                deadline = Instant::now() + HANDSHAKE_TIMEOUT;
                                negotiated = true;
                            }
                            None
                        }
                        Err(error) => Some(error.to_string()),
                    };
                    let ack = ControlMessage::FormatAck {
                        accepted: reason.is_none(),
                        format_gen,
                        udp_port: media_port,
                        media_transport,
                        device_sample_rate: output.rate,
                        device_burst_frames: output.burst as u32,
                        reason,
                    };
                    drop(output_guard);
                    control.send(ack)?;
                }
                ControlMessage::Hello { .. }
                | ControlMessage::FormatNegotiate { .. }
                | ControlMessage::NoiseHandshake { .. } => break,
                other => {
                    if let ControlMessage::ClockSyncReq {
                        sender_latency_ms, ..
                    } = other
                    {
                        if let Some(session) = receiver.session.lock().unwrap().as_mut() {
                            session.sender_latency_ms = sender_latency_ms
                                .filter(|ms| ms.is_finite() && *ms >= 0.0)
                                .unwrap_or_default();
                        }
                    }
                    control.handle_clock(&other)?;
                }
            }
        }
        if negotiated {
            control.sync(None)?;
        }
        if negotiated && Instant::now() >= next_telemetry {
            if let Some(session) = receiver.session.lock().unwrap().as_mut() {
                session.rtt_ms = control.rtt_ms();
            }
            let telemetry = {
                let status = receiver.status.read().unwrap();
                let s = &status.snapshot;
                ControlMessage::Telemetry {
                    packets_received: s.packets_received,
                    packets_lost: s.packets_lost,
                    underruns: s.underruns,
                    overruns: s.overruns,
                    buffer_level_ms: s.buffer_level_ms,
                    drift_ppm: s.drift_ppm,
                    jitter_p99_ms: s.jitter_p99_ms,
                    output_latency_ms: s.output_latency_ms,
                    estimated_e2e_latency_ms: s.estimated_e2e_latency_ms,
                    redundancy_recovered: s.redundancy_recovered,
                    adaptive_target_ms: s.adaptive_target_ms,
                    latency: Some(s.latency()),
                }
            };
            control.send(telemetry)?;
            next_telemetry = Instant::now() + TELEMETRY_INTERVAL;
        }
    }
    let _ = control.send(ControlMessage::Stop);
    Ok(None)
}

fn receiver_control(socket: TcpStream, origin: Instant) -> io::Result<Control> {
    let control = Control::new(socket, origin)?;
    // Keep the best-effort Stop bounded even if the sender stopped reading.
    control
        .writer()
        .lock()
        .unwrap()
        .set_write_timeout(Some(Duration::from_millis(100)))?;
    Ok(control)
}

fn poll_secondary(sessions: &mut ControlSessions<'_>, receiver: &Arc<Receiver>) {
    let Some(slot) = sessions
        .secondary_checks
        .iter_mut()
        .find(|slot| slot.as_ref().is_none_or(Worker::is_finished))
    else {
        return;
    };
    let Ok((socket, peer)) = sessions.listener.accept() else {
        return;
    };
    let receiver = Arc::clone(receiver);
    let handover = sessions.handover_tx.clone();
    *slot = Worker::spawn("receiver-secondary-check", move |stop| {
        let _ = check_secondary(socket, peer, &receiver, stop, &handover);
    })
    .ok();
}

fn check_secondary(
    socket: TcpStream,
    peer: SocketAddr,
    receiver: &Receiver,
    stop: &AtomicBool,
    handover: &mpsc::SyncSender<Box<PreemptHandover>>,
) -> io::Result<()> {
    let deadline = Instant::now() + HANDSHAKE_TIMEOUT;
    socket.set_nonblocking(false)?;
    let mut control = receiver_control(socket, receiver.origin)?;
    if !matches!(
        control.read_handshake_until(stop, deadline)?,
        ControlMessage::Hello {
            version: PROTOCOL_VERSION
        }
    ) {
        return Ok(());
    }
    let first = control.read_handshake_until(stop, deadline)?;
    let (authenticated, offer) = if matches!(first, ControlMessage::NoiseHandshake { step: 1, .. })
    {
        let Some(authenticated) =
            authenticate(&mut control, first, receiver, peer, stop, deadline, None)?
        else {
            return Ok(());
        };
        (Some(authenticated), control.read_handshake(stop)?)
    } else {
        (None, first)
    };
    let ControlMessage::FormatNegotiate {
        format,
        mtu,
        format_gen,
        ..
    } = offer
    else {
        return Ok(());
    };
    if authenticated.is_none() && !receiver.allow_unencrypted {
        return reject_secondary(&mut control, format_gen, "encryption required".into());
    }
    let Some(authenticated) = authenticated else {
        return match receiver.busy_reason() {
            Some(reason) => reject_secondary(&mut control, format_gen, reason),
            None => retry_secondary(&mut control),
        };
    };
    let rate = receiver.output.read().unwrap().as_ref().unwrap().rate;
    if let Err(error) = validate_format(format, mtu, rate) {
        return reject_secondary(&mut control, format_gen, error.to_string());
    }
    let next = Box::new(PreemptHandover {
        control,
        peer,
        authenticated,
        format_offer: offer,
        format_gen,
        queued_at: Instant::now(),
    });
    match handover.try_send(next) {
        Ok(()) => Ok(()),
        Err(mpsc::TrySendError::Full(mut next) | mpsc::TrySendError::Disconnected(mut next)) => {
            retry_secondary(&mut next.control)
        }
    }
}

fn take_handover(
    sessions: &ControlSessions<'_>,
    receiver: &Receiver,
) -> Option<Box<PreemptHandover>> {
    while let Ok(mut next) = sessions.handover_rx.try_recv() {
        if stopped(&next.authenticated.revoked) {
            continue;
        }
        if next.queued_at.elapsed() >= HANDSHAKE_TIMEOUT {
            let _ = retry_secondary(&mut next.control);
        } else if receiver.can_handover(&next.authenticated) {
            return Some(next);
        } else if let Some(reason) = receiver.busy_reason() {
            let _ = reject_secondary(&mut next.control, next.format_gen, reason);
        } else {
            let _ = retry_secondary(&mut next.control);
        }
    }
    None
}

fn retry_secondary(control: &mut Control) -> io::Result<()> {
    control.send(ControlMessage::Retry {
        reason: "接收端连接状态已改变，请重试".into(),
    })
}

fn reject_secondary(control: &mut Control, format_gen: u16, reason: String) -> io::Result<()> {
    control.send(ControlMessage::FormatAck {
        accepted: false,
        format_gen,
        udp_port: 0,
        device_sample_rate: 0,
        device_burst_frames: 0,
        reason: Some(reason),
        media_transport: MediaTransport::Udp,
    })
}

fn validate_format(format: AudioFormat, mtu: u16, output_rate: u32) -> io::Result<()> {
    if format.channels != CHANNELS as u16
        || format.sample_rate == 0
        || format.frames_per_packet == 0
        || format.payload_bytes() > MAX_SAFE_UDP_PAYLOAD.min(usize::from(mtu))
    {
        return Err(io::Error::new(
            io::ErrorKind::InvalidData,
            "invalid stereo audio format or MTU",
        ));
    }
    if u64::from(format.sample_rate) > 64 * u64::from(output_rate) {
        return Err(io::Error::new(
            io::ErrorKind::InvalidData,
            "source rate exceeds ASRC range",
        ));
    }
    Ok(())
}

fn authenticate(
    control: &mut Control,
    first: ControlMessage,
    receiver: &Receiver,
    peer: SocketAddr,
    stop: &AtomicBool,
    deadline: Instant,
    on_wait: Option<&mut dyn FnMut() -> bool>,
) -> io::Result<Option<AuthenticatedPeer>> {
    let (pair, outcome, device_name) =
        read_pair_request(control, first, &receiver.trust, stop, deadline)?;
    let media_key: [u8; MEDIA_KEY_LEN] = STANDARD
        .decode(&pair.media_key_b64)
        .map_err(io::Error::other)?
        .try_into()
        .map_err(|_| io::Error::new(io::ErrorKind::InvalidData, "invalid media key length"))?;
    let mut notice = PendingPairNotice::new(peer, &pair.device_name, &outcome);
    let revoked = Arc::new(AtomicBool::new(false));
    let trusted = {
        let mut trust = receiver.trust.lock().unwrap();
        let trusted = trust.is_trusted(&notice.pubkey_b64);
        if trusted {
            trust.remember_peer(&notice.pubkey_b64, &notice.fingerprint, &notice.name);
            trust.watch_revocation(&notice.pubkey_b64, &revoked);
        }
        trusted
    };
    let reason = if trusted {
        None
    } else if let Some(on_wait) = on_wait {
        receiver
            .pairing
            .confirm(
                &receiver.status,
                &mut notice,
                canonical_ip(peer.ip()),
                stop,
                || {
                    if on_wait() {
                        Some("已有已信任设备连接，配对请求已取消")
                    } else if !matches!(control.read(), Ok(None)) {
                        Some("对方已取消配对")
                    } else {
                        None
                    }
                },
            )
            .map_err(str::to_owned)
            .and_then(|()| {
                let mut trust = receiver.trust.lock().unwrap();
                if stopped(stop) {
                    return Err("接收端已停止配对".into());
                }
                trust
                    .save_peer(&notice.pubkey_b64, &notice.fingerprint, &notice.name)
                    .map_err(|error| format!("接收端保存信任设备失败：{error}"))?;
                trust.watch_revocation(&notice.pubkey_b64, &revoked);
                Ok(())
            })
            .err()
    } else {
        let reason = if let Some(reason) = receiver.busy_reason() {
            reason
        } else if receiver
            .status
            .read()
            .unwrap()
            .snapshot
            .pending_pair
            .is_some()
        {
            "对方正在处理另一个配对请求".into()
        } else if receiver.pairing.is_cooling_down(canonical_ip(peer.ip())) {
            "对方稍后再试".into()
        } else {
            retry_secondary(control)?;
            return Ok(None);
        };
        Some(reason)
    };
    let accepted = reason.is_none();
    control.send(ControlMessage::PairResult {
        accepted,
        device_name,
        sas_code: accepted.then(|| outcome.sas_code.clone()),
        reason,
    })?;
    let name = notice.name.clone();
    if accepted && !trusted {
        record_incoming_pair(&receiver.status, notice);
    }
    Ok(accepted.then_some(AuthenticatedPeer {
        cipher: MediaCipher::new(&media_key),
        sas_code: outcome.sas_code,
        name,
        pubkey_b64: outcome.remote_pubkey_b64,
        revoked,
    }))
}

fn receive_media(
    udp: &UdpSocket,
    receiver: &Receiver,
    mut sessions: Consumer<ReceiveSession>,
    mut packets: Producer<ReceivedPacket>,
    stop: &AtomicBool,
) {
    let mut packet = [0; MEDIA_HEADER_LEN + MAX_SAFE_UDP_PAYLOAD + AEAD_TAG_LEN + 1];
    let mut session = None;
    while !stopped(stop) {
        let received = udp.recv_from(&mut packet);
        let arrival_us = now_us(receiver.origin);
        let active = receiver.active_revision.load(Ordering::Acquire);
        while let Ok(next) = sessions.pop() {
            session = Some(next);
        }
        let (len, peer) = match received {
            Ok(result) => result,
            Err(error)
                if matches!(
                    error.kind(),
                    io::ErrorKind::WouldBlock
                        | io::ErrorKind::TimedOut
                        | io::ErrorKind::Interrupted
                        | io::ErrorKind::ConnectionReset
                ) =>
            {
                continue
            }
            #[cfg(target_os = "windows")]
            Err(error) if error.raw_os_error() == Some(10040) => continue, // WSAEMSGSIZE
            Err(_) => return,
        };
        let Some(session) = session
            .as_mut()
            .filter(|session| active != 0 && session.media.revision == active)
        else {
            continue;
        };
        let Ok(header) = MediaHeader::decode(&packet[..len]) else {
            continue;
        };
        let media_peer = (peer, header.stream_id);
        if canonical_ip(peer.ip()) != session.peer_ip
            || session
                .media_peer
                .is_some_and(|previous| previous != media_peer)
        {
            continue;
        }
        let Some(received) =
            decode_media_packet(&session.media, header, arrival_us, &mut packet[..len])
        else {
            continue;
        };
        if packets.push(received).is_ok() {
            session.media_peer = Some(media_peer);
        }
    }
}

fn decode_media_packet(
    media: &TcpMediaState,
    header: MediaHeader,
    arrival_us: u64,
    packet: &mut [u8],
) -> Option<ReceivedPacket> {
    let silence = header.flags & flags::SILENCE != 0;
    let encrypted = header.flags & flags::ENCRYPTED != 0;
    let payload_len = usize::from(header.payload_len);
    if header.flags & flags::PROBE != 0
        || header.format_gen != media.format_gen
        || payload_len != if silence { 0 } else { media.payload_bytes }
        || encrypted != media.cipher.is_some()
    {
        return None;
    }
    if let Some(cipher) = &media.cipher {
        cipher.decrypt_packet_in_place(&header, packet).ok()?;
    }
    let mut received = ReceivedPacket {
        revision: media.revision,
        header,
        arrival_us,
        payload: [0; MAX_SAFE_UDP_PAYLOAD],
    };
    received.payload[..payload_len]
        .copy_from_slice(&packet[MEDIA_HEADER_LEN..MEDIA_HEADER_LEN + payload_len]);
    Some(received)
}

fn run_dsp(
    receiver: &Receiver,
    sink: &mut Sink,
    headless_rate: Option<u32>,
    try_exclusive: bool,
    output_device_id: Option<&str>,
    mut packet_queues: [Consumer<ReceivedPacket>; 2],
    stop: &AtomicBool,
) -> io::Result<()> {
    let mut active: Option<Dsp> = None;
    let mut previous = Instant::now();
    let mut next_publish = previous;
    let mut underrun_baseline = 0;
    while !stopped(stop) {
        if sink.disconnected() {
            let capacity = (sink.info.burst * 8).max(2048);
            sink.close();
            *sink = Sink::open(headless_rate, try_exclusive, output_device_id, capacity)?;
            let mut output = receiver.output.write().unwrap();
            *output = Some(sink.info.clone());
            if let Some(session) = receiver.session.lock().unwrap().as_mut() {
                session.drift.reset_rates(
                    session.format.sample_rate,
                    sink.info.rate,
                    session.applied_target_ms,
                );
                session.prepared = Some(Dsp::new(
                    session.revision,
                    session.format.sample_rate,
                    &sink.info,
                )?);
            }
            active = None;
        }
        let now = Instant::now();
        let dt = now.duration_since(previous).as_secs_f64();
        let target = receiver.target();
        let (revision, changed) = {
            let mut session = receiver.session.lock().unwrap();
            if let Some(session) = session.as_mut() {
                let mut trace = session.trace.lock().unwrap();
                for packets in &mut packet_queues {
                    for _ in 0..packets.slots() {
                        let packet = packets.pop().expect("single-consumer packet queue");
                        if packet.revision != session.revision {
                            continue;
                        }
                        let payload = &packet.payload[..usize::from(packet.header.payload_len)];
                        let accepted =
                            session
                                .jitter
                                .push_packet(&packet.header, payload, packet.arrival_us)
                                == PushResult::Accepted;
                        let jitter_us = if accepted && packet.header.flags & flags::DUPLICATE == 0 {
                            session
                                .drift
                                .observe_packet(packet.header.sample_counter, packet.arrival_us);
                            session.recent_jitter.record(
                                &packet.header,
                                packet.arrival_us,
                                session.media_transport,
                            )
                        } else {
                            None
                        };
                        trace.record_packet(PacketSample {
                            arrival_us: packet.arrival_us,
                            header: packet.header,
                            jitter_us,
                        });
                    }
                }
                drop(trace);
                if sink.queued_frames() == 0 {
                    if let Some(mut dsp) = session.prepared.take() {
                        sink.set_playing(false);
                        underrun_baseline = sink.underruns();
                        if receiver.playback_muted.load(Ordering::Relaxed) {
                            dsp.mute_gain = 0.0;
                        }
                        active = Some(dsp);
                    }
                }
                let adaptive_enabled = receiver.jitter_settings.adaptive.load(Ordering::Relaxed);
                if session.base_target_ms != target {
                    session.base_target_ms = target;
                    session.adaptive.set_base_target_ms(target);
                }
                session.adaptive.set_enabled(adaptive_enabled);
                session.adaptive.set_screen_off(
                    session.media_transport == MediaTransport::Udp
                        && receiver.jitter_settings.screen_off.load(Ordering::Relaxed),
                );
                if now >= next_publish {
                    session.adaptive_jitter_ms =
                        session.recent_jitter.sample_ms(now_us(receiver.origin));
                }
                let effective = session.adaptive.update_playout(
                    dt,
                    session.adaptive_jitter_ms,
                    &mut session.jitter,
                    sink.underruns().saturating_sub(underrun_baseline),
                );
                if (effective - session.applied_target_ms).abs() >= 0.5
                    || (effective != session.applied_target_ms
                        && effective == session.adaptive.floor_ms())
                {
                    session.applied_target_ms = effective;
                    session.jitter.set_target_buffer_ms(effective);
                    session.drift.set_target_buffer_ms(effective);
                }
                (Some(session.revision), session.prepared.is_some())
            } else {
                for packets in &mut packet_queues {
                    for _ in 0..packets.slots() {
                        let _ = packets.pop();
                    }
                }
                active = None;
                (None, false)
            }
        };
        if let Some(dsp) = active
            .as_mut()
            .filter(|dsp| !changed && Some(dsp.revision) == revision)
        {
            process_audio(receiver, sink, dsp, dt)?;
        } else if sink.queued_frames() == 0 {
            sink.set_playing(false);
        }
        if now >= next_publish {
            publish(receiver, sink, active.as_ref(), underrun_baseline);
            next_publish = now + PUBLISH_INTERVAL;
        }
        previous = now;
        thread::sleep(DSP_INTERVAL);
    }
    sink.set_playing(false);
    thread::sleep(Duration::from_millis(10));
    Ok(())
}

fn process_audio(receiver: &Receiver, sink: &mut Sink, dsp: &mut Dsp, dt: f64) -> io::Result<()> {
    let ring_target = (sink.info.burst * 2).max(256);
    let ratio = {
        let mut session = receiver.session.lock().unwrap();
        let Some(session) = session
            .as_mut()
            .filter(|session| session.revision == dsp.revision)
        else {
            return Ok(());
        };
        let catch_up = session.adaptive.catch_up_enabled();
        session.drift.update_playout(
            &mut session.jitter,
            frame_ms(sink.queued_frames(), sink.info.rate),
            dsp.resampler.input_frames_next(),
            dt,
            catch_up,
        )
    };
    dsp.resampler
        .set_resample_ratio_relative(ratio)
        .map_err(io::Error::other)?;
    while sink.queued_frames() < ring_target {
        let out_count = dsp.resampler.output_frames_next() * CHANNELS;
        if sink.producer.slots() < out_count {
            break;
        }
        // Concealment analysis (pitch search) is too heavy to run while holding the session
        // lock, which the network thread needs to insert late packets.
        let (in_count, conceal) = {
            let mut session = receiver.session.lock().unwrap();
            let Some(session) = session
                .as_mut()
                .filter(|session| session.revision == dsp.revision)
            else {
                break;
            };
            let available = session.jitter.buffered_frames();
            let in_frames = dsp.resampler.input_frames_next();
            let queued = sink.queued_frames();
            let in_count = in_frames * CHANNELS;
            // After a dry-out, wait for two blocks so a trickle does not alternate with the repeat.
            let wanted = if dsp.concealer.in_episode() {
                in_frames * 2
            } else {
                in_frames
            };
            if available < wanted && session.jitter.is_playing() && dsp.concealer.can_conceal() {
                if queued >= sink.info.burst {
                    break;
                }
                if !dsp.concealer.in_episode() {
                    session.jitter.note_concealment();
                }
                (in_count, true)
            } else {
                if available < in_frames && (queued != 0 || !session.jitter.is_playing()) {
                    if queued == 0 {
                        sink.set_playing(false);
                    }
                    break;
                }
                match session.jitter.pop_frames(&mut dsp.input[..in_count]) {
                    PopResult::Playing => dsp.concealer.observe(&mut dsp.input[..in_count]),
                    PopResult::Buffering => {
                        if queued == 0 {
                            sink.set_playing(false);
                        }
                        break;
                    }
                    PopResult::Underrun => {
                        session.drift.on_underrun();
                        dsp.resampler.reset();
                        if queued == 0 {
                            sink.set_playing(false);
                        }
                        break;
                    }
                }
                (in_count, false)
            }
        };
        if conceal {
            dsp.concealer.conceal(&mut dsp.input[..in_count]);
        }
        let (consumed, produced) = dsp
            .resampler
            .process_interleaved(&dsp.input[..in_count], &mut dsp.output[..out_count])
            .map_err(|_| io::Error::other("audio resampling failed"))?;
        debug_assert_eq!(consumed * CHANNELS, in_count);
        let output = &mut dsp.output[..produced * CHANNELS];
        let muted = receiver.playback_muted.load(Ordering::Relaxed);
        let target = if muted { 0.0 } else { 1.0 };
        if muted && dsp.mute_gain == 0.0 {
            output.fill(0.0);
        } else if target != dsp.mute_gain {
            let step = 1.0 / sink.info.rate.div_ceil(200) as f32;
            for frame in output.chunks_exact_mut(CHANNELS) {
                dsp.mute_gain = if muted {
                    (dsp.mute_gain - step).max(0.0)
                } else {
                    (dsp.mute_gain + step).min(1.0)
                };
                for sample in frame {
                    *sample *= dsp.mute_gain;
                }
            }
        }
        let (_, remaining) = sink.producer.push_partial_slice(output);
        debug_assert!(remaining.is_empty());
        sink.set_playing(true);
    }
    Ok(())
}

fn frame_ms(frames: usize, rate: u32) -> f64 {
    frames as f64 * 1_000.0 / f64::from(rate)
}

fn publish_output(status: &mut Status, info: &OutputInfo) {
    status.snapshot.dst_sample_rate = info.rate;
    status.snapshot.aaudio_burst_frames = info.burst as u32;
    status.snapshot.audio_priority_denied = PRIORITY_DENIED.load(Ordering::Relaxed);
    status
        .snapshot
        .aaudio_sharing_mode
        .clone_from(&info.sharing);
}

fn publish(receiver: &Receiver, sink: &Sink, dsp: Option<&Dsp>, underrun_baseline: u64) {
    let mut session = receiver.session.lock().unwrap();
    let mut status = receiver.status.write().unwrap();
    publish_output(&mut status, &sink.info);
    let snapshot = &mut status.snapshot;
    snapshot.playback_muted = receiver.playback_muted.load(Ordering::Relaxed);
    snapshot.rms_dbfs = sink.rms_dbfs();
    snapshot.peak_dbfs = sink.peak_dbfs();
    snapshot.output_latency_ms = sink.output_latency_ms();
    if let Some(session) = session.as_mut() {
        let report = session.jitter.jitter_report();
        snapshot.adaptive_target_ms = session.applied_target_ms;
        snapshot.redundancy_recovered = session.jitter.redundancy_recovered();
        snapshot.packets_received = report.packets_received;
        snapshot.packets_lost = report.packets_lost;
        snapshot.out_of_order = report.out_of_order;
        snapshot.jitter_p50_ms = report.transit_jitter.p50_ms;
        snapshot.jitter_p99_ms = report.transit_jitter.p99_ms;
        snapshot.jitter_max_ms = report.transit_jitter.max_ms;
        snapshot.max_gap_ms = report.max_gap_ms;
        snapshot.clock_skew_ppm = Some(session.drift.estimated_skew_ppm());
        snapshot.underruns =
            session.jitter.underruns() + sink.underruns().saturating_sub(underrun_baseline);
        snapshot.overruns = session.jitter.overruns();
        let jitter_buffer_ms = session.jitter.buffered_ms();
        let sink_queue_ms = frame_ms(sink.queued_frames(), sink.info.rate);
        snapshot.buffer_level_ms = jitter_buffer_ms + sink_queue_ms;
        snapshot.drift_ppm = session.drift.drift_ppm();
        snapshot.rtt_ms = session.rtt_ms;
        let delay = dsp
            .filter(|dsp| dsp.revision == session.revision)
            .map_or(0, |dsp| dsp.resampler.output_delay_frames());
        snapshot.set_latency(LatencyBreakdown {
            wire_ms: snapshot.rtt_ms / 2.0,
            jitter_buffer_ms,
            sink_queue_ms,
            resampler_ms: frame_ms(delay, sink.info.rate),
            output_ms: snapshot.output_latency_ms,
            sender_ms: session.sender_latency_ms,
        });
        session.trace.lock().unwrap().record_state(StateSample {
            time_us: now_us(receiver.origin),
            target_ms: session.applied_target_ms,
            jitter_buffer_ms,
            sink_queue_ms,
            underruns: snapshot.underruns,
            p99_ms: session.adaptive_jitter_ms,
        });
    }
}

struct Sink {
    info: OutputInfo,
    producer: Producer<f32>,
    backend: SinkBackend,
}

enum SinkBackend {
    Headless {
        playback: Worker,
        metrics: Arc<HeadlessMetrics>,
    },
    #[cfg(target_os = "android")]
    Android {
        playback: Option<driftless_platform_android::AndroidPlaybackStream>,
        metrics: Arc<driftless_platform_android::AndroidPlaybackMetrics>,
    },
    #[cfg(target_os = "windows")]
    Windows {
        playback: Option<driftless_platform_win::WinPlaybackStream>,
        metrics: Arc<driftless_platform_win::WinPlaybackMetrics>,
    },
}

struct HeadlessMetrics {
    playing: AtomicBool,
    underruns: AtomicU64,
    frames_played: AtomicU64,
    callback_count: AtomicU64,
    output_latency_us: AtomicU64,
    rms_dbfs: AtomicU32,
    peak_dbfs: AtomicU32,
}

impl Sink {
    fn open(
        headless_rate: Option<u32>,
        try_exclusive: bool,
        output_device_id: Option<&str>,
        capacity: usize,
    ) -> io::Result<Self> {
        #[cfg(not(target_os = "android"))]
        let _ = try_exclusive;
        #[cfg(not(target_os = "windows"))]
        let _ = output_device_id;
        if let Some(rate) = headless_rate {
            return Self::headless(rate);
        }
        #[cfg(target_os = "android")]
        {
            use driftless_platform_android::AndroidPlaybackStream;
            let (mut playback, mut producer, mut metrics) =
                AndroidPlaybackStream::open(try_exclusive, capacity).map_err(io::Error::other)?;
            let required = (playback.info().frames_per_burst as usize * 8).max(2048);
            if required > capacity {
                playback.stop().map_err(io::Error::other)?;
                (playback, producer, metrics) =
                    AndroidPlaybackStream::open(try_exclusive, required)
                        .map_err(io::Error::other)?;
            }
            let info = playback.info();
            if info.sample_rate == 0 || info.frames_per_burst == 0 {
                return Err(io::Error::other("AAudio returned an invalid output format"));
            }
            Ok(Self {
                info: OutputInfo {
                    rate: info.sample_rate,
                    burst: info.frames_per_burst as usize,
                    sharing: Some(info.actual_sharing_mode.clone()),
                },
                producer,
                backend: SinkBackend::Android {
                    playback: Some(playback),
                    metrics,
                },
            })
        }
        #[cfg(target_os = "windows")]
        {
            let (playback, producer, metrics) =
                driftless_platform_win::WinPlaybackStream::open(output_device_id, capacity)
                    .map_err(io::Error::other)?;
            let info = playback.info();
            Ok(Self {
                info: OutputInfo {
                    rate: info.sample_rate,
                    burst: info.frames_per_burst as usize,
                    sharing: Some("Shared".into()),
                },
                producer,
                backend: SinkBackend::Windows {
                    playback: Some(playback),
                    metrics,
                },
            })
        }
        #[cfg(not(any(target_os = "android", target_os = "windows")))]
        {
            let _ = capacity;
            Err(io::Error::new(
                io::ErrorKind::Unsupported,
                "audio receiver output requires Android or Windows (or a headless test sink)",
            ))
        }
    }

    fn headless(rate: u32) -> io::Result<Self> {
        if !(8_000..=384_000).contains(&rate) {
            return Err(io::Error::new(
                io::ErrorKind::InvalidInput,
                "invalid headless output rate",
            ));
        }
        let (producer, mut consumer) = RingBuffer::new(2048 * CHANNELS);
        let period = Duration::from_secs_f64(HEADLESS_BURST as f64 / f64::from(rate));
        let metrics = Arc::new(HeadlessMetrics {
            playing: AtomicBool::new(false),
            underruns: AtomicU64::new(0),
            frames_played: AtomicU64::new(0),
            callback_count: AtomicU64::new(0),
            output_latency_us: AtomicU64::new(period.as_micros() as u64),
            rms_dbfs: AtomicU32::new((-120.0_f32).to_bits()),
            peak_dbfs: AtomicU32::new((-120.0_f32).to_bits()),
        });
        let callback_metrics = Arc::clone(&metrics);
        let playback = Worker::spawn("audio-headless-output", move |stop| {
            let mut clock = Instant::now();
            let mut safety = OutputSafety::new(rate, OutputSafety::DEFAULT_FADE_MS);
            let mut samples = [0.0; HEADLESS_BURST * CHANNELS];
            while !stopped(stop) {
                let playing = callback_metrics.playing.load(Ordering::Acquire);
                let available = if playing {
                    (consumer.slots() & !1).min(samples.len())
                } else {
                    0
                };
                if available != 0 {
                    let chunk = consumer
                        .read_chunk(available)
                        .expect("producer can only add samples");
                    let (first, second) = chunk.as_slices();
                    samples[..first.len()].copy_from_slice(first);
                    samples[first.len()..available].copy_from_slice(second);
                    chunk.commit_all();
                    safety.begin_fade_in();
                    safety.process_interleaved(&mut samples[..available], true);
                }
                if available < samples.len() {
                    safety.process_interleaved(&mut samples[available..], false);
                    if playing {
                        callback_metrics.underruns.fetch_add(1, Ordering::Relaxed);
                    }
                }
                let (rms, peak) = compute_rms_peak_dbfs(&samples);
                callback_metrics
                    .rms_dbfs
                    .store(rms.to_bits(), Ordering::Relaxed);
                callback_metrics
                    .peak_dbfs
                    .store(peak.to_bits(), Ordering::Relaxed);
                callback_metrics
                    .frames_played
                    .fetch_add(HEADLESS_BURST as u64, Ordering::Relaxed);
                callback_metrics
                    .callback_count
                    .fetch_add(1, Ordering::Relaxed);
                clock += period;
                if let Some(delay) = clock.checked_duration_since(Instant::now()) {
                    thread::sleep(delay);
                }
            }
        })?;
        Ok(Self {
            info: OutputInfo {
                rate,
                burst: HEADLESS_BURST,
                sharing: None,
            },
            producer,
            backend: SinkBackend::Headless { playback, metrics },
        })
    }

    fn queued_frames(&self) -> usize {
        (self.producer.buffer().capacity() - self.producer.slots()) / CHANNELS
    }

    fn disconnected(&self) -> bool {
        match &self.backend {
            SinkBackend::Headless { playback, .. } => playback.is_finished(),
            #[cfg(target_os = "android")]
            SinkBackend::Android { playback, .. } => {
                playback.as_ref().is_some_and(|p| p.is_disconnected())
            }
            #[cfg(target_os = "windows")]
            SinkBackend::Windows { playback, .. } => {
                playback.as_ref().is_some_and(|p| p.is_disconnected())
            }
        }
    }

    fn close(&mut self) {
        #[cfg(target_os = "android")]
        if let SinkBackend::Android { playback, .. } = &mut self.backend {
            drop(playback.take());
        }
        #[cfg(target_os = "windows")]
        if let SinkBackend::Windows { playback, .. } = &mut self.backend {
            drop(playback.take());
        }
    }

    fn set_playing(&self, playing: bool) {
        match &self.backend {
            SinkBackend::Headless { metrics, .. } => {
                metrics.playing.store(playing, Ordering::Release)
            }
            #[cfg(target_os = "android")]
            SinkBackend::Android { metrics, .. } => metrics.set_stream_playing(playing),
            #[cfg(target_os = "windows")]
            SinkBackend::Windows { metrics, .. } => metrics.set_stream_playing(playing),
        }
    }

    fn underruns(&self) -> u64 {
        match &self.backend {
            SinkBackend::Headless { metrics, .. } => metrics.underruns.load(Ordering::Relaxed),
            #[cfg(target_os = "android")]
            SinkBackend::Android { metrics, .. } => metrics.underruns(),
            #[cfg(target_os = "windows")]
            SinkBackend::Windows { metrics, .. } => metrics.underruns(),
        }
    }

    fn output_latency_ms(&self) -> f64 {
        match &self.backend {
            SinkBackend::Headless { metrics, .. } => {
                metrics.output_latency_us.load(Ordering::Relaxed) as f64 / 1_000.0
            }
            #[cfg(target_os = "android")]
            SinkBackend::Android { metrics, .. } => metrics.output_latency_ms(),
            #[cfg(target_os = "windows")]
            SinkBackend::Windows { metrics, .. } => metrics.output_latency_ms(),
        }
    }

    fn rms_dbfs(&self) -> f32 {
        match &self.backend {
            SinkBackend::Headless { metrics, .. } => {
                f32::from_bits(metrics.rms_dbfs.load(Ordering::Relaxed))
            }
            #[cfg(target_os = "android")]
            SinkBackend::Android { metrics, .. } => metrics.rms_dbfs(),
            #[cfg(target_os = "windows")]
            SinkBackend::Windows { metrics, .. } => metrics.rms_dbfs(),
        }
    }

    fn peak_dbfs(&self) -> f32 {
        match &self.backend {
            SinkBackend::Headless { metrics, .. } => {
                f32::from_bits(metrics.peak_dbfs.load(Ordering::Relaxed))
            }
            #[cfg(target_os = "android")]
            SinkBackend::Android { metrics, .. } => metrics.peak_dbfs(),
            #[cfg(target_os = "windows")]
            SinkBackend::Windows { metrics, .. } => metrics.peak_dbfs(),
        }
    }
}
