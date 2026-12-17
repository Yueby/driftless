use driftless_engine::{
    is_sender_connect_failure, probe_usb_reverse_at, AppSettings, AwaitingPairNotice, Engine,
    EngineState, MediaTransport, MultiDevicePolicy, PairedPeerNotice, PendingPairNotice,
    ReceiverConfig, RedundancyMode, SampleFormat, SenderCaptureMode, SenderConfig,
    PAIR_CONFIRM_TIMEOUT, PAIR_REJECT_COOLDOWN, USB_REVERSE_DEVICE_PORT,
};
use std::net::{Ipv4Addr, ToSocketAddrs};

pub struct FfiStoredAudioDevice {
    pub device_id: String,
    pub name: String,
}

pub struct FfiWatchableAudioEndpoint {
    pub device_id: String,
    pub name: String,
    pub state: String,
    pub is_default: bool,
    pub is_headphone_hint: bool,
}

#[cfg_attr(target_os = "android", derive(serde::Serialize))]
pub struct FfiAutoStopNotice {
    pub seq: u64,
    pub reason: String,
    pub device_name: String,
}

#[flutter_rust_bridge::frb(sync)]
pub fn set_stop_on_audio_device_enabled(enabled: bool) -> Result<(), String> {
    Engine::global()
        .set_stop_on_audio_device_enabled(enabled)
        .map_err(|e| e.to_string())
}

#[flutter_rust_bridge::frb(sync)]
pub fn set_stop_on_audio_device_mode(mode: String) -> Result<(), String> {
    let mode = driftless_engine::AudioDeviceStopMode::from_str_lossy(&mode)?;
    Engine::global()
        .set_stop_on_audio_device_mode(mode)
        .map_err(|e| e.to_string())
}

#[flutter_rust_bridge::frb(sync)]
pub fn set_stop_on_audio_devices(devices: Vec<FfiStoredAudioDevice>) -> Result<(), String> {
    let devices = devices
        .into_iter()
        .map(|d| driftless_engine::StoredAudioDevice {
            device_id: d.device_id,
            name: d.name,
        })
        .collect();
    Engine::global()
        .set_stop_on_audio_devices(devices)
        .map_err(|e| e.to_string())
}

#[flutter_rust_bridge::frb(sync)]
pub fn active_auto_stop_audio_device() -> Result<Option<String>, String> {
    Engine::global().check_auto_stop_audio_device()
}

pub fn list_watchable_render_endpoints() -> Result<Vec<FfiWatchableAudioEndpoint>, String> {
    Ok(Engine::global()
        .list_watchable_render_endpoints()?
        .into_iter()
        .map(|endpoint| FfiWatchableAudioEndpoint {
            device_id: endpoint.device_id,
            name: endpoint.name,
            state: endpoint.state,
            is_default: endpoint.is_default,
            is_headphone_hint: endpoint.is_headphone_hint,
        })
        .collect())
}

