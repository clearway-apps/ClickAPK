#include "Shell.h"
#include <wincodec.h>
#include <wincrypt.h>
#include <algorithm>
#include <memory>

namespace ca {
std::wstring sibling(const wchar_t* name) {
    std::wstring file(32768, 0);
    const DWORD length = GetModuleFileNameW(module, file.data(), static_cast<DWORD>(file.size()));
    if (!length || length >= file.size()) return {};
    file.resize(length);
    const auto slash = file.find_last_of(L"\\");
    if (slash == std::wstring::npos) return {};
    file.resize(slash + 1);
    return file + name;
}

namespace {
class Handle {
public:
    HANDLE value = nullptr;
    Handle() = default;
    explicit Handle(HANDLE h) : value(h) {}
    Handle(const Handle&) = delete;
    Handle& operator=(const Handle&) = delete;
    ~Handle() { reset(); }
    explicit operator bool() const { return value && value != INVALID_HANDLE_VALUE; }
    void reset() { if (*this) CloseHandle(value); value = nullptr; }
};
struct Attributes {
    std::vector<BYTE> bytes;
    LPPROC_THREAD_ATTRIBUTE_LIST list = nullptr;
    bool init(HANDLE* handles, SIZE_T size) {
        SIZE_T count = 0;
        InitializeProcThreadAttributeList(nullptr, 1, 0, &count);
        if (!count) return false;
        bytes.resize(count);
        auto* ptr = reinterpret_cast<LPPROC_THREAD_ATTRIBUTE_LIST>(bytes.data());
        if (!InitializeProcThreadAttributeList(ptr, 1, 0, &count)) return false;
        list = ptr;
        return UpdateProcThreadAttribute(list, 0, PROC_THREAD_ATTRIBUTE_HANDLE_LIST,
                                         handles, size, nullptr, nullptr) != FALSE;
    }
    ~Attributes() { if (list) DeleteProcThreadAttributeList(list); }
};

// A low-integrity Prevhost cannot normally create a large APKS scratch file
// in the desktop user's %TEMP%. Change only the worker's environment block.
std::wstring lowFolder() {
    PWSTR folder = nullptr;
    if (FAILED(SHGetKnownFolderPath(FOLDERID_LocalAppDataLow, KF_FLAG_CREATE,
                                    nullptr, &folder))) return {};
    std::unique_ptr<wchar_t, decltype(&CoTaskMemFree)> cleanup(folder, &CoTaskMemFree);
    return folder;
}
std::vector<wchar_t> workerEnvironment() {
    auto temp = lowFolder();
    if (temp.empty()) return {};
    std::unique_ptr<wchar_t, decltype(&FreeEnvironmentStringsW)> env(
        GetEnvironmentStringsW(), &FreeEnvironmentStringsW);
    if (!env) return {};
    std::vector<std::wstring> vars;
    for (auto* p = env.get(); *p; p += wcslen(p) + 1) {
        if (_wcsnicmp(p, L"TEMP=", 5) && _wcsnicmp(p, L"TMP=", 4))
            vars.emplace_back(p);
    }
    vars.push_back(L"TEMP=" + temp);
    vars.push_back(L"TMP=" + temp);
    std::sort(vars.begin(), vars.end(), [](const auto& a, const auto& b) {
        return CompareStringOrdinal(a.c_str(), -1, b.c_str(), -1, TRUE) == CSTR_LESS_THAN;
    });
    std::vector<wchar_t> block;
    for (const auto& v : vars) {
        block.insert(block.end(), v.begin(), v.end());
        block.push_back(0);
    }
    block.push_back(0);
    return block;
}

// Never parse an archive inside Explorer. Cap both concurrent worker count and output.
// The job owns the child even on exceptions, early EOF and malformed responses.
bool run(const std::wstring& path, ULONGLONG deadline, std::string& output, InspectMode mode) {
    static LONG active = 0;
    const LONG count = InterlockedIncrement(&active);
    struct Slot { ~Slot() { InterlockedDecrement(&active); } } slot;
    if (count > 4 || path.empty() || path.find(L'"') != std::wstring::npos) return false;
    const auto worker = sibling(L"ClickAPK.Inspect.exe");
    if (worker.empty() || GetTickCount64() >= deadline) return false;
    const auto option = mode == InspectMode::InfoTip ? L" --infotip " : L" --shell ";
    auto cmd = L"\"" + worker + L"\"" + option + L"\"" + path + L"\"";
    const auto working = worker.substr(0, worker.find_last_of(L'\\'));
    SECURITY_ATTRIBUTES sa{sizeof(sa), nullptr, TRUE};
    Handle readEnd, writeEnd;
    if (!CreatePipe(&readEnd.value, &writeEnd.value, &sa, 0) ||
        !SetHandleInformation(readEnd.value, HANDLE_FLAG_INHERIT, 0)) return false;
    Handle nullFile(CreateFileW(L"NUL", GENERIC_READ | GENERIC_WRITE,
        FILE_SHARE_READ | FILE_SHARE_WRITE, &sa, OPEN_EXISTING, 0, nullptr));
    Handle job(CreateJobObjectW(nullptr, nullptr));
    if (!nullFile || !job) return false;
    JOBOBJECT_EXTENDED_LIMIT_INFORMATION limits{};
    limits.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE |
        JOB_OBJECT_LIMIT_PROCESS_MEMORY | JOB_OBJECT_LIMIT_ACTIVE_PROCESS;
    limits.BasicLimitInformation.ActiveProcessLimit = 1;
    limits.ProcessMemoryLimit = 512u * 1024 * 1024;
    if (!SetInformationJobObject(job.value, JobObjectExtendedLimitInformation,
                                 &limits, sizeof(limits))) return false;
    // Do not leak other inheritable handles belonging to the calling process.
    HANDLE inherited[] = { writeEnd.value, nullFile.value };
    Attributes attrs;
    if (!attrs.init(inherited, sizeof(inherited))) return false;
    STARTUPINFOEXW si{};
    si.StartupInfo.cb = sizeof(si);
    si.StartupInfo.dwFlags = STARTF_USESTDHANDLES;
    si.StartupInfo.hStdOutput = writeEnd.value;
    si.StartupInfo.hStdInput = si.StartupInfo.hStdError = nullFile.value;
    si.lpAttributeList = attrs.list;
    PROCESS_INFORMATION pi{};
    auto env = workerEnvironment();
    if (!CreateProcessW(worker.c_str(), cmd.data(), nullptr, nullptr, TRUE,
        EXTENDED_STARTUPINFO_PRESENT | CREATE_NO_WINDOW | CREATE_SUSPENDED | CREATE_UNICODE_ENVIRONMENT,
        env.empty() ? nullptr : env.data(),
        working.c_str(), &si.StartupInfo, &pi)) return false;
    Handle process(pi.hProcess), thread(pi.hThread);
    writeEnd.reset();
    if (!AssignProcessToJobObject(job.value, process.value) ||
        ResumeThread(thread.value) == static_cast<DWORD>(-1)) {
        TerminateProcess(process.value, 1);
        return false;
    }
    bool done = false;
    char buffer[16384];
    while (GetTickCount64() < deadline) {
        DWORD available = 0;
        if (!PeekNamedPipe(readEnd.value, nullptr, 0, nullptr, &available, nullptr)) {
            if (GetLastError() != ERROR_BROKEN_PIPE) return false;
        }
        if (available) {
            DWORD read = 0;
            if (!ReadFile(readEnd.value, buffer, std::min<DWORD>(sizeof(buffer), available),
                          &read, nullptr) || !read) return false;
            if (output.size() + read > 4u * 1024 * 1024) return false;
            output.append(buffer, read);
            continue;
        }
        if (done) {
            DWORD code = 1;
            return GetExitCodeProcess(process.value, &code) && code == 0;
        }
        DWORD result = WaitForSingleObject(process.value, 3);
        if (result == WAIT_FAILED) return false;
        done = result == WAIT_OBJECT_0;
    }
    return false;
}

bool supported(const std::wstring& path) {
    if (path.size() < 7 || path[1] != L':' || path[2] != L'\\' ||
        path.find(L':', 2) != std::wstring::npos) return false;
    const auto pos = path.find_last_of(L'.');
    if (pos == std::wstring::npos) return false;
    const auto* ext = path.c_str() + pos;
    return !_wcsicmp(ext,L".apk") || !_wcsicmp(ext,L".apks") || !_wcsicmp(ext,L".xapk");
}

struct TempInput {
    std::wstring path;
    ~TempInput() { if (!path.empty()) DeleteFileW(path.c_str()); }
    // Some restricted preview hosts supply only an unnamed stream. Copy it to
    // a private, temporary file in a location writable by a low-integrity process.
    bool copy(IStream* stream, ULONGLONG deadline, const wchar_t* suffix, ULONGLONG& size) {
        GUID id{};
        wchar_t token[40]{};
        if (FAILED(CoCreateGuid(&id)) || !StringFromGUID2(id, token, 40)) return false;
        auto folder = lowFolder();
        if (folder.empty()) return false;
        std::wstring destination = folder + L"\\ClickAPK-" + token + suffix;
        Handle out(CreateFileW(destination.c_str(), GENERIC_WRITE, 0, nullptr, CREATE_NEW,
                               FILE_ATTRIBUTE_TEMPORARY | FILE_ATTRIBUTE_NOT_CONTENT_INDEXED, nullptr));
        if (!out) return false;
        path.swap(destination);
        LARGE_INTEGER start{};
        stream->Seek(start, STREAM_SEEK_SET, nullptr);
        std::vector<BYTE> chunk(128 * 1024);
        size = 0;
        while (GetTickCount64() < deadline) {
            ULONG read = 0;
            const HRESULT hr = stream->Read(chunk.data(), static_cast<ULONG>(chunk.size()), &read);
            if (FAILED(hr) || read > chunk.size()) return false;
            if (!read) return size > 0;
            size += read;
            if (size > 512u * 1024 * 1024) return false;
            DWORD written = 0;
            if (!WriteFile(out.value, chunk.data(), read, &written, nullptr) || read != written)
                return false;
            if (hr == S_FALSE) return true;
        }
        return false;
    }
};

bool parse(const std::string& data, Metadata& result) {
    size_t start = data.compare(0, 3, "\xef\xbb\xbf") == 0 ? 3 : 0;
    for (auto& field : result.fields) {
        const auto end = data.find('\n', start);
        if (end == std::string::npos || end - start > 16384) return false;
        int len = static_cast<int>(end - start);
        if (len && data[end - 1] == '\r') --len;
        if (len) {
            const auto* first = data.data() + start;
            const int size = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, first, len, nullptr, 0);
            if (!size) return false;
            field.resize(size);
            MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, first, len, field.data(), size);
            for (auto& ch : field) if (ch < 32) ch = L' ';
        }
        start = end + 1;
    }
    const auto end = data.find_first_of("\r\n", start);
    const DWORD encoded = static_cast<DWORD>((end == std::string::npos ? data.size() : end) - start);
    DWORD decoded = 0;
    if (encoded && CryptStringToBinaryA(data.data() + start, encoded, CRYPT_STRING_BASE64,
                                       nullptr, &decoded, nullptr, nullptr) && decoded) {
        result.png.resize(decoded);
        if (!CryptStringToBinaryA(data.data() + start, encoded, CRYPT_STRING_BASE64,
                                  result.png.data(), &decoded, nullptr, nullptr)) result.png.clear();
    }
    return true;
}
}

