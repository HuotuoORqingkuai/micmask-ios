#!/usr/bin/env python3
"""生成 MicMaskApp.xcodeproj/project.pbxproj（避免手写 UUID 出错）。
用法：python3 generate_xcodeproj.py
"""
import os, uuid

ROOT = os.path.dirname(os.path.abspath(__file__))
PROJ = os.path.join(ROOT, "MicMaskApp.xcodeproj")
os.makedirs(PROJ, exist_ok=True)

def uid():
    return uuid.uuid4().hex.upper()[:24]

# 每个文件的 UUID
files = {
    "MicMaskAppApp.swift": uid(),
    "Models/AppConfig.swift": uid(),
    "Models/ModelFolderPicker.swift": uid(),
    "Services/AudioRecorder.swift": uid(),
    "Services/AudioProcessor.swift": uid(),
    "Services/CloudVoice.swift": uid(),
    "Views/ContentView.swift": uid(),
}
build_files = {k: uid() for k in files}
group_main = uid()
group_models = uid()
group_services = uid()
group_views = uid()
proj_obj = uid()
app_target = uid()
product_ref = uid()
build_conf_proj_dbg = uid()
build_conf_proj_rel = uid()
build_conf_tgt_dbg = uid()
build_conf_tgt_rel = uid()
config_list_proj = uid()
config_list_tgt = uid()
phase_sources = uid()
phase_frameworks = uid()
phase_resources = uid()
main_group = uid()
group_products = uid()

def pbx_build_file(ref):
    return (f"\t\t{build_files[ref]} /* {os.path.basename(ref)} in Sources */ = {{isa = PBXBuildFile; "
            f"fileRef = {files[ref]} /* {os.path.basename(ref)} */; }};\n")

def pbx_file_ref(rel):
    name = os.path.basename(rel)
    # 用 SOURCE_ROOT 绝对定位（SRCROOT = xcodeproj 所在目录），完全绕开 group
    # 继承路径解析。此前用 GROUP 时 CI 上被错误解析成 staff/ 导致找不到文件。
    return (f"\t\t{files[rel]} /* {name} */ = {{isa = PBXFileReference; "
            f"lastKnownFileType = sourcecode.swift; name = {name}; "
            f"path = MicMaskApp/{rel}; sourceTree = SOURCE_ROOT; }};\n")

s = ""
s += "// !$*UTF8*$!\n{\n\tarchiveVersion = 1;\n\tclasses = {\n\t};\n\tobjectVersion = 56;\n\tobjects = {\n\n"

s += "/* Begin PBXBuildFile section */\n"
for r in files: s += pbx_build_file(r)
s += "/* End PBXBuildFile section */\n\n"

s += "/* Begin PBXFileReference section */\n"
for r in files: s += pbx_file_ref(r)
s += (f"\t\t{product_ref} /* MicMaskApp.app */ = {{isa = PBXFileReference; "
      f"explicitFileType = wrapper.application; includeInIndex = 0; "
      f"path = MicMaskApp.app; sourceTree = BUILT_PRODUCTS_DIR; }};\n")
s += "/* End PBXFileReference section */\n\n"

s += "/* Begin PBXFrameworksBuildPhase section */\n"
s += (f"\t\t{phase_frameworks} /* Frameworks */ = {{\n\t\t\tisa = PBXFrameworksBuildPhase;\n"
      f"\t\t\tbuildActionMask = 2147483647;\n\t\t\tfiles = (\n\t\t\t);\n"
      f"\t\t\trunOnlyForDeploymentPostprocessing = 0;\n\t\t}};\n")
s += "/* End PBXFrameworksBuildPhase section */\n\n"

# Groups
s += "/* Begin PBXGroup section */\n"
s += (f"\t\t{main_group} = {{\n\t\t\tisa = PBXGroup;\n\t\t\tchildren = (\n"
      f"\t\t\t\t{group_main} /* MicMaskApp */,\n\t\t\t\t{group_products} /* Products */,\n\t\t\t);\n"
      f"\t\t\tsourceTree = \"<group>\";\n\t\t}};\n")
s += (f"\t\t{group_products} /* Products */ = {{\n\t\t\tisa = PBXGroup;\n\t\t\tchildren = (\n"
      f"\t\t\t\t{product_ref} /* MicMaskApp.app */,\n\t\t\t);\n\t\t\tname = Products;\n\t\t\tsourceTree = \"<group>\";\n\t\t}};\n")
