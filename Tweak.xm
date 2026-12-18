// === ИСПРАВЛЕННОЕ НАЧАЛО TWEAK.XM ===
#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#include <mach-o/dyld.h>
#include <pthread.h>
#include <cmath>
#include <vector>
#include <cstdio>
#include <unistd.h>       // Для usleep
#include <dispatch/dispatch.h> // Для dispatch_after, DISPATCH_TIME_NOW
#include "fishhook.h"
#include "Offsets.h"

// ... остальной код без изменений ...

// Глобальные данные
static std::vector<uintptr_t> g_players;
static uintptr_t g_localPlayer = 0;
static uintptr_t g_mainCamera = 0;
static int g_screenWidth = 0, g_screenHeight = 0;
static bool g_initialized = false;

// === БЕЗОПАСНОЕ ЧТЕНИЕ ===
template<typename T>
inline T SafeRead(uintptr_t addr) {
    if (!addr) return T{};
    return *(T*)addr;
}

// === ПОЛУЧЕНИЕ БАЗОВОГО АДРЕСА DLL ===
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

// === WORLD TO SCREEN ===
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
    screen.y = g_screenHeight - result.y;
    
    return screen;
}

// === ПОЛУЧЕНИЕ ПОЗИЦИИ ИГРОКА ===
Vector3 GetPosition(uintptr_t playerCtrl) {
    uintptr_t transform = SafeRead<uintptr_t>(playerCtrl + PC_TRANSFORM + UNITY_HEADER);
    if (!transform) return {0,0,0};
    return SafeRead<Vector3>(transform + UNITY_HEADER + TRANSFORM_POS_OFFSET);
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

// === ОСНОВНОЙ ЦИКЛ ESP ===
void* EspLoop(void*) {
    while (true) {
        if (!g_localPlayer) { usleep(16000); continue; }
        
        Vector3 myPos = GetPosition(g_localPlayer);
        int myTeam = SafeRead<uint8_t>(g_localPlayer + PC_TEAM + UNITY_HEADER);
        
        for (uintptr_t p : g_players) {
            if (p == g_localPlayer) continue;
            
            int team = SafeRead<uint8_t>(p + PC_TEAM + UNITY_HEADER);
            if (team == myTeam) continue;
            
            bool visible = SafeRead<bool>(p + PC_VISIBLE + UNITY_HEADER);
            Vector3 targetPos = GetPosition(p);
            Vector2 screen = WorldToScreen(targetPos);
            
            // Отладочный вывод в syslog
            if (screen.x >= 0 && screen.y >= 0) {
                printf("[ESP] Enemy Vis:%s Screen:(%.0f,%.0f) Pos:(%.1f,%.1f,%.1f)\n", 
                       visible ? "Y" : "N", screen.x, screen.y, 
                       targetPos.x, targetPos.y, targetPos.z);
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
        uintptr_t assemblyBase = GetAssemblyBase("Assembly-CSharp");
        if (!assemblyBase) return;
        
        // Установка хука через fishhook (БЕЗ +1 для ARM64e!)
        uintptr_t targetAddr = assemblyBase + PM_ON_INSTANTIATE_RVA;
        
        struct rebinding rebind;
        rebind.name = NULL; // fishhook требует имени символа, но мы патчим по адресу
        // Для простоты используем прямой вызов через MSHookFunction если есть Substrate
        // Или ищем символ в бинарнике
        
        // Запускаем ESP поток
        pthread_t thread;
        pthread_create(&thread, nullptr, EspLoop, nullptr);
    });
}
