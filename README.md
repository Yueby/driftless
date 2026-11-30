# Driftless

把 Windows 电脑的声音低延迟、无损地推到 Android 平板（或手机）播放。个人自用，通过局域网 Wi-Fi 或 USB（adb）传输。

- **发送端**：Windows 10/11，采集系统声音（支持只排除本程序的进程回环，电脑静音时也能推流）。
- **接收端**：Android 10（API 29）及以上，用 AAudio 直接输出。
- **音质**：全程 32-bit 浮点，传输可选 16/24/32-bit；时钟漂移用高质量重采样补偿，不做有损压缩。
- **连续性优先**：自适应抖动缓冲、丢包时用音高重复掩盖，宁可多一点延迟也不断音。

## 安装与首次配对

1. 电脑运行 `Driftless.exe`（`app\build\windows\x64\runner\Release\`），平板安装 `app-release.apk`。
2. 平板打开 Driftless，开启接收。电脑和平板需在同一个局域网内。
3. 电脑的设备列表里会出现这台平板，点击它。平板弹出配对请求（通知里也有「允许/拒绝」），核对两边显示的校验码一致后选择允许。
4. 配对一次后该设备成为信任设备，之后可自动连接。

## 日常使用

| 位置 | 开关 | 作用 |
|---|---|---|
| 两端 | 开机自动启动 | 电脑开机后自动运行；平板开机并解锁后自动开始监听 |
| 平板 | 启动时自动开启接收 | 打开应用时自动开始监听 |
| 电脑 | 自动连接已信任设备 | 发现信任的接收端就自动推流 |
| 电脑 | 断线自动重连 | 连接中断后自动重试 |

- 设备行上的「有线 / 无线」可切换传输方式。有线需要平板开启 USB 调试并连着数据线。
- 推流中断时：USB 拔线后会先重试，约 2–3 秒仍未恢复就自动切到无线；无线中断且插着数据线则自动切到有线。切换后不会自动换回去。
- 电脑的 Wi-Fi 扫描（例如打开 Wi-Fi 列表）会让无线链路短暂停顿 1–2 秒，这时会听到一两下卡顿，属于无线链路本身的限制。

## 小米 / MIUI 提示

开机自动监听需要在 设置 → 应用 → 权限 → 自启动 中允许 Driftless，并且平板重启后要先解锁一次。

## 端口与安全

- 接收端默认端口 `19480`（TCP 控制 + UDP 音频），局域网发现用 UDP `19481`。
- 配对使用 Noise XX 握手加校验码确认，音频用 ChaCha20-Poly1305 加密。接收端不接受明文连接。
- 不支持公网、NAT 穿透和应用层重传。

## 从源码构建

```powershell
. .\scripts\env.ps1        # 加载工具链环境（缓存都在 D:\Develop）
.\scripts\dev.ps1           # 开发运行
.\scripts\check.ps1         # 提交前检查：Rust 测试 + Clippy + Flutter 分析/测试 + 绑定检查
```

Release 构建：`.\scripts\build-native.ps1 -Target windows -RustProfile release` 后 `flutter build windows --release`；平板同理使用 `-Target android` 和 `flutter build apk --release`。正式签名需要 `app/android/key.properties`（不入库）。

架构和协议细节见 [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)，项目约定见 [AGENTS.md](AGENTS.md)。

## 许可

Rust crates 采用 `MIT OR Apache-2.0`；`app/` 中的 Flutter 应用使用 `prism_ui`（GPL-3.0），分发的应用二进制遵循 GPL-3.0。
