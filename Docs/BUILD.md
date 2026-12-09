# 构建与验证手册

## 环境
- 本地编译：macOS + Xcode（含 iOS SDK）+ Theos（`THEOS` 指向它）
- 云编译：GitHub Actions（`.github/workflows/build.yml`，无需 Mac）
- 越狱 iPhone（注入目标为微信），安装 PreferenceLoader / MobileSubstrate

## GitHub Actions 云编译
把项目推到 GitHub 仓库即可触发：
- Push / PR / 手动（Actions → Run workflow）：出 `.deb` + `.ipa`，在本次运行的 Artifacts 下载。
- 打 tag：`git tag v0.1.0 && git push --tags`，产物自动发到 GitHub Release。

CI 参数（在 workflow 的 `env` 里）：
- `IOS_SDK`：默认 `iPhoneOS16.5.sdk`（theos/sdks 官方仓库）。要换版本改这个值。
- Tweak 用 `make package DEBUG=0`；配置 App 用 `xcodebuild -scheme MicMaskApp` + `ldid -S` 假签名。

### 在 CI 启用 RVC（ORT）
默认 CI 不出带 ORT 的包。要启用：
1. 在 workflow 的 `Install build deps` 步骤里加 `Scripts/fetch_ort.sh` 的等价下载（拉 onnxruntime iOS framework 到 `$THEOS/lib`、`$THEOS/include`）。
2. 在 `Build tweak package` 步骤前用 `sed` 打开 `Tweak/Makefile` 那两行注释：
   `micmask_FRAMEWORKS += onnxruntime` 和 `micmask_CXXFLAGS += -DMM_HAS_ORT=1`。
3. 模型 `.onnx` 不随包分发，用户在配置端导入。

## 编译宿主配置 App
```bash
cd App
python3 generate_xcodeproj.py      # 生成 MicMaskApp.xcodeproj
# Xcode 打开 MicMaskApp.xcodeproj，选目标设备，Build（已关签名）
# 产物 MicMaskApp.app 用 ldid -S 签名或 trollstore 安装到越狱机
```

## 编译 Tweak（DSP 降级版，最快验证链路）
```bash
cd Tweak
make clean && make package
# 产物：packages/com.micmask.ios_0.1.0-1+debug_iphoneos-arm.deb
```
此版本不需要 ORT 库，hook + 变调链路完整，可直接装到越狱机验证「能否拦到麦克风 + 对方听到变声」。

## 启用 RVC 推理
```bash
./Scripts/fetch_ort.sh
# 编辑 Tweak/Makefile，去掉这两行注释：
#   micmask_FRAMEWORKS += onnxruntime
#   micmask_CXXFLAGS += -DMM_HAS_ORT=1
cd Tweak && make clean && make package
```

引擎 `MMRVCEngine` 已串好 RVC 全链路：
1. HuBERT 提内容特征（动态识别 `[1,T,768]` / `[1,768,T]` 两种排布）
2. 自相关提取 F0，按半音偏移变调（不依赖额外 F0 模型）
3. Index 检索增强：模型目录放 `index.bin`（N×dim 裸 float，256/768 自动探测），按 indexRate 逐帧混合
4. Generator 合成：按语义关键字动态匹配 `hubert`/`f0`/`spk` 等输入名，`spk` 用 `spk.bin` 真实 embedding（无则零向量），输出重采样回输入长度

### 模型导入（宿主 App）
用配置端「选择模型目录」选中一个文件夹，App 会把里面的
`hubert.onnx` / `generator.onnx` / 可选 `index.bin` `spk.bin`
复制到 `/var/mobile/Library/MicMask/Models/<音色名>/` 并 `chmod a+rX`。
必须这么做：tweak 注入微信后读不到宿主 App 沙盒，也解不了 security bookmark。

- 模型来源：RVC WebUI 导出的 onnx 格式；`index.bin` 为 faiss 特征矩阵导出的裸 float（不是 .index 二进制）。
- `spk.bin`：从模型 `.pth` 的 `emb_g.weight` 导出的单说话人向量，256 或 512 维裸 float。
- 无 index/spk 也能出声，只是音色相似度打折。

## 采样率
hook 首次拦截时从 RemoteIO input bus 读真实采样率（44.1k/48k/16k），
动态修正 16k↔设备 的重采样比，不再硬编码 48k。

## 安装与验证
1. 安装 .deb 到越狱机，`killall WeChat`。
2. 安装宿主 App，打开配置，指定目标 bundle id 为 `com.tencent.xin`，启用开关。
3. 打开微信语音通话/发语音，戴耳机回听；tweak 日志见 `NSLog` 前缀 `[MicMask]`。
4. 配置改动实时生效，无需重启微信（Darwin 通知热更新）。

## 已知待办（均需真机）
- hook 点验证：不同微信版本的音频采集 bus / 格式可能不同，必要时在 Tweak.xm 里增加 hook 点（如 `AVAudioEngine`）。
- 端到端延迟实测：当前输出缓冲目标深度 3 块 ≈ 96ms + 推理耗时；可调 `kOutTargetDepth` / `kRvcWindow` 平衡延迟与卡顿。
- ONNX 兼容性：各家导出的 shape/输入名千差万别，关键字匹配只覆盖主流命名；换模型报错就调 `MMRVCEngine.mm` 里 `featKw`/`f0Kw`/`spkKw`。
- Index 检索是暴力 top-1（vDSP 加速），几万条向量若真机偏慢可换 faiss 或抽取子索引。
- App 导入模型依赖 `chmod` 命令（越狱机自带），权限开放给所有进程；如追求最小权限可收紧为微信 uid。
