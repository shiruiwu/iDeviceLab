ARCHS = arm64
THEOS_PACKAGE_SCHEME = rootless
TARGET = iphone:clang:15.0:15.0
INSTALL_TARGET_PROCESSES = com.kuaishou.nebula

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = KSSpoof

KSSpoof_FILES = Tweak.xm
KSSpoof_CFLAGS = -fobjc-arc -fobjc-exceptions
KSSpoof_FRAMEWORKS = UIKit Foundation

include $(THEOS_MAKE_PATH)/tweak.mk
