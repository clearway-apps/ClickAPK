#include "Shell.h"
#include <new>
#include <strsafe.h>

namespace ca {
HINSTANCE module = nullptr;
LONG objects = 0;

class IconHandler final : public Counted, public IPersistFile, public IExtractIconW {
    SRWLOCK lock = SRWLOCK_INIT;
    std::wstring file;
    std::wstring current() {
        AcquireSRWLockShared(&lock);
        struct Guard { SRWLOCK* p; ~Guard() { ReleaseSRWLockShared(p); } } guard{&lock};
        return file;
    }
public:
    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID iid, void** out) override {
        if (!out) return E_POINTER;
        *out = nullptr;
        if (iid == IID_IUnknown || iid == IID_IPersist || iid == IID_IPersistFile)
            *out = static_cast<IPersistFile*>(this);
        else if (iid == IID_IExtractIconW) *out = static_cast<IExtractIconW*>(this);
        if (!*out) return E_NOINTERFACE;
        AddRef();
        return S_OK;
    }
    ULONG STDMETHODCALLTYPE AddRef() override { return acquire(); }
    ULONG STDMETHODCALLTYPE Release() override { return release(); }
    HRESULT STDMETHODCALLTYPE GetClassID(CLSID* id) override {
        if (!id) return E_POINTER;
        *id = iconId;
        return S_OK;
    }
    HRESULT STDMETHODCALLTYPE IsDirty() override { return S_FALSE; }
    HRESULT STDMETHODCALLTYPE Save(LPCOLESTR, BOOL) override { return E_NOTIMPL; }
    HRESULT STDMETHODCALLTYPE SaveCompleted(LPCOLESTR) override { return E_NOTIMPL; }
    HRESULT STDMETHODCALLTYPE GetCurFile(LPOLESTR* out) override {
        if (!out) return E_POINTER;
        *out = nullptr;
        try {
            auto name = current();
            if (name.empty()) return E_UNEXPECTED;
            const auto bytes = (name.size() + 1) * sizeof(wchar_t);
            *out = static_cast<LPOLESTR>(CoTaskMemAlloc(bytes));
            if (!*out) return E_OUTOFMEMORY;
            memcpy(*out, name.c_str(), bytes);
            return S_OK;
        } catch (...) { return E_OUTOFMEMORY; }
    }
    HRESULT STDMETHODCALLTYPE Load(LPCOLESTR path, DWORD) override {
        if (!path || !*path) return E_INVALIDARG;
        try {
            std::wstring name(path);
            AcquireSRWLockExclusive(&lock);
            file.swap(name);
            ReleaseSRWLockExclusive(&lock);
            return S_OK;
        } catch (...) { return E_OUTOFMEMORY; }
    }
    HRESULT STDMETHODCALLTYPE GetIconLocation(UINT flags, LPWSTR buffer, UINT cap,
                                               int* index, UINT* resultFlags) noexcept override {
        if (!buffer || !cap || !index || !resultFlags) return E_INVALIDARG;
        buffer[0] = 0;
        *index = 0;
        *resultFlags = 0;
        try {
            if (flags & GIL_DEFAULTICON)
                return StringCchCopyW(buffer, cap, sibling(L"ClickAPK.ico").c_str());
            if (flags & GIL_ASYNC) return E_PENDING;
            const auto name = current();
            if (name.empty()) return S_FALSE;
            *resultFlags = GIL_PERINSTANCE | GIL_NOTFILENAME;
            // Include modification time so rebuilding app-debug.apk refreshes the key.
            WIN32_FILE_ATTRIBUTE_DATA attr{};
            if (GetFileAttributesExW(name.c_str(), GetFileExInfoStandard, &attr))
                *index = static_cast<int>(attr.ftLastWriteTime.dwLowDateTime & 0x7fffffff);
            if (name.size() >= cap) *resultFlags |= GIL_DONTCACHE;
            else StringCchCopyW(buffer, cap, name.c_str());
            return S_OK;
        } catch (...) { return E_OUTOFMEMORY; }
    }
    HRESULT STDMETHODCALLTYPE Extract(LPCWSTR, UINT, HICON* largeIcon, HICON* smallIcon, UINT sizes) noexcept override {
        if (!largeIcon && !smallIcon) return E_POINTER;
        if (largeIcon) *largeIcon = nullptr;
        if (smallIcon) *smallIcon = nullptr;
        try {
            Metadata meta;
            inspect(current(), nullptr, 1400, meta);
            if (largeIcon) *largeIcon = icon(meta, LOWORD(sizes) ? LOWORD(sizes) : 32);
            if (smallIcon) *smallIcon = icon(meta, HIWORD(sizes) ? HIWORD(sizes) : 16);
            if ((!largeIcon || *largeIcon) && (!smallIcon || *smallIcon)) return S_OK;
        } catch (...) {}
        if (largeIcon && *largeIcon) { DestroyIcon(*largeIcon); *largeIcon = nullptr; }
        if (smallIcon && *smallIcon) { DestroyIcon(*smallIcon); *smallIcon = nullptr; }
        return E_FAIL;
    }
};

