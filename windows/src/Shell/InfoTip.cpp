#include "Shell.h"
#include <new>

namespace ca {
namespace {
HRESULT copyText(const std::wstring& text, LPWSTR* out) {
    if (!out) return E_POINTER;
    *out = nullptr;
    if (text.empty()) return S_FALSE;
    const size_t bytes = (text.size() + 1) * sizeof(wchar_t);
    *out = static_cast<LPWSTR>(CoTaskMemAlloc(bytes));
    if (!*out) return E_OUTOFMEMORY;
    memcpy(*out, text.c_str(), bytes);
    return S_OK;
}

// Explorer can initialize an info tip via IPersistFile or one of the newer
// IInitializeWith* interfaces. Parsing stays in the read-only worker.
class InfoTip final : public Counted, public IQueryInfo, public IPersistFile,
                      public IInitializeWithFile, public IInitializeWithItem, public IInitializeWithStream {
    Input input;
public:
    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID iid, void** out) override {
        if (!out) return E_POINTER;
        *out = nullptr;
        if (iid == IID_IUnknown || iid == IID_IQueryInfo) *out = static_cast<IQueryInfo*>(this);
        else if (iid == IID_IPersist || iid == IID_IPersistFile) *out = static_cast<IPersistFile*>(this);
        else if (iid == __uuidof(IInitializeWithFile)) *out = static_cast<IInitializeWithFile*>(this);
        else if (iid == __uuidof(IInitializeWithItem)) *out = static_cast<IInitializeWithItem*>(this);
        else if (iid == __uuidof(IInitializeWithStream)) *out = static_cast<IInitializeWithStream*>(this);
        if (!*out) return E_NOINTERFACE;
        AddRef();
        return S_OK;
    }
    ULONG STDMETHODCALLTYPE AddRef() override { return acquire(); }
    ULONG STDMETHODCALLTYPE Release() override { return release(); }
    HRESULT STDMETHODCALLTYPE GetClassID(CLSID* id) override {
        if (!id) return E_POINTER;
        *id = tipId;
        return S_OK;
    }
    HRESULT STDMETHODCALLTYPE IsDirty() override { return S_FALSE; }
    HRESULT STDMETHODCALLTYPE Save(LPCOLESTR, BOOL) override { return E_NOTIMPL; }
    HRESULT STDMETHODCALLTYPE SaveCompleted(LPCOLESTR) override { return E_NOTIMPL; }
    HRESULT STDMETHODCALLTYPE GetCurFile(LPOLESTR* out) override { return copyText(input.path, out); }
    HRESULT STDMETHODCALLTYPE Load(LPCOLESTR path, DWORD) override {
        input.path.clear();
        input.stream.Reset();
        return input.init(path);
    }
    HRESULT STDMETHODCALLTYPE Initialize(LPCWSTR path, DWORD) override { return input.init(path); }
    HRESULT STDMETHODCALLTYPE Initialize(IStream* stream, DWORD) override { return input.init(stream); }
    HRESULT STDMETHODCALLTYPE Initialize(IShellItem* item, DWORD) override {
        if (!item) return E_INVALIDARG;
        PWSTR path = nullptr;
        HRESULT hr = item->GetDisplayName(SIGDN_FILESYSPATH, &path);
        if (SUCCEEDED(hr)) hr = input.init(path);
        CoTaskMemFree(path);
        return hr;
    }
    HRESULT STDMETHODCALLTYPE GetInfoFlags(DWORD* flags) noexcept override {
        if (!flags) return E_POINTER;
        *flags = 0;
        return S_OK;
    }
    HRESULT STDMETHODCALLTYPE GetInfoTip(DWORD flags, LPWSTR* out) noexcept override {
        if (!out) return E_POINTER;
        *out = nullptr;
        try {
            if (flags & QITIPF_USENAME) {
                const auto slash = input.path.find_last_of(L"\\/");
                return copyText(input.path.substr(slash == std::wstring::npos ? 0 : slash + 1), out);
            }
            Metadata meta;
            const DWORD limit = flags & QITIPF_USESLOWTIP ? 2500 : 1500;
            if (!inspect(input.path, input.stream.Get(), limit, meta, InspectMode::InfoTip) ||
                meta.fields[1].empty()) return S_FALSE;
            const bool zh = useChinese();
            const auto separator = flags & QITIPF_SINGLELINE ? L"  ·  " : L"\r\n";
            const auto& fields = meta.fields;
            std::wstring text = zh ? L"包名：" : L"Package name: ";
            text += fields[1];
            text += separator;
            text += zh ? L"版本名：" : L"Version name: ";
            text += fields[2].empty() ? L"—" : fields[2];
            text += separator;
            text += zh ? L"版本代码：" : L"Version code: ";
            text += fields[3].empty() ? L"—" : fields[3];
            return copyText(text, out);
        } catch (...) { return E_OUTOFMEMORY; }
    }
};
}

HRESULT createInfoTip(REFIID iid, void** out) {
    auto* object = new InfoTip();
    const auto hr = object->QueryInterface(iid, out);
    object->Release();
    return hr;
}
}
