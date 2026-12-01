use super::*;
use driftless_core::{pcm::LevelMeter, stats::IntervalHistogram};
use std::sync::atomic::{AtomicBool, AtomicU32, Ordering};
use std::sync::{mpsc, Arc};
use std::thread::{self, JoinHandle};
use std::time::{Duration, Instant};
use wasapi::{
    AudioClient, Device, DeviceEnumerator, DeviceEventCallbacks, DeviceEventRegistration,
    Direction, Role, SampleType, StreamMode, TimingMode, WasapiError, WaveFormat,
};
use windows::core::w;
use windows::Win32::Foundation::{HANDLE, WAIT_OBJECT_0, WAIT_TIMEOUT};
use windows::Win32::Media::Audio::{
    IAudioCaptureClient, IAudioRenderClient, AUDCLNT_BUFFERFLAGS_DATA_DISCONTINUITY,
    AUDCLNT_BUFFERFLAGS_SILENT, AUDCLNT_E_ENGINE_FORMAT_LOCKED,
    AUDCLNT_E_ENGINE_PERIODICITY_LOCKED,
};
use windows::Win32::System::Threading::{
    AvRevertMmThreadCharacteristics, AvSetMmThreadCharacteristicsW, WaitForSingleObject,
};

pub(crate) const WATCHDOG_MS: u32 = 50;

pub(crate) struct ComApartment;

impl ComApartment {
    pub(crate) fn enter() -> Result<Self> {
        wasapi::initialize_mta().ok()?;
        Ok(Self)
    }
}

impl Drop for ComApartment {
    fn drop(&mut self) {
        unsafe { wasapi::deinitialize() };
    }
}

pub(crate) struct ProAudioThread(HANDLE);

impl ProAudioThread {
    pub(crate) fn enter() -> Option<Self> {
        let mut task_index = 0;
        unsafe { AvSetMmThreadCharacteristicsW(w!("Pro Audio"), &mut task_index) }
            .ok()
            .map(Self)
    }
}

impl Drop for ProAudioThread {
    fn drop(&mut self) {
        let _ = unsafe { AvRevertMmThreadCharacteristics(self.0) };
    }
}

