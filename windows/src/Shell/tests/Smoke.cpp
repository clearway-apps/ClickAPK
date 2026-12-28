// Native x64 Windows smoke host. Does not alter COM registrations or launch ADB.
#include "../Shell.h"
#include <shlwapi.h>
#include <cstdio>
#include <stdexcept>

namespace {
using ca::ComPtr;
using GetFactory = HRESULT (STDAPICALLTYPE*)(REFCLSID, REFIID, void**);
using CanUnload = HRESULT (STDAPICALLTYPE*)();
GetFactory factory = nullptr;
bool registered = false;

void check(HRESULT hr, const char* what) {
    if (FAILED(hr)) {
        std::fprintf(stderr, "Fail: %s, HRESULT=0x%08lx\n", what, static_cast<unsigned long>(hr));
        throw std::runtime_error(what);
    }
}
void require(bool ok, const char* what) { check(ok ? S_OK : E_FAIL, what); }

template<class T> ComPtr<T> create(REFCLSID clsid) {
    ComPtr<T> result;
    if (registered) {
        check(CoCreateInstance(clsid, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(result.GetAddressOf())),
              "CoCreateInstance");
    } else {
        ComPtr<IClassFactory> f;
        check(factory(clsid, IID_PPV_ARGS(f.GetAddressOf())), "factory");
        check(f->CreateInstance(nullptr, IID_PPV_ARGS(result.GetAddressOf())), "create");
    }
    return result;
}

// The fixture's background is #005a9c. Generic fallback icons must not pass.
bool hasFixtureColor(HDC dc, int x, int height) {
    for (int y = 0; y < height; y += 3)
        if (GetPixel(dc, x, y) == RGB(0, 90, 156)) return true;
    return false;
}

struct Canvas {
    HDC dc;
    HBITMAP image;
    HGDIOBJ old;
    Canvas(int w, int h) {
        HDC screen = GetDC(nullptr);
        dc = CreateCompatibleDC(screen);
        image = CreateCompatibleBitmap(screen, w, h);
        old = SelectObject(dc, image);
        ReleaseDC(nullptr, screen);
        PatBlt(dc, 0, 0, w, h, WHITENESS);
    }
    ~Canvas() { SelectObject(dc, old); DeleteObject(image); DeleteDC(dc); }
};

ComPtr<IStream> openFile(const wchar_t* apk) {
    ComPtr<IStream> stream;
    check(SHCreateStreamOnFileEx(apk, STGM_READ | STGM_SHARE_DENY_NONE,
                                FILE_ATTRIBUTE_NORMAL, FALSE, nullptr, &stream), "open input");
    return stream;
}

void testIcon(const wchar_t* apk) {
    auto persist = create<IPersistFile>(ca::iconId);
    check(persist->Load(apk, STGM_READ), "load icon file");
    ComPtr<IExtractIconW> icon;
    check(persist->QueryInterface(IID_IExtractIconW, reinterpret_cast<void**>(icon.GetAddressOf())),
          "QI icon");
    wchar_t path[1024]{};
    int index = 0;
    UINT flags = 0;
    require(icon->GetIconLocation(GIL_ASYNC, path, 1024, &index, &flags) == E_PENDING,
            "nonblocking icon query");
    check(icon->GetIconLocation(0, path, 1024, &index, &flags), "icon key");
    require((flags & (GIL_PERINSTANCE | GIL_NOTFILENAME)) == (GIL_PERINSTANCE | GIL_NOTFILENAME),
            "per-file icon");
    HICON large = nullptr, small = nullptr;
    check(icon->Extract(path, index, &large, &small, MAKELONG(64, 16)), "extract icon");
    require(large && small, "both icon sizes");
    Canvas canvas(64, 64);
    DrawIconEx(canvas.dc, 0, 0, large, 64, 64, 0, nullptr, DI_NORMAL);
    DestroyIcon(large);
    DestroyIcon(small);
    require(hasFixtureColor(canvas.dc, 1, 64), "expected APK icon pixels");
    std::puts("PASS IExtractIconW real pixels and background scheduling");
}

void testThumbnail(const wchar_t* apk) {
    auto init = create<IInitializeWithStream>(ca::thumbId);
    auto stream = openFile(apk);
    check(init->Initialize(stream.Get(), STGM_READ), "init thumbnail");
    ComPtr<IThumbnailProvider> provider;
    check(init.As(&provider), "QI thumbnail");
    HBITMAP bmp = nullptr;
    WTS_ALPHATYPE alpha = WTSAT_UNKNOWN;
    check(provider->GetThumbnail(128, &bmp, &alpha), "thumbnail");
    BITMAP bi{};
    bool correct = bmp && alpha == WTSAT_ARGB && GetObjectW(bmp, sizeof(bi), &bi) > 0 &&
                   bi.bmWidth == 128 && bi.bmHeight == 128 && bi.bmBitsPixel == 32 &&
                   bi.bmBits && *static_cast<const DWORD*>(bi.bmBits) == 0xff005a9c;
    if (bmp) DeleteObject(bmp);
    require(correct, "thumbnail pixel and alpha format");
    std::puts("PASS IThumbnailProvider actual premultiplied ARGB");
}

void testPreview(const wchar_t* apk) {
    auto init = create<IInitializeWithStream>(ca::previewId);
    ComPtr<IPreviewHandler> preview;
    check(init.As(&preview), "QI preview");
    auto stream = openFile(apk);
    check(init->Initialize(stream.Get(), STGM_READ), "init preview");
    HWND parent = CreateWindowExW(0, L"STATIC", L"", WS_POPUP, 0, 0, 420, 600,
                                  nullptr, nullptr, GetModuleHandleW(nullptr), nullptr);
    require(parent != nullptr, "preview parent");
    RECT rect{0, 0, 420, 600};
    check(preview->SetWindow(parent, &rect), "preview parent");
    check(preview->DoPreview(), "start preview");
    HWND child = GetWindow(parent, GW_CHILD);
    require(child != nullptr, "preview child window");
    Canvas canvas(420, 600);
    bool hasIcon = false;
    ULONGLONG end = GetTickCount64() + 7000;
    while (GetTickCount64() < end) {
        MSG message{};
        while (PeekMessageW(&message, nullptr, 0, 0, PM_REMOVE)) {
            TranslateMessage(&message);
            DispatchMessageW(&message);
        }
        SendMessageW(child, WM_PRINTCLIENT, reinterpret_cast<WPARAM>(canvas.dc), PRF_CLIENT);
        hasIcon = hasFixtureColor(canvas.dc, 210, 240);
        if (hasIcon) break;
        Sleep(20);
    }
    RECT narrow{0, 0, 180, 320};
    check(preview->SetRect(&narrow), "resize");
    check(preview->Unload(), "unload preview");
    require(!IsWindow(child), "destroy preview child");
    DestroyWindow(parent);
    require(hasIcon, "async preview actual pixels");
    std::puts("PASS IPreviewHandler stream, draw, resize, unload");
}
}

int wmain(int argc, wchar_t** argv) {
    if (argc != 3) {
        std::fputs("Usage: ShellSmoke <absolute-DLL-path|--registered> <absolute-fixture.apk>\n", stderr);
        return 2;
    }
    if (FAILED(CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED))) return 3;
    HMODULE dll = nullptr;
    int result = 0;
    try {
        registered = !wcscmp(argv[1], L"--registered");
        CanUnload canUnload = nullptr;
        if (!registered) {
            dll = LoadLibraryExW(argv[1], nullptr, LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32);
            require(dll != nullptr, "load DLL");
            factory = reinterpret_cast<GetFactory>(GetProcAddress(dll, "DllGetClassObject"));
            canUnload = reinterpret_cast<CanUnload>(GetProcAddress(dll, "DllCanUnloadNow"));
            require(factory && canUnload, "COM exports");
        }
        testIcon(argv[2]);
        testThumbnail(argv[2]);
        testPreview(argv[2]);
        if (canUnload) require(canUnload() == S_OK, "COM reference cleanup");
    } catch (...) { result = 1; }
    CoUninitialize();
    if (dll) FreeLibrary(dll);
    return result;
}
