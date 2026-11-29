ARCHS = arm64
TARGET = iphone:clang:latest:14.0
THEOS_PACKAGE_SCHEME = rootless
include $(THEOS)/makefiles/common.mk

TWEAK_NAME = JailbreakTestTweak
JailbreakTestTweak_FILES = Tweak.xm
JailbreakTestTweak_CFLAGS = -fobjc-arc -Wno-deprecated-declarations
JailbreakTestTweak_FRAMEWORKS = Foundation UIKit
JailbreakTestTweak_LOGOS_DEFAULT_GENERATOR = libhooker
JailbreakTestTweak_INSTALL_PATH = /Library/MobileSubstrate/DynamicLibraries

TOOL_NAME = jbt-reportd
jbt-reportd_FILES = ReportServer/reportd.c
jbt-reportd_INSTALL_PATH = /usr/libexec

include $(THEOS_MAKE_PATH)/tweak.mk
include $(THEOS_MAKE_PATH)/tool.mk
