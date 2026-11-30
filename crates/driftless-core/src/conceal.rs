//! Time-domain concealment for audio that has not arrived yet.
//!
//! When the jitter buffer runs dry, the last pitch period of real audio is repeated with a
//! decaying gain instead of letting the output fall silent. When real audio returns it is
//! cross-faded with the continuing repeat. This works on interleaved stereo frames at the
//! source rate and never allocates after construction.

use std::f32::consts::PI;

const CHANNELS: usize = 2;
const HISTORY_MS: usize = 40;
const MATCH_MS: usize = 10;
const MAX_CONCEAL_MS: usize = 40;
const HOLD_MS: usize = 8;
const WEAK_HOLD_MS: usize = 3;
const MERGE_MS_DIVISOR: usize = 500; // 2 ms
const MIN_PITCH_HZ: usize = 70;
const MAX_PITCH_HZ: usize = 400;
const PERIODIC_SCORE: f32 = 0.5;
const OCTAVE_TOLERANCE: f32 = 0.9;
const ANALYSIS_RATE: usize = 24_000;

pub struct Concealer {
    rate: usize,
    ring: Vec<f32>,
    ring_frames: usize,
    write: usize,
    filled: usize,
    linear: Vec<f32>,
    scores: Vec<f32>,
    template: Vec<f32>,
    period: usize,
    in_episode: bool,
    emitted: usize,
    hold: usize,
    max_frames: usize,
    merge_frames: usize,
    min_history: usize,
    episodes: u64,
    concealed_frames: u64,
}

impl Concealer {
    pub fn new(sample_rate: u32) -> Self {
        let rate = (sample_rate as usize).max(8_000);
        let ring_frames = rate * HISTORY_MS / 1_000;
        let max_period = (rate / MIN_PITCH_HZ).max(rate / 100) + 2;
        Self {
            rate,
            ring: vec![0.0; ring_frames * CHANNELS],
            ring_frames,
            write: 0,
            filled: 0,
            linear: vec![0.0; ring_frames * CHANNELS],
            scores: vec![0.0; max_period + 1],
            template: vec![0.0; max_period * CHANNELS],
            period: 1,
            in_episode: false,
            emitted: 0,
            hold: 0,
            max_frames: rate * MAX_CONCEAL_MS / 1_000,
            merge_frames: (rate / MERGE_MS_DIVISOR).max(1),
            min_history: rate / 200,
            episodes: 0,
            concealed_frames: 0,
        }
    }

    pub fn in_episode(&self) -> bool {
        self.in_episode
    }

    /// True when another block can be synthesized: some real audio has been heard and the
    /// current repeat has not yet decayed to silence.
    pub fn can_conceal(&self) -> bool {
        self.filled >= self.min_history && (!self.in_episode || self.emitted < self.max_frames)
    }

    pub fn episodes(&self) -> u64 {
        self.episodes
    }

    pub fn concealed_frames(&self) -> u64 {
        self.concealed_frames
    }

    /// Records a real block. The first real block after an episode is blended in place with the
    /// continuing repeat so the output stays continuous.
    pub fn observe(&mut self, block: &mut [f32]) {
        if self.in_episode {
            let frames = block.len() / CHANNELS;
            let merge = self.merge_frames.min(frames);
            for (k, frame) in block.chunks_exact_mut(CHANNELS).take(merge).enumerate() {
                let weight = (k as f32 + 0.5) / merge as f32;
                let n = self.emitted + k;
                let gain = self.gain(n);
                let base = (n % self.period) * CHANNELS;
                for (channel, sample) in frame.iter_mut().enumerate() {
                    let synthetic = self.template[base + channel] * gain;
                    *sample = *sample * weight + synthetic * (1.0 - weight);
                }
            }
            self.in_episode = false;
        }
        self.record(block);
    }

