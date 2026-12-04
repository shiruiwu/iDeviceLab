TARGET = iphone:clang:16.5:15.0
ARCHS = arm64 arm64e

include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = KSHideBypassPrefs
KSHideBypassPrefs_FILES = KSHideBypassRootListController.m
KSHideBypassPrefs_INSTALL_PATH = /Library/PreferenceBundles
KSHideBypassPrefs_FRAMEWORKS = UIKit
KSHideBypassPrefs_PRIVATE_FRAMEWORKS = Preferences
KSHideBypassPrefs_CFLAGS = -fobjc-arc

include $(THEOS_MAKE_PATH)/bundle.mk
