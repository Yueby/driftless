use crate::conceal::Concealer;
use crate::protocol::{flags, AudioFormat, MediaHeader, MediaTransport, SampleFormat};
use crate::stats::RecentJitter;
use crate::sync::{
    AdaptiveJitterController, BufferProfile, ClockDriftController, JitterBuffer, PopResult,
    PushResult, MAX_ADAPTIVE_TARGET_MS,
};
use std::collections::HashSet;
use std::f64::consts::TAU;
use std::io::{self, BufRead};

const TICK_US: u64 = 1_000;
const JITTER_POLL_US: u64 = 50_000;
const RATE: u32 = 48_000;

#[derive(Clone, Copy)]
struct Config {
    format: AudioFormat,
    transport: MediaTransport,
    output_rate: u32,
    output_burst: usize,
    base_target_ms: f64,
    adaptive: bool,
    screen_off: bool,
}

impl Default for Config {
    fn default() -> Self {
        Self {
            format: AudioFormat {
                sample_rate: RATE,
                frames_per_packet: AudioFormat::recommended_frames_per_packet(
                    RATE,
                    2,
                    SampleFormat::S24Packed,
                ),
                channels: 2,
                sample_format: SampleFormat::S24Packed,
            },
            transport: MediaTransport::Udp,
            output_rate: RATE,
            output_burst: 192,
            base_target_ms: BufferProfile::Balanced.target_ms(),
            adaptive: true,
            screen_off: false,
        }
    }
}

struct Arrival {
    time: u64,
    header: MediaHeader,
}

struct Input {
    config: Config,
    arrivals: Vec<Arrival>,
    duration_us: u64,
    lost: u64,
}

#[derive(Clone, Copy)]
enum Wifi {
    CleanLan,
    Typical,
    Aggregation,
    PowerSave,
    Mixed,
}

impl Wifi {
    const ALL: [Self; 5] = [
        Self::CleanLan,
        Self::Typical,
        Self::Aggregation,
        Self::PowerSave,
        Self::Mixed,
    ];

    fn name(self) -> &'static str {
        match self {
            Self::CleanLan => "Clean LAN",
            Self::Typical => "Typical 5 GHz",
            Self::Aggregation => "Bursty aggregation",
            Self::PowerSave => "Power save / beacon",
            Self::Mixed => "Mixed + 1% loss",
        }
    }
}

struct Rng(u64);

impl Rng {
    fn uniform(&mut self) -> f64 {
        self.0 ^= self.0 << 13;
        self.0 ^= self.0 >> 7;
        self.0 ^= self.0 << 17;
        ((self.0 >> 12) as f64 + 0.5) / (1_u64 << 52) as f64
    }
}

fn synthetic(profile: Wifi, seconds: u64) -> Input {
    let config = Config::default();
    let duration_us = seconds * 1_000_000;
    let packet_us = u64::from(config.format.frames_per_packet) * 1_000_000 / u64::from(RATE);
    let mut jitter_rng = Rng(0xd91d_55c6_7bb1_3b31);
    let mut hold_rng = Rng(0x65bb_d690_07a5_f9fe);
    let mut loss_rng = Rng(0x6989_90cd_f33e_902d);
    let mut holds = Vec::new();
    if matches!(profile, Wifi::Aggregation | Wifi::Mixed) {
        let mut start = 0;
        loop {
            // Exponential inter-event times for two aggregation events per second.
            start += (-hold_rng.uniform().ln() * 500_000.0) as u64 + 1;
            if start >= duration_us {
                break;
            }
            holds.push((
                start,
                start + 10_000 + (30_000.0 * hold_rng.uniform()) as u64,
            ));
        }
    }
    if matches!(profile, Wifi::PowerSave | Wifi::Mixed) {
        for start in (100_000..duration_us).step_by(100_000) {
            holds.push((
                start,
                start + 20_000 + (40_000.0 * hold_rng.uniform()) as u64,
            ));
        }
    }
    holds.sort_unstable();
    let mut holds = holds.into_iter().peekable();
    let mut hold_until = 0;
    let mut arrivals = Vec::new();
    let mut lost = 0;
    for (seq, tx) in (0..duration_us).step_by(packet_us as usize).enumerate() {
        while holds.peek().is_some_and(|&(start, _)| start <= tx) {
            hold_until = hold_until.max(holds.next().unwrap().1);
        }
        if matches!(profile, Wifi::Mixed) && loss_rng.uniform() < 0.01 {
            lost += 1;
            continue;
        }
        let delay = if matches!(profile, Wifi::CleanLan) {
            1_000.0 + 500.0 * jitter_rng.uniform()
        } else {
            let base = 2_000.0 + 2_000.0 * jitter_rng.uniform();
            let normal =
                (-2.0 * jitter_rng.uniform().ln()).sqrt() * (TAU * jitter_rng.uniform()).cos();
            base + 750.0 * (0.9 * normal).exp()
        };
        arrivals.push(Arrival {
            time: if tx < hold_until {
                hold_until + 3_000
            } else {
                tx + delay as u64
            },
            header: silent_header(
                seq as u32,
                seq as u64 * u64::from(config.format.frames_per_packet),
                tx as u32,
                0,
            ),
        });
    }
    arrivals.sort_by_key(|arrival| arrival.time);
    Input {
        config,
        arrivals,
        duration_us,
        lost,
    }
}

