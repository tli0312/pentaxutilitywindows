// See include/ImagingBridge.h.

#include <cmath>
#include "include/ImagingBridge.h"

#include <libraw/libraw.h>

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <new>

#define STB_IMAGE_IMPLEMENTATION
#define STBI_ONLY_JPEG
#define STBI_ONLY_PNG
#define STBI_ONLY_BMP
#define STBI_NO_STDIO
#include "stb/stb_image.h"

#define STB_IMAGE_WRITE_IMPLEMENTATION
#define STBI_WRITE_NO_STDIO
#include "stb/stb_image_write.h"

#include <vector>

extern "C" {

uint8_t *ib_decode_image(const uint8_t *data, size_t length, int *width, int *height) {
    if (!data || length == 0 || length > 0x7FFFFFFF) return nullptr;
    int channels = 0;
    return stbi_load_from_memory(data, (int)length, width, height, &channels, 4);
}

int ib_image_size(const uint8_t *data, size_t length, int *width, int *height) {
    if (!data || length == 0 || length > 0x7FFFFFFF) return 0;
    int channels = 0;
    return stbi_info_from_memory(data, (int)length, width, height, &channels);
}

void ib_free(void *pointer) { free(pointer); }

static void appendBytes(void *context, void *data, int size) {
    auto *out = static_cast<std::vector<uint8_t> *>(context);
    const uint8_t *bytes = static_cast<const uint8_t *>(data);
    out->insert(out->end(), bytes, bytes + size);
}

uint8_t *ib_encode_image(const uint8_t *rgba, int width, int height, int png, int quality, size_t *length) {
    if (length) *length = 0;
    if (!rgba || width < 1 || height < 1) return nullptr;
    std::vector<uint8_t> out;
    int ok = png ? stbi_write_png_to_func(appendBytes, &out, width, height, 4, rgba, width * 4)
                 : stbi_write_jpg_to_func(appendBytes, &out, width, height, 4, rgba, quality < 1 ? 90 : (quality > 100 ? 100 : quality));
    if (!ok || out.empty()) return nullptr;
    uint8_t *result = (uint8_t *)malloc(out.size());
    if (!result) return nullptr;
    memcpy(result, out.data(), out.size());
    if (length) *length = out.size();
    return result;
}

static void setError(char *error, size_t size, const char *message) {
    if (error && size > 0) snprintf(error, size, "%s", message ? message : "unknown error");
}

uint8_t *ib_raw_thumbnail(const uint8_t *data, size_t length, size_t *outLength, int *flip) {
    if (!data || !outLength) return NULL;
    *outLength = 0;
    LibRaw *raw = new (std::nothrow) LibRaw();
    if (!raw) return NULL;
    uint8_t *result = NULL;
    if (raw->open_buffer(data, length) == LIBRAW_SUCCESS && raw->unpack_thumb() == LIBRAW_SUCCESS) {
        if (flip) *flip = raw->imgdata.sizes.flip;
        int error = 0;
        libraw_processed_image_t *thumb = raw->dcraw_make_mem_thumb(&error);
        if (thumb && thumb->type == LIBRAW_IMAGE_JPEG && thumb->data_size > 0) {
            result = (uint8_t *)malloc(thumb->data_size);
            if (result) {
                memcpy(result, thumb->data, thumb->data_size);
                *outLength = thumb->data_size;
            }
        }
        if (thumb) LibRaw::dcraw_clear_mem(thumb);
    }
    delete raw;
    return result;
}

int ib_raw_size(const uint8_t *data, size_t length, int *width, int *height) {
    if (!data || !width || !height) return -1;
    LibRaw *raw = new (std::nothrow) LibRaw();
    if (!raw) return -1;
    int result = raw->open_buffer(data, length);
    if (result == LIBRAW_SUCCESS) {
        int w = raw->imgdata.sizes.width, h = raw->imgdata.sizes.height;
        if (raw->imgdata.sizes.flip & 4) { int t = w; w = h; h = t; }
        *width = w;
        *height = h;
    }
    delete raw;
    return result == LIBRAW_SUCCESS ? 0 : -1;
}

int ib_render_raw(const uint8_t *data, size_t length, int linear, int halfSize, IBRawImage *out,
                  char *error, size_t errorSize) {
    if (!out) return -1;
    memset(out, 0, sizeof(IBRawImage));
    LibRaw *raw = new (std::nothrow) LibRaw();
    if (!raw) {
        setError(error, errorSize, "out of memory");
        return -1;
    }
    int result = raw->open_buffer(data, length);
    if (result == LIBRAW_SUCCESS) {
        libraw_output_params_t &p = raw->imgdata.params;
        p.output_bps = 16;
        p.use_camera_wb = 1;
        p.use_camera_matrix = 1;
        p.output_color = 1;  // sRGB primaries
        p.half_size = halfSize ? 1 : 0;
        p.user_qual = 3;     // AHD
        if (linear) {
            p.gamm[0] = 1.0;
            p.gamm[1] = 1.0;
            p.no_auto_bright = 1;
        } else {
            // The camera rendering, as the Mac's Core Image RAW filter does
            // it: sRGB tone, no automatic brightening. LibRaw's auto-bright
            // stretches each picture so its brightest 1% is white, which
            // turns a dark frame into a grey one: Hot Pixel Check then calls
            // it lit, and Star Focus and the viewer see a different picture
            // from the Mac's. Like Core Image, the DNG's baseline exposure is
            // applied (Pentax DNGs carry one; PEF files don't).
            p.gamm[0] = 1.0 / 2.4;
            p.gamm[1] = 12.92;
            p.no_auto_bright = 1;
            p.bright = 1.0f;
        }
        result = raw->unpack();
    }
    if (result == LIBRAW_SUCCESS && !linear) {
        float baseline = raw->imgdata.color.dng_levels.baseline_exposure;
        if (baseline > -10.f && baseline < 10.f && baseline != 0.f) {
            float shift = powf(2.f, baseline);
            if (shift < 0.25f) shift = 0.25f;
            if (shift > 8.f) shift = 8.f;
            libraw_output_params_t &p = raw->imgdata.params;
            p.exp_correc = 1;
            p.exp_shift = shift;
            p.exp_preser = 0.f;
        }
    }
    if (result == LIBRAW_SUCCESS) result = raw->dcraw_process();
    libraw_processed_image_t *image = nullptr;
    if (result == LIBRAW_SUCCESS) {
        image = raw->dcraw_make_mem_image(&result);
        if (!image && result == LIBRAW_SUCCESS) result = LIBRAW_UNSPECIFIED_ERROR;
    }
    if (result == LIBRAW_SUCCESS && (image->type != LIBRAW_IMAGE_BITMAP || image->colors != 3 || image->bits != 16)) {
        result = LIBRAW_UNSPECIFIED_ERROR;
        setError(error, errorSize, "unexpected image layout from LibRaw");
    } else if (result != LIBRAW_SUCCESS) {
        setError(error, errorSize, libraw_strerror(result));
    }
    if (result == LIBRAW_SUCCESS) {
        size_t count = (size_t)image->width * image->height * 3;
        out->rgb = (uint16_t *)malloc(count * sizeof(uint16_t));
        if (!out->rgb) {
            result = LIBRAW_UNSUFFICIENT_MEMORY;
            setError(error, errorSize, "out of memory");
        } else {
            memcpy(out->rgb, image->data, count * sizeof(uint16_t));
            out->width = image->width;
            out->height = image->height;
            libraw_data_t &d = raw->imgdata;
            snprintf(out->make, sizeof(out->make), "%s", d.idata.make);
            snprintf(out->model, sizeof(out->model), "%s", d.idata.model);
            snprintf(out->lens, sizeof(out->lens), "%s", d.lens.Lens);
            out->iso = d.other.iso_speed;
            out->shutter = d.other.shutter;
            out->aperture = d.other.aperture;
            out->focalLength = d.other.focal_len;
        }
    }
    if (image) LibRaw::dcraw_clear_mem(image);
    raw->recycle();
    delete raw;
    return result;
}

void ib_free_raw(IBRawImage *image) {
    if (!image) return;
    free(image->rgb);
    image->rgb = nullptr;
}

}  // extern "C"
