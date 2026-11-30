use clap::{Args, Parser, Subcommand, ValueEnum};
use driftless_core::protocol::{
    flags, MediaHeader, AEAD_TAG_LEN, MAX_SAFE_UDP_PAYLOAD, MEDIA_HEADER_LEN,
};
use driftless_core::stats::IntervalHistogram;
use driftless_engine::{
    Engine, EngineState, MediaTransport, RedundancyMode, SampleFormat, SenderCaptureMode,
    SenderConfig,
};
use driftless_platform_win as win;
use std::net::{Ipv4Addr, SocketAddr, UdpSocket};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use std::thread;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

type Result<T> = std::result::Result<T, Box<dyn std::error::Error + Send + Sync>>;

#[derive(Parser)]
#[command(about = "Driftless audio streaming and probes")]
struct Cli {
    #[command(subcommand)]
    command: Command,
}

#[derive(Subcommand)]
enum Command {
    /// Stream stereo audio to a Driftless receiver.
    Send(SendArgs),
    /// List USB Android devices known to ADB.
    UsbDevices,
    /// Discover Driftless receivers on the local network.
    Discover {
        #[arg(long, default_value_t = 3)]
        duration_secs: u64,
    },
    /// Probe WASAPI render periods, endpoint loopback, and process loopback.
    ProbeWin {
        #[arg(long, default_value_t = 4.0)]
        duration_secs: f32,
        #[arg(long)]
        device_index: Option<usize>,
        #[arg(long)]
        skip_process_loopback: bool,
    },
    /// Send paced v1 media probe packets over UDP.
    UdpSend {
        #[arg(long)]
        target: SocketAddr,
        #[arg(long, default_value_t = 4)]
        interval_ms: u64,
        #[arg(long, default_value_t = 1152)]
        payload_bytes: usize,
        #[arg(long, default_value_t = 30)]
        duration_secs: u64,
    },
    /// Receive v1 probe packets and report loss, jitter, and clock skew.
    UdpRecv {
        #[arg(long, default_value_t = 19480)]
        port: u16,
        #[arg(long, default_value_t = 30)]
        duration_secs: u64,
    },
}

#[derive(Args)]
struct SendArgs {
    #[arg(long)]
    target: Option<SocketAddr>,
    /// Connect through ADB to this USB device. The default receiver port is 19480.
    #[arg(long)]
    usb_serial: Option<String>,
    /// Carry audio on the TCP control connection.
    #[arg(long)]
    tcp_media: bool,
    #[arg(long, value_enum, default_value = "auto")]
    redundancy: CliRedundancyMode,
    #[arg(long, value_enum, default_value = "process")]
    mode: CaptureMode,
    #[arg(long, value_enum, default_value = "f32")]
    format: WireFormat,
    #[arg(long)]
    device_index: Option<usize>,
    #[arg(long, default_value_t = 440.0)]
    tone_hz: f32,
    #[arg(long)]
    duration_secs: Option<u64>,
}

#[derive(Clone, Copy, ValueEnum)]
enum CliRedundancyMode {
    Off,
    Auto,
    Always,
}

#[derive(Clone, Copy, ValueEnum)]
enum CaptureMode {
    Process,
    Endpoint,
    Tone,
}

#[derive(Clone, Copy, ValueEnum)]
enum WireFormat {
    S24,
    F32,
    S16,
}

fn main() -> Result<()> {
    match Cli::parse().command {
        Command::Send(args) => audio_send(args),
        Command::UsbDevices => {
            let devices = Engine::global().list_usb_devices();
            if devices.is_empty() {
                println!("No USB Android devices found.");
            }
            for device in devices {
                println!("{}\t{}\t{}", device.serial, device.model, device.state);
            }
            Ok(())
        }
        Command::Discover { duration_secs } => discover(duration_secs),
        Command::ProbeWin {
            duration_secs,
            device_index,
            skip_process_loopback,
        } => probe_win(duration_secs, device_index, skip_process_loopback),
        Command::UdpSend {
            target,
            interval_ms,
            payload_bytes,
            duration_secs,
        } => udp_send(target, interval_ms, payload_bytes, duration_secs),
        Command::UdpRecv {
            port,
            duration_secs,
        } => udp_recv(port, duration_secs),
    }
}

