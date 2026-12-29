#pragma once
#ifndef _WIN32_WINNT
#define _WIN32_WINNT 0x0A00
#endif
#ifndef NTDDI_VERSION
#define NTDDI_VERSION 0x0A000002
#endif
#ifndef UNICODE
#define UNICODE
#endif
#ifndef _UNICODE
#define _UNICODE
#endif
#define NOMINMAX
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <shlobj.h>
#include <shobjidl.h>
#include <thumbcache.h>
#include <wrl/client.h>
#include <array>
#include <string>
#include <vector>

namespace ca {
using Microsoft::WRL::ComPtr;
extern HINSTANCE module;
extern LONG objects;

// Keep these IDs in sync with packaging/ClickAPK.nsi.
constexpr CLSID iconId = {0xc6cd92f4,0xac12,0x4f3f,{0xa7,0x60,0xf4,0x00,0xda,0xc2,0x3e,0xd6}};
constexpr CLSID thumbId = {0x856b9881,0xf122,0x4b75,{0x9f,0xa2,0xbc,0x0e,0x27,0x2c,0x0c,0xb2}};
constexpr CLSID previewId = {0x44d590da,0x8690,0x4662,{0x90,0xf1,0x72,0x33,0xb0,0x9a,0x3b,0x92}};
constexpr CLSID tipId = {0x9e9b163b,0x93ac,0x4a81,{0x8c,0xf2,0x77,0xab,0xa0,0xbb,0xa5,0x81}};

struct Metadata {
    std::array<std::wstring, 6> fields; // label, package, version name/code, min/target SDK
    std::vector<BYTE> png;
    ULONGLONG size = 0;
};

std::wstring sibling(const wchar_t* name);
bool useChinese();
enum class InspectMode { Preview, InfoTip };
bool inspect(const std::wstring& path, IStream* stream, DWORD timeLimit, Metadata& result,
             InspectMode mode = InspectMode::Preview);
HBITMAP bitmap(const Metadata& meta, UINT edge);
HICON icon(const Metadata& meta, UINT edge);

class Counted {
public:
    Counted() { InterlockedIncrement(&objects); }
    virtual ~Counted() { InterlockedDecrement(&objects); }
    ULONG acquire() { return InterlockedIncrement(&refs); }
    ULONG release() {
        LONG left = InterlockedDecrement(&refs);
        if (!left) delete this;
        return left;
    }
private:
    LONG refs = 1;
};

// Stream-based initialization keeps Windows' thumbnail/preview process isolation intact.
struct Input {
    ComPtr<IStream> stream;
    std::wstring path;
    HRESULT init(const wchar_t* value) noexcept {
        if (!value || !*value) return E_INVALIDARG;
        if (stream || !path.empty()) return HRESULT_FROM_WIN32(ERROR_ALREADY_INITIALIZED);
        try { path.assign(value); return S_OK; } catch (...) { return E_OUTOFMEMORY; }
    }
    HRESULT init(IStream* value) {
        if (!value) return E_POINTER;
        if (stream || !path.empty()) return HRESULT_FROM_WIN32(ERROR_ALREADY_INITIALIZED);
        stream = value;
        return S_OK;
    }
};
HRESULT createPreview(REFIID iid, void** out);
HRESULT createInfoTip(REFIID iid, void** out);
}
