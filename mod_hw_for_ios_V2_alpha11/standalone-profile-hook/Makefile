ARCHS = arm64
TARGET = iphone:clang:latest:14.0
THEOS_PACKAGE_SCHEME = rootless

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = idevelab_profile_hook
idevelab_profile_hook_FILES = ../src/mobile_gestalt/mobile_gestalt.m ../src/cydia_substrate_hook/HookUtil.m ../src/captain_hook/hook.mm
idevelab_profile_hook_CFLAGS = -DIDEVELAB_STANDALONE_PROFILE_HOOK=1 -Wno-error=deprecated-declarations -Wno-error=unused-function -fno-objc-arc -I$(THEOS_PROJECT_DIR)/../src -I$(THEOS_PROJECT_DIR)/../src/third_party
idevelab_profile_hook_CCFLAGS = -std=c++17 -fno-objc-arc -I$(THEOS_PROJECT_DIR)/../src -I$(THEOS_PROJECT_DIR)/../src/third_party
idevelab_profile_hook_FRAMEWORKS = Foundation CoreFoundation CoreTelephony Security SystemConfiguration
idevelab_profile_hook_LIBRARIES = substrate

include $(THEOS_MAKE_PATH)/tweak.mk
