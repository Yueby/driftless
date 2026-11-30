use serde::{Deserialize, Serialize};

use crate::pcm::{sanitize, unpack_wire_to_f32};
use crate::protocol::{flags, AudioFormat, MediaHeader, MediaTransport, MAX_SAFE_UDP_PAYLOAD};
use crate::stats::{JitterReport, JitterStatsTracker};

#[derive(Clone, Copy, Debug, Deserialize, Serialize, PartialEq, Eq)]
pub enum BufferProfile {
    Usb,
    LowLatency,
    Balanced,
    Safe,
}

impl BufferProfile {
    pub const fn target_ms(self) -> f64 {
        match self {
            Self::Usb => 8.0,
            Self::LowLatency => 16.0,
            Self::Balanced => 24.0,
            Self::Safe => 40.0,
        }
    }

    /// Returns the nearest profile. Ties favor the larger buffer.
    pub fn from_ms(ms: f64) -> Self {
        match ms {
            ms if ms < 12.0 => Self::Usb,
            ms if ms < 20.0 => Self::LowLatency,
            ms if ms < 32.0 => Self::Balanced,
            _ => Self::Safe,
        }
    }
}

const SLOT_COUNT: usize = 256;
const SLOT_SAMPLES: usize = MAX_SAFE_UDP_PAYLOAD / 2;
const PLC_HISTORY_FRAMES: usize = 192;
const PLC_CHANNELS: usize = 2;
const STARVATION_SECS: f64 = 0.006;
const TRIM_FADE_DIVISOR: usize = 200; // Five milliseconds at the source rate.

