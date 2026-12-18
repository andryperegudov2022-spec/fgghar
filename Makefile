export ARCHS = arm64e
export TARGET = iphone:clang:latest:13.0

include $(THEOS)/makefiles/common.mk

LIBRARY_NAME = StandoffESP

StandoffESP_FILES = Tweak.xm fishhook.c
StandoffESP_CFLAGS = -fobjc-arc
StandoffESP_CFLAGS_fishhook.c = -fno-objc-arc

include $(THEOS)/makefiles/library.mk
