// See include/WPDBridge.h. The transaction code is the same as
// tools/PentaxProbe, which tests it on its own against a camera.

#include "include/WPDBridge.h"

#ifdef _WIN32

#ifndef UNICODE
#define UNICODE
#endif
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <objbase.h>
#include <setupapi.h>
#include <wrl/client.h>
#include <PortableDeviceApi.h>
#include <PortableDevice.h>
#if __has_include(<WpdMtpExtensions.h>)
#include <WpdMtpExtensions.h>
#endif

#include <algorithm>
#include <mutex>
#include <string>
#include <vector>
#include <cstdio>
#include <cstring>
#include <cwctype>

using Microsoft::WRL::ComPtr;

#ifndef IsEqualPropertyKey
#define IsEqualPropertyKey(a, b) (((a).pid == (b).pid) && IsEqualIID((a).fmtid, (b).fmtid))
#endif

namespace {

void ensureCOM() {
    // Each calling thread joins the multithreaded apartment once; later calls
    // return S_FALSE, which is fine to ignore.
    thread_local bool done = false;
    if (!done) {
        CoInitializeEx(nullptr, COINIT_MULTITHREADED);
        done = true;
    }
}

void setText(char *to, size_t size, const char *text) {
    if (to && size) snprintf(to, size, "%s", text ? text : "");
}

std::string narrow(const std::wstring &w) {
    if (w.empty()) return {};
    int n = WideCharToMultiByte(CP_UTF8, 0, w.c_str(), (int)w.size(), nullptr, 0, nullptr, nullptr);
    std::string s(n, '\0');
    WideCharToMultiByte(CP_UTF8, 0, w.c_str(), (int)w.size(), &s[0], n, nullptr, nullptr);
    return s;
}

std::wstring widen(const char *s) {
    if (!s || !*s) return {};
    int n = MultiByteToWideChar(CP_UTF8, 0, s, -1, nullptr, 0);
    std::wstring w(n, L'\0');
    MultiByteToWideChar(CP_UTF8, 0, s, -1, &w[0], n);
    while (!w.empty() && w.back() == L'\0') w.pop_back();
    return w;
}

std::wstring upper(std::wstring s) {
    for (auto &c : s) c = (wchar_t)towupper(c);
    return s;
}

std::string hr(HRESULT h) {
    char b[32];
    snprintf(b, sizeof(b), "0x%08lX", (unsigned long)h);
    return b;
}

void usbIDs(const std::wstring &path, int &vid, int &pid) {
    std::wstring u = upper(path);
    vid = pid = 0;
    size_t v = u.find(L"VID_");
    if (v != std::wstring::npos && v + 8 <= u.size()) vid = (int)wcstol(u.substr(v + 4, 4).c_str(), nullptr, 16);
    size_t p = u.find(L"PID_", v == std::wstring::npos ? 0 : v);
    if (p != std::wstring::npos && p + 8 <= u.size()) pid = (int)wcstol(u.substr(p + 4, 4).c_str(), nullptr, 16);
}

HRESULT newValues(ComPtr<IPortableDeviceValues> &v) {
    return CoCreateInstance(CLSID_PortableDeviceValues, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&v));
}

HRESULT setCommand(IPortableDeviceValues *v, REFPROPERTYKEY cmd) {
    HRESULT h = v->SetGuidValue(WPD_PROPERTY_COMMON_COMMAND_CATEGORY, cmd.fmtid);
    if (SUCCEEDED(h)) h = v->SetUnsignedIntegerValue(WPD_PROPERTY_COMMON_COMMAND_ID, cmd.pid);
    return h;
}

bool getSize(IPortableDeviceValues *v, REFPROPERTYKEY key, ULONGLONG &out) {
    ULONG value32 = 0;
    if (SUCCEEDED(v->GetUnsignedIntegerValue(key, &value32))) { out = value32; return true; }
    ULONGLONG big = 0;
    if (SUCCEEDED(v->GetUnsignedLargeIntegerValue(key, &big))) { out = big; return true; }
    return false;
}

}  // namespace

struct WPDDevice {
    ComPtr<IPortableDevice> device;
    std::mutex lock;

    HRESULT send(IPortableDeviceValues *params, ComPtr<IPortableDeviceValues> &results) {
        results.Reset();
        HRESULT h = device->SendCommand(0, params, &results);
        if (FAILED(h)) return h;
        HRESULT cmd = S_OK;
        h = results->GetErrorValue(WPD_PROPERTY_COMMON_HRESULT, &cmd);
        return FAILED(h) ? h : cmd;
    }

