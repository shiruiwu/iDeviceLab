#include <sys/types.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include <unistd.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <signal.h>
#include <errno.h>

#define PORT 38491
#define EVENTS "/var/mobile/Library/Logs/JailbreakTestTweak/events.ndjson"
#define CONFIG "/var/mobile/Library/Preferences/com.idevelab.jailbreaktesttweak.plist"
#define REQUEST_CAP 4096
#define EVENT_CAP 2048
#define EVENT_LIMIT 10000

static char gEventRing[EVENT_LIMIT][EVENT_CAP];

static int write_all(int fd, const void *buffer, size_t length) {
    const char *cursor = (const char *)buffer;
    while (length > 0) {
        ssize_t written = write(fd, cursor, length);
        if (written < 0 && errno == EINTR) continue;
        if (written <= 0) return -1;
        cursor += written;
        length -= (size_t)written;
    }
    return 0;
}

static void reply(int fd, int code, const char *status, const char *body) {
    char header[512];
    size_t bodyLength = strlen(body);
    int headerLength = snprintf(header, sizeof(header),
        "HTTP/1.1 %d %s\r\nContent-Type: application/json; charset=utf-8\r\n"
        "Content-Length: %zu\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n",
        code, status, bodyLength);
    if (headerLength > 0) write_all(fd, header, (size_t)headerLength);
    write_all(fd, body, bodyLength);
}

static int read_request(int fd, char *buffer, size_t capacity) {
    size_t used = 0, expectedBody = 0, bodyStart = 0;
    int headersRead = 0;
    while (used + 1 < capacity) {
        ssize_t received = read(fd, buffer + used, capacity - used - 1);
        if (received < 0 && errno == EINTR) continue;
        if (received <= 0) break;
        used += (size_t)received;
        buffer[used] = '\0';
        if (!headersRead) {
            char *separator = strstr(buffer, "\r\n\r\n");
            if (separator) {
                headersRead = 1;
                bodyStart = (size_t)(separator - buffer) + 4;
                char *lengthHeader = strstr(buffer, "Content-Length:");
                if (lengthHeader) expectedBody = (size_t)strtoul(lengthHeader + 15, NULL, 10);
            }
        }
        if (headersRead && used >= bodyStart + expectedBody) break;
    }
    buffer[used] = '\0';
    return (int)used;
}

static int request_body(char *request, char **body, size_t *length) {
    char *separator = strstr(request, "\r\n\r\n");
    char *header = strstr(request, "Content-Length:");
    if (!separator || !header) return -1;
    unsigned long parsed = strtoul(header + 15, NULL, 10);
    if (parsed < 2 || parsed >= EVENT_CAP) return -1;
    char *start = separator + 4;
    size_t available = strlen(start);
    if (available < parsed) return -1;
    *body = start;
    *length = (size_t)parsed;
    return 0;
}

static int config_enabled(void) {
    FILE *file = fopen(CONFIG, "r");
    if (!file) return 0;
    char buffer[2048] = {0};
    (void)fread(buffer, 1, sizeof(buffer) - 1, file);
    fclose(file);
    return strstr(buffer, "<true/>") != NULL;
}

static int write_config(int enabled) {
    FILE *file = fopen(CONFIG, "w");
    if (!file) return -1;
    const char *contents = enabled
        ? "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<plist version=\"1.0\"><dict><key>enabled</key><true/></dict></plist>\n"
        : "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<plist version=\"1.0\"><dict><key>enabled</key><false/></dict></plist>\n";
    int result = fputs(contents, file);
    int closeResult = fclose(file);
    if (result < 0 || closeResult != 0) return -1;
    chmod(CONFIG, 0600);
    return 0;
}

static int requested_enabled(const char *request) {
    const char *key = strstr(request, "\"enabled\"");
    if (!key) return -1;
    const char *colon = strchr(key, ':');
    if (!colon) return -1;
    colon++;
    while (*colon == ' ' || *colon == '\t' || *colon == '\r' || *colon == '\n') colon++;
    if (strncmp(colon, "true", 4) == 0) return 1;
    if (strncmp(colon, "false", 5) == 0) return 0;
    return -1;
}

static int append_event(char *request) {
    char *body = NULL;
    size_t length = 0;
    if (request_body(request, &body, &length) != 0) return -1;
    if (body[0] != '{' || body[length - 1] != '}' || memchr(body, '\0', length)) return -1;

    int file = open(EVENTS, O_WRONLY | O_APPEND | O_CREAT, 0600);
    if (file < 0) return -1;
    int result = write_all(file, body, length);
    if (result == 0) result = write_all(file, "\n", 1);
    struct stat info;
    int oversized = fstat(file, &info) == 0 && info.st_size > (off_t)(EVENT_CAP * (EVENT_LIMIT + 50));
    close(file);
    if (oversized) {
        /* The next report read compacts to the most recent EVENT_LIMIT entries. */
    }
    return result;
}