/// Keeps the calling thread registered with MMCSS "Pro Audio" until dropped.
pub struct MediaThreadPriority(#[allow(dead_code)] Option<ProAudioThread>);

/// Boosts the calling thread so a busy desktop cannot delay packets that were already captured.
pub fn raise_media_thread_priority() -> MediaThreadPriority {
    MediaThreadPriority(ProAudioThread::enter())
}

pub(crate) fn selected_device(
    enumerator: &DeviceEnumerator,
    device_id: Option<&str>,
) -> Result<Device> {
    let device = match device_id {
        Some(id) => enumerator.get_device(id)?,
        None => enumerator.get_default_device(Direction::Render)?,
    };
    if device.get_direction() != Direction::Render {
        return Err("WASAPI requires a render endpoint".into());
    }
    Ok(device)
}

pub(crate) fn watch_default_render_device(
    enumerator: &DeviceEnumerator,
    changes: Arc<AtomicU32>,
) -> Result<DeviceEventRegistration> {
    let mut callbacks = DeviceEventCallbacks::new();
    callbacks.set_default_device_callback(move |direction, role, _| {
        if direction == Direction::Render && role == Role::Console {
            changes.fetch_add(1, Ordering::Release);
        }
    });
    Ok(enumerator.register_notification_callback(callbacks)?)
}

fn period_ms(frames: u32, rate: u32) -> f64 {
    f64::from(frames) * 1000.0 / f64::from(rate)
}

fn shared_periods(client: &AudioClient, format: &WaveFormat) -> Result<WinPeriodInfo> {
    let periods = client.get_shared_mode_engine_period(format)?;
    let (current_format, current_frames) = client.get_current_shared_mode_engine_period()?;
    let rate = format.get_samplespersec();
    Ok(WinPeriodInfo {
        default_frames: periods.default,
        fundamental_frames: periods.fundamental,
        min_frames: periods.min,
        max_frames: periods.max,
        current_frames,
        default_ms: period_ms(periods.default, rate),
        fundamental_ms: period_ms(periods.fundamental, rate),
        min_ms: period_ms(periods.min, rate),
        max_ms: period_ms(periods.max, rate),
        current_ms: period_ms(current_frames, current_format.get_samplespersec()),
    })
}

pub fn enumerate_render_endpoints() -> Result<Vec<WinEndpointInfo>> {
    let _com = ComApartment::enter()?;
    let enumerator = DeviceEnumerator::new()?;
    let default_id = enumerator
        .get_default_device(Direction::Render)
        .and_then(|device| device.get_id())
        .ok();
    let collection = enumerator.get_device_collection(Direction::Render)?;
    let mut endpoints = Vec::new();
    for index in 0..collection.get_nbr_devices()? {
        let device = collection.get_device_at_index(index)?;
        let device_id = device.get_id()?;
        let client = device.get_iaudioclient()?;
        let format = client.get_mixformat()?;
        let (period, period_error) = match shared_periods(&client, &format) {
            Ok(period) => (Some(period), None),
            Err(error) => (None, Some(error.to_string())),
        };
        endpoints.push(WinEndpointInfo {
            is_default: default_id.as_ref() == Some(&device_id),
            device_id,
            name: device.get_friendlyname()?,
            sample_rate: format.get_samplespersec(),
            channels: format.get_nchannels(),
            bits_per_sample: format.get_bitspersample(),
            is_float: matches!(format.get_subformat(), Ok(SampleType::Float)),
            period,
            period_error,
        });
    }
    Ok(endpoints)
}

pub(crate) fn shared_events(buffer_duration_hns: i64, autoconvert: bool) -> StreamMode {
    StreamMode::EventsShared {
        buffer_duration_hns,
        autoconvert,
    }
}

fn describe_shrink_error(error: &WasapiError) -> String {
    if let WasapiError::Windows(error) = error {
        let name = match error.code() {
            AUDCLNT_E_ENGINE_PERIODICITY_LOCKED => "AUDCLNT_E_ENGINE_PERIODICITY_LOCKED",
            AUDCLNT_E_ENGINE_FORMAT_LOCKED => "AUDCLNT_E_ENGINE_FORMAT_LOCKED",
            _ => return error.to_string(),
        };
        return format!("{name}: {error}");
    }
    error.to_string()
}

pub(crate) fn silent_render(render: &IAudioRenderClient, frames: u32) -> Result<()> {
    if frames != 0 {
        // ReleaseBuffer's SILENT flag lets the engine ignore the buffer contents.
        unsafe {
            render.GetBuffer(frames)?;
            render.ReleaseBuffer(frames, AUDCLNT_BUFFERFLAGS_SILENT.0 as u32)?;
        }
    }
    Ok(())
}

pub(crate) struct RunningStream<'a>(&'a AudioClient);

impl<'a> RunningStream<'a> {
    pub(crate) fn start(client: &'a AudioClient) -> Result<Self> {
        client.start_stream()?;
        Ok(Self(client))
    }
}

impl Drop for RunningStream<'_> {
    fn drop(&mut self) {
        let _ = self.0.stop_stream();
    }
}

pub(crate) struct Keepalive {
    stop: Arc<AtomicBool>,
    worker: Option<JoinHandle<Result<()>>>,
    shrink_error: Option<String>,
}

