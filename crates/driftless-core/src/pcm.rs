use crate::protocol::SampleFormat;

pub(crate) fn sanitize(sample: f32) -> f32 {
    if sample.is_normal() {
        sample.clamp(-1.0, 1.0)
    } else {
        0.0
    }
}

pub fn sanitize_and_limit_f32(samples: &mut [f32]) {
    samples
        .iter_mut()
        .for_each(|sample| *sample = sanitize(*sample));
}

/// Downmix interleaved audio. Channels past the front pair contribute equally
/// to both sides because this API carries no channel layout.
pub fn downmix_to_stereo_f32(input: &[f32], channels: usize, out: &mut Vec<f32>) {
    if channels == 0 {
        out.clear();
        return;
    }
    out.resize(input.len() / channels * 2, 0.0);
    downmix_to_stereo_f32_into(input, channels, out);
}

/// Writes complete input frames that fit, zeroing any remaining output samples.
pub fn downmix_to_stereo_f32_into(input: &[f32], channels: usize, out: &mut [f32]) {
    out.fill(0.0);
    if channels == 0 {
        return;
    }
    let gain = 1.0 / (1.0 + channels.saturating_sub(2) as f32 * 0.5);
    for (frame, stereo) in input.chunks_exact(channels).zip(out.chunks_exact_mut(2)) {
        let surround = frame[channels.min(2)..]
            .iter()
            .copied()
            .map(sanitize)
            .sum::<f32>()
            * 0.5;
        stereo[0] = (sanitize(frame[0]) + surround) * gain;
        stereo[1] = (sanitize(frame[usize::from(channels > 1)]) + surround) * gain;
    }
}

pub fn f32_to_s24_packed(samples: &[f32], out: &mut [u8]) {
    assert_eq!(out.len(), samples.len() * 3);
    for (&sample, bytes) in samples.iter().zip(out.chunks_exact_mut(3)) {
        let value = (sanitize(sample) * 8_388_608.0).round() as i32;
        bytes.copy_from_slice(&value.min(8_388_607).to_le_bytes()[..3]);
    }
}

pub fn s24_packed_to_f32(input: &[u8], out: &mut [f32]) {
    assert_eq!(input.len(), out.len() * 3);
    for (bytes, sample) in input.chunks_exact(3).zip(out) {
        let value = i32::from_le_bytes([0, bytes[0], bytes[1], bytes[2]]) >> 8;
        *sample = value as f32 / 8_388_608.0;
    }
}

#[derive(Default)]
pub struct TpdfDither(u32);

impl TpdfDither {
    fn uniform(&mut self) -> f32 {
        self.0 = self.0.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
        (self.0 >> 8) as f32 * (1.0 / 16_777_216.0)
    }

    fn quantize(&mut self, sample: f32) -> i16 {
        let noise = self.uniform() - self.uniform();
        (sanitize(sample) * 32_768.0 + noise).round() as i16
    }
}

pub fn f32_to_s16_tpdf(samples: &[f32], out: &mut [i16], dither: &mut TpdfDither) {
    assert_eq!(out.len(), samples.len());
    for (&sample, value) in samples.iter().zip(out) {
        *value = dither.quantize(sample);
    }
}

pub fn f32_to_f32_le_bytes(samples: &[f32], out: &mut [u8]) {
    assert_eq!(out.len(), samples.len() * 4);
    for (&sample, bytes) in samples.iter().zip(out.chunks_exact_mut(4)) {
        bytes.copy_from_slice(&sanitize(sample).to_le_bytes());
    }
}

pub fn f32_le_bytes_to_f32(input: &[u8], out: &mut [f32]) {
    assert_eq!(input.len(), out.len() * 4);
    for (bytes, sample) in input.chunks_exact(4).zip(out) {
        *sample = sanitize(f32::from_le_bytes(bytes.try_into().unwrap()));
    }
}

pub fn f32_to_s16_le_bytes_tpdf(samples: &[f32], out: &mut [u8], dither: &mut TpdfDither) {
    assert_eq!(out.len(), samples.len() * 2);
    for (&sample, bytes) in samples.iter().zip(out.chunks_exact_mut(2)) {
        bytes.copy_from_slice(&dither.quantize(sample).to_le_bytes());
    }
}

pub fn s16_le_bytes_to_f32(input: &[u8], out: &mut [f32]) {
    assert_eq!(input.len(), out.len() * 2);
    for (bytes, sample) in input.chunks_exact(2).zip(out) {
        *sample = f32::from(i16::from_le_bytes([bytes[0], bytes[1]])) / 32_768.0;
    }
}

pub fn pack_f32_to_wire(
    format: SampleFormat,
    samples: &[f32],
    out: &mut [u8],
    dither: &mut TpdfDither,
) {
    match format {
        SampleFormat::S24Packed => f32_to_s24_packed(samples, out),
        SampleFormat::F32 => f32_to_f32_le_bytes(samples, out),
        SampleFormat::S16 => f32_to_s16_le_bytes_tpdf(samples, out, dither),
    }
}

