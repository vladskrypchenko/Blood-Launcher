// The recognizer, a program of its own: memory of a model freed inside the app would stay with the app,
// about 100 MB of it. This one simply ends, and it also ends when the app does.
// Usage: blouncher-ear MODEL PAUSES. See ear.h for the rest.
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "../tinyasr/tinyasr.h"
#include "ear.h"

static uint8_t *contents(const char *path, size_t *size) {
    FILE *file = fopen(path, "rb");
    if (!file) return NULL;
    fseek(file, 0, SEEK_END);
    *size = (size_t)ftell(file);
    rewind(file);
    uint8_t *all = malloc(*size + 1);
    if (all && fread(all, 1, *size, file) != *size) { free(all); all = NULL; }
    fclose(file);
    return all;
}

static void say(const char *line) {
    if (!line || strcmp(line, "[]") == 0) return;
    puts(line);
    fflush(stdout);
}

static tinyasr_models *load(const char *model, const char *pauses) {
    size_t model_size = 0, pauses_size = 0;
    uint8_t *a = contents(model, &model_size), *b = contents(pauses, &pauses_size);
    char why[256] = "no file";
    tinyasr_models *models = a && b ? tinyasr_load(a, model_size, b, pauses_size, why, sizeof(why)) : NULL;
    if (!models) fprintf(stderr, "blouncher: speech model not loaded: %s\n", why);
    free(a);
    free(b);
    // Measured on 11 s of speech: the end comes in 1.3 s with one thread, 0.87 with two and 0.79 with four,
    // which take twice the energy.
    tinyasr_set_threads(models, 2);
    return models;
}

int main(int count, char **arguments) {
    tinyasr_models *models = count == 3 ? load(arguments[1], arguments[2]) : NULL;
    if (!models) { say(EAR_FAILED); return 1; }
    tinyasr_session *session = NULL;
    struct ear_header header;
    uint8_t *bytes = NULL;
    char why[256] = "";
    while (fread(&header, sizeof(header), 1, stdin) == 1 && header.size < 1 << 24) {
        bytes = realloc(bytes, header.size + 1);
        if (!bytes || fread(bytes, 1, header.size, stdin) != header.size) break;
        bytes[header.size] = 0;
        switch (header.kind) {
            case EAR_OPEN:
                tinyasr_session_free(session);
                session = tinyasr_session_new(models, (const char *)bytes, NULL, 0, 0, why, sizeof(why));
                if (!session) fprintf(stderr, "blouncher: %s\n", why);
                say(EAR_OPENED);
                break;
            case EAR_SOUND:
                say(tinyasr_session_push(session, (const float *)(const void *)bytes, header.size / sizeof(float)));
                break;
            case EAR_FINISH:
                say(tinyasr_session_finish(session));
                say(EAR_OVER);
                break;
        }
    }
    return 0;
}
