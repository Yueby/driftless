# Driftless Architecture Specification (v1 Baseline)

## 1. Vision & Positioning
**Driftless** shares low-latency PCM audio between Windows and Android for personal use over **LAN Wi-Fi** or **USB (ADB)**. Either side can send or receive: Windows defaults to sending (system capture) and Android defaults to receiving (AAudio), and each can switch roles at runtime without any protocol change (see §5, Roles & Mutual Sharing).

- PCM defaults to `f32`, with optional packed `s24` and dithered `s16`.
- The configured receiver buffer target defaults to **24 ms**. USB uses the same configured target. The UI estimates end-to-end latency from half the control RTT, buffered audio, ASRC delay, and output latency.

## 2. Workspace Crate Layering

```text
driftless/
├── crates/
│   ├── driftless-core/              # Pure Rust: wire protocol v1, control framing, PCM s24/s16/f32, jitter/skew stats, DSP/ASRC/PLC
│   ├── driftless-platform-win/      # Windows WASAPI: Endpoint Loopback + IAudioClient3 keepalive + Process Loopback + IMMNotificationClient
│   ├── driftless-platform-android/  # Android AAudio via ndk::audio (pure Rust FFI, zero C++, minSdk 29)
│   ├── driftless-engine/            # Process-scoped headless singleton (OnceLock), command channel, immutable telemetry snapshot
│   ├── driftless-ffi/               # FRB v2 UI API (poll-based) + thin JNI lifecycle entry for Android ForegroundService
│   └── driftless-cli/               # Headless CLI: send, discover, usb-devices, WASAPI and UDP probes
└── app/                             # Flutter 3.50 UI remote control + Android Kotlin ForegroundService
```

Dependency direction (strict DAG):
- `driftless-core` → no platform crates, no Flutter/FFI
- `driftless-platform-*` → `driftless-core`
- `driftless-engine` → `driftless-core`, `driftless-platform-*`
- `driftless-ffi` → `driftless-engine`
- `driftless-cli` → `driftless-engine`, `driftless-platform-*`, `driftless-core`

## 3. Lifecycle Ownership (Solving Android Background Survival)

```text
Android Kotlin ForegroundService (mediaPlayback)
  │ System.loadLibrary("driftless_ffi") -> JNI_OnLoad
  │ JNI initializes ndk_context and controls the receiver
  ▼
driftless-engine (Process-scoped OnceLock singleton, dedicated RT audio & net threads)
  ▲
  │ Detachable remote control: idempotent init, command dispatch, 10–30 Hz snapshot poll
Flutter UI (flutter_rust_bridge 2.13.0)
```

- The Kotlin `ForegroundService` runs independently of the Activity and holds the `WifiLock` and `MulticastLock`.
- JNI initialization and reads: `nativeInitContext`, `nativeInitStorage`, `nativeGetSnapshotJson`.
- JNI lifecycle and pairing: `nativeStartUdpProbe`, `nativeStartAudioReceiver`, `nativeStopEngine`, `nativeStopWithNotice`, `nativeRespondPairing`.
- JNI receiver controls: `nativeSetScreenOff`, `nativeSetAudioRoute`, `nativeSetPlaybackMuted`, `nativeShouldPauseOnNoisy`.
- Flutter reads the engine instance ID and changes the target buffer and adaptive jitter through FRB.
- Flutter never owns audio streams and never depends on long-lived `StreamSink` pushes.

## 4. Wire Protocol v1 (Frozen Layout)

### 4.1 Media Plane (Little-Endian)
The app receiver requires Noise XX authentication and ChaCha20-Poly1305 media on both transports. Engine tests can opt into plaintext via `allow_unencrypted`.

Encrypted media has a fixed 28-byte header, audio payload, and 16-byte AEAD tag.

| Offset | Size | Field | Description |
|---|---:|---|---|
| 0 | 2 | `magic` | `0x44, 0x4C` (`"DL"`) |
| 2 | 1 | `version` | `1` |
| 3 | 1 | `flags` | bit 0: `SILENCE`, bit 1: `DISCONTINUITY`, bit 2: `DUPLICATE`, bit 3: `ENCRYPTED`, bit 4: `PROBE` |
| 4 | 4 | `stream_id` | Session/stream identifier |
| 8 | 2 | `format_gen` | Incremented on hot format/device renegotiation |
| 10 | 2 | `payload_len` | Payload length in bytes (0 for pure silence/probe header) |
| 12 | 4 | `seq` | Monotonic packet sequence number (also derives AEAD nonce) |
| 16 | 8 | `sample_counter` | Monotonic sender frame index at source native sample rate |
| 24 | 4 | `tx_timestamp_us` | Sender monotonic QPC/clock microseconds (wrapping u32, ~71 min span, for jitter/RTT probes) |
| 28 | `N` | `payload` | Encrypted audio frames (`N <= 1360` bytes) |
| 28+N | 16 | `aead_tag` | ChaCha20-Poly1305 authentication tag |

### 4.2 Control Plane (TCP, Length-Prefixed JSON/Binary)
- TCP frames start with a little-endian `u32` prefix. Bit 31 (`TCP_MEDIA_FRAME_FLAG`) marks binary media when set and UTF-8 JSON control when clear. The low 31 bits carry the payload length.
- Control messages include `Hello`, `NoiseHandshake`, `PairResult`, `Retry`, `FormatNegotiate`, `FormatAck`, `ClockSyncReq`, `ClockSyncResp`, `Heartbeat`, `Telemetry`, and `Stop`.
- Wi-Fi uses TCP control and UDP media. USB carries both in frames over one TCP connection forwarded by ADB.

## 5. Discovery, Pairing & Settings

### Discovery

