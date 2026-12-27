// Stand-in for AMD's driver library on CI machines without an AMD card. It is compiled against AMD's own headers,
// so wrong slots or argument sizes in tweak.ps1 fail here.
#include <windows.h>
#include <stdio.h>
#include <stdlib.h>
#include "ADLX.h"
#include "ISystem.h"
#include "I3DSettings.h"

typedef struct Card {
    IADLXGPU gpu;
    IADLX3DAntiLag antiLag;
    IADLX3DAntiLag1 plus;
    IADLX3DChill chill;
    char supported, on, chillOn, level, path[32];
} Card;

static Card cards[8];
static int count, open;
static IADLXGPUList list;
static IADLX3DSettingsServices services;

#define CARD(item, field) CONTAINING_RECORD(item, Card, field)
#define RELEASE(name, type) static adlx_long ADLX_STD_CALL name(type *self) { return --open; }
RELEASE(ReleaseGpu, IADLXGPU)
RELEASE(ReleaseList, IADLXGPUList)
RELEASE(ReleaseServices, IADLX3DSettingsServices)
RELEASE(ReleaseAntiLag, IADLX3DAntiLag)
RELEASE(ReleasePlus, IADLX3DAntiLag1)
RELEASE(ReleaseChill, IADLX3DChill)

static ADLX_RESULT ADLX_STD_CALL PnpString(IADLXGPU *self, const char **path) { *path = CARD(self, gpu)->path; return ADLX_OK; }
static const IADLXGPUVtbl gpuTable = { .Release = ReleaseGpu, .PNPString = PnpString };

static ADLX_RESULT ADLX_STD_CALL GetLevel(IADLX3DAntiLag1 *self, ADLX_ANTILAG_STATE *level) { *level = CARD(self, plus)->level; return ADLX_OK; }
static const IADLX3DAntiLag1Vtbl plusTable = { .Release = ReleasePlus, .GetLevel = GetLevel };

// The first card is too old for Anti-Lag+.
static ADLX_RESULT ADLX_STD_CALL Cast(IADLX3DAntiLag *self, const wchar_t *id, void **result) {
    if (CARD(self, antiLag) == cards || wcscmp(id, IID_IADLX3DAntiLag1())) return ADLX_UNKNOWN_INTERFACE;
    *result = &CARD(self, antiLag)->plus;
    open++;
    return ADLX_OK;
}
static ADLX_RESULT ADLX_STD_CALL Supported(IADLX3DAntiLag *self, adlx_bool *yes) { *yes = CARD(self, antiLag)->supported; return ADLX_OK; }
static ADLX_RESULT ADLX_STD_CALL Enabled(IADLX3DAntiLag *self, adlx_bool *yes) { *yes = CARD(self, antiLag)->on; return ADLX_OK; }
static ADLX_RESULT ADLX_STD_CALL SetEnabled(IADLX3DAntiLag *self, adlx_bool on) {
    Card *card = CARD(self, antiLag);
    if (!card->supported) return ADLX_NOT_SUPPORTED;
    card->on = on;
    if (on) card->chillOn = 0;
    return ADLX_OK;
}
static const IADLX3DAntiLagVtbl antiLagTable = {
    .Release = ReleaseAntiLag, .QueryInterface = Cast, .IsSupported = Supported, .IsEnabled = Enabled, .SetEnabled = SetEnabled };

static ADLX_RESULT ADLX_STD_CALL ChillEnabled(IADLX3DChill *self, adlx_bool *yes) { *yes = CARD(self, chill)->chillOn; return ADLX_OK; }
static const IADLX3DChillVtbl chillTable = { .Release = ReleaseChill, .IsEnabled = ChillEnabled };

static ADLX_RESULT ADLX_STD_CALL GetAntiLag(IADLX3DSettingsServices *self, IADLXGPU *gpu, IADLX3DAntiLag **result) { *result = &CARD(gpu, gpu)->antiLag; open++; return ADLX_OK; }
static ADLX_RESULT ADLX_STD_CALL GetChill(IADLX3DSettingsServices *self, IADLXGPU *gpu, IADLX3DChill **result) { *result = &CARD(gpu, gpu)->chill; open++; return ADLX_OK; }
static const IADLX3DSettingsServicesVtbl servicesTable = { .Release = ReleaseServices, .GetAntiLag = GetAntiLag, .GetChill = GetChill };

static adlx_uint ADLX_STD_CALL Size(IADLXGPUList *self) { return count; }
static ADLX_RESULT ADLX_STD_CALL At(IADLXGPUList *self, const adlx_uint index, IADLXGPU **result) { *result = &cards[index].gpu; open++; return ADLX_OK; }
static const IADLXGPUListVtbl listTable = { .Release = ReleaseList, .Size = Size, .At_GPUList = At };

static ADLX_RESULT ADLX_STD_CALL GetGPUs(IADLXSystem *self, IADLXGPUList **result) { *result = &list; open++; return ADLX_OK; }
static ADLX_RESULT ADLX_STD_CALL GetServices(IADLXSystem *self, IADLX3DSettingsServices **result) { *result = &services; open++; return ADLX_OK; }
static const IADLXSystemVtbl systemTable = { .GetGPUs = GetGPUs, .Get3DSettingsServices = GetServices };
static IADLXSystem adlx = { &systemTable };

static FILE *Open(const char *mode) {
    char path[MAX_PATH];
    sprintf(path, "%s\\amd.txt", getenv("TEMP"));
    return fopen(path, mode);
}

__declspec(dllexport) ADLX_RESULT ADLX_CDECL_CALL ADLXQueryFullVersion(adlx_uint64 *version) { *version = ADLX_FULL_VERSION; return ADLX_OK; }

__declspec(dllexport) ADLX_RESULT ADLX_CDECL_CALL ADLXInitialize(adlx_uint64 version, IADLXSystem **system) {
    FILE *file = Open("r");
    if (version != ADLX_FULL_VERSION) return ADLX_BAD_VER;
    list.pVtbl = &listTable;
    services.pVtbl = &servicesTable;
    open = 0;
    for (count = 0; file && count < 8; count++) {
        Card *card = &cards[count];
        if (fscanf(file, " %c%c%c%c", &card->supported, &card->on, &card->chillOn, &card->level) != 4) break;
        card->supported -= '0'; card->on -= '0'; card->chillOn -= '0'; card->level -= '0';
        card->gpu.pVtbl = &gpuTable;
        card->antiLag.pVtbl = &antiLagTable;
        card->plus.pVtbl = &plusTable;
        card->chill.pVtbl = &chillTable;
        sprintf(card->path, "PCI\\VEN_1002\\%d", count);
    }
    if (file) fclose(file);
    *system = &adlx;
    return ADLX_OK;
}

__declspec(dllexport) ADLX_RESULT ADLX_CDECL_CALL ADLXTerminate(void) {
    FILE *file = Open("w");
    for (int i = 0; i < count; i++) fprintf(file, "%s%d%d%d%d", i ? " " : "", cards[i].supported, cards[i].on, cards[i].chillOn, cards[i].level);
    // Every object has to be given back.
    if (open) fprintf(file, " leak=%d", open);
    fclose(file);
    return ADLX_OK;
}