class Thumbnail final : public Counted, public IThumbnailProvider, public IInitializeWithStream,
                        public IInitializeWithFile {
    Input input;
public:
    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID iid, void** out) override {
        if (!out) return E_POINTER;
        *out = nullptr;
        if (iid == IID_IUnknown || iid == __uuidof(IThumbnailProvider))
            *out = static_cast<IThumbnailProvider*>(this);
        else if (iid == __uuidof(IInitializeWithStream)) *out = static_cast<IInitializeWithStream*>(this);
        else if (iid == __uuidof(IInitializeWithFile)) *out = static_cast<IInitializeWithFile*>(this);
        if (!*out) return E_NOINTERFACE;
        AddRef();
        return S_OK;
    }
    ULONG STDMETHODCALLTYPE AddRef() override { return acquire(); }
    ULONG STDMETHODCALLTYPE Release() override { return release(); }
    HRESULT STDMETHODCALLTYPE Initialize(IStream* src, DWORD) override { return input.init(src); }
    HRESULT STDMETHODCALLTYPE Initialize(LPCWSTR src, DWORD) override { return input.init(src); }
    HRESULT STDMETHODCALLTYPE GetThumbnail(UINT size, HBITMAP* out, WTS_ALPHATYPE* alpha) override {
        if (!out || !alpha) return E_POINTER;
        *out = nullptr;
        *alpha = WTSAT_UNKNOWN;
        try {
            Metadata meta;
            if (!inspect(input.path, input.stream.Get(), 2800, meta)) return E_FAIL;
            *out = bitmap(meta, size);
            if (!*out) return E_FAIL;
            *alpha = WTSAT_ARGB;
            return S_OK;
        } catch (...) { return E_OUTOFMEMORY; }
    }
};

class Factory final : public Counted, public IClassFactory {
    const CLSID id;
public:
    explicit Factory(REFCLSID value) : id(value) {}
    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID iid, void** out) override {
        if (!out) return E_POINTER;
        *out = nullptr;
        if (iid != IID_IUnknown && iid != IID_IClassFactory) return E_NOINTERFACE;
        *out = static_cast<IClassFactory*>(this);
        AddRef();
        return S_OK;
    }
    ULONG STDMETHODCALLTYPE AddRef() override { return acquire(); }
    ULONG STDMETHODCALLTYPE Release() override { return release(); }
    HRESULT STDMETHODCALLTYPE CreateInstance(IUnknown* outer, REFIID iid, void** out) override {
        if (!out) return E_POINTER;
        *out = nullptr;
        if (outer) return CLASS_E_NOAGGREGATION;
        try {
            if (id == previewId) return createPreview(iid, out);
            if (id == tipId) return createInfoTip(iid, out);
            IUnknown* object = nullptr;
            if (id == iconId) object = static_cast<IPersistFile*>(new IconHandler());
            else object = static_cast<IThumbnailProvider*>(new Thumbnail());
            const auto result = object->QueryInterface(iid, out);
            object->Release();
            return result;
        } catch (...) { return E_OUTOFMEMORY; }
    }
    HRESULT STDMETHODCALLTYPE LockServer(BOOL lock) override {
        if (lock) InterlockedIncrement(&objects);
        else InterlockedDecrement(&objects);
        return S_OK;
    }
};
}

BOOL WINAPI DllMain(HINSTANCE instance, DWORD reason, LPVOID) {
    if (reason == DLL_PROCESS_ATTACH) ca::module = instance;
    return TRUE;
}

extern "C" HRESULT WINAPI DllCanUnloadNow() {
    return InterlockedCompareExchange(&ca::objects, 0, 0) == 0 ? S_OK : S_FALSE;
}

extern "C" HRESULT WINAPI DllGetClassObject(REFCLSID id, REFIID iid, void** out) {
    if (!out) return E_POINTER;
    *out = nullptr;
    if (id != ca::iconId && id != ca::thumbId && id != ca::previewId && id != ca::tipId)
        return CLASS_E_CLASSNOTAVAILABLE;
    auto* factory = new (std::nothrow) ca::Factory(id);
    if (!factory) return E_OUTOFMEMORY;
    const auto hr = factory->QueryInterface(iid, out);
    factory->Release();
    return hr;
}