    static void readResponse(IPortableDeviceValues *results, WPDResult *r) {
        ULONG code = 0;
        if (SUCCEEDED(results->GetUnsignedIntegerValue(WPD_PROPERTY_MTP_EXT_RESPONSE_CODE, &code))) r->code = (uint16_t)code;
        ComPtr<IPortableDevicePropVariantCollection> rp;
        if (SUCCEEDED(results->GetIPortableDevicePropVariantCollectionValue(WPD_PROPERTY_MTP_EXT_RESPONSE_PARAMS, &rp)) && rp) {
            DWORD n = 0;
            rp->GetCount(&n);
            r->paramCount = 0;
            for (DWORD i = 0; i < n && r->paramCount < 5; ++i) {
                PROPVARIANT pv;
                PropVariantInit(&pv);
                if (SUCCEEDED(rp->GetAt(i, &pv)) && pv.vt == VT_UI4) r->params[r->paramCount++] = pv.ulVal;
                PropVariantClear(&pv);
            }
        }
    }

    HRESULT endTransfer(LPCWSTR context, WPDResult *r) {
        ComPtr<IPortableDeviceValues> v, res;
        HRESULT h = newValues(v);
        if (SUCCEEDED(h)) h = setCommand(v.Get(), WPD_COMMAND_MTP_EXT_END_DATA_TRANSFER);
        if (SUCCEEDED(h)) h = v->SetStringValue(WPD_PROPERTY_MTP_EXT_TRANSFER_CONTEXT, context);
        if (SUCCEEDED(h)) h = send(v.Get(), res);
        if (res) readResponse(res.Get(), r);
        return h;
    }

    void transact(uint16_t op, const uint32_t *params, int count, int phase, const uint8_t *out, size_t outLength, WPDResult *r) {
        ComPtr<IPortableDeviceValues> v, res;
        HRESULT h = newValues(v);
        const PROPERTYKEY &cmd = phase == WPD_PHASE_NONE ? WPD_COMMAND_MTP_EXT_EXECUTE_COMMAND_WITHOUT_DATA_PHASE
                               : phase == WPD_PHASE_IN   ? WPD_COMMAND_MTP_EXT_EXECUTE_COMMAND_WITH_DATA_TO_READ
                                                         : WPD_COMMAND_MTP_EXT_EXECUTE_COMMAND_WITH_DATA_TO_WRITE;
        if (SUCCEEDED(h)) h = setCommand(v.Get(), cmd);
        if (SUCCEEDED(h)) h = v->SetUnsignedIntegerValue(WPD_PROPERTY_MTP_EXT_OPERATION_CODE, op);
        ComPtr<IPortableDevicePropVariantCollection> col;
        if (SUCCEEDED(h)) h = CoCreateInstance(CLSID_PortableDevicePropVariantCollection, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&col));
        for (int i = 0; SUCCEEDED(h) && i < count; ++i) {
            PROPVARIANT pv;
            PropVariantInit(&pv);
            pv.vt = VT_UI4;
            pv.ulVal = params[i];
            h = col->Add(&pv);
        }
        if (SUCCEEDED(h)) h = v->SetIPortableDevicePropVariantCollectionValue(WPD_PROPERTY_MTP_EXT_OPERATION_PARAMS, col.Get());
        if (SUCCEEDED(h) && phase == WPD_PHASE_OUT) h = v->SetUnsignedLargeIntegerValue(WPD_PROPERTY_MTP_EXT_TRANSFER_TOTAL_DATA_SIZE, outLength);
        if (SUCCEEDED(h)) h = send(v.Get(), res);
        if (FAILED(h)) {
            setText(r->error, sizeof(r->error), ("starting the command failed: " + hr(h)).c_str());
            return;
        }
        if (phase == WPD_PHASE_NONE) {
            readResponse(res.Get(), r);
            r->transportOK = 1;
            return;
        }

        LPWSTR context = nullptr;
        h = res->GetStringValue(WPD_PROPERTY_MTP_EXT_TRANSFER_CONTEXT, &context);
        if (FAILED(h) || !context) {
            setText(r->error, sizeof(r->error), ("no transfer context from the driver: " + hr(h)).c_str());
            return;
        }

