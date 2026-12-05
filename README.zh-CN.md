<div align="center">

# Driftless

**在 Windows 和 Android 之间低延迟、无损地互相分享声音。**

个人自用，通过局域网 Wi-Fi 或 USB（adb）传输。

[![Release](https://img.shields.io/github/v/release/Yueby/driftless?style=flat-square&color=2f81f7)](https://github.com/Yueby/driftless/releases/latest)
[![Platform](https://img.shields.io/badge/platform-Windows%2010%2F11%20%C2%B7%20Android%2010%2B-555?style=flat-square)](#安装与首次配对)
[![License](https://img.shields.io/badge/license-GPL--3.0-555?style=flat-square)](LICENSE)

[English](README.md) · **简体中文**

<table>
  <tr>
    <td align="center"><b>Windows · 发送</b></td>
    <td align="center"><b>Android · 接收</b></td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/windows-send.png" alt="Windows 发送端"></td>
    <td><img src="docs/screenshots/android-receive.png" alt="Android 接收端"></td>
  </tr>
</table>

</div>

## 特点

- **一个应用，两个角色。** 电脑和 Android 都有「发送 / 接收」，界面、文案和设置完全相同，只在系统能力上有差别。
- **合理的默认值。** Windows 默认发送：采集系统声音，支持只排除本程序的进程回环，电脑静音时也能发送。Android 默认接收，用 AAudio 直接输出。
- **反向也可以。** Android 切到「发送」可以把本机正在播放的声音发给电脑；电脑切到「接收」直接播放。
- **音质优先。** 全程 32-bit 浮点，传输可选 16/24/32-bit；时钟漂移用高质量重采样补偿，不做有损压缩。
- **连续性优先。** 自适应抖动缓冲，丢包时用音高重复掩盖，宁可多一点延迟也不断音。
- **加密传输。** Noise XX 配对加校验码确认，音频用 ChaCha20-Poly1305 加密。

## 安装与首次配对

要求：Windows 10/11；Android 10（API 29）及以上。

1. 电脑运行 [Releases](https://github.com/Yueby/driftless/releases) 里的安装包，Android 设备安装 `Driftless-<版本>.apk`。
2. 接收一方在仪表盘点**开启接收**。两台设备需在同一个局域网内。
3. 发送一方的**附近设备**里会出现对方，点击它。接收方弹出配对请求（通知里也有「允许/拒绝」），核对两边显示的校验码一致后选择允许。
4. 配对一次后对方成为已信任设备，之后可自动连接。

## 日常使用

仪表盘顶部的**发送 / 接收**开关切换本机角色，运行中也可以直接切换：会自动停止当前连接，切到接收时自动开始监听。切到发送不会自动开始，因为需要先选目标设备。

> [!NOTE]
> Android 发送需要先同意系统的屏幕录制授权，每次开始都要授权一次。它只用于采集声音，不会录屏。

设置页的自动化选项（两端相同）：

| 设置 | 作用 |
|---|---|
| 开机自动启动 | 系统启动后自动运行 Driftless；Android 需要解锁一次 |
| 默认角色 | 启动时使用的角色；跟随设备：Windows 为发送，Android 为接收 |
| 启动时自动进入 | 接收角色启动后自动开始接收；发送角色自动连接已信任设备（Android 发送每次需要系统授权，不会自动开始） |
| 断线自动重连 | 连接意外中断后自动重试 |

### 连接行为

- **有线 / 无线**：设备行上的开关可切换传输方式。有线需要 Android 设备开启 USB 调试并连着数据线。
- **对方还没开启接收：** 发送方显示「等待对方开启」，每 3 秒静默重试，最长 2 分钟，对方一开启就自动连上。
- **推流中断：** USB 拔线后会先重试，约 2–3 秒仍未恢复就自动切到无线；无线中断且插着数据线则自动切到有线。切换后不会自动换回去。
- **电脑的 Wi-Fi 扫描**（例如打开 Wi-Fi 列表）会让无线链路短暂停顿 1–2 秒，这时会听到一两下卡顿，属于无线链路本身的限制。
- **电脑作为接收端：** 设置 → 网络与硬件诊断里有 Windows 防火墙卡片，可以检查并一键放行入站规则。

### Android 发送到电脑

Android 切到「发送」后，在**附近设备**里选择电脑即可（局域网）。用数据线时，电脑切到「接收」并开启后会自动建立 `adb reverse`，电脑仪表盘显示「USB 已就绪」；这时 Android 的已信任电脑可以选「有线」发送。

## Android 自启动与后台限制

很多 Android 厂商（小米、华为、OPPO、vivo、三星等）默认禁止应用开机启动或在后台运行。要让「开机自动启动」和息屏接收稳定工作，需要在系统设置里给 Driftless 放行：

- 允许**自启动**（菜单一般叫「自启动」或「应用启动管理」）。
- 把电池用量设为**无限制**（或「不受限制」）。
- 如果系统很积极地清理后台，在多任务界面把 Driftless **锁定**。

具体菜单名称和位置因厂商和系统版本而异。设备重启后也要先解锁一次，应用才能启动。

## 端口与安全

| 端口 | 用途 |
|---|---|
| `19480` | 接收端默认端口：TCP 控制 + UDP 音频 |
| `19481` | UDP，局域网发现 |
| `19482` | USB 反向通道，设备侧 |

配对使用 Noise XX 握手加校验码确认，音频用 ChaCha20-Poly1305 加密，接收端不接受明文连接。不支持公网、NAT 穿透和应用层重传。

## 从源码构建

```powershell
. .\scripts\env.ps1        # 加载工具链环境（缓存都在 D:\Develop）
.\scripts\dev.ps1           # 开发运行
.\scripts\check.ps1         # 提交前检查：Rust 测试 + Clippy + Flutter 分析/测试 + 绑定检查
```

Release 构建：`.\scripts\build-native.ps1 -Target windows -RustProfile release` 后 `flutter build windows --release`；Android 同理使用 `-Target android` 和 `flutter build apk --release`。正式签名需要 `app/android/key.properties`（不入库）。

架构和协议细节见 [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)，项目约定见 [AGENTS.md](AGENTS.md)。

## 许可

Copyright © 2026 Yueby.

Driftless 采用 [GNU General Public License v3.0](LICENSE)（`GPL-3.0-only`）。Flutter 应用使用了 `prism_ui`（GPL-3.0），并与 Rust crates 编进同一个二进制，所以整个项目遵循 GPL-3.0。
