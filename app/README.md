# Driftless

通过局域网 Wi-Fi 或 USB 将 Windows 音频低延迟推流到 Android。

Build the debug native libraries from the repository root before building the app.

```powershell
. .\scripts\env.ps1
.\scripts\build-native.ps1 -Target all -RustProfile debug
Set-Location app
flutter build windows --debug
flutter build apk --debug --target-platform android-arm64
```

Use `-Target windows` or `-Target android` to prepare one platform. Run `flutter_rust_bridge_codegen generate` from the repository root after changing the Rust bridge API.
