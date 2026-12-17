mod discovery;
mod latency_trace;
mod pairing;
mod receiver;
mod sender;
mod settings;
mod transport;
mod trust;
mod udp_probe;
mod usb;

pub use discovery::DiscoveredReceiver;
pub use driftless_core::protocol::{MediaTransport, SampleFormat};
#[cfg(target_os = "android")]
pub use driftless_platform_android::{
    push_playback_capture, start_playback_capture, stop_playback_capture,
};
pub use pairing::{
    AwaitingPairNotice, PairedPeerNotice, PendingPairNotice, PAIR_CONFIRM_TIMEOUT,
    PAIR_REJECT_COOLDOWN,
};
pub use receiver::ReceiverConfig;
pub use sender::is_sender_connect_failure;
pub use sender::{RedundancyMode, SenderCaptureMode, SenderConfig};
pub use settings::{AppSettings, AudioDeviceStopMode, MultiDevicePolicy, StoredAudioDevice};

#[derive(Clone, Debug, Deserialize, PartialEq, Eq, Serialize)]
pub struct AutoStopNotice {
    pub seq: u64,
    pub reason: String,
    pub device_name: String,
}

pub struct WatchableAudioEndpoint {
    pub device_id: String,
    pub name: String,
    pub state: String,
    pub is_default: bool,
    pub is_headphone_hint: bool,
}

fn should_stop_on_audio_event(
    enabled: bool,
    mode: AudioDeviceStopMode,
    devices: &[StoredAudioDevice],
    device_id: &str,
    device_name: &str,
    became_default: bool,
    became_active: bool,
) -> Option<String> {
    if !enabled || !(became_default || mode == AudioDeviceStopMode::Any && became_active) {
        return None;
    }
    let stored = devices.iter().find(|d| d.device_id == device_id)?;
    Some(
        [device_name.trim(), stored.name.trim()]
            .into_iter()
            .find(|s| !s.is_empty())
            .unwrap_or("指定播放设备")
            .to_owned(),
    )
}

type ActiveDevice = (String, String, bool);

fn matching_active_audio_device(
    enabled: bool,
    mode: AudioDeviceStopMode,
    devices: &[StoredAudioDevice],
    active: &[ActiveDevice],
) -> Option<(String, bool)> {
    if !enabled || devices.is_empty() {
        return None;
    }
    let mut first = None;
    for (id, name, is_default) in active {
        if let Some(name) =
            should_stop_on_audio_event(enabled, mode, devices, id, name, *is_default, true)
        {
            if *is_default {
                return Some((name, true));
            }
            first.get_or_insert((name, false));
        }
    }
    first
}

pub use trust::TrustedPeer;
pub use usb::{probe_usb_reverse_at, UsbDevice, USB_REVERSE_DEVICE_PORT};

use discovery::MdnsBrowser;
use driftless_core::protocol::LatencyBreakdown;
use driftless_core::stats::JitterReport;
use serde::{Deserialize, Serialize};
use settings::SettingsStore;
use std::hash::{BuildHasher, RandomState};
use std::io;
use std::net::SocketAddr;
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, AtomicU64, AtomicU8, Ordering};
use std::sync::{Arc, Mutex, OnceLock, RwLock};
use trust::TrustStore;
use udp_probe::UdpProbe;

static ENGINE: OnceLock<Arc<Engine>> = OnceLock::new();
static NEXT_INSTANCE_ID: OnceLock<AtomicU64> = OnceLock::new();

#[derive(Clone, Copy, Debug, Deserialize, PartialEq, Eq, Serialize)]
pub enum EngineState {
    Idle,
    UdpProbeReceiving,
    Sending,
    Reconnecting,
    ReceivingWaiting,
    ReceivingStreaming,
    Error,
}

#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(default)]
pub struct EngineSnapshot {
    pub instance_id: u64,
    pub state: EngineState,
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
    /// True when the OS refused to raise a receiver audio thread's priority (Android only).
    pub audio_priority_denied: bool,
    pub encrypted: bool,
    pub sas_code: Option<String>,
    pub peer_name: Option<String>,
    pub local_device_name: String,
    pub local_fingerprint: String,
    pub pending_pair: Option<PendingPairNotice>,
    pub awaiting_pair_confirmation: Option<AwaitingPairNotice>,
    pub last_paired_peer: Option<PairedPeerNotice>,
    pub adaptive_jitter_enabled: bool,
    pub multi_device_policy: String,
    pub stop_on_audio_device_enabled: bool,
    pub last_auto_stop: Option<AutoStopNotice>,
    pub adaptive_target_ms: f64,
    pub screen_off: bool,
    pub redundancy_mode: String,
    pub redundancy_active: bool,
    pub redundancy_recovered: u64,
    pub qos_active: bool,
    pub audio_route_name: Option<String>,
    pub is_bluetooth_route: bool,
}

impl Default for EngineSnapshot {
    fn default() -> Self {
        Self {
            instance_id: 0,
            state: EngineState::Idle,
            platform: std::env::consts::OS.into(),
            bind_addr: None,
            usb_reverse_ready: Vec::new(),
            usb_reverse_error: None,
            packets_received: 0,
            packets_lost: 0,
            out_of_order: 0,
            jitter_p50_ms: 0.0,
            jitter_p99_ms: 0.0,
            jitter_max_ms: 0.0,
            max_gap_ms: 0.0,
            clock_skew_ppm: None,
            last_probe_summary: None,
            last_error: None,
            reconnect_attempt: 0,
            playback_muted: false,
            role: "Idle".into(),
            peer_addr: None,
            transport_mode: String::new(),
            capture_mode: None,
            src_sample_rate: 0,
            dst_sample_rate: 0,
            channels: 0,
            wire_format: String::new(),
            format_gen: 0,
            target_buffer_ms: 0.0,
            buffer_level_ms: 0.0,
            drift_ppm: 0.0,
            rtt_ms: 0.0,
            output_latency_ms: 0.0,
            estimated_e2e_latency_ms: 0.0,
            lat_wire_ms: 0.0,
            lat_jitter_buffer_ms: 0.0,
            lat_sink_queue_ms: 0.0,
            lat_resampler_ms: 0.0,
            lat_output_ms: 0.0,
            lat_sender_ms: 0.0,
            underruns: 0,
            overruns: 0,
            packets_sent: 0,
            rms_dbfs: -120.0,
            peak_dbfs: -120.0,
            aaudio_sharing_mode: None,
            aaudio_burst_frames: 0,
            audio_priority_denied: false,
            encrypted: false,
            sas_code: None,
            peer_name: None,
            local_device_name: String::new(),
            local_fingerprint: String::new(),
            pending_pair: None,
            awaiting_pair_confirmation: None,
            last_paired_peer: None,
            adaptive_jitter_enabled: true,
            multi_device_policy: MultiDevicePolicy::default().as_str().into(),
            stop_on_audio_device_enabled: false,
            last_auto_stop: None,
            adaptive_target_ms: 0.0,
            screen_off: false,
            redundancy_mode: RedundancyMode::default().as_str().into(),
            redundancy_active: false,
            redundancy_recovered: 0,
            qos_active: false,
            audio_route_name: None,
            is_bluetooth_route: false,
        }
    }
}

impl EngineSnapshot {
    fn set_latency(&mut self, latency: LatencyBreakdown) {
        self.lat_wire_ms = latency.wire_ms;
        self.lat_jitter_buffer_ms = latency.jitter_buffer_ms;
        self.lat_sink_queue_ms = latency.sink_queue_ms;
        self.lat_resampler_ms = latency.resampler_ms;
        self.lat_output_ms = latency.output_ms;
        self.lat_sender_ms = latency.sender_ms;
        self.estimated_e2e_latency_ms = latency.total_ms();
    }

    fn latency(&self) -> LatencyBreakdown {
        LatencyBreakdown {
            wire_ms: self.lat_wire_ms,
            jitter_buffer_ms: self.lat_jitter_buffer_ms,
            sink_queue_ms: self.lat_sink_queue_ms,
            resampler_ms: self.lat_resampler_ms,
            output_ms: self.lat_output_ms,
            sender_ms: self.lat_sender_ms,
        }
    }
}

pub struct AudioEndpointSummary {
    pub device_id: String,
    pub name: String,
    pub is_default: bool,
    pub sample_rate: u32,
    pub channels: u16,
}

struct Status {
    snapshot: EngineSnapshot,
    receiver_peer_pubkey_b64: Option<String>,
    pair_confirmation: pairing::PairConfirmation,
    udp_report: JitterReport,
    latency_trace: Option<Arc<Mutex<latency_trace::LatencyTrace>>>,
    #[cfg(target_os = "windows")]
    tray: Option<driftless_platform_win::WinTrayHandle>,
}

impl Status {
    fn reset(&mut self, state: EngineState, role: &str) {
        self.set_state(state);
        self.receiver_peer_pubkey_b64 = None;
        let (usb_reverse_ready, usb_reverse_error) = if state == EngineState::ReceivingStreaming {
            (
                std::mem::take(&mut self.snapshot.usb_reverse_ready),
                self.snapshot.usb_reverse_error.take(),
            )
        } else {
            (Vec::new(), None)
        };
        self.snapshot = EngineSnapshot {
            instance_id: self.snapshot.instance_id,
            usb_reverse_ready,
            usb_reverse_error,
            last_probe_summary: self.snapshot.last_probe_summary.take(),
            local_device_name: std::mem::take(&mut self.snapshot.local_device_name),
            local_fingerprint: std::mem::take(&mut self.snapshot.local_fingerprint),
            pending_pair: self.snapshot.pending_pair.take(),
            last_paired_peer: self.snapshot.last_paired_peer.take(),
            stop_on_audio_device_enabled: self.snapshot.stop_on_audio_device_enabled,
            last_auto_stop: self.snapshot.last_auto_stop.take(),
            adaptive_jitter_enabled: self.snapshot.adaptive_jitter_enabled,
            multi_device_policy: std::mem::take(&mut self.snapshot.multi_device_policy),
            screen_off: self.snapshot.screen_off,
            audio_route_name: self.snapshot.audio_route_name.take(),
            is_bluetooth_route: self.snapshot.is_bluetooth_route,
            state,
            role: role.into(),
            ..EngineSnapshot::default()
        };
    }

    fn set_state(&mut self, state: EngineState) {
        #[cfg(target_os = "windows")]
        if self.snapshot.state != state {
            if let Some(tray) = &self.tray {
                tray.set_tooltip(tray_tooltip(state));
            }
        }
        self.snapshot.state = state;
    }

    fn update_identity(&mut self, trust: &TrustStore) {
        self.snapshot.local_device_name = trust.device_name().into();
        self.snapshot.local_fingerprint = trust.local_fingerprint();
    }

    fn update_udp(&mut self, report: JitterReport) {
        self.snapshot.packets_received = report.packets_received;
        self.snapshot.packets_lost = report.packets_lost;
        self.snapshot.out_of_order = report.out_of_order;
        self.snapshot.jitter_p50_ms = report.transit_jitter.p50_ms;
        self.snapshot.jitter_p99_ms = report.transit_jitter.p99_ms;
        self.snapshot.jitter_max_ms = report.transit_jitter.max_ms;
        self.snapshot.max_gap_ms = report.max_gap_ms;
        self.snapshot.clock_skew_ppm = report.clock_skew_ppm;
        self.udp_report = report;
    }

    fn socket_error(&mut self, error: &io::Error) {
        self.set_state(EngineState::Error);
        self.snapshot.reconnect_attempt = 0;
        self.snapshot.bind_addr = None;
        self.snapshot.last_error = Some(error.to_string());
    }
}

#[cfg(target_os = "windows")]
fn tray_tooltip(state: EngineState) -> &'static str {
    match state {
        EngineState::Idle => "Driftless",
        EngineState::UdpProbeReceiving => "Driftless · UDP probe",
        EngineState::Sending => "Driftless · Sending",
        EngineState::Reconnecting => "Driftless · Reconnecting",
        EngineState::ReceivingWaiting => "Driftless · Waiting for sender",
        EngineState::ReceivingStreaming => "Driftless · Receiving",
        EngineState::Error => "Driftless · Error",
    }
}

struct JitterSettings {
    adaptive: AtomicBool,
    screen_off: AtomicBool,
}

impl Default for JitterSettings {
    fn default() -> Self {
        Self {
            adaptive: AtomicBool::new(true),
            screen_off: AtomicBool::new(false),
        }
    }
}

pub struct Engine {
    instance_id: u64,
    worker: Mutex<Option<EngineWorker>>,
    hardware_probe: Mutex<()>,
    status: Arc<RwLock<Status>>,
    trust: Arc<Mutex<TrustStore>>,
    settings: Mutex<SettingsStore>,
    #[cfg(target_os = "windows")]
    audio_device_watcher: Mutex<Option<driftless_platform_win::WinAudioDeviceWatcher>>,
    #[cfg(test)]
    fail_watcher_start: AtomicBool,
    #[cfg(test)]
    test_active_devices: Mutex<Option<Result<Vec<ActiveDevice>, String>>>,
    multi_device_policy: Arc<AtomicU8>,
    browser: Mutex<Option<MdnsBrowser>>,
    jitter: Arc<JitterSettings>,
    playback_muted: Arc<AtomicBool>,
    trace_export: Mutex<()>,
}