#[flutter_rust_bridge::frb]
#[derive(Default)]
#[cfg_attr(target_os = "android", derive(serde::Serialize))]
pub struct FfiEngineSnapshot {
    #[frb(default = false)]
    pub stop_on_audio_device_enabled: bool,
    pub last_auto_stop: Option<FfiAutoStopNotice>,
    pub instance_id: u64,
    pub state: String,
    pub platform: String,
    pub bind_addr: Option<String>,
    pub usb_reverse_ready: Vec<String>,
    pub usb_reverse_error: Option<String>,
    pub packets_received: u64,
    pub packets_lost: u64,
    pub out_of_order: u64,
    pub jitter_p50_ms: f64,
    pub jitter_p99_ms: f64,
    pub jitter_max_ms: f64,
    pub max_gap_ms: f64,
    pub clock_skew_ppm: Option<f64>,
    pub last_probe_summary: Option<String>,
    pub last_error: Option<String>,
    pub reconnect_attempt: u32,
    pub playback_muted: bool,
    pub role: String,
    pub peer_addr: Option<String>,
    pub transport_mode: String,
    pub capture_mode: Option<String>,
    pub src_sample_rate: u32,
    pub dst_sample_rate: u32,
    pub channels: u16,
    pub wire_format: String,
    pub format_gen: u16,
    pub target_buffer_ms: f64,
    pub buffer_level_ms: f64,
    pub drift_ppm: f64,
    pub rtt_ms: f64,
    pub output_latency_ms: f64,
    pub estimated_e2e_latency_ms: f64,
    pub lat_wire_ms: f64,
    pub lat_jitter_buffer_ms: f64,
    pub lat_sink_queue_ms: f64,
    pub lat_resampler_ms: f64,
    pub lat_output_ms: f64,
    pub lat_sender_ms: f64,
    pub underruns: u64,
    pub overruns: u64,
    pub packets_sent: u64,
    pub rms_dbfs: f32,
    pub peak_dbfs: f32,
    pub aaudio_sharing_mode: Option<String>,
    pub aaudio_burst_frames: u32,
    pub audio_priority_denied: bool,
    pub encrypted: bool,
    pub sas_code: Option<String>,
    pub peer_name: Option<String>,
    pub local_device_name: String,
    pub local_fingerprint: String,
    pub pending_pair: Option<FfiPendingPair>,
    pub awaiting_pair_confirmation: Option<FfiAwaitingPair>,
    pub last_paired_peer: Option<FfiPairedPeerNotice>,
    pub adaptive_jitter_enabled: bool,
    pub multi_device_policy: String,
    pub adaptive_target_ms: f64,
    pub screen_off: bool,
    pub redundancy_mode: String,
    pub redundancy_active: bool,
    pub redundancy_recovered: u64,
    pub qos_active: bool,
    pub audio_route_name: Option<String>,
    pub is_bluetooth_route: bool,
}

pub struct FfiUsbDevice {
    pub serial: String,
    pub model: String,
    pub state: String,
    pub known_name: Option<String>,
    /// IPv4 addresses the device reports for itself; match them against a discovered
    /// receiver's host to know the USB device and the LAN receiver are the same machine.
    pub lan_ips: Vec<String>,
}

pub struct FfiFirewallStatus {
    pub verdict: String,
    pub exe_path: String,
    pub profiles: Vec<String>,
}

pub struct FfiFirewallFixResult {
    pub outcome: String,
    pub status: Option<FfiFirewallStatus>,
    pub message: Option<String>,
}

#[cfg(target_os = "windows")]
impl From<driftless_platform_win::firewall::FirewallStatus> for FfiFirewallStatus {
    fn from(status: driftless_platform_win::firewall::FirewallStatus) -> Self {
        Self {
            verdict: status.verdict.as_str().into(),
            exe_path: status.exe_path,
            profiles: status.profiles,
        }
    }
}

#[cfg(target_os = "windows")]
impl From<driftless_platform_win::firewall::FixOutcome> for FfiFirewallFixResult {
    fn from(result: driftless_platform_win::firewall::FixOutcome) -> Self {
        use driftless_platform_win::firewall::FixOutcome;

        let (outcome, status, message) = match result {
            FixOutcome::Applied(status) => ("applied", Some(status.into()), None),
            FixOutcome::Removed(status) => ("removed", Some(status.into()), None),
            FixOutcome::Cancelled => ("cancelled", None, None),
            FixOutcome::Failed(message) => ("failed", None, Some(message)),
        };
        Self {
            outcome: outcome.into(),
            status,
            message,
        }
    }
}

#[cfg(not(target_os = "windows"))]
fn unsupported_firewall_change() -> FfiFirewallFixResult {
    FfiFirewallFixResult {
        outcome: "failed".into(),
        status: None,
        message: Some("Windows Defender Firewall is only available on Windows".into()),
    }
}

/// Uses flutter_rust_bridge's default worker pool for the COM call.
pub fn check_firewall() -> FfiFirewallStatus {
    #[cfg(target_os = "windows")]
    {
        driftless_platform_win::firewall::check().into()
    }
    #[cfg(not(target_os = "windows"))]
    {
        FfiFirewallStatus {
            verdict: "unsupported".into(),
            exe_path: String::new(),
            profiles: Vec::new(),
        }
    }
}

