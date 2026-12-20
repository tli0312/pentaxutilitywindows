// PentaxProbe: milestone 1 test for PentaxUtility for Windows.
//
// Checks whether a Pentax body answers Pentax's own USB commands through
// Windows' built-in camera driver (Windows Portable Devices, WPD), with no
// driver installed. It sends raw PTP operations through WPD's MTP extension
// commands, the Windows counterpart of the ImageCaptureCore pass-through the
// Mac app uses, and writes everything it sees to a log file.
//
// The commands and their order follow the Mac app's camera engine (PTPKit and
// docs/PROTOCOL.md in tli0312/PentaxUtility): GetDeviceInfo, the battery level,
// SetVendorMode, GetAllConditions, live view on, one live view frame, live view
// off, one shot without autofocus, the Pentax download sequence, and leaving
// control mode. The serial number is never logged.
//
// Usage: PentaxProbe.exe [--no-shot] [--no-liveview] [--no-pause]
//
// PentaxUtility for Windows is free software under the GNU GPL version 3.

#ifndef UNICODE
#define UNICODE
#endif
#ifndef _UNICODE
#define _UNICODE
#endif
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <objbase.h>
#include <setupapi.h>
#include <devguid.h>
#include <wrl/client.h>
#include <PortableDeviceApi.h>
#include <PortableDevice.h>
#if __has_include(<WpdMtpExtensions.h>)
#include <WpdMtpExtensions.h>
#endif

#include <algorithm>
#include <chrono>
#include <cstdarg>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <cwctype>
#include <string>
#include <thread>
#include <vector>

using Microsoft::WRL::ComPtr;

#ifndef IsEqualPropertyKey
#define IsEqualPropertyKey(a, b) (((a).pid == (b).pid) && IsEqualIID((a).fmtid, (b).fmtid))
#endif

static const char* kVersion = "0.1.0";

// ---------------------------------------------------------------------------
// Logging

static FILE* gLog = nullptr;
static std::chrono::steady_clock::time_point gStart;

static std::string Narrow(const std::wstring& w) {
    if (w.empty()) return {};
    int n = WideCharToMultiByte(CP_UTF8, 0, w.c_str(), (int)w.size(), nullptr, 0, nullptr, nullptr);
    std::string s(n, '\0');
    WideCharToMultiByte(CP_UTF8, 0, w.c_str(), (int)w.size(), s.data(), n, nullptr, nullptr);
    return s;
}

static void Log(const char* fmt, ...) {
    double t = std::chrono::duration<double>(std::chrono::steady_clock::now() - gStart).count();
    char body[4096];
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(body, sizeof(body), fmt, ap);
    va_end(ap);
    printf("[%7.2f] %s\n", t, body);
    fflush(stdout);
    if (gLog) {
        fprintf(gLog, "[%7.2f] %s\n", t, body);
        fflush(gLog);
    }
}

static std::string Hex(const std::vector<uint8_t>& d, size_t limit = 64) {
    std::string s;
    char b[4];
    for (size_t i = 0; i < d.size() && i < limit; ++i) {
        snprintf(b, sizeof(b), "%02X", d[i]);
        if (i) s += ' ';
        s += b;
    }
    if (d.size() > limit) s += " ...";
    return s;
}

static std::string HrText(HRESULT hr) {
    char b[32];
    snprintf(b, sizeof(b), "0x%08lX", (unsigned long)hr);
    return b;
}

static void Sleep_(double seconds) {
    std::this_thread::sleep_for(std::chrono::milliseconds((int)(seconds * 1000)));
}

static volatile LONG gStopRequested = 0;

static BOOL WINAPI CtrlHandler(DWORD) {
    InterlockedExchange(&gStopRequested, 1);
    return TRUE;  // let the program leave live view and control mode itself
}

static bool Stopping() { return gStopRequested != 0; }

// ---------------------------------------------------------------------------
// PTP codes

namespace ptp {
const uint16_t OK = 0x2001;
const uint16_t DeviceBusy = 0x2019;
const uint16_t GetDeviceInfo = 0x1001;
const uint16_t GetDevicePropValue = 0x1015;
const uint16_t SetDevicePropValue = 0x1016;
const uint16_t PropBatteryLevel = 0x5001;
}  // namespace ptp

namespace pentax {
const uint16_t SetVendorMode = 0x9001;
const uint16_t GetLiveViewFrame = 0x9006;
const uint16_t GetTransferCandidateFileInfo = 0x900B;
const uint16_t GetCamFileOperationCommand = 0x900C;
const uint16_t GetTransferFileDataBlock = 0x900D;
const uint16_t DeleteTransferCandidate = 0x900E;
const uint16_t GetAllConditions = 0x900F;
const uint16_t InitiateCapture = 0x9011;
const uint16_t PropUsbLiveView = 0xD035;
const uint32_t VendorID = 13;
}  // namespace pentax

struct Model {
    const char* name;
    const char* prefix;
    int productID;
    uint32_t modelNumber;
};

// From PTPKit's PentaxModel.all in the Mac app (same order, longest names first).
static const Model kModels[] = {
    {"K-1 Mark II", "PENTAX K-1 Mark II", 0x0183, 78400},
    {"K-3 Mark III Monochrome", "PENTAX K-3 Mark III Monochrome", 0x018F, 78550},
    {"K-3 Mark III", "PENTAX K-3 Mark III", 0x0189, 78420},
    {"K-1", "PENTAX K-1", 0x0179, 77970},
    {"KP", "PENTAX KP", 0x017F, 78380},
    {"K-70", "PENTAX K-70", 0x017D, 78370},
    {"KF", "PENTAX KF", 0x018E, 78520},
    {"645Z", "PENTAX 645Z", 0x0167, 77840},
    {"K-3", "PENTAX K-3", 0x0165, 77760},
};

static bool StartsWith(const std::string& s, const std::string& p) {
    return s.size() >= p.size() && s.compare(0, p.size(), p) == 0;
}

static const Model* Identify(const std::string& deviceModel, int productID) {
    std::string m = deviceModel;
    while (!m.empty() && (m.back() == ' ' || m.back() == '\0')) m.pop_back();
    if (!m.empty()) {
        for (const Model& c : kModels) {
            if (!StartsWith(m, c.prefix)) continue;
            std::string rest = m.substr(strlen(c.prefix));
            if (rest.empty()) return &c;
            if (rest[0] == ' ' && !StartsWith(rest.substr(1), "II") && !StartsWith(rest.substr(1), "Mark")) return &c;
        }
        for (const Model& c : kModels)
            if (c.productID == productID) {
                for (const Model& o : kModels)
                    if (o.productID != productID && StartsWith(m, o.prefix)) return nullptr;
                return &c;
            }
        return nullptr;
    }
    for (const Model& c : kModels)
        if (c.productID == productID) return &c;
    return nullptr;
}

// ---------------------------------------------------------------------------
// Byte reading