enum EngineWorker {
    Probe(UdpProbe),
    Sender(transport::Worker),
    Receiver(transport::Worker, Arc<AtomicU64>),
}

impl EngineWorker {
    fn is_finished(&self) -> bool {
        match self {
            Self::Probe(worker) => worker.is_finished(),
            Self::Sender(worker) | Self::Receiver(worker, _) => worker.is_finished(),
        }
    }

    fn stop(self) -> io::Result<()> {
        match self {
            Self::Probe(worker) => worker.stop(),
            Self::Sender(worker) | Self::Receiver(worker, _) => worker.stop(),
        }
    }
}

impl Engine {
    pub fn global() -> &'static Arc<Self> {
        ENGINE.get_or_init(|| {
            // Independently loaded copies should expose different IDs, even
            // when each copy has only ever started a single engine.
            let ids = NEXT_INSTANCE_ID.get_or_init(|| {
                let seed = RandomState::new().hash_one(&ENGINE as *const _);
                AtomicU64::new((seed & i64::MAX as u64) | 1)
            });
            let instance_id = ids.fetch_add(1, Ordering::Relaxed);
            Arc::new(Self::with_trust(
                instance_id,
                TrustStore::load_default_desktop(),
            ))
        })
    }

    #[cfg(test)]
    fn new(instance_id: u64) -> Self {
        Self::with_trust(instance_id, TrustStore::new_in_memory("Driftless"))
    }

    fn with_trust(instance_id: u64, mut trust: TrustStore) -> Self {
        let mut settings = SettingsStore::default();
        if let Some(dir) = trust.storage_dir() {
            let _ = settings.load_from_dir(dir.to_owned());
        }
        let policy = settings.settings.multi_device_policy;
        let adaptive = settings.settings.adaptive_jitter;
        trust.set_device_name(settings.settings.device_name.clone());
        let mut status = Status {
            snapshot: EngineSnapshot {
                instance_id,
                multi_device_policy: policy.as_str().into(),
                stop_on_audio_device_enabled: settings.settings.stop_on_audio_device_enabled,
                adaptive_jitter_enabled: adaptive,
                ..EngineSnapshot::default()
            },
            pair_confirmation: pairing::PairConfirmation::default(),
            receiver_peer_pubkey_b64: None,
            udp_report: JitterReport::default(),
            latency_trace: None,
            #[cfg(target_os = "windows")]
            tray: None,
        };
        status.update_identity(&trust);
        Self {
            instance_id,
            worker: Mutex::new(None),
            hardware_probe: Mutex::new(()),
            status: Arc::new(RwLock::new(status)),
            trust: Arc::new(Mutex::new(trust)),
            settings: Mutex::new(settings),
            #[cfg(target_os = "windows")]
            audio_device_watcher: Mutex::new(None),
            #[cfg(test)]
            fail_watcher_start: AtomicBool::new(false),
            #[cfg(test)]
            test_active_devices: Mutex::new(None),
            multi_device_policy: Arc::new(AtomicU8::new(policy.to_u8())),
            browser: Mutex::new(None),
            jitter: Arc::new(JitterSettings {
                adaptive: AtomicBool::new(adaptive),
                ..JitterSettings::default()
            }),
            playback_muted: Arc::new(AtomicBool::new(false)),
            trace_export: Mutex::new(()),
        }
    }

    pub fn instance_id(&self) -> u64 {
        self.instance_id
    }

    pub fn snapshot(&self) -> EngineSnapshot {
        self.status.read().unwrap().snapshot.clone()
    }

    pub fn export_latency_trace(&self, path: Option<PathBuf>) -> io::Result<PathBuf> {
        let _export = self.trace_export.lock().unwrap();
        let trace = self
            .status
            .read()
            .unwrap()
            .latency_trace
            .clone()
            .ok_or_else(|| {
                io::Error::new(
                    io::ErrorKind::NotFound,
                    "no receiver latency trace is available",
                )
            })?;
        // Copy under the trace lock, then format and write without blocking DSP.
        let trace = trace.lock().unwrap().clone();
        let trace_dir = self
            .trust
            .lock()
            .unwrap()
            .storage_dir()
            .map(|dir| dir.join("traces"));
        trace.export(path, trace_dir.as_deref())
    }

    pub fn configure_storage(&self, dir: PathBuf, device_name: Option<String>) -> io::Result<()> {
        let mut settings = self.settings.lock().unwrap();
        let mut loaded = SettingsStore::default();
        loaded.load_from_dir(dir.clone())?;
        self.sync_audio_device_watcher(&loaded.settings)?;
        let mut trust = self.trust.lock().unwrap();
        let previous_pubkey = trust.local_pubkey_b64();
        if let Err(error) = trust.configure_storage(dir, device_name) {
            drop(trust);
            self.finish_settings_change(settings);
            return Err(error);
        }
        *settings = loaded;
        self.apply_settings(&settings.settings, &mut trust, true);
        let pubkey = trust.local_pubkey_b64();
        if pubkey != previous_pubkey {
            let mut browser = self.browser.lock().unwrap();
            if let Some(old) = browser.take() {
                drop(old);
                *browser = MdnsBrowser::start(pubkey).ok();
            }
        }
        drop(trust);
        self.finish_settings_change(settings);
        Ok(())
    }

    pub fn settings(&self) -> AppSettings {
        self.settings.lock().unwrap().settings.clone()
    }

    pub fn save_settings(&self, next: AppSettings) -> io::Result<()> {
        self.change_settings(|settings| *settings = next, true)
    }

    pub fn save_general_settings(&self, mut next: AppSettings) -> io::Result<()> {
        // Merge under the settings lock so a stale UI cannot undo a tray action.
        self.change_settings(
            |settings| {
                next.stop_on_audio_device_enabled = settings.stop_on_audio_device_enabled;
                next.stop_on_audio_device_mode = settings.stop_on_audio_device_mode;
                next.stop_on_audio_devices = std::mem::take(&mut settings.stop_on_audio_devices);
                *settings = next;
            },
            true,
        )
    }

    pub fn set_preferred_peer(&self, pubkey_b64: Option<String>) -> io::Result<()> {
        self.update_settings(|settings| settings.preferred_peer_pubkey = pubkey_b64)
    }

    pub fn set_multi_device_policy(&self, policy: MultiDevicePolicy) -> io::Result<()> {
        self.update_settings(|settings| settings.multi_device_policy = policy)
    }

    pub fn set_device_name(&self, name: String) -> io::Result<()> {
        self.update_settings(|settings| settings.device_name = name)
    }

    pub fn set_close_to_tray(&self, enabled: bool) -> io::Result<()> {
        self.update_settings(|settings| settings.close_to_tray = enabled)
    }

    pub fn set_launch_at_startup(&self, enabled: bool) -> io::Result<()> {
        self.update_settings(|settings| settings.launch_at_startup = enabled)
    }

    pub fn is_launch_at_startup_enabled(&self) -> bool {
        #[cfg(target_os = "windows")]
        return driftless_platform_win::is_launch_at_startup_enabled();
        #[cfg(not(target_os = "windows"))]
        false
    }

    fn persist_settings(store: &mut SettingsStore, next: AppSettings) -> io::Result<()> {
        #[cfg(target_os = "windows")]
        let previous = (next.launch_at_startup != store.settings.launch_at_startup)
            .then(|| store.settings.clone());
        store.save(next)?;
        #[cfg(target_os = "windows")]
        if let Some(previous) = previous {
            if let Err(error) =
                driftless_platform_win::set_launch_at_startup(store.settings.launch_at_startup)
            {
                store.save(previous).map_err(|rollback| {
                    io::Error::other(format!("{error}; restoring settings failed: {rollback}"))
                })?;
                return Err(io::Error::other(error));
            }
        }
        Ok(())
    }

    fn update_settings(&self, update: impl FnOnce(&mut AppSettings)) -> io::Result<()> {
        self.change_settings(update, false)
    }

    fn change_settings(
        &self,
        update: impl FnOnce(&mut AppSettings),
        apply_adaptive: bool,
    ) -> io::Result<()> {
        let mut settings = self.settings.lock().unwrap();
        let mut next = settings.settings.clone();
        update(&mut next);
        let check_active = next.stop_on_audio_device_enabled
            && (!settings.settings.stop_on_audio_device_enabled
                || next.stop_on_audio_device_mode != settings.settings.stop_on_audio_device_mode
                || next.stop_on_audio_devices != settings.settings.stop_on_audio_devices);
        // Register before publishing or persisting anything. A failed start
        // leaves the file, settings, snapshot and tray at the previous value.
        self.sync_audio_device_watcher(&next)?;
        let result = (|| {
            let matched = if check_active {
                self.check_audio_device_rule(&next)?
            } else {
                None
            };
            Self::persist_settings(&mut settings, next)?;
            self.apply_settings(
                &settings.settings,
                &mut self.trust.lock().unwrap(),
                apply_adaptive,
            );
            if let Some((name, is_default)) = matched {
                self.stop_sender_for_audio_device(name, is_default);
            }
            Ok(())
        })();
        self.finish_settings_change(settings);
        result
    }

    fn finish_settings_change(&self, settings: std::sync::MutexGuard<'_, SettingsStore>) {
        // The watcher callback reads settings. Detach under the lock, join outside it.
        #[cfg(target_os = "windows")]
        let retired = if !settings.settings.stop_on_audio_device_enabled {
            self.audio_device_watcher.lock().unwrap().take()
        } else {
            None
        };
        drop(settings);
        #[cfg(target_os = "windows")]
        drop(retired);
    }

    fn apply_settings(&self, settings: &AppSettings, trust: &mut TrustStore, apply_adaptive: bool) {
        trust.set_device_name(settings.device_name.clone());
        let mut status = self.status.write().unwrap();
        status.update_identity(trust);
        #[cfg(target_os = "windows")]
        if let Some(tray) = &status.tray {
            tray.set_close_to_tray(settings.close_to_tray);
            tray.set_auto_stop_checked(settings.stop_on_audio_device_enabled);
        }
        status.snapshot.stop_on_audio_device_enabled = settings.stop_on_audio_device_enabled;
        let policy = settings.multi_device_policy;
        self.multi_device_policy
            .store(policy.to_u8(), Ordering::Release);
        status.snapshot.multi_device_policy = policy.as_str().into();
        if apply_adaptive {
            self.jitter
                .adaptive
                .store(settings.adaptive_jitter, Ordering::Relaxed);
            status.snapshot.adaptive_jitter_enabled = settings.adaptive_jitter;
        }
    }

    pub fn respond_pairing_request(&self, seq: u64, accept: bool) -> bool {
        self.status
            .write()
            .unwrap()
            .pair_confirmation
            .respond(seq, accept)
    }

    pub fn trusted_peers(&self) -> Vec<TrustedPeer> {
        // Online peers advertise their current name; show it without persisting unauthenticated
        // announcements. The stored name is refreshed at the next authenticated handshake.
        let online = self
            .browser
            .lock()
            .unwrap()
            .as_ref()
            .map_or_else(Vec::new, MdnsBrowser::list);
        let mut peers = self.trust.lock().unwrap().trusted_peers();
        for peer in &mut peers {
            if let Some(live) = online.iter().find(|receiver| {
                receiver.pubkey_b64 == peer.pubkey_b64 && !receiver.name.trim().is_empty()
            }) {
                peer.name.clone_from(&live.name);
            }
        }
        peers
    }

    pub fn revoke_trusted_peer(&self, pubkey_b64: &str) -> bool {
        let mut settings = self.settings.lock().unwrap();
        let mut trust = self.trust.lock().unwrap();
        if settings.settings.preferred_peer_pubkey.as_deref() != Some(pubkey_b64) {
            return trust.revoke_peer(pubkey_b64);
        }
        if !trust.is_trusted(pubkey_b64) {
            return false;
        }
        let previous = settings.settings.clone();
        let mut next = previous.clone();
        next.preferred_peer_pubkey = None;
        if settings.save(next).is_err() {
            return false;
        }
        if trust.revoke_peer(pubkey_b64) {
            return true;
        }
        let _ = settings.save(previous);
        false
    }

    pub fn set_adaptive_jitter(&self, enabled: bool) {
        let mut status = self.status.write().unwrap();
        self.jitter.adaptive.store(enabled, Ordering::Relaxed);
        status.snapshot.adaptive_jitter_enabled = enabled;
    }

    pub fn set_screen_off(&self, screen_off: bool) {
        let mut status = self.status.write().unwrap();
        self.jitter.screen_off.store(screen_off, Ordering::Relaxed);
        status.snapshot.screen_off = screen_off;
    }

    pub fn set_audio_route(&self, route_name: String, is_bluetooth: bool) {
        let mut status = self.status.write().unwrap();
        status.snapshot.audio_route_name = Some(route_name);
        status.snapshot.is_bluetooth_route = is_bluetooth;
    }

    pub fn start_discovery(&self) -> io::Result<()> {
        let trust = self.trust.lock().unwrap();
        let mut browser = self.browser.lock().unwrap();
        if browser.is_none() {
            *browser = Some(MdnsBrowser::start(trust.local_pubkey_b64())?);
        }
        Ok(())
    }

    pub fn refresh_discovery(&self) -> io::Result<()> {
        if let Some(browser) = self.browser.lock().unwrap().as_ref() {
            browser.refresh();
            return Ok(());
        }
        self.start_discovery()
    }

    pub fn discovered_receivers(&self) -> Vec<DiscoveredReceiver> {
        let mut receivers = self
            .browser
            .lock()
            .unwrap()
            .as_ref()
            .map_or_else(Vec::new, MdnsBrowser::list);
        let trust = self.trust.lock().unwrap();
        for receiver in &mut receivers {
            receiver.trusted = trust.is_trusted(&receiver.pubkey_b64);
        }
        receivers
    }

    pub fn init_windows_tray(&self) -> Result<(), String> {
        #[cfg(target_os = "windows")]
        {
            use driftless_platform_win::{WinTrayAction, WinTrayHandle};
            let settings = self.settings.lock().unwrap();
            let mut status = self.status.write().unwrap();
            if status.tray.is_none() {
                status.tray = Some(
                    WinTrayHandle::start(tray_tooltip(status.snapshot.state), |action| {
                        if action == WinTrayAction::ToggleAutoStopOnAudioDevice {
                            let _ = Engine::global().update_settings(|settings| {
                                settings.stop_on_audio_device_enabled =
                                    !settings.stop_on_audio_device_enabled;
                            });
                        }
                        if matches!(
                            action,
                            WinTrayAction::StopStreaming | WinTrayAction::QuitApp
                        ) {
                            let _ = Engine::global().stop();
                        }
                    })
                    .map_err(|error| error.to_string())?,
                );
            }
            if let Some(tray) = &status.tray {
                tray.set_close_to_tray(settings.settings.close_to_tray);
                tray.set_auto_stop_checked(settings.settings.stop_on_audio_device_enabled);
            }
        }
        Ok(())
    }

    pub fn set_stop_on_audio_device_enabled(&self, enabled: bool) -> io::Result<()> {
        self.update_settings(|s| s.stop_on_audio_device_enabled = enabled)
    }

    pub fn set_stop_on_audio_device_mode(&self, mode: AudioDeviceStopMode) -> io::Result<()> {
        self.update_settings(|s| s.stop_on_audio_device_mode = mode)
    }

    pub fn set_stop_on_audio_devices(&self, devices: Vec<StoredAudioDevice>) -> io::Result<()> {
        self.update_settings(|s| s.stop_on_audio_devices = devices)
    }

    pub fn list_watchable_render_endpoints(&self) -> Result<Vec<WatchableAudioEndpoint>, String> {
        #[cfg(target_os = "windows")]
        {
            Ok(
                driftless_platform_win::enumerate_watchable_render_endpoints()
                    .map_err(|e| e.to_string())?
                    .into_iter()
                    .map(|d| WatchableAudioEndpoint {
                        device_id: d.device_id,
                        name: d.name,
                        state: d.state,
                        is_default: d.is_default,
                        is_headphone_hint: d.is_headphone_hint,
                    })
                    .collect(),
            )
        }
        #[cfg(not(target_os = "windows"))]
        Ok(Vec::new())
    }

    fn active_devices_for_rule(&self) -> io::Result<Vec<ActiveDevice>> {
        #[cfg(test)]
        if let Some(devices) = self.test_active_devices.lock().unwrap().clone() {
            return devices.map_err(io::Error::other);
        }
        #[cfg(target_os = "windows")]
        {
            let watcher = self.audio_device_watcher.lock().unwrap();
            let devices = if let Some(watcher) = watcher.as_ref() {
                watcher.try_active_endpoints()
            } else {
                // Synchronous Flutter preflight may be running in an STA.
                std::thread::Builder::new()
                    .name("win-audio-active".into())
                    .spawn(driftless_platform_win::current_active_render_endpoints)?
                    .join()
                    .map_err(|_| io::Error::other("播放设备枚举线程异常退出"))?
            }
            .map_err(io::Error::other)?;
            Ok(devices
                .into_iter()
                .map(|d| (d.device_id, d.name, d.is_default))
                .collect())
        }
        #[cfg(not(target_os = "windows"))]
        Ok(Vec::new())
    }

    fn check_audio_device_rule(
        &self,
        settings: &AppSettings,
    ) -> io::Result<Option<(String, bool)>> {
        if !settings.stop_on_audio_device_enabled || settings.stop_on_audio_devices.is_empty() {
            return Ok(None);
        }
        let active = self.active_devices_for_rule().map_err(|error| {
            io::Error::other(format!("无法读取当前播放设备，已暂停发送：{error}"))
        })?;
        Ok(matching_active_audio_device(
            settings.stop_on_audio_device_enabled,
            settings.stop_on_audio_device_mode,
            &settings.stop_on_audio_devices,
            &active,
        ))
    }

    pub fn check_auto_stop_audio_device(&self) -> Result<Option<String>, String> {
        self.check_audio_device_rule(&self.settings.lock().unwrap().settings)
            .map(|matched| matched.map(|(name, _)| name))
            .map_err(|error| error.to_string())
    }

    // Called under the settings lock. Disabled watchers are detached only at commit.
    fn sync_audio_device_watcher(&self, settings: &AppSettings) -> io::Result<()> {
        if !settings.stop_on_audio_device_enabled {
            return Ok(());
        }
        #[cfg(test)]
        {
            if self.fail_watcher_start.load(Ordering::Relaxed) {
                return Err(io::Error::other("injected watcher startup failure"));
            }
            if self.test_active_devices.lock().unwrap().is_some() {
                return Ok(());
            }
        }
        #[cfg(target_os = "windows")]
        {
            let mut watcher = self.audio_device_watcher.lock().unwrap();
            if watcher.is_none() {
                *watcher = Some(
                    driftless_platform_win::WinAudioDeviceWatcher::start(|event| {
                        Engine::global().handle_audio_device_event(event);
                    })
                    .map_err(|e| io::Error::other(format!("无法启动播放设备监听：{e}")))?,
                );
            }
        }
        Ok(())
    }

    #[cfg(target_os = "windows")]
    fn handle_audio_device_event(&self, event: driftless_platform_win::WinAudioDeviceEvent) {
        let store = self.settings.lock().unwrap();
        let settings = &store.settings;
        if let Some(name) = should_stop_on_audio_event(
            settings.stop_on_audio_device_enabled,
            settings.stop_on_audio_device_mode,
            &settings.stop_on_audio_devices,
            &event.device_id,
            &event.device_name,
            event.became_default,
            event.became_active,
        ) {
            self.stop_sender_for_audio_device(name, event.became_default);
        }
    }

    fn stop_sender_for_audio_device(&self, device_name: String, became_default: bool) {
        let mut worker = self.worker.lock().unwrap();
        if !matches!(worker.as_ref(), Some(EngineWorker::Sender(sender)) if !sender.is_finished()) {
            return;
        }
        let result = worker.take().unwrap().stop();
        let mut status = self.status.write().unwrap();
        if let Err(error) = result {
            status.socket_error(&error);
            return;
        }
        status.reset(EngineState::Idle, "Idle");
        let seq = status
            .snapshot
            .last_auto_stop
            .as_ref()
            .map_or(1, |n| n.seq + 1);
        let change = if became_default {
            "已设为默认输出"
        } else {
            "已连接"
        };
        status.snapshot.last_auto_stop = Some(AutoStopNotice {
            seq,
            reason: format!("检测到「{device_name}」{change}，已自动停止发送"),
            device_name,
        });
    }

    pub fn udp_report(&self) -> JitterReport {
        self.status.read().unwrap().udp_report
    }

    pub fn start_udp_probe_receiver(&self, port: u16) -> io::Result<SocketAddr> {
        let mut worker = self.worker.lock().unwrap();
        Self::prepare_start(&mut worker)?;
        let (probe, bind_addr) =
            UdpProbe::start(port, Arc::clone(&self.status)).inspect_err(|error| {
                self.status.write().unwrap().socket_error(error);
            })?;
        *worker = Some(EngineWorker::Probe(probe));
        Ok(bind_addr)
    }

    pub fn start_audio_sender(&self, config: SenderConfig) -> io::Result<()> {
        if config.media_transport == MediaTransport::TcpFramed
            && config.usb_serial.is_none()
            && transport::canonical_ip(config.target_addr.ip()).is_loopback()
            && config.target_addr.port() == USB_REVERSE_DEVICE_PORT
        {
            usb::validate_reverse_peer_key(config.expected_peer_pubkey_b64.as_deref())?;
            if !config.encrypted {
                return Err(io::Error::new(
                    io::ErrorKind::InvalidInput,
                    "USB reverse requires encryption",
                ));
            }
        }
        let (ready, stop_flag) = {
            // Serialize admission with rule edits and device events until the
            // sender is installed, then release both locks before waiting.
            let settings = self.settings.lock().unwrap();
            self.sync_audio_device_watcher(&settings.settings)?;
            let mut worker = self.worker.lock().unwrap();
            Self::prepare_start(&mut worker)?;
            self.status
                .write()
                .unwrap()
                .reset(EngineState::Idle, "Idle");
            if let Some((name, _)) = self.check_audio_device_rule(&settings.settings)? {
                return Err(io::Error::new(
                    io::ErrorKind::PermissionDenied,
                    format!("「{name}」已连接，已阻止发送；如需同时出声，请先关闭「连入耳机时自动断开」"),
                ));
            }
            let (sender, ready) =
                sender::start(config, Arc::clone(&self.status), Arc::clone(&self.trust))
                    .inspect_err(|error| self.status.write().unwrap().socket_error(error))?;
            let stop_flag = Arc::clone(sender.stop_flag());
            *worker = Some(EngineWorker::Sender(sender));
            (ready, stop_flag)
        };
        let result = ready
            .recv()
            .unwrap_or_else(|_| Err(io::Error::other("sender worker exited during startup")));
        if result.is_err() {
            let mut worker = self.worker.lock().unwrap();
            if matches!(worker.as_ref(), Some(EngineWorker::Sender(sender))
                if Arc::ptr_eq(sender.stop_flag(), &stop_flag))
            {
                worker.take().unwrap().stop()?;
            }
        }
        result
    }

    pub fn start_audio_receiver(&self, config: ReceiverConfig) -> io::Result<SocketAddr> {
        usb::validate_receiver_port(config.port)?;
        receiver::validate_target(config.target_buffer_ms)?;
        let mut worker = self.worker.lock().unwrap();
        Self::prepare_start(&mut worker)?;
        let target = Arc::new(AtomicU64::new(config.target_buffer_ms.to_bits()));
        self.playback_muted.store(false, Ordering::Relaxed);
        self.set_adaptive_jitter(config.adaptive_jitter);
        let (receiver, bind_addr) = receiver::start(
            config,
            Arc::clone(&target),
            Arc::clone(&self.status),
            Arc::clone(&self.trust),
            Arc::clone(&self.jitter),
            Arc::clone(&self.multi_device_policy),
            Arc::clone(&self.playback_muted),
        )
        .inspect_err(|error| self.status.write().unwrap().socket_error(error))?;
        *worker = Some(EngineWorker::Receiver(receiver, target));
        Ok(bind_addr)
    }

    pub fn set_target_buffer_ms(&self, target_buffer_ms: f64) -> io::Result<()> {
        receiver::validate_target(target_buffer_ms)?;
        let worker = self.worker.lock().unwrap();
        if let Some(EngineWorker::Receiver(thread, target)) = worker.as_ref() {
            if !thread.is_finished() {
                target.store(target_buffer_ms.to_bits(), Ordering::Release);
                self.status.write().unwrap().snapshot.target_buffer_ms = target_buffer_ms;
                return Ok(());
            }
        }
        Err(io::Error::new(
            io::ErrorKind::NotConnected,
            "audio receiver is not running",
        ))
    }

    pub fn list_usb_devices(&self) -> Vec<UsbDevice> {
        let mut devices = usb::list_usb_devices();
        let trust = self.trust.lock().unwrap();
        for device in &mut devices {
            device.known_name = trust.usb_name(&device.serial).map(str::to_owned);
        }
        devices
    }

    pub fn list_render_endpoints(&self) -> Result<Vec<AudioEndpointSummary>, String> {
        #[cfg(target_os = "windows")]
        {
            driftless_platform_win::enumerate_render_endpoints()
                .map_err(|error| error.to_string())
                .map(|endpoints| {
                    endpoints
                        .into_iter()
                        .map(|endpoint| AudioEndpointSummary {
                            device_id: endpoint.device_id,
                            name: endpoint.name,
                            is_default: endpoint.is_default,
                            sample_rate: endpoint.sample_rate,
                            channels: endpoint.channels,
                        })
                        .collect()
                })
        }
        #[cfg(not(target_os = "windows"))]
        Ok(Vec::new())
    }

    fn prepare_start(worker: &mut Option<EngineWorker>) -> io::Result<()> {
        if worker.as_ref().is_some_and(|worker| !worker.is_finished()) {
            return Err(io::Error::new(
                io::ErrorKind::AlreadyExists,
                "the engine is already running",
            ));
        }
        if let Some(worker) = worker.take() {
            worker.stop()?;
        }
        Ok(())
    }

    pub fn stop(&self) -> io::Result<()> {
        self.stop_worker(None)
    }

    pub fn stop_with_notice(&self, notice: String) -> io::Result<()> {
        self.stop_worker(Some(notice))
    }

    fn stop_worker(&self, notice: Option<String>) -> io::Result<()> {
        let mut worker = self.worker.lock().unwrap();
        if let Some(EngineWorker::Receiver(receiver, _)) = worker.as_ref() {
            let mut status = self.status.write().unwrap();
            receiver.stop_flag().store(true, Ordering::Release);
            status.pair_confirmation.close();
            status.snapshot.pending_pair = None;
        }
        let result = worker.take().map_or(Ok(()), EngineWorker::stop);
        let mut status = self.status.write().unwrap();
        self.playback_muted.store(false, Ordering::Relaxed);
        status.snapshot.playback_muted = false;
        if let Some(notice) = notice {
            status.reset(EngineState::Idle, "Idle");
            status.snapshot.last_error = Some(notice);
        } else {
            match &result {
                Ok(()) if status.snapshot.state != EngineState::Error => {
                    status.reset(EngineState::Idle, "Idle");
                }
                Err(error) => status.socket_error(error),
                Ok(()) => {}
            }
        }
        result
    }

    pub fn set_playback_muted(&self, muted: bool) {
        let worker = self.worker.lock().unwrap();
        if let Some(EngineWorker::Receiver(thread, _)) = worker.as_ref() {
            if !thread.is_finished() {
                let mut status = self.status.write().unwrap();
                if matches!(
                    status.snapshot.state,
                    EngineState::ReceivingWaiting | EngineState::ReceivingStreaming
                ) {
                    self.playback_muted.store(muted, Ordering::Relaxed);
                    status.snapshot.playback_muted = muted;
                }
            }
        }
    }

    pub fn shutdown(&self) {
        let _ = self.stop();
        #[cfg(target_os = "windows")]
        {
            let tray = self.status.write().unwrap().tray.take();
            drop(tray);
            let watcher = self.audio_device_watcher.lock().unwrap().take();
            drop(watcher);
        }
    }

    pub fn run_audio_hardware_probe(&self, try_exclusive: bool) -> Result<String, String> {
        let _probe = self.hardware_probe.lock().unwrap();
        let report = probe_platform_audio(try_exclusive);
        let mut status = self.status.write().unwrap();
        match &report {
            Ok(json) => status.snapshot.last_probe_summary = Some(json.clone()),
            Err(error) => status.snapshot.last_error = Some(error.clone()),
        }
        report
    }
}

