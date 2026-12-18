export ARCHS = arm64e
export TARGET = iphone:clang:latest:13.0

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = StandoffESP

# Указываем все исходные файлы
StandoffESP_FILES = Tweak.xm fishhook.c
StandoffESP_CFLAGS = -fobjc-arc
StandoffESP_CFLAGS_fishhook.c = -fno-objc-arc

include $(THEOS)/makefiles/tweak.mk

after-install::
	install.exec "killall -9 Standoff2 || true"