fn audio_send(args: SendArgs) -> Result<()> {
    let engine = Engine::global();
    if args.device_index.is_some() && !matches!(args.mode, CaptureMode::Endpoint) {
        return Err("--device-index requires --mode endpoint".into());
    }
    let target_addr = args
        .target
        .or_else(|| {
            args.usb_serial
                .as_ref()
                .map(|_| (Ipv4Addr::LOCALHOST, 19480).into())
        })
        .ok_or("send requires --target or --usb-serial")?;
    let capture_mode = match args.mode {
        CaptureMode::Process => SenderCaptureMode::ProcessLoopback,
        CaptureMode::Endpoint => {
            let device_id = args
                .device_index
                .map(|index| {
                    engine
                        .list_render_endpoints()?
                        .into_iter()
                        .nth(index)
                        .map(|endpoint| endpoint.device_id)
                        .ok_or_else(|| format!("device index {index} is out of range"))
                })
                .transpose()?;
            SenderCaptureMode::EndpointLoopback {
                device_id,
                shrink_period: true,
            }
        }
        CaptureMode::Tone => SenderCaptureMode::TestTone {
            freq_hz: args.tone_hz,
            sample_rate: 48_000,
        },
    };
    let sample_format = match args.format {
        WireFormat::S24 => SampleFormat::S24Packed,
        WireFormat::F32 => SampleFormat::F32,
        WireFormat::S16 => SampleFormat::S16,
    };
    let redundancy_mode = match args.redundancy {
        CliRedundancyMode::Off => RedundancyMode::Off,
        CliRedundancyMode::Auto => RedundancyMode::Auto,
        CliRedundancyMode::Always => RedundancyMode::Always,
    };
    if let Some(duration) = args.duration_secs {
        deadline(Instant::now(), duration)?;
    }
    let interrupted = Arc::new(AtomicBool::new(false));
    let signal = Arc::clone(&interrupted);
    ctrlc::set_handler(move || signal.store(true, Ordering::Release))?;
    engine.start_audio_sender(SenderConfig {
        target_addr,
        media_transport: if args.tcp_media {
            MediaTransport::TcpFramed
        } else {
            MediaTransport::Udp
        },
        usb_serial: args.usb_serial,
        capture_mode,
        sample_format,
        encrypted: true,
        expected_peer_pubkey_b64: None,
        redundancy_mode,
        auto_reconnect: false,
        mute_local_on_stream: false,
    })?;
    let snapshot = engine.snapshot();
    let peer = snapshot
        .peer_name
        .as_deref()
        .or(snapshot.peer_addr.as_deref());
    let sas = snapshot.sas_code.as_deref().filter(|_| snapshot.encrypted);
    println!(
        "peer {}  transport {}  encrypted {}{}  redundancy {}  QoS {}",
        peer.unwrap_or("unknown"),
        snapshot.transport_mode,
        snapshot.encrypted,
        sas.map_or_else(String::new, |code| format!("  SAS {code}")),
        snapshot.redundancy_mode,
        snapshot.qos_active,
    );
    let result = print_stream_stats(engine, args.duration_secs, &interrupted);
    let stopped = engine.stop();
    result.and(stopped.map_err(Into::into))
}

fn discover(duration_secs: u64) -> Result<()> {
    let end = deadline(Instant::now(), duration_secs)?;
    let interrupted = Arc::new(AtomicBool::new(false));
    let signal = Arc::clone(&interrupted);
    ctrlc::set_handler(move || signal.store(true, Ordering::Release))?;
    let engine = Engine::global();
    engine.start_discovery()?;
    while !interrupted.load(Ordering::Acquire) {
        let remaining = end.saturating_duration_since(Instant::now());
        if remaining.is_zero() {
            break;
        }
        thread::sleep(remaining.min(Duration::from_millis(50)));
    }
    let receivers = engine.discovered_receivers();
    if receivers.is_empty() {
        println!("No Driftless receivers found on LAN.");
        return Ok(());
    }
    println!(
        "{:>3}  {:<24}  {:<30}  {:<20}  Trusted",
        "#", "Name", "Address", "Fingerprint"
    );
    for (index, receiver) in receivers.iter().enumerate() {
        let host = &receiver.host;
        let port = receiver.port;
        let address = if host.contains(':') {
            format!("[{host}]:{port}")
        } else {
            format!("{host}:{port}")
        };
        println!(
            "{:>3}  {:<24}  {:<30}  {:<20}  {}",
            index + 1,
            receiver.name,
            address,
            receiver.fingerprint,
            if receiver.trusted { "yes" } else { "no" },
        );
    }
    println!("\n{}", serde_json::to_string_pretty(&receivers)?);
    Ok(())
}

