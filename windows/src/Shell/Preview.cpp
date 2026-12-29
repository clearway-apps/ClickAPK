#include "Shell.h"
#include <algorithm>
#include <atomic>
#include <commctrl.h>
#include <memory>
#include <strsafe.h>

namespace ca {
namespace {
// Explorer runs in a separate process. The installed app mirrors only the
// language choice here, so no installer settings or history need to be read.
bool useChinese() {
    wchar_t choice[16]{};
    DWORD bytes = sizeof(choice);
    if (RegGetValueW(HKEY_CURRENT_USER, L"Software\\ClickAPK", L"Language",
                     RRF_RT_REG_SZ, nullptr, choice, &bytes) == ERROR_SUCCESS) {
        if (wcscmp(choice, L"zh-Hans") == 0) return true;
        if (wcscmp(choice, L"en") == 0) return false;
    }
    return PRIMARYLANGID(GetUserDefaultUILanguage()) == LANG_CHINESE;
}

// Keep the preview host responsive while the read-only inspector processes the file.
// Neither a worker nor a posted window message owns a pointer to the preview object.
struct ViewData {
    Metadata meta;
    bool success = false;
    std::atomic<bool> ready{false};
    std::atomic<bool> cancelled{false};
};

struct PreviewWork {
    std::shared_ptr<ViewData> data;
    std::wstring path;
    ComPtr<IStream> marshalled;
    HWND window = nullptr;
    HMODULE owner = nullptr;

