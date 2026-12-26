// SQLite for Blood. Databases and queries cross as numbers, and texts as bytes.
#include <CoreFoundation/CoreFoundation.h>
#include <sqlite3.h>
#include <stdio.h>
#include <string.h>

static sqlite3 *base(uint64_t db) { return (sqlite3 *)(uintptr_t)db; }
static sqlite3_stmt *query(uint64_t q) { return (sqlite3_stmt *)(uintptr_t)q; }

static CFStringRef borrow(sqlite3_value *value) {
    const uint8_t *bytes = sqlite3_value_text(value);
    return CFStringCreateWithBytesNoCopy(NULL, bytes, sqlite3_value_bytes(value), kCFStringEncodingUTF8, false, kCFAllocatorNull);
}

/// holds(text, part) ignores case in every alphabet. SQLite's own LIKE does that only for Latin letters.
static void holds(sqlite3_context *ctx, int count, sqlite3_value **values) {
    (void)count;
    CFStringRef text = borrow(values[0]), part = borrow(values[1]);
    bool found = text && part && CFStringFind(text, part, kCFCompareCaseInsensitive).location != kCFNotFound;
    if (text) CFRelease(text);
    if (part) CFRelease(part);
    sqlite3_result_int(ctx, found);
}

static sqlite3 *open_at(const char *path, int *code) {
    sqlite3 *db = NULL;
    *code = sqlite3_open_v2(path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, NULL);
    if (*code == SQLITE_OK) *code = sqlite3_busy_timeout(db, 1000);
    if (*code == SQLITE_OK) *code = sqlite3_exec(db, "PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL; PRAGMA cache_size=-1024; PRAGMA secure_delete=ON;", NULL, NULL, NULL);
    if (*code == SQLITE_OK) *code = sqlite3_exec(db, "SELECT count(*) FROM sqlite_schema", NULL, NULL, NULL);
    if (*code == SQLITE_OK) *code = sqlite3_create_function(db, "holds", 2, SQLITE_UTF8 | SQLITE_DETERMINISTIC, NULL, holds, NULL, NULL);
    if (*code == SQLITE_OK) return db;
    sqlite3_close(db);
    return NULL;
}

/// Opens a database, or 0. A damaged file is set aside as `<path>.broken` and a new one started.
uint64_t db_open(const uint8_t *bytes, size_t len) {
    char path[1024], aside[1040];
    if (len >= sizeof(path)) return 0;
    memcpy(path, bytes, len);
    path[len] = 0;
    int code;
    sqlite3 *db = open_at(path, &code);
    if (!db && (code == SQLITE_NOTADB || code == SQLITE_CORRUPT)) {
        snprintf(aside, sizeof(aside), "%s.broken", path);
        rename(path, aside);
        snprintf(aside, sizeof(aside), "%s-wal", path);
        remove(aside);
        snprintf(aside, sizeof(aside), "%s-shm", path);
        remove(aside);
        db = open_at(path, &code);
    }
    if (!db) fprintf(stderr, "blouncher: database not opened: %s\n", sqlite3_errstr(code));
    return (uint64_t)(uintptr_t)db;
}

void db_close(uint64_t db) { sqlite3_close(base(db)); }

uint64_t db_prepare(uint64_t db, const uint8_t *sql, size_t len) {
    sqlite3_stmt *q = NULL;
    if (sqlite3_prepare_v2(base(db), (const char *)sql, (int)len, &q, NULL) != SQLITE_OK) fprintf(stderr, "blouncher: %s\n", sqlite3_errmsg(base(db)));
    return (uint64_t)(uintptr_t)q;
}

/// Runs statements that take no values. Returns 1 on success.
uint64_t db_run(uint64_t db, const uint8_t *sql, size_t len) {
    const char *at = (const char *)sql, *end = at + len;
    while (at < end) {
        sqlite3_stmt *q = NULL;
        int code = sqlite3_prepare_v2(base(db), at, (int)(end - at), &q, &at);
        if (code == SQLITE_OK && q) while ((code = sqlite3_step(q)) == SQLITE_ROW) {}
        sqlite3_finalize(q);
        if (code != SQLITE_OK && code != SQLITE_DONE) { fprintf(stderr, "blouncher: %s\n", sqlite3_errmsg(base(db))); return 0; }
    }
    return 1;
}

void db_set_text(uint64_t q, uint64_t at, const uint8_t *bytes, size_t len) { sqlite3_bind_text64(query(q), (int)at, len ? (const char *)bytes : "", len, SQLITE_TRANSIENT, SQLITE_UTF8); }
void db_set_number(uint64_t q, uint64_t at, int64_t n) { sqlite3_bind_int64(query(q), (int)at, n); }

/// Moves to the next row. Returns whether there is one.
uint64_t db_next(uint64_t q) {
    int code = sqlite3_step(query(q));
    if (code != SQLITE_ROW && code != SQLITE_DONE) fprintf(stderr, "blouncher: %s\n", sqlite3_errmsg(sqlite3_db_handle(query(q))));
    return code == SQLITE_ROW;
}

int64_t db_number(uint64_t q, uint64_t at) { return sqlite3_column_int64(query(q), (int)at); }

/// The size of a text in bytes. db_text copies it.
uint64_t db_size(uint64_t q, uint64_t at) { return sqlite3_column_text(query(q), (int)at) ? (uint64_t)sqlite3_column_bytes(query(q), (int)at) : 0; }
void db_text(uint64_t q, uint64_t at, uint8_t *out, size_t len) {
    if (len && len <= db_size(q, at)) memcpy(out, sqlite3_column_text(query(q), (int)at), len);
}

void db_end(uint64_t q) { sqlite3_finalize(query(q)); }
