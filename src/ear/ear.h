// What the app and its recognizer say to each other. The app writes a header and `size` bytes after it.
#pragma once
#include <stdint.h>

enum {
    EAR_OPEN = 1,   // begin anew, the bytes are the language's code
    EAR_SOUND = 2,  // mono float samples, 16 kHz
    EAR_FINISH = 3, // no more sound
};
struct ear_header { uint32_t kind, size; };

// The answers are lines: EAR_OPENED for every EAR_OPEN, then what TinyASR says as JSON, then EAR_OVER.
#define EAR_OPENED "opened"
#define EAR_OVER "over"
#define EAR_FAILED "failed"
