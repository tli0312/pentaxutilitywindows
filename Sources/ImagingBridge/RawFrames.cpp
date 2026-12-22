// A Windows copy of the Mac app's upstream/ThirdParty/LibRawBridge/LibRawBridge.cpp
// (Pixel Shift's raw frames). The only change: files are opened by their
// UTF-16 path, so a folder with accents, symbols or non-Latin letters in its
// name works. LibRaw's narrow-path open_file goes through fopen, which on
// Windows reads the path in the old ANSI code page. Keep the rest in step with
// the Mac file when bringing in a new release (docs/PORTING.md).

#include "LibRawBridge.h"
#include "include/ImagingBridge.h"
#include <libraw/libraw.h>

#include <stdio.h>
#include <string.h>
#include <new>
#include <string>
#ifdef _WIN32
#include <windows.h>
#endif

namespace {

void setError(char *error, size_t size, const char *message) {
    if (error && size > 0) snprintf(error, size, "%s", message);
}

void copyText(char *to, size_t size, const char *from) {
    snprintf(to, size, "%s", from ? from : "");
}

/// Fills `info` from an opened (and possibly unpacked) file.
void describe(LibRaw &raw, LRBInfo *info) {
    libraw_data_t &d = raw.imgdata;
    memset(info, 0, sizeof(LRBInfo));
    info->width = d.sizes.width;
    info->height = d.sizes.height;
    info->frameCount = (int)d.idata.raw_count;
    info->flip = d.sizes.flip;
    copyText(info->make, sizeof(info->make), d.idata.make);
    copyText(info->model, sizeof(info->model), d.idata.model);
    info->iso = d.other.iso_speed;
    info->shutter = d.other.shutter;
    info->aperture = d.other.aperture;
    info->focalLength = d.other.focal_len;

    // The colour of each pixel of the 2 x 2 cell. LibRaw numbers the second
    // green 3 in some files; it is green all the same.
    bool bayer = d.idata.filters > 1000 && d.idata.colors == 3;
    int colours[4];
    int greens = 0, lastGreen = -1;
    for (int c = 0; c < 4; c++) {
        int colour = bayer ? raw.COLOR(c / 2, c % 2) : -1;
        if (colour == 3) colour = 1;
        colours[c] = colour;
        info->pattern[c] = colour;
        if (colour == 1) { greens++; lastGreen = c; }
    }
    if (bayer) {
        int reds = 0, blues = 0;
        for (int c = 0; c < 4; c++) { reds += colours[c] == 0; blues += colours[c] == 2; }
        if (reds != 1 || blues != 1 || greens != 2)
            for (int c = 0; c < 4; c++) info->pattern[c] = -1;
    }

    // Black levels, as LibRaw's own adjust_bl() works them out: a common
    // level, one per colour (the second green separately) and an optional
    // repeating pattern.
    const libraw_colordata_t &col = d.color;
    for (int c = 0; c < 4; c++) {
        int index = colours[c] < 0 ? 0 : colours[c];
        if (c == lastGreen && greens > 1) index = 3;
        float level = (float)col.black + (float)col.cblack[index];
        if (col.cblack[4] && col.cblack[5])
            level += (float)col.cblack[6 + (c / 2) % col.cblack[4] * col.cblack[5] + (c % 2) % col.cblack[5]];
        info->black[c] = level;
    }
    info->white = (float)col.maximum;

    const float *mul = col.cam_mul[0] > 0 && col.cam_mul[1] > 0 ? col.cam_mul : col.pre_mul;
    if (mul[1] > 0 && mul[0] > 0 && mul[2] > 0) {
        info->whiteBalance[0] = mul[0] / mul[1];
        info->whiteBalance[1] = 1;
        info->whiteBalance[2] = mul[2] / mul[1];
    } else {
        info->whiteBalance[0] = info->whiteBalance[1] = info->whiteBalance[2] = 1;
    }
    for (int r = 0; r < 3; r++)
        for (int c = 0; c < 3; c++)
            info->matrix[r * 3 + c] = col.rgb_cam[r][c];
}

int openFile(LibRaw &raw, const char *path, int frame, char *error, size_t errorSize) {
    raw.imgdata.rawparams.shot_select = frame < 0 ? 0 : (unsigned)frame;
#ifdef _WIN32
    // `path` is UTF-8.
    int wide = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, path, -1, nullptr, 0);
    if (wide <= 0) {
        setError(error, errorSize, "The file's name couldn't be read.");
        return LIBRAW_IO_ERROR;
    }
    std::wstring widePath((size_t)wide, L'\0');
    MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, path, -1, &widePath[0], wide);
    int result = raw.open_file(widePath.c_str());
#else
    int result = raw.open_file(path);
#endif
    if (result != LIBRAW_SUCCESS) setError(error, errorSize, LibRaw::strerror(result));
    return result;
}

} // namespace

extern "C" int ib_raw_info(const char *path, LRBInfo *info, char *error, size_t errorSize) {
    if (!path || !info) return -1;
    LibRaw *raw = new (std::nothrow) LibRaw(0);
    if (!raw) { setError(error, errorSize, "Not enough memory to open the file."); return -1; }
    int result = openFile(*raw, path, 0, error, errorSize);
    if (result == LIBRAW_SUCCESS) describe(*raw, info);
    delete raw;
    return result;
}

extern "C" int ib_raw_read_frame(const char *path, int frame, LRBInfo *info, uint16_t *values, size_t capacity,
                              char *error, size_t errorSize) {
    if (!path || !info || !values) return -1;
    LibRaw *raw = new (std::nothrow) LibRaw(0);
    if (!raw) { setError(error, errorSize, "Not enough memory to open the file."); return -1; }
    int result = openFile(*raw, path, frame, error, errorSize);
    if (result == LIBRAW_SUCCESS) {
        result = raw->unpack();
        if (result != LIBRAW_SUCCESS) setError(error, errorSize, LibRaw::strerror(result));
    }
    if (result == LIBRAW_SUCCESS) {
        describe(*raw, info);
        const libraw_rawdata_t &rd = raw->imgdata.rawdata;
        const libraw_image_sizes_t &s = raw->imgdata.sizes;
        size_t needed = (size_t)s.width * (size_t)s.height;
        if (!rd.raw_image) {
            setError(error, errorSize, "This file has no single-colour sensor data to read.");
            result = -2;
        } else if (capacity < needed) {
            setError(error, errorSize, "The picture is larger than expected.");
            result = -3;
        } else if ((size_t)s.top_margin + s.height > s.raw_height || (size_t)s.left_margin + s.width > s.raw_width) {
            setError(error, errorSize, "The picture's size doesn't fit its sensor data.");
            result = -4;
        } else {
            size_t pitch = s.raw_pitch / 2;
            for (int row = 0; row < s.height; row++) {
                const uint16_t *source = rd.raw_image + (size_t)(row + s.top_margin) * pitch + s.left_margin;
                memcpy(values + (size_t)row * s.width, source, (size_t)s.width * sizeof(uint16_t));
            }
        }
    }
    delete raw;
    return result;
}