/// Runs the elevation request and waits on a flutter_rust_bridge worker.
pub fn fix_firewall() -> FfiFirewallFixResult {
    #[cfg(target_os = "windows")]
    {
        driftless_platform_win::firewall::apply_fix().into()
    }
    #[cfg(not(target_os = "windows"))]
    {
        unsupported_firewall_change()
    }
}

/// Runs the elevation request and waits on a flutter_rust_bridge worker.
pub fn remove_firewall_rule() -> FfiFirewallFixResult {
    #[cfg(target_os = "windows")]
    {
        driftless_platform_win::firewall::remove_rule().into()
    }
    #[cfg(not(target_os = "windows"))]
    {
        unsupported_firewall_change()
    }
}

#[flutter_rust_bridge::frb]
pub struct FfiAppSettings {
    #[frb(default = false)]
    pub stop_on_audio_device_enabled: bool,
    #[frb(default = "any")]
    pub stop_on_audio_device_mode: String,
    #[frb(default = [])]
    pub stop_on_audio_devices: Vec<FfiStoredAudioDevice>,
    pub device_name: String,
    pub default_role: String,
    pub auto_enter_role: bool,
    pub auto_reconnect: bool,
    pub mute_local_on_stream: bool,
    pub close_to_tray: bool,
    pub launch_at_startup: bool,
    pub pause_on_noisy: bool,
    pub preferred_peer_pubkey: Option<String>,
    pub multi_device_policy: String,
    pub receiver_port: u16,
    pub target_buffer_ms: f64,
    pub adaptive_jitter: bool,
    pub try_exclusive: bool,
    pub capture_mode: String,
    pub selected_device_id: Option<String>,
    pub sample_format: String,
    pub redundancy_mode: String,
    pub theme_mode: String,
    pub use_system_accent: bool,
    pub seed_color_argb: u32,
    pub color_style: String,
    pub liquid_glass_quality: String,
}

#[flutter_rust_bridge::frb(sync)]
pub fn get_settings() -> FfiAppSettings {
    let settings = Engine::global().settings();
    FfiAppSettings {
        stop_on_audio_device_enabled: settings.stop_on_audio_device_enabled,
        stop_on_audio_device_mode: settings.stop_on_audio_device_mode.as_str().into(),
        stop_on_audio_devices: settings
            .stop_on_audio_devices
            .into_iter()
            .map(|d| FfiStoredAudioDevice {
                device_id: d.device_id,
                name: d.name,
            })
            .collect(),
        device_name: settings.device_name,
        default_role: settings.default_role,
        auto_enter_role: settings.auto_enter_role,
        auto_reconnect: settings.auto_reconnect,
        mute_local_on_stream: settings.mute_local_on_stream,
        close_to_tray: settings.close_to_tray,
        launch_at_startup: settings.launch_at_startup,
        pause_on_noisy: settings.pause_on_noisy,
        preferred_peer_pubkey: settings.preferred_peer_pubkey,
        multi_device_policy: settings.multi_device_policy.as_str().into(),
        receiver_port: settings.receiver_port,
        target_buffer_ms: settings.target_buffer_ms,
        adaptive_jitter: settings.adaptive_jitter,
        try_exclusive: settings.try_exclusive,
        capture_mode: settings.capture_mode,
        selected_device_id: settings.selected_device_id,
        sample_format: settings.sample_format,
        redundancy_mode: settings.redundancy_mode,
        theme_mode: settings.theme_mode,
        use_system_accent: settings.use_system_accent,
        seed_color_argb: settings.seed_color_argb,
        color_style: settings.color_style,
        liquid_glass_quality: settings.liquid_glass_quality,
    }
}