        HRESULT dataHr = S_OK;
        std::vector<uint8_t> data;
        if (phase == WPD_PHASE_IN) {
            ULONGLONG total = 0, optimal = 0, chunk = 256 * 1024;
            getSize(res.Get(), WPD_PROPERTY_MTP_EXT_TRANSFER_TOTAL_DATA_SIZE, total);
            if (getSize(res.Get(), WPD_PROPERTY_MTP_EXT_OPTIMAL_TRANSFER_BUFFER_SIZE, optimal) && optimal >= 4096 && optimal <= 16 * 1024 * 1024)
                chunk = optimal;
            if (total > 0x7FFFFFFF) {
                dataHr = E_UNEXPECTED;
                setText(r->error, sizeof(r->error), "the driver reported an impossible data size");
            } else if (total) {
                data.reserve((size_t)total);
            }
            while (SUCCEEDED(dataHr) && data.size() < total) {
                ULONG want = (ULONG)std::min<ULONGLONG>(chunk, total - data.size());
                std::vector<BYTE> buffer(want);
                ComPtr<IPortableDeviceValues> rv, rres;
                dataHr = newValues(rv);
                if (SUCCEEDED(dataHr)) dataHr = setCommand(rv.Get(), WPD_COMMAND_MTP_EXT_READ_DATA);
                if (SUCCEEDED(dataHr)) dataHr = rv->SetStringValue(WPD_PROPERTY_MTP_EXT_TRANSFER_CONTEXT, context);
                if (SUCCEEDED(dataHr)) dataHr = rv->SetBufferValue(WPD_PROPERTY_MTP_EXT_TRANSFER_DATA, buffer.data(), want);
                if (SUCCEEDED(dataHr)) dataHr = rv->SetUnsignedIntegerValue(WPD_PROPERTY_MTP_EXT_TRANSFER_NUM_BYTES_TO_READ, want);
                if (SUCCEEDED(dataHr)) dataHr = send(rv.Get(), rres);
                if (FAILED(dataHr)) {
                    setText(r->error, sizeof(r->error), ("reading data failed: " + hr(dataHr)).c_str());
                    break;
                }
                BYTE *got = nullptr;
                DWORD gotSize = 0;
                dataHr = rres->GetBufferValue(WPD_PROPERTY_MTP_EXT_TRANSFER_DATA, &got, &gotSize);
                if (FAILED(dataHr)) {
                    setText(r->error, sizeof(r->error), ("no data in the read result: " + hr(dataHr)).c_str());
                    break;
                }
                if (got && gotSize) data.insert(data.end(), got, got + gotSize);
                CoTaskMemFree(got);
                if (gotSize == 0) break;
            }
        } else {
            size_t sent = 0;
            while (SUCCEEDED(dataHr) && sent < outLength) {
                ULONG n = (ULONG)std::min<size_t>(256 * 1024, outLength - sent);
                ComPtr<IPortableDeviceValues> wv, wres;
                dataHr = newValues(wv);
                if (SUCCEEDED(dataHr)) dataHr = setCommand(wv.Get(), WPD_COMMAND_MTP_EXT_WRITE_DATA);
                if (SUCCEEDED(dataHr)) dataHr = wv->SetStringValue(WPD_PROPERTY_MTP_EXT_TRANSFER_CONTEXT, context);
                if (SUCCEEDED(dataHr)) dataHr = wv->SetBufferValue(WPD_PROPERTY_MTP_EXT_TRANSFER_DATA, const_cast<BYTE *>(out + sent), n);
                if (SUCCEEDED(dataHr)) dataHr = wv->SetUnsignedIntegerValue(WPD_PROPERTY_MTP_EXT_TRANSFER_NUM_BYTES_TO_WRITE, n);
                if (SUCCEEDED(dataHr)) dataHr = send(wv.Get(), wres);
                if (FAILED(dataHr)) {
                    setText(r->error, sizeof(r->error), ("writing data failed: " + hr(dataHr)).c_str());
                    break;
                }
                sent += n;
            }
        }

        // Always end the transfer, so the driver and the camera stay in step.
        HRESULT endHr = endTransfer(context, r);
        CoTaskMemFree(context);
        if (FAILED(endHr) && !r->error[0]) setText(r->error, sizeof(r->error), ("ending the transfer failed: " + hr(endHr)).c_str());
        r->transportOK = SUCCEEDED(dataHr) && SUCCEEDED(endHr);
        if (!data.empty()) {
            r->data = (uint8_t *)malloc(data.size());
            if (r->data) {
                memcpy(r->data, data.data(), data.size());
                r->dataLength = data.size();
            }
        }
    }
};

