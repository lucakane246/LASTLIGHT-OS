// Native grayscale adaptation of render_lastlight_pixel_sun_v6.py.
// Keep the 16:9 scene centered in the shared 288 x 128 framebuffer.
static void discard_boot_input(void)
{
    if (KEY_READY)
        (void)KEY_RX;
    if (UART_RX_READY)
        (void)UART_RX;
}

#ifdef SOC_ID
#include "sunrise_title.inc"

enum { SUNRISE_WIDTH = 224, SUNRISE_HEIGHT = 126, HORIZON = 91 };

static void sunrise_span(uint8_t *row, int left, int right, uint8_t gray)
{
    // Round original 320-wide spans onto the 224-pixel grid.
    left = (7 * left + 5) / 10;
    right = (7 * right + 5) / 10;
    for (int x = left; x <= right; ++x)
        row[x] = gray;
}

static void sunrise_frame(int frame)
{
    static const uint8_t sun_shades[] = {14, 11, 8, 5};
    static const uint8_t title_shades[] = {0, 3, 6, 9, 12, 15};
    static const uint8_t reflection_fragments[4][10] = {
        {2,16,24,22,57,11,76,20,0,0},
        {5,22,37,12,56,20,86,9,0,0},
        {1,11,19,15,43,19,71,12,85,13},
        {9,12,28,13,48,25,80,16,0,0},
    };
    const int radius = 37, center = 160;
    int rise = frame / 2 < 39 ? frame / 2 : 39;
    int apex = 130 - rise - radius;
    int depth = 3 + 23 * rise / 39;
    int chord = 0;
    while (chord * chord + (39 - rise) * (39 - rise) < radius * radius)
        ++chord;
    int width = (172 * chord + 50) / 100;
    int title_stage = frame < 31 ? 0 : (frame - 21) / 10;
    if (title_stage > 5)
        title_stage = 5;
    const uint8_t *title = sunrise_title;
    uint8_t row[SUNRISE_WIDTH];

    put(frame == 0 ? 18 : 19);
    for (int line = -1; line <= SUNRISE_HEIGHT; ++line) {
        int y = (10 * line + 5) / 7;
        uint8_t background = y >= HORIZON && y < 137 ? 1 : 0;
        for (unsigned x = 0; x < sizeof row; ++x)
            row[x] = background;
        if (line >= 0 && line < SUNRISE_HEIGHT) {
            if (line == 1 || line == 124) {
                sunrise_span(row, 2, 317, 3);
            } else if (line > 1 && line < 124) {
                row[1] = row[SUNRISE_WIDTH - 2] = 3;
            }

            if (y > apex && y < HORIZON) {
                int dy = y - apex - radius;
                int half = radius - 1;
                while (half * half + dy * dy > radius * radius)
                    half -= 2;
                if (y % 7 == 0)
                    --half;
                int relative = y - apex;
                unsigned band = relative < 9 ? 0 : relative < 20 ? 1 : relative < 30 ? 2 : 3;
                sunrise_span(row, center - half, center + half, sun_shades[band]);
                if (relative == 9 || relative == 10 || relative == 21 || relative == 22 ||
                    relative == 30 || relative == 31)
                    for (int x = center - half + ((frame / 5 + y) & 1); x < center + half; x += 3)
                        row[(7 * x + 5) / 10] = sun_shades[band + (band < 3)];
            }

            if (line == 63 || line == 64) {
                for (int x = 4; x < 316; x += 13) {
                    int shift = (frame / 4 + x / 13) % 3;
                    int end = x + 7 + (x * 7 + frame / 6) % 5;
                    if (line == 63 + (shift == 2))
                        sunrise_span(row, x, end < 316 ? end : 316, 4);
                }
            }
            // The transformed grid can skip a source row. Assign each fragment
            // to its nearest line so reflections and ripples stay continuous.
            int reflect_y = y & ~1;
            int offset = reflect_y - (HORIZON + 3);
            if (rise > 3 && offset >= 0 && offset < depth && (reflect_y + frame / 3) % 11) {
                int span = width + (15 - width) * offset / (depth - 1)
                           + (reflect_y * 7 + frame / 4) % 5 - 2;
                int left = center + (frame / 4 + reflect_y * 3) % 7 - 3 - span / 2;
                uint8_t shade = sun_shades[offset / 10];
                if (span < 11) {
                    sunrise_span(row, left, left + span, shade);
                } else {
                    const uint8_t *pattern = reflection_fragments[(offset / 2 + frame / 5) % 4];
                    for (int k = 0; k < 5 && pattern[2 * k + 1]; ++k) {
                        int start = left + (pattern[2 * k] * span + 50) / 100
                                    + (frame / 6 + reflect_y * 3 + k * 11) % 3 - 1;
                        int end = start + (pattern[2 * k + 1] * span + 50) / 100;
                        sunrise_span(row, start, end < left + span ? end : left + span, shade);
                    }
                }
            }
            if (y >= HORIZON + 3 && y < 136) {
                for (int ripple = 0; ripple < 42; ++ripple) {
                    int water_y = HORIZON + 3 + (ripple * 29) % 43;
                    if (line != (water_y * 7 + 5) / 10)
                        continue;
                    int shift = ripple % 2 ? frame / 4 : -frame / 4;
                    int x = (ripple * 89 + shift + 300) % 300 + 9;
                    int end = x + 3 + (ripple * 13) % 19;
                    sunrise_span(row, x, end < 315 ? end : 315, ripple % 3 ? 2 : 3);
                }
            }
            if (line == *title) {
                unsigned spans = title[1];
                title += 2;
                while (spans--) {
                    for (unsigned x = title[0]; x <= title[1]; ++x)
                        row[x] = title_shades[title_stage];
                    title += 2;
                }
            }
        }

        for (unsigned byte = 0; byte < 16; ++byte)
            put(0);
        for (unsigned x = 0; x < sizeof row; x += 2)
            put((row[x] << 4) | row[x + 1]);
        for (unsigned byte = 0; byte < 16; ++byte)
            put(0);
        discard_boot_input();
    }
}

static void sunrise(void)
{
    if (SOC_ID != 0x4c4c0001 || !(SOC_STATUS & 4))
        return;
    // The CPU clock is reported by the hardware, and the timer wraps naturally.
    // Wait briefly for video but keep serial boot available if it never starts.
    uint32_t frequency = SOC_CLOCK;
    if (!frequency)
        return;
    uint32_t timeout = SOC_CYCLES + frequency / 4;
    while (!(SOC_STATUS & 1)) {
        if ((int32_t)(SOC_CYCLES - timeout) >= 0)
            return;
        discard_boot_input();
    }
    uint32_t deadline = SOC_CYCLES;
    uint32_t interval = frequency / 6;
    for (int frame = 0; frame < 108; frame += 2) {
        sunrise_frame(frame);
        deadline += interval;
        while ((int32_t)(SOC_CYCLES - deadline) < 0)
            discard_boot_input();
    }
}
#endif
