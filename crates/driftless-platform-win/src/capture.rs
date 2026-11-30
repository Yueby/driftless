use super::{CaptureChunkMeta, CaptureFormatInfo, Result, WinCaptureConfig, WinCaptureMode};
use crate::wasapi_probe::{
    sample_decoder, selected_device, shared_events, wait_event, ComApartment, Keepalive,
    ProAudioThread, RunningStream, WATCHDOG_MS,
};
use driftless_core::pcm::{compute_rms_peak_dbfs, downmix_to_stereo_f32_into};
use std::sync::atomic::{AtomicBool, AtomicU32, Ordering};
use std::sync::{mpsc, Arc};
use std::thread::{self, JoinHandle};
use std::time::{Duration, Instant};
use wasapi::{
    AudioClient, DeviceEnumerator, DeviceEventCallbacks, Direction, Role, SampleType, WasapiError,
    WaveFormat,
};
use windows::Win32::Foundation::ERROR_NOT_FOUND;
use windows::Win32::Media::Audio::{
    IAudioCaptureClient, AUDCLNT_BUFFERFLAGS_DATA_DISCONTINUITY, AUDCLNT_BUFFERFLAGS_SILENT,
    AUDCLNT_BUFFERFLAGS_TIMESTAMP_ERROR, AUDCLNT_E_DEVICE_INVALIDATED,
    AUDCLNT_E_SERVICE_NOT_RUNNING,
};
use windows::Win32::System::Performance::{QueryPerformanceCounter, QueryPerformanceFrequency};

pub struct WinCaptureStream {
    initial_format: CaptureFormatInfo,
    stop: Arc<AtomicBool>,
    worker: Option<JoinHandle<Result<()>>>,
}

impl WinCaptureStream {
    /// The callback runs on the capture thread and must avoid blocking or allocating.
    pub fn start<F>(config: WinCaptureConfig, on_chunk: F) -> Result<Self>
    where
        F: FnMut(&[f32], CaptureChunkMeta) + Send + 'static,
    {
        let stop = Arc::new(AtomicBool::new(false));
        let (ready, initial_format) = mpsc::sync_channel(1);
        let mut capture = CaptureWorker {
            config,
            ready: Some(ready),
            stop: Arc::clone(&stop),
            on_chunk,
            format_gen: 0,
        };
        let worker = thread::Builder::new()
            .name("wasapi-capture".into())
            .spawn(move || capture.run())?;
        let initial_format = match initial_format.recv() {
            Ok(format) => format,
            Err(error) => {
                join(worker)?;
                return Err(error.into());
            }
        };
        Ok(Self {
            initial_format,
            stop,
            worker: Some(worker),
        })
    }

    pub fn initial_format(&self) -> CaptureFormatInfo {
        self.initial_format
    }

    pub fn stop(mut self) -> Result<()> {
        self.finish()
    }

    fn finish(&mut self) -> Result<()> {
        self.stop.store(true, Ordering::Release);
        if let Some(worker) = self.worker.take() {
            if worker.thread().id() != thread::current().id() {
                join(worker)?;
            }
        }
        Ok(())
    }
}

impl Drop for WinCaptureStream {
    fn drop(&mut self) {
        let _ = self.finish();
    }
}

fn join(worker: JoinHandle<Result<()>>) -> Result<()> {
    worker
        .join()
        .map_err(|_| "WASAPI capture thread panicked")?
}

struct CaptureWorker<F> {
    config: WinCaptureConfig,
    ready: Option<mpsc::SyncSender<CaptureFormatInfo>>,
    stop: Arc<AtomicBool>,
    on_chunk: F,
    format_gen: u16,
}

impl<F: FnMut(&[f32], CaptureChunkMeta)> CaptureWorker<F> {
    fn run(&mut self) -> Result<()> {
        let _com = ComApartment::enter()?;
        let _priority = ProAudioThread::enter();
        match self.config.mode {
            WinCaptureMode::ProcessLoopbackExcludeSelf => {
                let format = WaveFormat::new(32, 32, SampleType::Float, 48_000, 2, None);
                let mut client =
                    AudioClient::new_application_loopback_client(std::process::id(), false)?;
                client.initialize_client(
                    &format,
                    Direction::Capture,
                    shared_events(200_000, true),
                    None,
                )?;
                // Process loopback reports an unreliable size from GetBufferSize.
                self.capture(&client, &format, 0, || false)
            }
            WinCaptureMode::EndpointLoopback => self.capture_endpoint(),
        }
    }