fn silent_header(
    seq: u32,
    sample_counter: u64,
    tx_timestamp_us: u32,
    recorded_flags: u8,
) -> MediaHeader {
    MediaHeader {
        flags: recorded_flags | flags::SILENCE,
        stream_id: 1,
        format_gen: 1,
        payload_len: 0,
        seq,
        sample_counter,
        tx_timestamp_us,
    }
}

struct Report {
    mean_ms: f64,
    p50_ms: f64,
    p99_ms: f64,
    mean_target_ms: f64,
    underruns: u64,
    lost: u64,
    late: u64,
    catch_up_secs: f64,
    hard_drops: u64,
    /// Time the output callbacks found the sink without a full burst of audio.
    dry_ms: f64,
    concealed_episodes: u64,
    concealed_ms: f64,
}

fn simulate(input: &Input) -> Report {
    simulate_observing(input, |_, _, _| {})
}

fn simulate_observing(input: &Input, mut observe: impl FnMut(u64, f64, f64)) -> Report {
    let config = input.config;
    let frame_ms = |frames: usize, rate: u32| frames as f64 * 1_000.0 / f64::from(rate);
    let mut adaptive = AdaptiveJitterController::for_transport(
        config.base_target_ms,
        config.adaptive,
        config.transport,
    );
    adaptive.set_screen_off(config.screen_off);
    let mut applied = adaptive.effective_target_ms();
    let mut buffer = JitterBuffer::new(config.format, 1, applied);
    let mut drift =
        ClockDriftController::new(config.format.sample_rate, config.output_rate, applied);
    let mut recent = RecentJitter::default();
    let mut arrival = input.arrivals.iter().peekable();
    let mut p99 = 0.0;
    let mut late = 0;
    let mut catch_up_secs = 0.0;
    let mut depths = Vec::new();
    let mut target_sum = 0.0;
    let mut sink_frames = 0;
    let mut sink_underruns = 0;
    let mut playing = false;
    let mut callback = 0_u64;
    let mut next_callback = 0;
    let out_block = config.output_burst.clamp(96, 256);
    let ring_target = (config.output_burst * 2).max(256);
    let mut input_remainder = 0.0;
    let mut samples = Vec::new();
    let mut concealer = Concealer::new(config.format.sample_rate);
    let conceal_enabled = std::env::var_os("DRIFTLESS_NO_CONCEAL").is_none();
    let mut dry_callbacks = 0_u64;
    for now in (0..input.duration_us).step_by(TICK_US as usize) {
        while next_callback <= now {
            if playing && sink_frames < config.output_burst {
                sink_underruns += 1;
            }
            if sink_frames < config.output_burst {
                dry_callbacks += 1;
            }
            sink_frames = sink_frames.saturating_sub(config.output_burst);
            callback += 1;
            next_callback =
                callback * config.output_burst as u64 * 1_000_000 / u64::from(config.output_rate);
        }
        while arrival.peek().is_some_and(|packet| packet.time <= now) {
            let packet = arrival.next().unwrap();
            match buffer.push_packet(&packet.header, &[], packet.time) {
                PushResult::Accepted if packet.header.flags & flags::DUPLICATE == 0 => {
                    recent.record(&packet.header, packet.time, config.transport);
                    drift.observe_packet(packet.header.sample_counter, packet.time);
                }
                PushResult::TooOld if packet.header.flags & flags::DUPLICATE == 0 => late += 1,
                _ => {}
            }
        }
        if now % JITTER_POLL_US == 0 {
            p99 = recent.sample_ms(now);
        }
        let dt = TICK_US as f64 / 1_000_000.0;
        let effective = adaptive.update_playout(dt, p99, &mut buffer, sink_underruns);
        if (effective - applied).abs() >= 0.5
            || (effective != applied && effective == adaptive.floor_ms())
        {
            applied = effective;
            buffer.set_target_buffer_ms(applied);
            drift.set_target_buffer_ms(applied);
        }
        let depth =
            |buffer: &JitterBuffer, sink| buffer.buffered_ms() + frame_ms(sink, config.output_rate);
        let ratio = drift.update_playout(
            &mut buffer,
            frame_ms(sink_frames, config.output_rate),
            (out_block * config.format.sample_rate as usize).div_ceil(config.output_rate as usize),
            dt,
            adaptive.catch_up_enabled(),
        );
        if drift.is_catching_up() {
            catch_up_secs += dt;
        }
        // Model ASRC frame accounting at the requested ratio. Skip the waveform
        // convolution, whose hardware-independent group delay is outside these depths.
        while sink_frames < ring_target {
            let input_frames = out_block as f64 / (drift.nominal_ratio() * ratio) + input_remainder;
            let frames = input_frames.floor().max(1.0) as usize;
            samples.resize(frames * 2, 0.0);
            let wanted = if concealer.in_episode() {
                frames * 2
            } else {
                frames
            };
            if conceal_enabled
                && buffer.buffered_frames() < wanted
                && buffer.is_playing()
                && concealer.can_conceal()
            {
                if sink_frames >= config.output_burst {
                    break;
                }
                if !concealer.in_episode() {
                    buffer.note_concealment();
                }
                concealer.conceal(&mut samples);
                input_remainder = input_frames - frames as f64;
                sink_frames += out_block;
                playing = true;
                continue;
            }
            if buffer.buffered_frames() < frames && (sink_frames != 0 || !buffer.is_playing()) {
                if sink_frames == 0 {
                    playing = false;
                }
                break;
            }
            match buffer.pop_frames(&mut samples) {
                PopResult::Playing => {
                    concealer.observe(&mut samples);
                    input_remainder = input_frames - frames as f64;
                    sink_frames += out_block;
                    playing = true;
                }
                PopResult::Underrun => {
                    drift.on_underrun();
                    input_remainder = 0.0;
                    playing = sink_frames != 0;
                    break;
                }
                PopResult::Buffering => {
                    playing = sink_frames != 0;
                    break;
                }
            }
        }
        let buffered_ms = depth(&buffer, sink_frames);
        observe(now, buffered_ms, applied);
        depths.push(buffered_ms);
        target_sum += applied;
    }
    depths.sort_unstable_by(f64::total_cmp);
    let count = depths.len();
    Report {
        mean_ms: depths.iter().sum::<f64>() / count as f64,
        p50_ms: depths[count.div_ceil(2) - 1],
        p99_ms: depths[count - count / 100 - 1],
        mean_target_ms: target_sum / count as f64,
        underruns: buffer.underruns() + sink_underruns,
        lost: input.lost,
        late,
        catch_up_secs,
        hard_drops: buffer.hard_drops(),
        dry_ms: dry_callbacks as f64 * frame_ms(config.output_burst, config.output_rate),
        concealed_episodes: concealer.episodes(),
        concealed_ms: frame_ms(
            concealer.concealed_frames() as usize,
            config.format.sample_rate,
        ),
    }
}