impl Keepalive {
    pub(crate) fn start(device_id: String, shrink: bool) -> Result<Self> {
        let stop = Arc::new(AtomicBool::new(false));
        let worker_stop = Arc::clone(&stop);
        let (ready_tx, ready_rx) = mpsc::sync_channel(1);
        let worker = thread::Builder::new()
            .name("wasapi-keepalive".into())
            .spawn(move || {
                let _com = ComApartment::enter()?;
                let device = DeviceEnumerator::new()?.get_device(&device_id)?;
                let mut client = device.get_iaudioclient()?;
                let format = client.get_mixformat()?;
                let shrink_result = if shrink {
                    client
                        .get_shared_mode_engine_period(&format)
                        .and_then(|period| {
                            client.initialize_shared_audio_stream(
                                &format,
                                TimingMode::Events,
                                period.min,
                            )
                        })
                } else {
                    Ok(())
                };
                let shrink_error = shrink_result.as_ref().err().map(describe_shrink_error);
                if !shrink || shrink_result.is_err() {
                    if shrink {
                        client = device.get_iaudioclient()?;
                    }
                    client.initialize_client(
                        &format,
                        Direction::Render,
                        shared_events(0, false),
                        None,
                    )?;
                }
                let event = client.set_get_eventhandle()?;
                let render: IAudioRenderClient = unsafe { client.as_iaudioclient().GetService()? };
                let capacity = client.get_buffer_size()?;
                silent_render(&render, capacity)?;
                let _running = RunningStream::start(&client)?;
                ready_tx.send(shrink_error)?;
                let _priority = ProAudioThread::enter();
                while !worker_stop.load(Ordering::Acquire) {
                    wait_event(event.as_handle(), WATCHDOG_MS)?;
                    if !worker_stop.load(Ordering::Acquire) {
                        silent_render(
                            &render,
                            capacity.saturating_sub(client.get_current_padding()?),
                        )?;
                    }
                }
                Ok(())
            })?;
        let mut keepalive = Self {
            stop,
            worker: Some(worker),
            shrink_error: None,
        };
        match ready_rx.recv() {
            Ok(shrink_error) => keepalive.shrink_error = shrink_error,
            Err(error) => {
                keepalive.finish()?;
                return Err(error.into());
            }
        }
        Ok(keepalive)
    }

    fn finish(&mut self) -> Result<()> {
        self.stop.store(true, Ordering::Release);
        if let Some(worker) = self.worker.take() {
            worker
                .join()
                .map_err(|_| "WASAPI keepalive thread panicked")??;
        }
        Ok(())
    }
}

impl Drop for Keepalive {
    fn drop(&mut self) {
        let _ = self.finish();
    }
}

pub fn probe_iaudio_client3_shrink(device_id: Option<&str>) -> Result<PeriodShrinkReport> {
    let _com = ComApartment::enter()?;
    let device = selected_device(&DeviceEnumerator::new()?, device_id)?;
    let device_id = device.get_id()?;
    let client = device.get_iaudioclient()?;
    let format = client.get_mixformat()?;
    let before = shared_periods(&client, &format)?;
    let mut keepalive = Keepalive::start(device_id.clone(), true)?;
    let (after_format, after) = client.get_current_shared_mode_engine_period()?;
    keepalive.finish()?;
    Ok(PeriodShrinkReport {
        device_id,
        requested_min_frames: before.min_frames,
        current_period_before: before.current_frames,
        current_period_after: after,
        current_period_before_ms: before.current_ms,
        current_period_after_ms: period_ms(after, after_format.get_samplespersec()),
        error: keepalive.shrink_error.take(),
    })
}

pub(crate) fn wait_event(handle: HANDLE, timeout_ms: u32) -> Result<bool> {
    match unsafe { WaitForSingleObject(handle, timeout_ms) } {
        WAIT_OBJECT_0 => Ok(true),
        WAIT_TIMEOUT => Ok(false),
        _ => Err(std::io::Error::last_os_error().into()),
    }
}

fn capture_duration(duration_secs: f32) -> Result<Duration> {
    let duration = Duration::try_from_secs_f32(duration_secs)?;
    if duration.is_zero() {
        return Err("capture duration must be positive".into());
    }
    Ok(duration)
}