    fn capture_endpoint(&mut self) -> Result<()> {
        let enumerator = DeviceEnumerator::new()?;
        let changes = Arc::new(AtomicU32::new(0));
        let _registration = if self.config.device_id.is_none() {
            let count = Arc::clone(&changes);
            let mut callbacks = DeviceEventCallbacks::new();
            callbacks.set_default_device_callback(move |direction, role, _| {
                if direction == Direction::Render && role == Role::Console {
                    count.fetch_add(1, Ordering::Release);
                }
            });
            Some(enumerator.register_notification_callback(callbacks)?)
        } else {
            None
        };

        let requested_id = self.config.device_id.clone();
        let mut device_id = requested_id.as_deref();
        while !self.stop.load(Ordering::Acquire) {
            let generation = changes.load(Ordering::Acquire);
            let switched = || changes.load(Ordering::Acquire) != generation;
            let result: Result<()> = (|| {
                let device = selected_device(&enumerator, device_id)?;
                let _keepalive = Keepalive::start(device.get_id()?, self.config.shrink_period)?;
                let mut client = device.get_iaudioclient()?;
                let format = client.get_mixformat()?;
                client.initialize_client(
                    &format,
                    Direction::Capture,
                    shared_events(0, false),
                    None,
                )?;
                self.capture(&client, &format, client.get_buffer_size()?, switched)
            })();
            if self.stop.load(Ordering::Acquire) {
                return Ok(());
            }
            if self.ready.is_none() && switched() {
                continue;
            }
            if let Err(error) = result {
                if self.ready.is_none() && endpoint_unavailable(error.as_ref()) {
                    device_id = None;
                    thread::sleep(Duration::from_millis(u64::from(WATCHDOG_MS)));
                    continue;
                }
                return Err(error);
            }
        }
        Ok(())
    }

    fn capture(
        &mut self,
        client: &AudioClient,
        format: &WaveFormat,
        buffer_frames: u32,
        switched: impl Fn() -> bool,
    ) -> Result<()> {
        let event = client.set_get_eventhandle()?;
        let capture: IAudioCaptureClient = unsafe { client.as_iaudioclient().GetService()? };
        let decode = sample_decoder(format)?;
        let sample_rate = format.get_samplespersec();
        let channels = usize::from(format.get_nchannels());
        let frame_bytes = format.get_blockalign() as usize;
        let scratch_frames = (buffer_frames as usize).max(4_800);
        let mut decoded_raw = vec![0.0; scratch_frames * channels];
        let mut stereo_out = vec![0.0; scratch_frames * 2];
        let mut qpc_frequency = 0;
        if unsafe { QueryPerformanceFrequency(&mut qpc_frequency) }.is_err() {
            qpc_frequency = 0;
        }
        let _running = RunningStream::start(client)?;

        self.format_gen = self.format_gen.wrapping_add(1).max(1);
        let format_gen = self.format_gen;
        let mut discontinuity = self.ready.is_none();
        if let Some(ready) = self.ready.take() {
            ready.send(CaptureFormatInfo {
                sample_rate,
                channels: 2,
                format_gen,
            })?;
        }

        let should_stop = || self.stop.load(Ordering::Acquire) || switched();
        while !should_stop() {
            wait_event(event.as_handle(), WATCHDOG_MS)?;
            while !should_stop() && unsafe { capture.GetNextPacketSize()? } != 0 {
                let mut data = std::ptr::null_mut();
                let mut frames = 0;
                let mut flags = 0;
                let mut first_frame_qpc = 0;
                unsafe {
                    capture.GetBuffer(
                        &mut data,
                        &mut frames,
                        &mut flags,
                        None,
                        Some(&mut first_frame_qpc),
                    )?
                };
                let timestamp_us = Instant::now()
                    .saturating_duration_since(self.config.clock_origin)
                    .as_micros() as u64;
                let mut silent = flags & AUDCLNT_BUFFERFLAGS_SILENT.0 as u32 != 0;
                let frame_count = frames as usize;
                if !silent && frame_count > scratch_frames {
                    unsafe { capture.ReleaseBuffer(frames)? };
                    return Err("WASAPI packet exceeds capture buffer capacity".into());
                }
                let mut output: &[f32] = &[];
                if !silent && frames != 0 {
                    // The packet stays readable until ReleaseBuffer.
                    let bytes =
                        unsafe { std::slice::from_raw_parts(data, frame_count * frame_bytes) };
                    let decoded = &mut decoded_raw[..frame_count * channels];
                    for (sample, bytes) in decoded
                        .iter_mut()
                        .zip(bytes.chunks_exact(frame_bytes / channels))
                    {
                        *sample = decode(bytes);
                    }
                    let stereo = &mut stereo_out[..frame_count * 2];
                    downmix_to_stereo_f32_into(decoded, channels, stereo);
                    silent = stereo.iter().all(|&sample| sample == 0.0);
                    if !silent {
                        output = stereo;
                    }
                }
                unsafe { capture.ReleaseBuffer(frames)? };
                if frames == 0 {
                    continue;
                }
                let first_frame_at = if flags & AUDCLNT_BUFFERFLAGS_TIMESTAMP_ERROR.0 as u32 == 0 {
                    first_frame_instant(first_frame_qpc, qpc_frequency)
                } else {
                    None
                };
                let (rms_dbfs, peak_dbfs) = compute_rms_peak_dbfs(output);
                (self.on_chunk)(
                    output,
                    CaptureChunkMeta {
                        sample_rate,
                        channels: 2,
                        frames,
                        format_gen,
                        silent,
                        discontinuity: discontinuity
                            || flags & AUDCLNT_BUFFERFLAGS_DATA_DISCONTINUITY.0 as u32 != 0,
                        capture_timestamp_us: timestamp_us,
                        first_frame_at,
                        rms_dbfs,
                        peak_dbfs,
                    },
                );
                discontinuity = false;
            }
        }
        Ok(())
    }
}