#[flutter_rust_bridge::frb(sync)]
pub fn save_settings(settings: FfiAppSettings) -> Result<(), String> {
    Engine::global()
        .save_general_settings(AppSettings {
            device_name: settings.device_name,
            default_role: settings.default_role,
            auto_enter_role: settings.auto_enter_role,
            auto_reconnect: settings.auto_reconnect,
            mute_local_on_stream: settings.mute_local_on_stream,
            close_to_tray: settings.close_to_tray,
            launch_at_startup: settings.launch_at_startup,
            pause_on_noisy: settings.pause_on_noisy,
            preferred_peer_pubkey: settings.preferred_peer_pubkey,
            multi_device_policy: MultiDevicePolicy::from_str_lossy(&settings.multi_device_policy)?,
            receiver_port: settings.receiver_port,
            target_buffer_ms: settings.target_buffer_ms,
            adaptive_jitter: settings.adaptive_jitter,
            try_exclusive: settings.try_exclusive,
            capture_mode: settings.capture_mode,
            selected_device_id: settings.selected_device_id,
            sample_format: settings.sample_format,
            redundancy_mode: settings.redundancy_mode,
            theme_mode: settings.theme_mode,
            use_system_accent: settings.use_system_accent,
            seed_color_argb: settings.seed_color_argb,
            color_style: settings.color_style,
            liquid_glass_quality: settings.liquid_glass_quality,
            ..AppSettings::default()
        })
        .map_err(|error| error.to_string())
}

#[flutter_rust_bridge::frb(sync)]
pub fn set_close_to_tray(enabled: bool) -> Result<(), String> {
    Engine::global()
        .set_close_to_tray(enabled)
        .map_err(|error| error.to_string())
}

#[flutter_rust_bridge::frb(sync)]
pub fn set_launch_at_startup(enabled: bool) -> Result<(), String> {
    Engine::global()
        .set_launch_at_startup(enabled)
        .map_err(|error| error.to_string())
}

#[flutter_rust_bridge::frb(sync)]
pub fn is_launch_at_startup_enabled() -> bool {
    Engine::global().is_launch_at_startup_enabled()
}

#[flutter_rust_bridge::frb(sync)]
pub fn set_preferred_peer(pubkey_b64: Option<String>) -> Result<(), String> {
    Engine::global()
        .set_preferred_peer(pubkey_b64)
        .map_err(|error| error.to_string())
}

#[flutter_rust_bridge::frb(sync)]
pub fn set_multi_device_policy(policy: String) -> Result<(), String> {
    Engine::global()
        .set_multi_device_policy(MultiDevicePolicy::from_str_lossy(&policy)?)
        .map_err(|error| error.to_string())
}

#[flutter_rust_bridge::frb(sync)]
pub fn set_device_name(name: String) -> Result<(), String> {
    Engine::global()
        .set_device_name(name)
        .map_err(|error| error.to_string())
}

pub struct FfiDiscoveredReceiver {
    pub fullname: String,
    pub name: String,
    pub host: String,
    pub port: u16,
    pub fingerprint: String,
    pub pubkey_b64: String,
    pub trusted: bool,
}

pub struct FfiTrustedPeer {
    pub pubkey_b64: String,
    pub fingerprint: String,
    pub name: String,
    pub paired_at_epoch_secs: u64,
    pub last_seen_epoch_secs: u64,
}

#[cfg_attr(target_os = "android", derive(serde::Serialize))]
pub struct FfiPendingPair {
    pub seq: u64,
    pub name: String,
    pub host: String,
    pub fingerprint: String,
    pub sas_code: String,
}

impl From<PendingPairNotice> for FfiPendingPair {
    fn from(notice: PendingPairNotice) -> Self {
        Self {
            seq: notice.seq,
            name: notice.name,
            host: notice.host,
            fingerprint: notice.fingerprint,
            sas_code: notice.sas_code,
        }
    }
}

#[cfg_attr(target_os = "android", derive(serde::Serialize))]
pub struct FfiAwaitingPair {
    pub name: String,
    pub sas_code: String,
}

