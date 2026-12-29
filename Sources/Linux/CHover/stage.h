#pragma once
#include <cstdint>
/// Shows a picture (BGRA, multiplied by its opacity) at a place of one of Hover's windows, and nothing elsewhere, in one step.
bool stage_show(uint32_t window, const uint8_t *pixels, int stride, int width, int height, int x, int y);
