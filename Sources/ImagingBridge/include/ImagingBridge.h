// Image decoding for PentaxUtility for Windows, where Core Image and ImageIO
// don't exist: JPEG and PNG through stb_image, and RAW files rendered through
// LibRaw. Swift imports this header.

#ifndef IMAGING_BRIDGE_H
#define IMAGING_BRIDGE_H

#include <stddef.h>
#include <stdint.h>
#include "LibRawBridge.h"

#ifdef __cplusplus
extern "C" {
#endif

/// Decodes a JPEG, PNG or BMP held in memory into 8-bit RGBA, top row first.
/// Returns NULL when it can't; free the result with ib_free.
uint8_t *ib_decode_image(const uint8_t *data, size_t length, int *width, int *height);

/// Reads only the size of a JPEG, PNG or BMP. Returns 1 when it could.
int ib_image_size(const uint8_t *data, size_t length, int *width, int *height);

void ib_free(void *pointer);

/// lrb_info and lrb_read_frame from the Mac's LibRawBridge, for Pixel Shift,
/// but opening the file by its UTF-16 path: `path` is UTF-8, and may hold any
/// characters Windows allows in a file name.
int ib_raw_info(const char *path, LRBInfo *info, char *error, size_t errorSize);
int ib_raw_read_frame(const char *path, int frame, LRBInfo *info, uint16_t *values, size_t capacity,
                      char *error, size_t errorSize);

/// Encodes 8-bit RGBA (top row first) as JPEG (`quality` 1 to 100) or, when
/// `png` is set, as PNG. Returns the bytes and their count, or NULL; free
/// with ib_free.
uint8_t *ib_encode_image(const uint8_t *rgba, int width, int height, int png, int quality, size_t *length);

typedef struct {
    int width;
    int height;
    /// 16-bit RGB, three values a pixel, top row first, already turned upright.
    uint16_t *rgb;
    char make[64];
    char model[64];
    char lens[128];
    float iso;
    float shutter;
    float aperture;
    float focalLength;
} IBRawImage;

/// Renders a RAW file held in memory with LibRaw: the camera's white balance,
/// sRGB colours, no noise reduction and no sharpening. `linear` keeps the
/// values proportional to the light (no gamma, no brightening); otherwise the
/// sRGB curve and LibRaw's automatic brightening are applied, close to a
/// camera's own rendering. `halfSize` halves width and height, for speed.
/// Returns 0, or a LibRaw error code with a message in `error`. Free the
/// pixels with ib_free_raw.
/// The camera's own JPEG preview inside a RAW file, as JPEG bytes (free with
/// ib_free), and LibRaw's flip value for turning it upright (0 none, 3 180°,
/// 5 90° anticlockwise, 6 90° clockwise). Returns NULL when there is none.
uint8_t *ib_raw_thumbnail(const uint8_t *data, size_t length, size_t *outLength, int *flip);

/// The size a RAW file develops to, turned upright. Returns 0 on success.
int ib_raw_size(const uint8_t *data, size_t length, int *width, int *height);

int ib_render_raw(const uint8_t *data, size_t length, int linear, int halfSize, IBRawImage *out,
                  char *error, size_t errorSize);

void ib_free_raw(IBRawImage *image);

#ifdef __cplusplus
}
#endif

#endif
