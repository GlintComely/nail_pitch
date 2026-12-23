# NailPitch

🎵 面向 Android 人声场景的实时声学工具箱（Flutter），集成了**音高卷帘监测、半音调音仪表、FFT 频谱瀑布图与泛音列测量、低延迟节拍器**以及可切换的 **4 套主题**。

- 开源地址：https://github.com/GlintComely/nail_pitch
- 开源协议：[MIT License](LICENSE)

## 界面预览

> 同时展示 4 个核心页面与内置 4 套主题（专业深色 / 翠绿浅色 / 深海幽蓝 / 暖纸琥珀）。

<p align="center">
  <img src="docs/screenshots/pitch_roll_dark.jpg" width="23%" alt="卷帘 · 专业深色" />
  <img src="docs/screenshots/tuner_light.jpg" width="23%" alt="仪表 · 翠绿浅色" />
  <img src="docs/screenshots/harmonics_ocean.jpg" width="23%" alt="泛音 · 深海幽蓝" />
  <img src="docs/screenshots/metronome_paper.jpg" width="23%" alt="节拍 · 暖纸琥珀" />
</p>

## 功能概览

顶部 5 个独立 Tab（切换时底层音频流持续运行）：

1. **卷帘（Pitch Roll）**
   - 左侧黑白琴键标尺（支持点击试听标准参考音）+ 半音水平网格 + 白色游标 + 高帧率滚动音高曲线（实时模式自动丢弃经过琴键的旧帧）。
   - 顶部浮窗同步显示：**音名 + 频率（Hz）+ 精确音分 + `-50C ~ +50C` 指示条**。
   - **惰性跟随（Dead-Zone Smooth Follow）**：舒适区内琴键不动，接近上下边缘时阻尼平滑跟随。
   - 方向锁定手势：上下滑看八度、双指缩放键高/时间密度；录制时串行保存 WAV 与完整音高轨迹，回放模式提供底部进度条与松手定位（音画同步且不卡顿）。
2. **仪表（Tuner）**
   - 大字音名居中与音准变色反馈、左侧可校准 dB 响度柱、右侧相邻 5 个音阶（可点击播放参考音）、下方 `Hz` / `C` / `-50 ~ +50` 刻度。
   - 左下角 **`A / M` 双模式门限**：`A` 自动浮动门限随环境底噪自适应；`M` 手动固定门限，支持直接在左侧音量条上上下拖动调整（低于门限不测音高）。
   - 支持锁定目标音与音叉参考音。
3. **泛音（Spectrum & Harmonics）**
   - 对数频率轴实时 FFT 频谱（瞬时曲线 + 峰值保持曲线 + 峰值 `dB / Hz` 标注）+ 滚动瀑布图（`ui.Image` 像素缓冲渲染）。
   - 自动/锁定基频 `f0` 叠加 `f0, 2f0, 3f0...` 泛音列标线，配可折叠的泛音强度表（实测频率、相对基频 `dB` 差值、音分偏差），含静音防闪烁保持。
4. **节拍（Metronome）**
   - 30–260 BPM、`-5/-1/+1/+5` 调节、拍号（`2/4`–`7/8`）、点击拍点循环切换强拍/弱拍/静音、细分拍（1/2/3连/4分）、纯 PCM 合成 3 种音色（木鱼/机械节拍/电子滴声）、Tap 测速。
   - 使用 `AndroidAudioFocus.none`，可与麦克风音高监测并行运行。
5. **设置（Settings）**
   - 内置 **4 套主题**（专业深色 / 翠绿浅色 / 深海幽蓝 / 暖纸琥珀），通过 `ThemeExtension` 统一驱动所有组件与 `CustomPainter` 画布。
   - 支持 A4 基准频率（415–466 Hz）、音准容差、采样率（44.1k/48k）、仪表 dB 校准偏移、检测音域预设、记谱法（音名/唱名/简谱）、升降号、FFT 窗长与窗函数、泛音阶数、八度防跳变、平滑度等设置，并持久化到本地。

## 架构概览

```text
lib/
├── main.dart
├── app.dart                         # 顶栏 5-Tab 壳层、Provider 注入、生命周期管理
├── core/
│   ├── theme/acoustic_theme.dart    # AcousticPalette ThemeExtension 与 4 套主题
│   ├── models/                      # AppSettings / PitchFrame / SpectrumFrame / PitchSession
│   ├── dsp/                         # NoteUtils / PitchAnalyzer / SpectrumAnalyzer / DspIsolate / WAV & Synth
│   ├── audio/                       # AudioEngine / PlaybackService / MetronomeService / PitchPipeService
│   └── storage/                     # SettingsController / SessionRepository
└── features/
    ├── pitch_roll/
    ├── tuner/
    ├── harmonics/
    ├── metronome/
    └── settings/
```

## 主要开源依赖

- [`pitch_detector_dart`](https://pub.dev/packages/pitch_detector_dart) — YIN 音高检测
- [`fftea`](https://pub.dev/packages/fftea) — FFT 与窗函数
- [`record`](https://pub.dev/packages/record) — 实时 PCM16 麦克风流采集
- [`audioplayers`](https://pub.dev/packages/audioplayers) — 录音回放、低延迟节拍器与参考音
- [`permission_handler`](https://pub.dev/packages/permission_handler) — 麦克风权限管理
- [`shared_preferences`](https://pub.dev/packages/shared_preferences) / [`path_provider`](https://pub.dev/packages/path_provider) / [`wakelock_plus`](https://pub.dev/packages/wakelock_plus) / [`provider`](https://pub.dev/packages/provider)

## 环境与构建

- 开发验证环境：`Flutter 3.27.0` / `Dart 3.6.0` / `JDK 21` / `Gradle 8.10.2` / `AGP 8.7.3` / `Kotlin 2.1.0` / `Android SDK 35`（`minSdk 23`）

```powershell
flutter pub get
flutter analyze
flutter test
flutter build apk --debug
# 或打包按架构拆分的 Release APK（R8 压缩与资源裁剪，arm64-v8a 约 16.4 MB）
flutter build apk --release --split-per-abi
# 或连接真机直接运行
flutter run
```

## 开源协议

本项目基于 [MIT License](LICENSE) 开源。