extern "C" {

int wpd_list_devices(WPDDeviceInfo *out, int capacity, char *error, size_t errorSize) {
    ensureCOM();
    ComPtr<IPortableDeviceManager> manager;
    HRESULT h = CoCreateInstance(CLSID_PortableDeviceManager, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&manager));
    if (FAILED(h)) {
        setText(error, errorSize, ("Windows Portable Devices isn't available: " + hr(h)).c_str());
        return -1;
    }
    manager->RefreshDeviceList();
    DWORD count = 0;
    h = manager->GetDevices(nullptr, &count);
    if (FAILED(h)) {
        setText(error, errorSize, ("couldn't list portable devices: " + hr(h)).c_str());
        return -1;
    }
    if (count == 0) return 0;
    std::vector<PWSTR> ids(count, nullptr);
    h = manager->GetDevices(ids.data(), &count);
    if (FAILED(h)) {
        setText(error, errorSize, ("couldn't list portable devices: " + hr(h)).c_str());
        return -1;
    }
    int written = 0;
    for (DWORD i = 0; i < count; ++i) {
        if (!ids[i]) continue;
        if (written < capacity && out) {
            WPDDeviceInfo &d = out[written];
            memset(&d, 0, sizeof(d));
            std::wstring id = ids[i];
            setText(d.path, sizeof(d.path), narrow(id).c_str());
            auto text = [&](HRESULT (STDMETHODCALLTYPE IPortableDeviceManager::*fn)(LPCWSTR, WCHAR *, DWORD *), char *to, size_t size) {
                DWORD n = 0;
                (manager.Get()->*fn)(id.c_str(), nullptr, &n);
                if (!n) return;
                std::wstring s(n, L'\0');
                if (SUCCEEDED((manager.Get()->*fn)(id.c_str(), &s[0], &n))) {
                    while (!s.empty() && s.back() == L'\0') s.pop_back();
                    setText(to, size, narrow(s).c_str());
                }
            };
            text(&IPortableDeviceManager::GetDeviceFriendlyName, d.name, sizeof(d.name));
            text(&IPortableDeviceManager::GetDeviceManufacturer, d.manufacturer, sizeof(d.manufacturer));
            text(&IPortableDeviceManager::GetDeviceDescription, d.description, sizeof(d.description));
            usbIDs(id, d.usbVendorID, d.usbProductID);
            ++written;
        }
        CoTaskMemFree(ids[i]);
    }
    return written;
}

void wpd_usb_report(char *out, size_t size) {
    std::string report;
    HDEVINFO set = SetupDiGetClassDevsW(nullptr, nullptr, nullptr, DIGCF_ALLCLASSES | DIGCF_PRESENT);
    if (set != INVALID_HANDLE_VALUE) {
        SP_DEVINFO_DATA info = {sizeof(info)};
        auto prop = [&](DWORD p) -> std::wstring {
            wchar_t buf[2048] = {};
            DWORD type = 0;
            if (!SetupDiGetDeviceRegistryPropertyW(set, &info, p, &type, (PBYTE)buf, sizeof(buf) - sizeof(wchar_t), nullptr)) return L"";
            if (type == REG_MULTI_SZ) {
                std::wstring all;
                for (const wchar_t *q = buf; *q; q += wcslen(q) + 1) {
                    if (!all.empty()) all += L"; ";
                    all += q;
                }
                return all;
            }
            return buf;
        };
        for (DWORD i = 0; SetupDiEnumDeviceInfo(set, i, &info); ++i) {
            std::wstring ids = prop(SPDRP_HARDWAREID);
            if (upper(ids).find(L"VID_25FB") == std::wstring::npos) continue;
            std::wstring name = prop(SPDRP_FRIENDLYNAME);
            if (name.empty()) name = prop(SPDRP_DEVICEDESC);
            report += "USB device from Ricoh Imaging: \"" + narrow(name) + "\", IDs " + narrow(ids) + ", class " +
                      narrow(prop(SPDRP_CLASS)) + ", driver service " + narrow(prop(SPDRP_SERVICE)) + "\n";
        }
        SetupDiDestroyDeviceInfoList(set);
    }
    if (report.empty()) report = "No USB device from Ricoh Imaging (vendor ID 25FB) is connected.\n";
    setText(out, size, report.c_str());
}