s += (f"\t\t{group_main} /* MicMaskApp */ = {{\n\t\t\tisa = PBXGroup;\n\t\t\tchildren = (\n"
      f"\t\t\t\t{files['MicMaskAppApp.swift']} /* MicMaskAppApp.swift */,\n"
      f"\t\t\t\t{group_models} /* Models */,\n\t\t\t\t{group_services} /* Services */,\n\t\t\t\t{group_views} /* Views */,\n\t\t\t);\n"
      f"\t\t\tname = MicMaskApp;\n\t\t\tpath = MicMaskApp;\n\t\t\tsourceTree = \"<group>\";\n\t\t}};\n")
s += (f"\t\t{group_models} /* Models */ = {{\n\t\t\tisa = PBXGroup;\n\t\t\tchildren = (\n"
      f"\t\t\t\t{files['Models/AppConfig.swift']} /* AppConfig.swift */,\n"
      f"\t\t\t\t{files['Models/ModelFolderPicker.swift']} /* ModelFolderPicker.swift */,\n\t\t\t);\n"
      f"\t\t\tname = Models;\n\t\t\tsourceTree = \"<group>\";\n\t\t}};\n")
s += (f"\t\t{group_services} /* Services */ = {{\n\t\t\tisa = PBXGroup;\n\t\t\tchildren = (\n"
      f"\t\t\t\t{files['Services/AudioRecorder.swift']} /* AudioRecorder.swift */,\n"
      f"\t\t\t\t{files['Services/AudioProcessor.swift']} /* AudioProcessor.swift */,\n"
      f"\t\t\t\t{files['Services/CloudVoice.swift']} /* CloudVoice.swift */,\n\t\t\t);\n"
      f"\t\t\tname = Services;\n\t\t\tsourceTree = \"<group>\";\n\t\t}};\n")
s += (f"\t\t{group_views} /* Views */ = {{\n\t\t\tisa = PBXGroup;\n\t\t\tchildren = (\n"
      f"\t\t\t\t{files['Views/ContentView.swift']} /* ContentView.swift */,\n\t\t\t);\n"
      f"\t\t\tname = Views;\n\t\t\tsourceTree = \"<group>\";\n\t\t}};\n")
s += "/* End PBXGroup section */\n\n"

# Native target
s += ("/* Begin PBXNativeTarget section */\n"
      f"\t\t{app_target} /* MicMaskApp */ = {{\n\t\t\tisa = PBXNativeTarget;\n"
      f"\t\t\tbuildConfigurationList = {config_list_tgt} /* Build configuration list for PBXNativeTarget \"MicMaskApp\" */;\n"
      f"\t\t\tbuildPhases = (\n\t\t\t\t{phase_sources} /* Sources */,\n\t\t\t\t{phase_frameworks} /* Frameworks */,\n"
      f"\t\t\t\t{phase_resources} /* Resources */,\n\t\t\t);\n\t\t\tbuildRules = (\n\t\t\t);\n"
      f"\t\t\tdependencies = (\n\t\t\t);\n\t\t\tname = MicMaskApp;\n"
      f"\t\t\tproductName = MicMaskApp;\n\t\t\tproductReference = {product_ref} /* MicMaskApp.app */;\n"
      f"\t\t\tproductType = \"com.apple.product-type.application\";\n\t\t}};\n"
      "/* End PBXNativeTarget section */\n\n")

# Project
s += ("/* Begin PBXProject section */\n"
      f"\t\t{proj_obj} /* Project object */ = {{\n\t\t\tisa = PBXProject;\n"
      f"\t\t\tattributes = {{ LastUpgradeCheck = 1500; }};\n"
      f"\t\t\tbuildConfigurationList = {config_list_proj} /* Build configuration list for PBXProject \"MicMaskApp\" */;\n"
      f"\t\t\tcompatibilityVersion = \"Xcode 14.0\";\n\t\t\tdevelopmentRegion = en;\n"
      f"\t\t\thasScannedForEncodings = 0;\n\t\t\tknownRegions = ( en, Base, );\n"
      f"\t\t\tmainGroup = {main_group};\n\t\t\tproductRefGroup = {group_products} /* Products */;\n"
      f"\t\t\tprojectDirPath = \"\";\n\t\t\tprojectRoot = \"\";\n"
      f"\t\t\ttargets = (\n\t\t\t\t{app_target} /* MicMaskApp */,\n\t\t\t);\n\t\t}};\n"
      "/* End PBXProject section */\n\n")

