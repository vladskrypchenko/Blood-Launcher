#include "power.h"
#include <IOKit/IOKitLib.h>
#include <IOKit/ps/IOPSKeys.h>
#include <IOKit/ps/IOPowerSources.h>

static bool is(CFDictionaryRef source, const char *key, const char *value) {
    CFStringRef name = CFStringCreateWithCString(NULL, key, kCFStringEncodingUTF8);
    CFStringRef wanted = CFStringCreateWithCString(NULL, value, kCFStringEncodingUTF8);
    CFTypeRef found = CFDictionaryGetValue(source, name);
    bool same = found && CFEqual(found, wanted);
    CFRelease(name);
    CFRelease(wanted);
    return same;
}

/// Charge in percent while discharging, or 100 on power and on a Mac without a battery.
uint64_t power_battery(void) {
    int charge = 100;
    CFTypeRef info = IOPSCopyPowerSourcesInfo();
    CFArrayRef sources = info ? IOPSCopyPowerSourcesList(info) : NULL;
    for (CFIndex i = 0; sources && i < CFArrayGetCount(sources); i++) {
        CFDictionaryRef source = IOPSGetPowerSourceDescription(info, CFArrayGetValueAtIndex(sources, i));
        if (!source || !is(source, kIOPSTypeKey, kIOPSInternalBatteryType)) continue;
        if (!is(source, kIOPSPowerSourceStateKey, kIOPSBatteryPowerValue)) continue;
        CFNumberRef number = CFDictionaryGetValue(source, CFSTR(kIOPSCurrentCapacityKey));
        if (number) CFNumberGetValue(number, kCFNumberIntType, &charge);
    }
    if (sources) CFRelease(sources);
    if (info) CFRelease(info);
    return charge < 0 ? 0 : (uint64_t)charge;
}

bool power_has_lid(void) {
    io_service_t root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"));
    CFTypeRef state = root ? IORegistryEntryCreateCFProperty(root, CFSTR("AppleClamshellState"), NULL, 0) : NULL;
    if (root) IOObjectRelease(root);
    if (state) CFRelease(state);
    return state != NULL;
}
