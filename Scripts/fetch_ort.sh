#!/bin/bash
# 拉取 ONNX Runtime iOS（arm64）framework，放到 Theos lib 以启用 RVC 推理。
# 不跑本脚本也能编译：工程默认 MM_HAS_ORT=0，走 DSP 变调降级。
set -e

ORT_VERSION="${ORT_VERSION:-1.18.0}"
THEOS_LIB="${THEOS:-$HOME/theos}/lib"
THEOS_INC="${THEOS:-$HOME/theos}/include"
URL="https://github.com/microsoft/onnxruntime/releases/download/v${ORT_VERSION}/onnxruntime-ios-${ORT_VERSION}.tgz"
TGZ="/tmp/onnxruntime-ios-${ORT_VERSION}.tgz"

echo "[*] 下载 onnxruntime iOS ${ORT_VERSION} ..."
if ! curl -fL --retry 3 "$URL" -o "$TGZ"; then
    echo "[!] 下载失败：检查网络，或手动到 $URL 下载后放到 $TGZ" >&2
    exit 1
fi

TMP=$(mktemp -d)
tar -xzf "$TGZ" -C "$TMP"

# 官方包解压后通常是 onnxruntime.framework（可能在子目录里），自动定位
FW=$(find "$TMP" -type d -name 'onnxruntime.framework' | head -1)
if [ -z "$FW" ]; then
    echo "[!] 压缩包里没找到 onnxruntime.framework，实际内容：" >&2
    find "$TMP" -maxdepth 3 | head -40 >&2
    exit 1
fi

mkdir -p "$THEOS_LIB" "$THEOS_INC"
rm -rf "$THEOS_LIB/onnxruntime.framework"
cp -R "$FW" "$THEOS_LIB/"

# 头文件：framework 内的 Headers 软链到 theos/include，供 #import <onnxruntime/...> 使用
rm -rf "$THEOS_INC/onnxruntime"
mkdir -p "$THEOS_INC/onnxruntime"
if [ -d "$THEOS_LIB/onnxruntime.framework/Headers" ]; then
    cp -R "$THEOS_LIB/onnxruntime.framework/Headers/." "$THEOS_INC/onnxruntime/"
else
    echo "[!] framework 内无 Headers，请手动放置 onnxruntime_c_api.h 到 $THEOS_INC/onnxruntime/" >&2
fi

rm -rf "$TMP"
echo "[✓] 完成。接下来在 Tweak/Makefile 取消这两行注释："
echo "    micmask_FRAMEWORKS += onnxruntime"
echo "    micmask_CXXFLAGS += -DMM_HAS_ORT=1"
echo "    然后 cd Tweak && make clean && make package"
