#pragma once
#include <cstdint>

// === БАЗОВЫЕ СМЕЩЕНИЯ UNITY IL2CPP (iOS ARM64e) ===
constexpr uintptr_t UNITY_HEADER = 0x10;
constexpr uintptr_t TRANSFORM_POS_OFFSET = 0x38;

// PlayerController (Image 0: Assembly-CSharp.dll)
constexpr uintptr_t PC_TEAM          = 0x59;
constexpr uintptr_t PC_TRANSFORM     = 0xD8;
constexpr uintptr_t PC_PHOTON_PLAYER = 0x130;
constexpr uintptr_t PC_VISIBLE       = 0xB0;

// PhotonPlayer (Image 0: Assembly-CSharp.dll)
constexpr uintptr_t PP_IS_LOCAL      = 0x20; // bool IsLocal

// Camera (Image 11: UnityEngine.CoreModule.dll)
constexpr uintptr_t CAM_GET_MAIN     = 0x31F41B0;
constexpr uintptr_t CAM_W2S          = 0x31F3EDC;
constexpr uintptr_t CAM_GET_WIDTH    = 0x31F3554;
constexpr uintptr_t CAM_GET_HEIGHT   = 0x31F3594;

// PlayerManager.OnPhotonInstantiate (Image 0: Assembly-CSharp.dll)
constexpr uintptr_t PM_ON_INSTANTIATE_RVA = 0x1528FE4;

struct Vector3 { float x, y, z; };
struct Vector2 { float x, y; };