pub fn probe_endpoint_loopback(
    duration_secs: f32,
    with_silent_keepalive: bool,
    shrink_period: bool,
    device_id: Option<&str>,
) -> Result<CaptureProbeReport> {
    let _com = ComApartment::enter()?;
    let enumerator = DeviceEnumerator::new()?;
    let changes = Arc::new(AtomicU32::new(0));
    let count = Arc::clone(&changes);
    let mut callbacks = DeviceEventCallbacks::new();
    callbacks.set_default_device_callback(move |direction, role, _| {
        if direction == Direction::Render && role == Role::Console {
            count.fetch_add(1, Ordering::Release);
        }
    });
    let _registration = enumerator.register_notification_callback(callbacks)?;
    let mut probe = CaptureProbe::new(capture_duration(duration_secs)?);
    loop {
        let generation = changes.load(Ordering::Acquire);
        let switched = || device_id.is_none() && changes.load(Ordering::Acquire) != generation;
        let result: Result<()> = (|| {
            let device = selected_device(&enumerator, device_id)?;
            let id = device.get_id()?;
            let mut keepalive = with_silent_keepalive
                .then(|| Keepalive::start(id.clone(), shrink_period))
                .transpose()?;
            probe.report.device_id = Some(id);
            if let Some(error) = keepalive
                .as_mut()
                .and_then(|keepalive| keepalive.shrink_error.take())
            {
                probe.report.period_shrink_error = Some(error);
            }
            let mut client = device.get_iaudioclient()?;
            let format = client.get_mixformat()?;
            client.initialize_client(&format, Direction::Capture, shared_events(0, false), None)?;
            probe.capture(&client, &format, switched)?;
            if let Some(keepalive) = &mut keepalive {
                keepalive.finish()?;
            }
            Ok(())
        })();
        if switched()
            && probe
                .deadline
                .is_none_or(|deadline| Instant::now() < deadline)
        {
            continue;
        }
        result?;
        break;
    }
    probe.report.detected_default_device_changes = changes.load(Ordering::Acquire);
    Ok(probe.finish())
}

pub fn probe_process_loopback_exclude_self(duration_secs: f32) -> Result<CaptureProbeReport> {
    let _com = ComApartment::enter()?;
    let mut probe = CaptureProbe::new(capture_duration(duration_secs)?);
    let format = WaveFormat::new(32, 32, SampleType::Float, 48_000, 2, None);
    let mut client = AudioClient::new_application_loopback_client(std::process::id(), false)?;
    client.initialize_client(
        &format,
        Direction::Capture,
        shared_events(200_000, true),
        None,
    )?;
    probe.capture(&client, &format, || false)?;
    Ok(probe.finish())
}

struct CaptureProbe {
    duration: Duration,
    deadline: Option<Instant>,
    report: CaptureProbeReport,
    intervals: IntervalHistogram,
    meter: LevelMeter,
    event_frames: u64,
}

impl CaptureProbe {
    fn new(duration: Duration) -> Self {
        Self {
            duration,
            deadline: None,
            report: CaptureProbeReport::default(),
            intervals: IntervalHistogram::default(),
            meter: LevelMeter::default(),
            event_frames: 0,
        }
    }