fn print_stream_stats(
    engine: &Engine,
    duration_secs: Option<u64>,
    interrupted: &AtomicBool,
) -> Result<()> {
    let start = Instant::now();
    let end = duration_secs
        .map(|duration| deadline(start, duration))
        .transpose()?;
    let mut next = start + Duration::from_secs(1);
    while !interrupted.load(Ordering::Acquire) {
        let now = Instant::now();
        let snapshot = engine.snapshot();
        if snapshot.state == EngineState::Error {
            return Err(snapshot
                .last_error
                .unwrap_or_else(|| "audio sender failed".into())
                .into());
        }
        if now >= next {
            println!(
                "sent {}  recv {}  lost {}  recov {}  underruns {}  jitter p99 {:.2} ms  buffer {:.2} ms  target {:.1} ms  drift {:.1} ppm  RTT {:.2} ms  E2E {:.2} ms  RMS {:.1} dBFS  peak {:.1} dBFS  qos {}",
                snapshot.packets_sent, snapshot.packets_received, snapshot.packets_lost,
                snapshot.redundancy_recovered, snapshot.underruns, snapshot.jitter_p99_ms,
                snapshot.buffer_level_ms, snapshot.adaptive_target_ms,
                snapshot.drift_ppm, snapshot.rtt_ms, snapshot.estimated_e2e_latency_ms,
                snapshot.rms_dbfs, snapshot.peak_dbfs, snapshot.qos_active,
            );
            next = now + Duration::from_secs(1);
        }
        if snapshot.state == EngineState::Idle || end.is_some_and(|end| now >= end) {
            break;
        }
        let until = end.map_or(next, |end| next.min(end));
        thread::sleep(
            until
                .saturating_duration_since(now)
                .min(Duration::from_millis(50)),
        );
    }
    Ok(())
}

fn probe_win(
    duration_secs: f32,
    device_index: Option<usize>,
    skip_process_loopback: bool,
) -> Result<()> {
    if !duration_secs.is_finite() || duration_secs <= 0.0 {
        return Err("duration-secs must be positive and finite".into());
    }
    let endpoints = win::enumerate_render_endpoints()?;
    println!("  #  Default   Rate  Ch  Sample     Periods in frames / ms (default, fundamental, min, max, current)  Endpoint");
    for (index, endpoint) in endpoints.iter().enumerate() {
        let periods = if let Some(period) = &endpoint.period {
            [
                (period.default_frames, period.default_ms),
                (period.fundamental_frames, period.fundamental_ms),
                (period.min_frames, period.min_ms),
                (period.max_frames, period.max_ms),
                (period.current_frames, period.current_ms),
            ]
            .map(|(frames, ms)| format!("{frames}/{ms:.2}"))
            .join("  ")
        } else {
            endpoint
                .period_error
                .as_deref()
                .unwrap_or("Unavailable")
                .to_owned()
        };
        println!(
            "{index:>3}  {:<7} {:>6} {:>3}  {:>2}-bit {:<3} {:<57} {} ({})",
            if endpoint.is_default { "yes" } else { "" },
            endpoint.sample_rate,
            endpoint.channels,
            endpoint.bits_per_sample,
            if endpoint.is_float { "flt" } else { "PCM" },
            periods,
            endpoint.name,
            endpoint.device_id,
        );
    }
    let device_id = device_index
        .map(|index| {
            endpoints
                .get(index)
                .map(|endpoint| endpoint.device_id.as_str())
                .ok_or_else(|| format!("device index {index} is out of range"))
        })
        .transpose()?;
    let mut errors = Vec::new();
    show_probe(
        "IAudioClient3 period shrink",
        win::probe_iaudio_client3_shrink(device_id),
        &mut errors,
    )?;
    show_probe(
        "Endpoint loopback",
        win::probe_endpoint_loopback(duration_secs, true, true, device_id),
        &mut errors,
    )?;
    if !skip_process_loopback {
        show_probe(
            "Process loopback, excluding this process tree",
            win::probe_process_loopback_exclude_self(duration_secs),
            &mut errors,
        )?;
    }
    if !errors.is_empty() {
        return Err(format!("WASAPI probes failed: {}", errors.join(", ")).into());
    }
    Ok(())
}

fn show_probe<T: serde::Serialize>(
    name: &'static str,
    report: Result<T>,
    errors: &mut Vec<&'static str>,
) -> Result<()> {
    match report {
        Ok(report) => println!("\n{name}\n{}", serde_json::to_string_pretty(&report)?),
        Err(error) => {
            eprintln!("\n{name}\n{error}");
            errors.push(name);
        }
    }
    Ok(())
}

fn deadline(start: Instant, duration_secs: u64) -> Result<Instant> {
    if duration_secs == 0 {
        return Err("duration-secs must be positive".into());
    }
    start
        .checked_add(Duration::from_secs(duration_secs))
        .ok_or_else(|| "probe duration is too large".into())
}