fn first_frame_instant(first_frame_100ns: u64, qpc_frequency: i64) -> Option<Instant> {
    if first_frame_100ns == 0 || qpc_frequency <= 0 {
        return None;
    }
    let mut qpc = 0;
    unsafe { QueryPerformanceCounter(&mut qpc) }.ok()?;
    let now = Instant::now();
    // WASAPI reports QPC in 100 ns units. Subtract age in that clock domain,
    // then use Instant for timing across the capture and media workers.
    let now_100ns = u64::try_from(i128::from(qpc) * 10_000_000 / i128::from(qpc_frequency)).ok()?;
    let age_100ns = now_100ns.checked_sub(first_frame_100ns)?;
    now.checked_sub(Duration::from_nanos(age_100ns.checked_mul(100)?))
}

fn endpoint_unavailable(error: &(dyn std::error::Error + 'static)) -> bool {
    let windows_error = match error.downcast_ref::<WasapiError>() {
        Some(WasapiError::Windows(error)) => Some(error),
        _ => error.downcast_ref::<windows::core::Error>(),
    };
    windows_error.is_some_and(|error| {
        matches!(
            error.code(),
            AUDCLNT_E_DEVICE_INVALIDATED | AUDCLNT_E_SERVICE_NOT_RUNNING
        ) || error.code() == ERROR_NOT_FOUND.to_hresult()
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn process_loopback_starts_and_stops() {
        let stream = WinCaptureStream::start(
            WinCaptureConfig {
                mode: WinCaptureMode::ProcessLoopbackExcludeSelf,
                device_id: None,
                shrink_period: false,
                clock_origin: Instant::now(),
            },
            |samples, meta| {
                assert_eq!(meta.format_gen, 1);
                assert_eq!(meta.channels, 2);
                assert_eq!(
                    samples.len(),
                    if meta.silent {
                        0
                    } else {
                        meta.frames as usize * 2
                    }
                );
            },
        )
        .unwrap();
        let format = stream.initial_format();
        assert_eq!(
            (format.sample_rate, format.channels, format.format_gen),
            (48_000, 2, 1)
        );
        thread::sleep(Duration::from_millis(150));
        stream.stop().unwrap();
    }
}
