use audioadapter_buffers::direct::InterleavedSlice;
use rubato::{
    Adjustable, Async, FixedAsync, Resampler, SincInterpolationParameters, SincInterpolationType,
    WindowFunction,
};

use crate::pcm::{sanitize, LevelMeter};

const CHANNELS: usize = 2;

/// Stereo asynchronous sample-rate conversion with a fixed output block size.
pub struct AudioResampler {
    inner: Async<f32>,
}

impl AudioResampler {
    pub fn new(src_rate: u32, dst_rate: u32, out_chunk_frames: usize) -> Result<Self, String> {
        if src_rate == 0 || dst_rate == 0 || out_chunk_frames == 0 {
            return Err("sample rates and chunk size must be positive".into());
        }
        let parameters = SincInterpolationParameters {
            sinc_len: 64,
            f_cutoff: Some(0.95),
            interpolation: SincInterpolationType::Cubic,
            oversampling_factor: 256,
            window: WindowFunction::BlackmanHarris2,
        };
        let inner = Async::new_sinc(
            f64::from(dst_rate) / f64::from(src_rate),
            1.05,
            &parameters,
            out_chunk_frames,
            CHANNELS,
            FixedAsync::Output,
        )
        .map_err(|err| err.to_string())?;
        Ok(Self { inner })
    }

    pub fn set_resample_ratio_relative(&mut self, relative: f64) -> Result<(), String> {
        self.inner
            .set_resample_ratio_relative(relative, true)
            .map_err(|err| err.to_string())
    }

    pub fn input_frames_next(&self) -> usize {
        self.inner.input_frames_next()
    }

    pub fn output_frames_next(&self) -> usize {
        self.inner.output_frames_next()
    }

    pub fn output_delay_frames(&self) -> usize {
        self.inner.output_delay()
    }

    pub fn reset(&mut self) {
        self.inner.reset();
    }