static uint16_t U16(const std::vector<uint8_t>& d, size_t at) {
    return at + 2 <= d.size() ? (uint16_t)(d[at] | d[at + 1] << 8) : 0;
}
static uint32_t U32(const std::vector<uint8_t>& d, size_t at) {
    return at + 4 <= d.size() ? (uint32_t)d[at] | (uint32_t)d[at + 1] << 8 | (uint32_t)d[at + 2] << 16 | (uint32_t)d[at + 3] << 24 : 0;
}

struct Reader {
    const std::vector<uint8_t>& d;
    size_t pos = 0;
    bool ok = true;
    explicit Reader(const std::vector<uint8_t>& data) : d(data) {}
    uint8_t u8() {
        if (pos + 1 > d.size()) { ok = false; return 0; }
        return d[pos++];
    }
    uint16_t u16() {
        if (pos + 2 > d.size()) { ok = false; return 0; }
        uint16_t v = U16(d, pos); pos += 2; return v;
    }
    uint32_t u32() {
        if (pos + 4 > d.size()) { ok = false; return 0; }
        uint32_t v = U32(d, pos); pos += 4; return v;
    }
    std::string str() {
        uint8_t n = u8();
        std::wstring w;
        for (int i = 0; i < n && ok; ++i) {
            uint16_t c = u16();
            if (c) w += (wchar_t)c;
        }
        return Narrow(w);
    }
    std::vector<uint16_t> arr16() {
        uint32_t n = u32();
        std::vector<uint16_t> v;
        if (n > 4096) { ok = false; return v; }
        for (uint32_t i = 0; i < n && ok; ++i) v.push_back(u16());
        return v;
    }
};

// ---------------------------------------------------------------------------
// The WPD transport: raw PTP through the MTP extension commands

struct PtpResult {
    bool transportOK = false;
    std::string error;
    uint16_t code = 0;
    std::vector<uint32_t> params;
    std::vector<uint8_t> data;
    double seconds = 0;
    bool isOK() const { return transportOK && code == ptp::OK; }
};

enum class Phase { None, In, Out };

static std::string ResponseName(uint16_t c) {
    switch (c) {
        case 0x2001: return "OK";
        case 0x2002: return "GeneralError";
        case 0x2005: return "OperationNotSupported";
        case 0x2019: return "DeviceBusy";
        case 0x201D: return "InvalidParameter";
        case 0xA008: return "Pentax 0xA008 (no live view frame yet)";
        case 0xA00C: return "Pentax 0xA00C";
        default: {
            char b[16];
            snprintf(b, sizeof(b), "0x%04X", c);
            return b;
        }
    }
}

class WpdCamera {
public:
    ComPtr<IPortableDevice> device;