impl From<AwaitingPairNotice> for FfiAwaitingPair {
    fn from(notice: AwaitingPairNotice) -> Self {
        Self {
            name: notice.name,
            sas_code: notice.sas_code,
        }
    }
}

#[cfg_attr(target_os = "android", derive(serde::Serialize))]
pub struct FfiPairedPeerNotice {
    pub seq: u64,
    pub name: String,
    pub host: String,
    pub port: u16,
    pub fingerprint: String,
    pub pubkey_b64: String,
    pub sas_code: String,
}

impl From<PairedPeerNotice> for FfiPairedPeerNotice {
    fn from(notice: PairedPeerNotice) -> Self {
        Self {
            seq: notice.seq,
            name: notice.name,
            host: notice.host,
            port: notice.port,
            fingerprint: notice.fingerprint,
            pubkey_b64: notice.pubkey_b64,
            sas_code: notice.sas_code,
        }
    }
}

pub struct FfiAudioEndpoint {
    pub device_id: String,
    pub name: String,
    pub is_default: bool,
    pub sample_rate: u32,
    pub channels: u16,
}

#[flutter_rust_bridge::frb(sync)]
pub fn engine_instance_id() -> u64 {
    Engine::global().instance_id()
}

#[flutter_rust_bridge::frb(sync)]
pub fn get_snapshot() -> FfiEngineSnapshot {
    let snapshot = Engine::global().snapshot();
    let state = match snapshot.state {
        EngineState::Idle => "Idle",
        EngineState::UdpProbeReceiving => "UdpProbeReceiving",
        EngineState::Sending => "Sending",
        EngineState::Reconnecting => "Reconnecting",
        EngineState::ReceivingWaiting => "ReceivingWaiting",
        EngineState::ReceivingStreaming => "ReceivingStreaming",
        EngineState::Error => "Error",
    };
    FfiEngineSnapshot {
        stop_on_audio_device_enabled: snapshot.stop_on_audio_device_enabled,
        last_auto_stop: snapshot.last_auto_stop.map(|notice| FfiAutoStopNotice {
            seq: notice.seq,
            reason: notice.reason,
            device_name: notice.device_name,
        }),
        instance_id: snapshot.instance_id,
        state: state.into(),
        platform: snapshot.platform,
        bind_addr: snapshot.bind_addr,
        usb_reverse_ready: snapshot.usb_reverse_ready,
        usb_reverse_error: snapshot.usb_reverse_error,
        packets_received: snapshot.packets_received,
        packets_lost: snapshot.packets_lost,
        out_of_order: snapshot.out_of_order,
        jitter_p50_ms: snapshot.jitter_p50_ms,
        jitter_p99_ms: snapshot.jitter_p99_ms,
        jitter_max_ms: snapshot.jitter_max_ms,
        max_gap_ms: snapshot.max_gap_ms,
        clock_skew_ppm: snapshot.clock_skew_ppm,
        last_probe_summary: snapshot.last_probe_summary,
        last_error: snapshot.last_error,
        reconnect_attempt: snapshot.reconnect_attempt,
        playback_muted: snapshot.playback_muted,
        role: snapshot.role,
        peer_addr: snapshot.peer_addr,
        transport_mode: snapshot.transport_mode,
        capture_mode: snapshot.capture_mode,
        src_sample_rate: snapshot.src_sample_rate,
        dst_sample_rate: snapshot.dst_sample_rate,
        channels: snapshot.channels,
        wire_format: snapshot.wire_format,
        format_gen: snapshot.format_gen,
        target_buffer_ms: snapshot.target_buffer_ms,
        buffer_level_ms: snapshot.buffer_level_ms,
        drift_ppm: snapshot.drift_ppm,
        rtt_ms: snapshot.rtt_ms,
        output_latency_ms: snapshot.output_latency_ms,
        estimated_e2e_latency_ms: snapshot.estimated_e2e_latency_ms,
        lat_wire_ms: snapshot.lat_wire_ms,
        lat_jitter_buffer_ms: snapshot.lat_jitter_buffer_ms,
        lat_sink_queue_ms: snapshot.lat_sink_queue_ms,
        lat_resampler_ms: snapshot.lat_resampler_ms,
        lat_output_ms: snapshot.lat_output_ms,
        lat_sender_ms: snapshot.lat_sender_ms,
        underruns: snapshot.underruns,
        overruns: snapshot.overruns,
        packets_sent: snapshot.packets_sent,
        rms_dbfs: snapshot.rms_dbfs,
        peak_dbfs: snapshot.peak_dbfs,
        aaudio_sharing_mode: snapshot.aaudio_sharing_mode,
        aaudio_burst_frames: snapshot.aaudio_burst_frames,
        audio_priority_denied: snapshot.audio_priority_denied,
        encrypted: snapshot.encrypted,
        sas_code: snapshot.sas_code,
        peer_name: snapshot.peer_name,
        local_device_name: snapshot.local_device_name,
        local_fingerprint: snapshot.local_fingerprint,
        pending_pair: snapshot.pending_pair.map(Into::into),
        awaiting_pair_confirmation: snapshot.awaiting_pair_confirmation.map(Into::into),
        last_paired_peer: snapshot.last_paired_peer.map(Into::into),
        adaptive_jitter_enabled: snapshot.adaptive_jitter_enabled,
        multi_device_policy: snapshot.multi_device_policy,
        adaptive_target_ms: snapshot.adaptive_target_ms,
        screen_off: snapshot.screen_off,
        redundancy_mode: snapshot.redundancy_mode,
        redundancy_active: snapshot.redundancy_active,
        redundancy_recovered: snapshot.redundancy_recovered,
        qos_active: snapshot.qos_active,
        audio_route_name: snapshot.audio_route_name,
        is_bluetooth_route: snapshot.is_bluetooth_route,
    }
}