#[cfg(target_os = "android")]
fn probe_platform_audio(try_exclusive: bool) -> Result<String, String> {
    let report = driftless_platform_android::probe_aaudio_output(try_exclusive, 200)?;
    serde_json::to_string(&report).map_err(|error| error.to_string())
}

#[cfg(target_os = "windows")]
fn probe_platform_audio(_try_exclusive: bool) -> Result<String, String> {
    use driftless_platform_win as win;

    let endpoints = win::enumerate_render_endpoints().map_err(|error| error.to_string())?;
    let period_shrink = win::probe_iaudio_client3_shrink(None).map_err(|error| error.to_string());
    let endpoint_loopback =
        win::probe_endpoint_loopback(0.2, true, true, None).map_err(|error| error.to_string());
    serde_json::to_string(&serde_json::json!({
        "endpoints": endpoints,
        "period_shrink": period_shrink,
        "endpoint_loopback": endpoint_loopback,
    }))
    .map_err(|error| error.to_string())
}

#[cfg(not(any(target_os = "android", target_os = "windows")))]
fn probe_platform_audio(_try_exclusive: bool) -> Result<String, String> {
    Err("audio hardware probing requires Windows or Android".into())
}

#[cfg(test)]
mod streaming_tests {
    use super::*;
    use std::net::{Ipv4Addr, Shutdown, TcpListener, TcpStream};
    use std::sync::mpsc;
    use std::thread;
    use std::time::{Duration, Instant};

