ARCHS = arm64
TARGET = iphone:clang:latest:14.0
THEOS_PACKAGE_SCHEME = rootless
include $(THEOS)/makefiles/common.mk
TOOL_NAME = jbt-reportd
jbt-reportd_FILES = reportd.c
jbt-reportd_INSTALL_PATH = /usr/libexec
include $(THEOS_MAKE_PATH)/tool.mk