pub fn list_render_endpoints() -> Result<Vec<FfiAudioEndpoint>, String> {
    Engine::global().list_render_endpoints().map(|endpoints| {
        endpoints
            .into_iter()
            .map(|endpoint| FfiAudioEndpoint {
                device_id: endpoint.device_id,
                name: endpoint.name,
                is_default: endpoint.is_default,
                sample_rate: endpoint.sample_rate,
                channels: endpoint.channels,
            })
            .collect()
    })
}

#[flutter_rust_bridge::frb(sync)]
pub fn list_usb_devices() -> Vec<FfiUsbDevice> {
    Engine::global()
        .list_usb_devices()
        .into_iter()
        .map(|device| FfiUsbDevice {
            serial: device.serial,
            model: device.model,
            state: device.state,
            known_name: device.known_name,
            lan_ips: device.lan_ips,
        })
        .collect()
}

fn parse_sample_format(sample_format: &str) -> Result<SampleFormat, String> {
    match sample_format {
        "s24" => Ok(SampleFormat::S24Packed),
        "f32" => Ok(SampleFormat::F32),
        "s16" => Ok(SampleFormat::S16),
        _ => Err(format!("unknown sample format: {sample_format}")),
    }
}

fn parse_capture_mode(
    capture_mode: &str,
    device_id: Option<String>,
) -> Result<SenderCaptureMode, String> {
    match capture_mode {
        "process_loopback" => Ok(SenderCaptureMode::ProcessLoopback),
        "endpoint_loopback" => Ok(SenderCaptureMode::EndpointLoopback {
            device_id,
            shrink_period: true,
        }),
        "android_playback" => Ok(SenderCaptureMode::AndroidPlayback),
        "test_tone" => Ok(SenderCaptureMode::TestTone {
            freq_hz: 440.0,
            sample_rate: 48_000,
        }),
        _ => Err(format!("unknown capture mode: {capture_mode}")),
    }
}

fn normalize_pairing_value(value: Option<String>) -> Option<String> {
    value
        .as_deref()
        .map(str::trim)
        .filter(|value| !value.is_empty())
        .map(str::to_owned)
}

