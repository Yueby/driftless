use driftless_core::protocol::{AudioFormat, MediaHeader, MediaTransport};
use std::collections::VecDeque;
use std::fs::{self, OpenOptions};
use std::io::{self, BufWriter, Write};
use std::path::{Path, PathBuf};
use std::time::{SystemTime, UNIX_EPOCH};

const TRACE_SECONDS: usize = 120;
const MAX_TRACE_PACKETS: usize = 96_000;
const RETAINED_FILES: usize = 5;

#[derive(Clone, Copy)]
pub(crate) struct TraceConfig {
    pub format: AudioFormat,
    pub transport: MediaTransport,
    pub output_rate: u32,
    pub output_burst: usize,
    pub base_target_ms: f64,
    pub adaptive: bool,
    pub screen_off: bool,
}

#[derive(Clone, Copy)]
pub(crate) struct PacketSample {
    pub arrival_us: u64,
    pub header: MediaHeader,
    pub jitter_us: Option<u64>,
}

#[derive(Clone, Copy)]
pub(crate) struct StateSample {
    pub time_us: u64,
    pub target_ms: f64,
    pub jitter_buffer_ms: f64,
    pub sink_queue_ms: f64,
    pub underruns: u64,
    pub p99_ms: f64,
}

#[derive(Clone)]
pub(crate) struct LatencyTrace {
    config: TraceConfig,
    packet_capacity: usize,
    packets: VecDeque<PacketSample>,
    states: VecDeque<StateSample>,
}

impl LatencyTrace {
    pub fn new(config: TraceConfig) -> Self {
        let packet_rate = (config.format.sample_rate as usize)
            .div_ceil(usize::from(config.format.frames_per_packet));
        let copies = if config.transport == MediaTransport::Udp {
            2
        } else {
            1
        };
        let packet_capacity = packet_rate
            .saturating_mul(TRACE_SECONDS * copies)
            .min(MAX_TRACE_PACKETS);
        Self {
            config,
            packet_capacity,
            packets: VecDeque::with_capacity(packet_capacity),
            states: VecDeque::with_capacity(TRACE_SECONDS),
        }
    }

    pub fn record_packet(&mut self, sample: PacketSample) {
        if self.packets.len() == self.packet_capacity {
            self.packets.pop_front();
        }
        self.packets.push_back(sample);
    }

    pub fn record_state(&mut self, sample: StateSample) {
        if self
            .states
            .back()
            .is_some_and(|last| sample.time_us - last.time_us < 1_000_000)
        {
            return;
        }
        let cutoff = sample
            .time_us
            .saturating_sub(TRACE_SECONDS as u64 * 1_000_000);
        while self
            .packets
            .front()
            .is_some_and(|packet| packet.arrival_us < cutoff)
        {
            self.packets.pop_front();
        }
        if self.states.len() == TRACE_SECONDS {
            self.states.pop_front();
        }
        self.states.push_back(sample);
    }

    fn write_csv(&self, mut out: impl Write) -> io::Result<()> {
        let config = self.config;
        writeln!(out, "driftless_latency_trace,1")?;
        writeln!(out, "source_rate,frames_per_packet,sample_bytes,transport,output_rate,output_burst,base_target_ms,adaptive,screen_off")?;
        writeln!(
            out,
            "{},{},{},{},{},{},{},{},{}",
            config.format.sample_rate,
            config.format.frames_per_packet,
            config.format.sample_format.bytes_per_sample(),
            config.transport.as_str(),
            config.output_rate,
            config.output_burst,
            config.base_target_ms,
            config.adaptive,
            config.screen_off
        )?;
        writeln!(
            out,
            "arrival_us,seq,sample_counter,tx_timestamp_us,flags,jitter_us"
        )?;
        for packet in &self.packets {
            let header = packet.header;
            write!(
                out,
                "{},{},{},{},{},",
                packet.arrival_us,
                header.seq,
                header.sample_counter,
                header.tx_timestamp_us,
                header.flags
            )?;
            if let Some(jitter_us) = packet.jitter_us {
                write!(out, "{jitter_us}")?;
            }
            writeln!(out)?;
        }
        writeln!(
            out,
            "time_us,adaptive_target_ms,jitter_buffer_ms,sink_queue_ms,underruns,p99_ms"
        )?;
        for state in &self.states {
            writeln!(
                out,
                "{},{},{},{},{},{}",
                state.time_us,
                state.target_ms,
                state.jitter_buffer_ms,
                state.sink_queue_ms,
                state.underruns,
                state.p99_ms
            )?;
        }
        out.flush()
    }

    pub fn export(&self, path: Option<PathBuf>, trace_dir: Option<&Path>) -> io::Result<PathBuf> {
        let stamp = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map_err(io::Error::other)?
            .as_nanos();
        let managed = path.is_none();
        let path = match path {
            Some(path) => path,
            None => {
                let dir = trace_dir.ok_or_else(|| {
                    io::Error::new(
                        io::ErrorKind::NotFound,
                        "engine storage directory is unavailable",
                    )
                })?;
                fs::create_dir_all(dir)?;
                let mut stamp = stamp;
                loop {
                    let path = dir.join(format!("latency-{stamp}.csv"));
                    if !path.try_exists()? {
                        break path;
                    }
                    stamp += 1;
                }
            }
        };
        let dir = path.parent().unwrap_or_else(|| Path::new(""));
        let temporary = dir.join(format!(".latency-{stamp}.tmp"));
        let file = OpenOptions::new()
            .write(true)
            .create_new(true)
            .open(&temporary)?;
        let result = self
            .write_csv(BufWriter::new(file))
            .and_then(|()| fs::rename(&temporary, &path));
        if result.is_err() {
            let _ = fs::remove_file(&temporary);
        }
        result?;
        if managed {
            prune(dir)?;
        }
        Ok(path)
    }
}

fn prune(dir: &Path) -> io::Result<()> {
    let mut files = Vec::new();
    for entry in fs::read_dir(dir)? {
        let entry = entry?;
        if entry.file_type()?.is_file() {
            let name = entry.file_name();
            if let Some(stamp) = name.to_str().and_then(|name| {
                name.strip_prefix("latency-")?
                    .strip_suffix(".csv")?
                    .parse::<u128>()
                    .ok()
            }) {
                files.push((stamp, entry.path()));
            }
        }
    }
    files.sort_unstable_by(|left, right| right.0.cmp(&left.0));
    for (_, path) in files.into_iter().skip(RETAINED_FILES) {
        fs::remove_file(path)?;
    }
    Ok(())
}
