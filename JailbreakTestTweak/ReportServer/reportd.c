#include <sys/types.h>
#include <sys/socket.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include <unistd.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <signal.h>

#define PORT 38491
#define REPORT "/var/mobile/Library/Logs/JailbreakTestTweak/report.json"
static void reply(int fd, int code, const char *status, const char *body) {
    char head[256];
    size_t n = strlen(body);
    int h = snprintf(head, sizeof(head),
        "HTTP/1.1 %d %s\r\nContent-Type: application/json\r\nContent-Length: %zu\r\nConnection: close\r\nAccess-Control-Allow-Origin: *\r\n\r\n",
        code, status, n);
    write(fd, head, (size_t)h); write(fd, body, n);
}
int main(void) {
    signal(SIGPIPE, SIG_IGN);
    int server = socket(AF_INET, SOCK_STREAM, 0);
    if (server < 0) return 1;
    int yes = 1; setsockopt(server, SOL_SOCKET, SO_REUSEADDR, &yes, sizeof(yes));
    struct sockaddr_in addr = {0};
    addr.sin_family = AF_INET; addr.sin_port = htons(PORT); addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    if (bind(server, (struct sockaddr *)&addr, sizeof(addr)) || listen(server, 8)) return 2;
    for (;;) {
        int client = accept(server, NULL, NULL); if (client < 0) continue;
        char req[2048] = {0}; ssize_t got = read(client, req, sizeof(req)-1);
        if (got <= 0) { close(client); continue; }
        if (!strncmp(req, "GET /report ", 12)) {
            int f = open(REPORT, O_RDONLY);
            if (f < 0) reply(client, 200, "OK", "{\"bundleID\":\"com.kuaishou.nebula\",\"mode\":\"waiting\",\"events\":[]}");
            else {
                char buf[1048576]; ssize_t n = read(f, buf, sizeof(buf)-1); close(f);
                if (n < 0) reply(client, 500, "Error", "{\"error\":\"read_failed\"}");
                else { buf[n] = 0; reply(client, 200, "OK", buf); }
            }
        } else if (!strncmp(req, "POST /clear ", 12)) {
            unlink(REPORT); reply(client, 200, "OK", "{\"ok\":true}");
        } else reply(client, 404, "Not Found", "{\"error\":\"not_found\"}");
        close(client);
    }
    return 0;
}
