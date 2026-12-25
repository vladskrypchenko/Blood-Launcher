// The root helper that keeps the Mac awake with its lid closed. It can only switch `pmset disablesleep`.
//
// That setting outlives this process and a restart, so a marker file is written before it is turned on, and
// launchd starts the helper again after a crash or at boot to turn it off. A session lasts as long as its
// connection. The helper checks time, charge and heat itself, so a stuck app can't keep a hot Mac awake.
// With no session it exits.
#include "../power.h"
#import <Foundation/Foundation.h>
#include <IOKit/IOKitLib.h>
#include <IOKit/pwr_mgt/IOPMLib.h>
#include <fcntl.h>
#include <libkern/OSThermalNotification.h>
#include <notify.h>
#include <signal.h>
#include <spawn.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <xpc/xpc.h>

// scripts/test-lid.sh builds a copy with these replaced, which needs no root and changes no setting.
#ifndef TEST_FOLDER
static const char *const FOLDER = "/var/db/" LID_SERVICE;
static const char *const MARKER = "/var/db/" LID_SERVICE "/active";
static const char *const PMSET = "/usr/bin/pmset";
static const char *const SERVICE = LID_SERVICE;
static const int64_t CHECK_S = 10;
static uint64_t battery(void) { return power_battery(); }
#else
static const char *const FOLDER = TEST_FOLDER;
static const char *const MARKER = TEST_FOLDER "/active";
static const char *const PMSET = TEST_FOLDER "/pmset";
static const char *const SERVICE = LID_SERVICE ".test";
static const int64_t CHECK_S = 1;
static uint64_t battery(void) { return access(TEST_FOLDER "/low", F_OK) == 0 ? 5 : 100; }
#endif

static const uint64_t BATTERY_FLOOR = 10; // As in awake.blood.

static dispatch_queue_t g_queue; // Everything below is touched only here.
static xpc_connection_t g_owner;
static int64_t g_until;
static int g_clients;
static int g_idle_checks;

__attribute__((unused)) static bool root_flag(CFStringRef key) {
    io_service_t root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"));
    CFTypeRef value = root ? IORegistryEntryCreateCFProperty(root, key, NULL, 0) : NULL;
    bool on = value && CFGetTypeID(value) == CFBooleanGetTypeID() && CFBooleanGetValue(value);
    if (value) CFRelease(value);
    if (root) IOObjectRelease(root);
    return on;
}

static bool sleep_disabled(void) {
#ifdef TEST_FOLDER
    return access(TEST_FOLDER "/disabled", F_OK) == 0;
#else
    return root_flag(CFSTR("SleepDisabled"));
#endif
}

/// Runs pmset and waits until the kernel reports the change. Gives up after about 5 seconds.
static bool set_sleep_disabled(bool on) {
    char *args[] = { (char *)PMSET, "disablesleep", on ? "1" : "0", NULL };
    char *env[] = { "PATH=/usr/bin:/bin:/usr/sbin:/sbin", NULL };
    pid_t pid;
    if (posix_spawn(&pid, PMSET, NULL, NULL, args, env) != 0) return false;
    int status = 0, waited = 0;
    while (waitpid(pid, &status, WNOHANG) == 0) {
        if (++waited > 150) { kill(pid, SIGKILL); waitpid(pid, &status, 0); return false; }
        usleep(20000);
    }
    if (!WIFEXITED(status) || WEXITSTATUS(status) != 0) return false;
    for (int i = 0; i < 100; i++) {
        if (sleep_disabled() == on) return true;
        usleep(20000);
    }
    return false;
}

static bool marked(void) { return access(MARKER, F_OK) == 0; }

static bool mark(void) {
    if (mkdir(FOLDER, 0700) != 0 && errno != EEXIST) return false;
    int file = open(MARKER, O_WRONLY | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0600);
    if (file < 0) return false;
    bool saved = fcntl(file, F_FULLFSYNC) == 0;
    int folder = open(FOLDER, O_RDONLY | O_CLOEXEC);
    saved = saved && folder >= 0 && fcntl(folder, F_FULLFSYNC) == 0;
    if (folder >= 0) close(folder);
    close(file);
    return saved;
}

/// Allows sleep again if this helper turned it off. The marker stays on failure, so the next check retries.
static bool restore(void) {
    if (!marked()) return true;
    return set_sleep_disabled(false) && unlink(MARKER) == 0;
}

