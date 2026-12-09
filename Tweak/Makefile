TARGET := micmask
TYPE := Tweak
ARCHS := arm64

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = $(TARGET)
micmask_FILES = Tweak.xm MMConfig.m AudioHook/MMAudioHook.m RVCBridge/MMRVCEngine.mm RVCBridge/MMIndexStore.mm
micmask_FRAMEWORKS = Foundation AudioToolbox AVFoundation Accelerate CoreFoundation
micmask_CXXFLAGS = -std=c++17 -O2 -I$(THEOS)/include
micmask_OBJCFLAGS = -fobjc-arc
micmask_LIBRARIES = substrate

# ORT framework：用 Scripts/fetch_ort.sh 拉取后，取消下面两行注释，
# 即可启用 RVC 推理。未启用时 MMRVCEngine 自动走 DSP 变调降级，工程照样可编译。
# micmask_FRAMEWORKS += onnxruntime
# micmask_CXXFLAGS += -DMM_HAS_ORT=1

include $(THEOS_MAKE_PATH)/tweak.mk

after-install::
	install.exec "killall -9 WeChat || true"