    /// Fills `out` with the continuation of the most recent audio. Call only when
    /// [`can_conceal`](Self::can_conceal) is true.
    pub fn conceal(&mut self, out: &mut [f32]) {
        if !self.in_episode {
            self.start();
        }
        for (i, frame) in out.chunks_exact_mut(CHANNELS).enumerate() {
            let n = self.emitted + i;
            let gain = self.gain(n);
            let base = (n % self.period) * CHANNELS;
            for (channel, sample) in frame.iter_mut().enumerate() {
                *sample = self.template[base + channel] * gain;
            }
        }
        let frames = out.len() / CHANNELS;
        self.emitted += frames;
        self.concealed_frames += frames as u64;
    }

    fn gain(&self, n: usize) -> f32 {
        if n < self.hold {
            1.0
        } else if n >= self.max_frames {
            0.0
        } else {
            let phase = (n - self.hold) as f32 / (self.max_frames - self.hold) as f32;
            0.5 * (1.0 + (PI * phase).cos())
        }
    }

    fn record(&mut self, block: &[f32]) {
        let frames = block.len() / CHANNELS;
        let skip = frames.saturating_sub(self.ring_frames);
        for frame in block.chunks_exact(CHANNELS).skip(skip) {
            let at = self.write * CHANNELS;
            self.ring[at..at + CHANNELS].copy_from_slice(frame);
            self.write = (self.write + 1) % self.ring_frames;
        }
        self.filled = (self.filled + frames).min(self.ring_frames);
    }

    fn start(&mut self) {
        let frames = self.filled;
        let oldest = (self.write + self.ring_frames - frames) % self.ring_frames;
        for i in 0..frames {
            let from = ((oldest + i) % self.ring_frames) * CHANNELS;
            self.linear[i * CHANNELS..(i + 1) * CHANNELS]
                .copy_from_slice(&self.ring[from..from + CHANNELS]);
        }
        let (period, score) = self.find_period(frames);
        let from = (frames - period) * CHANNELS;
        self.template[..period * CHANNELS]
            .copy_from_slice(&self.linear[from..from + period * CHANNELS]);
        self.period = period;
        let hold_ms = if score >= PERIODIC_SCORE {
            HOLD_MS
        } else {
            WEAK_HOLD_MS
        };
        self.hold = (self.rate * hold_ms / 1_000).min(self.max_frames.saturating_sub(1));
        self.in_episode = true;
        self.emitted = 0;
        self.episodes += 1;
    }