fn udp_send(
    target: SocketAddr,
    interval_ms: u64,
    payload_bytes: usize,
    duration_secs: u64,
) -> Result<()> {
    if interval_ms == 0 {
        return Err("interval-ms must be positive".into());
    }
    if payload_bytes > MAX_SAFE_UDP_PAYLOAD {
        return Err(format!("payload-bytes must be at most {MAX_SAFE_UDP_PAYLOAD}").into());
    }
    let socket = UdpSocket::bind(if target.is_ipv4() {
        "0.0.0.0:0"
    } else {
        "[::]:0"
    })?;
    socket.connect(target)?;
    let interval = Duration::from_millis(interval_ms);
    let stream_id = SystemTime::now().duration_since(UNIX_EPOCH)?.as_nanos() as u32;
    let mut packet = vec![0; MEDIA_HEADER_LEN + payload_bytes + AEAD_TAG_LEN];
    let mut intervals = IntervalHistogram::default();
    let mut previous_send: Option<Instant> = None;
    let start = Instant::now();
    let end = deadline(start, duration_secs)?;
    let mut next = start;
    let mut sent = 0u64;
    while next < end {
        sleep_until(next);
        let now = Instant::now();
        if now >= end {
            break;
        }
        let elapsed_us = now.duration_since(start).as_micros() as u64;
        MediaHeader {
            flags: flags::PROBE,
            stream_id,
            format_gen: 0,
            payload_len: payload_bytes as u16,
            seq: sent as u32,
            sample_counter: 0,
            tx_timestamp_us: elapsed_us as u32,
        }
        .encode(&mut packet)?;
        socket.send(&packet)?;
        if let Some(previous) = previous_send.replace(now) {
            intervals.record_us(now.duration_since(previous).as_micros() as u64);
        }
        sent += 1;
        next = next.checked_add(interval).unwrap_or(end);
        if next <= now {
            next = now.checked_add(interval).unwrap_or(end);
        }
    }
    let stats = intervals.summary();
    println!(
        "Sent {sent} packets ({} UDP bytes) to {target} at a nominal {interval_ms} ms interval.",
        u128::from(sent) * packet.len() as u128,
    );
    println!(
        "Send intervals (ms)  p50 {:.3}  p95 {:.3}  p99 {:.3}  max {:.3}",
        stats.p50_ms, stats.p95_ms, stats.p99_ms, stats.max_ms,
    );
    Ok(())
}

fn sleep_until(deadline: Instant) {
    const SPIN_BUDGET: Duration = Duration::from_micros(400);
    let remaining = deadline.saturating_duration_since(Instant::now());
    if let Some(sleep) = remaining.checked_sub(SPIN_BUDGET) {
        thread::sleep(sleep);
    }
    while Instant::now() < deadline {
        std::hint::spin_loop();
    }
}

fn udp_recv(port: u16, duration_secs: u64) -> Result<()> {
    let end = deadline(Instant::now(), duration_secs)?;
    let engine = Engine::global();
    let addr = engine.start_udp_probe_receiver(port)?;
    println!("Listening for UDP probes on {addr}");
    let mut next = (Instant::now() + Duration::from_secs(1)).min(end);
    while Instant::now() < end {
        thread::sleep(next.saturating_duration_since(Instant::now()));
        let snapshot = engine.snapshot();
        let stats = engine.udp_report();
        if snapshot.state == EngineState::Error {
            engine.stop()?;
            return Err(snapshot
                .last_error
                .unwrap_or_else(|| "UDP receiver failed".into())
                .into());
        }
        let skew = stats
            .clock_skew_ppm
            .map_or("--".to_owned(), |ppm| format!("{ppm:.2}"));
        println!(
            "Received {}  lost {}  out of order {}  transit jitter p50 {:.3} ms / p99 {:.3} ms  skew {skew} ppm",
            stats.packets_received, stats.packets_lost, stats.out_of_order,
            stats.transit_jitter.p50_ms, stats.transit_jitter.p99_ms,
        );
        next = (next + Duration::from_secs(1)).min(end);
    }
    engine.stop()?;
    let snapshot = engine.snapshot();
    if snapshot.state == EngineState::Error {
        return Err(snapshot
            .last_error
            .unwrap_or_else(|| "UDP receiver failed".into())
            .into());
    }
    println!(
        "Final UDP report\n{}",
        serde_json::to_string_pretty(&engine.udp_report())?
    );
    Ok(())
}
