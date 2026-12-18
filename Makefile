export ARCHS = arm64e
export TARGET = iphone:clang:latest:13.0

include $(THEOS)/makefiles/common.mk

# Указываем, что мы собираем library, а не tweak
LIBRARY_NAME = StandoffESP

StandoffESP_FILES = Tweak.xm fishhook.c
StandoffESP_CFLAGS = -fobjc-arc
StandoffESP_CFLAGS_fishhook.c = -fno-objc-arc
StandoffESP_INSTALL_PATH = /usr/lib

include $(THEOS)/makefiles/library.mk