static void end_session(void) {
    if (!g_owner) return;
    g_owner = nil;
    if (!restore()) return;
#ifndef TEST_FOLDER
    // Closing the lid is what normally starts sleep, and that has already happened. Don't leave a Mac running in a bag.
    if (root_flag(CFSTR("AppleClamshellState")) && root_flag(CFSTR("AppleClamshellCausesSleep"))) {
        io_connect_t power = IOPMFindPowerManagement(MACH_PORT_NULL);
        if (power) { IOPMSleepSystem(power); IOServiceClose(power); }
    }
#endif
}

static bool too_hot(void) {
    static int token = NOTIFY_TOKEN_INVALID;
    if (token == NOTIFY_TOKEN_INVALID && notify_register_check(kOSThermalNotificationPressureLevelName, &token) != NOTIFY_STATUS_OK) return false;
    uint64_t level = 0;
    return notify_get_state(token, &level) == NOTIFY_STATUS_OK && level >= kOSThermalPressureLevelHeavy;
}

/// Why the session may not go on, or LID_OK.
static int64_t reason_to_end(int64_t until) {
    if (until > 0 && time(NULL) >= until) return LID_TIME;
    if (battery() <= BATTERY_FLOOR) return LID_BATTERY;
    return too_hot() ? LID_HEAT : LID_OK;
}

static int64_t begin(xpc_connection_t client, int64_t until) {
    if (g_owner && g_owner != client) return LID_TAKEN;
    int64_t reason = reason_to_end(until);
    if (reason != LID_OK) return reason;
    if (!g_owner) {
        if (!restore()) return LID_FAILED;
        // Someone else turned sleep off. Turning it back on later would undo their choice.
        if (sleep_disabled()) return LID_TAKEN;
        if (!mark()) return LID_FAILED;
        if (!set_sleep_disabled(true)) { restore(); return LID_FAILED; }
    }
    g_owner = client;
    g_until = until;
    return LID_OK;
}

static void check(void) {
    if (g_owner) {
        int64_t reason = reason_to_end(g_until);
        if (reason == LID_OK) return;
        xpc_connection_t client = g_owner;
        xpc_object_t message = xpc_dictionary_create_empty();
        xpc_dictionary_set_int64(message, "ended", reason);
        xpc_connection_send_message(client, message);
        end_session();
    } else if (restore() && g_clients == 0 && ++g_idle_checks > 1) {
        exit(0);
    }
}

static void accept_client(xpc_connection_t client) {
    // Only the app signed by this helper's own team may talk to it. Anything else is dropped by macOS.
    if (xpc_connection_set_peer_team_identity_requirement(client, APP_IDENTIFIER) != 0) { xpc_connection_cancel(client); return; }
    g_clients++;
    g_idle_checks = 0;
    xpc_connection_set_target_queue(client, g_queue);
    __weak xpc_connection_t weak = client;
    xpc_connection_set_event_handler(client, ^(xpc_object_t event) {
        xpc_connection_t from = weak;
        if (xpc_get_type(event) == XPC_TYPE_DICTIONARY) {
            xpc_object_t reply = xpc_dictionary_create_reply(event);
            if (!from || !reply) return;
            bool valid = xpc_get_type(xpc_dictionary_get_value(event, "until") ?: xpc_null_create()) == XPC_TYPE_INT64;
            xpc_dictionary_set_int64(reply, "status", valid ? begin(from, xpc_dictionary_get_int64(event, "until")) : LID_FAILED);
            xpc_connection_send_message(from, reply);
        } else if (event == XPC_ERROR_CONNECTION_INVALID) {
            g_clients--;
            if (from == g_owner) end_session();
        }
    });
    xpc_connection_activate(client);
}

int main(void) {
    g_queue = dispatch_queue_create(LID_SERVICE, DISPATCH_QUEUE_SERIAL);
    signal(SIGTERM, SIG_IGN);
    dispatch_source_t stop = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGTERM, 0, g_queue);
    dispatch_source_set_event_handler(stop, ^{ g_owner = nil; restore(); exit(0); });
    dispatch_activate(stop);

    dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, g_queue);
    dispatch_source_set_timer(timer, DISPATCH_TIME_NOW, (uint64_t)CHECK_S * NSEC_PER_SEC, NSEC_PER_SEC);
    dispatch_source_set_event_handler(timer, ^{ check(); });
    dispatch_activate(timer);

    xpc_connection_t listener = xpc_connection_create_mach_service(SERVICE, g_queue, XPC_CONNECTION_MACH_SERVICE_LISTENER);
    xpc_connection_set_event_handler(listener, ^(xpc_object_t event) {
        if (xpc_get_type(event) == XPC_TYPE_CONNECTION) accept_client((xpc_connection_t)event);
        else exit(1);
    });
    xpc_connection_activate(listener);
    dispatch_main();
}
