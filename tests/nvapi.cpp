// Stand-in for NVIDIA's driver library on CI machines without an NVIDIA card. It is compiled against NVIDIA's own header,
// so wrong function IDs, struct sizes or offsets in tweak.ps1 fail here.
#include <windows.h>
#include <cstdio>
#include <cstring>
#include <cstdlib>
#include <map>
#include <string>
#include "nvapi.h"
#include "nvapi_interface.h"
#include "NvApiDriverSettings.h"

static std::map<NvU32, NvU32> settings;
static bool ready;
static const NvDRSSessionHandle session = (NvDRSSessionHandle)0x1111;
static const NvDRSProfileHandle profile = (NvDRSProfileHandle)0x2222;

static std::string File() { return std::string(getenv("TEMP")) + "\\nvidia.txt"; }

static NvAPI_Status __cdecl Initialize() { ready = true; return NVAPI_OK; }
static NvAPI_Status __cdecl CreateSession(NvDRSSessionHandle *s) { *s = session; settings.clear(); return ready ? NVAPI_OK : NVAPI_API_NOT_INITIALIZED; }
static NvAPI_Status __cdecl DestroySession(NvDRSSessionHandle s) { return s == session ? NVAPI_OK : NVAPI_INVALID_HANDLE; }

static NvAPI_Status __cdecl LoadSettings(NvDRSSessionHandle s) {
    if (s != session) return NVAPI_INVALID_HANDLE;
    unsigned id, value;
    if (FILE *f = fopen(File().c_str(), "r")) {
        while (fscanf(f, "%x=%u", &id, &value) == 2) settings[id] = value;
        fclose(f);
    }
    return NVAPI_OK;
}

static NvAPI_Status __cdecl SaveSettings(NvDRSSessionHandle s) {
    if (s != session) return NVAPI_INVALID_HANDLE;
    FILE *f = fopen(File().c_str(), "w");
    for (auto &entry : settings) fprintf(f, "%x=%u\n", entry.first, entry.second);
    fclose(f);
    return NVAPI_OK;
}

static NvAPI_Status __cdecl GetBaseProfile(NvDRSSessionHandle s, NvDRSProfileHandle *p) { *p = profile; return s == session ? NVAPI_OK : NVAPI_INVALID_HANDLE; }

static NvAPI_Status __cdecl GetSetting(NvDRSSessionHandle s, NvDRSProfileHandle p, NvU32 id, NVDRS_SETTING *setting) {
    if (s != session || p != profile) return NVAPI_INVALID_HANDLE;
    if (setting->version != NVDRS_SETTING_VER) return NVAPI_INCOMPATIBLE_STRUCT_VERSION;
    setting->settingId = id;
    setting->settingType = NVDRS_DWORD_TYPE;
    if (!settings.count(id)) {
        // The driver knows a default for this one.
        if (id != PRERENDERLIMIT_ID) return NVAPI_SETTING_NOT_FOUND;
        setting->settingLocation = NVDRS_DEFAULT_PROFILE_LOCATION;
        setting->u32CurrentValue = PRERENDERLIMIT_DEFAULT;
        return NVAPI_OK;
    }
    setting->settingLocation = NVDRS_BASE_PROFILE_LOCATION;
    setting->u32CurrentValue = settings[id];
    return NVAPI_OK;
}

static NvAPI_Status __cdecl SetSetting(NvDRSSessionHandle s, NvDRSProfileHandle p, NVDRS_SETTING *setting) {
    if (s != session || p != profile) return NVAPI_INVALID_HANDLE;
    if (setting->version != NVDRS_SETTING_VER) return NVAPI_INCOMPATIBLE_STRUCT_VERSION;
    if (setting->settingType != NVDRS_DWORD_TYPE) return NVAPI_INVALID_ARGUMENT;
    settings[setting->settingId] = setting->u32CurrentValue;
    return NVAPI_OK;
}

static NvAPI_Status __cdecl DeleteProfileSetting(NvDRSSessionHandle s, NvDRSProfileHandle p, NvU32 id) {
    if (s != session || p != profile) return NVAPI_INVALID_HANDLE;
    return settings.erase(id) ? NVAPI_OK : NVAPI_SETTING_NOT_FOUND;
}

extern "C" __declspec(dllexport) void *__cdecl nvapi_QueryInterface(NvU32 id) {
    static const struct { const char *name; void *function; } functions[] = {
        { "NvAPI_Initialize", (void *)Initialize },
        { "NvAPI_DRS_CreateSession", (void *)CreateSession },
        { "NvAPI_DRS_DestroySession", (void *)DestroySession },
        { "NvAPI_DRS_LoadSettings", (void *)LoadSettings },
        { "NvAPI_DRS_SaveSettings", (void *)SaveSettings },
        { "NvAPI_DRS_GetBaseProfile", (void *)GetBaseProfile },
        { "NvAPI_DRS_GetSetting", (void *)GetSetting },
        { "NvAPI_DRS_SetSetting", (void *)SetSetting },
        { "NvAPI_DRS_DeleteProfileSetting", (void *)DeleteProfileSetting },
    };
    for (auto &entry : nvapi_interface_table)
        if (entry.id == id)
            for (auto &function : functions)
                if (!strcmp(function.name, entry.func)) return function.function;
    return nullptr;
}
