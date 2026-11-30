use serde::{Deserialize, Serialize};
use std::io::{self, Read, Write};
use thiserror::Error;

pub const MEDIA_MAGIC: [u8; 2] = *b"DL";
pub const PROTOCOL_VERSION: u8 = 1;
pub const MEDIA_HEADER_LEN: usize = 28;
pub const AEAD_TAG_LEN: usize = 16;
pub const MAX_SAFE_UDP_PAYLOAD: usize = 1360;
pub const MAX_CONTROL_JSON_LEN: usize = 64 * 1024;
pub const TCP_MEDIA_FRAME_FLAG: u32 = 0x8000_0000;
pub const MAX_TCP_MEDIA_FRAME_LEN: usize = MEDIA_HEADER_LEN + MAX_SAFE_UDP_PAYLOAD + AEAD_TAG_LEN;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum TcpFrameHeader {
    Control(usize),
    Media(usize),
}

pub fn encode_tcp_media_prefix(len: usize) -> Result<[u8; 4], ProtocolError> {
    if len > MAX_TCP_MEDIA_FRAME_LEN {
        return Err(ProtocolError::Length);
    }
    Ok((TCP_MEDIA_FRAME_FLAG | len as u32).to_le_bytes())
}

pub fn decode_tcp_frame_header(prefix: [u8; 4]) -> Result<TcpFrameHeader, ProtocolError> {
    let raw = u32::from_le_bytes(prefix);
    let len = (raw & !TCP_MEDIA_FRAME_FLAG) as usize;
    match raw & TCP_MEDIA_FRAME_FLAG != 0 {
        true if len <= MAX_TCP_MEDIA_FRAME_LEN => Ok(TcpFrameHeader::Media(len)),
        false if len <= MAX_CONTROL_JSON_LEN => Ok(TcpFrameHeader::Control(len)),
        _ => Err(ProtocolError::Length),
    }
}

pub mod flags {
    pub const SILENCE: u8 = 1 << 0;
    pub const DISCONTINUITY: u8 = 1 << 1;
    pub const DUPLICATE: u8 = 1 << 2;
    pub const ENCRYPTED: u8 = 1 << 3;
    pub const PROBE: u8 = 1 << 4;
}

#[derive(Debug, Error)]
pub enum ProtocolError {
    #[error("invalid frame length")]
    Length,
    #[error("invalid media magic")]
    Magic,
    #[error("unsupported media protocol version {0}")]
    Version(u8),
    #[error("invalid control JSON: {0}")]
    Json(#[from] serde_json::Error),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct MediaHeader {
    pub flags: u8,
    pub stream_id: u32,
    pub format_gen: u16,
    pub payload_len: u16,
    pub seq: u32,
    pub sample_counter: u64,
    pub tx_timestamp_us: u32,
}

impl MediaHeader {
    pub fn encode(self, out: &mut [u8]) -> Result<(), ProtocolError> {
        if out.len() < MEDIA_HEADER_LEN || usize::from(self.payload_len) > MAX_SAFE_UDP_PAYLOAD {
            return Err(ProtocolError::Length);
        }
        out[0..2].copy_from_slice(&MEDIA_MAGIC);
        out[2] = PROTOCOL_VERSION;
        out[3] = self.flags;
        out[4..8].copy_from_slice(&self.stream_id.to_le_bytes());
        out[8..10].copy_from_slice(&self.format_gen.to_le_bytes());
        out[10..12].copy_from_slice(&self.payload_len.to_le_bytes());
        out[12..16].copy_from_slice(&self.seq.to_le_bytes());
        out[16..24].copy_from_slice(&self.sample_counter.to_le_bytes());
        out[24..28].copy_from_slice(&self.tx_timestamp_us.to_le_bytes());
        Ok(())
    }