    static void CALLBACK execute(PTP_CALLBACK_INSTANCE callback, void* context) noexcept {
        std::unique_ptr<PreviewWork> work(static_cast<PreviewWork*>(context));
        FreeLibraryWhenCallbackReturns(callback, work->owner);
        const HRESULT init = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
        auto& data = *work->data;
        if (SUCCEEDED(init)) {
            ComPtr<IStream> source;
            if (work->marshalled)
                CoGetInterfaceAndReleaseStream(work->marshalled.Detach(), IID_PPV_ARGS(source.GetAddressOf()));
            if (!data.cancelled.load()) {
                try { data.success = inspect(work->path, source.Get(), 4000, data.meta); }
                catch (...) { data.success = false; }
            }
            source.Reset();
            CoUninitialize();
        }
        data.ready.store(true);
        if (!data.cancelled.load()) InvalidateRect(work->window, nullptr, FALSE);
    }
};

class Preview final : public Counted, public IPreviewHandler, public IInitializeWithStream,
                      public IInitializeWithFile, public IOleWindow, public IObjectWithSite,
                      public IPreviewHandlerVisuals {
    Input input;
    HWND parent = nullptr, view = nullptr;
    RECT bounds{};
    ComPtr<IUnknown> site;
    COLORREF background = GetSysColor(COLOR_WINDOW);
    COLORREF foreground = GetSysColor(COLOR_WINDOWTEXT);
    LOGFONTW font{};
    std::shared_ptr<ViewData> data;
    HICON image = nullptr;
    int imageEdge = 0;

    void invalidate() { if (view) InvalidateRect(view, nullptr, FALSE); }
    void paint(HWND hwnd, HDC dc) {
        RECT r{};
        GetClientRect(hwnd, &r);
        const int width = r.right, height = r.bottom;
        SetDCBrushColor(dc, background);
        FillRect(dc, &r, static_cast<HBRUSH>(GetStockObject(DC_BRUSH)));
        if (!width || !height || !data) return;
        SetBkMode(dc, TRANSPARENT);
        const int dpi = static_cast<int>(GetDpiForWindow(hwnd));
        auto scale = [dpi](int value) { return MulDiv(value, dpi ? dpi : 96, 96); };
        const int pad = std::min(scale(18), width / 8);
        const COLORREF muted = RGB((GetRValue(foreground) * 7 + GetRValue(background) * 3) / 10,
          (GetGValue(foreground) * 7 + GetGValue(background) * 3) / 10,
          (GetBValue(foreground) * 7 + GetBValue(background) * 3) / 10);
        auto line = [&](LPCWSTR text, RECT rect, int size, int weight, COLORREF color, int align) {
            LOGFONTW f = font;
            f.lfHeight = -scale(size);
            f.lfWeight = weight;
            HFONT h = CreateFontIndirectW(&f);
            HGDIOBJ old = h ? SelectObject(dc, h) : nullptr;
            ::SetTextColor(dc, color);
            DrawTextW(dc, text, -1, &rect, DT_SINGLELINE | DT_END_ELLIPSIS | DT_NOPREFIX | DT_VCENTER | align);
            if (old) SelectObject(dc, old);
            if (h) DeleteObject(h);
        };
        const bool zh = useChinese();
        if (!data->ready.load() || !data->success) {
            line(data->ready.load() ? (zh ? L"无法预览此安装包" : L"Preview unavailable")
                                    : (zh ? L"正在读取安装包…" : L"Reading package…"),
                {pad, 0, width - pad, height}, 14, FW_NORMAL, muted, DT_CENTER);
            return;
        }

        const auto& m = data->meta;
        const auto& v = m.fields;
        int y = pad;
        const int edge = std::max(0, std::min({width - 2 * pad, height / 4, scale(104)}));
        if (edge >= scale(32)) {
            if (edge != imageEdge) {
                if (image) DestroyIcon(image);
                image = nullptr;
                image = icon(m, static_cast<UINT>(edge));
                imageEdge = edge;
            }
            if (image) DrawIconEx(dc, (width - edge) / 2, y, image, edge, edge, 0, nullptr, DI_NORMAL);
            y += edge + scale(8);
        }
        line(v[0].empty() ? (zh ? L"Android 应用" : L"Android app") : v[0].c_str(), {pad, y, width-pad, y+scale(29)},
             19, FW_SEMIBOLD, foreground, DT_CENTER);
        y += scale(29);
        line(v[1].c_str(), {pad, y, width-pad, y+scale(22)}, 13, FW_NORMAL, muted, DT_CENTER);
        y += scale(34);
        const int row = std::clamp((height-y-pad) / 5, scale(22), scale(36));
        const int labelWidth = std::min(width / 2, scale(zh ? 95 : 108));
        auto item = [&](LPCWSTR label, LPCWSTR value) {
            if (y >= height) return;
            line(label, {pad, y, pad + labelWidth, y + row}, 13, FW_NORMAL, muted, DT_LEFT);
            line(*value ? value : L"—", {pad + labelWidth, y, width-pad, y+row},
                 14, FW_MEDIUM, foreground, DT_RIGHT);
            y += row;
        };
        item(zh ? L"版本名" : L"Version", v[2].c_str());
        item(zh ? L"版本代码" : L"Version code", v[3].c_str());
        item(zh ? L"最低 SDK" : L"Minimum SDK", v[4].c_str());
        item(zh ? L"目标 SDK" : L"Target SDK", v[5].c_str());
        wchar_t size[64]{};
        StringCchPrintfW(size, 64, L"%.2f MiB", static_cast<double>(m.size) / 1048576.0);
        item(zh ? L"文件大小" : L"File size", size);
    }

    static LRESULT CALLBACK dispatch(HWND hwnd, UINT message, WPARAM w, LPARAM l,
                                     UINT_PTR id, DWORD_PTR pointer) noexcept {
        auto* self = reinterpret_cast<Preview*>(pointer);
        if (message == WM_PRINTCLIENT && w) {
            HDC dc = reinterpret_cast<HDC>(w);
            const int state = SaveDC(dc);
            try { self->paint(hwnd, dc); } catch (...) {}
            if (state) RestoreDC(dc, state);
            return 0;
        }
        if (message == WM_PAINT) {
            PAINTSTRUCT ps{};
            HDC dc = BeginPaint(hwnd, &ps);
            try { if (dc) self->paint(hwnd, dc); } catch (...) {}
            EndPaint(hwnd, &ps);
            return 0;
        }
        if (message == WM_ERASEBKGND) return 1;
        if (message == WM_NCDESTROY) {
            RemoveWindowSubclass(hwnd, dispatch, id);
            self->view = nullptr;
        }
        return DefSubclassProc(hwnd, message, w, l);
    }

    HRESULT begin() {
        auto work = std::make_unique<PreviewWork>();
        work->path = input.path;
        data = work->data = std::make_shared<ViewData>();
        work->window = view;
        if (input.stream) {
            HRESULT hr = CoMarshalInterThreadInterfaceInStream(IID_IStream, input.stream.Get(), &work->marshalled);
            if (FAILED(hr)) return hr;
        }
        // Transfer a module reference to the callback so Unload can return immediately.
        if (GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS,
                               reinterpret_cast<LPCWSTR>(&module), &work->owner)) {
            if (TrySubmitThreadpoolCallback(&PreviewWork::execute, work.get(), nullptr)) {
                work.release();
                return S_OK;
            }
            FreeLibrary(work->owner);
        }
        if (work->marshalled) CoReleaseMarshalData(work->marshalled.Get());
        return E_FAIL;
    }

public:
    Preview() { StringCchCopyW(font.lfFaceName, LF_FACESIZE, L"Segoe UI"); }
    ~Preview() override { Unload(); }
    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID iid, void** out) override {
        if (!out) return E_POINTER;
        *out = nullptr;
        if (iid == IID_IUnknown || iid == __uuidof(IPreviewHandler))
            *out = static_cast<IPreviewHandler*>(this);
        else if (iid == __uuidof(IInitializeWithStream)) *out = static_cast<IInitializeWithStream*>(this);
        else if (iid == __uuidof(IInitializeWithFile)) *out = static_cast<IInitializeWithFile*>(this);
        else if (iid == IID_IOleWindow) *out = static_cast<IOleWindow*>(this);
        else if (iid == IID_IObjectWithSite) *out = static_cast<IObjectWithSite*>(this);
        else if (iid == __uuidof(IPreviewHandlerVisuals)) *out = static_cast<IPreviewHandlerVisuals*>(this);
        if (!*out) return E_NOINTERFACE;
        AddRef();
        return S_OK;
    }
    ULONG STDMETHODCALLTYPE AddRef() override { return acquire(); }
    ULONG STDMETHODCALLTYPE Release() override { return release(); }
    HRESULT STDMETHODCALLTYPE Initialize(IStream* src, DWORD) override { return input.init(src); }
    HRESULT STDMETHODCALLTYPE Initialize(LPCWSTR src, DWORD) override { return input.init(src); }
    HRESULT STDMETHODCALLTYPE SetWindow(HWND hwnd, const RECT* rect) override {
        if (!hwnd || !rect) return E_INVALIDARG;
        parent = hwnd;
        if (view) SetParent(view, parent);
        return SetRect(rect);
    }
    HRESULT STDMETHODCALLTYPE SetRect(const RECT* rect) override {
        if (!rect) return E_POINTER;
        bounds = *rect;
        if (view) MoveWindow(view, rect->left, rect->top, rect->right - rect->left,
                              rect->bottom - rect->top, TRUE);
        return S_OK;
    }
    HRESULT STDMETHODCALLTYPE DoPreview() override {
        if (!parent || view || (!input.stream && input.path.empty())) return E_UNEXPECTED;
        view = CreateWindowExW(0, L"STATIC", L"", WS_CHILD | WS_CLIPSIBLINGS,
                bounds.left, bounds.top, bounds.right - bounds.left, bounds.bottom - bounds.top,
                parent, nullptr, module, nullptr);
        if (!view) return E_FAIL;
        if (!SetWindowSubclass(view, dispatch, 1, reinterpret_cast<DWORD_PTR>(this))) {
            DestroyWindow(view);
            view = nullptr;
            return E_FAIL;
        }
        HRESULT result = E_OUTOFMEMORY;
        try { result = begin(); } catch (...) {}
        if (FAILED(result)) { Unload(); return result; }
        ShowWindow(view, SW_SHOWNA);
        return S_OK;
    }
    HRESULT STDMETHODCALLTYPE Unload() override {
        if (data) data->cancelled.store(true);
        if (view) { RemoveWindowSubclass(view, dispatch, 1); DestroyWindow(view); view = nullptr; }
        if (image) { DestroyIcon(image); image = nullptr; imageEdge = 0; }
        data.reset();
        input.stream.Reset();
        input.path.clear();
        return S_OK;
    }
    HRESULT STDMETHODCALLTYPE SetFocus() override {
        if (!view) return E_UNEXPECTED;
        ::SetFocus(view);
        return S_OK;
    }
    HRESULT STDMETHODCALLTYPE QueryFocus(HWND* out) override {
        if (!out) return E_POINTER;
        *out = GetFocus();
        return S_OK;
    }
    HRESULT STDMETHODCALLTYPE TranslateAccelerator(MSG* msg) override {
        if (!msg) return E_POINTER;
        ComPtr<IPreviewHandlerFrame> frame;
        if (site && SUCCEEDED(site.As(&frame))) return frame->TranslateAccelerator(msg);
        return S_FALSE;
    }
    HRESULT STDMETHODCALLTYPE GetWindow(HWND* out) override {
        if (!out) return E_POINTER;
        *out = view ? view : parent;
        return *out ? S_OK : E_FAIL;
    }
    HRESULT STDMETHODCALLTYPE ContextSensitiveHelp(BOOL) override { return E_NOTIMPL; }
    HRESULT STDMETHODCALLTYPE SetSite(IUnknown* value) override { site = value; return S_OK; }
    HRESULT STDMETHODCALLTYPE GetSite(REFIID iid, void** out) override {
        if (!out) return E_POINTER;
        *out = nullptr;
        return site ? site->QueryInterface(iid, out) : E_FAIL;
    }
    HRESULT STDMETHODCALLTYPE SetBackgroundColor(COLORREF color) override {
        background = color; invalidate(); return S_OK;
    }
    HRESULT STDMETHODCALLTYPE SetTextColor(COLORREF color) override {
        foreground = color; invalidate(); return S_OK;
    }
    HRESULT STDMETHODCALLTYPE SetFont(const LOGFONTW* value) override {
        if (!value) return E_POINTER;
        font = *value; invalidate(); return S_OK;
    }
};
}
HRESULT createPreview(REFIID iid, void** out) {
    auto* object = new Preview();
    auto hr = object->QueryInterface(iid, out);
    object->Release();
    return hr;
}
}
