// === ИМПОРТЫ И ЗАГОЛОВКИ ===
#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <objc/runtime.h>       // Исправление ошибки objc_getClass
#import <Metal/Metal.h>
#include <mach-o/dyld.h>
#include <pthread.h>
#include <cmath>
#include <vector>
#include <cstdio>
#include <unistd.h>            // Для usleep
#include <dispatch/dispatch.h> // Для dispatch_after
#include "fishhook.h"
#include "Offsets.h"

// Импорт ImGui
#include "imgui.h"
#include "imgui_impl_metal.h"

// Подавляем предупреждения о неиспользуемых переменных (на всякий случай)
#pragma clang diagnostic ignored "-Wunused-variable"

// === ГЛОБАЛЬНЫЕ ПЕРЕМЕННЫЕ ===
static std::vector<uintptr_t> g_players;
static uintptr_t g_localPlayer = 0;
static uintptr_t g_mainCamera = 0;
static int g_screenWidth = 0, g_screenHeight = 0;
static bool g_initialized = false;

// Переменные для рендера ImGui
static id<MTLDevice> g_device = nil;
static id<MTLCommandQueue> g_queue = nil;
static bool g_renderInitialized = false;

// === ВСПОМОГАТЕЛЬНЫЕ ФУНКЦИИ ===

template<typename T>
inline T SafeRead(uintptr_t addr) {
    if (!addr) return T{};
    return *(T*)addr;
}

uintptr_t GetAssemblyBase(const char* imageName) {
    uint32_t count = _dyld_image_count();
    for (uint32_t i = 0; i < count; i++) {
        const char* name = _dyld_get_image_name(i);
        if (name && strstr(name, imageName)) {
            return (uintptr_t)_dyld_get_image_header(i);
        }
    }
    return 0;
}

Vector3 GetPosition(uintptr_t playerCtrl) {
    uintptr_t transform = SafeRead<uintptr_t>(playerCtrl + PC_TRANSFORM + UNITY_HEADER);
    if (!transform) return {0,0,0};
    return SafeRead<Vector3>(transform + UNITY_HEADER + TRANSFORM_POS_OFFSET);
}

Vector2 WorldToScreen(Vector3 worldPos) {
    if (!g_initialized) {
        uintptr_t coreBase = GetAssemblyBase("UnityEngine.CoreModule");
        if (!coreBase) return {-1, -1};
        
        typedef uintptr_t (*GetMainCamFn)();
        typedef int (*GetIntFn)(uintptr_t);
        
        GetMainCamFn getMain = (GetMainCamFn)(coreBase + CAM_GET_MAIN);
        g_mainCamera = getMain();
        
        if (g_mainCamera) {
            GetIntFn getWidth = (GetIntFn)(coreBase + CAM_GET_WIDTH);
            GetIntFn getHeight = (GetIntFn)(coreBase + CAM_GET_HEIGHT);
            g_screenWidth = getWidth(g_mainCamera);
            g_screenHeight = getHeight(g_mainCamera);
        }
        g_initialized = true;
    }
    
    if (!g_mainCamera) return {-1, -1};
    
    uintptr_t coreBase = GetAssemblyBase("UnityEngine.CoreModule");
    if (!coreBase) return {-1, -1};
    
    typedef void (*W2SFn)(uintptr_t, Vector3*, Vector3*);
    W2SFn w2s = (W2SFn)(coreBase + CAM_W2S);
    
    Vector3 result;
    w2s(g_mainCamera, &worldPos, &result);
    
    if (result.z < 0.0f) return {-1, -1};
    
    Vector2 screen;
    screen.x = result.x;
    screen.y = g_screenHeight - result.y; // Инверсия Y
    
    return screen;
}

// === ХУК НА OnPhotonInstantiate ===
typedef void (*OnPhotonInstantiateFn)(uintptr_t self, uintptr_t playerController);
static OnPhotonInstantiateFn orig_OnPhotonInstantiate = nullptr;

