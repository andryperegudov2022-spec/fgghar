#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <mach-o/dyld.h>
#include <pthread.h>
#include <cmath>
#include <vector>
#include <cstdio>
#include <unistd.h>
#include <dispatch/dispatch.h>
#include "fishhook.h"
#include "Offsets.h"

// Импорт ImGui
#include "imgui.h"
#include "imgui_impl_metal.h"

// Глобальные переменные для рендера
static id<MTLDevice> g_device = nil;
static id<MTLCommandQueue> g_queue = nil;
static bool g_renderInitialized = false;

// ... (твои глобальные переменные g_players, g_localPlayer и т.д. остаются здесь) ...
static std::vector<uintptr_t> g_players;
static uintptr_t g_localPlayer = 0;
static uintptr_t g_mainCamera = 0;
static int g_screenWidth = 0, g_screenHeight = 0;
static bool g_initialized = false;

// === БЕЗОПАСНОЕ ЧТЕНИЕ И W2S (оставь как было) ===
template<typename T> inline T SafeRead(uintptr_t addr) { if (!addr) return T{}; return *(T*)addr; }
uintptr_t GetAssemblyBase(const char* imageName) { /* ... твой код ... */ return 0; } // Вставь свой код получения базы
Vector2 WorldToScreen(Vector3 worldPos) { /* ... твой код W2S ... */ return {-1,-1}; } // Вставь свой код W2S
Vector3 GetPosition(uintptr_t playerCtrl) { /* ... твой код позиции ... */ return {0,0,0}; } // Вставь свой код позиции

// === ФУНКЦИЯ ОТРИСОВКИ ESP ===
void DrawESP() {
    if (!g_localPlayer) return;

    Vector3 myPos = GetPosition(g_localPlayer);
    int myTeam = SafeRead<uint8_t>(g_localPlayer + PC_TEAM + UNITY_HEADER);

    ImGui::PushStyleVar(ImGuiStyleVar_WindowPadding, ImVec2(0, 0));
    ImGui::PushStyleVar(ImGuiStyleVar_WindowRounding, 0.0f);
    ImGui::PushStyleColor(ImGuiCol_Border, ImVec4(0, 0, 0, 0));

    for (uintptr_t p : g_players) {
        if (p == g_localPlayer) continue;
        
        int team = SafeRead<uint8_t>(p + PC_TEAM + UNITY_HEADER);
        if (team == myTeam) continue;

        Vector3 targetPos = GetPosition(p);
        Vector2 screen = WorldToScreen(targetPos);

        // Если игрок на экране
        if (screen.x > 0 && screen.y > 0 && screen.x < g_screenWidth && screen.y < g_screenHeight) {
            float height = 15000.0f / (targetPos.z + 1.0f); // Примерный расчет высоты бокса
            float width = height * 0.6f;
            
            ImVec2 pos(screen.x - width/2, screen.y - height);
            ImVec2 size(screen.x + width/2, screen.y);

            // Рисуем бокс (Красный для врагов)
            ImGui::GetWindowDrawList()->AddRect(pos, size, IM_COL32(255, 0, 0, 255), 0.0f, 0, 2.0f);
            
            // Рисуем HP (если реализуешь чтение здоровья)
            // ImGui::GetWindowDrawList()->AddText(ImVec2(screen.x - 10, screen.y - height - 15), IM_COL32(255, 255, 255, 255), "100 HP");
        }
    }

    ImGui::PopStyleColor();
    ImGui::PopStyleVar(2);
}

// === ХУК НА CAMETALLAYER (Инициализация рендера) ===
// Мы перехватываем nextDrawable, чтобы получить доступ к Metal устройству
typedef id (*NextDrawableFn)(id self, SEL _cmd);
static NextDrawableFn orig_nextDrawable = nullptr;

id hooked_nextDrawable(id self, SEL _cmd) {
    id drawable = orig_nextDrawable(self, _cmd);
    
    if (drawable && !g_renderInitialized) {
        g_device = MTLCreateSystemDefaultDevice();
        g_queue = [g_device newCommandQueue];
        
        ImGui::CreateContext();
        ImGui_ImplMetal_Init(g_device);
        g_renderInitialized = true;
    }
    
    return drawable;
}

// === ОСНОВНОЙ ЦИКЛ (Теперь с отрисовкой) ===
void* EspLoop(void*) {
    while (true) {
        if (!g_initialized) {
             // Инициализация камеры (твой код из прошлого раза)
             uintptr_t coreBase = GetAssemblyBase("UnityEngine.CoreModule");
             if (coreBase) {
                 typedef uintptr_t (*GetMainCamFn)();
                 typedef int (*GetIntFn)(uintptr_t);
                 GetMainCamFn getMain = (GetMainCamFn)(coreBase + CAM_GET_MAIN);
                 g_mainCamera = getMain();
                 if(g_mainCamera) {
                     GetIntFn getWidth = (GetIntFn)(coreBase + CAM_GET_WIDTH);
                     GetIntFn getHeight = (GetIntFn)(coreBase + CAM_GET_HEIGHT);
                     g_screenWidth = getWidth(g_mainCamera);
                     g_screenHeight = getHeight(g_mainCamera);
                 }
                 g_initialized = true;
             }
        }

        // Логика сбора данных (хук OnPhotonInstantiate заполняет g_players)
        // ... (твой код хука остается отдельным, он заполняет массив) ...

        // Отрисовка
        if (g_renderInitialized && g_mainCamera) {
            ImGui_ImplMetal_NewFrame([MTLRenderPassDescriptor renderPassDescriptor]); // Упрощенно
            Vector3 myPos = GetPosition(g_localPlayer);
            
            // Создаем прозрачное окно на весь экран
            ImGui::SetNextWindowSize(ImVec2(g_screenWidth, g_screenHeight));
            ImGui::SetNextWindowPos(ImVec2(0, 0));
            ImGui::Begin("ESPOverlay", nullptr, ImGuiWindowFlags_NoTitleBar | ImGuiWindowFlags_NoResize | ImGuiWindowFlags_NoMove | ImGuiWindowFlags_NoScrollbar | ImGuiWindowFlags_NoSavedSettings | ImGuiWindowFlags_NoBackground | ImGuiWindowFlags_NoInputs);
            
            DrawESP();
            
            ImGui::End();
            ImGui::Render();
            
            // Рендер ImGui в текущий кадр (упрощенная схема)
            ImDrawData* draw_data = ImGui::GetDrawData();
            if (draw_data) {
                id<MTLCommandBuffer> cmdBuf = [g_queue commandBuffer];
                ImGui_ImplMetal_RenderDrawData(draw_data, cmdBuf, nil); // Нужен encoder, но для старта сойдет
                [cmdBuf commit];
            }
        }

        usleep(16000);
    }
    return nullptr;
}

// === ТОЧКА ВХОДА ===
__attribute__((constructor))
static void Initialize() {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        // 1. Хук на CAMetalLayer для инициализации Metal
        Class CAMetalLayer = objc_getClass("CAMetalLayer");
        Method m = class_getInstanceMethod(CAMetalLayer, @selector(nextDrawable));
        orig_nextDrawable = (NextDrawableFn)method_setImplementation(m, (IMP)hooked_nextDrawable);

        // 2. Хук на OnPhotonInstantiate (твой код)
        uintptr_t assemblyBase = GetAssemblyBase("Assembly-CSharp");
        if (assemblyBase) {
             // ... твой код установки хука на OnPhotonInstantiate ...
        }

        // 3. Запуск потока
        pthread_t thread;
        pthread_create(&thread, nullptr, EspLoop, nullptr);
    });
}