    static HRESULT NewValues(ComPtr<IPortableDeviceValues>& v) {
        return CoCreateInstance(CLSID_PortableDeviceValues, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&v));
    }

    static HRESULT SetCommand(IPortableDeviceValues* v, REFPROPERTYKEY cmd) {
        HRESULT hr = v->SetGuidValue(WPD_PROPERTY_COMMON_COMMAND_CATEGORY, cmd.fmtid);
        if (SUCCEEDED(hr)) hr = v->SetUnsignedIntegerValue(WPD_PROPERTY_COMMON_COMMAND_ID, cmd.pid);
        return hr;
    }

    // Sends a WPD command and returns the driver's own result code.
    HRESULT Send(IPortableDeviceValues* params, ComPtr<IPortableDeviceValues>& results) {
        results.Reset();
        HRESULT hr = device->SendCommand(0, params, &results);
        if (FAILED(hr)) return hr;
        HRESULT cmdHr = S_OK;
        hr = results->GetErrorValue(WPD_PROPERTY_COMMON_HRESULT, &cmdHr);
        if (FAILED(hr)) return hr;
        return cmdHr;
    }

    static void ReadResponse(IPortableDeviceValues* results, PtpResult& r) {
        ULONG code = 0;
        if (SUCCEEDED(results->GetUnsignedIntegerValue(WPD_PROPERTY_MTP_EXT_RESPONSE_CODE, &code))) r.code = (uint16_t)code;
        ComPtr<IPortableDevicePropVariantCollection> rp;
        if (SUCCEEDED(results->GetIPortableDevicePropVariantCollectionValue(WPD_PROPERTY_MTP_EXT_RESPONSE_PARAMS, &rp)) && rp) {
            DWORD n = 0;
            rp->GetCount(&n);
            for (DWORD i = 0; i < n; ++i) {
                PROPVARIANT pv;
                PropVariantInit(&pv);
                if (SUCCEEDED(rp->GetAt(i, &pv)) && pv.vt == VT_UI4) r.params.push_back(pv.ulVal);
                PropVariantClear(&pv);
            }
        }
    }

    static HRESULT AddOperation(IPortableDeviceValues* v, uint16_t op, const std::vector<uint32_t>& params) {
        HRESULT hr = v->SetUnsignedIntegerValue(WPD_PROPERTY_MTP_EXT_OPERATION_CODE, op);
        if (FAILED(hr)) return hr;
        ComPtr<IPortableDevicePropVariantCollection> col;
        hr = CoCreateInstance(CLSID_PortableDevicePropVariantCollection, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&col));
        if (FAILED(hr)) return hr;
        for (uint32_t p : params) {
            PROPVARIANT pv;
            PropVariantInit(&pv);
            pv.vt = VT_UI4;
            pv.ulVal = p;
            hr = col->Add(&pv);
            if (FAILED(hr)) return hr;
        }
        return v->SetIPortableDevicePropVariantCollectionValue(WPD_PROPERTY_MTP_EXT_OPERATION_PARAMS, col.Get());
    }

    static bool GetSize(IPortableDeviceValues* v, REFPROPERTYKEY key, ULONGLONG& out) {
        ULONG value32 = 0;
        if (SUCCEEDED(v->GetUnsignedIntegerValue(key, &value32))) { out = value32; return true; }
        ULONGLONG big = 0;
        if (SUCCEEDED(v->GetUnsignedLargeIntegerValue(key, &big))) { out = big; return true; }
        return false;
    }

    HRESULT EndTransfer(LPCWSTR context, PtpResult& r) {
        ComPtr<IPortableDeviceValues> v, res;
        HRESULT hr = NewValues(v);
        if (SUCCEEDED(hr)) hr = SetCommand(v.Get(), WPD_COMMAND_MTP_EXT_END_DATA_TRANSFER);
        if (SUCCEEDED(hr)) hr = v->SetStringValue(WPD_PROPERTY_MTP_EXT_TRANSFER_CONTEXT, context);
        if (SUCCEEDED(hr)) hr = Send(v.Get(), res);
        if (res) ReadResponse(res.Get(), r);
        return hr;
    }

    PtpResult Transact(uint16_t op, const std::vector<uint32_t>& params, Phase phase, const std::vector<uint8_t>& out = {}) {
        PtpResult r;
        auto t0 = std::chrono::steady_clock::now();
        ComPtr<IPortableDeviceValues> v, res;
        HRESULT hr = NewValues(v);
        const PROPERTYKEY& cmd = phase == Phase::None ? WPD_COMMAND_MTP_EXT_EXECUTE_COMMAND_WITHOUT_DATA_PHASE
                               : phase == Phase::In  ? WPD_COMMAND_MTP_EXT_EXECUTE_COMMAND_WITH_DATA_TO_READ
                                                     : WPD_COMMAND_MTP_EXT_EXECUTE_COMMAND_WITH_DATA_TO_WRITE;
        if (SUCCEEDED(hr)) hr = SetCommand(v.Get(), cmd);
        if (SUCCEEDED(hr)) hr = AddOperation(v.Get(), op, params);
        if (SUCCEEDED(hr) && phase == Phase::Out) hr = v->SetUnsignedLargeIntegerValue(WPD_PROPERTY_MTP_EXT_TRANSFER_TOTAL_DATA_SIZE, out.size());
        if (SUCCEEDED(hr)) hr = Send(v.Get(), res);
        if (FAILED(hr)) {
            r.error = "starting the command failed: " + HrText(hr);
            r.seconds = std::chrono::duration<double>(std::chrono::steady_clock::now() - t0).count();
            return r;
        }

        if (phase == Phase::None) {
            ReadResponse(res.Get(), r);
            r.transportOK = true;
            r.seconds = std::chrono::duration<double>(std::chrono::steady_clock::now() - t0).count();
            return r;
        }

        LPWSTR context = nullptr;
        hr = res->GetStringValue(WPD_PROPERTY_MTP_EXT_TRANSFER_CONTEXT, &context);
        if (FAILED(hr) || !context) {
            r.error = "no transfer context from the driver: " + HrText(hr);
            return r;
        }

        HRESULT dataHr = S_OK;
        if (phase == Phase::In) {
            ULONGLONG total = 0;
            GetSize(res.Get(), WPD_PROPERTY_MTP_EXT_TRANSFER_TOTAL_DATA_SIZE, total);
            ULONGLONG chunk = 256 * 1024;
            ULONGLONG optimal = 0;
            if (GetSize(res.Get(), WPD_PROPERTY_MTP_EXT_OPTIMAL_TRANSFER_BUFFER_SIZE, optimal) && optimal >= 4096 && optimal <= 16 * 1024 * 1024)
                chunk = optimal;
            if (total > 0x7FFFFFFF) {
                dataHr = E_UNEXPECTED;
                r.error = "driver reported an impossible data size";
            }
            if (total) r.data.reserve((size_t)total);
            while (SUCCEEDED(dataHr) && r.data.size() < total) {
                ULONG want = (ULONG)std::min<ULONGLONG>(chunk, total - r.data.size());
                std::vector<BYTE> buffer(want);
                ComPtr<IPortableDeviceValues> rv, rres;
                dataHr = NewValues(rv);
                if (SUCCEEDED(dataHr)) dataHr = SetCommand(rv.Get(), WPD_COMMAND_MTP_EXT_READ_DATA);
                if (SUCCEEDED(dataHr)) dataHr = rv->SetStringValue(WPD_PROPERTY_MTP_EXT_TRANSFER_CONTEXT, context);
                if (SUCCEEDED(dataHr)) dataHr = rv->SetBufferValue(WPD_PROPERTY_MTP_EXT_TRANSFER_DATA, buffer.data(), want);
                if (SUCCEEDED(dataHr)) dataHr = rv->SetUnsignedIntegerValue(WPD_PROPERTY_MTP_EXT_TRANSFER_NUM_BYTES_TO_READ, want);
                if (SUCCEEDED(dataHr)) dataHr = Send(rv.Get(), rres);
                if (FAILED(dataHr)) {
                    r.error = "reading data failed: " + HrText(dataHr);
                    break;
                }
                BYTE* got = nullptr;
                DWORD gotSize = 0;
                dataHr = rres->GetBufferValue(WPD_PROPERTY_MTP_EXT_TRANSFER_DATA, &got, &gotSize);
                if (FAILED(dataHr)) {
                    r.error = "no data in the read result: " + HrText(dataHr);
                    break;
                }
                if (got && gotSize) r.data.insert(r.data.end(), got, got + gotSize);
                CoTaskMemFree(got);
                if (gotSize == 0) break;
            }
        } else {
            size_t sent = 0;
            while (SUCCEEDED(dataHr) && sent < out.size()) {
                ULONG count = (ULONG)std::min<size_t>(256 * 1024, out.size() - sent);
                ComPtr<IPortableDeviceValues> wv, wres;
                dataHr = NewValues(wv);
                if (SUCCEEDED(dataHr)) dataHr = SetCommand(wv.Get(), WPD_COMMAND_MTP_EXT_WRITE_DATA);
                if (SUCCEEDED(dataHr)) dataHr = wv->SetStringValue(WPD_PROPERTY_MTP_EXT_TRANSFER_CONTEXT, context);
                if (SUCCEEDED(dataHr)) dataHr = wv->SetBufferValue(WPD_PROPERTY_MTP_EXT_TRANSFER_DATA, const_cast<BYTE*>(out.data() + sent), count);
                if (SUCCEEDED(dataHr)) dataHr = wv->SetUnsignedIntegerValue(WPD_PROPERTY_MTP_EXT_TRANSFER_NUM_BYTES_TO_WRITE, count);
                if (SUCCEEDED(dataHr)) dataHr = Send(wv.Get(), wres);
                if (FAILED(dataHr)) {
                    r.error = "writing data failed: " + HrText(dataHr);
                    break;
                }
                sent += count;
            }
        }

        // Always end the transfer, so the driver and the camera stay in step.
        HRESULT endHr = EndTransfer(context, r);
        CoTaskMemFree(context);
        if (FAILED(endHr) && r.error.empty()) r.error = "ending the transfer failed: " + HrText(endHr);
        r.transportOK = SUCCEEDED(dataHr) && SUCCEEDED(endHr);
        r.seconds = std::chrono::duration<double>(std::chrono::steady_clock::now() - t0).count();
        return r;
    }
};

static std::string Describe(const char* what, const PtpResult& r) {
    char b[512];
    if (!r.transportOK) {
        snprintf(b, sizeof(b), "%s: TRANSPORT FAILED (%s) after %.2f s", what, r.error.c_str(), r.seconds);
        return b;
    }
    std::string params;
    for (size_t i = 0; i < r.params.size(); ++i) {
        char p[16];
        snprintf(p, sizeof(p), "%s%u", i ? ", " : "", r.params[i]);
        params += p;
    }
    snprintf(b, sizeof(b), "%s: %s, params [%s], %zu data bytes, %.3f s", what, ResponseName(r.code).c_str(), params.c_str(), r.data.size(), r.seconds);
    return b;
}

// ---------------------------------------------------------------------------
// Steps and summary

struct StepResult {
    std::string name;
    std::string outcome;  // PASS, FAIL, SKIPPED
    std::string note;
};
static std::vector<StepResult> gSteps;

static void Record(const std::string& name, const std::string& outcome, const std::string& note = "") {
    gSteps.push_back({name, outcome, note});
    Log("== %s: %s%s%s", name.c_str(), outcome.c_str(), note.empty() ? "" : " - ", note.c_str());
}