    struct TempDir(PathBuf);
    impl Drop for TempDir {
        fn drop(&mut self) {
            let _ = std::fs::remove_dir_all(&self.0);
        }
    }

    #[test]
    fn end_to_end_latency_is_the_sum_of_snapshot_components() {
        let mut snapshot = EngineSnapshot::default();
        snapshot.set_latency(LatencyBreakdown {
            wire_ms: 3.0,
            jitter_buffer_ms: 24.0,
            sink_queue_ms: 8.0,
            resampler_ms: 2.0,
            output_ms: 5.0,
            sender_ms: 7.0,
        });
        assert_eq!(snapshot.estimated_e2e_latency_ms, 49.0);
        assert_eq!(
            snapshot.estimated_e2e_latency_ms,
            snapshot.lat_sender_ms
                + snapshot.lat_wire_ms
                + snapshot.lat_jitter_buffer_ms
                + snapshot.lat_sink_queue_ms
                + snapshot.lat_resampler_ms
                + snapshot.lat_output_ms
        );
    }

    #[test]
    fn audio_event_requires_selected_device_and_matching_transition() {
        use AudioDeviceStopMode::{Any, DefaultOnly};
        let devices = [
            StoredAudioDevice {
                device_id: "a".into(),
                name: "Saved".into(),
            },
            StoredAudioDevice {
                device_id: "b".into(),
                name: " ".into(),
            },
        ];
        let check = |enabled, mode, id, name, default, active| {
            should_stop_on_audio_event(enabled, mode, &devices, id, name, default, active)
        };
        assert_eq!(check(false, Any, "a", "", true, true), None);
        assert_eq!(check(true, Any, "x", "Saved", true, true), None);
        assert_eq!(check(true, Any, "a", "", false, false), None);
        assert_eq!(check(true, DefaultOnly, "a", "", false, true), None);
        assert_eq!(
            check(true, DefaultOnly, "a", "New", true, false).as_deref(),
            Some("New")
        );
        assert_eq!(
            check(true, Any, "a", " ", false, true).as_deref(),
            Some("Saved")
        );
        assert_eq!(
            check(true, Any, "b", "", true, false).as_deref(),
            Some("指定播放设备")
        );
    }

    #[test]
    fn active_audio_device_prefers_default_and_falls_back_to_saved_names() {
        use AudioDeviceStopMode::{Any, DefaultOnly};
        let devices = [
            StoredAudioDevice {
                device_id: "a".into(),
                name: "Saved".into(),
            },
            StoredAudioDevice {
                device_id: "b".into(),
                name: " ".into(),
            },
        ];
        let active = [
            ("a".into(), " ".into(), false),
            ("b".into(), "Live".into(), true),
        ];
        let check = |enabled, mode, count| {
            matching_active_audio_device(enabled, mode, &devices, &active[..count])
        };
        assert_eq!(check(false, Any, 2), None);
        assert_eq!(matching_active_audio_device(true, Any, &[], &active), None);
        assert_eq!(check(true, DefaultOnly, 1), None);
        assert_eq!(check(true, Any, 1), Some(("Saved".into(), false)));
        for mode in [Any, DefaultOnly] {
            assert_eq!(check(true, mode, 2), Some(("Live".into(), true)));
        }
        assert_eq!(
            matching_active_audio_device(true, Any, &devices, &[("b".into(), "".into(), false)]),
            Some(("指定播放设备".into(), false))
        );
    }

    #[test]
    fn failed_watcher_registration_never_commits_rule_or_general_settings() {
        let engine = Engine::new(1);
        let dir = TempDir(std::env::temp_dir().join(format!(
            "driftless-watcher-{}-{}",
            std::process::id(),
            engine.snapshot().local_fingerprint,
        )));
        engine.configure_storage(dir.0.clone(), None).unwrap();
        engine.set_device_name("Desktop".into()).unwrap();
        let previous = engine.settings();
        let path = dir.0.join("settings.json");
        let bytes = std::fs::read(&path).unwrap();
        engine.fail_watcher_start.store(true, Ordering::Relaxed);
        assert!(engine.set_stop_on_audio_device_enabled(true).is_err());
        assert_eq!(engine.settings(), previous);
        assert!(!engine.snapshot().stop_on_audio_device_enabled);
        assert_eq!(std::fs::read(&path).unwrap(), bytes);
        let mut next = previous.clone();
        next.stop_on_audio_device_enabled = true;
        next.device_name = "Changed".into();
        assert!(engine.save_settings(next).is_err());
        assert_eq!(engine.settings(), previous);
        assert_eq!(engine.snapshot().local_device_name, "Desktop");
        assert!(!engine.snapshot().stop_on_audio_device_enabled);
        assert_eq!(std::fs::read(path).unwrap(), bytes);
    }

    #[test]
    fn sender_admission_preserves_tray_rule_and_reports_enumeration_errors() {
        let engine = Engine::new(1);
        let mut stale = engine.settings();
        stale.theme_mode = "dark".into();
        *engine.test_active_devices.lock().unwrap() =
            Some(Ok(vec![("a".into(), "Headset".into(), false)]));
        engine
            .set_stop_on_audio_devices(vec![StoredAudioDevice {
                device_id: "a".into(),
                name: "Saved".into(),
            }])
            .unwrap();
        engine
            .set_stop_on_audio_device_mode(AudioDeviceStopMode::DefaultOnly)
            .unwrap();
        engine.set_stop_on_audio_device_enabled(true).unwrap();
        engine.save_general_settings(stale).unwrap();
        assert_eq!(engine.settings().theme_mode, "dark");
        assert!(engine.snapshot().stop_on_audio_device_enabled);
        assert_eq!(engine.check_auto_stop_audio_device(), Ok(None));
        *engine.test_active_devices.lock().unwrap() =
            Some(Ok(vec![("a".into(), "Headset".into(), true)]));
        assert_eq!(
            engine.check_auto_stop_audio_device(),
            Ok(Some("Headset".into()))
        );
        let tone = || {
            test_tone(
                (Ipv4Addr::LOCALHOST, 19480).into(),
                None,
                RedundancyMode::Off,
            )
        };
        for transport in [MediaTransport::Udp, MediaTransport::TcpFramed] {
            let mut config = tone();
            config.media_transport = transport;
            let error = engine.start_audio_sender(config).unwrap_err();
            assert_eq!(error.kind(), io::ErrorKind::PermissionDenied);
            assert!(error.to_string().contains("Headset"));
            assert_eq!(engine.snapshot().state, EngineState::Idle);
            assert!(engine.snapshot().last_error.is_none());
            assert!(engine.worker.lock().unwrap().is_none());
        }
        *engine.test_active_devices.lock().unwrap() = Some(Err("COM failed".into()));
        let error = engine.check_auto_stop_audio_device().unwrap_err();
        assert!(error.contains("COM failed"));
        assert_eq!(
            engine.start_audio_sender(tone()).unwrap_err().to_string(),
            error
        );
        assert_eq!(engine.snapshot().state, EngineState::Idle);
        engine.set_stop_on_audio_devices(Vec::new()).unwrap();
        assert_eq!(engine.check_auto_stop_audio_device(), Ok(None));
    }

    #[test]
    fn audio_device_stops_only_sender_and_preserves_notice_across_restarts() {
        let receiver = Engine::new(1);
        let sender = Engine::new(2);
        let address = start_headless(&receiver, 48_000, false);
        let tone = || test_tone(address, None, RedundancyMode::Off);
        start_and_confirm(&receiver, &sender, tone()).unwrap();
        for seq in 1..=2 {
            if seq == 2 {
                sender.start_audio_sender(tone()).unwrap();
            }
            wait_for(&receiver, |s| s.state == EngineState::ReceivingStreaming);
            for engine in [&sender, &receiver] {
                *engine.test_active_devices.lock().unwrap() =
                    Some(Ok(vec![("a".into(), "Headset".into(), seq == 2)]));
                engine
                    .set_stop_on_audio_devices(vec![StoredAudioDevice {
                        device_id: "a".into(),
                        name: "Saved".into(),
                    }])
                    .unwrap();
            }
            assert_eq!(sender.snapshot().state, EngineState::Sending);
            let enforce = |engine: &Engine| {
                engine.set_stop_on_audio_device_enabled(true).unwrap();
                engine.set_stop_on_audio_device_enabled(false).unwrap();
            };
            enforce(&receiver);
            assert_eq!(receiver.snapshot().state, EngineState::ReceivingStreaming);
            assert!(receiver.snapshot().last_auto_stop.is_none());
            enforce(&sender);
            let snapshot = sender.snapshot();
            assert_eq!(snapshot.state, EngineState::Idle);
            assert_eq!(snapshot.last_error, None);
            let notice = snapshot.last_auto_stop.unwrap();
            assert_eq!(notice.seq, seq);
            assert_eq!(notice.device_name, "Headset");
            assert!(notice.reason.contains(if seq == 2 {
                "已设为默认输出"
            } else {
                "已连接"
            }));
            wait_for(&receiver, |s| s.state == EngineState::ReceivingWaiting);
        }
        receiver.stop().unwrap();
    }