    /// Returns the number of input and output frames processed. Both slices must
    /// hold at least the frame counts returned by the respective `*_frames_next`
    /// methods. Errors carry an empty string to avoid allocation on this path.
    pub fn process_interleaved(
        &mut self,
        input_interleaved: &[f32],
        output_interleaved: &mut [f32],
    ) -> Result<(usize, usize), String> {
        let input = InterleavedSlice::new(input_interleaved, CHANNELS, self.input_frames_next())
            .map_err(|_| String::new())?;
        let mut output =
            InterleavedSlice::new_mut(output_interleaved, CHANNELS, self.output_frames_next())
                .map_err(|_| String::new())?;
        self.inner
            .process_into_buffer(&input, &mut output, None)
            .map_err(|_| String::new())
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum FadeState {
    Silent,
    FadingIn,
    Playing,
    FadingOut,
}

pub struct OutputSafety {
    state: FadeState,
    fade_frames: usize,
    position: usize,
    last_frame: [f32; CHANNELS],
}

impl OutputSafety {
    pub const DEFAULT_FADE_MS: f32 = 5.0;

    pub fn new(sample_rate: u32, fade_ms: f32) -> Self {
        let fade_ms = if fade_ms.is_finite() && fade_ms >= 0.0 {
            fade_ms
        } else {
            Self::DEFAULT_FADE_MS
        };
        Self {
            state: FadeState::Silent,
            fade_frames: (f64::from(sample_rate) * f64::from(fade_ms) / 1_000.0)
                .round()
                .max(1.0) as usize,
            position: 0,
            last_frame: [0.0; CHANNELS],
        }
    }

    pub fn begin_fade_in(&mut self) {
        if matches!(self.state, FadeState::Silent | FadeState::FadingOut) {
            self.state = FadeState::FadingIn;
        }
    }

    pub fn begin_fade_out(&mut self) {
        if matches!(self.state, FadeState::FadingIn | FadeState::Playing) {
            self.state = FadeState::FadingOut;
        }
    }

    pub fn force_silence(&mut self) {
        self.state = FadeState::Silent;
        self.position = 0;
        self.last_frame = [0.0; CHANNELS];
    }

    /// Processes interleaved stereo frames. When audio runs out, the last
    /// stereo frame supplies the starting point for the fade to silence.
    pub fn process_interleaved(&mut self, samples: &mut [f32], has_audio: bool) -> (f32, f32) {
        if has_audio && self.state == FadeState::Silent {
            self.begin_fade_in();
        } else if !has_audio {
            self.begin_fade_out();
        }
        let mut meter = LevelMeter::default();
        for frame in samples.chunks_mut(CHANNELS) {
            let gain = match self.state {
                FadeState::Silent => 0.0,
                FadeState::Playing => 1.0,
                FadeState::FadingIn | FadeState::FadingOut => {
                    let phase = self.position as f64 / self.fade_frames as f64;
                    let gain = (0.5 * (1.0 - (std::f64::consts::PI * phase).cos())) as f32;
                    if self.state == FadeState::FadingIn {
                        self.position += 1;
                        if self.position == self.fade_frames {
                            self.state = FadeState::Playing;
                        }
                    } else {
                        self.position = self.position.saturating_sub(1);
                        if self.position == 0 {
                            self.state = FadeState::Silent;
                        }
                    }
                    gain
                }
            };
            for (sample, previous) in frame.iter_mut().zip(&mut self.last_frame) {
                if has_audio {
                    *previous = sanitize(*sample);
                }
                *sample = sanitize(*previous * gain);
                meter.push(*sample);
            }
        }
        meter.dbfs()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::f64::consts::TAU;

    #[test]
    fn resamples_sine_with_drift_and_between_native_rates() {
        for (source_rate, relative) in [(48_000, 1.0 / 1.000_025), (44_100, 1.0)] {
            let mut resampler = AudioResampler::new(source_rate, 48_000, 192).unwrap();
            assert!(resampler.output_delay_frames() > 0);
            resampler.set_resample_ratio_relative(relative).unwrap();
            assert!(resampler.process_interleaved(&[], &mut [0.0; 384]).is_err());
            let mut input = [0.0; 512];
            let mut output = [0.0; 384];
            let mut source_frame = 0;
            let mut signal = Vec::new();
            let input_step = TAU * 1_000.0 / f64::from(source_rate);
            for block in 0..100 {
                let frames = resampler.input_frames_next();
                assert_eq!(resampler.output_frames_next(), 192);
                for frame in input[..frames * 2].chunks_exact_mut(2) {
                    frame[0] = (0.5 * (input_step * f64::from(source_frame)).sin()) as f32;
                    source_frame += 1;
                }
                assert_eq!(
                    resampler
                        .process_interleaved(&input[..frames * 2], &mut output)
                        .unwrap(),
                    (frames, 192)
                );
                for frame in output.chunks_exact(2) {
                    assert!(frame[0].is_finite());
                    assert_eq!(frame[1], 0.0);
                    if block >= 2 {
                        signal.push(f64::from(frame[0]));
                    }
                }
            }
            // Fit against the expected frequency, allowing unknown filter phase.
            let output_step = TAU * 1_000.0 / (48_000.0 * relative);
            let basis = |index: usize| (output_step * index as f64).sin_cos();
            let (mut ss, mut cc, mut sc, mut ys, mut yc) = (0.0, 0.0, 0.0, 0.0, 0.0);
            for (index, &value) in signal.iter().enumerate() {
                let (sin, cos) = basis(index);
                ss += sin * sin;
                cc += cos * cos;
                sc += sin * cos;
                ys += value * sin;
                yc += value * cos;
            }
            let determinant = ss * cc - sc * sc;
            let gain_sin = (ys * cc - yc * sc) / determinant;
            let gain_cos = (yc * ss - ys * sc) / determinant;
            assert!((gain_sin.hypot(gain_cos) - 0.5).abs() < 0.001);
            let (mut reference_energy, mut error_energy) = (0.0, 0.0);
            for (index, value) in signal.into_iter().enumerate() {
                let (sin, cos) = basis(index);
                let reference = gain_sin * sin + gain_cos * cos;
                reference_energy += reference * reference;
                error_energy += (value - reference).powi(2);
            }
            let snr = 10.0 * (reference_energy / error_energy).log10();
            assert!(snr > 90.0, "{source_rate} Hz source SNR: {snr:.2} dB");
            resampler.reset();
            assert_eq!(resampler.output_frames_next(), 192);
        }
    }

    #[test]
    fn output_safety_fades_across_blocks_and_holds_stereo_on_underrun() {
        let mut safety = OutputSafety::new(1_000, 4.0);
        let mut start = [1.0, -1.0, 1.0, -1.0];
        safety.begin_fade_in();
        safety.process_interleaved(&mut start, true);
        assert_eq!(&start[..2], &[0.0; 2]);
        assert!((start[2] - 0.146_446_62).abs() < 1e-6);
        let mut finish = [1.0, -1.0, 1.0, -1.0, 1.0, -1.0];
        safety.process_interleaved(&mut finish, true);
        assert_eq!(&finish[..2], &[0.5, -0.5]);
        assert_eq!(&finish[4..], &[1.0, -1.0]);
        let mut fade = [f32::NAN; 10];
        safety.process_interleaved(&mut fade, false);
        assert_eq!(&fade[..2], &[1.0, -1.0]);
        assert_eq!(&fade[4..6], &[0.5, -0.5]);
        assert_eq!(&fade[8..], &[0.0; 2]);
        assert!(fade.chunks_exact(2).all(|frame| frame[0] == -frame[1]));
    }

    #[test]
    fn output_safety_limits_and_sanitizes_before_metering() {
        let mut safety = OutputSafety::new(48_000, 0.0);
        safety.process_interleaved(&mut [0.0; 2], true);
        let mut samples = [f32::NAN, f32::INFINITY, -2.0, 2.0, f32::from_bits(1), 0.0];
        let (rms, peak) = safety.process_interleaved(&mut samples, true);
        assert_eq!(samples, [0.0, 0.0, -1.0, 1.0, 0.0, 0.0]);
        assert!((rms - 10.0 * (1.0_f32 / 3.0).log10()).abs() < 1e-6);
        assert_eq!(peak, 0.0);
        safety.force_silence();
        assert_eq!(
            safety.process_interleaved(&mut samples, false),
            (-120.0, -120.0)
        );
        assert_eq!(samples, [0.0; 6]);
    }
}