static std::wstring gOutDir;

static bool SaveFile(const std::string& name, const std::vector<uint8_t>& data, std::string& path) {
    std::wstring wname;
    for (char c : name) {
        bool safe = (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '-' || c == '_' || c == '.';
        wname += safe ? (wchar_t)c : L'_';
    }
    if (wname.empty() || wname[0] == L'.') wname = L"file" + wname;
    std::wstring full = gOutDir + L"\\" + wname;
    FILE* f = _wfopen(full.c_str(), L"wb");
    if (!f) return false;
    bool ok = fwrite(data.data(), 1, data.size(), f) == data.size();
    fclose(f);
    path = Narrow(full);
    return ok;
}

// ---------------------------------------------------------------------------
// USB devices from Ricoh Imaging, and the driver Windows gave each

static std::wstring Prop(HDEVINFO set, SP_DEVINFO_DATA& info, DWORD prop) {
    wchar_t buf[2048] = {};
    DWORD type = 0;
    if (!SetupDiGetDeviceRegistryPropertyW(set, &info, prop, &type, (PBYTE)buf, sizeof(buf) - sizeof(wchar_t), nullptr)) return L"";
    if (type == REG_MULTI_SZ) {
        std::wstring all;
        for (const wchar_t* p = buf; *p; p += wcslen(p) + 1) {
            if (!all.empty()) all += L"; ";
            all += p;
        }
        return all;
    }
    return buf;
}

static std::wstring Upper(std::wstring s) {
    for (auto& c : s) c = (wchar_t)towupper(c);
    return s;
}

static int ListRicohUsbDevices() {
    HDEVINFO set = SetupDiGetClassDevsW(nullptr, nullptr, nullptr, DIGCF_ALLCLASSES | DIGCF_PRESENT);
    if (set == INVALID_HANDLE_VALUE) {
        Log("Couldn't list devices (SetupDiGetClassDevs failed: %lu)", GetLastError());
        return 0;
    }
    int found = 0;
    SP_DEVINFO_DATA info = {sizeof(info)};
    for (DWORD i = 0; SetupDiEnumDeviceInfo(set, i, &info); ++i) {
        std::wstring ids = Prop(set, info, SPDRP_HARDWAREID);
        if (Upper(ids).find(L"VID_25FB") == std::wstring::npos) continue;
        ++found;
        std::wstring name = Prop(set, info, SPDRP_FRIENDLYNAME);
        if (name.empty()) name = Prop(set, info, SPDRP_DEVICEDESC);
        Log("USB device from Ricoh Imaging: \"%s\"", Narrow(name).c_str());
        Log("  hardware IDs: %s", Narrow(ids).c_str());
        Log("  device class: %s, driver service: %s", Narrow(Prop(set, info, SPDRP_CLASS)).c_str(), Narrow(Prop(set, info, SPDRP_SERVICE)).c_str());
        std::wstring upper = Prop(set, info, SPDRP_UPPERFILTERS), lower = Prop(set, info, SPDRP_LOWERFILTERS);
        if (!upper.empty() || !lower.empty()) Log("  filters: upper [%s], lower [%s]", Narrow(upper).c_str(), Narrow(lower).c_str());
    }
    SetupDiDestroyDeviceInfoList(set);
    if (!found) Log("No USB device from Ricoh Imaging (vendor ID 25FB) is plugged in and switched on.");
    return found;
}

// The VID and PID from a WPD device path, leaving out the serial number that follows them.
static std::string VidPid(const std::wstring& id, int& pid) {
    std::wstring u = Upper(id);
    size_t v = u.find(L"VID_");
    pid = 0;
    if (v == std::wstring::npos) return "no USB IDs in the device path";
    size_t p = u.find(L"PID_", v);
    std::string out = Narrow(u.substr(v, 8));
    if (p != std::wstring::npos) {
        out += " " + Narrow(u.substr(p, 8));
        pid = (int)wcstol(u.substr(p + 4, 4).c_str(), nullptr, 16);
    }
    return out;
}

// ---------------------------------------------------------------------------
// Pentax status block (GetAllConditions), offsets from docs/PROTOCOL.md

struct Conditions {
    std::vector<uint8_t> raw;
    uint32_t state() const { return U32(raw, 24) & 0xFF; }
    uint32_t candidateFlag() const { return U32(raw, 32); }
    uint32_t candidateHandle() const { return U32(raw, 36); }
    uint32_t activity() const { return U32(raw, 104); }
    uint32_t exposureMode() const { return U32(raw, 184); }
    uint32_t afMode() const { return U32(raw, 196); }
    uint32_t driveMode() const { return U32(raw, 492); }
    uint32_t changeable() const { return U32(raw, 504); }
    uint32_t fileFormat() const { return raw.size() >= 528 ? U32(raw, 524) : 0xFFFFFFFF; }
    bool hasCandidate() const { return candidateFlag() == 1 && candidateHandle() != 0; }
    bool isBusy() const { return (activity() & 0x3) != 0 || (changeable() & 0x20) != 0; }
    bool isMovieMode() const { return (activity() & 0x100) != 0; }
    bool isContinuous() const { uint32_t d = driveMode(); return d == 4 || d == 5 || d == 6; }
    std::string summary() const {
        char b[256];
        snprintf(b, sizeof(b), "state %u, file waiting %u (handle %u), activity 0x%X, exposure mode %u, AF mode %u, drive %u, changeable 0x%X, file format %d",
                 state(), candidateFlag(), candidateHandle(), activity(), exposureMode(), afMode(), driveMode(), changeable(), (int)fileFormat());
        return b;
    }
};

// ---------------------------------------------------------------------------
// The probe

class Probe {
public:
    WpdCamera cam;
    const Model* model = nullptr;
    bool vendorMode = false;
    bool liveView = false;
    int photosSaved = 0;

    bool Conditions_(Conditions& c, bool logIt) {
        PtpResult r = cam.Transact(pentax::GetAllConditions, {}, Phase::In);
        if (logIt) Log("%s", Describe("GetAllConditions (0x900F)", r).c_str());
        if (!r.isOK() || r.data.size() < 508) return false;
        c.raw = r.data;
        return true;
    }

    bool SetLiveView(bool on) {
        PtpResult r = cam.Transact(ptp::SetDevicePropValue, {pentax::PropUsbLiveView}, Phase::Out, {(uint8_t)(on ? 1 : 0)});
        Log("%s", Describe(on ? "Live view on (SetDevicePropValue 0xD035 = 1)" : "Live view off (SetDevicePropValue 0xD035 = 0)", r).c_str());
        if (r.isOK()) liveView = on;
        return r.isOK();
    }

    void LeaveEverything() {
        if (liveView) {
            SetLiveView(false);
            Sleep_(1.5);
        }
        if (vendorMode && model) {
            PtpResult r = cam.Transact(pentax::SetVendorMode, {pentax::VendorID, model->modelNumber, 0, 1, 0}, Phase::None);
            Log("%s", Describe("Leave control mode (SetVendorMode off)", r).c_str());
            Record("Leave Pentax control mode", r.isOK() ? "PASS" : "FAIL", r.isOK() ? "" : Describe("SetVendorMode", r));
            vendorMode = false;
        }
    }

    // The Pentax download sequence, as in TetherEngine.download in the Mac app.
    bool Download(const char* label) {
        auto t0 = std::chrono::steady_clock::now();
        PtpResult info = cam.Transact(pentax::GetTransferCandidateFileInfo, {0}, Phase::In);
        Log("%s", Describe("GetTransferCandidateFileInfo (0x900B)", info).c_str());
        if (!info.isOK() || info.data.size() < 4) {
            Record(std::string("Download ") + label, "FAIL", "no candidate info");
            return false;
        }
        static const char* ext[] = {"bin", "JPG", "PEF", "DNG", "TIF"};
        uint8_t format = info.data[0];
        std::wstring wname;
        for (int i = 0, at = 4; i < info.data[3] && at + 1 < (int)info.data.size(); ++i, at += 2) {
            uint16_t ch = U16(info.data, at);
            if (!ch) break;
            wname += (wchar_t)ch;
        }
        std::string name = Narrow(wname);
        if (name.empty()) name = std::string("photo.") + (format <= 4 ? ext[format] : "bin");
        Log("Candidate file: %s, format %u, quality %u, size code %u", name.c_str(), format, info.data[1], info.data[2]);

        std::vector<uint8_t> file;
        size_t position = 0;
        bool began = false, ended = false;
        int commands = 0, restarts = 0, reads = 0;
        size_t blocks = 0;
        while (!ended) {
            if (Stopping()) { Log("Stopped by Ctrl+C during the download"); return false; }
            if (++commands > 100000) { Record(std::string("Download ") + label, "FAIL", "too many file commands"); return false; }
            PtpResult opr = cam.Transact(pentax::GetCamFileOperationCommand, {}, Phase::In);
            if (!opr.isOK() || opr.data.size() < 5) {
                Log("%s", Describe("GetCamFileOperationCommand (0x900C)", opr).c_str());
                Record(std::string("Download ") + label, "FAIL", "file command failed");
                return false;
            }
            uint8_t kind = opr.data[0];
            int32_t value = (int32_t)U32(opr.data, 1);
            static const char* names[] = {"?", "begin", "end", "read", "seek from start", "seek from current", "seek from end"};
            if (commands <= 3 || kind != 3) Log("file command %s(%d)", kind <= 6 ? names[kind] : "unknown", value);
            if (commands == 1 && kind != 1) { Record(std::string("Download ") + label, "FAIL", "first file command wasn't begin"); return false; }
            switch (kind) {
                case 1:
                    if (began) {
                        ++restarts;
                        if (restarts > 80) { Record(std::string("Download ") + label, "FAIL", "the camera started the file over 80 times"); return false; }
                        Log("The camera started the file over (%d), most likely still writing it", restarts);
                        file.clear();
                        position = 0;
                        Sleep_(0.3);
                    }
                    began = true;
                    break;
                case 2:
                    ended = true;
                    break;
                case 3: {
                    if (value <= 0) { Record(std::string("Download ") + label, "FAIL", "read of zero bytes"); return false; }
                    ++reads;
                    size_t remaining = (size_t)value;
                    while (remaining > 0) {
                        if (Stopping()) { Log("Stopped by Ctrl+C during the download"); return false; }
                        uint32_t request = (uint32_t)std::min<size_t>(remaining, 2 * 1024 * 1024);
                        PtpResult blk = cam.Transact(pentax::GetTransferFileDataBlock, {request}, Phase::In);
                        if (!blk.isOK()) {
                            Log("%s", Describe("GetTransferFileDataBlock (0x900D)", blk).c_str());
                            Record(std::string("Download ") + label, "FAIL", "data block failed");
                            return false;
                        }
                        size_t valid = blk.params.empty() ? blk.data.size() : (size_t)blk.params[0];
                        if (valid > blk.data.size() || valid > request || valid == 0) {
                            Log("Block says %zu valid bytes, got %zu, asked %u", valid, blk.data.size(), request);
                            Record(std::string("Download ") + label, "FAIL", "bad data block");
                            return false;
                        }
                        ++blocks;
                        if (position + valid > file.size()) file.resize(position + valid);
                        std::copy(blk.data.begin(), blk.data.begin() + valid, file.begin() + position);
                        position += valid;
                        remaining -= valid;
                        if (valid < request) {
                            Log("short block: %zu of %u bytes, %zu left in this read", valid, request, remaining);
                            break;
                        }
                    }
                    break;
                }
                case 4: case 5: case 6: {
                    long long base = kind == 4 ? 0 : (kind == 5 ? (long long)position : (long long)file.size());
                    long long target = base + value;
                    if (target < 0 || target > 0x7FFFFFFFLL) { Record(std::string("Download ") + label, "FAIL", "bad seek"); return false; }
                    position = (size_t)target;
                    break;
                }
                default:
                    Record(std::string("Download ") + label, "FAIL", "unknown file command");
                    return false;
            }
        }
        double seconds = std::chrono::duration<double>(std::chrono::steady_clock::now() - t0).count();
        std::string check = "unrecognised start";
        if (file.size() >= 4 && file[0] == 0xFF && file[1] == 0xD8) {
            bool endMarker = false;
            for (size_t i = file.size() >= 64 ? file.size() - 64 : 0; i + 1 < file.size(); ++i)
                if (file[i] == 0xFF && file[i + 1] == 0xD9) endMarker = true;
            check = endMarker ? "JPEG, end marker present" : "JPEG, END MARKER MISSING";
        } else if (file.size() >= 4 && ((file[0] == 0x49 && file[1] == 0x49) || (file[0] == 0x4D && file[1] == 0x4D))) {
            check = "TIFF-based RAW (PEF/DNG)";
        }
        std::string path;
        bool saved = !file.empty() && SaveFile(name, file, path);
        PtpResult fin = cam.Transact(pentax::DeleteTransferCandidate, {}, Phase::In);
        Log("%s", Describe("DeleteTransferCandidate (0x900E, the photo stays on the card)", fin).c_str());
        char note[512];
        snprintf(note, sizeof(note), "%s: %zu bytes in %.2f s (%.1f MB/s), %d file commands, %d reads, %zu blocks, %d restarts, %s%s%s",
                 name.c_str(), file.size(), seconds, seconds > 0 ? file.size() / seconds / 1e6 : 0.0, commands, reads, blocks, restarts,
                 check.c_str(), saved ? ", saved to " : ", NOT SAVED", saved ? path.c_str() : "");
        Record(std::string("Download ") + label, saved && fin.isOK() ? "PASS" : "FAIL", note);
        if (saved) ++photosSaved;
        return saved;
    }

    int Run(IPortableDevice* device, int productID, bool doLiveView, bool doShot) {
        cam.device = device;

        // Which MTP extension commands the driver offers.
        ComPtr<IPortableDeviceCapabilities> caps;
        ComPtr<IPortableDeviceKeyCollection> cmds;
        bool canRead = false, canWrite = false, canPlain = false;
        if (SUCCEEDED(device->Capabilities(&caps)) && SUCCEEDED(caps->GetSupportedCommands(&cmds))) {
            DWORD n = 0;
            cmds->GetCount(&n);
            for (DWORD i = 0; i < n; ++i) {
                PROPERTYKEY k;
                if (FAILED(cmds->GetAt(i, &k))) continue;
                if (IsEqualPropertyKey(k, WPD_COMMAND_MTP_EXT_EXECUTE_COMMAND_WITH_DATA_TO_READ)) canRead = true;
                if (IsEqualPropertyKey(k, WPD_COMMAND_MTP_EXT_EXECUTE_COMMAND_WITH_DATA_TO_WRITE)) canWrite = true;
                if (IsEqualPropertyKey(k, WPD_COMMAND_MTP_EXT_EXECUTE_COMMAND_WITHOUT_DATA_PHASE)) canPlain = true;
            }
            Log("Driver offers %lu commands. Raw PTP: without data %s, data from camera %s, data to camera %s",
                n, canPlain ? "yes" : "no", canRead ? "yes" : "no", canWrite ? "yes" : "no");
        } else {
            Log("Couldn't read the driver's command list");
        }
        Record("Driver offers raw PTP commands", canPlain && canRead && canWrite ? "PASS" : "FAIL",
               canPlain && canRead && canWrite ? "" : "the built-in driver doesn't offer all three MTP extension commands");

        // Vendor operation codes the driver says the camera lists.
        {
            ComPtr<IPortableDeviceValues> v, res;
            if (SUCCEEDED(WpdCamera::NewValues(v)) && SUCCEEDED(WpdCamera::SetCommand(v.Get(), WPD_COMMAND_MTP_EXT_GET_SUPPORTED_VENDOR_OPCODES))) {
                HRESULT hr = cam.Send(v.Get(), res);
                ComPtr<IPortableDevicePropVariantCollection> ops;
                if (SUCCEEDED(hr) && SUCCEEDED(res->GetIPortableDevicePropVariantCollectionValue(WPD_PROPERTY_MTP_EXT_VENDOR_OPERATION_CODES, &ops)) && ops) {
                    DWORD n = 0;
                    ops->GetCount(&n);
                    std::string list;
                    for (DWORD i = 0; i < n; ++i) {
                        PROPVARIANT pv;
                        PropVariantInit(&pv);
                        if (SUCCEEDED(ops->GetAt(i, &pv)) && pv.vt == VT_UI4) {
                            char b[12];
                            snprintf(b, sizeof(b), "%s0x%04X", list.empty() ? "" : " ", pv.ulVal);
                            list += b;
                        }
                        PropVariantClear(&pv);
                    }
                    Log("Vendor operations the driver lists: %s", list.empty() ? "(none)" : list.c_str());
                } else {
                    Log("Vendor operation list not available: %s", HrText(hr).c_str());
                }
            }
        }

        // 1. GetDeviceInfo
        PtpResult di = cam.Transact(ptp::GetDeviceInfo, {}, Phase::In);
        Log("%s", Describe("GetDeviceInfo (0x1001)", di).c_str());
        if (!di.isOK()) {
            Record("Read camera info (GetDeviceInfo)", "FAIL", di.transportOK ? ResponseName(di.code) : di.error);
            return 1;
        }
        Reader rd(di.data);
        uint16_t stdVersion = rd.u16();
        uint32_t extID = rd.u32();
        uint16_t extVersion = rd.u16();
        std::string extDesc = rd.str();
        rd.u16();  // functional mode
        std::vector<uint16_t> ops = rd.arr16();
        rd.arr16();  // events
        std::vector<uint16_t> props = rd.arr16();
        rd.arr16();  // capture formats
        rd.arr16();  // image formats
        std::string manufacturer = rd.str();
        std::string modelName = rd.str();
        std::string firmware = rd.str();
        // The serial number follows; it is never read into the log.
        Log("Camera: %s %s, firmware %s, PTP version %u, vendor extension %u version %u \"%s\"",
            manufacturer.c_str(), modelName.c_str(), firmware.c_str(), stdVersion, extID, extVersion, extDesc.c_str());
        std::string opList;
        for (uint16_t o : ops) {
            char b[10];
            snprintf(b, sizeof(b), "%s%04X", opList.empty() ? "" : " ", o);
            opList += b;
        }
        Log("Operations listed (%zu): %s", ops.size(), opList.c_str());
        Log("Device properties listed: %zu", props.size());
        Record("Read camera info (GetDeviceInfo)", rd.ok ? "PASS" : "FAIL", modelName + ", firmware " + firmware);

        // 2. Battery level, standard PTP
        PtpResult bat = cam.Transact(ptp::GetDevicePropValue, {ptp::PropBatteryLevel}, Phase::In);
        Log("%s", Describe("Battery level (GetDevicePropValue 0x5001)", bat).c_str());
        Record("Read battery level", bat.isOK() && !bat.data.empty() ? "PASS" : "FAIL",
               bat.isOK() && !bat.data.empty() ? "value " + std::to_string(bat.data[0]) : (bat.transportOK ? ResponseName(bat.code) : bat.error));

        model = Identify(modelName, productID);
        if (!model) {
            Record("Identify the body", "FAIL", "not a body PentaxUtility controls over USB; stopping before Pentax commands");
            return 1;
        }
        Log("Identified %s: model number %u", model->name, model->modelNumber);

        // 3. Pentax control mode
        PtpResult vm = cam.Transact(pentax::SetVendorMode, {pentax::VendorID, model->modelNumber, 1, 1, 0}, Phase::None);
        Log("%s", Describe("Enter control mode (SetVendorMode 0x9001)", vm).c_str());
        if (!vm.isOK()) {
            Record("Enter Pentax control mode (vendor command 0x9001)", "FAIL",
                   vm.transportOK ? "the camera answered " + ResponseName(vm.code) : "the driver didn't pass the command: " + vm.error);
            return 1;
        }
        vendorMode = true;
        Record("Enter Pentax control mode (vendor command 0x9001)", "PASS");

        // 4. Status block
        Conditions c;
        bool haveConditions = Conditions_(c, true);
        if (haveConditions) {
            Log("Status block: %zu bytes. %s", c.raw.size(), c.summary().c_str());
            Log("Status block start: %s", Hex(c.raw, 64).c_str());
        }
        Record("Read status block (vendor command 0x900F)", haveConditions ? "PASS" : "FAIL",
               haveConditions ? std::to_string(c.raw.size()) + " bytes" : "");
        if (!haveConditions) { LeaveEverything(); return 1; }

        if (c.hasCandidate()) {
            Log("A photo was already waiting in the camera; downloading it first");
            Download("of a photo already waiting");
            Conditions_(c, false);
        }

        // 5. Live view
        if (doLiveView && !Stopping()) {
            if (SetLiveView(true)) {
                Record("Live view on (data sent to the camera)", "PASS");
                Sleep_(0.5);
                std::vector<uint8_t> frame;
                int tries = 0, frames = 0;
                auto t0 = std::chrono::steady_clock::now();
                while (std::chrono::duration<double>(std::chrono::steady_clock::now() - t0).count() < 6 && !Stopping()) {
                    PtpResult f = cam.Transact(pentax::GetLiveViewFrame, {}, Phase::In);
                    ++tries;
                    if (f.isOK() && f.data.size() > 3) {
                        ++frames;
                        if (frame.empty()) {
                            Log("%s", Describe("First live view frame (0x9006)", f).c_str());
                            for (size_t i = 0; i + 2 < f.data.size(); ++i)
                                if (f.data[i] == 0xFF && f.data[i + 1] == 0xD8 && f.data[i + 2] == 0xFF) {
                                    frame.assign(f.data.begin() + i, f.data.end());
                                    break;
                                }
                            if (frame.empty()) Log("The frame has no JPEG start marker: %s", Hex(f.data, 32).c_str());
                        }
                        if (frames >= 30) break;
                    } else if (tries <= 3 || !f.transportOK) {
                        Log("%s", Describe("Live view frame (0x9006)", f).c_str());
                        if (!f.transportOK) break;
                        Sleep_(0.2);
                    }
                }
                double secs = std::chrono::duration<double>(std::chrono::steady_clock::now() - t0).count();
                std::string path;
                bool saved = !frame.empty() && SaveFile("liveview-frame.jpg", frame, path);
                char note[256];
                snprintf(note, sizeof(note), "%d frames in %.1f s (%.1f a second), %d requests%s%s", frames, secs, secs > 0 ? frames / secs : 0.0, tries,
                         saved ? ", first frame saved to " : "", saved ? path.c_str() : "");
                Record("Live view frames (vendor command 0x9006)", saved ? "PASS" : "FAIL", note);
                bool off = SetLiveView(false);
                Record("Live view off", off ? "PASS" : "FAIL");
                Sleep_(1.5);
            } else {
                Record("Live view on (data sent to the camera)", "FAIL");
            }
        } else if (!doLiveView) {
            Record("Live view", "SKIPPED", "--no-liveview");
        }

        // 6. One shot without autofocus, then the download
        if (doShot && !Stopping()) {
            Conditions_(c, false);
            double waited = 0;
            while (c.isBusy() && waited < 5) { Sleep_(0.25); waited += 0.25; Conditions_(c, false); }
            Log("Before the shot: %s", c.summary().c_str());
            if (c.isMovieMode()) {
                Record("Take a photo (vendor command 0x9011)", "SKIPPED", "the camera is in movie mode; switch it to still photos");
            } else if (c.isContinuous()) {
                Record("Take a photo (vendor command 0x9011)", "SKIPPED", "the camera is in continuous drive; set single frame");
            } else {
                PtpResult cap = cam.Transact(pentax::InitiateCapture, {0, 2, 0, 0, 0}, Phase::None);
                int tries = 1;
                while (cap.transportOK && cap.code == ptp::DeviceBusy && tries < 4) {
                    Sleep_(0.4);
                    cap = cam.Transact(pentax::InitiateCapture, {0, 2, 0, 0, 0}, Phase::None);
                    ++tries;
                }
                Log("%s", Describe("Take a photo without autofocus (InitiateCapture 0x9011, focus mode 2)", cap).c_str());
                Record("Take a photo (vendor command 0x9011)", cap.isOK() ? "PASS" : "FAIL",
                       cap.isOK() ? "" : (cap.transportOK ? ResponseName(cap.code) : cap.error));
                if (cap.isOK()) {
                    auto t0 = std::chrono::steady_clock::now();
                    bool got = false;
                    while (std::chrono::duration<double>(std::chrono::steady_clock::now() - t0).count() < 40 && !Stopping()) {
                        if (Conditions_(c, false) && c.hasCandidate()) { got = true; break; }
                        Sleep_(0.25);
                    }
                    if (!got) {
                        Record("Download the photo", "FAIL", "the camera reported no new file within 40 s");
                    } else {
                        Log("File waiting after %.2f s: %s", std::chrono::duration<double>(std::chrono::steady_clock::now() - t0).count(), c.summary().c_str());
                        Download("the photo");
                        // With RAW+JPEG the second file follows the first.
                        auto t1 = std::chrono::steady_clock::now();
                        while (std::chrono::duration<double>(std::chrono::steady_clock::now() - t1).count() < 6 && !Stopping()) {
                            if (Conditions_(c, false) && c.hasCandidate()) {
                                Download("the second file of RAW+JPEG");
                                break;
                            }
                            Sleep_(0.25);
                        }
                    }
                }
            }
        } else if (!doShot) {
            Record("Take a photo", "SKIPPED", "--no-shot");
        }

        LeaveEverything();
        return 0;
    }
};

// ---------------------------------------------------------------------------

static std::string WindowsVersion() {
    typedef LONG(WINAPI * RtlGetVersionFn)(OSVERSIONINFOW*);
    OSVERSIONINFOW v = {sizeof(v)};
    HMODULE nt = GetModuleHandleW(L"ntdll.dll");
    auto fn = nt ? (RtlGetVersionFn)GetProcAddress(nt, "RtlGetVersion") : nullptr;
    if (!fn || fn(&v) != 0) return "unknown";
    DWORD ubr = 0, size = sizeof(ubr);
    RegGetValueW(HKEY_LOCAL_MACHINE, L"SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion", L"UBR", RRF_RT_REG_DWORD, nullptr, &ubr, &size);
    wchar_t display[64] = {};
    DWORD dsize = sizeof(display);
    RegGetValueW(HKEY_LOCAL_MACHINE, L"SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion", L"DisplayVersion", RRF_RT_REG_SZ, nullptr, display, &dsize);
    char b[160];
    snprintf(b, sizeof(b), "Windows %s (version %lu.%lu, build %lu.%lu)%s%s", v.dwBuildNumber >= 22000 ? "11" : "10",
             v.dwMajorVersion, v.dwMinorVersion, v.dwBuildNumber, ubr, display[0] ? " " : "", Narrow(display).c_str());
    return b;
}

static std::string Arch() {
    USHORT process = 0, native = 0;
    typedef BOOL(WINAPI * Wow2)(HANDLE, USHORT*, USHORT*);
    auto fn = (Wow2)GetProcAddress(GetModuleHandleW(L"kernel32.dll"), "IsWow64Process2");
    if (fn && fn(GetCurrentProcess(), &process, &native)) {
        if (native == IMAGE_FILE_MACHINE_ARM64) return "ARM64 PC (this x64 program runs emulated)";
        if (native == IMAGE_FILE_MACHINE_AMD64) return "x64 PC";
    }
    return "PC";
}

int wmain(int argc, wchar_t** argv) {
    gStart = std::chrono::steady_clock::now();
    SetConsoleOutputCP(CP_UTF8);
    bool doShot = true, doLiveView = true, pause = true;
    for (int i = 1; i < argc; ++i) {
        std::wstring a = argv[i];
        if (a == L"--no-shot") doShot = false;
        else if (a == L"--no-liveview") doLiveView = false;
        else if (a == L"--no-pause") pause = false;
    }

    // Output folder beside the program.
    wchar_t exe[MAX_PATH] = {};
    GetModuleFileNameW(nullptr, exe, MAX_PATH);
    std::wstring dir = exe;
    dir = dir.substr(0, dir.find_last_of(L"\\/"));
    SYSTEMTIME st;
    GetLocalTime(&st);
    wchar_t stamp[64];
    swprintf(stamp, 64, L"PentaxProbe-%04d%02d%02d-%02d%02d%02d", st.wYear, st.wMonth, st.wDay, st.wHour, st.wMinute, st.wSecond);
    gOutDir = dir + L"\\" + stamp;
    if (!CreateDirectoryW(gOutDir.c_str(), nullptr)) {
        wchar_t temp[MAX_PATH];
        GetTempPathW(MAX_PATH, temp);
        gOutDir = std::wstring(temp) + stamp;
        CreateDirectoryW(gOutDir.c_str(), nullptr);
    }
    std::wstring logPath = gOutDir + L"\\PentaxProbe.log";
    gLog = _wfopen(logPath.c_str(), L"w");
    SetConsoleCtrlHandler(CtrlHandler, TRUE);

    Log("PentaxProbe %s, the camera test for PentaxUtility for Windows", kVersion);
    Log("%s, %s", WindowsVersion().c_str(), Arch().c_str());
    Log("Output folder: %s", Narrow(gOutDir).c_str());
    Log("Options: live view %s, test shot %s", doLiveView ? "on" : "off", doShot ? "on" : "off");

    int exitCode = 1;
    HRESULT hr = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    if (FAILED(hr)) {
        Log("COM didn't start: %s", HrText(hr).c_str());
    } else {
        Log("-- USB devices");
        int usb = ListRicohUsbDevices();
        Record("Camera seen on USB", usb ? "PASS" : "FAIL", usb ? "" : "check the cable carries data, the camera is on and in PTP mode");

        Log("-- Windows Portable Devices");
        ComPtr<IPortableDeviceManager> manager;
        hr = CoCreateInstance(CLSID_PortableDeviceManager, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&manager));
        DWORD count = 0;
        std::vector<std::wstring> ids;
        if (SUCCEEDED(hr)) {
            manager->RefreshDeviceList();
            hr = manager->GetDevices(nullptr, &count);
            if (SUCCEEDED(hr) && count) {
                std::vector<PWSTR> raw(count, nullptr);
                hr = manager->GetDevices(raw.data(), &count);
                for (DWORD i = 0; i < count; ++i) {
                    if (raw[i]) ids.push_back(raw[i]);
                    CoTaskMemFree(raw[i]);
                }
            }
        }
        if (FAILED(hr)) Log("Couldn't list portable devices: %s", HrText(hr).c_str());
        Log("Portable devices: %zu", ids.size());

        std::wstring chosen;
        int chosenPID = 0;
        for (const auto& id : ids) {
            auto get = [&](auto fn) {
                DWORD n = 0;
                (manager.Get()->*fn)(id.c_str(), nullptr, &n);
                std::wstring s(n, L'\0');
                if (n && SUCCEEDED((manager.Get()->*fn)(id.c_str(), s.data(), &n))) {
                    while (!s.empty() && s.back() == L'\0') s.pop_back();
                    return s;
                }
                return std::wstring();
            };
            std::wstring name = get(&IPortableDeviceManager::GetDeviceFriendlyName);
            std::wstring maker = get(&IPortableDeviceManager::GetDeviceManufacturer);
            std::wstring desc = get(&IPortableDeviceManager::GetDeviceDescription);
            int pid = 0;
            std::string usbIDs = VidPid(id, pid);
            Log("Portable device: \"%s\", maker \"%s\", description \"%s\", %s", Narrow(name).c_str(), Narrow(maker).c_str(), Narrow(desc).c_str(), usbIDs.c_str());
            std::wstring up = Upper(id + L" " + maker + L" " + name);
            bool pentax = up.find(L"VID_25FB") != std::wstring::npos || up.find(L"PENTAX") != std::wstring::npos || up.find(L"RICOH") != std::wstring::npos;
            if (pentax && chosen.empty()) {
                chosen = id;
                chosenPID = pid;
            }
        }
        Record("Camera seen by Windows Portable Devices", chosen.empty() ? "FAIL" : "PASS",
               chosen.empty() ? "the built-in driver didn't list a Pentax camera; the USB section above shows which driver Windows used" : "");

        if (!chosen.empty()) {
            ComPtr<IPortableDeviceValues> client;
            ComPtr<IPortableDevice> device;
            hr = CoCreateInstance(CLSID_PortableDeviceValues, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&client));
            if (SUCCEEDED(hr)) {
                client->SetStringValue(WPD_CLIENT_NAME, L"PentaxProbe");
                client->SetUnsignedIntegerValue(WPD_CLIENT_MAJOR_VERSION, 0);
                client->SetUnsignedIntegerValue(WPD_CLIENT_MINOR_VERSION, 1);
                client->SetUnsignedIntegerValue(WPD_CLIENT_REVISION, 0);
                client->SetUnsignedIntegerValue(WPD_CLIENT_SECURITY_QUALITY_OF_SERVICE, SECURITY_IMPERSONATION);
                client->SetUnsignedIntegerValue(WPD_CLIENT_DESIRED_ACCESS, GENERIC_READ | GENERIC_WRITE);
                hr = CoCreateInstance(CLSID_PortableDeviceFTM, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&device));
            }
            if (SUCCEEDED(hr)) hr = device->Open(chosen.c_str(), client.Get());
            Record("Open the camera", SUCCEEDED(hr) ? "PASS" : "FAIL", SUCCEEDED(hr) ? "" : "Open failed: " + HrText(hr) + " (another app may be using the camera)");
            if (SUCCEEDED(hr)) {
                Log("-- Camera commands");
                Probe probe;
                exitCode = probe.Run(device.Get(), chosenPID, doLiveView, doShot);
                if (probe.vendorMode || probe.liveView) probe.LeaveEverything();
                device->Close();
            }
        }
        CoUninitialize();
    }

    Log("-- Summary");
    int failed = 0;
    for (const auto& s : gSteps) {
        if (s.outcome == "FAIL") ++failed;
        Log("%-8s %s%s%s", s.outcome.c_str(), s.name.c_str(), s.note.empty() ? "" : ": ", s.note.c_str());
    }
    Log("%d steps, %d failed. Please send the whole folder %s, or at least PentaxProbe.log.", (int)gSteps.size(), failed, Narrow(gOutDir).c_str());
    if (gLog) fclose(gLog);
    if (pause) {
        printf("\nPress Enter to close this window.\n");
        getchar();
    }
    return failed ? 1 : exitCode;
}