bool inspect(const std::wstring& filename, IStream* stream, DWORD timeLimit, Metadata& result,
             InspectMode mode) {
    const ULONGLONG deadline = GetTickCount64() + timeLimit;
    TempInput temporary;
    std::wstring path = filename;
    if (stream) {
        STATSTG st{};
        if (SUCCEEDED(stream->Stat(&st, STATFLAG_DEFAULT))) {
            std::unique_ptr<wchar_t, decltype(&CoTaskMemFree)> cleanup(st.pwcsName, &CoTaskMemFree);
            if (st.pwcsName) path = st.pwcsName;
            result.size = st.cbSize.QuadPart;
        }
        if (!supported(path) || GetFileAttributesW(path.c_str()) == INVALID_FILE_ATTRIBUTES) {
            const wchar_t* ext = L".apk";
            auto dot = path.find_last_of(L'.');
            if (dot != std::wstring::npos) {
                if (!_wcsicmp(path.c_str() + dot, L".apks")) ext = L".apks";
                if (!_wcsicmp(path.c_str() + dot, L".xapk")) ext = L".xapk";
            }
            if (!temporary.copy(stream, deadline, ext, result.size)) return false;
            path = temporary.path;
        }
    }
    if (!supported(path)) return false;
    WIN32_FILE_ATTRIBUTE_DATA attributes{};
    if (!GetFileAttributesExW(path.c_str(), GetFileExInfoStandard, &attributes) ||
        attributes.dwFileAttributes & (FILE_ATTRIBUTE_DIRECTORY | FILE_ATTRIBUTE_OFFLINE)) return false;
    result.size = (static_cast<ULONGLONG>(attributes.nFileSizeHigh) << 32) | attributes.nFileSizeLow;
    std::string output;
    return run(path, deadline, output, mode) && parse(output, result);
}