    /// Returns the repeat length and its normalized correlation.
    fn find_period(&mut self, frames: usize) -> (usize, f32) {
        let fallback = (self.rate / 100).min(frames).max(1);
        let window = self.rate * MATCH_MS / 1_000;
        let lag_min = (self.rate / MAX_PITCH_HZ).max(8);
        let lag_max = (self.rate / MIN_PITCH_HZ).min(frames.saturating_sub(window));
        if lag_max < lag_min {
            return (fallback, 0.0);
        }
        let step = (self.rate / ANALYSIS_RATE).max(1);
        let tail = frames - window;
        // Both channels contribute, so out-of-phase stereo material still correlates.
        let energy: f32 = (0..window)
            .step_by(step)
            .flat_map(|i| self.linear[(tail + i) * CHANNELS..][..CHANNELS].iter())
            .map(|sample| sample * sample)
            .sum();
        let mut best = 0.0_f32;
        for lag in lag_min..=lag_max {
            let earlier = tail - lag;
            let mut dot = 0.0_f32;
            let mut earlier_energy = 0.0_f32;
            for i in (0..window).step_by(step) {
                for channel in 0..CHANNELS {
                    let reference = self.linear[(earlier + i) * CHANNELS + channel];
                    dot += self.linear[(tail + i) * CHANNELS + channel] * reference;
                    earlier_energy += reference * reference;
                }
            }
            let score = dot / (energy * earlier_energy + 1e-12).sqrt();
            self.scores[lag] = score;
            best = best.max(score);
        }
        if best <= 0.0 {
            return (fallback, 0.0);
        }
        // Prefer the first correlation peak close to the best one to avoid choosing a multiple.
        let lag = (lag_min..=lag_max)
            .find(|&lag| {
                let score = self.scores[lag];
                score >= OCTAVE_TOLERANCE * best
                    && (lag == lag_min || score >= self.scores[lag - 1])
                    && (lag == lag_max || score >= self.scores[lag + 1])
            })
            .unwrap_or(lag_min);
        (lag, self.scores[lag])
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::f32::consts::TAU;

    const RATE: u32 = 48_000;

    fn tone(frequency: f32, start: usize, frames: usize) -> Vec<f32> {
        (start..start + frames)
            .flat_map(|n| {
                let value = 0.5 * (TAU * frequency * n as f32 / RATE as f32).sin();
                [value, -value]
            })
            .collect()
    }

    fn primed(frequency: f32) -> Concealer {
        let mut concealer = Concealer::new(RATE);
        for block in 0..16 {
            let mut audio = tone(frequency, block * 192, 192);
            concealer.observe(&mut audio);
        }
        concealer
    }

    #[test]
    fn repeats_a_tone_and_decays_to_silence() {
        let mut concealer = primed(220.0);
        assert!(concealer.can_conceal());
        let mut out = vec![0.0; 192 * 2];
        concealer.conceal(&mut out);
        let expected = tone(220.0, 16 * 192, 192);
        let error = out
            .iter()
            .zip(&expected)
            .map(|(a, b)| (a - b).abs())
            .fold(0.0_f32, f32::max);
        assert!(error < 0.08, "first block diverges by {error}");
        assert!(concealer.in_episode());

        let mut produced = 192;
        while concealer.can_conceal() {
            concealer.conceal(&mut out);
            produced += 192;
            assert!(out.iter().all(|sample| sample.is_finite()));
        }
        assert!(produced >= RATE as usize * MAX_CONCEAL_MS / 1_000);
        assert!(out.iter().all(|sample| sample.abs() < 0.02));
        assert_eq!(concealer.episodes(), 1);
        assert_eq!(concealer.concealed_frames(), produced as u64);
    }

    #[test]
    fn cross_fades_into_real_audio_without_a_step() {
        let mut concealer = primed(220.0);
        let mut out = vec![0.0; 192 * 2];
        concealer.conceal(&mut out);
        let last = [out[out.len() - 2], out[out.len() - 1]];
        // Real audio resumes in phase with the original tone after the inserted block.
        let mut real = tone(220.0, 17 * 192, 192);
        let untouched = real.clone();
        concealer.observe(&mut real);
        assert!(!concealer.in_episode());
        let step = (real[0] - last[0]).abs();
        assert!(step < 0.1, "step at the seam is {step}");
        let merge = RATE as usize / MERGE_MS_DIVISOR;
        assert_eq!(real[merge * 2..], untouched[merge * 2..]);
    }

    #[test]
    fn silence_stays_silent_and_needs_history() {
        let mut concealer = Concealer::new(RATE);
        assert!(!concealer.can_conceal());
        let mut silence = vec![0.0; 192 * 2];
        for _ in 0..4 {
            concealer.observe(&mut silence);
        }
        assert!(concealer.can_conceal());
        let mut out = vec![1.0; 192 * 2];
        concealer.conceal(&mut out);
        assert!(out.iter().all(|sample| *sample == 0.0));
    }

    #[test]
    fn new_episode_starts_after_real_audio_returns() {
        let mut concealer = primed(440.0);
        let mut out = vec![0.0; 192 * 2];
        concealer.conceal(&mut out);
        let mut real = tone(440.0, 17 * 192, 192);
        concealer.observe(&mut real);
        concealer.conceal(&mut out);
        assert_eq!(concealer.episodes(), 2);
    }
}
