// Raw PTP to a camera through Windows Portable Devices (WPD), Windows' own
// camera driver, so nothing has to be installed. The Windows counterpart of
// the ImageCaptureCore pass-through the Mac app uses. Swift imports this
// header; the COM code stays C++ behind it.
//
// Every call may be made from any thread; calls on one device are serialized.

#ifndef WPD_BRIDGE_H
#define WPD_BRIDGE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    /// The WPD device path (UTF-8). It holds the USB serial number, so it is
    /// never logged; use it only to open the device.
    char path[1024];
    char name[256];
    char manufacturer[256];
    char description[256];
    int usbVendorID;   /// 0 when the path has no USB IDs
    int usbProductID;
} WPDDeviceInfo;

/// Lists portable devices. Returns how many were written to `out` (at most
/// `capacity`), or -1 with a message in `error`.
int wpd_list_devices(WPDDeviceInfo *out, int capacity, char *error, size_t errorSize);

/// A line per USB device from Ricoh Imaging (vendor ID 25FB) with the driver
/// Windows gave it, for the log. Writes a C string into `out`.
void wpd_usb_report(char *out, size_t size);

typedef struct WPDDevice WPDDevice;

/// Opens a device by its path. Returns NULL with a message in `error`.
WPDDevice *wpd_open(const char *path, const char *clientName, char *error, size_t errorSize);
void wpd_close(WPDDevice *device);

enum { WPD_PHASE_NONE = 0, WPD_PHASE_IN = 1, WPD_PHASE_OUT = 2 };

typedef struct {
    /// 1 when the driver carried the command; then `code` is the camera's
    /// response. 0 with a message in `error` when it didn't.
    int transportOK;
    uint16_t code;
    int paramCount;
    uint32_t params[5];
    /// Data from the camera (WPD_PHASE_IN). Free with wpd_free_result.
    uint8_t *data;
    size_t dataLength;
    char error[256];
} WPDResult;

/// Runs one PTP transaction. `phase` says whether the operation sends data
/// (WPD_PHASE_OUT, with `out`), receives data (WPD_PHASE_IN) or neither.
void wpd_transact(WPDDevice *device, uint16_t operation, const uint32_t *params, int paramCount,
                  int phase, const uint8_t *out, size_t outLength, WPDResult *result);

void wpd_free_result(WPDResult *result);

/// Vendor operation codes the driver says the camera lists, up to `capacity`.
int wpd_vendor_operations(WPDDevice *device, uint32_t *out, int capacity);

#ifdef __cplusplus
}
#endif

#endif