    fn capture(
        &mut self,
        client: &AudioClient,
        format: &WaveFormat,
        switched: impl Fn() -> bool,
    ) -> Result<()> {
        let event = client.set_get_eventhandle()?;
        let capture: IAudioCaptureClient = unsafe { client.as_iaudioclient().GetService()? };
        let sample = sample_decoder(format)?;
        let frame_bytes = format.get_blockalign() as usize;
        let channels = format.get_nchannels();
        self.report.sample_rate = format.get_samplespersec();
        self.report.channels = channels;
        let _running = RunningStream::start(client)?;
        let deadline = match self.deadline {
            Some(deadline) => deadline,
            None => {
                let deadline = Instant::now()
                    .checked_add(self.duration)
                    .ok_or("capture duration is too large")?;
                self.deadline = Some(deadline);
                deadline
            }
        };
        let priority = ProAudioThread::enter();
        self.report.mmcss_pro_audio |= priority.is_some();
        let mut previous_event: Option<Instant> = None;
        while !switched() {
            let remaining = deadline.saturating_duration_since(Instant::now());
            if remaining.is_zero() {
                break;
            }
            let wait_ms = remaining
                .as_micros()
                .div_ceil(1000)
                .min(u128::from(WATCHDOG_MS)) as u32;
            let signaled = wait_event(event.as_handle(), wait_ms)?;
            if switched() {
                break;
            }
            let now = Instant::now();
            if signaled {
                if let Some(previous) = previous_event.replace(now) {
                    self.intervals
                        .record_us(now.duration_since(previous).as_micros() as u64);
                }
                self.report.callback_count += 1;
            } else if now < deadline {
                self.report.watchdog_timeouts += 1;
            }
            // Drain on both event and watchdog wakeups. Process loopback uses the
            // same packet API and never queries endpoint-only timing properties.
            let before = self.report.total_frames;
            while unsafe { capture.GetNextPacketSize()? } != 0 {
                let mut data = std::ptr::null_mut();
                let mut frames = 0;
                let mut flags = 0;
                unsafe { capture.GetBuffer(&mut data, &mut frames, &mut flags, None, None)? };
                self.report.packet_count += 1;
                self.report.total_frames += u64::from(frames);
                if flags & AUDCLNT_BUFFERFLAGS_DATA_DISCONTINUITY.0 as u32 != 0 {
                    self.report.discontinuity_count += 1;
                }
                if flags & AUDCLNT_BUFFERFLAGS_SILENT.0 as u32 != 0 {
                    self.report.silent_packets += 1;
                    self.meter
                        .push_silence(u64::from(frames) * u64::from(channels));
                } else if frames != 0 {
                    // GetBuffer owns this memory until the corresponding ReleaseBuffer.
                    let bytes =
                        unsafe { std::slice::from_raw_parts(data, frames as usize * frame_bytes) };
                    for bytes in bytes.chunks_exact(frame_bytes / usize::from(channels)) {
                        self.meter.push(sample(bytes));
                    }
                }
                unsafe { capture.ReleaseBuffer(frames)? };
            }
            if signaled {
                self.event_frames += self.report.total_frames - before;
            }
        }
        Ok(())
    }

    fn finish(mut self) -> CaptureProbeReport {
        self.report.callback_intervals = self.intervals.summary();
        self.report.mean_frames_per_callback =
            self.event_frames as f64 / self.report.callback_count.max(1) as f64;
        (self.report.rms_dbfs, self.report.peak_dbfs) = self.meter.dbfs();
        self.report
    }
}

pub(crate) fn sample_decoder(format: &WaveFormat) -> Result<fn(&[u8]) -> f32> {
    let channels = u32::from(format.get_nchannels());
    let bits = format.get_bitspersample();
    if channels == 0 || format.get_blockalign() != channels * u32::from(bits / 8) {
        return Err("invalid WASAPI mix format block alignment".into());
    }
    Ok(match (format.get_subformat()?, bits) {
        (SampleType::Float, 32) => |s| f32::from_le_bytes(s.try_into().unwrap()),
        (SampleType::Float, 64) => |s| f64::from_le_bytes(s.try_into().unwrap()) as f32,
        (SampleType::Int, 8) => |s| (f32::from(s[0]) - 128.0) / 128.0,
        (SampleType::Int, 16) => {
            |s| f32::from(i16::from_le_bytes(s.try_into().unwrap())) / 32_768.0
        }
        (SampleType::Int, 24) => {
            |s| i32::from_le_bytes([0, s[0], s[1], s[2]]) as f32 / 2_147_483_648.0
        }
        (SampleType::Int, 32) => {
            |s| i32::from_le_bytes(s.try_into().unwrap()) as f32 / 2_147_483_648.0
        }
        _ => return Err(format!("unsupported WASAPI mix format ({bits} bits)").into()),
    })
}
