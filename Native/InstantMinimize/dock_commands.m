// Serves Zonogy's commands from inside Dock. Dock's window-server connection is the only one allowed to
// change another application's window sub-level, which keeps floating windows above tiled windows (see
// "Floating windows above tiled windows" in SPECIFICATION.md); the animation change (payload.m) is
// turned on and off here too.
//
// A Unix socket in the user's temporary folder, owner-only; one command per connection, one line each:
//   ping                  -> pong <version>   (COMMAND_PROTOCOL_VERSION)
//   sub <window> <level>  -> ok <error>   (SLSSetWindowSubLevel; level 0 or -20, the only two Zonogy uses)
//   instant <0|1>         -> ok <status>  (1 zeroes minimize and restore durations, 0 restores them;
//                                          status as in status.h)
//
// Built by scripts/build-instant-minimize.sh, not by swift build (see README.md in this folder).
#import <Foundation/Foundation.h>
#include <dlfcn.h>
#include <errno.h>
#include <os/log.h>
#include <pthread.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <unistd.h>
#include "status.h"

typedef int (*MainConnectionFunction)(void);
typedef int32_t (*SetSubLevelFunction)(int cid, uint32_t wid, int level);

static MainConnectionFunction main_connection;
static SetSubLevelFunction set_sub_level;
static int server_socket = -1;
static os_log_t command_log;

/// The sub-level that keeps tiled windows below others (DockCommandSocket.belowSubLevel in Zonogy).
#define LOWER_SUB_LEVEL (-20)
/// Raised with every change to the commands, so Zonogy can tell a server it can use from one kept
/// from an earlier version (DockCommandSocket.protocolVersion in Zonogy).
#define COMMAND_PROTOCOL_VERSION 2

static void handle_connection(int connection) {
    // A client that gives up waiting must neither kill Dock (SIGPIPE) nor stall the server.
    int on = 1;
    setsockopt(connection, SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof(on));
    struct timeval timeout = {.tv_sec = 1};
    setsockopt(connection, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout));
    setsockopt(connection, SOL_SOCKET, SO_SNDTIMEO, &timeout, sizeof(timeout));

    char request[128] = {0};
    ssize_t length = read(connection, request, sizeof(request) - 1);
    if (length <= 0) return;
    request[strcspn(request, "\r\n")] = 0;

    char command[16] = {0};
    unsigned int wid = 0;
    int value = 0;
    char reply[64];
    sscanf(request, "%15s", command);
    if (!strcmp(command, "ping")) {
        snprintf(reply, sizeof(reply), "pong %d\n", COMMAND_PROTOCOL_VERSION);
    } else if (!strcmp(command, "sub") && sscanf(request, "%*s %u %d", &wid, &value) == 2
               && (value == 0 || value == LOWER_SUB_LEVEL)) {
        snprintf(reply, sizeof(reply), "ok %d\n", set_sub_level(main_connection(), wid, value));
    } else if (!strcmp(command, "instant") && sscanf(request, "%*s %d", &value) == 1
               && (value == 0 || value == 1)) {
        snprintf(reply, sizeof(reply), "ok %d\n", instantmini_set_instant(value));
    } else {
        snprintf(reply, sizeof(reply), "error\n");
        os_log_error(command_log, "Unknown command: %{public}s", request);
    }
    write(connection, reply, strlen(reply));
}

static void *serve(void *unused) {
    (void)unused;
    for (;;) {
        int connection = accept(server_socket, NULL, NULL);
        if (connection < 0) {
            usleep(100000); // Never spin on a persistent error.
            continue;
        }
        handle_connection(connection);
        close(connection);
    }
    return NULL;
}

// For the payload's verification: Zonogy makes every change through this server.
int dock_commands_serving(void) {
    return server_socket >= 0;
}

__attribute__((constructor))
static void start_command_server(void) {
    command_log = os_log_create("com.dsemeas.zonogy", "DockCommands");
    void *skylight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY);
    main_connection = (MainConnectionFunction)dlsym(skylight, "SLSMainConnectionID");
    set_sub_level = (SetSubLevelFunction)dlsym(skylight, "SLSSetWindowSubLevel");
    char directory[PATH_MAX] = {0};
    if (!main_connection || !set_sub_level || !confstr(_CS_DARWIN_USER_TEMP_DIR, directory, sizeof(directory))) {
        os_log_error(command_log, "Window-layer functions unavailable; no commands served");
        return;
    }

    struct sockaddr_un address = {.sun_family = AF_UNIX};
    snprintf(address.sun_path, sizeof(address.sun_path), "%s/com.dsemeas.zonogy.dock", directory);
    unlink(address.sun_path);
    int listening = socket(AF_UNIX, SOCK_STREAM, 0);
    if (listening < 0 || bind(listening, (struct sockaddr *)&address, sizeof(address)) != 0
        || chmod(address.sun_path, 0600) != 0 || listen(listening, 16) != 0) {
        os_log_error(command_log, "Command socket failed: %{public}s", strerror(errno));
        if (listening >= 0) close(listening);
        return;
    }
    server_socket = listening;
    pthread_t thread;
    if (pthread_create(&thread, NULL, serve, NULL) != 0) {
        os_log_error(command_log, "Command thread failed");
        server_socket = -1;
        close(listening);
        unlink(address.sun_path);
        return;
    }
    pthread_detach(thread);
    os_log(command_log, "Serving Zonogy's commands in Dock (pid %d)", getpid());
}