The Windows app discovers receivers automatically via mDNS (`_driftless._tcp.local.`) and UDP broadcast on port `19481`.
The receiver defaults to port `19480` for TCP control and UDP media over Wi-Fi, or TCP control and media over USB.

### Pairing & Trust Store

For first-time pairing, select the receiver on Windows and confirm on Android in the dialog or notification that shows the Noise short authentication string (SAS).
Confirmation expires after 30 seconds. Rejecting or timing out triggers a 60-second cooldown for that IP.
The app stores its local identity in `identity.json`. On approval, the receiver saves the sender's static public key in `trusted_peers.json`, where trust can be revoked through the app.

### USB & Wi-Fi

The Windows app shows a matched receiver as one device with USB and Wi-Fi modes.
It matches the addresses reported by `adb shell ip -o -4 addr show` against LAN discovery.
USB forwards an ephemeral PC port to the receiver's TCP port (equivalent to `adb forward tcp:0 tcp:19480` at the default port).

### Roles & Mutual Sharing

The protocol is unchanged: the **sender dials** (TCP control + Noise XX, then UDP or framed-TCP media) and the **receiver listens**. Role is a UI and engine-command choice, not an OS property.

- Both apps show one role-driven dashboard, one settings page, and the same copy; only responsive density, touch size, and genuine OS capabilities differ.
- Defaults come from `default_role` (`""` follows the device: Windows sends, Android receives). `auto_enter_role` starts the receiver, or auto-connects a trusted sender target, on launch. Android sending always needs a fresh MediaProjection consent, so it never starts automatically.
- Switching role while running stops the current session first, then switches. Receive auto-starts the listener; send waits for a target. The switch is blocked only while a start/stop is in flight or the UDP probe owns the engine.
- Android sends the tablet's own playback (`android_playback`) captured through MediaProjection.
- Receiving Windows exposes the listener through `adb reverse tcp:19482 tcp:<receiver port>`. The Android sender dials the loopback port `19482` with the PC's pinned public key. The PC dashboard shows the cabled device as "USB ready".
- A trusted peer that is offline but has the same name as a cabled USB device is not listed twice.

### Waiting for a receiver

If a sender connect fails only because nothing listens yet (`control connection closed` from an adb forward without a listener, or a refused connection), the Windows sender keeps the target, shows "等待对方开启", and retries quietly every 3 seconds for up to 2 minutes. Leaving the send role, starting a receiver, or connecting elsewhere cancels the wait.

### Windows firewall check

When Windows receives, the app queries `INetFwPolicy2` for an inbound allow rule for the receiver port and shows the verdict in Diagnostics. A rule can be added or removed through an elevated `ShellExecuteExW runas` call. Windows' own "Query User" rules also count as allowed, so removing Driftless' rule may leave the verdict at "allowed".

### Settings Persistence

The engine saves app preferences such as receiver port, buffer target, and capture mode to `settings.json` in the app's data directory.
Missing settings use defaults.

## 6. DSP, Sync & Safety Pipeline
1. **Capture (Windows)**: Native endpoint format (`f32`) → downmix to stereo if >2ch → clamp/soft-limit → pack to negotiated wire format (`f32` default) → emit continuous timeline (silence keepalive + `SILENCE` packets during idle).
2. **Jitter Buffer & Clock Sync (Receiver)**:
   - Layer 1 (Primary): Estimate sender/receiver clock ratio via linear regression / DLL on `(sample_counter, arrival_time)` using lower-envelope (min-filtered) one-way delay.
   - Layer 2 (Secondary): Low-pass filtered PI (`τ = 1.5 s`, with a deadband) nudges buffer fill toward the target.
   - Clamp drift correction to `±1000 ppm` for the first 3 seconds, then `±500 ppm` with a slew-rate limit.
   - Adaptive Wi-Fi playout measures jitter-buffer plus output-ring depth. If depth stays more than 6 ms above target for 1 second, a 0.5 s filtered error drives additional ASRC catch-up with a continuous ramp and a 1.5% total speed-up limit. The catch-up tapers toward zero as the filtered excess approaches 2 ms.
   - Above the larger of 1.5× target and target plus 36 ms, the jitter buffer can skip the oldest whole packets toward 1.1× combined target. It preserves a contiguous reserve of at least two ASRC input blocks, blends across the splice for 5 ms, and counts the splice as an overrun.
   - The adaptive target keeps the selected base, screen-off boost, and 60 ms ceiling. It uses windowed p99 jitter with the existing 1.6× headroom. A Wi-Fi underrun contributes to the separate starvation floor only if the packet queue stays empty for 6 ms. The floor rises by 16 ms per starvation up to the ceiling, holds for 15 seconds, then falls at 2 ms/s. Jitter-driven increases can decay by 2 ms every 250 ms after a 2-second clean window.
3. **Single-Stage ASRC** uses preallocated `rubato` 5.1 `Async::new_sinc` with 64 taps, `FixedAsync::Output`, and a nominal ratio of `dst_rate / src_rate` adjusted for drift.
4. **Output Safety**: Startup 5 ms fade-in; underrun 5 ms fade-out → silence → refill → 5 ms fade-in (preserving learned drift estimate); NaN/subnormal zeroing; `0 dBFS` limiter.

## 7. Project Status

- **Done** — Mutual sharing with runtime role switching, Android-to-Windows sending (LAN and USB reverse), Windows firewall check, confirm-based pairing, mDNS and UDP discovery, USB streaming, adaptive jitter buffering (windowed p99), interleaved UDP redundancy, packet loss concealment, Bluetooth route warning, Windows tray, autostart, and best-effort qWAVE QoS.
- **Not planned** — Other platforms, PC-to-PC streaming, Opus, public internet, NAT traversal, application-level retransmission, or FEC.