static size_t load_events(void) {
    memset(gEventRing, 0, sizeof(gEventRing));
    FILE *file = fopen(EVENTS, "r");
    if (!file) return 0;
    char line[EVENT_CAP];
    size_t total = 0;
    while (fgets(line, sizeof(line), file)) {
        size_t length = strcspn(line, "\r\n");
        line[length] = '\0';
        if (length < 2 || line[0] != '{' || line[length - 1] != '}') continue;
        strncpy(gEventRing[total % EVENT_LIMIT], line, EVENT_CAP - 1);
        gEventRing[total % EVENT_LIMIT][EVENT_CAP - 1] = '\0';
        total++;
    }
    fclose(file);
    return total;
}

static void compact_events(size_t total) {
    if (total <= EVENT_LIMIT) return;
    char temporary[sizeof(EVENTS) + 8];
    snprintf(temporary, sizeof(temporary), "%s.tmp", EVENTS);
    FILE *file = fopen(temporary, "w");
    if (!file) return;
    size_t start = total - EVENT_LIMIT;
    for (size_t i = start; i < total; i++) {
        fprintf(file, "%s\n", gEventRing[i % EVENT_LIMIT]);
    }
    if (fclose(file) == 0) {
        rename(temporary, EVENTS);
        chmod(EVENTS, 0600);
    } else {
        unlink(temporary);
    }
}

static void send_report(int client) {
    size_t total = load_events();
    size_t start = total > EVENT_LIMIT ? total - EVENT_LIMIT : 0;
    size_t reportCapacity = 1024 + (total - start) * EVENT_CAP;
    char *body = (char *)calloc(1, reportCapacity);
    if (!body) {
        reply(client, 500, "Error", "{\"error\":\"out_of_memory\"}");
        return;
    }
    const char *mode = config_enabled() ? "test-hooks-enabled" : "observe-only";
    size_t used = (size_t)snprintf(body, reportCapacity,
        "{\"bundleID\":\"com.kuaishou.nebula\",\"mode\":\"%s\",\"events\":[", mode);
    for (size_t i = start; i < total && used < reportCapacity - 8; i++) {
        int written = snprintf(body + used, reportCapacity - used, "%s%s",
            i == start ? "" : ",", gEventRing[i % EVENT_LIMIT]);
        if (written < 0 || (size_t)written >= reportCapacity - used) break;
        used += (size_t)written;
    }
    snprintf(body + used, reportCapacity - used, "]}");
    reply(client, 200, "OK", body);
    free(body);
    compact_events(total);
}

static void handle_client(int client) {
    char request[REQUEST_CAP] = {0};
    if (read_request(client, request, sizeof(request)) <= 0) {
        reply(client, 400, "Bad Request", "{\"error\":\"empty_request\"}");
        return;
    }
    if (strncmp(request, "GET /report ", 12) == 0) {
        send_report(client);
    } else if (strncmp(request, "GET /mode ", 10) == 0) {
        reply(client, 200, "OK", config_enabled() ? "{\"enabled\":true}" : "{\"enabled\":false}");
    } else if (strncmp(request, "POST /event ", 12) == 0) {
        if (append_event(request) == 0) reply(client, 202, "Accepted", "{\"ok\":true}");
        else reply(client, 400, "Bad Request", "{\"error\":\"invalid_event\"}");
    } else if (strncmp(request, "POST /clear ", 12) == 0) {
        unlink(EVENTS);
        reply(client, 200, "OK", "{\"ok\":true}");
    } else if (strncmp(request, "POST /mode ", 11) == 0) {
        int enabled = requested_enabled(request);
        if (enabled < 0 || write_config(enabled) != 0) {
            reply(client, 400, "Bad Request", "{\"error\":\"invalid_mode_request\"}");
        } else {
            reply(client, 200, "OK", enabled ? "{\"ok\":true,\"enabled\":true}" : "{\"ok\":true,\"enabled\":false}");
        }
    } else {
        reply(client, 404, "Not Found", "{\"error\":\"not_found\"}");
    }
}

int main(void) {
    signal(SIGPIPE, SIG_IGN);
    int server = socket(AF_INET, SOCK_STREAM, 0);
    if (server < 0) {
        fprintf(stderr, "jbt-reportd: socket failed: %s\n", strerror(errno));
        return 1;
    }
    int reuse = 1;
    setsockopt(server, SOL_SOCKET, SO_REUSEADDR, &reuse, sizeof(reuse));
    struct sockaddr_in address;
    memset(&address, 0, sizeof(address));
    address.sin_family = AF_INET;
    address.sin_port = htons(PORT);
    address.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    if (bind(server, (struct sockaddr *)&address, sizeof(address)) != 0) {
        fprintf(stderr, "jbt-reportd: bind 127.0.0.1:%d failed: %s\n", PORT, strerror(errno));
        close(server);
        return 2;
    }
    if (listen(server, 16) != 0) {
        fprintf(stderr, "jbt-reportd: listen failed: %s\n", strerror(errno));
        close(server);
        return 3;
    }
    fprintf(stderr, "jbt-reportd: listening on 127.0.0.1:%d\n", PORT);
    for (;;) {
        int client = accept(server, NULL, NULL);
        if (client < 0) {
            if (errno == EINTR) continue;
            continue;
        }
        handle_client(client);
        close(client);
    }
    return 0;
}