WPDDevice *wpd_open(const char *path, const char *clientName, char *error, size_t errorSize) {
    ensureCOM();
    ComPtr<IPortableDeviceValues> client;
    ComPtr<IPortableDevice> device;
    HRESULT h = CoCreateInstance(CLSID_PortableDeviceValues, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&client));
    if (SUCCEEDED(h)) {
        std::wstring name = widen(clientName && *clientName ? clientName : "PentaxUtility");
        client->SetStringValue(WPD_CLIENT_NAME, name.c_str());
        client->SetUnsignedIntegerValue(WPD_CLIENT_MAJOR_VERSION, 1);
        client->SetUnsignedIntegerValue(WPD_CLIENT_MINOR_VERSION, 0);
        client->SetUnsignedIntegerValue(WPD_CLIENT_REVISION, 0);
        client->SetUnsignedIntegerValue(WPD_CLIENT_SECURITY_QUALITY_OF_SERVICE, SECURITY_IMPERSONATION);
        client->SetUnsignedIntegerValue(WPD_CLIENT_DESIRED_ACCESS, GENERIC_READ | GENERIC_WRITE);
        h = CoCreateInstance(CLSID_PortableDeviceFTM, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&device));
    }
    std::wstring wpath = widen(path);
    if (SUCCEEDED(h)) h = device->Open(wpath.c_str(), client.Get());
    if (FAILED(h)) {
        setText(error, errorSize, ("couldn't open the camera (" + hr(h) + "); another app may be using it").c_str());
        return nullptr;
    }
    WPDDevice *d = new WPDDevice();
    d->device = device;
    return d;
}

void wpd_close(WPDDevice *device) {
    if (!device) return;
    {
        std::lock_guard<std::mutex> guard(device->lock);
        if (device->device) device->device->Close();
        device->device.Reset();
    }
    delete device;
}

void wpd_transact(WPDDevice *device, uint16_t operation, const uint32_t *params, int paramCount,
                  int phase, const uint8_t *out, size_t outLength, WPDResult *result) {
    if (!result) return;
    memset(result, 0, sizeof(WPDResult));
    if (!device || !device->device) {
        setText(result->error, sizeof(result->error), "the camera isn't open");
        return;
    }
    ensureCOM();
    std::lock_guard<std::mutex> guard(device->lock);
    device->transact(operation, params, paramCount, phase, out, outLength, result);
}

void wpd_free_result(WPDResult *result) {
    if (!result) return;
    free(result->data);
    result->data = nullptr;
    result->dataLength = 0;
}

int wpd_vendor_operations(WPDDevice *device, uint32_t *out, int capacity) {
    if (!device || !device->device) return 0;
    ensureCOM();
    std::lock_guard<std::mutex> guard(device->lock);
    ComPtr<IPortableDeviceValues> v, res;
    if (FAILED(newValues(v)) || FAILED(setCommand(v.Get(), WPD_COMMAND_MTP_EXT_GET_SUPPORTED_VENDOR_OPCODES))) return 0;
    if (FAILED(device->send(v.Get(), res))) return 0;
    ComPtr<IPortableDevicePropVariantCollection> ops;
    if (FAILED(res->GetIPortableDevicePropVariantCollectionValue(WPD_PROPERTY_MTP_EXT_VENDOR_OPERATION_CODES, &ops)) || !ops) return 0;
    DWORD n = 0;
    ops->GetCount(&n);
    int written = 0;
    for (DWORD i = 0; i < n && written < capacity; ++i) {
        PROPVARIANT pv;
        PropVariantInit(&pv);
        if (SUCCEEDED(ops->GetAt(i, &pv)) && pv.vt == VT_UI4) out[written++] = pv.ulVal;
        PropVariantClear(&pv);
    }
    return written;
}

}  // extern "C"

#else  // not Windows: stubs, so the package can be checked elsewhere

#include <cstdio>
#include <cstring>
#include <cstdlib>

extern "C" {
int wpd_list_devices(WPDDeviceInfo *, int, char *error, size_t size) {
    if (error && size) snprintf(error, size, "Windows Portable Devices exists only on Windows");
    return -1;
}
void wpd_usb_report(char *out, size_t size) { if (out && size) snprintf(out, size, "not Windows\n"); }
WPDDevice *wpd_open(const char *, const char *, char *error, size_t size) {
    if (error && size) snprintf(error, size, "Windows Portable Devices exists only on Windows");
    return nullptr;
}
void wpd_close(WPDDevice *) {}
void wpd_transact(WPDDevice *, uint16_t, const uint32_t *, int, int, const uint8_t *, size_t, WPDResult *r) {
    if (!r) return;
    memset(r, 0, sizeof(WPDResult));
    snprintf(r->error, sizeof(r->error), "not Windows");
}
void wpd_free_result(WPDResult *r) { if (r) { free(r->data); r->data = nullptr; r->dataLength = 0; } }
int wpd_vendor_operations(WPDDevice *, uint32_t *, int) { return 0; }
}

#endif