pub fn start_audio_sender(
    target_host: String,
    port: u16,
    capture_mode: String,
    device_id: Option<String>,
    sample_format: String,
    expected_peer_pubkey_b64: Option<String>,
    redundancy_mode: String,
) -> Result<(), String> {
    let engine = Engine::global();
    let settings = engine.settings();
    let sample_format = parse_sample_format(&sample_format)?;
    let redundancy_mode = match redundancy_mode.as_str() {
        "off" => RedundancyMode::Off,
        "auto" => RedundancyMode::Auto,
        "always" => RedundancyMode::Always,
        _ => return Err(format!("unknown redundancy mode: {redundancy_mode}")),
    };
    let expected_peer_pubkey_b64 = normalize_pairing_value(expected_peer_pubkey_b64);
    let capture_mode = parse_capture_mode(&capture_mode, device_id)?;
    let host = target_host
        .strip_prefix('[')
        .and_then(|host| host.strip_suffix(']'))
        .unwrap_or(&target_host);
    let addresses = (host, port)
        .to_socket_addrs()
        .map_err(|error| error.to_string())?;
    let mut last_error = None;
    for target_addr in addresses {
        match engine.start_audio_sender(SenderConfig {
            target_addr,
            media_transport: MediaTransport::Udp,
            usb_serial: None,
            capture_mode: capture_mode.clone(),
            sample_format,
            encrypted: true,
            expected_peer_pubkey_b64: expected_peer_pubkey_b64.clone(),
            redundancy_mode,
            auto_reconnect: settings.auto_reconnect,
            mute_local_on_stream: settings.mute_local_on_stream,
        }) {
            Ok(()) => return Ok(()),
            Err(error) if is_sender_connect_failure(&error) => {
                last_error = Some(error);
            }
            Err(error) => return Err(error.to_string()),
        }
    }
    Err(last_error.map_or_else(
        || format!("no address found for {target_host}"),
        |error| error.to_string(),
    ))
}

pub fn start_usb_audio_sender(
    serial: String,
    remote_port: u16,
    capture_mode: String,
    device_id: Option<String>,
    sample_format: String,
    expected_peer_pubkey_b64: Option<String>,
) -> Result<(), String> {
    start_framed_usb_sender(
        Some(serial),
        remote_port,
        &capture_mode,
        device_id,
        &sample_format,
        normalize_pairing_value(expected_peer_pubkey_b64),
    )
}

pub fn probe_usb_reverse() -> bool {
    probe_usb_reverse_at((Ipv4Addr::LOCALHOST, USB_REVERSE_DEVICE_PORT).into())
}

pub fn start_loopback_audio_sender(
    capture_mode: String,
    sample_format: String,
    expected_peer_pubkey_b64: String,
    device_id: Option<String>,
) -> Result<(), String> {
    start_framed_usb_sender(
        None,
        USB_REVERSE_DEVICE_PORT,
        &capture_mode,
        device_id,
        &sample_format,
        Some(expected_peer_pubkey_b64.trim().to_owned()),
    )
}

fn start_framed_usb_sender(
    usb_serial: Option<String>,
    port: u16,
    capture_mode: &str,
    device_id: Option<String>,
    sample_format: &str,
    expected_peer_pubkey_b64: Option<String>,
) -> Result<(), String> {
    let engine = Engine::global();
    let settings = engine.settings();
    engine
        .start_audio_sender(SenderConfig {
            target_addr: (Ipv4Addr::LOCALHOST, port).into(),
            media_transport: MediaTransport::TcpFramed,
            usb_serial,
            capture_mode: parse_capture_mode(capture_mode, device_id)?,
            sample_format: parse_sample_format(sample_format)?,
            encrypted: true,
            expected_peer_pubkey_b64,
            redundancy_mode: RedundancyMode::Off,
            auto_reconnect: settings.auto_reconnect,
            mute_local_on_stream: settings.mute_local_on_stream,
        })
        .map_err(|error| error.to_string())
}

