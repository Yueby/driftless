use super::AndroidAudioProbeReport;
use ndk::audio::{
    AudioCallbackResult, AudioContentType, AudioDirection, AudioError, AudioFormat,
    AudioPerformanceMode, AudioSharingMode, AudioStream, AudioStreamBuilder, AudioStreamState,
    AudioUsage, Clockid,
};
use std::sync::atomic::{AtomicI32, Ordering};
use std::sync::Arc;
use std::thread;
use std::time::{Duration, Instant};

pub fn probe_aaudio_output(
    try_exclusive: bool,
    duration_ms: u32,
) -> Result<AndroidAudioProbeReport, String> {
    let requested = if try_exclusive {
        AudioSharingMode::Exclusive
    } else {
        AudioSharingMode::Shared
    };
    let callback_error = Arc::new(AtomicI32::new(0));
    let error_slot = Arc::clone(&callback_error);
    let stream = AudioStreamBuilder::new()
        .map_err(audio_error)?
        .direction(AudioDirection::Output)
        .performance_mode(AudioPerformanceMode::LowLatency)
        .sharing_mode(requested)
        .format(AudioFormat::PCM_Float)
        .channel_count(2)
        .usage(AudioUsage::Media)
        .content_type(AudioContentType::Music)
        .data_callback(Box::new(|stream, data, frames| {
            if frames <= 0 {
                return AudioCallbackResult::Continue;
            }
            let sample_bytes = match stream.format() {
                AudioFormat::PCM_Float => 4,
                AudioFormat::PCM_I16 => 2,
                _ => return AudioCallbackResult::Stop,
            };
            // AAudio supplies a writable interleaved buffer for these frames.
            let bytes = frames as usize * stream.channel_count() as usize * sample_bytes;
            unsafe { std::ptr::write_bytes(data.cast::<u8>(), 0, bytes) };
            AudioCallbackResult::Continue
        }))
        .error_callback(Box::new(move |_, error| {
            error_slot.store(i32::from(error), Ordering::Relaxed);
        }))
        .open_stream()
        .map_err(audio_error)?;
    let frames_per_burst = stream.frames_per_burst();
    let buffer_error = set_buffer_size_frames(&stream, frames_per_burst.saturating_mul(2)).err();
    stream.request_start().map_err(audio_error)?;
    thread::sleep(Duration::from_millis(duration_ms.into()));
    let mut report = AndroidAudioProbeReport {
        sample_rate: stream.sample_rate(),
        channel_count: stream.channel_count(),
        format: format!("{:?}", stream.format()),
        requested_sharing_mode: format!("{requested:?}"),
        actual_sharing_mode: format!("{:?}", stream.sharing_mode()),
        performance_mode: format!("{:?}", stream.performance_mode()),
        // ndk::audio 0.9 has no stable stream-level MMAP query.
        mmap_used: None,
        frames_per_burst,
        buffer_size_in_frames: stream.buffer_size_in_frames(),
        buffer_capacity_in_frames: stream.buffer_capacity_in_frames(),
        device_id: stream.device_id(),
        estimated_output_latency_ms: estimate_output_latency_us(&stream)
            .map(|us| us as f64 / 1000.0),
        error: None,
    };
    let stop_result = stop_stream(&stream);
    drop(stream);
    let callback_error = callback_error.load(Ordering::Relaxed);
    report.error = (callback_error != 0)
        .then(|| AudioError::from(callback_error))
        .or(stop_result.err())
        .or(buffer_error)
        .map(audio_error);
    Ok(report)
}

pub(crate) fn set_buffer_size_frames(
    stream: &AudioStream,
    requested: i32,
) -> Result<i32, AudioError> {
    stream
        .set_buffer_size_in_frames(requested)
        .or_else(|error| {
            let code = i32::from(error);
            // AAudio returns the actual frame count on success. ndk 0.9 treats it as an error.
            if code >= 0 {
                Ok(code)
            } else {
                Err(error)
            }
        })
}

pub(crate) fn audio_error(error: AudioError) -> String {
    format!("{error:?} ({})", i32::from(error))
}

pub(crate) fn stop_stream(stream: &AudioStream) -> Result<(), AudioError> {
    stream.request_stop()?;
    let deadline = Instant::now() + Duration::from_millis(250);
    let mut state = stream.state();
    while matches!(
        state,
        AudioStreamState::Starting | AudioStreamState::Started | AudioStreamState::Stopping
    ) {
        let remaining = deadline.saturating_duration_since(Instant::now());
        if remaining.is_zero() {
            return Err(AudioError::Timeout);
        }
        state = stream.wait_for_state_change(state, remaining.as_nanos() as i64)?;
    }
    Ok(())
}

pub(crate) fn estimate_output_latency_us(stream: &AudioStream) -> Option<u64> {
    let timestamp = stream.timestamp(Clockid::Monotonic).ok()?;
    let written = stream.frames_written();
    let mut now = libc::timespec {
        tv_sec: 0,
        tv_nsec: 0,
    };
    if unsafe { libc::clock_gettime(libc::CLOCK_MONOTONIC, &mut now) } != 0
        || stream.sample_rate() <= 0
    {
        return None;
    }
    let queued_frames = written - timestamp.frame_position;
    let queued_us = queued_frames as f64 * 1_000_000.0 / f64::from(stream.sample_rate());
    let elapsed_us =
        (now.tv_sec * 1_000_000_000 + now.tv_nsec - timestamp.time_nanoseconds) as f64 / 1_000.0;
    Some((queued_us - elapsed_us).max(0.0) as u64)
}
