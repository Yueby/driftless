use crate::protocol::{MediaHeader, MediaTransport};
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;

#[derive(Clone, Copy, Debug, Default, Deserialize, Serialize)]
pub struct IntervalStats {
    pub count: u64,
    pub min_ms: f64,
    pub p50_ms: f64,
    pub p95_ms: f64,
    pub p99_ms: f64,
    pub max_ms: f64,
}

#[derive(Clone, Copy, Debug, Default, Deserialize, Serialize)]
pub struct JitterPercentiles {
    pub p50_ms: f64,
    pub p95_ms: f64,
    pub p99_ms: f64,
    pub p99_9_ms: f64,
    pub max_ms: f64,
}

pub struct IntervalHistogram {
    bins: Vec<u64>,
    count: u64,
    min_us: u64,
    max_us: u64,
}

impl Default for IntervalHistogram {
    fn default() -> Self {
        Self {
            bins: vec![0; 4096 + (64 - 12) * 256],
            count: 0,
            min_us: u64::MAX,
            max_us: 0,
        }
    }
}

impl IntervalHistogram {
    fn clear(&mut self) {
        self.bins.fill(0);
        self.count = 0;
        self.min_us = u64::MAX;
        self.max_us = 0;
    }

    pub fn record_us(&mut self, micros: u64) {
        let index = if micros < 4096 {
            micros as usize
        } else {
            let exponent = micros.ilog2() as usize;
            let mantissa = (micros >> (exponent - 8)) as usize - 256;
            4096 + (exponent - 12) * 256 + mantissa
        };
        self.bins[index] += 1;
        self.count += 1;
        self.min_us = self.min_us.min(micros);
        self.max_us = self.max_us.max(micros);
    }

    fn quantiles(&self, fractions: [f64; 4]) -> [f64; 4] {
        let mut result = [0.0; 4];
        let ranks = fractions.map(|p| (p * self.count as f64).ceil() as u64);
        let mut seen = 0;
        let mut index = 0;
        for (bin, &count) in self
            .bins
            .iter()
            .enumerate()
            .filter(|(_, count)| **count != 0)
        {
            let micros = if bin < 4096 {
                bin as u64
            } else {
                let scaled = bin - 4096;
                ((256 + scaled % 256) as u64) << (4 + scaled / 256)
            };
            seen += count;
            while index < ranks.len() && seen >= ranks[index] {
                result[index] = micros as f64 / 1000.0;
                index += 1;
            }
            if index == ranks.len() {
                break;
            }
        }
        result
    }

    pub fn summary(&self) -> IntervalStats {
        let [_, p50_ms, p95_ms, p99_ms] = self.quantiles([0.0, 0.5, 0.95, 0.99]);
        IntervalStats {
            count: self.count,
            min_ms: if self.count == 0 {
                0.0
            } else {
                self.min_us as f64 / 1000.0
            },
            p50_ms,
            p95_ms,
            p99_ms,
            max_ms: self.max_ms(),
        }
    }

    fn jitter(&self) -> JitterPercentiles {
        let [p50_ms, p95_ms, p99_ms, p99_9_ms] = self.quantiles([0.5, 0.95, 0.99, 0.999]);
        JitterPercentiles {
            p50_ms,
            p95_ms,
            p99_ms,
            p99_9_ms,
            max_ms: self.max_ms(),
        }
    }

    fn max_ms(&self) -> f64 {
        self.max_us as f64 / 1000.0
    }
}

#[derive(Clone, Copy, Debug, Default, Deserialize, Serialize)]
pub struct JitterReport {
    pub packets_received: u64,
    pub packets_lost: u64,
    pub out_of_order: u64,
    pub arrival_intervals: IntervalStats,
    /// Absolute change between consecutive arrival intervals, normalized for sequence gaps.
    pub inter_arrival_jitter: JitterPercentiles,
    /// Absolute change in transit time between successive in-order observations.
    pub transit_jitter: JitterPercentiles,
    pub max_gap_ms: f64,
    pub clock_skew_ppm: Option<f64>,
}