    #[test]
    fn settings_persist_across_reload_and_update_identity_name() {
        let receiver = Engine::new(1);
        let dir = TempDir(std::env::temp_dir().join(format!(
            "driftless-settings-{}-{}",
            std::process::id(),
            receiver.snapshot().local_fingerprint,
        )));
        assert!(receiver.trust.lock().unwrap().storage_dir().is_none());
        receiver
            .configure_storage(dir.0.clone(), Some("Platform model".into()))
            .unwrap();
        assert_eq!(receiver.settings(), AppSettings::default());
        let mut next = AppSettings {
            receiver_port: 19500,
            target_buffer_ms: 36.0,
            adaptive_jitter: false,
            theme_mode: "dark".into(),
            ..AppSettings::default()
        };
        receiver.save_settings(next.clone()).unwrap();
        receiver.set_device_name("Living room".into()).unwrap();
        receiver
            .set_multi_device_policy(MultiDevicePolicy::PreemptTrusted)
            .unwrap();
        next.device_name = "Living room".into();
        next.multi_device_policy = MultiDevicePolicy::PreemptTrusted;
        assert_eq!(receiver.settings(), next);
        assert_eq!(receiver.snapshot().local_device_name, "Living room");
        assert_eq!(receiver.snapshot().multi_device_policy, "preempt_trusted");
        assert!(!receiver.snapshot().adaptive_jitter_enabled);
        let receiver_key = receiver.trust.lock().unwrap().local_pubkey_b64();

        for invalid in [0.0, -1.0, f64::NAN, f64::INFINITY] {
            let bad = AppSettings {
                target_buffer_ms: invalid,
                ..next.clone()
            };
            assert_eq!(
                receiver.save_settings(bad).unwrap_err().kind(),
                io::ErrorKind::InvalidInput
            );
        }
        let bad = AppSettings {
            receiver_port: 0,
            ..next.clone()
        };
        assert_eq!(
            receiver.save_settings(bad).unwrap_err().kind(),
            io::ErrorKind::InvalidInput
        );
        assert_eq!(receiver.settings(), next);

        let sender = Engine::with_trust(2, TrustStore::new_in_memory("PC"));
        let address = start_headless(&receiver, 48_000, false);
        start_and_confirm(
            &receiver,
            &sender,
            test_tone(address, Some(receiver_key.clone()), RedundancyMode::Off),
        )
        .unwrap();
        sender.stop().unwrap();
        receiver.stop().unwrap();
        let key = receiver.trusted_peers()[0].pubkey_b64.clone();
        receiver.set_preferred_peer(Some(key.clone())).unwrap();
        next.preferred_peer_pubkey = Some(key.clone());
        drop(receiver);

        let mut trust = TrustStore::new_in_memory("Platform model");
        trust.configure_storage(dir.0.clone(), None).unwrap();
        let restarted = Engine::with_trust(3, trust);
        assert_eq!(restarted.settings(), next);
        assert_eq!(restarted.snapshot().local_device_name, "Living room");
        assert_eq!(restarted.snapshot().multi_device_policy, "preempt_trusted");
        assert!(!restarted.snapshot().adaptive_jitter_enabled);
        assert!(restarted.revoke_trusted_peer(&key));
        restarted.set_device_name(String::new()).unwrap();
        assert_eq!(restarted.snapshot().local_device_name, "Platform model");
        drop(restarted);

        let reopened = Engine::new(4);
        reopened
            .configure_storage(dir.0.clone(), Some("New platform model".into()))
            .unwrap();
        let actual = reopened.settings();
        assert_eq!(actual.preferred_peer_pubkey, None);
        assert_eq!(actual.theme_mode, "dark");
        assert_eq!(reopened.snapshot().local_device_name, "New platform model");
        assert!(reopened.trusted_peers().is_empty());
        assert_eq!(
            reopened.trust.lock().unwrap().local_pubkey_b64(),
            receiver_key
        );

        std::fs::write(dir.0.join("settings.json"), r#"{"receiver_port":0,"target_buffer_ms":-5.0,"device_name":"Saved name","auto_connect_on_scan":false}"#).unwrap();
        reopened
            .configure_storage(dir.0.clone(), Some("New platform model".into()))
            .unwrap();
        assert_eq!(
            reopened.settings(),
            AppSettings {
                device_name: "Saved name".into(),
                ..AppSettings::default()
            }
        );
        assert_eq!(reopened.snapshot().local_device_name, "Saved name");
        std::fs::write(
            dir.0.join("settings.json"),
            r#"{"receiver_port":65536,"target_buffer_ms":null}"#,
        )
        .unwrap();
        reopened.configure_storage(dir.0.clone(), None).unwrap();
        assert_eq!(reopened.settings(), AppSettings::default());
    }

    #[test]
    fn multi_device_reject_busy_protects_active_stream_with_clear_error() {
        let receiver = Engine::new(1);
        let first = Engine::with_trust(2, TrustStore::new_in_memory("First PC"));
        let second = Engine::with_trust(3, TrustStore::new_in_memory("Second PC"));
        let address = start_headless(&receiver, 48_000, false);
        let tone = || test_tone(address, None, RedundancyMode::Off);
        start_and_confirm(&receiver, &first, tone()).unwrap();
        let active = wait_for(&receiver, |s| s.packets_received > 100);
        let stalled_at = Instant::now();
        let stalled = std::net::TcpStream::connect((Ipv4Addr::LOCALHOST, address.port())).unwrap();
        wait_for(&first, |s| s.packets_received > active.packets_received);
        assert!(stalled_at.elapsed() < transport::HANDSHAKE_TIMEOUT);

        let error = thread::scope(|scope| {
            let connect = scope.spawn(|| second.start_audio_sender(tone()));
            let deadline = Instant::now() + Duration::from_secs(2);
            while !connect.is_finished() {
                assert!(receiver.snapshot().pending_pair.is_none());
                assert!(Instant::now() < deadline);
                thread::sleep(Duration::from_millis(5));
            }
            connect.join().unwrap().unwrap_err()
        });
        assert_eq!(error.kind(), io::ErrorKind::PermissionDenied);
        assert_eq!(error.to_string(), "接收端正忙，正在接收 First PC 的音频");
        assert_eq!(
            receiver.snapshot().last_paired_peer,
            active.last_paired_peer
        );
        assert_eq!(receiver.trusted_peers().len(), 1);
        let still_active = wait_for(&receiver, |s| s.packets_received > active.packets_received);
        assert_eq!(still_active.state, EngineState::ReceivingStreaming);
        assert_eq!(still_active.peer_addr, active.peer_addr);
        assert_eq!(still_active.sas_code, active.sas_code);
        assert_eq!(still_active.multi_device_policy, "reject_busy");
        drop(stalled);
    }

    #[test]
    fn multi_device_preempt_trusted_hands_over_to_new_trusted_sender() {
        let receiver = Engine::new(1);
        let first = Engine::with_trust(2, TrustStore::new_in_memory("First PC"));
        let second = Engine::with_trust(3, TrustStore::new_in_memory("Second PC"));
        let address = receiver
            .start_audio_receiver(ReceiverConfig {
                port: 0,
                target_buffer_ms: 24.0,
                try_exclusive: false,
                output_device_id: None,
                headless_sink_rate: Some(44_100),
                adaptive_jitter: false,
                allow_unencrypted: true,
                enable_mdns: false,
                usb_reverse: false,
                pair_confirm_timeout: PAIR_CONFIRM_TIMEOUT,
                pair_reject_cooldown: PAIR_REJECT_COOLDOWN,
            })
            .unwrap();
        let tone = || test_tone(address, None, RedundancyMode::Off);
        start_and_confirm(&receiver, &first, tone()).unwrap();
        let active = wait_for(&receiver, |s| {
            s.packets_received > 100 && s.rms_dbfs > -30.0
        });
        assert!(!receiver.snapshot().adaptive_jitter_enabled);

        let unpaired = Engine::new(4);
        let error = unpaired.start_audio_sender(tone()).unwrap_err();
        assert_eq!(error.kind(), io::ErrorKind::PermissionDenied);
        assert!(receiver.snapshot().pending_pair.is_none());
        let mut plaintext = tone();
        plaintext.encrypted = false;
        let error = unpaired.start_audio_sender(plaintext).unwrap_err();
        assert_eq!(error.to_string(), "接收端正忙，正在接收 First PC 的音频");
        assert_eq!(receiver.snapshot().peer_addr, active.peer_addr);

        trust_sender(&receiver, &second);
        let error = second.start_audio_sender(tone()).unwrap_err();
        assert_eq!(error.to_string(), "接收端正忙，正在接收 First PC 的音频");
        assert_eq!(receiver.snapshot().peer_name.as_deref(), Some("First PC"));
        receiver
            .set_multi_device_policy(MultiDevicePolicy::PreemptTrusted)
            .unwrap();
        second.start_audio_sender(tone()).unwrap();
        wait_for(&first, |s| s.state == EngineState::Idle);
        let handed_over = wait_for(&receiver, |s| {
            s.packets_received > 100 && s.rms_dbfs > -30.0
        });
        assert_encrypted(&second, &receiver);
        assert_eq!(handed_over.peer_name.as_deref(), Some("Second PC"));
        assert_ne!(handed_over.peer_addr, active.peer_addr);
        assert_eq!(handed_over.bind_addr, active.bind_addr);
        assert_eq!(handed_over.dst_sample_rate, 44_100);
        assert_eq!(handed_over.multi_device_policy, "preempt_trusted");
    }

    #[test]
    fn streams_s24_at_the_native_rate() {
        exercise_stream(48_000);
    }

    #[test]
    fn exports_the_last_receiver_trace_and_prunes_older_managed_files() {
        let receiver = Engine::new(1);
        let sender = Engine::new(2);
        let dir = TempDir(std::env::temp_dir().join(format!(
            "driftless-traces-{}-{}",
            std::process::id(),
            receiver.snapshot().local_fingerprint,
        )));
        receiver.configure_storage(dir.0.clone(), None).unwrap();
        assert_eq!(
            receiver.export_latency_trace(None).unwrap_err().kind(),
            io::ErrorKind::NotFound
        );
        trust_sender(&receiver, &sender);
        let addr = start_headless(&receiver, 48_000, true);
        sender
            .start_audio_sender(test_tone(addr, None, RedundancyMode::Off))
            .unwrap();
        wait_for(&receiver, |snapshot| snapshot.packets_received > 100);
        receiver.stop().unwrap();

        let trace_dir = dir.0.join("traces");
        std::fs::create_dir(&trace_dir).unwrap();
        for stamp in 1..=5 {
            std::fs::write(trace_dir.join(format!("latency-{stamp}.csv")), "").unwrap();
        }
        let path = receiver.export_latency_trace(None).unwrap();
        assert_eq!(path.parent(), Some(trace_dir.as_path()));
        assert!(!trace_dir.join("latency-1.csv").exists());
        assert_eq!(std::fs::read_dir(&trace_dir).unwrap().count(), 5);

        let csv = std::fs::read_to_string(path).unwrap();
        let sections: Vec<_> = csv.lines().collect();
        assert_eq!(sections[0], "driftless_latency_trace,1");
        assert_eq!(sections[2], "48000,120,3,udp,48000,192,24,true,false");
        assert!(sections[4].starts_with(|ch: char| ch.is_ascii_digit()));
        assert!(sections[5]
            .rsplit(',')
            .next()
            .is_some_and(|jitter| !jitter.is_empty()));
        assert!(sections
            .iter()
            .any(|line| line.starts_with("time_us,adaptive_target_ms,")));
    }

    #[test]
    fn resamples_48_khz_to_44_1_khz() {
        exercise_stream(44_100);
    }

    fn exercise_stream(sink_rate: u32) {
        let receiver = Engine::new(1);
        let sender = Engine::new(2);
        let address = start_headless(&receiver, sink_rate, false);
        assert_eq!(receiver.snapshot().state, EngineState::ReceivingWaiting);
        let receiver_key = receiver.trust.lock().unwrap().local_pubkey_b64();
        let tone = || test_tone(address, Some(receiver_key.clone()), RedundancyMode::Off);
        start_and_confirm(&receiver, &sender, tone()).unwrap();
        receiver.set_target_buffer_ms(32.0).unwrap();
        let start = Instant::now();
        loop {
            let snapshot = receiver.snapshot();
            assert_ne!(snapshot.state, EngineState::Error, "{snapshot:?}");
            if snapshot.packets_received > 150 && snapshot.rms_dbfs > -30.0 {
                assert_eq!(snapshot.state, EngineState::ReceivingStreaming);
                assert_eq!(snapshot.src_sample_rate, 48_000);
                assert_eq!(snapshot.dst_sample_rate, sink_rate);
                assert_eq!(snapshot.target_buffer_ms, 32.0);
                assert_eq!(snapshot.packets_lost, 0, "{snapshot:?}");
                assert_encrypted(&sender, &receiver);
                assert!(snapshot.rtt_ms >= 0.0, "{snapshot:?}");
                assert!(snapshot.estimated_e2e_latency_ms > 0.0, "{snapshot:?}");
                let remote = wait_for(&sender, |s| s.packets_sent > 150 && s.lat_sender_ms > 0.0);
                assert_eq!(remote.estimated_e2e_latency_ms, remote.latency().total_ms());
                assert!(receiver.snapshot().lat_sender_ms > 0.0);
                break;
            }
            assert!(start.elapsed() < Duration::from_secs(5), "{snapshot:?}");
            thread::sleep(Duration::from_millis(20));
        }
        sender.stop().unwrap();
        assert_eq!(sender.snapshot().state, EngineState::Idle);
        wait_for(&receiver, |s| s.state == EngineState::ReceivingWaiting);
        assert_eq!(sender.trusted_peers()[0].pubkey_b64, receiver_key);
        sender.start_audio_sender(tone()).unwrap();
        assert_encrypted(&sender, &receiver);
        receiver.stop().unwrap();
        assert_eq!(receiver.snapshot().state, EngineState::Idle);
        sender.stop().unwrap();
        assert_eq!(sender.snapshot().state, EngineState::Idle);
    }

    #[test]
    fn sender_auto_reconnects_after_unexpected_drop_and_resumes_audio() {
        let receiver = Engine::new(1);
        let sender = Engine::new(2);
        let address = start_headless(&receiver, 48_000, false);
        let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).unwrap();
        let relay_addr = listener.local_addr().unwrap();
        let (connections, first_relay) = relay_control(&listener, address);
        let mut config = test_tone(relay_addr, None, RedundancyMode::Off);
        config.auto_reconnect = true;
        start_and_confirm(&receiver, &sender, config).unwrap();
        wait_for(&receiver, |s| s.packets_received > 25 && s.rms_dbfs > -30.0);
        assert_encrypted(&sender, &receiver);

        // Close both control sockets without sending a protocol Stop message.
        let (client, server) = connections.recv_timeout(Duration::from_secs(5)).unwrap();
        client.shutdown(Shutdown::Both).unwrap();
        let _ = server.shutdown(Shutdown::Both);
        first_relay.join().unwrap();
        let reconnecting = wait_for(&sender, |s| s.state == EngineState::Reconnecting);
        assert_eq!(reconnecting.reconnect_attempt, 1);
        assert_eq!(reconnecting.peer_addr, Some(relay_addr.to_string()));
        assert_eq!(reconnecting.peer_name.as_deref(), Some("Driftless"));
        assert_eq!(reconnecting.capture_mode.as_deref(), Some("TestTone"));
        assert!(reconnecting.last_error.is_some());
        wait_for(&receiver, |s| s.state == EngineState::ReceivingWaiting);
        receiver.stop().unwrap();
        start_headless_on(&receiver, address.port(), 48_000, false);
        let (_connections, second_relay) = relay_control(&listener, address);

        wait_for(&receiver, |s| s.packets_received > 25 && s.rms_dbfs > -30.0);
        let resumed = wait_for(&sender, |s| {
            s.state == EngineState::Sending && s.packets_sent > 25
        });
        assert_eq!(resumed.reconnect_attempt, 0);
        assert!(resumed.last_error.is_none());
        assert_encrypted(&sender, &receiver);
        sender.stop().unwrap();
        receiver.stop().unwrap();
        second_relay.join().unwrap();
    }