struct Slot {
    seq: Option<u32>,
    samples: [f32; SLOT_SAMPLES],
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum PushResult {
    Accepted,
    Duplicate,
    TooOld,
    WrongFormatGeneration,
    InvalidPayload,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum PopResult {
    Buffering,
    Playing,
    /// The queue could not fill the request. The unwritten tail is zeroed.
    Underrun,
}

pub struct JitterBuffer {
    format: AudioFormat,
    format_gen: u16,
    slots: Vec<Slot>,
    read_seq: Option<u32>,
    read_offset: usize,
    can_prepend: bool,
    buffering: bool,
    buffered_frames: usize,
    target_buffer_frames: usize,
    last_frame: [f32; SLOT_SAMPLES],
    plc_history: [f32; PLC_HISTORY_FRAMES * PLC_CHANNELS],
    plc_history_frames: usize,
    plc_write_frame: usize,
    underruns: u64,
    concealments: u64,
    concealment_wait_secs: Option<f64>,
    concealed_starvations: u64,
    starvation_wait_secs: Option<f64>,
    starvations: u64,
    overruns: u64,
    hard_drops: u64,
    pending_trim: Option<usize>,
    trim_fade_from: [f32; SLOT_SAMPLES],
    trim_fade_remaining: usize,
    concealed_packets: u64,
    redundancy_recovered: u64,
    stats: JitterStatsTracker,
}

impl JitterBuffer {
    pub fn new(format: AudioFormat, format_gen: u16, target_buffer_ms: f64) -> Self {
        let mut buffer = Self {
            format,
            format_gen,
            slots: (0..SLOT_COUNT)
                .map(|_| Slot {
                    seq: None,
                    samples: [0.0; SLOT_SAMPLES],
                })
                .collect(),
            read_seq: None,
            read_offset: 0,
            can_prepend: true,
            buffering: true,
            buffered_frames: 0,
            target_buffer_frames: 0,
            last_frame: [0.0; SLOT_SAMPLES],
            plc_history: [0.0; PLC_HISTORY_FRAMES * PLC_CHANNELS],
            plc_history_frames: 0,
            plc_write_frame: 0,
            underruns: 0,
            concealments: 0,
            concealment_wait_secs: None,
            concealed_starvations: 0,
            starvation_wait_secs: None,
            starvations: 0,
            overruns: 0,
            hard_drops: 0,
            pending_trim: None,
            trim_fade_from: [0.0; SLOT_SAMPLES],
            trim_fade_remaining: 0,
            concealed_packets: 0,
            redundancy_recovered: 0,
            stats: JitterStatsTracker::bounded(SLOT_COUNT),
        };
        buffer.set_target_buffer_ms(target_buffer_ms);
        buffer
    }

    pub fn reset(&mut self, format: AudioFormat, format_gen: u16, target_buffer_ms: f64) {
        self.format = format;
        self.format_gen = format_gen;
        self.slots.iter_mut().for_each(|slot| slot.seq = None);
        self.read_seq = None;
        self.read_offset = 0;
        self.can_prepend = true;
        self.buffering = true;
        self.buffered_frames = 0;
        self.set_target_buffer_ms(target_buffer_ms);
        self.clear_plc_history();
        self.underruns = 0;
        self.concealments = 0;
        self.concealment_wait_secs = None;
        self.concealed_starvations = 0;
        self.starvation_wait_secs = None;
        self.starvations = 0;
        self.overruns = 0;
        self.hard_drops = 0;
        self.pending_trim = None;
        self.trim_fade_remaining = 0;
        self.concealed_packets = 0;
        self.redundancy_recovered = 0;
        self.stats.reset();
    }

    pub fn set_target_buffer_ms(&mut self, target_buffer_ms: f64) {
        let frames = (valid_target_ms(target_buffer_ms) * f64::from(self.format.sample_rate)
            / 1_000.0)
            .ceil();
        let capacity = (usize::from(self.format.frames_per_packet) * SLOT_COUNT).max(1);
        self.target_buffer_frames = (frames as usize).clamp(1, capacity);
    }

    pub fn push_packet(
        &mut self,
        header: &MediaHeader,
        payload: &[u8],
        arrival_us: u64,
    ) -> PushResult {
        if header.format_gen != self.format_gen {
            return PushResult::WrongFormatGeneration;
        }
        let packet_frames = usize::from(self.format.frames_per_packet);
        let bytes = self.format.payload_bytes();
        let silence = header.flags & flags::SILENCE != 0;
        if self.format.sample_rate == 0
            || bytes == 0
            || bytes > MAX_SAFE_UDP_PAYLOAD
            || payload.len() != usize::from(header.payload_len)
            || payload.len() != if silence { 0 } else { bytes }
        {
            return PushResult::InvalidPayload;
        }

        let seq = header.seq;
        let index = slot_index(seq);
        let read_seq = *self.read_seq.get_or_insert(seq);
        let distance = seq.wrapping_sub(read_seq) as i32;
        if distance < 0 {
            if !self.can_prepend
                || distance.unsigned_abs() as usize >= SLOT_COUNT
                || self
                    .slots
                    .iter()
                    .filter_map(|slot| slot.seq)
                    .any(|queued| queued.wrapping_sub(seq) as usize >= SLOT_COUNT)
            {
                return PushResult::TooOld;
            }
            self.read_seq = Some(seq);
        }
        if self.slots[index].seq == Some(seq) {
            return PushResult::Duplicate;
        }
        if distance == 0 && self.read_offset != 0 {
            return PushResult::TooOld;
        }
        if distance >= SLOT_COUNT as i32 {
            self.discard_oldest(read_seq, distance as usize - SLOT_COUNT + 1);
            self.trim_fade_remaining = 0;
            if self.buffered_frames == 0 {
                self.read_seq = Some(seq);
            }
        }

        let sample_count = bytes / self.format.sample_format.bytes_per_sample();
        let slot = &mut self.slots[index];
        let samples = &mut slot.samples[..sample_count];
        if silence {
            samples.fill(0.0);
        } else {
            unpack_wire_to_f32(self.format.sample_format, payload, samples);
        }
        slot.seq = Some(seq);
        self.buffered_frames += packet_frames;
        self.starvation_wait_secs = None;
        self.concealment_wait_secs = None;
        if header.flags & flags::DUPLICATE != 0 {
            self.redundancy_recovered += 1;
        }
        self.stats.record(seq, header.tx_timestamp_us, arrival_us);
        PushResult::Accepted
    }

    fn discard_oldest(&mut self, read_seq: u32, advance: usize) {
        let packet_frames = usize::from(self.format.frames_per_packet);
        for offset in 0..advance.min(SLOT_COUNT) {
            let slot = &mut self.slots[slot_index(read_seq.wrapping_add(offset as u32))];
            if slot.seq.take().is_some() {
                let consumed = if offset == 0 { self.read_offset } else { 0 };
                self.buffered_frames -= packet_frames - consumed;
            }
        }
        self.read_seq = Some(read_seq.wrapping_add(advance as u32));
        self.read_offset = 0;
        self.can_prepend = false;
        self.clear_plc_history();
        self.overruns += 1;
    }

    fn trim_oldest(&mut self, keep_frames: usize) {
        let seq = self.read_seq.unwrap();
        let packet_frames = usize::from(self.format.frames_per_packet);
        let mut removable = self.buffered_frames.saturating_sub(keep_frames);
        if removable < packet_frames {
            return;
        }
        let mut advance = 0;
        for offset in 0..SLOT_COUNT {
            let candidate = seq.wrapping_add(offset as u32);
            if self.slots[slot_index(candidate)].seq == Some(candidate) {
                if removable < packet_frames {
                    break;
                }
                removable -= packet_frames;
                advance = offset + 1;
            }
        }
        // A hole immediately after the splice would spend the reserve on PLC.
        let contiguous_packets = (advance..SLOT_COUNT)
            .take_while(|&offset| {
                let candidate = seq.wrapping_add(offset as u32);
                self.slots[slot_index(candidate)].seq == Some(candidate)
            })
            .count();
        if advance == 0 || contiguous_packets * packet_frames < keep_frames {
            return;
        }
        let channels = usize::from(self.format.channels);
        let start = (self.plc_write_frame + PLC_HISTORY_FRAMES - 1) % PLC_HISTORY_FRAMES;
        let fade_from = &mut self.trim_fade_from[..channels];
        if self.plc_history_frames == 0 {
            fade_from.fill(0.0);
        } else if channels <= PLC_CHANNELS {
            fade_from.copy_from_slice(&self.plc_history[start * PLC_CHANNELS..][..channels]);
        } else {
            fade_from.copy_from_slice(&self.last_frame[..channels]);
        }
        self.trim_fade_remaining = (self.format.sample_rate as usize).div_ceil(TRIM_FADE_DIVISOR);
        self.discard_oldest(seq, advance);
        self.hard_drops += 1;
    }

    pub fn pop_frames(&mut self, out_interleaved: &mut [f32]) -> PopResult {
        out_interleaved.fill(0.0);
        if self.buffering {
            if self.buffered_frames < self.target_buffer_frames {
                return PopResult::Buffering;
            }
            self.buffering = false;
            self.can_prepend = false;
        }

        let channels = usize::from(self.format.channels);
        let packet_frames = usize::from(self.format.frames_per_packet);
        let mut written = 0;
        while self.buffered_frames != 0 && out_interleaved.len() - written >= channels {
            if self.read_offset == 0 {
                if let Some(keep_frames) = self.pending_trim.take() {
                    self.trim_oldest(keep_frames);
                }
            }
            let seq = self.read_seq.unwrap();
            let slot = &self.slots[slot_index(seq)];
            let present = slot.seq == Some(seq);
            let frames = (packet_frames - self.read_offset)
                .min((out_interleaved.len() - written) / channels);
            let count = frames * channels;
            let out = &mut out_interleaved[written..written + count];
            if present {
                let start = self.read_offset * channels;
                out.copy_from_slice(&slot.samples[start..start + count]);
                self.record_plc_history(out, channels);
                self.buffered_frames -= frames;
            } else {
                if self.read_offset == 0 {
                    self.concealed_packets += 1;
                }
                self.conceal_frames(out, channels, packet_frames);
            }
            if self.trim_fade_remaining != 0 {
                let fade_frames = (self.format.sample_rate as usize).div_ceil(TRIM_FADE_DIVISOR);
                for frame in out
                    .chunks_exact_mut(channels)
                    .take(self.trim_fade_remaining)
                {
                    let gain = 1.0 - self.trim_fade_remaining as f32 / fade_frames as f32;
                    for (sample, &previous) in frame.iter_mut().zip(&self.trim_fade_from) {
                        *sample = previous * (1.0 - gain) + *sample * gain;
                    }
                    self.trim_fade_remaining -= 1;
                }
            }
            self.read_offset += frames;
            written += count;
            if self.read_offset == packet_frames {
                if present {
                    self.slots[slot_index(seq)].seq = None;
                } else {
                    self.clear_plc_history();
                }
                self.read_seq = Some(seq.wrapping_add(1));
                self.read_offset = 0;
            }
        }
        // A complete block remains playable even when it used the last queued frame.
        if self.buffered_frames == 0 && out_interleaved.len() - written >= channels {
            self.buffering = true;
            self.underruns += 1;
            self.starvation_wait_secs = Some(0.0);
            self.pending_trim = None;
            self.trim_fade_remaining = 0;
            self.clear_plc_history();
            return PopResult::Underrun;
        }
        PopResult::Playing
    }

    fn record_plc_history(&mut self, frames: &[f32], channels: usize) {
        if channels > PLC_CHANNELS {
            self.last_frame[..channels].copy_from_slice(&frames[frames.len() - channels..]);
            self.plc_history_frames = 1;
            return;
        }
        for frame in frames.chunks_exact(channels) {
            let start = self.plc_write_frame * PLC_CHANNELS;
            self.plc_history[start..start + channels].copy_from_slice(frame);
            self.plc_write_frame = (self.plc_write_frame + 1) % PLC_HISTORY_FRAMES;
        }
        self.plc_history_frames =
            (self.plc_history_frames + frames.len() / channels).min(PLC_HISTORY_FRAMES);
    }

    fn conceal_frames(&self, out: &mut [f32], channels: usize, packet_frames: usize) {
        if self.plc_history_frames == 0 {
            return;
        }
        let period = self
            .plc_history_frames
            .min((self.format.sample_rate as usize / 500).clamp(16, PLC_HISTORY_FRAMES));
        let fade_frames = (self.format.sample_rate as usize / 250)
            .max(4)
            .min(packet_frames);
        for (index, frame) in out.chunks_exact_mut(channels).enumerate() {
            let position = self.read_offset + index;
            if position >= fade_frames {
                break;
            }
            let phase = std::f32::consts::PI * position as f32 / fade_frames as f32;
            let gain = 0.5 * (1.0 + phase.cos());
            let source = if channels <= PLC_CHANNELS {
                // Start at the latest frame and mirror the segment at each end.
                let step = position % (2 * period);
                let back = step.min(2 * period - 1 - step);
                let start = ((self.plc_write_frame + PLC_HISTORY_FRAMES - 1 - back)
                    % PLC_HISTORY_FRAMES)
                    * PLC_CHANNELS;
                &self.plc_history[start..start + channels]
            } else {
                &self.last_frame[..channels]
            };
            for (sample, last) in frame.iter_mut().zip(source) {
                *sample = sanitize(last * gain);
            }
        }
    }

    fn clear_plc_history(&mut self) {
        self.plc_history_frames = 0;
        self.plc_write_frame = 0;
    }

    pub fn buffered_frames(&self) -> usize {
        self.buffered_frames
    }

    pub fn buffered_ms(&self) -> f64 {
        self.buffered_frames as f64 * 1_000.0 / f64::from(self.format.sample_rate.max(1))
    }

    pub fn is_playing(&self) -> bool {
        !self.buffering
    }

    pub fn underruns(&self) -> u64 {
        self.underruns
    }

    /// Dry-outs that were bridged by concealment instead of an audible underrun.
    pub fn concealments(&self) -> u64 {
        self.concealments
    }

    /// Records that playout ran out of data and was bridged by concealment. It feeds target
    /// adaptation, with its own weight, but is not an audible dropout.
    pub fn note_concealment(&mut self) {
        self.concealments += 1;
        self.concealment_wait_secs = Some(0.0);
    }

    /// Concealed dry-outs that persisted long enough to count for target adaptation.
    pub fn concealed_starvations(&self) -> u64 {
        self.concealed_starvations
    }

    /// An underflow only counts for target adaptation if the packet queue stays dry.
    fn update_starvations(&mut self, dt_secs: f64) -> u64 {
        if !dt_secs.is_finite() || dt_secs <= 0.0 {
            return self.starvations;
        }
        if let Some(wait) = &mut self.starvation_wait_secs {
            *wait += dt_secs;
            if *wait >= STARVATION_SECS {
                self.starvations += 1;
                self.starvation_wait_secs = None;
            }
        }
        if let Some(wait) = &mut self.concealment_wait_secs {
            *wait += dt_secs;
            if *wait >= STARVATION_SECS {
                self.concealed_starvations += 1;
                self.concealment_wait_secs = None;
            }
        }
        self.starvations
    }

    pub fn overruns(&self) -> u64 {
        self.overruns
    }

    pub fn hard_drops(&self) -> u64 {
        self.hard_drops
    }

    pub fn concealed_packets(&self) -> u64 {
        self.concealed_packets
    }

    pub fn redundancy_recovered(&self) -> u64 {
        self.redundancy_recovered
    }

    pub fn jitter_report(&self) -> JitterReport {
        self.stats.report()
    }
}

fn slot_index(seq: u32) -> usize {
    seq as usize % SLOT_COUNT
}

pub const MAX_ADAPTIVE_TARGET_MS: f64 = 60.0;
pub const SCREEN_OFF_BOOST_MS: f64 = 12.0;
pub const SCREEN_OFF_MIN_MS: f64 = 32.0;
const JITTER_ATTACK_FRACTION: f64 = 0.65;
const JITTER_HEADROOM: f64 = 1.6;
const JITTER_CLEAN_SECS: f64 = 2.0;
const JITTER_DECAY_INTERVAL_SECS: f64 = 0.25;
const JITTER_DECAY_STEP_MS: f64 = 2.0;
const STARVATION_HOLD_SECS: f64 = 15.0;
const STARVATION_BOOST_MS: f64 = 16.0;
const STARVATION_DECAY_MS_PER_SEC: f64 = 2.0;
/// A dry-out bridged by concealment raises the target by this fraction of an audible underrun.
/// Kept at 1.0 so concealment only softens dropouts and never trades sound quality for latency.
/// Offline replays of recorded Wi-Fi traces showed 0.0 would save ~6 ms of buffer.
const CONCEALED_BOOST_WEIGHT: f64 = 1.0;

pub struct AdaptiveJitterController {
    transport: MediaTransport,
    base_target_ms: f64,
    enabled: bool,
    screen_off: bool,
    effective_target_ms: f64,
    last_underruns: u64,
    last_concealed: u64,
    last_jitter_p99_ms: f64,
    starvation_floor_ms: f64,
    starvation_calm_secs: f64,
    clean_secs: f64,
    step_down_cooldown_secs: f64,
}

impl AdaptiveJitterController {
    pub fn new(base_target_ms: f64, enabled: bool) -> Self {
        Self::for_transport(base_target_ms, enabled, MediaTransport::Udp)
    }

    pub fn for_transport(base_target_ms: f64, enabled: bool, transport: MediaTransport) -> Self {
        let base_target_ms = valid_target_ms(base_target_ms);
        Self {
            transport,
            base_target_ms,
            enabled,
            screen_off: false,
            effective_target_ms: if enabled {
                base_target_ms.min(MAX_ADAPTIVE_TARGET_MS)
            } else {
                base_target_ms
            },
            last_underruns: 0,
            last_concealed: 0,
            last_jitter_p99_ms: 0.0,
            starvation_floor_ms: 0.0,
            starvation_calm_secs: STARVATION_HOLD_SECS,
            clean_secs: 0.0,
            step_down_cooldown_secs: 0.0,
        }
    }

    pub fn set_base_target_ms(&mut self, base_target_ms: f64) {
        let previous_floor = self.floor_ms();
        self.base_target_ms = valid_target_ms(base_target_ms);
        if !self.enabled || self.effective_target_ms <= previous_floor {
            self.effective_target_ms = self.floor_ms();
        } else {
            self.effective_target_ms = self.effective_target_ms.max(self.floor_ms());
        }
    }

    pub fn set_enabled(&mut self, enabled: bool) {
        if self.enabled == enabled {
            return;
        }
        self.enabled = enabled;
        self.effective_target_ms = self.floor_ms();
        self.starvation_floor_ms = 0.0;
        self.starvation_calm_secs = STARVATION_HOLD_SECS;
        self.clean_secs = 0.0;
        self.step_down_cooldown_secs = 0.0;
    }

    pub fn set_screen_off(&mut self, screen_off: bool) {
        if self.screen_off == screen_off {
            return;
        }
        let previous_floor = self.floor_ms();
        self.screen_off = screen_off;
        if !self.enabled {
            return;
        }
        let floor = self.floor_ms();
        if screen_off {
            self.effective_target_ms = self.effective_target_ms.max(floor);
            self.clean_secs = 0.0;
            self.step_down_cooldown_secs = 0.0;
        } else if self.clean_secs >= JITTER_CLEAN_SECS && self.effective_target_ms <= previous_floor
        {
            self.effective_target_ms = self.target_for_jitter(floor).min(previous_floor);
        }
    }

    pub fn floor_ms(&self) -> f64 {
        if !self.enabled {
            self.base_target_ms
        } else if self.screen_off {
            (self.base_target_ms + SCREEN_OFF_BOOST_MS)
                .clamp(SCREEN_OFF_MIN_MS, MAX_ADAPTIVE_TARGET_MS)
        } else {
            self.base_target_ms.min(MAX_ADAPTIVE_TARGET_MS)
        }
    }

    pub fn effective_target_ms(&self) -> f64 {
        self.effective_target_ms
    }

    pub fn is_enabled(&self) -> bool {
        self.enabled
    }

    pub fn catch_up_enabled(&self) -> bool {
        // TCP never drops packets, so any dry-out or stall leaves a permanent backlog unless
        // the queue is actively drained back to the target.
        self.enabled
    }

    pub fn is_screen_off(&self) -> bool {
        self.screen_off
    }

    fn target_for_jitter(&self, baseline_ms: f64) -> f64 {
        if self.last_jitter_p99_ms > JITTER_ATTACK_FRACTION * baseline_ms {
            (self.last_jitter_p99_ms * JITTER_HEADROOM).min(MAX_ADAPTIVE_TARGET_MS)
        } else {
            baseline_ms
        }
    }

    pub fn update_playout(
        &mut self,
        dt_secs: f64,
        jitter_p99_ms: f64,
        buffer: &mut JitterBuffer,
        output_underruns: u64,
    ) -> f64 {
        let (underruns, concealed) = match self.transport {
            MediaTransport::Udp => {
                let underruns = buffer.update_starvations(dt_secs);
                (underruns, buffer.concealed_starvations())
            }
            MediaTransport::TcpFramed => {
                (buffer.underruns() + output_underruns, buffer.concealments())
            }
        };
        self.update_counts(dt_secs, jitter_p99_ms, underruns, concealed)
    }

    /// Updates the target using a cumulative count of playout failures relevant to the transport.
    pub fn update(&mut self, dt_secs: f64, jitter_p99_ms: f64, total_underruns: u64) -> f64 {
        self.update_counts(dt_secs, jitter_p99_ms, total_underruns, 0)
    }

    /// Like [`update`](Self::update), with the cumulative count of dry-outs that concealment
    /// bridged. Those raise the target by a fraction of an audible underrun.
    pub fn update_counts(
        &mut self,
        dt_secs: f64,
        jitter_p99_ms: f64,
        total_underruns: u64,
        total_concealed: u64,
    ) -> f64 {
        if !self.enabled {
            self.last_underruns = total_underruns;
            self.last_concealed = total_concealed;
            return self.base_target_ms;
        }
        if !dt_secs.is_finite() || dt_secs <= 0.0 {
            return self.effective_target_ms;
        }

        let floor = self.floor_ms();
        self.last_jitter_p99_ms = if jitter_p99_ms.is_finite() {
            jitter_p99_ms
        } else {
            0.0
        };
        let underrun_delta = total_underruns.saturating_sub(self.last_underruns);
        self.last_underruns = total_underruns;
        let concealed_delta = total_concealed.saturating_sub(self.last_concealed);
        self.last_concealed = total_concealed;
        let delta = underrun_delta + concealed_delta;
        if delta != 0 {
            let events = underrun_delta.min(3) as f64
                + CONCEALED_BOOST_WEIGHT * concealed_delta.min(3) as f64;
            let raised = match self.transport {
                MediaTransport::TcpFramed => {
                    (self.effective_target_ms + 6.0 * events).min(MAX_ADAPTIVE_TARGET_MS)
                }
                MediaTransport::Udp => {
                    // Remember dry-outs separately from transient p99-driven increases.
                    self.starvation_floor_ms = (self.starvation_floor_ms.max(floor)
                        + STARVATION_BOOST_MS * events)
                        .min(MAX_ADAPTIVE_TARGET_MS);
                    self.starvation_calm_secs = 0.0;
                    self.starvation_floor_ms
                }
            };
            self.effective_target_ms = self.effective_target_ms.max(raised);
        } else if self.starvation_floor_ms > 0.0 {
            let held = (STARVATION_HOLD_SECS - self.starvation_calm_secs).clamp(0.0, dt_secs);
            self.starvation_calm_secs += held;
            self.starvation_floor_ms = (self.starvation_floor_ms
                - STARVATION_DECAY_MS_PER_SEC * (dt_secs - held))
                .max(0.0);
        }
        let before_jitter = self.effective_target_ms;
        self.effective_target_ms = self.target_for_jitter(before_jitter);

        if delta != 0 || self.effective_target_ms > before_jitter {
            self.clean_secs = 0.0;
            self.step_down_cooldown_secs = 0.0;
        } else {
            // Decay toward the target the recent jitter would require from the floor.
            // This lets steady jitter compatible with the floor finish the decay.
            let decay_floor = self.target_for_jitter(floor).max(self.starvation_floor_ms);
            // Count only time beyond the clean window toward the first decay step.
            let decay_time = dt_secs - (JITTER_CLEAN_SECS - self.clean_secs).clamp(0.0, dt_secs);
            self.clean_secs = (self.clean_secs + dt_secs).min(JITTER_CLEAN_SECS);
            if self.effective_target_ms > decay_floor {
                self.step_down_cooldown_secs += decay_time;
                let steps = (self.step_down_cooldown_secs / JITTER_DECAY_INTERVAL_SECS).floor();
                self.step_down_cooldown_secs %= JITTER_DECAY_INTERVAL_SECS;
                self.effective_target_ms =
                    (self.effective_target_ms - JITTER_DECAY_STEP_MS * steps).max(decay_floor);
            } else {
                self.step_down_cooldown_secs = 0.0;
            }
        }
        self.effective_target_ms
    }
}

const ENVELOPE_WINDOWS: usize = 16;
const ENVELOPE_WINDOW_US: f64 = 1_000_000.0;
const CATCH_UP_START_MS: f64 = 6.0;
const CATCH_UP_STOP_MS: f64 = 2.0;
const CATCH_UP_CONFIRM_SECS: f64 = 1.0;
// Catch-up plays slightly fast, which raises pitch. 3000 ppm is about 5 cents, around the
// threshold of audibility on sustained notes; the previous 15000 ppm (26 cents) was audible.
// On 11 recorded Wi-Fi traces the gentler limit costs ~1 ms of mean depth and 3x longer
// catch-up time, with the same dropouts.
const CATCH_UP_MAX_PPM: f64 = 3_000.0;
const CATCH_UP_SLEW_PPM_PER_SEC: f64 = 3_000.0;
const HARD_CAP_MARGIN_MS: f64 = 36.0;

#[derive(Clone, Copy)]
struct EnvelopePoint {
    source_us: f64,
    delay_us: f64,
}

pub struct ClockDriftController {
    src_rate: u32,
    dst_rate: u32,
    target_buffer_ms: f64,
    origin: Option<(u64, u64)>,
    last_counter: u64,
    window: u64,
    minimum: Option<EnvelopePoint>,
    minima: [Option<EnvelopePoint>; ENVELOPE_WINDOWS],
    next_minimum: usize,
    skew_ppm: f64,
    applied_ppm: f64,
    filtered_error_ms: f64,
    integral_ppm: f64,
    elapsed_secs: f64,
    excess_secs: f64,
    catch_up_error_ms: f64,
    catch_up_active: bool,
    catch_up_ppm: f64,
    last_hard_drops: u64,
}

impl ClockDriftController {
    pub fn new(src_rate: u32, dst_rate: u32, target_buffer_ms: f64) -> Self {
        Self {
            src_rate: src_rate.max(1),
            dst_rate: dst_rate.max(1),
            target_buffer_ms: valid_target_ms(target_buffer_ms),
            origin: None,
            last_counter: 0,
            window: 0,
            minimum: None,
            minima: [None; ENVELOPE_WINDOWS],
            next_minimum: 0,
            skew_ppm: 0.0,
            applied_ppm: 0.0,
            filtered_error_ms: 0.0,
            integral_ppm: 0.0,
            elapsed_secs: 0.0,
            excess_secs: 0.0,
            catch_up_error_ms: 0.0,
            catch_up_active: false,
            catch_up_ppm: 0.0,
            last_hard_drops: 0,
        }
    }

    pub fn reset_rates(&mut self, src_rate: u32, dst_rate: u32, target_buffer_ms: f64) {
        *self = Self::new(src_rate, dst_rate, target_buffer_ms);
    }

    pub fn set_target_buffer_ms(&mut self, target_buffer_ms: f64) {
        let target_buffer_ms = valid_target_ms(target_buffer_ms);
        self.catch_up_error_ms += self.target_buffer_ms - target_buffer_ms;
        self.target_buffer_ms = target_buffer_ms;
        self.filtered_error_ms = 0.0;
        self.integral_ppm = 0.0;
    }

    pub fn observe_packet(&mut self, sample_counter: u64, arrival_us: u64) {
        if self.origin.is_some() && sample_counter <= self.last_counter {
            return;
        }
        let (sample_origin, arrival_origin) =
            *self.origin.get_or_insert((sample_counter, arrival_us));
        self.last_counter = sample_counter;
        let source_us = (sample_counter - sample_origin) as f64 * 1e6 / f64::from(self.src_rate);
        let delay_us = (i128::from(arrival_us) - i128::from(arrival_origin)) as f64 - source_us;
        let window = (source_us / ENVELOPE_WINDOW_US) as u64;
        if window > self.window {
            self.minima[self.next_minimum] = self.minimum.take();
            self.next_minimum = (self.next_minimum + 1) % ENVELOPE_WINDOWS;
            self.window = window;
            self.update_skew();
        }
        if self
            .minimum
            .is_none_or(|minimum| delay_us < minimum.delay_us)
        {
            self.minimum = Some(EnvelopePoint {
                source_us,
                delay_us,
            });
        }
    }

    fn update_skew(&mut self) {
        // Fit a slope to the least-queued samples from recent one-second windows.
        let mut count = 0.0;
        let mut mean_x = 0.0;
        let mut mean_y = 0.0;
        let mut variance = 0.0;
        let mut covariance = 0.0;
        for point in self.minima.iter().flatten() {
            if point.source_us
                < self.window.saturating_sub(ENVELOPE_WINDOWS as u64) as f64 * ENVELOPE_WINDOW_US
            {
                continue;
            }
            count += 1.0;
            let dx = point.source_us - mean_x;
            let dy = point.delay_us - mean_y;
            mean_x += dx / count;
            mean_y += dy / count;
            variance += dx * (point.source_us - mean_x);
            covariance += dx * (point.delay_us - mean_y);
        }
        if count >= 3.0 && variance > 0.0 {
            let arrival_per_source = 1.0 + covariance / variance;
            if arrival_per_source > 0.0 {
                self.skew_ppm = (1.0 / arrival_per_source - 1.0) * 1e6;
            }
        }
    }

    /// Adjusts playout based on the combined jitter and output queues.
    pub fn update_playout(
        &mut self,
        jitter: &mut JitterBuffer,
        output_queue_ms: f64,
        input_block_frames: usize,
        dt_secs: f64,
        catch_up: bool,
    ) -> f64 {
        let total_ms = jitter.buffered_ms() + output_queue_ms;
        if !total_ms.is_finite() || !dt_secs.is_finite() || dt_secs <= 0.0 {
            return self.relative_ratio();
        }
        jitter.pending_trim = None;
        if self.last_hard_drops != jitter.hard_drops() {
            self.last_hard_drops = jitter.hard_drops();
            self.reset_catch_up_detection();
        }
        let mut requested_ppm = 0.0;
        if catch_up && jitter.is_playing() {
            let hard_cap_ms =
                (self.target_buffer_ms * 1.5).max(self.target_buffer_ms + HARD_CAP_MARGIN_MS);
            if total_ms > hard_cap_ms {
                let keep_ms = (self.target_buffer_ms * 1.1 - output_queue_ms).max(0.0);
                let keep_frames = (keep_ms * f64::from(self.src_rate) / 1_000.0).ceil() as usize;
                jitter.pending_trim = Some(
                    keep_frames
                        .max(input_block_frames.saturating_mul(2))
                        .max(usize::from(jitter.format.frames_per_packet)),
                );
            }
            let error_ms = total_ms - self.target_buffer_ms;
            let alpha = -(-dt_secs / 0.5).exp_m1();
            self.catch_up_error_ms += alpha * (error_ms - self.catch_up_error_ms);
            if error_ms > CATCH_UP_START_MS {
                self.excess_secs = (self.excess_secs + dt_secs).min(CATCH_UP_CONFIRM_SECS);
            } else {
                self.excess_secs = 0.0;
            }
            self.catch_up_active = self.excess_secs >= CATCH_UP_CONFIRM_SECS
                || (self.catch_up_active && self.catch_up_error_ms > CATCH_UP_STOP_MS);
            if self.catch_up_active {
                requested_ppm = ((self.catch_up_error_ms - CATCH_UP_STOP_MS) * 2_000.0)
                    .clamp(0.0, CATCH_UP_MAX_PPM);
            }
        } else {
            self.reset_catch_up_detection();
        }
        let slew = CATCH_UP_SLEW_PPM_PER_SEC * dt_secs;
        self.catch_up_ppm += (requested_ppm - self.catch_up_ppm).clamp(-slew, slew);
        self.update_buffer_level(total_ms, dt_secs)
    }

    fn reset_catch_up_detection(&mut self) {
        self.excess_secs = 0.0;
        self.catch_up_error_ms = 0.0;
        self.catch_up_active = false;
    }

    pub fn is_catching_up(&self) -> bool {
        self.catch_up_ppm > 0.0
    }

    /// Returns a correction relative to the nominal ratio dst_rate / src_rate.
    pub fn update_buffer_level(&mut self, total_buffered_ms: f64, dt_secs: f64) -> f64 {
        if !total_buffered_ms.is_finite() || !dt_secs.is_finite() || dt_secs <= 0.0 {
            return self.relative_ratio();
        }
        self.elapsed_secs += dt_secs;
        let acquiring = self.elapsed_secs < 3.0;
        let limit = if acquiring { 1_000.0 } else { 500.0 };
        let error_ms = total_buffered_ms.max(0.0) - self.target_buffer_ms;
        let alpha = -(-dt_secs / 1.5).exp_m1();
        self.filtered_error_ms += alpha * (error_ms - self.filtered_error_ms);
        let error = self.filtered_error_ms.signum() * (self.filtered_error_ms.abs() - 0.5).max(0.0);
        let primary_and_proportional = self.skew_ppm + 12.0 * error;
        let integral_candidate = (self.integral_ppm + 4.0 * error * dt_secs).clamp(-limit, limit);
        let requested = primary_and_proportional + integral_candidate;
        // Hold the integrator at saturation unless the error helps unwind it.
        if requested.abs() <= limit || requested.signum() != error.signum() {
            self.integral_ppm = integral_candidate;
        }
        let requested = (primary_and_proportional + self.integral_ppm).clamp(-limit, limit);
        if acquiring {
            self.applied_ppm = requested;
        } else {
            let slew = 25.0 * dt_secs;
            // Acquisition may end above the steady-state safety bound.
            self.applied_ppm = self.applied_ppm.clamp(-limit, limit);
            self.applied_ppm += (requested - self.applied_ppm).clamp(-slew, slew);
        }
        self.relative_ratio()
    }

    fn relative_ratio(&self) -> f64 {
        1.0 / (1.0 + self.drift_ppm() * 1e-6)
    }

    pub fn on_underrun(&mut self) {
        self.filtered_error_ms = 0.0;
        self.integral_ppm = 0.0;
        self.reset_catch_up_detection();
    }

    pub fn drift_ppm(&self) -> f64 {
        (self.applied_ppm + self.catch_up_ppm).min(CATCH_UP_MAX_PPM)
    }

    pub fn estimated_skew_ppm(&self) -> f64 {
        self.skew_ppm
    }

    pub fn nominal_ratio(&self) -> f64 {
        f64::from(self.dst_rate) / f64::from(self.src_rate)
    }
}

fn valid_target_ms(target_ms: f64) -> f64 {
    if target_ms.is_finite() {
        target_ms.max(0.0)
    } else {
        BufferProfile::Balanced.target_ms()
    }
}

#[derive(Clone, Copy)]
struct ClockMeasurement {
    rtt_us: u64,
    offset_us: i64,
}

#[derive(Default)]
pub struct ClockOffsetEstimator {
    measurements: [Option<ClockMeasurement>; 8],
    next: usize,
}

impl ClockOffsetEstimator {
    pub fn new() -> Self {
        Self::default()
    }

    /// Records an exchange. Positive offset means the remote clock is ahead.
    pub fn observe(&mut self, t1_us: u64, t2_us: u64, t3_us: u64, t4_us: u64) {
        let rtt = t4_us
            .checked_sub(t1_us)
            .zip(t3_us.checked_sub(t2_us))
            .and_then(|(elapsed, processing)| elapsed.checked_sub(processing));
        let offset =
            ((i128::from(t2_us) - i128::from(t1_us)) + (i128::from(t3_us) - i128::from(t4_us))) / 2;
        if let (Some(rtt_us), Ok(offset_us)) = (rtt, i64::try_from(offset)) {
            self.measurements[self.next] = Some(ClockMeasurement { rtt_us, offset_us });
            self.next = (self.next + 1) % self.measurements.len();
        }
    }

    fn best(&self) -> Option<ClockMeasurement> {
        self.measurements
            .iter()
            .flatten()
            .min_by_key(|measurement| measurement.rtt_us)
            .copied()
    }

    pub fn rtt_ms(&self) -> Option<f64> {
        self.best().map(|m| m.rtt_us as f64 / 1_000.0)
    }

    pub fn clock_offset_us(&self) -> Option<i64> {
        self.best().map(|m| m.offset_us)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::protocol::SampleFormat;
    use crate::stats::RecentJitter;

    const FORMAT: AudioFormat = AudioFormat {
        sample_rate: 4_000,
        channels: 2,
        sample_format: SampleFormat::F32,
        frames_per_packet: 4,
    };

    fn header(seq: u32) -> MediaHeader {
        MediaHeader {
            flags: 0,
            stream_id: 1,
            format_gen: 3,
            payload_len: FORMAT.payload_bytes() as u16,
            seq,
            sample_counter: u64::from(seq) * 4,
            tx_timestamp_us: seq.wrapping_mul(1_000),
        }
    }

    fn push(buffer: &mut JitterBuffer, seq: u32, value: f32) -> PushResult {
        let mut payload = [0; FORMAT.payload_bytes()];
        crate::pcm::f32_to_f32_le_bytes(&[value; 8], &mut payload);
        buffer.push_packet(
            &header(seq),
            &payload,
            u64::from(buffer.buffered_frames() as u32) * 250,
        )
    }

    #[test]
    fn reorders_across_wrap_and_recovers_after_underrun() {
        let mut buffer = JitterBuffer::new(FORMAT, 3, 2.0);
        let mut out = [1.0; 8];
        assert_eq!(push(&mut buffer, 0, 0.5), PushResult::Accepted);
        assert_eq!(buffer.pop_frames(&mut out), PopResult::Buffering);
        assert_eq!(out, [0.0; 8]);
        assert_eq!(push(&mut buffer, u32::MAX, -0.25), PushResult::Accepted);
        assert_eq!(push(&mut buffer, u32::MAX, 1.0), PushResult::Duplicate);
        assert_eq!(buffer.buffered_ms(), 2.0);
        assert_eq!(buffer.pop_frames(&mut out), PopResult::Playing);
        assert_eq!(out, [-0.25; 8]);
        assert_eq!(buffer.pop_frames(&mut out), PopResult::Playing);
        assert_eq!(out, [0.5; 8]);
        assert_eq!(buffer.underruns(), 0);
        assert_eq!(buffer.pop_frames(&mut out), PopResult::Underrun);
        assert_eq!(buffer.underruns(), 1);
        assert!(!buffer.is_playing());
        assert_eq!(push(&mut buffer, u32::MAX, 1.0), PushResult::TooOld);
        assert_eq!(push(&mut buffer, 1, 0.25), PushResult::Accepted);
        assert_eq!(buffer.pop_frames(&mut out), PopResult::Buffering);
        assert_eq!(push(&mut buffer, 2, 0.75), PushResult::Accepted);
        assert_eq!(buffer.pop_frames(&mut out), PopResult::Playing);
        assert_eq!(out, [0.25; 8]);
        assert_eq!(buffer.jitter_report().packets_received, 4);
    }

    #[test]
    fn silence_and_gap_concealment_work_across_partial_pops() {
        let mut buffer = JitterBuffer::new(FORMAT, 3, 2.0);
        let mut silence = header(2);
        silence.format_gen = 4;
        silence.flags = flags::SILENCE;
        silence.payload_len = 0;
        assert_eq!(
            buffer.push_packet(&silence, &[], 2_000),
            PushResult::WrongFormatGeneration
        );
        silence.format_gen = 3;
        assert_eq!(
            buffer.push_packet(&header(0), &[], 0),
            PushResult::InvalidPayload
        );
        assert_eq!(push(&mut buffer, 0, 0.5), PushResult::Accepted);
        assert_eq!(
            buffer.push_packet(&silence, &[], 2_000),
            PushResult::Accepted
        );
        let mut out = [0.0; 12];
        assert_eq!(buffer.pop_frames(&mut out), PopResult::Playing);
        assert_eq!(&out[..10], &[0.5; 10]);
        assert!(out[10..]
            .iter()
            .all(|sample| (*sample - 0.426_776_7).abs() < 1e-6));
        assert_eq!(push(&mut buffer, 1, 1.0), PushResult::TooOld);
        assert_eq!(buffer.pop_frames(&mut out), PopResult::Playing);
        assert!(out[..2].iter().all(|sample| (*sample - 0.25).abs() < 1e-6));
        assert!(out[2..4]
            .iter()
            .all(|sample| (*sample - 0.073_223_3).abs() < 1e-6));
        assert_eq!(&out[4..], &[0.0; 8]);
        assert_eq!(buffer.underruns(), 0);
        assert_eq!(buffer.concealed_packets(), 1);
        assert_eq!(buffer.jitter_report().packets_lost, 1);
    }

    #[test]
    fn only_accepted_staggered_duplicates_count_as_recovery() {
        let mut buffer = JitterBuffer::new(FORMAT, 3, 1.0);
        let payload = [0; FORMAT.payload_bytes()];
        let mut duplicate = header(1);
        duplicate.flags = flags::DUPLICATE;
        assert_eq!(
            buffer.push_packet(&duplicate, &payload, 500),
            PushResult::Accepted
        );
        assert_eq!(buffer.redundancy_recovered(), 1);
        assert_eq!(
            buffer.push_packet(&duplicate, &payload, 600),
            PushResult::Duplicate
        );
        assert_eq!(push(&mut buffer, 2, 0.5), PushResult::Accepted);
        duplicate.seq = 2;
        assert_eq!(
            buffer.push_packet(&duplicate, &payload, 650),
            PushResult::Duplicate
        );
        assert_eq!(buffer.redundancy_recovered(), 1);
        buffer.reset(FORMAT, 4, 1.0);
        assert_eq!(buffer.redundancy_recovered(), 0);
    }

    #[test]
    fn concealment_mirrors_a_sine_wave_and_fades_before_the_next_gap() {
        const FRAMES: usize = 120;
        const WAVE_FORMAT: AudioFormat = AudioFormat {
            sample_rate: 48_000,
            frames_per_packet: FRAMES as u16,
            ..FORMAT
        };
        let mut buffer = JitterBuffer::new(WAVE_FORMAT, 3, 2.5);
        let wave: [f32; FRAMES * 2] = std::array::from_fn(|index| {
            let sample = (std::f32::consts::TAU * (index / 2) as f32 / 96.0).sin();
            if index % 2 == 0 {
                sample
            } else {
                -sample
            }
        });
        let mut payload = [0; WAVE_FORMAT.payload_bytes()];
        crate::pcm::f32_to_f32_le_bytes(&wave, &mut payload);
        let mut media = header(0);
        media.payload_len = payload.len() as u16;
        assert_eq!(
            buffer.push_packet(&media, &payload, 0),
            PushResult::Accepted
        );
        media.seq = 3;
        assert_eq!(
            buffer.push_packet(&media, &payload, 7_500),
            PushResult::Accepted
        );

        let mut out = [0.0; FRAMES * 2];
        assert_eq!(buffer.pop_frames(&mut out), PopResult::Playing);
        assert_eq!(out, wave);
        assert_eq!(buffer.pop_frames(&mut out), PopResult::Playing);
        assert_eq!(out[..2], wave[wave.len() - 2..]);
        assert!(out.iter().all(|sample| sample.is_finite()));
        assert!(out
            .windows(4)
            .step_by(2)
            .all(|frames| (frames[2] - frames[0]).abs() < 0.09));
        assert!(out[..80].iter().any(|&sample| sample.abs() > 0.5));
        assert!(out[out.len() - 20..]
            .iter()
            .all(|sample| sample.abs() < 0.02));
        assert_eq!(buffer.pop_frames(&mut out), PopResult::Playing);
        assert_eq!(out, [0.0; FRAMES * 2]);
        assert_eq!(buffer.concealed_packets(), 2);
    }

    #[test]
    fn adaptive_target_attacks_on_loss_and_jitter_with_a_hard_limit() {
        let mut controller = AdaptiveJitterController::new(16.0, true);
        assert_eq!(controller.update(1.0, 0.0, 1), 32.0);
        assert_eq!(controller.update(1.0, 25.0, 1), 40.0);
        assert_eq!(controller.update(1.0, 0.0, 11), 60.0);
        assert_eq!(controller.update(1.0, 0.0, 12), 60.0);
        assert_eq!(controller.update(f64::NAN, 0.0, 13), 60.0);
    }

    #[test]
    fn adaptive_target_remembers_starvation_then_decays_to_the_base() {
        let mut controller = AdaptiveJitterController::new(16.0, true);
        assert_eq!(controller.update(1.0, 0.0, 1), 32.0);
        assert_eq!(controller.update(1.0, 25.0, 1), 40.0);
        assert_eq!(controller.update(2.0, 0.0, 1), 40.0);
        assert_eq!(controller.update(0.125, 0.0, 1), 40.0);
        assert_eq!(controller.update(0.125, 0.0, 1), 38.0);
        assert_eq!(controller.update(11.75, 0.0, 1), 32.0);
        assert_eq!(controller.update(0.25, f64::NAN, 1), 31.5);
        assert_eq!(controller.update(7.75, 0.0, 1), 16.0);
    }

    #[test]
    fn concealed_dry_outs_raise_the_target_like_underruns() {
        let mut controller = AdaptiveJitterController::new(16.0, true);
        assert_eq!(controller.update_counts(1.0, 0.0, 0, 1), 32.0);
        assert_eq!(controller.update_counts(1.0, 0.0, 1, 1), 48.0);
        assert_eq!(controller.update_counts(1.0, 0.0, 1, 2), 60.0);
    }

    #[test]
    fn adaptive_target_returns_to_floor_after_burst() {
        let floor = 8.0;
        let mut controller = AdaptiveJitterController::new(floor, true);
        let mut jitter = RecentJitter::default();
        let mut target = floor;
        let mut previous_arrival = 0;
        // One second of bursty delays, then 20 seconds of steady 4 ms jitter.
        // 4 ms exceeds the old 45% cutoff at this floor but fits the attack threshold.
        for seq in 0..=420 {
            let tx = seq * 50_000;
            let delay = if seq < 20 { 39_000 } else { 4_000 };
            let arrival = u64::from(tx + (seq % 2) * delay);
            let packet = MediaHeader {
                tx_timestamp_us: tx,
                ..header(seq)
            };
            jitter.record(&packet, arrival, MediaTransport::Udp);
            let dt = (arrival - previous_arrival) as f64 / 1_000_000.0;
            previous_arrival = arrival;
            let updated = controller.update(dt, jitter.sample_ms(arrival), 0);
            if seq == 1 {
                assert_eq!(updated, MAX_ADAPTIVE_TARGET_MS);
            }
            if seq >= 20 {
                assert!(updated <= target);
                assert!(target - updated <= 2.0);
            }
            target = updated;
        }
        assert_eq!(target, floor, "must reach the floor within 20 seconds");
    }

    #[test]
    fn tcp_batched_arrivals_do_not_raise_target() {
        let floor = 8.0;
        let mut controller =
            AdaptiveJitterController::for_transport(floor, true, MediaTransport::TcpFramed);
        let mut jitter = RecentJitter::default();
        for batch in 0..=600 {
            let stall_us = if batch == 600 { 80_000 } else { 0 };
            let arrival = u64::from(batch * 20_000 + 15_000 + stall_us);
            for seq in batch * 4..batch * 4 + 4 {
                let packet = MediaHeader {
                    tx_timestamp_us: seq * 5_000,
                    ..header(seq)
                };
                jitter.record(&packet, arrival, MediaTransport::TcpFramed);
            }
            let dt = f64::from(20_000 + stall_us) / 1_000_000.0;
            let target = controller.update(dt, jitter.sample_ms(arrival), 0);
            if stall_us == 0 {
                assert_eq!(target, floor);
            } else {
                assert_eq!(target, MAX_ADAPTIVE_TARGET_MS);
                assert_eq!(jitter.sample_ms(arrival), 0.0);
            }
        }
    }

    #[test]
    fn screen_off_raises_the_floor_and_releases_it_after_clean_playback() {
        let mut controller = AdaptiveJitterController::new(16.0, true);
        controller.set_screen_off(true);
        assert!(controller.is_screen_off());
        assert_eq!(controller.floor_ms(), 32.0);
        assert_eq!(controller.effective_target_ms(), 32.0);
        controller.set_base_target_ms(24.0);
        assert_eq!(controller.effective_target_ms(), 36.0);
        controller.set_base_target_ms(16.0);
        assert_eq!(controller.update(2.0, 0.0, 0), 32.0);
        controller.set_screen_off(false);
        assert!(!controller.is_screen_off());
        assert_eq!(controller.effective_target_ms(), 16.0);
        controller.set_screen_off(true);
        assert_eq!(controller.update(1.0, 0.0, 1), 48.0);
        controller.set_screen_off(false);
        assert_eq!(controller.effective_target_ms(), 48.0);
    }

    #[test]
    fn manual_target_overrides_adaptation_and_screen_off_boost() {
        let mut controller = AdaptiveJitterController::new(16.0, true);
        controller.set_screen_off(true);
        controller.set_enabled(false);
        assert!(!controller.is_enabled());
        assert_eq!(controller.effective_target_ms(), 16.0);
        controller.set_base_target_ms(12.0);
        assert_eq!(controller.floor_ms(), 12.0);
        assert_eq!(controller.update(1.0, 100.0, 7), 12.0);
        controller.set_enabled(true);
        assert!(controller.is_enabled());
        assert_eq!(controller.update(1.0, 0.0, 7), 32.0);
    }

    #[test]
    fn overflow_discards_remaining_frames_of_oldest_packet() {
        let mut buffer = JitterBuffer::new(FORMAT, 3, 1.0);
        assert_eq!(push(&mut buffer, 0, -0.5), PushResult::Accepted);
        assert_eq!(buffer.pop_frames(&mut [0.0; 2]), PopResult::Playing);
        for seq in 1..=SLOT_COUNT as u32 {
            assert_eq!(push(&mut buffer, seq, 0.5), PushResult::Accepted);
        }
        assert_eq!(buffer.buffered_frames(), SLOT_COUNT * 4);
        assert_eq!(buffer.overruns(), 1);
        assert_eq!(push(&mut buffer, 0, 1.0), PushResult::TooOld);
        let mut out = [0.0; 8];
        assert_eq!(buffer.pop_frames(&mut out), PopResult::Playing);
        assert_eq!(out, [0.5; 8]);
        buffer.reset(FORMAT, 4, 2.0);
        assert_eq!(buffer.overruns(), 0);
        assert_eq!(buffer.buffered_frames(), 0);
        assert_eq!(buffer.jitter_report().packets_received, 0);
        assert_eq!(push(&mut buffer, 0, 0.5), PushResult::WrongFormatGeneration);
    }

    #[test]
    fn overflow_reanchors_after_the_entire_window_is_discarded() {
        let mut buffer = JitterBuffer::new(FORMAT, 3, 1.0);
        assert_eq!(push(&mut buffer, 1, 0.25), PushResult::Accepted);
        assert_eq!(push(&mut buffer, 1_000, 0.75), PushResult::Accepted);
        let mut out = [0.0; 8];
        assert_eq!(buffer.pop_frames(&mut out), PopResult::Playing);
        assert_eq!(out, [0.75; 8]);
        assert_eq!(buffer.overruns(), 1);
        assert_eq!(buffer.concealed_packets(), 0);
    }

    #[test]
    fn only_sustained_dry_out_counts_as_starvation() {
        let mut buffer = JitterBuffer::new(FORMAT, 3, 1.0);
        let mut out = [0.0; 10];
        push(&mut buffer, 0, 0.5);
        assert_eq!(buffer.pop_frames(&mut out), PopResult::Underrun);
        assert_eq!(buffer.update_starvations(0.004), 0);
        push(&mut buffer, 1, 0.5);
        assert_eq!(buffer.update_starvations(0.004), 0);
        assert_eq!(buffer.pop_frames(&mut out), PopResult::Underrun);
        assert_eq!(buffer.update_starvations(0.003), 0);
        assert_eq!(buffer.update_starvations(0.003), 1);
        assert_eq!(buffer.update_starvations(0.030), 1);
        assert_eq!(buffer.underruns(), 2);
    }

    #[test]
    fn only_sustained_concealed_dry_out_counts() {
        let mut buffer = JitterBuffer::new(FORMAT, 3, 1.0);
        buffer.note_concealment();
        buffer.update_starvations(0.004);
        push(&mut buffer, 0, 0.5);
        buffer.update_starvations(0.004);
        assert_eq!(buffer.concealed_starvations(), 0);
        buffer.note_concealment();
        buffer.update_starvations(0.003);
        buffer.update_starvations(0.003);
        assert_eq!(buffer.concealed_starvations(), 1);
        assert_eq!(buffer.concealments(), 2);
    }

    #[test]
    fn hard_trim_preserves_partial_packet_and_fades_the_splice() {
        let mut buffer = JitterBuffer::new(FORMAT, 3, 2.0);
        push(&mut buffer, 0, -0.5);
        for seq in 1..48 {
            push(&mut buffer, seq, 0.5);
        }
        assert_eq!(buffer.pop_frames(&mut [0.0; 2]), PopResult::Playing);
        let mut drift = ClockDriftController::new(4_000, 4_000, 2.0);
        drift.update_playout(&mut buffer, 0.0, 4, 0.001, true);
        let mut out = [0.0; 8];
        assert_eq!(buffer.pop_frames(&mut out), PopResult::Playing);
        assert_eq!(out, [-0.5; 8]);
        assert_eq!(buffer.buffered_frames(), 11);
        assert_eq!((buffer.overruns(), buffer.hard_drops()), (1, 1));
        assert_eq!(push(&mut buffer, 1, 0.5), PushResult::TooOld);
        assert_eq!(buffer.pop_frames(&mut out), PopResult::Playing);
        assert!(out[0] > -0.5 && out[6] > out[0] && out[6] < 0.5);
        assert_eq!(buffer.underruns(), 0);
    }

    #[test]
    fn hard_trim_requires_a_contiguous_reserve() {
        let mut buffer = JitterBuffer::new(FORMAT, 3, 2.0);
        for seq in (0..48).filter(|&seq| seq != 46) {
            push(&mut buffer, seq, 0.5);
        }
        let mut out = [0.0; 8];
        assert_eq!(buffer.pop_frames(&mut out), PopResult::Playing);
        let mut drift = ClockDriftController::new(4_000, 4_000, 2.0);
        drift.update_playout(&mut buffer, 0.0, 4, 0.001, true);
        assert_eq!(buffer.pop_frames(&mut out), PopResult::Playing);
        assert_eq!(buffer.buffered_frames(), 45 * 4);
        assert_eq!((buffer.overruns(), buffer.hard_drops()), (0, 0));
    }

    #[test]
    fn drift_converges_with_bursty_jitter_and_survives_underrun() {
        for expected in [25.0, -40.0] {
            let mut controller = ClockDriftController::new(48_000, 44_100, 24.0);
            let mut correction = 1.0;
            for packet in 0..12_000 {
                let source_us = packet as f64 * 2_500.0;
                let burst_us = if packet % 160 < 8 { 15_000.0 } else { 0.0 };
                let arrival = 50_000.0 + source_us / (1.0 + expected * 1e-6) + burst_us;
                controller.observe_packet(packet * 120, arrival.round() as u64);
                correction = controller.update_buffer_level(24.0, 0.0025);
            }
            assert!((controller.estimated_skew_ppm() - expected).abs() < 1.0);
            assert!((controller.drift_ppm() - expected).abs() < 1.0);
            assert_eq!(correction < 1.0, expected > 0.0);
            let learned = controller.estimated_skew_ppm();
            controller.update_buffer_level(30.0, 1.0);
            controller.on_underrun();
            assert_eq!(controller.estimated_skew_ppm(), learned);
            controller.update_buffer_level(24.0, 1.0);
            assert!((controller.drift_ppm() - learned).abs() < 0.01);
        }
    }

    #[test]
    fn fill_correction_respects_deadband_sign_and_steady_slew() {
        let mut controller = ClockDriftController::new(48_000, 48_000, 24.0);
        assert_eq!(controller.update_buffer_level(24.25, 3.0), 1.0);
        let ratio = controller.update_buffer_level(60.0, 0.1);
        assert!(ratio < 1.0);
        assert!(controller.drift_ppm() <= 2.5);
        controller.on_underrun();
        for _ in 0..100 {
            controller.update_buffer_level(12.0, 0.1);
        }
        assert!(controller.drift_ppm() < 0.0);
        assert!(controller.update_buffer_level(12.0, 0.1) > 1.0);
    }

    #[test]
    fn ntp_uses_minimum_round_trip_until_it_ages_out() {
        let mut estimator = ClockOffsetEstimator::new();
        assert_eq!(estimator.rtt_ms(), None);
        estimator.observe(1_000, 1_600, 1_650, 1_250);
        estimator.observe(2_000, 2_900, 2_950, 2_650);
        estimator.observe(0, 0, 100, 50);
        assert_eq!(estimator.rtt_ms(), Some(0.2));
        assert_eq!(estimator.clock_offset_us(), Some(500));
        for _ in 0..7 {
            estimator.observe(2_000, 2_900, 2_950, 2_650);
        }
        assert_eq!(estimator.rtt_ms(), Some(0.6));
        assert_eq!(estimator.clock_offset_us(), Some(600));
    }
}