const JITTER_WINDOWS: usize = 9;
const JITTER_WINDOW_US: u64 = 1_000_000;
const JITTER_BIN_US: u64 = 250;
const STALL_US: u64 = 40_000;
// The final bin includes delays beyond the adaptive controller's target cap.
const JITTER_BINS: usize = (60_000 / JITTER_BIN_US) as usize + 1;

struct JitterWindow {
    second: u64,
    bins: [u32; JITTER_BINS],
}

/// Recent jitter for buffer adaptation, independent of the cumulative diagnostics.
pub struct RecentJitter {
    windows: [JitterWindow; JITTER_WINDOWS],
    previous: Option<(u32, u32, u64)>,
    stall_us: u64,
}

impl Default for RecentJitter {
    fn default() -> Self {
        Self {
            windows: std::array::from_fn(|_| JitterWindow {
                second: 0,
                bins: [0; JITTER_BINS],
            }),
            previous: None,
            stall_us: 0,
        }
    }
}

impl RecentJitter {
    /// Returns the unquantized jitter sample, if this packet contributes one.
    pub fn record(
        &mut self,
        header: &MediaHeader,
        rx_us: u64,
        transport: MediaTransport,
    ) -> Option<u64> {
        let tx_us = header.tx_timestamp_us;
        let current = (header.seq, tx_us, rx_us);
        let Some((last_seq, last_tx_us, last_rx_us)) = self.previous else {
            self.previous = Some(current);
            return None;
        };
        if header.seq.wrapping_sub(last_seq) as i32 <= 0 {
            return None;
        }
        let tcp = transport == MediaTransport::TcpFramed;
        let rx_delta = rx_us.saturating_sub(last_rx_us);
        // TCP frames drained together share a timestamp. Compare the starts of bursts
        // so the delivery gap and the sender's elapsed time cover the same packets.
        if tcp && rx_delta == 0 {
            return None;
        }
        self.previous = Some(current);
        let tx_delta = u64::from(tx_us.wrapping_sub(last_tx_us));
        let late_us = rx_delta.saturating_sub(tx_delta);
        let jitter_us = if tcp {
            late_us
        } else {
            rx_delta.abs_diff(tx_delta)
        };
        if late_us >= STALL_US {
            self.stall_us = self.stall_us.max(late_us);
        }

        let second = rx_us / JITTER_WINDOW_US;
        let window = &mut self.windows[(second % JITTER_WINDOWS as u64) as usize];
        if window.second != second {
            window.second = second;
            window.bins.fill(0);
        }
        let bin = (jitter_us / JITTER_BIN_US).min((JITTER_BINS - 1) as u64) as usize;
        window.bins[bin] += 1;
        Some(jitter_us)
    }

    pub fn sample_ms(&mut self, now_us: u64) -> f64 {
        let second = now_us / JITTER_WINDOW_US;
        let oldest = second.saturating_sub(JITTER_WINDOWS as u64 - 1);
        let mut bins = [0; JITTER_BINS];
        for window in &self.windows {
            if (oldest..=second).contains(&window.second) {
                for (total, count) in bins.iter_mut().zip(&window.bins) {
                    *total += count;
                }
            }
        }
        let count = bins.iter().sum::<u32>();
        let mut rank = count - count / 100;
        let p99_bin = bins
            .iter()
            .position(|&count| {
                rank = rank.saturating_sub(count);
                rank == 0
            })
            .unwrap_or(0);
        let p99_us = p99_bin as u64 * JITTER_BIN_US;
        // A single stall can fall above p99 in a full window. Include it once so
        // adaptation can react when traffic resumes even before an underrun is reported.
        let stall_us = std::mem::take(&mut self.stall_us);
        p99_us.max(stall_us) as f64 / 1000.0
    }
}