#[flutter_rust_bridge::frb(sync)]
pub fn start_audio_receiver(
    port: u16,
    target_buffer_ms: f64,
    try_exclusive: bool,
    adaptive_jitter: bool,
) -> Result<String, String> {
    Engine::global()
        .start_audio_receiver(ReceiverConfig {
            port,
            target_buffer_ms,
            try_exclusive,
            output_device_id: None,
            headless_sink_rate: None,
            adaptive_jitter,
            allow_unencrypted: false,
            enable_mdns: true,
            usb_reverse: cfg!(target_os = "windows"),
            pair_confirm_timeout: PAIR_CONFIRM_TIMEOUT,
            pair_reject_cooldown: PAIR_REJECT_COOLDOWN,
        })
        .map(|address| address.to_string())
        .map_err(|error| error.to_string())
}

#[flutter_rust_bridge::frb(sync)]
pub fn set_adaptive_jitter(enabled: bool) {
    Engine::global().set_adaptive_jitter(enabled);
}

#[flutter_rust_bridge::frb(sync)]
pub fn respond_pairing_request(seq: u64, accept: bool) -> bool {
    Engine::global().respond_pairing_request(seq, accept)
}

#[flutter_rust_bridge::frb(sync)]
pub fn list_trusted_peers() -> Vec<FfiTrustedPeer> {
    Engine::global()
        .trusted_peers()
        .into_iter()
        .map(|peer| FfiTrustedPeer {
            pubkey_b64: peer.pubkey_b64,
            fingerprint: peer.fingerprint,
            name: peer.name,
            paired_at_epoch_secs: peer.paired_at_epoch_secs,
            last_seen_epoch_secs: peer.last_seen_epoch_secs,
        })
        .collect()
}

#[flutter_rust_bridge::frb(sync)]
pub fn revoke_trusted_peer(pubkey_b64: String) -> bool {
    Engine::global().revoke_trusted_peer(&pubkey_b64)
}

#[flutter_rust_bridge::frb(sync)]
pub fn start_discovery() -> Result<(), String> {
    Engine::global()
        .start_discovery()
        .map_err(|error| error.to_string())
}

#[flutter_rust_bridge::frb(sync)]
pub fn refresh_discovery() -> Result<(), String> {
    Engine::global()
        .refresh_discovery()
        .map_err(|error| error.to_string())
}

#[flutter_rust_bridge::frb(sync)]
pub fn list_discovered_receivers() -> Vec<FfiDiscoveredReceiver> {
    Engine::global()
        .discovered_receivers()
        .into_iter()
        .map(|receiver| FfiDiscoveredReceiver {
            fullname: receiver.fullname,
            name: receiver.name,
            host: receiver.host,
            port: receiver.port,
            fingerprint: receiver.fingerprint,
            pubkey_b64: receiver.pubkey_b64,
            trusted: receiver.trusted,
        })
        .collect()
}

#[flutter_rust_bridge::frb(sync)]
pub fn init_windows_tray() -> Result<(), String> {
    Engine::global().init_windows_tray()
}

#[flutter_rust_bridge::frb(sync)]
pub fn set_target_buffer_ms(target_buffer_ms: f64) -> Result<(), String> {
    Engine::global()
        .set_target_buffer_ms(target_buffer_ms)
        .map_err(|error| error.to_string())
}

pub fn export_latency_trace() -> Result<String, String> {
    Engine::global()
        .export_latency_trace(None)
        .map(|path| path.to_string_lossy().into_owned())
        .map_err(|error| error.to_string())
}

#[flutter_rust_bridge::frb(sync)]
pub fn start_udp_probe_receiver(port: u16) -> Result<String, String> {
    Engine::global()
        .start_udp_probe_receiver(port)
        .map(|addr| addr.to_string())
        .map_err(|error| error.to_string())
}

pub fn stop_engine() -> Result<(), String> {
    Engine::global().stop().map_err(|error| error.to_string())
}

pub fn run_audio_hardware_probe(try_exclusive: bool) -> Result<String, String> {
    Engine::global().run_audio_hardware_probe(try_exclusive)
}