const VERSION: &str = "driftless_latency_trace,1";
const CONFIG_COLUMNS: &str = "source_rate,frames_per_packet,sample_bytes,transport,output_rate,output_burst,base_target_ms,adaptive,screen_off";
const PACKET_COLUMNS: &str = "arrival_us,seq,sample_counter,tx_timestamp_us,flags,jitter_us";
const STATE_COLUMNS: &str =
    "time_us,adaptive_target_ms,jitter_buffer_ms,sink_queue_ms,underruns,p99_ms";

fn invalid_trace() -> io::Error {
    io::Error::new(
        io::ErrorKind::InvalidData,
        "invalid Driftless latency trace",
    )
}

fn csv_value<T: std::str::FromStr>(value: &str) -> io::Result<T> {
    value.parse().map_err(|_| invalid_trace())
}

fn csv_row<const N: usize>(line: &str) -> io::Result<[&str; N]> {
    let mut fields = line.split(',');
    let mut row = [""; N];
    for field in &mut row {
        *field = fields.next().ok_or_else(invalid_trace)?;
    }
    if fields.next().is_some() {
        return Err(invalid_trace());
    }
    Ok(row)
}

fn load_trace(reader: impl BufRead) -> io::Result<Input> {
    let mut lines = reader.lines();
    let mut next = || lines.next().transpose()?.ok_or_else(invalid_trace);
    if next()? != VERSION || next()? != CONFIG_COLUMNS {
        return Err(invalid_trace());
    }
    let config_row = next()?;
    let [rate, frames, sample_bytes, transport, out_rate, burst, target, adaptive, screen_off] =
        csv_row(&config_row)?;
    let config = Config {
        format: AudioFormat {
            sample_rate: csv_value(rate)?,
            frames_per_packet: csv_value(frames)?,
            channels: 2,
            sample_format: match sample_bytes {
                "2" => SampleFormat::S16,
                "3" => SampleFormat::S24Packed,
                "4" => SampleFormat::F32,
                _ => return Err(invalid_trace()),
            },
        },
        transport: match transport {
            "udp" => MediaTransport::Udp,
            "usb_tcp" => MediaTransport::TcpFramed,
            _ => return Err(invalid_trace()),
        },
        output_rate: csv_value(out_rate)?,
        output_burst: csv_value(burst)?,
        base_target_ms: csv_value(target)?,
        adaptive: csv_value(adaptive)?,
        screen_off: csv_value(screen_off)?,
    };
    if config.format.sample_rate == 0
        || config.format.frames_per_packet == 0
        || config.output_rate == 0
        || !(1..=16_384).contains(&config.output_burst)
        || !config.base_target_ms.is_finite()
        || config.format.payload_bytes() > crate::protocol::MAX_SAFE_UDP_PAYLOAD
        || u64::from(config.format.sample_rate) > 64 * u64::from(config.output_rate)
        || next()? != PACKET_COLUMNS
    {
        return Err(invalid_trace());
    }
    let mut arrivals = Vec::new();
    let mut state_section = false;
    let mut last_state = 0;
    for line in lines {
        let line = line?;
        if line == STATE_COLUMNS {
            state_section = true;
        } else if state_section {
            let [time, _, _, _, _, _] = csv_row(&line)?;
            last_state = csv_value::<u64>(time)?.max(last_state);
        } else {
            let [time, seq, sample, tx, flags, _] = csv_row(&line)?;
            arrivals.push(Arrival {
                time: csv_value(time)?,
                header: silent_header(
                    csv_value(seq)?,
                    csv_value(sample)?,
                    csv_value(tx)?,
                    csv_value(flags)?,
                ),
            });
        }
    }
    if !state_section || arrivals.is_empty() {
        return Err(invalid_trace());
    }
    arrivals.sort_by_key(|arrival| arrival.time);
    let origin = arrivals[0].time;
    let duration_us = (last_state.max(arrivals.last().unwrap().time) - origin)
        .checked_add(TICK_US)
        .ok_or_else(invalid_trace)?;
    if duration_us > 125_000_000 {
        return Err(invalid_trace());
    }
    let first_seq = arrivals[0].header.seq;
    let mut seen = HashSet::new();
    for packet in &mut arrivals {
        packet.time -= origin;
        seen.insert(packet.header.seq.wrapping_sub(first_seq) as i32 as i64);
    }
    let span = seen.iter().max().unwrap() - seen.iter().min().unwrap() + 1;
    let lost = span as u64 - seen.len() as u64;
    Ok(Input {
        config,
        arrivals,
        duration_us,
        lost,
    })
}

