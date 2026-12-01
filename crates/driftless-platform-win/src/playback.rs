use super::Result;
use crate::wasapi_probe::{
    selected_device, shared_events, silent_render, wait_event, watch_default_render_device,
    ComApartment, ProAudioThread, RunningStream, WATCHDOG_MS,
};
use driftless_core::{dsp::OutputSafety, pcm::compute_rms_peak_dbfs};
use rtrb::{Consumer, Producer, RingBuffer};
use std::sync::atomic::{AtomicBool, AtomicU32, AtomicU64, Ordering};
use std::sync::{mpsc, Arc};
use std::thread::{self, JoinHandle};
use wasapi::{DeviceEnumerator, Direction, SampleType, WaveFormat};
use windows::Win32::Media::Audio::IAudioRenderClient;

const CHANNELS: usize = 2;

#[derive(Clone, Copy)]
pub struct WinPlaybackInfo {
    pub sample_rate: u32,
    pub frames_per_burst: u32,
}

#[derive(Default)]
pub struct WinPlaybackMetrics {
    playing: AtomicBool,
    underruns: AtomicU64,
    output_latency_us: AtomicU64,
    rms_dbfs: AtomicU32,
    peak_dbfs: AtomicU32,
}

impl WinPlaybackMetrics {
    pub fn set_stream_playing(&self, playing: bool) {
        self.playing.store(playing, Ordering::Release);
    }

    pub fn underruns(&self) -> u64 {
        self.underruns.load(Ordering::Relaxed)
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
}

pub struct WinPlaybackStream {
    info: WinPlaybackInfo,
    stop: Arc<AtomicBool>,
    worker: Option<JoinHandle<Result<()>>>,
}

impl WinPlaybackStream {
    pub fn open(
        device_id: Option<&str>,
        ring_capacity_frames: usize,
    ) -> Result<(Self, Producer<f32>, Arc<WinPlaybackMetrics>)> {
        let stop = Arc::new(AtomicBool::new(false));
        let metrics = Arc::new(WinPlaybackMetrics::default());
        metrics
            .rms_dbfs
            .store((-120.0_f32).to_bits(), Ordering::Relaxed);
        metrics
            .peak_dbfs
            .store((-120.0_f32).to_bits(), Ordering::Relaxed);
        let worker_stop = Arc::clone(&stop);
        let worker_metrics = Arc::clone(&metrics);
        let device_id = device_id.map(str::to_owned);
        let (ready, opened) = mpsc::sync_channel(1);
        let worker = thread::Builder::new()
            .name("wasapi-render".into())
            .spawn(move || {
                render(
                    device_id.as_deref(),
                    ring_capacity_frames,
                    &worker_stop,
                    &worker_metrics,
                    ready,
                )
            })?;
        match opened.recv() {
            Ok((info, producer)) => Ok((
                Self {
                    info,
                    stop,
                    worker: Some(worker),
                },
                producer,
                metrics,
            )),
            Err(error) => {
                worker
                    .join()
                    .map_err(|_| "WASAPI render thread panicked")??;
                Err(error.into())
            }
        }
    }

    pub fn info(&self) -> WinPlaybackInfo {
        self.info
    }

