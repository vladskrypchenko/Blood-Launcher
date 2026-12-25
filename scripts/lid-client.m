// Test client for scripts/test-lid.sh: lid-client SECONDS UNTIL_OFFSET. Starts a session, holds it, prints what it hears.
#include "../src/power.h"
#import <Foundation/Foundation.h>
#include <xpc/xpc.h>

int main(int argc, char **argv) {
    if (argc < 3) return 1;
    setlinebuf(stdout);
    xpc_connection_t link = xpc_connection_create_mach_service(LID_SERVICE ".test", dispatch_get_main_queue(), 0);
    xpc_connection_set_event_handler(link, ^(xpc_object_t event) {
        if (xpc_get_type(event) == XPC_TYPE_DICTIONARY) printf("ended=%lld\n", xpc_dictionary_get_int64(event, "ended"));
        else printf("lost\n");
    });
    xpc_connection_activate(link);
    long offset = atol(argv[2]);
    xpc_object_t message = xpc_dictionary_create_empty();
    xpc_dictionary_set_int64(message, "until", offset ? time(NULL) + offset : 0);
    xpc_connection_send_message_with_reply(link, message, dispatch_get_main_queue(), ^(xpc_object_t reply) {
        if (xpc_get_type(reply) == XPC_TYPE_DICTIONARY) printf("status=%lld\n", xpc_dictionary_get_int64(reply, "status"));
        else printf("refused\n");
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(atof(argv[1]) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ exit(0); });
    dispatch_main();
}
