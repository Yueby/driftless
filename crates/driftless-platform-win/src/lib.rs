use driftless_core::stats::IntervalStats;
use serde::{Deserialize, Serialize};

pub type Result<T> = std::result::Result<T, Box<dyn std::error::Error + Send + Sync>>;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Deserialize, Serialize)]
pub enum WinCaptureMode {
    ProcessLoopbackExcludeSelf,
    EndpointLoopback,
}

#[derive(Clone, Debug)]
pub struct WinCaptureConfig {
    pub mode: WinCaptureMode,
    pub device_id: Option<String>,
    pub shrink_period: bool,
    pub clock_origin: std::time::Instant,
}

#[derive(Clone, Copy, Debug)]
pub struct CaptureChunkMeta {
    pub sample_rate: u32,
    pub channels: u16,
    pub frames: u32,
    pub format_gen: u16,
    pub silent: bool,
    pub discontinuity: bool,
    pub capture_timestamp_us: u64,
    pub first_frame_at: Option<std::time::Instant>,
    pub rms_dbfs: f32,
    pub peak_dbfs: f32,
}

#[derive(Clone, Copy, Debug)]
pub struct CaptureFormatInfo {
    pub sample_rate: u32,
    pub channels: u16,
    pub format_gen: u16,
}

#[cfg(target_os = "windows")]
mod capture;
#[cfg(target_os = "windows")]
pub use capture::WinCaptureStream;

#[cfg(target_os = "windows")]
mod playback;
#[cfg(target_os = "windows")]
pub use playback::{WinPlaybackInfo, WinPlaybackMetrics, WinPlaybackStream};

#[cfg(target_os = "windows")]
mod autostart;
#[cfg(target_os = "windows")]
pub use autostart::{is_launch_at_startup_enabled, set_launch_at_startup};

#[cfg(target_os = "windows")]
pub mod firewall;

#[cfg(target_os = "windows")]
mod mute;
#[cfg(target_os = "windows")]
pub use mute::LocalSpeakerMuteGuard;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum WinTrayAction {
    ShowWindow,
    StopStreaming,
    ToggleAutoStopOnAudioDevice,
    QuitApp,
}

#[cfg(target_os = "windows")]
mod process;
#[cfg(target_os = "windows")]
pub use process::raise_adb_server_priority;

#[cfg(target_os = "windows")]
mod qos;
#[cfg(target_os = "windows")]
pub use qos::WinQosFlow;

#[cfg(target_os = "windows")]
mod device_watch;
#[cfg(target_os = "windows")]
pub use device_watch::{
    current_active_render_endpoints, enumerate_watchable_render_endpoints, WinActiveRenderEndpoint,
    WinAudioDeviceEvent, WinAudioDeviceWatcher, WinWatchableEndpoint,
};

#[cfg(target_os = "windows")]
mod tray;
#[cfg(target_os = "windows")]
pub use tray::WinTrayHandle;

#[derive(Debug, Deserialize, Serialize)]
pub struct WinPeriodInfo {
    pub default_frames: u32,
    pub fundamental_frames: u32,
    pub min_frames: u32,
    pub max_frames: u32,
    pub current_frames: u32,
    pub default_ms: f64,
    pub fundamental_ms: f64,
    pub min_ms: f64,
    pub max_ms: f64,
    pub current_ms: f64,
}

#[derive(Debug, Deserialize, Serialize)]
pub struct WinEndpointInfo {
    pub device_id: String,
    pub name: String,
    pub is_default: bool,
    pub sample_rate: u32,
    pub channels: u16,
    pub bits_per_sample: u16,
    pub is_float: bool,
    pub period: Option<WinPeriodInfo>,
    pub period_error: Option<String>,
}

#[derive(Debug, Deserialize, Serialize)]
pub struct PeriodShrinkReport {
    pub device_id: String,
    pub requested_min_frames: u32,
    pub current_period_before: u32,
    pub current_period_after: u32,
    pub current_period_before_ms: f64,
    pub current_period_after_ms: f64,
    pub error: Option<String>,
}

#[derive(Debug, Default, Deserialize, Serialize)]
pub struct CaptureProbeReport {
    pub device_id: Option<String>,
    pub sample_rate: u32,
    pub channels: u16,
    pub callback_intervals: IntervalStats,
    pub callback_count: u64,
    pub mean_frames_per_callback: f64,
    pub total_frames: u64,
    pub packet_count: u64,
    pub silent_packets: u64,
    pub discontinuity_count: u64,
    pub watchdog_timeouts: u64,
    pub rms_dbfs: f32,
    pub peak_dbfs: f32,
    pub detected_default_device_changes: u32,
    pub mmcss_pro_audio: bool,
    pub period_shrink_error: Option<String>,
}

#[cfg(target_os = "windows")]
mod wasapi_probe;
#[cfg(target_os = "windows")]
pub use wasapi_probe::{
    enumerate_render_endpoints, probe_endpoint_loopback, probe_iaudio_client3_shrink,
    probe_process_loopback_exclude_self, raise_media_thread_priority, MediaThreadPriority,
};

#[cfg(not(target_os = "windows"))]
mod unsupported {
    use super::*;

    pub struct WinQosFlow {
        _private: (),
    }

    impl WinQosFlow {
        pub fn attach_udp_socket(
            _socket: &std::net::UdpSocket,
            _dest: std::net::SocketAddr,
        ) -> Option<Self> {
            None
        }
    }

    pub struct WinTrayHandle {
        _private: (),
    }

    impl WinTrayHandle {
        pub fn start<F>(_initial_tooltip: &str, _on_action: F) -> Result<Self>
        where
            F: Fn(WinTrayAction) + Send + Sync + 'static,
        {
            Err("Windows tray requires Windows".into())
        }

        pub fn set_tooltip(&self, _tooltip: &str) {}

        pub fn stop(self) {}
    }

    pub struct WinCaptureStream {
        _private: (),
    }

    impl WinCaptureStream {
        pub fn start<F>(_config: WinCaptureConfig, _on_chunk: F) -> Result<Self>
        where
            F: FnMut(&[f32], CaptureChunkMeta) + Send + 'static,
        {
            Err("WASAPI capture requires Windows".into())
        }

        pub fn initial_format(&self) -> CaptureFormatInfo {
            unreachable!("WASAPI capture requires Windows")
        }

        pub fn stop(self) -> Result<()> {
            Ok(())
        }
    }

    pub fn enumerate_render_endpoints() -> Result<Vec<WinEndpointInfo>> {
        Err("WASAPI probing requires Windows".into())
    }

    pub fn probe_iaudio_client3_shrink(_device_id: Option<&str>) -> Result<PeriodShrinkReport> {
        Err("WASAPI probing requires Windows".into())
    }

    pub fn probe_endpoint_loopback(
        _duration_secs: f32,
        _with_silent_keepalive: bool,
        _shrink_period: bool,
        _device_id: Option<&str>,
    ) -> Result<CaptureProbeReport> {
        Err("WASAPI probing requires Windows".into())
    }

    pub fn probe_process_loopback_exclude_self(_duration_secs: f32) -> Result<CaptureProbeReport> {
        Err("WASAPI probing requires Windows".into())
    }
}

#[cfg(not(target_os = "windows"))]
pub use unsupported::*;