    pub fn decode(packet: &[u8]) -> Result<Self, ProtocolError> {
        if packet.len() < MEDIA_HEADER_LEN {
            return Err(ProtocolError::Length);
        }
        if packet[0..2] != MEDIA_MAGIC {
            return Err(ProtocolError::Magic);
        }
        if packet[2] != PROTOCOL_VERSION {
            return Err(ProtocolError::Version(packet[2]));
        }
        let payload_len = u16::from_le_bytes(packet[10..12].try_into().unwrap());
        let payload_end = MEDIA_HEADER_LEN + usize::from(payload_len);
        let encrypted = packet[3] & flags::ENCRYPTED != 0;
        if usize::from(payload_len) > MAX_SAFE_UDP_PAYLOAD
            || !(packet.len() == payload_end + AEAD_TAG_LEN
                || !encrypted && packet.len() == payload_end)
        {
            return Err(ProtocolError::Length);
        }
        Ok(Self {
            flags: packet[3],
            stream_id: u32::from_le_bytes(packet[4..8].try_into().unwrap()),
            format_gen: u16::from_le_bytes(packet[8..10].try_into().unwrap()),
            payload_len,
            seq: u32::from_le_bytes(packet[12..16].try_into().unwrap()),
            sample_counter: u64::from_le_bytes(packet[16..24].try_into().unwrap()),
            tx_timestamp_us: u32::from_le_bytes(packet[24..28].try_into().unwrap()),
        })
    }
}

#[derive(Clone, Copy, Debug, Deserialize, Serialize, PartialEq, Eq)]
pub enum SampleFormat {
    S24Packed,
    F32,
    S16,
}

impl SampleFormat {
    pub const fn bytes_per_sample(self) -> usize {
        match self {
            Self::S24Packed => 3,
            Self::F32 => 4,
            Self::S16 => 2,
        }
    }
}

#[derive(Clone, Copy, Debug, Deserialize, Serialize, PartialEq, Eq)]
pub struct AudioFormat {
    pub sample_rate: u32,
    pub channels: u16,
    pub sample_format: SampleFormat,
    pub frames_per_packet: u16,
}

impl AudioFormat {
    pub const fn bytes_per_frame(self) -> usize {
        self.channels as usize * self.sample_format.bytes_per_sample()
    }

    pub const fn payload_bytes(self) -> usize {
        self.bytes_per_frame()
            .saturating_mul(self.frames_per_packet as usize)
    }

    /// Returns 0 if the format cannot fit the minimum 32 frames in one packet.
    pub fn recommended_frames_per_packet(
        sample_rate: u32,
        channels: u16,
        sample_format: SampleFormat,
    ) -> u16 {
        let bytes_per_frame = usize::from(channels) * sample_format.bytes_per_sample();
        if sample_rate == 0 || bytes_per_frame == 0 || bytes_per_frame > MAX_SAFE_UDP_PAYLOAD / 32 {
            return 0;
        }
        let target_frames = (sample_rate.div_ceil(400) as usize).max(32);
        target_frames.min(MAX_SAFE_UDP_PAYLOAD / bytes_per_frame) as u16
    }
}

#[derive(Clone, Copy, Debug, Default, Deserialize, Serialize, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum MediaTransport {
    #[default]
    Udp,
    TcpFramed,
}

impl MediaTransport {
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Udp => "udp",
            Self::TcpFramed => "usb_tcp",
        }
    }
}

#[derive(Clone, Copy, Debug, Default, Deserialize, Serialize, PartialEq)]
pub struct LatencyBreakdown {
    pub wire_ms: f64,
    pub jitter_buffer_ms: f64,
    pub sink_queue_ms: f64,
    pub resampler_ms: f64,
    pub output_ms: f64,
    pub sender_ms: f64,
}

impl LatencyBreakdown {
    pub fn total_ms(self) -> f64 {
        self.sender_ms
            + self.wire_ms
            + self.jitter_buffer_ms
            + self.sink_queue_ms
            + self.resampler_ms
            + self.output_ms
    }
}