#[test]
fn clean_lan_stays_near_floor_without_gaps() {
    let input = synthetic(Wifi::CleanLan, 3);
    let report = simulate(&input);
    let floor = input.config.base_target_ms;
    assert_eq!((report.underruns, report.lost, report.late), (0, 0, 0));
    assert!(
        (report.mean_ms - floor).abs() < 4.0,
        "mean was {}",
        report.mean_ms
    );
    assert!(report.p50_ms <= report.p99_ms);
    assert!(report.mean_target_ms >= floor && report.mean_target_ms <= MAX_ADAPTIVE_TARGET_MS);
}

#[test]
fn trace_replay_handles_timestamp_wrap_and_missing_sequences() {
    let trace = format!(
        "{VERSION}\n{CONFIG_COLUMNS}\n48000,120,3,udp,48000,192,24,true,false\n{PACKET_COLUMNS}\n\
         1000000,4294967295,120,4294967000,0,\n1005000,1,360,4704,0,0\n\
         {STATE_COLUMNS}\n1006000,24,5,0,0,0\n"
    );
    let input = load_trace(trace.as_bytes()).unwrap();
    assert_eq!((input.duration_us, input.lost), (7_000, 1));
    assert_eq!(input.arrivals[1].header.tx_timestamp_us, 4704);
    assert_eq!(simulate(&input).lost, 1);
}