# Sources phase
s += ("/* Begin PBXSourcesBuildPhase section */\n"
      f"\t\t{phase_sources} /* Sources */ = {{\n\t\t\tisa = PBXSourcesBuildPhase;\n"
      f"\t\t\tbuildActionMask = 2147483647;\n\t\t\tfiles = (\n")
for r in files: s += f"\t\t\t\t{build_files[r]} /* {os.path.basename(r)} in Sources */,\n"
# 注意：此段是普通字符串（无 f 前缀），不能写 }}（那是 f-string 的转义写法），
# 否则会输出两个 } 导致 pbxproj 解析失败。
s += ("\t\t\t);\n\t\t\trunOnlyForDeploymentPostprocessing = 0;\n\t\t};\n"
      "/* End PBXSourcesBuildPhase section */\n\n")

# Resources phase
s += ("/* Begin PBXResourcesBuildPhase section */\n"
      f"\t\t{phase_resources} /* Resources */ = {{\n\t\t\tisa = PBXResourcesBuildPhase;\n"
      f"\t\t\tbuildActionMask = 2147483647;\n\t\t\tfiles = (\n\t\t\t);\n"
      f"\t\t\trunOnlyForDeploymentPostprocessing = 0;\n\t\t}};\n"
      "/* End PBXResourcesBuildPhase section */\n\n")

# XCBuildConfiguration - project level
common_proj = ("\t\t\t\tALWAYS_SEARCH_USER_PATHS = NO;\n"
    "\t\t\t\tCLANG_ENABLE_MODULES = YES;\n"
    "\t\t\t\tCLANG_ENABLE_OBJC_ARC = YES;\n"
    "\t\t\t\tCODE_SIGNING_ALLOWED = NO;\n"
    "\t\t\t\tIPHONEOS_DEPLOYMENT_TARGET = 15.0;\n"
    "\t\t\t\tSDKROOT = iphoneos;\n"
    "\t\t\t\tSWIFT_VERSION = 5.0;\n"
    "\t\t\t\tTARGETED_DEVICE_FAMILY = 1;\n")
s += "/* Begin XCBuildConfiguration section */\n"
s += (f"\t\t{build_conf_proj_dbg} /* Debug */ = {{\n\t\t\tisa = XCBuildConfiguration;\n"
      f"\t\t\tbuildSettings = {{\n{common_proj}\t\t\t\tSWIFT_OPTIMIZATION_LEVEL = \"-Onone\";\n"
      f"\t\t\t}};\n\t\t\tname = Debug;\n\t\t}};\n")
s += (f"\t\t{build_conf_proj_rel} /* Release */ = {{\n\t\t\tisa = XCBuildConfiguration;\n"
      f"\t\t\tbuildSettings = {{\n{common_proj}\t\t\t\tSWIFT_OPTIMIZATION_LEVEL = \"-O\";\n"
      f"\t\t\t}};\n\t\t\tname = Release;\n\t\t}};\n")
# target level
common_tgt = ("\t\t\t\tASSETCATALOG_COMPILER_APPICON_NAME = AppIcon;\n"
    "\t\t\t\tCODE_SIGNING_ALLOWED = NO;\n"
    "\t\t\t\tCURRENT_PROJECT_VERSION = 1;\n"
    "\t\t\t\tGENERATE_INFOPLIST_FILE = YES;\n"
    "\t\t\t\tINFOPLIST_KEY_UIApplicationSceneManifest_Generation = YES;\n"
    "\t\t\t\tINFOPLIST_KEY_UILaunchScreen_Generation = YES;\n"
    "\t\t\t\tINFOPLIST_KEY_NSMicrophoneUsageDescription = \"需要使用麦克风录音用于变声处理；AI 变声模式会将录音上传到你自己配置的换声服务器\";\n"
    "\t\t\t\tIPHONEOS_DEPLOYMENT_TARGET = 15.0;\n"
    "\t\t\t\tMARKETING_VERSION = 0.1.0;\n"
    "\t\t\t\tPRODUCT_BUNDLE_IDENTIFIER = com.micmask.ios.app;\n"
    "\t\t\t\tPRODUCT_NAME = \"$(TARGET_NAME)\";\n"
    "\t\t\t\tSWIFT_EMIT_LOC_STRINGS = YES;\n"
    "\t\t\t\tSWIFT_VERSION = 5.0;\n"
    "\t\t\t\tTARGETED_DEVICE_FAMILY = 1;\n")
