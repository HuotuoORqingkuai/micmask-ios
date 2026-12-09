# MicMask iOS —— 越狱端本地实时变声重写

把安卓版 MicMask 的「本地 RVC 实时变声 + 送进目标 App 麦克风」能力，用越狱 tweak 的方式在 iOS 上重写。一期打通微信语音链路。

## 架构

- `Tweak/` — Theos/Logos 注入动态库。hook `AudioUnitRender` 的 input bus，拦截麦克风 PCM。render 回调只做采集/降采样/回写，推理在独立串行队列执行，两级有界队列吸收抖动、underrun 透传原声，绝不阻塞实时线程。
- `App/` — SwiftUI 宿主配置端。写 plist 配置并发 Darwin 通知，tweak 热加载。
- `Shared/` — 两端共用的配置 key 与 plist 路径定义。
- `Scripts/` — 依赖拉取脚本。
- `Docs/` — 构建与真机验证手册。

跨进程通信：注入微信后目标进程无宿主 App Group 权限，改用 `/var/mobile/Library/Preferences/com.micmask.ios.plist` + Darwin 通知。模型文件同理，从 App 沙盒复制到 `/var/mobile/Library/MicMask/Models/` 并开放权限，tweak 才能读到。

## 编译

### 方式一：GitHub Actions 自动打包（无需 Mac）
把本目录推到 GitHub 仓库，Workflow 自动跑（macOS runner）：

- push / PR / 手动触发（`workflow_dispatch`）→ 构建产物挂在 Actions 页 Artifacts
- 打 `v*` tag（`git tag v0.1.0 && git push --tags`）→ 产物自动发到 GitHub Release

两个产物：
- `micmask-tweak-deb` → 注入微信的 `.deb`（核心功能）
- `micmask-config-app-ipa` → 配置端 `.ipa`（假签名，越狱机可装）

CI 里 ORT 默认关闭，走 DSP 变调降级。要启用 RVC：在仓库 Secrets 里准备好 ORT framework 后改 workflow（见 `Docs/BUILD.md`）。

### 方式二：本地编译
前置：macOS + Theos + iOS SDK。

```bash
cd Tweak
make package          # 产出 .deb
# 默认 ORT 未启用，走 DSP 变调降级；启用 RVC 见 Docs/BUILD.md
```

宿主 App：`cd App && python3 generate_xcodeproj.py` 生成工程，用 Xcode 打开 `App/MicMaskApp.xcodeproj` 编译安装（已关签名，越狱机用 ldid/trollstore 或开发者签名）。

## 一期范围

- [x] Theos 工程骨架 + hook 微信音频采集
- [x] 双线程音频管线（render 零阻塞 + 独立推理队列 + 有界环形缓冲）
- [x] 动态采样率（hook 读 RemoteIO 真实 rate，44.1k/48k/16k）+ 静音门限
- [x] ORT 推理桥接（条件编译）+ RVC 全链路（hubert→自相关F0变调→index检索→generator，动态匹配输入输出名）
- [x] index.bin 特征检索增强（余弦 top-1，vDSP 加速，维度不等自动取交集）
- [x] spk.bin 说话人 embedding（维度按模型 shape 自适应）
- [x] DSP 变调降级（无模型可跑）
- [x] SwiftUI 配置端 + 跨进程热更新 + 音色目录导入（UIDocumentPicker → 全局可读目录）
- [x] ORT framework 拉取脚本（自动定位 framework + 头文件）
- [x] GitHub Actions 自动打包（.deb + .ipa，tag 触发 Release）
- [ ] 真机验证（hook 点/ONNX 兼容/延迟实测，需越狱设备）

## 免责声明

仅供学习与娱乐，禁止用于冒充他人、诈骗、骚扰等违法用途。使用他人声音模型须取得授权。
