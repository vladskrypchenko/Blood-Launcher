// The translator, a program of its own for the same reason as the recognizer in src/ear: its memory goes when it ends.
// It lives for one text. Usage: blouncher-tongue CORE FROM FROM_IN INTO INTO_OUT MANNER, with the text on stdin.
// Every line of the text is answered with one, as soon as it is ready, and TONGUE_OVER comes after the last.
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "../tinytranslate/tinytranslate.h"

/// Matched in tongue.blood. No text has a line like this.
#define TONGUE_OVER "\x04"

static tinytranslate_translator *load(char **paths) {
    char why[256] = "";
    tinytranslate_core *core = tinytranslate_core_load_file(paths[0], why, sizeof(why));
    tinytranslate_translator *all = core ? tinytranslate_load_file(core, paths[1], paths[2], paths[3], paths[4], why, sizeof(why)) : NULL;
    if (!all) fprintf(stderr, "blouncher: translation model not loaded: %s\n", why);
    return all;
}

/// Everything on stdin. It is taken before anything else, or the app would wait to get rid of a long text.
static char *read_all(size_t *size) {
    char *text = NULL;
    size_t room = 0, got = 0;
    do {
        *size += got;
        if (*size == room && !(text = realloc(text, room = room * 2 + 65536))) return NULL;
        got = fread(text + *size, 1, room - *size, stdin);
    } while (got);
    return text;
}

int main(int count, char **arguments) {
    size_t size = 0;
    char *text = read_all(&size);
    tinytranslate_translator *all = count == 7 ? load(arguments + 1) : NULL;
    if (!text || !all) return 1;
    // A paragraph takes 95 ms with two threads and the loading. Four save 30 ms of it and cost a third more energy.
    tinytranslate_set_threads(all, 2);
    uint16_t manner = (uint16_t)atoi(arguments[6]);
    for (char *line = text, *end = text + size, *next; line < end; line = next) {
        char *stop = memchr(line, '\n', (size_t)(end - line));
        if (!stop) stop = end;
        next = stop + 1;
        while (stop > line && stop[-1] == '\r') stop--;
        // The model would lose the blanks a line begins with.
        while (line < stop && (*line == ' ' || *line == '\t')) putchar(*line++);
        // A length of 0 would mean that the library is to look for the end itself.
        if (line < stop) {
            char *said = tinytranslate_translate(all, line, (size_t)(stop - line), 0, 0, manner, NULL);
            if (!said) return 1;
            fputs(said, stdout);
            tinytranslate_string_free(said);
        }
        putchar('\n');
        fflush(stdout);
    }
    puts(TONGUE_OVER);
    return 0;
}