// Decode only bounded PNGs returned by the worker, never resources from the APK itself.
HBITMAP bitmap(const Metadata& meta, UINT edge) {
    if (!edge || meta.png.size() < 24 || memcmp(meta.png.data(), "\x89PNG\r\n\x1a\n", 8)) return nullptr;
    edge = std::min(edge, 512u);
    ComPtr<IWICImagingFactory> factory;
    ComPtr<IWICStream> stream;
    ComPtr<IWICBitmapDecoder> decoder;
    ComPtr<IWICBitmapFrameDecode> frame;
    ComPtr<IWICBitmapScaler> scaler;
    ComPtr<IWICFormatConverter> pixels;
    if (FAILED(CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER,
            IID_PPV_ARGS(factory.GetAddressOf()))) || FAILED(factory->CreateStream(&stream)) ||
        FAILED(stream->InitializeFromMemory(const_cast<BYTE*>(meta.png.data()), static_cast<DWORD>(meta.png.size()))) ||
        FAILED(factory->CreateDecoder(GUID_ContainerFormatPng, nullptr, &decoder)) ||
        FAILED(decoder->Initialize(stream.Get(), WICDecodeMetadataCacheOnDemand)) ||
        FAILED(decoder->GetFrame(0, &frame))) return nullptr;
    UINT w = 0, h = 0;
    if (FAILED(frame->GetSize(&w, &h)) || !w || !h || w > 1024 || h > 1024) return nullptr;
    const UINT maxDim = std::max(w, h);
    w = std::max(1u, w * edge / maxDim);
    h = std::max(1u, h * edge / maxDim);
    if (FAILED(factory->CreateBitmapScaler(&scaler)) ||
        FAILED(scaler->Initialize(frame.Get(), w, h, WICBitmapInterpolationModeFant)) ||
        FAILED(factory->CreateFormatConverter(&pixels)) ||
        FAILED(pixels->Initialize(scaler.Get(), GUID_WICPixelFormat32bppPBGRA,
                WICBitmapDitherTypeNone, nullptr, 0, WICBitmapPaletteTypeCustom))) return nullptr;
    BITMAPINFO info{};
    info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    info.bmiHeader.biWidth = static_cast<LONG>(edge);
    info.bmiHeader.biHeight = -static_cast<LONG>(edge);
    info.bmiHeader.biPlanes = 1;
    info.bmiHeader.biBitCount = 32;
    void* bits = nullptr;
    HBITMAP dib = CreateDIBSection(nullptr, &info, DIB_RGB_COLORS, &bits, nullptr, 0);
    if (!dib) return nullptr;
    memset(bits, 0, edge * edge * 4);
    const UINT offset = ((edge - h) / 2 * edge + (edge - w) / 2) * 4;
    if (FAILED(pixels->CopyPixels(nullptr, edge * 4, edge * edge * 4 - offset,
                                   static_cast<BYTE*>(bits) + offset))) {
        DeleteObject(dib);
        return nullptr;
    }
    return dib;
}

HICON icon(const Metadata& meta, UINT requested) {
    const UINT edge = std::clamp(requested, 1u, 512u);
    HBITMAP color = bitmap(meta, edge);
    if (!color) {
        const auto path = sibling(L"ClickAPK.ico");
        return static_cast<HICON>(LoadImageW(nullptr, path.c_str(), IMAGE_ICON, edge, edge, LR_LOADFROMFILE));
    }
    BYTE zeroMask[512 * 512 / 8]{};
    ICONINFO ii{};
    ii.fIcon = TRUE;
    ii.hbmColor = color;
    ii.hbmMask = CreateBitmap(edge, edge, 1, 1, zeroMask);
    HICON value = ii.hbmMask ? CreateIconIndirect(&ii) : nullptr;
    if (ii.hbmMask) DeleteObject(ii.hbmMask);
    DeleteObject(color);
    return value;
}
}