s += (f"\t\t{build_conf_tgt_dbg} /* Debug */ = {{\n\t\t\tisa = XCBuildConfiguration;\n"
      f"\t\t\tbuildSettings = {{\n{common_tgt}\t\t\t}};\n\t\t\tname = Debug;\n\t\t}};\n")
s += (f"\t\t{build_conf_tgt_rel} /* Release */ = {{\n\t\t\tisa = XCBuildConfiguration;\n"
      f"\t\t\tbuildSettings = {{\n{common_tgt}\t\t\t}};\n\t\t\tname = Release;\n\t\t}};\n")
s += "/* End XCBuildConfiguration section */\n\n"

# XCConfigurationList
s += "/* Begin XCConfigurationList section */\n"
s += (f"\t\t{config_list_proj} /* Build configuration list for PBXProject \"MicMaskApp\" */ = {{\n"
      f"\t\t\tisa = XCConfigurationList;\n\t\t\tbuildConfigurations = (\n\t\t\t\t{build_conf_proj_dbg} /* Debug */,\n"
      f"\t\t\t\t{build_conf_proj_rel} /* Release */,\n\t\t\t);\n\t\t\tdefaultConfigurationIsVisible = 0;\n"
      f"\t\t\tdefaultConfigurationName = Release;\n\t\t}};\n")
s += (f"\t\t{config_list_tgt} /* Build configuration list for PBXNativeTarget \"MicMaskApp\" */ = {{\n"
      f"\t\t\tisa = XCConfigurationList;\n\t\t\tbuildConfigurations = (\n\t\t\t\t{build_conf_tgt_dbg} /* Debug */,\n"
      f"\t\t\t\t{build_conf_tgt_rel} /* Release */,\n\t\t\t);\n\t\t\tdefaultConfigurationIsVisible = 0;\n"
      f"\t\t\tdefaultConfigurationName = Release;\n\t\t}};\n")
s += "/* End XCConfigurationList section */\n\n"

s += "\t};\n\trootObject = " + proj_obj + " /* Project object */;\n}\n"

with open(os.path.join(PROJ, "project.pbxproj"), "w", encoding="utf-8") as f:
    f.write(s)

# shared scheme，供 xcodebuild -scheme 在 CI 上使用
scheme_dir = os.path.join(PROJ, "xcshareddata", "xcschemes")
os.makedirs(scheme_dir, exist_ok=True)
scheme = f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="1500" version="1.7">
   <BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES">
      <BuildActionEntries>
         <BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">
            <BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{app_target}" BuildableName="MicMaskApp.app" BlueprintName="MicMaskApp" ReferencedContainer="container:MicMaskApp.xcodeproj">
            </BuildableReference>
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <LaunchAction buildConfiguration="Release" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="NO" debugDocumentVersioning="YES" debugServiceExtension="internal" allowLocationSimulation="YES">
      <BuildableProductRunnable runnableDebuggingMode="0">
         <BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{app_target}" BuildableName="MicMaskApp.app" BlueprintName="MicMaskApp" ReferencedContainer="container:MicMaskApp.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </LaunchAction>
   <ProfileAction buildConfiguration="Release" shouldUseLaunchSchemeArgsEnv="YES">
      <BuildableProductRunnable runnableDebuggingMode="0">
         <BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{app_target}" BuildableName="MicMaskApp.app" BlueprintName="MicMaskApp" ReferencedContainer="container:MicMaskApp.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </ProfileAction>
   <AnalyzeAction buildConfiguration="Debug">
   </AnalyzeAction>
   <ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES">
   </ArchiveAction>
</Scheme>
'''
with open(os.path.join(scheme_dir, "MicMaskApp.xcscheme"), "w", encoding="utf-8") as f:
    f.write(scheme)

print("generated:", os.path.join(PROJ, "project.pbxproj"))
print("generated:", os.path.join(scheme_dir, "MicMaskApp.xcscheme"))