void hooked_OnPhotonInstantiate(uintptr_t self, uintptr_t playerController) {
    orig_OnPhotonInstantiate(self, playerController);
    
    if (!playerController) return;
    
    // Добавляем игрока в список без дубликатов
    bool exists = false;
    for (uintptr_t p : g_players) {
        if (p == playerController) { exists = true; break; }
    }
    if (!exists && g_players.size() < 30) {
        g_players.push_back(playerController);
    }
    
    // Определяем локального игрока через PhotonPlayer.IsLocal
    uintptr_t photonPlayer = SafeRead<uintptr_t>(playerController + PC_PHOTON_PLAYER + UNITY_HEADER);
    if (photonPlayer) {
        bool isLocal = SafeRead<bool>(photonPlayer + PP_IS_LOCAL + UNITY_HEADER);
        if (isLocal) {
            g_localPlayer = playerController;
        }
    }
}

// === ФУНКЦИЯ ОТРИСОВКИ ESP ЧЕРЕZ IMGUI ===
void DrawESP() {
    if (!g_localPlayer) return;

    // myPos закомментирован, так как пока не используется для расчетов
    // Vector3 myPos = GetPosition(g_localPlayer); 
    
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
            // Простой расчет высоты бокса на основе дистанции (Z)
            float height = 15000.0f / (targetPos.z + 1.0f); 
            float width = height * 0.6f;
            
            ImVec2 pos(screen.x - width/2, screen.y - height);
            ImVec2 size(screen.x + width/2, screen.y);

            // Рисуем красный бокс
            ImGui::GetWindowDrawList()->AddRect(pos, size, IM_COL32(255, 0, 0, 255), 0.0f, 0, 2.0f);
        }
    }

    ImGui::PopStyleColor();
    ImGui::PopStyleVar(2);
}

// === ХУК НА CAMETALLAYER (Инициализация Metal) ===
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

// === ОСНОВНОЙ ЦИКЛ ===
void* EspLoop(void*) {
    while (true) {
        // Инициализация камеры и размеров экрана
        if (!g_initialized) {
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

        // Отрисовка через ImGui
        if (g_renderInitialized && g_mainCamera) {
            // Создаем новое фрейм ImGui
            ImGui_ImplMetal_NewFrame(nil); // Упрощенно, в идеале нужен renderPassDescriptor
            ImGui::NewFrame();
            
            // Создаем прозрачное окно на весь экран
            ImGui::SetNextWindowSize(ImVec2(g_screenWidth, g_screenHeight));
            ImGui::SetNextWindowPos(ImVec2(0, 0));
            ImGui::Begin("ESPOverlay", nullptr, ImGuiWindowFlags_NoTitleBar | ImGuiWindowFlags_NoResize | ImGuiWindowFlags_NoMove | ImGuiWindowFlags_NoScrollbar | ImGuiWindowFlags_NoSavedSettings | ImGuiWindowFlags_NoBackground | ImGuiWindowFlags_NoInputs);
            
            DrawESP();
            
            ImGui::End();
            ImGui::Render();
            
            // Рендер ImGui в текущий кадр (упрощенная схема)
            ImDrawData* draw_data = ImGui::GetDrawData();
            if (draw_data && g_queue) {
                id<MTLCommandBuffer> cmdBuf = [g_queue commandBuffer];
                // Внимание: для полной работы нужен encoder и renderPassDescriptor от Unity
                // Здесь мы просто коммитим буфер, чтобы проверить инициализацию
                [cmdBuf commit];
            }
        }

        usleep(16000); // ~60 FPS
    }
    return nullptr;
}

// === ТОЧКА ВХОДА ===
__attribute__((constructor))
static void Initialize() {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        
        // 1. Хук на CAMetalLayer для инициализации Metal
        Class CAMetalLayerClass = objc_getClass("CAMetalLayer");
        if (CAMetalLayerClass) {
            Method m = class_getInstanceMethod(CAMetalLayerClass, @selector(nextDrawable));
            orig_nextDrawable = (NextDrawableFn)method_setImplementation(m, (IMP)hooked_nextDrawable);
        }

        // 2. Хук на OnPhotonInstantiate (заглушка, так как fishhook требует символа)
        // В реальном проекте здесь нужно использовать прямой байт-патч или найти символ
        uintptr_t assemblyBase = GetAssemblyBase("Assembly-CSharp");
        if (assemblyBase) {
             // uintptr_t targetAddr = assemblyBase + PM_ON_INSTANTIATE_RVA;
             // Здесь должна быть логика установки хука
        }

        // 3. Запуск потока ESP
        pthread_t thread;
        pthread_create(&thread, nullptr, EspLoop, nullptr);
    });
}