#[derive(Clone, Debug, Deserialize, Serialize, PartialEq)]
pub enum ControlMessage {
    Hello {
        version: u8,
    },
    NoiseHandshake {
        step: u8,
        payload_b64: String,
    },
    PairResult {
        accepted: bool,
        device_name: String,
        sas_code: Option<String>,
        reason: Option<String>,
    },
    Retry {
        reason: String,
    },
    FormatNegotiate {
        format: AudioFormat,
        mtu: u16,
        format_gen: u16,
        #[serde(default)]
        media_transport: MediaTransport,
    },
    FormatAck {
        accepted: bool,
        format_gen: u16,
        udp_port: u16,
        device_sample_rate: u32,
        device_burst_frames: u32,
        reason: Option<String>,
        #[serde(default)]
        media_transport: MediaTransport,
    },
    ClockSyncReq {
        t1_us: u64,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        sender_latency_ms: Option<f64>,
    },
    ClockSyncResp {
        t1_us: u64,
        t2_us: u64,
        t3_us: u64,
    },
    Heartbeat,
    Telemetry {
        packets_received: u64,
        packets_lost: u64,
        #[serde(default)]
        underruns: u64,
        #[serde(default)]
        overruns: u64,
        #[serde(default)]
        buffer_level_ms: f64,
        #[serde(default)]
        drift_ppm: f64,
        #[serde(default)]
        jitter_p99_ms: f64,
        #[serde(default)]
        output_latency_ms: f64,
        #[serde(default)]
        estimated_e2e_latency_ms: f64,
        #[serde(default)]
        redundancy_recovered: u64,
        #[serde(default)]
        adaptive_target_ms: f64,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        latency: Option<LatencyBreakdown>,
    },
    Stop,
}

impl ControlMessage {
    pub fn encode(&self) -> Result<Vec<u8>, ProtocolError> {
        let mut frame = vec![0; 4];
        serde_json::to_writer(&mut frame, self)?;
        let len = frame.len() - 4;
        if len > MAX_CONTROL_JSON_LEN {
            return Err(ProtocolError::Length);
        }
        frame[..4].copy_from_slice(&(len as u32).to_le_bytes());
        Ok(frame)
    }

    pub fn decode(frame: &[u8]) -> Result<Self, ProtocolError> {
        let prefix = frame.get(..4).ok_or(ProtocolError::Length)?;
        let len = u32::from_le_bytes(prefix.try_into().unwrap()) as usize;
        if len > MAX_CONTROL_JSON_LEN || frame.len() - 4 != len {
            return Err(ProtocolError::Length);
        }
        Ok(serde_json::from_slice(&frame[4..])?)
    }
}

pub fn write_control_message<W: Write>(writer: &mut W, msg: &ControlMessage) -> io::Result<()> {
    let frame = msg
        .encode()
        .map_err(|err| io::Error::new(io::ErrorKind::InvalidInput, err))?;
    writer.write_all(&frame)
}