    fn relay_control(
        listener: &TcpListener,
        target: SocketAddr,
    ) -> (
        mpsc::Receiver<(TcpStream, TcpStream)>,
        thread::JoinHandle<()>,
    ) {
        let listener = listener.try_clone().unwrap();
        let (connected, connections) = mpsc::channel();
        let relay = thread::spawn(move || {
            let (client, _) = listener.accept().unwrap();
            let server = TcpStream::connect((Ipv4Addr::LOCALHOST, target.port())).unwrap();
            connected
                .send((client.try_clone().unwrap(), server.try_clone().unwrap()))
                .unwrap();
            thread::scope(|scope| {
                scope.spawn(|| {
                    let _ = io::copy(&mut &client, &mut &server);
                    let _ = server.shutdown(Shutdown::Write);
                });
                let _ = io::copy(&mut &server, &mut &client);
                let _ = client.shutdown(Shutdown::Write);
            });
        });
        (connections, relay)
    }

    #[test]
    fn sender_does_not_reconnect_after_graceful_receiver_stop() {
        let receiver = Engine::new(1);
        let sender = Engine::new(2);
        let address = start_headless(&receiver, 48_000, false);
        let mut config = test_tone(address, None, RedundancyMode::Off);
        config.auto_reconnect = true;
        start_and_confirm(&receiver, &sender, config).unwrap();
        assert_encrypted(&sender, &receiver);
        receiver.stop().unwrap();
        let idle = wait_for(&sender, |s| {
            assert_ne!(s.state, EngineState::Reconnecting, "{s:?}");
            s.state == EngineState::Idle
        });
        assert_eq!(idle.reconnect_attempt, 0);
        assert!(idle.last_error.is_none());
        sender.stop().unwrap();
    }

    #[test]
    fn revoking_active_sender_disconnects_it_and_requires_confirmation_again() {
        let receiver = Engine::new(1);
        let sender = Engine::new(2);
        let other = Engine::new(3);
        let address =
            start_headless_with_timeout(&receiver, 0, 48_000, false, Duration::from_secs(2));
        let tone = || test_tone(address, None, RedundancyMode::Off);
        trust_sender(&receiver, &other);
        let mut config = tone();
        config.auto_reconnect = true;
        start_and_confirm(&receiver, &sender, config).unwrap();
        let original = receiver.snapshot().last_paired_peer.unwrap();

        let received = receiver.snapshot().packets_received;
        assert!(receiver.revoke_trusted_peer(&other.trust.lock().unwrap().local_pubkey_b64()));
        wait_for(&receiver, |s| {
            assert_eq!(s.state, EngineState::ReceivingStreaming);
            s.packets_received > received + 10
        });

        assert!(receiver.revoke_trusted_peer(&original.pubkey_b64));
        wait_for_within(&receiver, Duration::from_millis(500), |s| {
            s.state == EngineState::ReceivingWaiting
        });
        wait_for_within(&sender, Duration::from_millis(500), |s| {
            assert_ne!(s.state, EngineState::Reconnecting, "{s:?}");
            s.state == EngineState::Idle
        });

        thread::scope(|scope| {
            let reconnect = scope.spawn(|| sender.start_audio_sender(tone()));
            let pending = wait_for_pair(&receiver);
            assert_eq!(pending.pubkey_b64, original.pubkey_b64);
            assert!(pending.seq > original.seq);
            assert_eq!(receiver.snapshot().state, EngineState::ReceivingWaiting);
            assert!(receiver.respond_pairing_request(pending.seq, false));
            assert_eq!(
                reconnect.join().unwrap().unwrap_err().kind(),
                io::ErrorKind::PermissionDenied
            );
        });
    }

    #[test]
    fn revoking_pinned_receiver_stops_active_sender() {
        let receiver = Engine::new(1);
        let sender = Engine::new(2);
        let address = start_headless(&receiver, 48_000, false);
        let key = receiver.trust.lock().unwrap().local_pubkey_b64();
        let mut config = test_tone(address, Some(key.clone()), RedundancyMode::Off);
        config.auto_reconnect = true;
        start_and_confirm(&receiver, &sender, config).unwrap();

        assert!(sender.revoke_trusted_peer(&key));
        let idle = wait_for_within(&sender, Duration::from_millis(500), |s| {
            s.state == EngineState::Idle
        });
        assert_eq!(idle.reconnect_attempt, 0);
        assert!(idle.last_error.is_none());
        wait_for(&receiver, |s| s.state == EngineState::ReceivingWaiting);
    }

    #[test]
    fn revoking_receiver_during_backoff_cancels_sender_reconnect() {
        let receiver = Engine::new(1);
        let sender = Engine::new(2);
        let address = start_headless(&receiver, 48_000, false);
        let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).unwrap();
        let (connections, relay) = relay_control(&listener, address);
        let mut config = test_tone(listener.local_addr().unwrap(), None, RedundancyMode::Off);
        config.auto_reconnect = true;
        start_and_confirm(&receiver, &sender, config).unwrap();
        let key = sender.trusted_peers()[0].pubkey_b64.clone();
        let (client, server) = connections.recv_timeout(Duration::from_secs(2)).unwrap();
        client.shutdown(Shutdown::Both).unwrap();
        let _ = server.shutdown(Shutdown::Both);
        relay.join().unwrap();
        wait_for(&sender, |s| s.state == EngineState::Reconnecting);

