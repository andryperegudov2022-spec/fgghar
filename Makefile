export ARCHS = arm64e
export TARGET = iphone:clang:latest:14.0

include $(THEOS)/makefiles/common.mk

LIBRARY_NAME = StandoffESP

# Добавляем все файлы ImGui и наш твик
StandoffESP_FILES = Tweak.xm fishhook.c imgui.cpp imgui_draw.cpp imgui_tables.cpp imgui_widgets.cpp imgui_impl_metal.mm
StandoffESP_CFLAGS = -fobjc-arc -I.
StandoffESP_CFLAGS_fishhook.c = -fno-objc-arc
StandoffESP_CFLAGS_imgui_impl_metal.mm = -fno-objc-arc

# Подключаем Metal и UIKit
StandoffESP_LDFLAGS = -framework Metal -framework UIKit -framework Foundation

include $(THEOS)/makefiles/library.mk

after-package::
	@cp $(THEOS_OBJ_DIR)/$(LIBRARY_NAME).dylib ./StandoffESP.dylib || true