pub fn unpack_wire_to_f32(format: SampleFormat, input: &[u8], out: &mut [f32]) {
    match format {
        SampleFormat::S24Packed => s24_packed_to_f32(input, out),
        SampleFormat::F32 => f32_le_bytes_to_f32(input, out),
        SampleFormat::S16 => s16_le_bytes_to_f32(input, out),
    }
}

pub fn s16_to_f32(input: &[i16], out: &mut [f32]) {
    assert_eq!(input.len(), out.len());
    for (&value, sample) in input.iter().zip(out) {
        *sample = f32::from(value) / 32_768.0;
    }
}

#[derive(Default)]
pub struct LevelMeter {
    energy: f64,
    count: u64,
    peak: f32,
}

impl LevelMeter {
    pub fn push(&mut self, sample: f32) {
        let sample = sanitize(sample);
        self.energy += f64::from(sample).powi(2);
        self.count += 1;
        self.peak = self.peak.max(sample.abs());
    }

    pub fn push_silence(&mut self, count: u64) {
        self.count += count;
    }

    pub fn dbfs(&self) -> (f32, f32) {
        let rms = 10.0 * (self.energy / self.count.max(1) as f64).log10();
        (
            rms.max(-120.0) as f32,
            (20.0 * self.peak.log10()).max(-120.0),
        )
    }
}

pub fn compute_rms_peak_dbfs(samples: &[f32]) -> (f32, f32) {
    let mut meter = LevelMeter::default();
    samples.iter().for_each(|&sample| meter.push(sample));
    meter.dbfs()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn pcm_round_trips() {
        let input = [-1.0, -0.734, 0.0, 0.346, 1.0];
        let mut packed = [0; 15];
        let mut decoded = [0.0; 5];
        f32_to_s24_packed(&input, &mut packed);
        assert_eq!(&packed[..3], &[0, 0, 128]);
        assert_eq!(&packed[12..], &[255, 255, 127]);
        s24_packed_to_f32(&packed, &mut decoded);
        assert!(input
            .iter()
            .zip(decoded)
            .all(|(a, b)| (a - b).abs() <= 1.0 / 8_388_608.0));

        let mut packed = [0; 5];
        f32_to_s16_tpdf(&input, &mut packed, &mut TpdfDither::default());
        s16_to_f32(&packed, &mut decoded);
        assert!(input
            .iter()
            .zip(decoded)
            .all(|(a, b)| (a - b).abs() <= 1.5 / 32_768.0));
    }

    #[test]
    fn samples_are_sanitized_and_limited() {
        let mut samples = [
            f32::NAN,
            f32::INFINITY,
            f32::NEG_INFINITY,
            f32::from_bits(1),
            -2.0,
            2.0,
        ];
        sanitize_and_limit_f32(&mut samples);
        assert_eq!(samples, [0.0, 0.0, 0.0, 0.0, -1.0, 1.0]);
        assert_eq!(compute_rms_peak_dbfs(&[]), (-120.0, -120.0));
        assert_eq!(compute_rms_peak_dbfs(&[-1.0, 1.0]), (0.0, 0.0));
    }

    #[test]
    fn wire_formats_use_little_endian_pcm() {
        let input = [-1.0, -0.25, 0.0, 0.5, 1.0];
        let mut output = [0.0; 5];
        let mut bytes = [0; 20];
        for (format, tolerance) in [
            (SampleFormat::F32, 0.0),
            (SampleFormat::S24Packed, 1.0 / 8_388_608.0),
            (SampleFormat::S16, 1.5 / 32_768.0),
        ] {
            let wire = &mut bytes[..5 * format.bytes_per_sample()];
            pack_f32_to_wire(format, &input, wire, &mut TpdfDither::default());
            match format {
                SampleFormat::F32 => assert_eq!(&wire[..4], &(-1.0f32).to_le_bytes()),
                SampleFormat::S24Packed => assert_eq!(&wire[..3], &[0, 0, 128]),
                SampleFormat::S16 => assert_eq!(&wire[..2], &i16::MIN.to_le_bytes()),
            }
            unpack_wire_to_f32(format, wire, &mut output);
            for (actual, expected) in output.into_iter().zip(input) {
                assert!((actual - expected).abs() <= tolerance);
            }
        }
    }

    #[test]
    fn downmix_slice_handles_mono_surround_and_partial_frames() {
        let mut output = [0.0; 4];
        downmix_to_stereo_f32_into(&[0.5, -0.25], 1, &mut output);
        assert_eq!(output, [0.5, 0.5, -0.25, -0.25]);
        downmix_to_stereo_f32_into(&[0.5, -0.5, 1.0, 1.0], 3, &mut output);
        assert_eq!(output, [2.0 / 3.0, 0.0, 0.0, 0.0]);
    }
}