#[derive(Default)]
pub struct JitterStatsTracker {
    received: u64,
    missing: BTreeMap<u64, u64>,
    bounded_missing: Option<Box<[Option<u64>]>>,
    lost: u64,
    out_of_order: u64,
    highest: Option<(u32, u64, u32, u64)>,
    last_arrival: Option<u64>,
    previous_normalized_interval: Option<u64>,
    arrival: IntervalHistogram,
    inter_arrival: IntervalHistogram,
    transit: IntervalHistogram,
    max_gap_us: u64,
    regression: Regression,
    elapsed_tx_us: u64,
    first_rx_us: u64,
}

impl JitterStatsTracker {
    /// Preallocates storage for loss recovery within the given sequence window.
    /// Older gaps still count toward loss but can no longer be recovered.
    pub fn bounded(window: usize) -> Self {
        Self {
            bounded_missing: Some(vec![None; window.max(1)].into_boxed_slice()),
            ..Self::default()
        }
    }

    pub fn reset(&mut self) {
        self.received = 0;
        self.missing.clear();
        if let Some(missing) = &mut self.bounded_missing {
            missing.fill(None);
        }
        self.lost = 0;
        self.out_of_order = 0;
        self.highest = None;
        self.last_arrival = None;
        self.previous_normalized_interval = None;
        self.arrival.clear();
        self.inter_arrival.clear();
        self.transit.clear();
        self.max_gap_us = 0;
        self.regression = Regression::default();
        self.elapsed_tx_us = 0;
        self.first_rx_us = 0;
    }

    pub fn record(&mut self, seq: u32, tx_timestamp_us: u32, rx_timestamp_us: u64) {
        self.received += 1;
        if let Some(previous) = self.last_arrival.replace(rx_timestamp_us) {
            let interval = rx_timestamp_us.saturating_sub(previous);
            self.max_gap_us = self.max_gap_us.max(interval);
            self.arrival.record_us(interval);
        }
        let Some((last_seq, extended, last_tx, last_rx)) = self.highest else {
            self.highest = Some((seq, u32::MAX as u64, tx_timestamp_us, rx_timestamp_us));
            self.first_rx_us = rx_timestamp_us;
            self.regression.push(0.0, 0.0);
            return;
        };
        let delta = seq.wrapping_sub(last_seq) as i32;
        if delta <= 0 {
            self.out_of_order += 1;
            if let Some(late) = extended.checked_sub(u64::from(delta.unsigned_abs())) {
                self.recover(late, extended);
            }
            return;
        }
        let next = extended + delta as u64;
        if delta > 1 {
            self.lost += delta as u64 - 1;
            if let Some(missing) = &mut self.bounded_missing {
                let window = missing.len() as u64;
                for seq in (extended + 1).max(next.saturating_sub(window - 1))..next {
                    missing[(seq % window) as usize] = Some(seq);
                }
            } else {
                self.missing.insert(extended + 1, next - 1);
            }
        }
        // Gaps older than half a sequence cycle can no longer be recovered
        // unambiguously, but still count toward the total loss.
        let oldest = next.saturating_sub(i32::MAX as u64);
        while self
            .missing
            .first_key_value()
            .is_some_and(|(_, end)| *end < oldest)
        {
            self.missing.pop_first();
        }
        let tx_delta = u64::from(tx_timestamp_us.wrapping_sub(last_tx));
        let rx_delta = rx_timestamp_us.saturating_sub(last_rx);
        let normalized = rx_delta / delta as u64;
        if let Some(previous) = self.previous_normalized_interval.replace(normalized) {
            self.inter_arrival.record_us(normalized.abs_diff(previous));
        }
        self.transit.record_us(tx_delta.abs_diff(rx_delta));
        self.elapsed_tx_us += tx_delta;
        self.regression.push(
            rx_timestamp_us.saturating_sub(self.first_rx_us) as f64,
            self.elapsed_tx_us as f64,
        );
        self.highest = Some((seq, next, tx_timestamp_us, rx_timestamp_us));
    }