#[test]
fn wifi_profiles_keep_latency_and_underruns_bounded() {
    for (profile, baseline_mean) in [(Wifi::CleanLan, 23.85), (Wifi::Typical, 24.18)] {
        let report = simulate(&synthetic(profile, 120));
        assert_eq!(report.underruns, 0, "{}", profile.name());
        assert!(
            (report.mean_ms - baseline_mean).abs() <= 1.0,
            "{}",
            profile.name()
        );
        assert_eq!((report.catch_up_secs, report.hard_drops), (0.0, 0));
    }
    let report = simulate(&synthetic(Wifi::Aggregation, 120));
    assert!(
        (report.p50_ms - report.mean_target_ms).abs() <= 8.0,
        "median {:.2} ms, applied mean {:.2} ms",
        report.p50_ms,
        report.mean_target_ms
    );
    assert!(
        report.underruns < 21,
        "bursty underruns: {}",
        report.underruns
    );
}

#[test]
fn wifi_queue_returns_to_target_after_burst_delivery() {
    const RELEASE_US: u64 = 3_000_000;
    for (held_us, recovery_us, expected_hard_drops) in
        [(25_000, 9_000_000, 0), (40_000, 250_000, 1)]
    {
        // Catch-up is limited to a few cents of pitch shift, so draining 25 ms takes seconds.
        let mut input = synthetic(Wifi::CleanLan, 16);
        // Start with a fixed delay on the link, then release the waiting audio
        // in one batch. The playout queue gains depth with no clock-rate change.
        for arrival in &mut input.arrivals {
            if arrival.time < RELEASE_US {
                arrival.time = (arrival.time + held_us).min(RELEASE_US);
            }
        }
        let mut highest_excess_ms = f64::NEG_INFINITY;
        let report = simulate_observing(&input, |now, depth, applied| {
            if now >= RELEASE_US + recovery_us {
                highest_excess_ms = highest_excess_ms.max(depth - applied);
            }
        });
        // Sampling the full sawtooth includes a whole packet and the output callback phase.
        assert!(
            highest_excess_ms <= 7.0,
            "{held_us} us: {highest_excess_ms:.2} ms excess"
        );
        assert_eq!(report.underruns, 0);
        assert_eq!(report.hard_drops, expected_hard_drops, "{held_us} us");
        if expected_hard_drops == 0 {
            assert!(report.catch_up_secs > 0.0);
        }
    }
}

