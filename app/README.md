# Driftless

通过局域网 Wi-Fi 或 USB 在 Windows 和 Android 之间低延迟互相分享声音（两端都可发送或接收）。

Build the debug native libraries from the repository root before building the app.

```powershell
. .\scripts\env.ps1
.\scripts\build-native.ps1 -Target all -RustProfile debug
Set-Location app
flutter build windows --debug
flutter build apk --debug --target-platform android-arm64
```

Use `-Target windows` or `-Target android` to prepare one platform. Run `flutter_rust_bridge_codegen generate` from the repository root after changing the Rust bridge API.

## Android release signing

On the release machine, the keystore is at `D:\Develop\signing\driftless-release.jks`. Gradle reads `storeFile`, `storePassword`, `keyAlias`, and `keyPassword` from the local `app/android/key.properties`. Release builds use debug signing when that file is absent.

Keep a secure backup of the keystore and its passwords. If you lose the signing key, Android will reject updates over installs signed with that key.
