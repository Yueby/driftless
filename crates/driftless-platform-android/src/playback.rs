use super::{AndroidPlaybackInfo, AndroidPlaybackMetrics};
use crate::aaudio::{audio_error, estimate_output_latency_us, set_buffer_size_frames, stop_stream};
use driftless_core::{dsp::OutputSafety, pcm::compute_rms_peak_dbfs};
use ndk::audio::{
    AudioCallbackResult, AudioContentType, AudioDirection, AudioFormat, AudioPerformanceMode,
    AudioSharingMode, AudioStream, AudioStreamBuilder, AudioUsage,
};
use std::sync::atomic::Ordering;
use std::sync::Arc;

const CHANNELS: usize = 2;

pub struct AndroidPlaybackStream {
    stream: Option<AudioStream>,
    info: AndroidPlaybackInfo,
    metrics: Arc<AndroidPlaybackMetrics>,
}

impl AndroidPlaybackStream {
    pub fn open(
        try_exclusive: bool,
        ring_capacity_frames: usize,
    ) -> Result<(Self, rtrb::Producer<f32>, Arc<AndroidPlaybackMetrics>), String> {
        let capacity = ring_capacity_frames
            .max(512)
            .checked_mul(CHANNELS)
            .filter(|&samples| std::alloc::Layout::array::<f32>(samples).is_ok())
            .ok_or("AAudio ring capacity is too large")?;
        let (producer, mut consumer) = rtrb::RingBuffer::<f32>::new(capacity);
        let metrics = Arc::new(AndroidPlaybackMetrics::default());
        let data_metrics = Arc::clone(&metrics);
        let error_metrics = Arc::clone(&metrics);
        let requested_sharing_mode = if try_exclusive {
            AudioSharingMode::Exclusive
        } else {
            AudioSharingMode::Shared
        };
        let mut safety = None;
        let stream = AudioStreamBuilder::new()
            .map_err(audio_error)?
            .direction(AudioDirection::Output)
            .performance_mode(AudioPerformanceMode::LowLatency)
            .format(AudioFormat::PCM_Float)
            .channel_count(CHANNELS as i32)
            .usage(AudioUsage::Media)
            .content_type(AudioContentType::Music)
            .sharing_mode(requested_sharing_mode)
            .data_callback(Box::new(move |stream, data, frames| {
                if frames <= 0 {
                    return AudioCallbackResult::Continue;
                }
                let safety = safety.get_or_insert_with(|| {
                    OutputSafety::new(stream.sample_rate() as u32, OutputSafety::DEFAULT_FADE_MS)
                });
                let needed = frames as usize * CHANNELS;
                let playing = data_metrics.is_stream_playing();
                let available = if playing {
                    (consumer.slots() & !1).min(needed)
                } else {
                    0
                };

                let output = data.cast::<f32>();
                // AAudio supplies writable storage for `needed` float samples.
                // Initialize the samples before borrowing them for the output DSP.
                if available != 0 {
                    let chunk = consumer
                        .read_chunk(available)
                        .expect("the producer can only add samples");
                    let (first, second) = chunk.as_slices();
                    unsafe {
                        output.copy_from_nonoverlapping(first.as_ptr(), first.len());
                        output
                            .add(first.len())
                            .copy_from_nonoverlapping(second.as_ptr(), second.len());
                    }
                    chunk.commit_all();
                    safety.begin_fade_in();
                }
                unsafe { output.add(available).write_bytes(0, needed - available) };
                let output = unsafe { std::slice::from_raw_parts_mut(output, needed) };

                if playing && available < needed {
                    data_metrics.underruns.fetch_add(1, Ordering::Relaxed);
                }
                let (rms, peak) = match available {
                    0 => safety.process_interleaved(output, false),
                    n if n == needed => safety.process_interleaved(output, true),
                    n => {
                        // Keep the queued frames and fade from the last one into the missing tail.
                        let (audio, tail) = output.split_at_mut(n);
                        safety.process_interleaved(audio, true);
                        safety.process_interleaved(tail, false);
                        compute_rms_peak_dbfs(output)
                    }
                };
                data_metrics
                    .rms_dbfs
                    .store(rms.to_bits(), Ordering::Relaxed);
                data_metrics
                    .peak_dbfs
                    .store(peak.to_bits(), Ordering::Relaxed);
                data_metrics
                    .frames_played
                    .fetch_add(frames as u64, Ordering::Relaxed);
                let count = data_metrics.callback_count.fetch_add(1, Ordering::Relaxed);
                if count % 16 == 15 {
                    if let Some(latency) = estimate_output_latency_us(stream) {
                        data_metrics
                            .output_latency_us
                            .store(latency, Ordering::Relaxed);
                    }
                }
                AudioCallbackResult::Continue
            }))
            .error_callback(Box::new(move |_, error| {
                error_metrics
                    .disconnected_error
                    .store(i32::from(error), Ordering::Release);
            }))
            .open_stream()
            .map_err(audio_error)?;

        if stream.channel_count() != CHANNELS as i32 || stream.format() != AudioFormat::PCM_Float {
            return Err("AAudio did not open a stereo float output stream".into());
        }
        let sample_rate = stream.sample_rate();
        let frames_per_burst = stream.frames_per_burst();
        let _ = set_buffer_size_frames(&stream, frames_per_burst.saturating_mul(2));
        let info = AndroidPlaybackInfo {
            sample_rate: sample_rate as u32,
            channel_count: CHANNELS as u16,
            frames_per_burst: frames_per_burst as u32,
            buffer_size_in_frames: stream.buffer_size_in_frames() as u32,
            buffer_capacity_in_frames: stream.buffer_capacity_in_frames() as u32,
            actual_sharing_mode: format!("{:?}", stream.sharing_mode()),
            performance_mode: format!("{:?}", stream.performance_mode()),
            device_id: stream.device_id(),
        };
        stream.request_start().map_err(audio_error)?;
        let playback = Self {
            stream: Some(stream),
            info,
            metrics: Arc::clone(&metrics),
        };
        Ok((playback, producer, metrics))
    }

    pub fn info(&self) -> &AndroidPlaybackInfo {
        &self.info
    }

    pub fn is_disconnected(&self) -> bool {
        self.metrics.disconnected_error().is_some()
    }

    pub fn stop(mut self) -> Result<(), String> {
        self.finish()
    }

    fn finish(&mut self) -> Result<(), String> {
        if let Some(stream) = self.stream.take() {
            self.metrics.set_stream_playing(false);
            stop_stream(&stream).map_err(audio_error)?;
        }
        Ok(())
    }
}

impl Drop for AndroidPlaybackStream {
    fn drop(&mut self) {
        let _ = self.finish();
    }
}