pub fn read_control_message<R: Read>(reader: &mut R) -> io::Result<ControlMessage> {
    let mut prefix = [0; 4];
    reader.read_exact(&mut prefix)?;
    let len = u32::from_le_bytes(prefix) as usize;
    if len > MAX_CONTROL_JSON_LEN {
        return Err(io::Error::new(
            io::ErrorKind::InvalidData,
            ProtocolError::Length,
        ));
    }
    let mut json = vec![0; len];
    reader.read_exact(&mut json)?;
    serde_json::from_slice(&json).map_err(|err| io::Error::new(io::ErrorKind::InvalidData, err))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn media_round_trip_and_rejection() {
        let header = MediaHeader {
            flags: flags::PROBE,
            stream_id: 0x8765_4321,
            format_gen: 42,
            payload_len: 3,
            seq: u32::MAX,
            sample_counter: 0x1234_5678_9abc_def0,
            tx_timestamp_us: 9876,
        };
        let mut packet = [0; MEDIA_HEADER_LEN + 3 + AEAD_TAG_LEN];
        header.encode(&mut packet).unwrap();
        assert_eq!(MediaHeader::decode(&packet).unwrap(), header);
        assert_eq!(MediaHeader::decode(&packet[..31]).unwrap(), header);
        assert!(matches!(
            MediaHeader::decode(&packet[..30]),
            Err(ProtocolError::Length)
        ));
        packet[0] = 0;
        assert!(matches!(
            MediaHeader::decode(&packet),
            Err(ProtocolError::Magic)
        ));
    }

    #[test]
    fn control_frames_round_trip() {
        let message = ControlMessage::ClockSyncResp {
            t1_us: 1,
            t2_us: 2,
            t3_us: 3,
        };
        let mut frame = message.encode().unwrap();
        assert_eq!(ControlMessage::decode(&frame).unwrap(), message);
        frame.pop();
        assert!(matches!(
            ControlMessage::decode(&frame),
            Err(ProtocolError::Length)
        ));
    }

    #[test]
    fn legacy_clock_sync_request_omits_sender_latency() {
        let legacy = r#"{"ClockSyncReq":{"t1_us":1}}"#;
        let message = ControlMessage::ClockSyncReq {
            t1_us: 1,
            sender_latency_ms: None,
        };
        assert_eq!(
            serde_json::from_str::<ControlMessage>(legacy).unwrap(),
            message
        );
        assert_eq!(serde_json::to_string(&message).unwrap(), legacy);
    }

    #[test]
    fn tcp_framing_handles_format_ack_extended_and_legacy_telemetry() {
        let mut wire = Vec::new();
        let messages = [
            ControlMessage::NoiseHandshake {
                step: 3,
                payload_b64: "AQID".into(),
            },
            ControlMessage::PairResult {
                accepted: true,
                device_name: "Driftless".into(),
                sas_code: Some("123-456".into()),
                reason: None,
            },
            ControlMessage::Retry {
                reason: "connection state changed".into(),
            },
            ControlMessage::FormatAck {
                accepted: true,
                format_gen: 1,
                udp_port: 4_242,
                device_sample_rate: 48_000,
                device_burst_frames: 192,
                reason: None,
                media_transport: MediaTransport::TcpFramed,
            },
            ControlMessage::Telemetry {
                packets_received: 20,
                packets_lost: 1,
                underruns: 2,
                overruns: 3,
                buffer_level_ms: 24.5,
                drift_ppm: -17.0,
                jitter_p99_ms: 5.0,
                output_latency_ms: 8.0,
                estimated_e2e_latency_ms: 38.0,
                redundancy_recovered: 4,
                adaptive_target_ms: 28.0,
                latency: Some(LatencyBreakdown {
                    jitter_buffer_ms: 18.5,
                    sink_queue_ms: 6.0,
                    output_ms: 8.0,
                    ..LatencyBreakdown::default()
                }),
            },
        ];
        for message in &messages {
            write_control_message(&mut wire, message).unwrap();
        }
        let legacy = br#"{"Telemetry":{"packets_received":7,"packets_lost":1}}"#;
        wire.extend_from_slice(&(legacy.len() as u32).to_le_bytes());
        wire.extend_from_slice(legacy);
        let mut reader = wire.as_slice();
        for message in messages {
            assert_eq!(read_control_message(&mut reader).unwrap(), message);
        }
        assert_eq!(
            read_control_message(&mut reader).unwrap(),
            ControlMessage::Telemetry {
                packets_received: 7,
                packets_lost: 1,
                underruns: 0,
                overruns: 0,
                buffer_level_ms: 0.0,
                drift_ppm: 0.0,
                jitter_p99_ms: 0.0,
                output_latency_ms: 0.0,
                estimated_e2e_latency_ms: 0.0,
                redundancy_recovered: 0,
                adaptive_target_ms: 0.0,
                latency: None,
            }
        );
        assert!(reader.is_empty());
    }

    #[test]
    fn tcp_framing_rejects_oversized_and_truncated_messages() {
        let oversized = ((MAX_CONTROL_JSON_LEN + 1) as u32).to_le_bytes();
        assert_eq!(
            read_control_message(&mut oversized.as_slice())
                .unwrap_err()
                .kind(),
            io::ErrorKind::InvalidData
        );
        assert_eq!(
            read_control_message(&mut &b"\x05\x00\x00\x00{}"[..])
                .unwrap_err()
                .kind(),
            io::ErrorKind::UnexpectedEof
        );
        let mut wire = Vec::new();
        let oversized = ControlMessage::FormatAck {
            accepted: false,
            format_gen: 0,
            udp_port: 0,
            device_sample_rate: 0,
            device_burst_frames: 0,
            reason: Some("x".repeat(MAX_CONTROL_JSON_LEN)),
            media_transport: MediaTransport::Udp,
        };
        assert_eq!(
            write_control_message(&mut wire, &oversized)
                .unwrap_err()
                .kind(),
            io::ErrorKind::InvalidInput
        );
        assert!(wire.is_empty());
    }

    #[test]
    fn legacy_format_messages_default_to_udp() {
        let offer = r#"{"FormatNegotiate":{"format":{"sample_rate":48000,"channels":2,"sample_format":"S16","frames_per_packet":120},"mtu":1360,"format_gen":1}}"#;
        let ack = r#"{"FormatAck":{"accepted":true,"format_gen":1,"udp_port":4242,"device_sample_rate":48000,"device_burst_frames":192,"reason":null}}"#;
        assert!(matches!(
            serde_json::from_str(offer).unwrap(),
            ControlMessage::FormatNegotiate {
                media_transport: MediaTransport::Udp,
                ..
            }
        ));
        assert!(matches!(
            serde_json::from_str(ack).unwrap(),
            ControlMessage::FormatAck {
                media_transport: MediaTransport::Udp,
                ..
            }
        ));
    }

    #[test]
    fn multiplexed_tcp_prefix_checks_both_frame_bounds() {
        for len in [0, MAX_TCP_MEDIA_FRAME_LEN] {
            assert_eq!(
                decode_tcp_frame_header(encode_tcp_media_prefix(len).unwrap()).unwrap(),
                TcpFrameHeader::Media(len)
            );
        }
        assert!(encode_tcp_media_prefix(MAX_TCP_MEDIA_FRAME_LEN + 1).is_err());
        assert!(decode_tcp_frame_header(
            (TCP_MEDIA_FRAME_FLAG | (MAX_TCP_MEDIA_FRAME_LEN + 1) as u32).to_le_bytes()
        )
        .is_err());
        assert_eq!(
            decode_tcp_frame_header((MAX_CONTROL_JSON_LEN as u32).to_le_bytes()).unwrap(),
            TcpFrameHeader::Control(MAX_CONTROL_JSON_LEN)
        );
        assert!(
            decode_tcp_frame_header(((MAX_CONTROL_JSON_LEN + 1) as u32).to_le_bytes()).is_err()
        );
    }

    #[test]
    fn packet_recommendations_respect_mtu_and_minimum() {
        for sample_rate in [44_100, 48_000, 96_000] {
            for sample_format in [
                SampleFormat::S24Packed,
                SampleFormat::F32,
                SampleFormat::S16,
            ] {
                let frames =
                    AudioFormat::recommended_frames_per_packet(sample_rate, 2, sample_format);
                let format = AudioFormat {
                    sample_rate,
                    channels: 2,
                    sample_format,
                    frames_per_packet: frames,
                };
                assert!(format.payload_bytes() <= MAX_SAFE_UDP_PAYLOAD);
                assert!(frames >= 32);
                if sample_rate == 48_000 {
                    assert_eq!(frames, 120);
                }
            }
        }
        assert_eq!(
            AudioFormat::recommended_frames_per_packet(1_000, 2, SampleFormat::F32),
            32
        );
        assert_eq!(
            AudioFormat::recommended_frames_per_packet(48_000, 11, SampleFormat::F32),
            0
        );
    }
}