        assert!(sender.revoke_trusted_peer(&key));
        wait_for_within(&sender, Duration::from_millis(500), |s| {
            s.state == EngineState::Idle
        });
        assert!(sender.trusted_peers().is_empty());
    }

    #[test]
    fn playback_mute_silences_and_restores_an_active_receiver() {
        let receiver = Engine::new(1);
        let sender = Engine::new(2);
        let address = start_headless(&receiver, 48_000, false);
        let config = test_tone(address, None, RedundancyMode::Off);
        start_and_confirm(&receiver, &sender, config).unwrap();
        let playing = wait_for(&receiver, |s| s.packets_received > 25 && s.rms_dbfs > -30.0);
        receiver.set_playback_muted(true);
        let muted = wait_for(&receiver, |s| {
            s.playback_muted
                && s.peak_dbfs <= -100.0
                && s.packets_received > playing.packets_received
        });
        assert_eq!(muted.state, EngineState::ReceivingStreaming);
        receiver.set_playback_muted(false);
        let restored = wait_for(&receiver, |s| {
            !s.playback_muted && s.rms_dbfs > -30.0 && s.packets_received > muted.packets_received
        });
        assert_eq!(restored.state, EngineState::ReceivingStreaming);
        receiver
            .stop_with_notice("Playback stopped".into())
            .unwrap();
        let idle = receiver.snapshot();
        assert_eq!(idle.state, EngineState::Idle);
        assert!(!idle.playback_muted);
        assert_eq!(idle.last_error.as_deref(), Some("Playback stopped"));
        sender.stop().unwrap();
    }

    #[test]
    fn accepted_sender_becomes_trusted_and_revocation_requires_confirmation_again() {
        let receiver = Engine::with_trust(1, TrustStore::new_in_memory("Tablet"));
        let sender = Engine::with_trust(2, TrustStore::new_in_memory("PC"));
        let address =
            start_headless_with_timeout(&receiver, 0, 48_000, false, Duration::from_secs(2));
        let tone = || test_tone(address, None, RedundancyMode::Off);
        let mut wrong_identity = tone();
        wrong_identity.expected_peer_pubkey_b64 = Some("different key".into());
        assert_eq!(
            sender
                .start_audio_sender(wrong_identity)
                .unwrap_err()
                .kind(),
            io::ErrorKind::PermissionDenied
        );
        assert!(receiver.snapshot().pending_pair.is_none());
        assert!(receiver.trusted_peers().is_empty());

        let pending = thread::scope(|scope| {
            let connect = scope.spawn(|| sender.start_audio_sender(tone()));
            let pending = wait_for_pair(&receiver);
            let waiting = wait_for(&sender, |s| s.awaiting_pair_confirmation.is_some());
            let awaiting = waiting.awaiting_pair_confirmation.unwrap();
            assert_eq!(awaiting.name, "Tablet");
            assert_eq!(awaiting.sas_code, pending.sas_code);
            assert_eq!(pending.name, "PC");
            assert_eq!(pending.host, "127.0.0.1");
            assert_eq!(pending.fingerprint, sender.snapshot().local_fingerprint);
            assert!(receiver.trusted_peers().is_empty());
            assert!(!receiver.respond_pairing_request(pending.seq + 1, true));
            assert!(receiver.respond_pairing_request(pending.seq, true));
            assert!(!receiver.respond_pairing_request(pending.seq, false));
            connect.join().unwrap().unwrap();
            pending
        });
        assert_encrypted(&sender, &receiver);
        assert!(sender.snapshot().awaiting_pair_confirmation.is_none());
        let paired = receiver.snapshot().last_paired_peer.unwrap();
        assert_eq!(paired.sas_code, pending.sas_code);
        assert_eq!(paired.pubkey_b64, pending.pubkey_b64);
        assert_eq!(receiver.trusted_peers()[0].name, "PC");
        assert_eq!(receiver.trusted_peers()[0].pubkey_b64, pending.pubkey_b64);
        assert_eq!(sender.trusted_peers()[0].name, "Tablet");

        sender.stop().unwrap();
        wait_for(&receiver, |s| s.state == EngineState::ReceivingWaiting);
        sender.start_audio_sender(tone()).unwrap();
        assert_encrypted(&sender, &receiver);
        assert_eq!(receiver.snapshot().last_paired_peer, Some(paired));
        assert!(receiver.snapshot().pending_pair.is_none());
        sender.stop().unwrap();
        wait_for(&receiver, |s| s.state == EngineState::ReceivingWaiting);

        assert!(receiver.revoke_trusted_peer(&pending.pubkey_b64));
        let rejected = thread::scope(|scope| {
            let connect = scope.spawn(|| sender.start_audio_sender(tone()));
            let next = wait_for_pair(&receiver);
            assert!(next.seq > pending.seq);
            assert_eq!(next.pubkey_b64, pending.pubkey_b64);
            assert!(!receiver.respond_pairing_request(pending.seq, true));
            assert!(receiver.respond_pairing_request(next.seq, false));
            connect.join().unwrap().unwrap_err()
        });
        assert_eq!(rejected.kind(), io::ErrorKind::PermissionDenied);
        assert_eq!(rejected.to_string(), "对方拒绝了配对");
        assert!(receiver.trusted_peers().is_empty());
        assert!(receiver.snapshot().pending_pair.is_none());
        assert!(sender.snapshot().awaiting_pair_confirmation.is_none());
    }

    #[test]
    fn pending_pair_expires_without_trusting_the_sender() {
        let receiver = Engine::new(1);
        let sender = Engine::new(2);
        let address =
            start_headless_with_timeout(&receiver, 0, 48_000, false, Duration::from_millis(500));
        let error = thread::scope(|scope| {
            let connect = scope
                .spawn(|| sender.start_audio_sender(test_tone(address, None, RedundancyMode::Off)));
            let pending = wait_for_pair(&receiver);
            let error = connect.join().unwrap().unwrap_err();
            assert!(!receiver.respond_pairing_request(pending.seq, true));
            error
        });
        assert_eq!(error.to_string(), "等待对方确认超时");
        assert!(receiver.snapshot().pending_pair.is_none());
        assert!(receiver.trusted_peers().is_empty());
        assert!(sender.snapshot().awaiting_pair_confirmation.is_none());
        let error = sender
            .start_audio_sender(test_tone(address, None, RedundancyMode::Off))
            .unwrap_err();
        assert_eq!(error.to_string(), "对方稍后再试");
    }

    #[test]
    fn stopping_sender_cancels_pairing_and_clears_both_notices() {
        let receiver = Engine::new(1);
        let sender = Engine::new(2);
        let address =
            start_headless_with_timeout(&receiver, 0, 48_000, false, Duration::from_secs(2));
        thread::scope(|scope| {
            let connect = scope
                .spawn(|| sender.start_audio_sender(test_tone(address, None, RedundancyMode::Off)));
            let pending = wait_for_pair(&receiver);
            wait_for(&sender, |s| s.awaiting_pair_confirmation.is_some());
            let stopped_at = Instant::now();
            sender.stop().unwrap();
            assert!(stopped_at.elapsed() < Duration::from_millis(200));
            assert_eq!(
                connect.join().unwrap().unwrap_err().kind(),
                io::ErrorKind::Interrupted
            );
            assert!(sender.snapshot().awaiting_pair_confirmation.is_none());
            wait_for(&receiver, |s| s.pending_pair.is_none());
            assert!(stopped_at.elapsed() < Duration::from_millis(300));
            assert!(!receiver.respond_pairing_request(pending.seq, true));
        });
        start_and_confirm(
            &receiver,
            &sender,
            test_tone(address, None, RedundancyMode::Off),
        )
        .unwrap();
    }

    #[test]
    fn trusted_sender_replaces_pending_untrusted_request() {
        let receiver = Engine::new(1);
        let untrusted = Engine::new(2);
        let trusted = Engine::new(3);
        trust_sender(&receiver, &trusted);
        let address =
            start_headless_with_timeout(&receiver, 0, 48_000, false, Duration::from_secs(2));
        let tone = || test_tone(address, None, RedundancyMode::Off);
        thread::scope(|scope| {
            let connect = scope.spawn(|| untrusted.start_audio_sender(tone()));
            let pending = wait_for_pair(&receiver);
            trusted.start_audio_sender(tone()).unwrap();
            let error = connect.join().unwrap().unwrap_err();
            assert_eq!(error.to_string(), "已有已信任设备连接，配对请求已取消");
            assert!(!receiver.respond_pairing_request(pending.seq, true));
            assert!(receiver.snapshot().pending_pair.is_none());
            assert_encrypted(&trusted, &receiver);
        });
    }

    #[test]
    fn reconnect_with_same_key_replaces_half_open_session_under_reject_busy() {
        use base64::{engine::general_purpose::STANDARD, Engine as _};
        use driftless_core::crypto::{NoiseHandshake, NoisePairPayload, MEDIA_KEY_LEN};
        use driftless_core::protocol::{
            AudioFormat, ControlMessage, MAX_SAFE_UDP_PAYLOAD, PROTOCOL_VERSION,
        };
        use std::sync::atomic::AtomicBool;

        let receiver = Engine::new(1);
        let sender = Engine::new(2);
        trust_sender(&receiver, &sender);
        let address =
            start_headless_with_timeout(&receiver, 0, 48_000, false, Duration::from_secs(2));
        let tone = || test_tone(address, None, RedundancyMode::Off);
        let socket = TcpStream::connect(tone().target_addr).unwrap();
        let mut old = transport::Control::new(socket, Instant::now()).unwrap();
        let stop = AtomicBool::new(false);
        let mut handshake =
            NoiseHandshake::new_initiator(sender.trust.lock().unwrap().identity()).unwrap();
        old.send(ControlMessage::Hello {
            version: PROTOCOL_VERSION,
        })
        .unwrap();
        old.send_noise(1, handshake.write_message(&[]).unwrap())
            .unwrap();
        let response = old.read_handshake(&stop).unwrap();
        transport::read_noise(&mut handshake, 2, response).unwrap();
        let pair = NoisePairPayload {
            device_name: "Old connection".into(),
            media_key_b64: STANDARD.encode([7; MEDIA_KEY_LEN]),
        };
        old.send_noise(
            3,
            handshake
                .write_message(&serde_json::to_vec(&pair).unwrap())
                .unwrap(),
        )
        .unwrap();
        assert!(matches!(
            old.read_handshake(&stop).unwrap(),
            ControlMessage::PairResult { accepted: true, .. }
        ));
        old.send(ControlMessage::FormatNegotiate {
            format: AudioFormat {
                sample_rate: 48_000,
                channels: 2,
                sample_format: SampleFormat::S24Packed,
                frames_per_packet: 48,
            },
            mtu: MAX_SAFE_UDP_PAYLOAD as u16,
            format_gen: 1,
            media_transport: MediaTransport::Udp,
        })
        .unwrap();
        assert!(matches!(
            old.read_handshake(&stop).unwrap(),
            ControlMessage::FormatAck { accepted: true, .. }
        ));
        // Keep the socket open without sending Stop, clock sync, or media.
        let active = receiver.snapshot();
        assert_eq!(active.state, EngineState::ReceivingStreaming);
        sender.start_audio_sender(tone()).unwrap();
        let replaced = receiver.snapshot();
        assert_ne!(replaced.peer_addr, active.peer_addr);
        assert_eq!(replaced.last_paired_peer, active.last_paired_peer);
        assert_encrypted(&sender, &receiver);
    }

    #[test]
    fn pairing_rejection_cooldown_allows_trusted_sender_and_expires() {
        let receiver = Engine::new(1);
        let untrusted = Engine::new(2);
        let trusted = Engine::new(3);
        trust_sender(&receiver, &trusted);
        let cooldown = Duration::from_secs(1);
        let address = start_headless_with_pair_limits(
            &receiver,
            0,
            48_000,
            false,
            Duration::from_secs(2),
            cooldown,
        );
        let tone = || test_tone(address, None, RedundancyMode::Off);
        let pending = thread::scope(|scope| {
            let connect = scope.spawn(|| untrusted.start_audio_sender(tone()));
            let pending = wait_for_pair(&receiver);
            assert!(receiver.respond_pairing_request(pending.seq, false));
            assert_eq!(
                connect.join().unwrap().unwrap_err().to_string(),
                "对方拒绝了配对"
            );
            pending
        });
        let rejected_at = Instant::now();
        assert_eq!(
            untrusted
                .start_audio_sender(tone())
                .unwrap_err()
                .to_string(),
            "对方稍后再试"
        );
        assert!(receiver.snapshot().pending_pair.is_none());
        trusted.start_audio_sender(tone()).unwrap();
        assert!(rejected_at.elapsed() < cooldown);
        assert_encrypted(&trusted, &receiver);
        trusted.stop().unwrap();
        wait_for(&receiver, |s| s.state == EngineState::ReceivingWaiting);
        thread::sleep(cooldown.saturating_sub(rejected_at.elapsed()));

        start_and_confirm(&receiver, &untrusted, tone()).unwrap();
        assert!(receiver.snapshot().last_paired_peer.unwrap().seq > 0);
        assert!(receiver
            .trust
            .lock()
            .unwrap()
            .is_trusted(&pending.pubkey_b64));
    }

    #[test]
    fn second_untrusted_sender_is_refused_while_pairing_is_pending() {
        let receiver = Engine::new(1);
        let first = Engine::new(2);
        let second = Engine::new(3);
        let address = start_headless(&receiver, 48_000, false);
        let tone = || test_tone(address, None, RedundancyMode::Off);
        thread::scope(|scope| {
            let connect = scope.spawn(|| first.start_audio_sender(tone()));
            let pending = wait_for_pair(&receiver);
            let error = second.start_audio_sender(tone()).unwrap_err();
            assert_eq!(error.to_string(), "对方正在处理另一个配对请求");
            assert_eq!(receiver.snapshot().pending_pair, Some(pending.clone()));
            assert!(receiver.trusted_peers().is_empty());
            assert!(receiver.respond_pairing_request(pending.seq, true));
            connect.join().unwrap().unwrap();
            assert_eq!(receiver.trusted_peers()[0].pubkey_b64, pending.pubkey_b64);
        });
    }

    #[test]
    fn stopping_the_receiver_resolves_pending_pairing() {
        let receiver = Engine::new(1);
        let sender = Engine::new(2);
        let address = start_headless(&receiver, 48_000, false);
        thread::scope(|scope| {
            let connect = scope
                .spawn(|| sender.start_audio_sender(test_tone(address, None, RedundancyMode::Off)));
            let pending = wait_for_pair(&receiver);
            receiver.stop().unwrap();
            assert!(!receiver.respond_pairing_request(pending.seq, true));
            assert_eq!(
                connect.join().unwrap().unwrap_err().to_string(),
                "接收端已停止配对"
            );
        });
        assert!(receiver.snapshot().pending_pair.is_none());
        assert!(receiver.trusted_peers().is_empty());
        assert!(sender.snapshot().awaiting_pair_confirmation.is_none());
    }

    #[test]
    fn encrypted_always_redundancy_streams_with_a_screen_off_target_floor() {
        let receiver = Engine::new(1);
        let sender = Engine::new(2);
        let address = start_headless(&receiver, 48_000, true);
        start_and_confirm(
            &receiver,
            &sender,
            test_tone(address, None, RedundancyMode::Always),
        )
        .unwrap();
        assert_encrypted(&sender, &receiver);
        receiver.set_screen_off(true);
        let received = wait_for(&receiver, |s| {
            s.packets_received > 150 && s.adaptive_target_ms >= 32.0
        });
        assert!(received.screen_off);
        assert!(received.adaptive_jitter_enabled);
        assert_eq!(received.packets_lost, 0);
        let sent = wait_for(&sender, |s| {
            s.packets_received > 150 && s.adaptive_target_ms >= 32.0
        });
        assert_eq!(sent.redundancy_mode, "always");
        assert!(sent.redundancy_active);
        assert!(sent.packets_sent > sent.packets_received);
    }

    #[test]
    fn encrypted_tcp_framed_usb_streaming_delivers_audio_with_zero_loss() {
        let receiver = Engine::new(1);
        let sender = Engine::new(2);
        let address = start_headless(&receiver, 48_000, true);
        receiver.set_screen_off(true);
        let mut config = test_tone(address, None, RedundancyMode::Always);
        config.media_transport = MediaTransport::TcpFramed;
        start_and_confirm(&receiver, &sender, config).unwrap();
        assert_encrypted(&sender, &receiver);

        let sent = wait_for(&sender, |snapshot| snapshot.packets_received > 100);
        let received = receiver.snapshot();
        for snapshot in [&sent, &received] {
            assert_eq!(snapshot.transport_mode, "usb_tcp");
            assert!(snapshot.encrypted);
            assert!(snapshot.packets_received > 100);
            assert_eq!(snapshot.packets_lost, 0);
            // A loaded test machine can delay the headless sink by one callback (~4% of runs).
            assert!(snapshot.underruns <= 1, "{} underruns", snapshot.underruns);
            assert!(!snapshot.redundancy_active);
            assert!(!snapshot.qos_active);
        }
        // USB keeps the user's buffer target; capping it at 8 ms starved the jitter buffer. One
        // late callback may nudge the adaptive target up a little.
        assert!(
            (24.0..=36.0).contains(&received.adaptive_target_ms),
            "target {}",
            received.adaptive_target_ms
        );
        assert!(received.peak_dbfs > -30.0);
        sender.stop().unwrap();
        receiver.stop().unwrap();
        assert_eq!(sender.snapshot().state, EngineState::Idle);
        assert_eq!(receiver.snapshot().state, EngineState::Idle);
    }

    #[test]
    fn receiver_requires_encryption_by_default() {
        let receiver = Engine::new(1);
        let sender = Engine::new(2);
        let address = start_headless(&receiver, 48_000, false);
        let mut config = test_tone(address, None, RedundancyMode::Off);
        config.encrypted = false;
        let error = sender.start_audio_sender(config).unwrap_err();
        assert_eq!(error.to_string(), "encryption required");
        assert_eq!(receiver.snapshot().state, EngineState::ReceivingWaiting);
    }

    #[test]
    fn pinned_tcp_framed_loopback_streams_audio_without_adb() {
        let receiver = Engine::new(1);
        let sender = Engine::new(2);
        let address = start_headless(&receiver, 48_000, false);
        let receiver_key = receiver.trust.lock().unwrap().local_pubkey_b64();
        let mut config = test_tone(address, Some(receiver_key), RedundancyMode::Off);
        config.media_transport = MediaTransport::TcpFramed;

        start_and_confirm(&receiver, &sender, config).unwrap();
        assert_encrypted(&sender, &receiver);
        let received = wait_for(&receiver, |snapshot| {
            snapshot.packets_received > 10 && snapshot.peak_dbfs > -30.0
        });
        assert_eq!(received.transport_mode, "usb_tcp");
    }

    #[test]
    fn tcp_framed_loopback_rejects_a_wrong_pinned_key_before_pairing_or_media() {
        let receiver = Engine::new(1);
        let sender = Engine::new(2);
        let other = Engine::new(3);
        let address = start_headless(&receiver, 48_000, false);
        let wrong_key = other.trust.lock().unwrap().local_pubkey_b64();
        let mut config = test_tone(address, Some(wrong_key), RedundancyMode::Off);
        config.media_transport = MediaTransport::TcpFramed;

        let error = sender.start_audio_sender(config).unwrap_err();
        assert_eq!(error.kind(), io::ErrorKind::PermissionDenied);
        assert!(error.to_string().contains("身份公钥不匹配"));
        let received = receiver.snapshot();
        assert_eq!(received.state, EngineState::ReceivingWaiting);
        assert!(received.pending_pair.is_none());
        assert_eq!(received.packets_received, 0);
    }

    #[test]
    fn usb_fallback_rejects_a_different_trusted_receiver() {
        let receiver = Engine::new(1);
        let sender = Engine::new(2);
        let lan_peer = Engine::new(3);
        trust_sender(&receiver, &sender);
        trust_sender(&sender, &receiver);
        let address = start_headless(&receiver, 48_000, false);
        let lan_key = lan_peer.trust.lock().unwrap().local_pubkey_b64();
        let mut config = test_tone(address, Some(lan_key), RedundancyMode::Off);
        config.media_transport = MediaTransport::TcpFramed;
        let error = sender.start_audio_sender(config).unwrap_err();
        assert_eq!(error.kind(), io::ErrorKind::PermissionDenied);
        assert!(error.to_string().contains("身份公钥不匹配"));
        assert_eq!(receiver.snapshot().packets_received, 0);
    }

    #[test]
    fn reserved_usb_reverse_route_rejects_missing_or_invalid_pins() {
        let sender = Engine::new(1);
        let address = (Ipv4Addr::LOCALHOST, USB_REVERSE_DEVICE_PORT).into();
        for key in [None, Some(""), Some("not-base64"), Some("AA==")] {
            let mut config = test_tone(address, key.map(str::to_owned), RedundancyMode::Off);
            config.media_transport = MediaTransport::TcpFramed;
            let error = sender.start_audio_sender(config).unwrap_err();
            assert_eq!(error.kind(), io::ErrorKind::InvalidInput);
            assert!(error.to_string().contains("pinned"));
        }
    }

    #[test]
    fn snapshots_preserve_local_metadata_across_receiver_start_and_stop() {
        let receiver = Engine::new(1);
        let before = receiver.snapshot();
        receiver.set_screen_off(true);
        receiver.set_audio_route("Headphones".into(), true);
        start_headless(&receiver, 48_000, true);
        let waiting = receiver.snapshot();
        receiver.stop().unwrap();
        for snapshot in [waiting, receiver.snapshot()] {
            assert_eq!(snapshot.instance_id, before.instance_id);
            assert_eq!(snapshot.local_device_name, before.local_device_name);
            assert_eq!(snapshot.local_fingerprint, before.local_fingerprint);
            assert!(snapshot.adaptive_jitter_enabled && snapshot.screen_off);
            assert_eq!(snapshot.audio_route_name.as_deref(), Some("Headphones"));
            assert!(snapshot.is_bluetooth_route);
        }
    }

    fn start_headless(receiver: &Engine, sink_rate: u32, adaptive_jitter: bool) -> SocketAddr {
        start_headless_on(receiver, 0, sink_rate, adaptive_jitter)
    }

    fn start_headless_on(
        receiver: &Engine,
        port: u16,
        sink_rate: u32,
        adaptive_jitter: bool,
    ) -> SocketAddr {
        start_headless_with_timeout(
            receiver,
            port,
            sink_rate,
            adaptive_jitter,
            PAIR_CONFIRM_TIMEOUT,
        )
    }

    fn start_headless_with_timeout(
        receiver: &Engine,
        port: u16,
        sink_rate: u32,
        adaptive_jitter: bool,
        pair_confirm_timeout: Duration,
    ) -> SocketAddr {
        start_headless_with_pair_limits(
            receiver,
            port,
            sink_rate,
            adaptive_jitter,
            pair_confirm_timeout,
            PAIR_REJECT_COOLDOWN,
        )
    }

    fn start_headless_with_pair_limits(
        receiver: &Engine,
        port: u16,
        sink_rate: u32,
        adaptive_jitter: bool,
        pair_confirm_timeout: Duration,
        pair_reject_cooldown: Duration,
    ) -> SocketAddr {
        receiver
            .start_audio_receiver(ReceiverConfig {
                port,
                target_buffer_ms: 24.0,
                try_exclusive: false,
                output_device_id: None,
                headless_sink_rate: Some(sink_rate),
                adaptive_jitter,
                allow_unencrypted: false,
                enable_mdns: false,
                usb_reverse: false,
                pair_confirm_timeout,
                pair_reject_cooldown,
            })
            .unwrap()
    }

    #[cfg(target_os = "windows")]
    #[test]
    #[ignore = "requires an active WASAPI render endpoint and plays an audible tone"]
    fn encrypted_udp_test_tone_reaches_wasapi_output() {
        let receiver = Engine::new(1);
        let sender = Engine::new(2);
        let address = receiver
            .start_audio_receiver(ReceiverConfig {
                port: 0,
                target_buffer_ms: 24.0,
                try_exclusive: false,
                output_device_id: None,
                headless_sink_rate: None,
                adaptive_jitter: false,
                allow_unencrypted: false,
                enable_mdns: false,
                usb_reverse: false,
                pair_confirm_timeout: PAIR_CONFIRM_TIMEOUT,
                pair_reject_cooldown: PAIR_REJECT_COOLDOWN,
            })
            .unwrap();
        let output_rate = receiver.snapshot().dst_sample_rate;
        assert!(output_rate > 0);
        start_and_confirm(
            &receiver,
            &sender,
            test_tone(address, None, RedundancyMode::Off),
        )
        .unwrap();
        let playing = wait_for(&receiver, |snapshot| {
            snapshot.packets_received > 50 && snapshot.rms_dbfs > -30.0
        });
        assert_eq!(playing.dst_sample_rate, output_rate);
        assert_encrypted(&sender, &receiver);
        sender.stop().unwrap();
        receiver.stop().unwrap();
    }

    #[cfg(target_os = "windows")]
    #[test]
    #[ignore = "diagnostic: plays an audible 440 Hz tone on the default output for 15 s"]
    fn wasapi_loopback_tone_soak_reports_underruns() {
        let receiver = Engine::new(1);
        let sender = Engine::new(2);
        let address = receiver
            .start_audio_receiver(ReceiverConfig {
                port: 0,
                target_buffer_ms: 24.0,
                try_exclusive: false,
                output_device_id: None,
                headless_sink_rate: None,
                adaptive_jitter: true,
                allow_unencrypted: false,
                enable_mdns: false,
                usb_reverse: false,
                pair_confirm_timeout: PAIR_CONFIRM_TIMEOUT,
                pair_reject_cooldown: PAIR_REJECT_COOLDOWN,
            })
            .unwrap();
        start_and_confirm(
            &receiver,
            &sender,
            test_tone(address, None, RedundancyMode::Off),
        )
        .unwrap();
        for second in 0..15 {
            thread::sleep(Duration::from_secs(1));
            let s = receiver.snapshot();
            eprintln!(
                "t={second:>2}s pkts={} underruns={} max_gap={:.1}ms jitter p99={:.2}ms max={:.2}ms buffer={:.1}ms",
                s.packets_received,
                s.underruns,
                s.max_gap_ms,
                s.jitter_p99_ms,
                s.jitter_max_ms,
                s.buffer_level_ms
            );
        }
        sender.stop().unwrap();
        receiver.stop().unwrap();
    }

    fn trust_sender(receiver: &Engine, sender: &Engine) {
        let sender = sender.trust.lock().unwrap();
        receiver
            .trust
            .lock()
            .unwrap()
            .save_peer(
                &sender.local_pubkey_b64(),
                &sender.local_fingerprint(),
                sender.device_name(),
            )
            .unwrap();
    }

    fn test_tone(
        address: SocketAddr,
        expected_peer_pubkey_b64: Option<String>,
        redundancy_mode: RedundancyMode,
    ) -> SenderConfig {
        SenderConfig {
            target_addr: (Ipv4Addr::LOCALHOST, address.port()).into(),
            media_transport: MediaTransport::Udp,
            usb_serial: None,
            capture_mode: SenderCaptureMode::TestTone {
                freq_hz: 440.0,
                sample_rate: 48_000,
            },
            sample_format: SampleFormat::S24Packed,
            encrypted: true,
            expected_peer_pubkey_b64,
            redundancy_mode,
            auto_reconnect: false,
            mute_local_on_stream: false,
        }
    }

    fn wait_for_pair(receiver: &Engine) -> PendingPairNotice {
        wait_for(receiver, |snapshot| snapshot.pending_pair.is_some())
            .pending_pair
            .unwrap()
    }

    fn start_and_confirm(
        receiver: &Engine,
        sender: &Engine,
        config: SenderConfig,
    ) -> io::Result<()> {
        thread::scope(|scope| {
            let connect = scope.spawn(|| sender.start_audio_sender(config));
            let pending = wait_for_pair(receiver);
            assert!(receiver.respond_pairing_request(pending.seq, true));
            connect.join().unwrap()
        })
    }

    fn assert_encrypted(sender: &Engine, receiver: &Engine) {
        let sent = sender.snapshot();
        let received = receiver.snapshot();
        assert_eq!(received.state, EngineState::ReceivingStreaming);
        assert!(sent.encrypted && received.encrypted);
        assert!(sent.sas_code.is_some());
        assert_eq!(sent.sas_code, received.sas_code);
    }

    fn wait_for(engine: &Engine, predicate: impl Fn(&EngineSnapshot) -> bool) -> EngineSnapshot {
        wait_for_within(engine, Duration::from_secs(5), predicate)
    }

    fn wait_for_within(
        engine: &Engine,
        timeout: Duration,
        predicate: impl Fn(&EngineSnapshot) -> bool,
    ) -> EngineSnapshot {
        let deadline = Instant::now() + timeout;
        loop {
            let snapshot = engine.snapshot();
            if predicate(&snapshot) {
                return snapshot;
            }
            assert_ne!(snapshot.state, EngineState::Error, "{snapshot:?}");
            assert!(Instant::now() < deadline, "{snapshot:?}");
            thread::sleep(Duration::from_millis(10));
        }
    }
}
