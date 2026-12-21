// A small C interface to LibRaw for PentaxUtility: the raw sensor values of
// one frame of a RAW file, and what is needed to turn them into colour.
// Swift imports this header; LibRaw itself stays C++ behind it.

#ifndef LIBRAW_BRIDGE_H
#define LIBRAW_BRIDGE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    /// The visible area, in pixels.
    int width;
    int height;
    /// How many raw frames the file holds: 4 for a Pentax Pixel Shift file.
    int frameCount;
    /// The colour (0 red, 1 green, 2 blue) of each pixel of a 2 x 2 cell:
    /// top left, top right, bottom left, bottom right. -1 when the sensor
    /// isn't a plain Bayer sensor.
    int pattern[4];
    /// The black level of each pixel of the 2 x 2 cell, and the white level.
    float black[4];
    float white;
    /// The camera's white balance as shot, for red, green and blue (green 1).
    float whiteBalance[3];
    /// From the camera's colours (after white balance) to linear sRGB,
    /// row by row.
    float matrix[9];
    /// How to turn the picture upright: 0 none, 3 half a turn, 5 a quarter
    /// turn anticlockwise, 6 a quarter turn clockwise.
    int flip;
    char make[64];
    char model[64];
    float iso;
    float shutter;
    float aperture;
    float focalLength;
} LRBInfo;

/// Reads the file's details without decoding it. Returns 0, or a LibRaw
/// error code with a message in `error`.
int lrb_info(const char *path, LRBInfo *info, char *error, size_t errorSize);

/// Decodes frame `frame` (from 0) into `values`, the visible area, top row
/// first, `info->width * info->height` values. `capacity` is the number of
/// values `values` holds. Fills `info` too. Returns 0, or an error code
/// with a message in `error`.
int lrb_read_frame(const char *path, int frame, LRBInfo *info, uint16_t *values, size_t capacity,
                   char *error, size_t errorSize);

/// LibRaw's version, such as "0.22.3-Release".
const char *lrb_version(void);

#ifdef __cplusplus
}
#endif

#endif