    // The receiver reopens the sink and resets its ASRC when the output format can change.
    pub fn is_disconnected(&self) -> bool {
        self.worker.as_ref().is_some_and(JoinHandle::is_finished)
    }
}

impl Drop for WinPlaybackStream {
    fn drop(&mut self) {
        self.stop.store(true, Ordering::Release);
        if let Some(worker) = self.worker.take() {
            let _ = worker.join();
        }
    }
}

fn render(
    device_id: Option<&str>,
    ring_capacity_frames: usize,
    stop: &AtomicBool,
    metrics: &WinPlaybackMetrics,
    ready: mpsc::SyncSender<(WinPlaybackInfo, Producer<f32>)>,
) -> Result<()> {
    let _com = ComApartment::enter()?;
    let enumerator = DeviceEnumerator::new()?;
    let changes = Arc::new(AtomicU32::new(0));
    let _registration = if device_id.is_none() {
        Some(watch_default_render_device(
            &enumerator,
            Arc::clone(&changes),
        )?)
    } else {
        None
    };
    let generation = changes.load(Ordering::Acquire);
    let device = selected_device(&enumerator, device_id)?;
    let mut client = device.get_iaudioclient()?;
    let format = client.get_mixformat()?;
    let mix = MixFormat::new(&format)?;
    let sample_rate = format.get_samplespersec();
    if sample_rate == 0 {
        return Err("WASAPI returned an invalid output sample rate".into());
    }
    client.initialize_client(&format, Direction::Render, shared_events(0, false), None)?;
    let event = client.set_get_eventhandle()?;
    let render: IAudioRenderClient = unsafe { client.as_iaudioclient().GetService()? };
    let buffer_frames = client.get_buffer_size()?;
    if buffer_frames == 0 {
        return Err("WASAPI returned an empty output buffer".into());
    }
    let (period, _) = client.get_device_period()?;
    let period_frames = (period.max(0) as u64 * u64::from(sample_rate)).div_ceil(10_000_000);
    let frames_per_burst = period_frames.clamp(1, u64::from(buffer_frames)) as u32;
    let ring_samples = ring_capacity_frames
        .max(frames_per_burst as usize * 8)
        .checked_mul(CHANNELS)
        .filter(|&samples| std::alloc::Layout::array::<f32>(samples).is_ok())
        .ok_or("WASAPI ring capacity is too large")?;
    let (producer, mut consumer) = RingBuffer::new(ring_samples);
    let mut stereo = vec![0.0; buffer_frames as usize * CHANNELS];
    let mut output = vec![0; buffer_frames as usize * mix.frame_bytes];
    let mut safety = OutputSafety::new(sample_rate, OutputSafety::DEFAULT_FADE_MS);
    let latency_us = client.get_stream_latency()?.max(0) as u64 / 10;
    metrics
        .output_latency_us
        .store(latency_us, Ordering::Relaxed);
    silent_render(&render, buffer_frames)?;
    let _priority = ProAudioThread::enter();
    let _running = RunningStream::start(&client)?;
    ready
        .send((
            WinPlaybackInfo {
                sample_rate,
                frames_per_burst,
            },
            producer,
        ))
        .map_err(|_| "WASAPI render startup receiver was dropped")?;

    let stopping = || stop.load(Ordering::Acquire) || changes.load(Ordering::Acquire) != generation;
    while !stopping() {
        let signaled = wait_event(event.as_handle(), WATCHDOG_MS)?;
        if stopping() {
            break;
        }
        let frames = buffer_frames.saturating_sub(client.get_current_padding()?);
        if frames == 0 || !signaled {
            continue;
        }
        let stereo = &mut stereo[..frames as usize * CHANNELS];
        fill_stereo(stereo, &mut consumer, &mut safety, metrics);
        let output = &mut output[..frames as usize * mix.frame_bytes];
        mix.encode(stereo, output);
        // The endpoint owns a writable buffer until ReleaseBuffer. Copy initialized bytes into it.
        unsafe {
            let destination = render.GetBuffer(frames)?;
            destination.copy_from_nonoverlapping(output.as_ptr(), output.len());
            render.ReleaseBuffer(frames, 0)?;
        }
    }
    Ok(())
}

fn fill_stereo(
    stereo: &mut [f32],
    consumer: &mut Consumer<f32>,
    safety: &mut OutputSafety,
    metrics: &WinPlaybackMetrics,
) {
    let playing = metrics.playing.load(Ordering::Acquire);
    let available = if playing {
        (consumer.slots() & !1).min(stereo.len())
    } else {
        0
    };
    if available != 0 {
        let chunk = consumer
            .read_chunk(available)
            .expect("producer can only add samples");
        let (first, second) = chunk.as_slices();
        stereo[..first.len()].copy_from_slice(first);
        stereo[first.len()..available].copy_from_slice(second);
        chunk.commit_all();
    }
    if playing && available < stereo.len() {
        metrics.underruns.fetch_add(1, Ordering::Relaxed);
    }
    if available != 0 {
        safety.begin_fade_in();
    }
    let (rms, peak) = match available {
        0 => safety.process_interleaved(stereo, false),
        n if n == stereo.len() => safety.process_interleaved(stereo, true),
        n => {
            let (audio, tail) = stereo.split_at_mut(n);
            safety.process_interleaved(audio, true);
            safety.process_interleaved(tail, false);
            compute_rms_peak_dbfs(stereo)
        }
    };
    metrics.rms_dbfs.store(rms.to_bits(), Ordering::Relaxed);
    metrics.peak_dbfs.store(peak.to_bits(), Ordering::Relaxed);
}

struct MixFormat {
    channels: usize,
    frame_bytes: usize,
    sample_bytes: usize,
    silence_byte: u8,
    write_sample: fn(f32, &mut [u8], u16),
    valid_bits: u16,
}

impl MixFormat {
    fn new(format: &WaveFormat) -> Result<Self> {
        let channels = usize::from(format.get_nchannels());
        let frame_bytes = format.get_blockalign() as usize;
        let bits = format.get_bitspersample();
        let sample_bytes = usize::from(bits / 8);
        let valid_bits = format.get_validbitspersample();
        if channels == 0
            || frame_bytes != channels * sample_bytes
            || !(1..=bits).contains(&valid_bits)
        {
            return Err("invalid WASAPI mix format".into());
        }
        let subformat = format.get_subformat()?;
        let write_sample: fn(f32, &mut [u8], u16) = match (subformat, bits) {
            (SampleType::Float, 32) => |sample, out, _| out.copy_from_slice(&sample.to_le_bytes()),
            (SampleType::Float, 64) => {
                |sample, out, _| out.copy_from_slice(&f64::from(sample).to_le_bytes())
            }
            (SampleType::Int, 8 | 16 | 24 | 32) => write_pcm,
            _ => return Err(format!("unsupported WASAPI mix format ({bits} bits)").into()),
        };
        let silence_byte = if matches!(subformat, SampleType::Int) && bits == 8 {
            128
        } else {
            0
        };
        Ok(Self {
            channels,
            frame_bytes,
            sample_bytes,
            silence_byte,
            write_sample,
            valid_bits,
        })
    }

    fn encode(&self, stereo: &[f32], output: &mut [u8]) {
        // Map stereo to the first pair (front left/right on standard speaker layouts).
        for (samples, frame) in stereo
            .chunks_exact(CHANNELS)
            .zip(output.chunks_exact_mut(self.frame_bytes))
        {
            let (left, rest) = frame.split_at_mut(self.sample_bytes);
            if self.channels == 1 {
                (self.write_sample)((samples[0] + samples[1]) * 0.5, left, self.valid_bits);
            } else {
                let (right, extra) = rest.split_at_mut(self.sample_bytes);
                (self.write_sample)(samples[0], left, self.valid_bits);
                (self.write_sample)(samples[1], right, self.valid_bits);
                extra.fill(self.silence_byte);
            }
        }
    }
}

fn write_pcm(sample: f32, out: &mut [u8], valid_bits: u16) {
    let scale = 1_i64 << (valid_bits - 1);
    let value = ((f64::from(sample) * scale as f64).round() as i64).clamp(-scale, scale - 1);
    let value = value << (out.len() * 8 - usize::from(valid_bits));
    if out.len() == 1 {
        out[0] = (value + 128) as u8;
    } else {
        out.copy_from_slice(&value.to_le_bytes()[..out.len()]);
    }
}
