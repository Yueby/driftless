use serde::{Deserialize, Serialize};
use std::sync::atomic::{AtomicBool, AtomicI32, AtomicU32, AtomicU64, Ordering};
#[cfg(not(target_os = "android"))]
use std::sync::Arc;

#[derive(Clone, Debug, Default, Deserialize, Serialize)]
pub struct AndroidPlaybackInfo {
    pub sample_rate: u32,
    pub channel_count: u16,
    pub frames_per_burst: u32,
    pub buffer_size_in_frames: u32,
    pub buffer_capacity_in_frames: u32,
    pub actual_sharing_mode: String,
    pub performance_mode: String,
    pub device_id: i32,
}

pub struct AndroidPlaybackMetrics {
    frames_played: AtomicU64,
    underruns: AtomicU64,
    callback_count: AtomicU64,
    output_latency_us: AtomicU64,
    rms_dbfs: AtomicU32,
    peak_dbfs: AtomicU32,
    disconnected_error: AtomicI32,
    stream_playing: AtomicBool,
}

impl Default for AndroidPlaybackMetrics {
    fn default() -> Self {
        Self {
            frames_played: AtomicU64::new(0),
            underruns: AtomicU64::new(0),
            callback_count: AtomicU64::new(0),
            output_latency_us: AtomicU64::new(0),
            rms_dbfs: AtomicU32::new((-120.0_f32).to_bits()),
            peak_dbfs: AtomicU32::new((-120.0_f32).to_bits()),
            disconnected_error: AtomicI32::new(0),
            stream_playing: AtomicBool::new(false),
        }
    }
}

impl AndroidPlaybackMetrics {
    pub fn frames_played(&self) -> u64 {
        self.frames_played.load(Ordering::Relaxed)
    }

    pub fn underruns(&self) -> u64 {
        self.underruns.load(Ordering::Relaxed)
    }

    pub fn callback_count(&self) -> u64 {
        self.callback_count.load(Ordering::Relaxed)
    }

    pub fn output_latency_ms(&self) -> f64 {
        self.output_latency_us.load(Ordering::Relaxed) as f64 / 1_000.0
    }

    pub fn rms_dbfs(&self) -> f32 {
        f32::from_bits(self.rms_dbfs.load(Ordering::Relaxed))
    }

    pub fn peak_dbfs(&self) -> f32 {
        f32::from_bits(self.peak_dbfs.load(Ordering::Relaxed))
    }

    pub fn disconnected_error(&self) -> Option<i32> {
        let code = self.disconnected_error.load(Ordering::Acquire);
        (code != 0).then_some(code)
    }

    pub fn set_stream_playing(&self, playing: bool) {
        self.stream_playing.store(playing, Ordering::Release);
    }

    pub fn is_stream_playing(&self) -> bool {
        self.stream_playing.load(Ordering::Acquire)
    }
}

#[cfg(target_os = "android")]
mod playback;
#[cfg(target_os = "android")]
pub use playback::AndroidPlaybackStream;

#[cfg(target_os = "android")]
mod capture;
#[cfg(target_os = "android")]
pub use capture::{
    push_playback_capture, start_playback_capture, stop_playback_capture, AndroidCapture,
};

#[cfg(not(target_os = "android"))]
pub struct AndroidPlaybackStream {
    _private: (),
}

#[cfg(not(target_os = "android"))]
impl AndroidPlaybackStream {
    pub fn open(
        _try_exclusive: bool,
        _ring_capacity_frames: usize,
    ) -> Result<(Self, rtrb::Producer<f32>, Arc<AndroidPlaybackMetrics>), String> {
        Err("AAudio playback requires Android".into())
    }

    pub fn info(&self) -> &AndroidPlaybackInfo {
        unreachable!("AAudio playback requires Android")
    }

    pub fn is_disconnected(&self) -> bool {
        false
    }

    pub fn stop(self) -> Result<(), String> {
        Ok(())
    }
}

#[derive(Debug, Deserialize, Serialize)]
pub struct AndroidAudioProbeReport {
    pub sample_rate: i32,
    pub channel_count: i32,
    pub format: String,
    pub requested_sharing_mode: String,
    pub actual_sharing_mode: String,
    pub performance_mode: String,
    pub mmap_used: Option<bool>,
    pub frames_per_burst: i32,
    pub buffer_size_in_frames: i32,
    pub buffer_capacity_in_frames: i32,
    pub device_id: i32,
    pub estimated_output_latency_ms: Option<f64>,
    pub error: Option<String>,
}

/// Asks the scheduler to treat the calling thread like an audio thread (nice -19, the value of
/// `Process.THREAD_PRIORITY_URGENT_AUDIO`). Returns the OS error when the request is refused.
/// Realtime threads that feed the AAudio ring must not be starved by background app work.
#[cfg(target_os = "android")]
pub fn raise_audio_thread_priority() -> Result<(), std::io::Error> {
    const URGENT_AUDIO_NICE: libc::c_int = -19;
    // SAFETY: gettid and setpriority only read their integer arguments.
    let result = unsafe {
        let tid = libc::gettid() as libc::id_t;
        libc::setpriority(libc::PRIO_PROCESS, tid, URGENT_AUDIO_NICE)
    };
    if result == 0 {
        Ok(())
    } else {
        Err(std::io::Error::last_os_error())
    }
}

#[cfg(not(target_os = "android"))]
pub fn raise_audio_thread_priority() -> Result<(), std::io::Error> {
    Ok(())
}

#[cfg(target_os = "android")]
mod aaudio;
#[cfg(target_os = "android")]
pub use aaudio::probe_aaudio_output;

#[cfg(not(target_os = "android"))]
pub fn probe_aaudio_output(
    _try_exclusive: bool,
    _duration_ms: u32,
) -> Result<AndroidAudioProbeReport, String> {
    Err("AAudio probing requires Android".into())
}
