# Driftless Project Instructions (`AGENTS.md`)

## Environment & Disk Hygiene (Hard Rules)
- This Windows machine has limited `C:` space. Never write large caches or build outputs to `C:`.
- Always load toolchain environment before running `cargo`, `flutter`, `dart`, `gradle`, or `adb`:
  ```powershell
  . .\scripts\env.ps1
  ```
- Pinned toolchain (`rust-toolchain.toml`): Rust `1.93.1` (`x86_64-pc-windows-msvc`, `aarch64-linux-android`), Flutter `3.50.1` / Dart `3.14.0`, Android SDK `36`, NDK `28.2.13676358`, JDK `17`.
- All caches live on `D:\Develop\...`. Keep the workspace target directory at `E:\Projects\Github\driftless\target`.
- Use `scripts\dev.ps1` to rebuild native libraries before launch, or run `scripts\build-native.ps1` before invoking `flutter run` directly to avoid a stale DLL.

## Settled Architectural Invariants
1. **Headless Process-Scoped Engine**: `driftless-engine` owns the audio/network engine as a process-scoped singleton (`OnceLock`). Neither Flutter nor `flutter_rust_bridge` owns engine lifetime.
2. **Android Lifecycle & Single `.so` Rule**:
   - Android Kotlin `ForegroundService` (`mediaPlayback`, minSdk `29`) uses `NativeBridge` to load `libdriftless_ffi.so`, initialize `ndk_context` via `nativeInitContext`, and control the engine via thin JNI entry points.
   - Flutter + `flutter_rust_bridge` (`2.13.0`) is strictly a detachable UI remote control: idempotent `RustLib.init()`, command dispatch, and **10–30 Hz polling of immutable `EngineSnapshot`** (do NOT push telemetry via `StreamSink` across engine teardown).
3. **Pure-Rust Android Audio (`ndk::audio`)**:
   - Use `ndk::audio` (`ndk` 0.9.0, AAudio C API) directly. Do **not** introduce `oboe-rs` or C++ STL (`libc++_shared.so`) on Android.
   - Never hardcode 48 kHz on AAudio: open at device native sample rate, read back actual rate/sharing mode/MMAP status/burst size, and rely on single-stage ASRC.
4. **Windows Audio (`wasapi` 0.28.0)**:
   - Support Endpoint Loopback (with mandatory companion silent render stream keepalive + `IAudioClient3` best-effort period shrink + `IMMNotificationClient` default-device hot-swap) AND Windows 11 `Process Loopback` (`EXCLUDE` self PID, enabling PC-muted streaming and anti-echo).
   - Never build a custom Windows kernel virtual audio driver.
5. **Audio DSP & Sync**:
   - Internal sample pipeline is `f32`; wire default is `f32` (optional `s24 packed`, fallback `s16 + TPDF`).
   - Clock drift compensation (DLL + slow low-pass PI + `rubato` 5.1 `Async::new_sinc` >120 dB SNR) is mandatory.
   - Real-time audio callbacks MUST be lock-free and allocation-free (no `Vec` growth, no mutex, no logging/formatting). Always apply startup fade-in, NaN/subnormal sanitization, and 0 dBFS safety limiter.
6. **Protocol & Transport**:
   - Keep control and media logically separate. LAN uses TCP control and UDP media. USB multiplexes both over framed TCP via ADB.
   - Media v1 is frozen with `format_gen` and a 16-byte AEAD tag slot. The app receiver enforces Noise XX and ChaCha20-Poly1305 and rejects plaintext sessions.
   - Keep UDP audio payload within IPv6-safe MTU (`<= 1360 B`).
   - Do **not** implement Android AOA or rely on Windows `setsockopt(IP_TOS)`.
   - Public internet, NAT traversal, application-level retransmission, and FEC are out of scope.

## Code Style & Validation
- License: the whole repository is `GPL-3.0-only` (see `LICENSE`). The Flutter app (`app/`) links `prism_ui` (`GPL-3.0`) into the same binary as the Rust crates, so everything distributed with it follows `GPL-3.0`.
- Keep crates strictly layered (`driftless-core` has zero platform/OS audio dependencies).
- Run `scripts\check.ps1` before declaring changes done. It runs workspace Rust tests and Clippy, Android Clippy, Flutter analyze and tests, and a binding freshness check.
- If the script is unavailable, before declaring Rust changes done, run `cargo test --workspace` and `cargo clippy --workspace --all-targets`.
