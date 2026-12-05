# Driftless

**English** | [简体中文](README.zh-CN.md)

Share sound between a Windows PC and an Android device in both directions, with low latency and no lossy compression. Built for personal use over LAN Wi-Fi or USB (adb).

| Windows (sending) | Android (receiving) |
|---|---|
| ![Windows sender](docs/screenshots/windows-send.png) | ![Android receiver](docs/screenshots/android-receive.png) |

- **Same app on both sides**: the PC and Android both have a Send / Receive role, with the same layout, wording, and settings. They differ only where the OS does.
- **Default direction**: Windows sends by default (system capture, with process loopback that excludes only Driftless itself, so it keeps working while the PC is muted). Android receives by default (direct AAudio output).
- **Reverse works too**: switch Android to Send to stream whatever it is playing to the PC, or switch the PC to Receive to play it directly.
- **Sound quality**: 32-bit float throughout; 16/24/32-bit on the wire. Clock drift is compensated with a high-quality resampler, and nothing is lossy-compressed.
- **Continuity first**: adaptive jitter buffer, and pitch-repeat concealment on packet loss. It adds a little latency before it ever drops out.

Requirements: Windows 10/11; Android 10 (API 29) or later.

## Install and first pairing

1. On the PC, run the installer from the [Releases](https://github.com/Yueby/driftless/releases) page. On Android, install `Driftless-<version>.apk`.
2. On the receiving side, tap "Start receiving" on the dashboard. Both devices must be on the same local network.
3. On the sending side, the receiver appears under "Nearby devices". Tap it. The receiver shows a pairing request (also as a notification with Allow / Deny). Check that both screens show the same verification code, then allow.
4. After pairing once, the other device is trusted and can connect automatically from then on.

## Daily use

The Send / Receive switch at the top of the dashboard sets this device's role. You can switch while running: the current connection is stopped, and switching to Receive starts listening automatically. Switching to Send does not start anything on its own, because you need to pick a target first. Sending from Android also needs the system screen-capture consent once per start (it is used only to capture audio; nothing is recorded).

Automation settings (identical on both sides):

| Setting | What it does |
|---|---|
| Launch at startup | Runs Driftless when the system starts. Android needs one unlock after boot. |
| Default role | The role used at launch. "Follow device" means Send on Windows, Receive on Android. |
| Auto-enter on launch | The receive role starts listening on launch; the send role reconnects to a trusted device (Android sending needs the system consent each time, so it never starts by itself). |
| Auto-reconnect | Retries after an unexpected disconnect. |

- The "Wired / Wireless" toggle on a device row switches transport. Wired needs USB debugging on the Android device and a connected cable.
- If the other side has not started receiving yet, the sender shows "Waiting for the other side" and retries quietly every 3 seconds for up to 2 minutes, then connects as soon as the receiver is ready.
- If the stream breaks: after a USB unplug it retries first, and if it has not recovered in about 2–3 seconds it switches to Wi-Fi. If Wi-Fi breaks and a cable is connected, it switches to USB. It does not switch back by itself.
- A Wi-Fi scan on the PC (for example opening the Wi-Fi list) can stall the wireless link for 1–2 seconds, so you may hear a glitch or two. This is a limit of the wireless link itself.
- When the PC receives, Settings → Network & hardware diagnostics has a Windows Firewall card that checks the inbound rule and can allow it in one click.

### Android sending to the PC

Switch Android to Send and pick the PC under "Nearby devices" (LAN). With a cable, switch the PC to Receive and start it: it sets up `adb reverse` automatically and the PC dashboard shows "USB ready". A trusted PC can then be chosen as "Wired" from Android.

## Xiaomi / MIUI note

Starting the receiver at boot needs Driftless to be allowed in Settings → Apps → Permissions → Autostart, and the device must be unlocked once after a restart.

## Ports and security

- The receiver listens on `19480` by default (TCP control + UDP audio). LAN discovery uses UDP `19481`. The USB reverse channel uses `19482` on the device side.
- Pairing uses a Noise XX handshake plus a verification code. Audio is encrypted with ChaCha20-Poly1305. The receiver does not accept plaintext connections.
- Public internet, NAT traversal, and application-level retransmission are not supported.

## Build from source

```powershell
. .\scripts\env.ps1        # load the toolchain environment (caches live on D:\Develop)
.\scripts\dev.ps1           # run in development
.\scripts\check.ps1         # pre-commit checks: Rust tests + Clippy + Flutter analyze/tests + bindings check
```

Release builds: `.\scripts\build-native.ps1 -Target windows -RustProfile release`, then `flutter build windows --release`. For Android use `-Target android` and `flutter build apk --release`. Release signing needs `app/android/key.properties` (not in the repo).

For the architecture and protocol, see [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md). Project conventions are in [AGENTS.md](AGENTS.md).

## License

The Rust crates are `MIT OR Apache-2.0`. The Flutter app in `app/` uses `prism_ui` (GPL-3.0), so distributed app binaries follow GPL-3.0.