    fn recover(&mut self, seq: u64, highest: u64) {
        if let Some(missing) = &mut self.bounded_missing {
            let window = missing.len() as u64;
            let entry = &mut missing[(seq % window) as usize];
            if highest - seq < window && *entry == Some(seq) {
                *entry = None;
                self.lost -= 1;
            }
            return;
        }
        let Some((&start, &end)) = self.missing.range(..=seq).next_back() else {
            return;
        };
        if seq > end {
            return;
        }
        self.missing.remove(&start);
        self.lost -= 1;
        if seq > start {
            self.missing.insert(start, seq - 1);
        }
        if seq < end {
            self.missing.insert(seq + 1, end);
        }
    }

    pub fn report(&self) -> JitterReport {
        JitterReport {
            packets_received: self.received,
            packets_lost: self.lost,
            out_of_order: self.out_of_order,
            arrival_intervals: self.arrival.summary(),
            inter_arrival_jitter: self.inter_arrival.jitter(),
            transit_jitter: self.transit.jitter(),
            max_gap_ms: self.max_gap_us as f64 / 1000.0,
            clock_skew_ppm: self.regression.ppm(),
        }
    }
}

#[derive(Default)]
struct Regression {
    count: u64,
    mean_x: f64,
    mean_y: f64,
    variance: f64,
    covariance: f64,
}

impl Regression {
    fn push(&mut self, x: f64, y: f64) {
        self.count += 1;
        let dx = x - self.mean_x;
        let dy = y - self.mean_y;
        self.mean_x += dx / self.count as f64;
        self.mean_y += dy / self.count as f64;
        self.variance += dx * (x - self.mean_x);
        self.covariance += dx * (y - self.mean_y);
    }

    fn ppm(&self) -> Option<f64> {
        (self.variance > 0.0).then(|| (self.covariance / self.variance - 1.0) * 1e6)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn bounded_loss_tracking_recovers_only_recent_gaps() {
        let mut tracker = JitterStatsTracker::bounded(4);
        tracker.record(u32::MAX, 0, 0);
        tracker.record(6, 7_000, 7_000);
        for late in [0, 4, 4, 5] {
            tracker.record(late, 5_000, 8_000);
        }
        assert_eq!(tracker.report().packets_lost, 4);
        tracker.reset();
        tracker.record(1, 0, 0);
        assert_eq!(tracker.report().packets_lost, 0);
        assert_eq!(tracker.report().packets_received, 1);
    }

    #[test]
    fn estimates_50_ppm_through_timestamp_wrap() {
        let mut tracker = JitterStatsTracker::default();
        for seq in 0..1000 {
            let tx = (u32::MAX - 500).wrapping_add(seq * 20_001);
            tracker.record(seq, tx, u64::from(seq) * 20_000);
        }
        let report = tracker.report();
        assert!((report.clock_skew_ppm.unwrap() - 50.0).abs() < 0.001);
        assert_eq!(report.transit_jitter.p99_9_ms, 0.001);
        assert!((report.arrival_intervals.p95_ms - 20.0).abs() < 0.064);
        assert_eq!(report.inter_arrival_jitter.p99_ms, 0.0);
    }

    #[test]
    fn reports_jitter_and_recovers_late_packets_once() {
        let mut tracker = JitterStatsTracker::default();
        for (seq, tx, rx) in [
            (u32::MAX, 0, 0),
            (0, 4000, 5000),
            (2, 12000, 13000),
            (1, 8000, 14000),
            (1, 8000, 15000),
        ] {
            tracker.record(seq, tx, rx);
        }
        let report = tracker.report();
        assert_eq!(report.packets_received, 5);
        assert_eq!(report.packets_lost, 0);
        assert_eq!(report.out_of_order, 2);
        assert_eq!(report.transit_jitter.p50_ms, 0.0);
        assert_eq!(report.transit_jitter.p99_ms, 1.0);
        assert_eq!(report.inter_arrival_jitter.p99_9_ms, 1.0);
        assert_eq!(report.max_gap_ms, 8.0);
    }
}