#[test]
fn usb_tcp_batched_arrival_neither_starves_nor_fights_catch_up() {
    // TCP over USB delivers audio in 10 ms batches. Steady batching must not trigger catch-up.
    let mut input = synthetic(Wifi::CleanLan, 30);
    input.config.transport = MediaTransport::TcpFramed;
    for arrival in &mut input.arrivals {
        arrival.time = arrival.time.div_ceil(10_000) * 10_000;
    }
    let steady = simulate(&input);
    assert_eq!(steady.underruns, 0);
    assert_eq!((steady.catch_up_secs, steady.hard_drops), (0.0, 0));
    assert!(steady.mean_ms < 40.0, "mean {:.2} ms", steady.mean_ms);

    // A 25 ms USB stall releases its backlog in one go; catch-up drains it without dropping audio.
    const RELEASE_US: u64 = 3_000_000;
    for arrival in &mut input.arrivals {
        if arrival.time < RELEASE_US {
            arrival.time = (arrival.time + 25_000).min(RELEASE_US);
        }
    }
    let mut late_excess_ms = f64::NEG_INFINITY;
    let stalled = simulate_observing(&input, |now, depth, applied| {
        if now >= RELEASE_US + 9_000_000 {
            late_excess_ms = late_excess_ms.max(depth - applied);
        }
    });
    assert_eq!((stalled.underruns, stalled.hard_drops), (0, 0));
    assert!(stalled.catch_up_secs > 0.0);
    assert!(late_excess_ms <= 12.0, "{late_excess_ms:.2} ms excess");
}

fn print_report(name: &str, report: Report) {
    println!(
        "| {name:<19} | {:>7.2} | {:>7.2} | {:>7.2} | {:>9.2} | {:>9} | {:>4} | {:>4} | {:>10.2} | {:>10} |",
        report.mean_ms,
        report.p50_ms,
        report.p99_ms,
        report.mean_target_ms,
        report.underruns,
        report.lost,
        report.late,
        report.catch_up_secs,
        report.hard_drops
    );
}

#[test]
#[ignore = "replays several recorded traces (DRIFTLESS_LATENCY_TRACES, comma separated)"]
fn compare_traces() {
    let paths = std::env::var("DRIFTLESS_LATENCY_TRACES").expect("DRIFTLESS_LATENCY_TRACES");
    let (mut depth, mut underruns, mut dry, mut concealed, mut episodes, mut count) =
        (0.0, 0, 0.0, 0.0, 0, 0);
    println!("| Trace               | Mean ms |  P99 ms | Target ms | Underruns | Dry ms | Concealed (n / ms) | Catch-up s |");
    for path in paths.split(',') {
        let reader = io::BufReader::new(std::fs::File::open(path).expect("open latency trace"));
        let report = simulate(&load_trace(reader).expect("load latency trace"));
        let name = path.rsplit(['/', '\\']).next().unwrap_or(path);
        println!(
            "| {name:<19} | {:>7.2} | {:>7.2} | {:>9.2} | {:>9} | {:>6.0} | {:>6} / {:>8.0} | {:>10.1} |",
            report.mean_ms,
            report.p99_ms,
            report.mean_target_ms,
            report.underruns,
            report.dry_ms,
            report.concealed_episodes,
            report.concealed_ms,
            report.catch_up_secs
        );
        depth += report.mean_ms;
        underruns += report.underruns;
        dry += report.dry_ms;
        concealed += report.concealed_ms;
        episodes += report.concealed_episodes;
        count += 1;
    }
    println!(
        "TOTAL mean depth {:.2} ms, underruns {underruns}, dry {dry:.0} ms, concealed {episodes} episodes / {concealed:.0} ms over {count} traces",
        depth / f64::from(count)
    );
}

#[test]
#[ignore = "prints the 120-second offline jitter baseline and optionally replays a CSV"]
fn baseline() {
    println!("| Profile             | Mean ms |  P50 ms |  P99 ms | Target ms | Underruns | Lost | Late | Catch-up s | Hard drops |");
    println!("|---------------------|---------|---------|---------|-----------|-----------|------|------|------------|------------|");
    for profile in Wifi::ALL {
        print_report(profile.name(), simulate(&synthetic(profile, 120)));
    }
    if let Some(path) = std::env::var_os("DRIFTLESS_LATENCY_TRACE") {
        let reader = io::BufReader::new(std::fs::File::open(path).expect("open latency trace"));
        print_report(
            "Recorded trace",
            simulate(&load_trace(reader).expect("load latency trace")),
        );
    }
}
