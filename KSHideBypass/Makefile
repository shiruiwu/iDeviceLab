ARCHS = arm64 arm64e
TARGET = iphone:clang:16.5:15.0
INSTALL_TARGET_PROCESSES = kwai
THEOS_PACKAGE_SCHEME = rootless

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = KSHideBypass
KSHideBypass_FILES = Tweak.xm ParamRegistry.mm
KSHideBypass_CFLAGS = -fobjc-arc -Wno-error=deprecated-declarations
KSHideBypass_LIBRARIES = substrate
KSHideBypass_FRAMEWORKS = UIKit Foundation

include $(THEOS_MAKE_PATH)/tweak.mk

SUBPROJECTS += prefs
include $(THEOS_MAKE_PATH)/aggregate.mk
