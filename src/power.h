// Power facts shared by the app and its root helper.
#include <stdbool.h>
#include <stdint.h>

// The helper's Mach service, and its code signing identifier.
#define LID_SERVICE "dev.blouncher.lid"
#define APP_IDENTIFIER "dev.blouncher.app"

// Messages to the helper: "until" is Unix seconds, 0 for no limit. The reply's "status" is one of LID_*.
// When the helper ends the session itself, it sends "ended", also one of these.
enum { LID_OK = 0, LID_TAKEN = 1, LID_FAILED = 2, LID_TIME = 3, LID_BATTERY = 4, LID_HEAT = 5 };

uint64_t power_battery(void);
bool power_has_lid(void);
