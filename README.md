<div align="center">

# Driftless

**Share sound between Windows and Android, both ways, with low latency and no lossy compression.**

Built for personal use over LAN Wi-Fi or USB (adb).

[![Release](https://img.shields.io/github/v/release/Yueby/driftless?style=flat-square&color=2f81f7)](https://github.com/Yueby/driftless/releases/latest)
[![Platform](https://img.shields.io/badge/platform-Windows%2010%2F11%20%C2%B7%20Android%2010%2B-555?style=flat-square)](#install-and-first-pairing)
[![License](https://img.shields.io/badge/license-GPL--3.0-555?style=flat-square)](LICENSE)

**English** · [简体中文](README.zh-CN.md)

<table>
  <tr>
    <td align="center"><b>Windows · sending</b></td>
    <td align="center"><b>Android · receiving</b></td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/windows-send.png" alt="Windows sender"></td>
    <td><img src="docs/screenshots/android-receive.png" alt="Android receiver"></td>
  </tr>
</table>

</div>

## Highlights

- **One app, two roles.** The PC and Android both have Send and Receive, with the same layout, wording, and settings. They differ only where the OS does.
- **Sensible defaults.** Windows sends by default: system capture, with process loopback that excludes only Driftless itself, so it keeps working while the PC is muted. Android receives by default through direct AAudio output.
- **Works in reverse.** Switch Android to Send to stream whatever it is playing to the PC, or switch the PC to Receive to play it directly.
- **Sound quality first.** 32-bit float throughout and 16/24/32-bit on the wire. Clock drift is compensated with a high-quality resampler, and nothing is lossy-compressed.
- **Continuity first.** An adaptive jitter buffer and pitch-repeat concealment on packet loss: it adds a little latency before it ever drops out.
- **Encrypted.** Noise XX pairing with a verification code, and ChaCha20-Poly1305 audio.

## Install and first pairing

Requires Windows 10/11 and Android 10 (API 29) or later.

1. On the PC, run the installer from the [Releases](https://github.com/Yueby/driftless/releases) page. On Android, install `Driftless-<version>.apk`.
2. On the receiving side, tap **Start receiving** on the dashboard. Both devices must be on the same local network.
3. On the sending side, the receiver appears under **Nearby devices**. Tap it. The receiver shows a pairing request (also as a notification with Allow / Deny). Check that both screens show the same verification code, then allow.
4. After pairing once, the other device is trusted and can connect automatically from then on.

## Daily use

The **Send / Receive** switch at the top of the dashboard sets this device's role. You can switch while running: the current connection is stopped, and switching to Receive starts listening automatically. Switching to Send does not start anything on its own, because you need to pick a target first.

> [!NOTE]
> Sending from Android needs the system screen-capture consent once per start. It is used only to capture audio; nothing is recorded.

Automation settings (identical on both sides):

| Setting | What it does |
|---|---|
| Launch at startup | Runs Driftless when the system starts. Android needs one unlock after boot. |
| Default role | The role used at launch. "Follow device" means Send on Windows, Receive on Android. |
| Auto-enter on launch | The receive role starts listening on launch; the send role reconnects to a trusted device (Android sending needs the system consent each time, so it never starts by itself). |
| Auto-reconnect | Retries after an unexpected disconnect. |

### Connection behavior

- **Wired / Wireless** on a device row switches transport. Wired needs USB debugging on the Android device and a connected cable.
- **Receiver not ready yet:** the sender shows "Waiting for the other side" and retries quietly every 3 seconds for up to 2 minutes, then connects as soon as the receiver is ready.
- **Stream breaks:** after a USB unplug it retries first, and if it has not recovered in about 2–3 seconds it switches to Wi-Fi. If Wi-Fi breaks and a cable is connected, it switches to USB. It does not switch back by itself.
- **Wi-Fi scans on the PC** (for example opening the Wi-Fi list) can stall the wireless link for 1–2 seconds, so you may hear a glitch or two. This is a limit of the wireless link itself.
- **PC as receiver:** Settings → Network & hardware diagnostics has a Windows Firewall card that checks the inbound rule and can allow it in one click.

### Android sending to the PC

Switch Android to Send and pick the PC under **Nearby devices** (LAN). With a cable, switch the PC to Receive and start it: it sets up `adb reverse` automatically and the PC dashboard shows "USB ready". A trusted PC can then be chosen as "Wired" from Android.

## Android autostart and background limits

Many Android vendors (Xiaomi, Huawei, OPPO, vivo, Samsung and others) block apps from starting at boot or running in the background by default. For "Launch at startup" and for receiving with the screen off to work reliably, allow Driftless in your system settings:

- Allow **autostart** (the menu is usually called Autostart or App launch).
- Set battery usage to **unrestricted** (or "no restrictions") for Driftless.
- Keep Driftless **locked in the recent-apps list** if your system kills background apps aggressively.

The exact menu names and locations differ by vendor and system version. The device also has to be unlocked once after a restart before apps can start.

## Ports and security

| Port | Use |
|---|---|
| `19480` | Receiver: TCP control + UDP audio (default) |
| `19481` | UDP, LAN discovery |
| `19482` | USB reverse channel, on the device side |

Pairing uses a Noise XX handshake plus a verification code. Audio is encrypted with ChaCha20-Poly1305, and the receiver does not accept plaintext connections. Public internet, NAT traversal, and application-level retransmission are not supported.

## Build from source

```powershell
. .\scripts\env.ps1        # load the toolchain environment (caches live on D:\Develop)
.\scripts\dev.ps1           # run in development
.\scripts\check.ps1         # pre-commit checks: Rust tests + Clippy + Flutter analyze/tests + bindings check
```

Release builds: `.\scripts\build-native.ps1 -Target windows -RustProfile release`, then `flutter build windows --release`. For Android use `-Target android` and `flutter build apk --release`. Release signing needs `app/android/key.properties` (not in the repo).

For the architecture and protocol, see [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md). Project conventions are in [AGENTS.md](AGENTS.md).

## License

Copyright © 2026 Yueby.

Driftless is licensed under the [GNU General Public License v3.0](LICENSE) (`GPL-3.0-only`). The Flutter app uses `prism_ui` (GPL-3.0) and is built into the same binary as the Rust crates, so the whole project follows GPL-3.0.
