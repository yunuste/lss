#!/usr/bin/env bash

set -e

echo "[+] LSS (Lightweight Shell Share) Kurulumu Başlatılıyor..."

# 1. Derleyici Kontrolü
COMPILER=""
if command -v gcc >/dev/null 2>&1; then
    COMPILER="gcc"
elif command -v clang >/dev/null 2>&1; then
    COMPILER="clang"
else
    echo "[-] Hata: Sistemde gcc veya clang derleyicisi bulunamadı."
    echo "    Lütfen önce bir C derleyicisi yükleyin (Örn: apt install build-essential veya pkg install clang)."
    exit 1
fi

# 2. Kurulum Dizini ve Bayrakların Tespiti (Termux vs Standart Linux)
LDFLAGS="-lpthread"

if [ -n "$TERMUX_VERSION" ] || [ -d "/data/data/com.termux" ]; then
    INSTALL_DIR="$PREFIX/bin"
    echo "[+] Termux ortamı tespit edildi. Hedef dizin: $INSTALL_DIR"
else
    INSTALL_DIR="/usr/local/bin"
    echo "[+] Linux ortamı tespit edildi. Hedef dizin: $INSTALL_DIR"
    
    # Standart Linux ortamında libutil kontrolü
    if [ -f /usr/lib/libutil.so ] || [ -f /usr/lib/x86_64-linux-gnu/libutil.so ] || [ -f /usr/lib/aarch64-linux-gnu/libutil.so ]; then
        LDFLAGS="$LDFLAGS -lutil"
    fi
fi

# 3. Geçici Dizin Oluşturma
TMP_DIR=$(mktemp -d)
trap 'rm -rf "$TMP_DIR"' EXIT

SOURCE_FILE="$TMP_DIR/lss.c"
OUTPUT_BIN="$TMP_DIR/lss"

echo "[+] C kaynak kodu oluşturuluyor..."

# 4. lss.c Kodunun Yazılması
cat << 'EOF' > "$SOURCE_FILE"
#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <errno.h>
#include <signal.h>
#include <termios.h>
#include <fcntl.h>
#include <pwd.h>
#include <pthread.h>
#include <sys/types.h>
#include <sys/socket.h>
#include <sys/ioctl.h>
#include <sys/stat.h>
#include <sys/select.h>
#include <netinet/in.h>
#include <arpa/inet.h>

#if defined(__ANDROID__)
#include <pty.h>
#elif defined(__FreeBSD__) || defined(__OpenBSD__) || defined(__NetBSD__) || defined(__APPLE__)
#include <libutil.h>
#else
#include <pty.h>
#endif

#define PORT 5000
#define BUFFER_SIZE 16384
#define MAX_PACKET_SIZE (1024 * 1024)

#define AUTH      1
#define AUTH_OK   2
#define AUTH_FAIL 3
#define DATA      4
#define RESIZE    5

static struct termios g_old_termios;
static int g_in_raw_mode = 0;
static int g_client_sock = -1;

void get_password_file_path(char *path, size_t size) {
    const char *home = getenv("HOME");
    if (!home) {
        struct passwd *pw = getpwuid(getuid());
        if (pw) {
            home = pw->pw_dir;
        } else {
            home = ".";
        }
    }
    snprintf(path, size, "%s/.lss_password", home);
}

char* load_password(void) {
    char path[1024];
    get_password_file_path(path, sizeof(path));

    FILE *f = fopen(path, "r");
    if (!f) return NULL;

    char buffer[256];
    if (fgets(buffer, sizeof(buffer), f) == NULL) {
        fclose(f);
        return NULL;
    }
    fclose(f);

    buffer[strcspn(buffer, "\r\n")] = 0;
    if (strlen(buffer) == 0) return NULL;

    return strdup(buffer);
}

void save_password(const char *password) {
    char path[1024];
    get_password_file_path(path, sizeof(path));

    FILE *f = fopen(path, "w");
    if (!f) {
        perror("[-] Parola dosyası yazılamadı");
        return;
    }
    fprintf(f, "%s\n", password);
    fclose(f);

    chmod(path, 0600);
}

char* server_password(void) {
    char *password = load_password();
    if (password != NULL) return password;

    printf("\nLSS server password is not configured.\n\n");

    while (1) {
        char *pass1 = getpass("Create password: ");
        if (!pass1 || strlen(pass1) == 0) {
            printf("Password cannot be empty.\n");
            continue;
        }
        char pass1_copy[256];
        strncpy(pass1_copy, pass1, sizeof(pass1_copy));

        char *pass2 = getpass("Confirm password: ");
        if (!pass2 || strcmp(pass1_copy, pass2) != 0) {
            printf("Passwords do not match.\n");
            continue;
        }

        save_password(pass1_copy);
        printf("Password saved.\n\n");
        return strdup(pass1_copy);
    }
}

int send_exact(int fd, const void *buf, size_t len) {
    size_t total = 0;
    const char *ptr = (const char*)buf;
    while (total < len) {
        ssize_t n = write(fd, ptr + total, len - total);
        if (n <= 0) {
            if (n < 0 && errno == EINTR) continue;
            return -1;
        }
        total += n;
    }
    return 0;
}

int recv_exact(int fd, void *buf, size_t len) {
    size_t total = 0;
    char *ptr = (char*)buf;
    while (total < len) {
        ssize_t n = read(fd, ptr + total, len - total);
        if (n <= 0) {
            if (n < 0 && errno == EINTR) continue;
            return -1;
        }
        total += n;
    }
    return 0;
}

int send_packet(int sock, uint8_t type, const void *data, uint32_t len) {
    uint8_t header[5];
    header[0] = type;
    uint32_t net_len = htonl(len);
    memcpy(header + 1, &net_len, 4);

    if (send_exact(sock, header, 5) < 0) return -1;
    if (len > 0 && data != NULL) {
        if (send_exact(sock, data, len) < 0) return -1;
    }
    return 0;
}

int recv_packet(int sock, uint8_t *type, void **data_out, uint32_t *len_out) {
    uint8_t header[5];
    if (recv_exact(sock, header, 5) < 0) return -1;

    *type = header[0];
    uint32_t net_len;
    memcpy(&net_len, header + 1, 4);
    uint32_t len = ntohl(net_len);

    if (len > MAX_PACKET_SIZE) {
        fprintf(stderr, "[-] Packet too large: %u\n", len);
        return -1;
    }

    void *data = NULL;
    if (len > 0) {
        data = malloc(len + 1);
        if (!data) return -1;
        if (recv_exact(sock, data, len) < 0) {
            free(data);
            return -1;
        }
        ((char*)data)[len] = '\0';
    }

    *data_out = data;
    *len_out = len;
    return 0;
}

void set_pty_size(int fd, uint16_t rows, uint16_t cols) {
    struct winsize ws;
    memset(&ws, 0, sizeof(ws));
    ws.ws_row = rows;
    ws.ws_col = cols;
    ioctl(fd, TIOCSWINSZ, &ws);
}

typedef struct {
    int client_fd;
    int master_fd;
    volatile int running;
} ServerContext;

void* client_reader_thread(void *arg) {
    ServerContext *ctx = (ServerContext*)arg;

    struct timeval tv;
    tv.tv_sec = 0;
    tv.tv_usec = 500000;
    setsockopt(ctx->client_fd, SOL_SOCKET, SO_RCVTIMEO, (const char*)&tv, sizeof(tv));

    while (ctx->running) {
        uint8_t type;
        void *data = NULL;
        uint32_t len = 0;

        if (recv_packet(ctx->client_fd, &type, &data, &len) < 0) {
            if (errno == EAGAIN || errno == EWOULDBLOCK) {
                continue;
            }
            break;
        }

        if (type == DATA) {
            if (len > 0) {
                write(ctx->master_fd, data, len);
            }
        } else if (type == RESIZE) {
            if (len == 4) {
                uint16_t rows, cols;
                memcpy(&rows, data, 2);
                memcpy(&cols, (char*)data + 2, 2);
                rows = ntohs(rows);
                cols = ntohs(cols);
                set_pty_size(ctx->master_fd, rows, cols);
            }
        }
        if (data) free(data);
    }

    ctx->running = 0;
    return NULL;
}

void handle_client(int client, const char *password, struct sockaddr_in *addr) {
    char ip_str[INET_ADDRSTRLEN];
    inet_ntop(AF_INET, &(addr->sin_addr), ip_str, INET_ADDRSTRLEN);

    struct timeval tv;
    tv.tv_sec = 15;
    tv.tv_usec = 0;
    setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, (const char*)&tv, sizeof(tv));

    uint8_t type;
    void *data = NULL;
    uint32_t len = 0;

    if (recv_packet(client, &type, &data, &len) < 0 || type != AUTH) {
        if (data) free(data);
        return;
    }

    if (strcmp((char*)data, password) != 0) {
        send_packet(client, AUTH_FAIL, "Wrong password", 14);
        printf("[-] Wrong password from %s\n", ip_str);
        free(data);
        return;
    }
    free(data);

    send_packet(client, AUTH_OK, "LSS authentication OK", 21);
    printf("[+] Authenticated: %s\n", ip_str);

    int master_fd;
    pid_t pid = forkpty(&master_fd, NULL, NULL, NULL);

    if (pid < 0) {
        perror("[-] forkpty failed");
        return;
    }

    if (pid == 0) {
        const char *shell = getenv("SHELL");
        if (!shell) shell = "/bin/sh";
        execlp(shell, shell, "-i", (char*)NULL);
        exit(1);
    }

    ServerContext ctx;
    ctx.client_fd = client;
    ctx.master_fd = master_fd;
    ctx.running = 1;

    pthread_t thread;
    pthread_create(&thread, NULL, client_reader_thread, &ctx);

    char buf[BUFFER_SIZE];
    fd_set readfds;

    while (ctx.running) {
        FD_ZERO(&readfds);
        FD_SET(master_fd, &readfds);

        struct timeval timeout;
        timeout.tv_sec = 0;
        timeout.tv_usec = 500000;

        int ret = select(master_fd + 1, &readfds, NULL, NULL, &timeout);
        if (ret > 0 && FD_ISSET(master_fd, &readfds)) {
            ssize_t n = read(master_fd, buf, sizeof(buf));
            if (n <= 0) break;

            if (send_packet(client, DATA, buf, n) < 0) {
                break;
            }
        }
    }

    ctx.running = 0;
    pthread_join(thread, NULL);

    close(master_fd);
    printf("[-] Session closed: %s\n", ip_str);
}

void run_server(void) {
    char *password = server_password();

    int server_socket = socket(AF_INET, SOCK_STREAM, 0);
    if (server_socket < 0) {
        perror("[-] Socket creation failed");
        free(password);
        return;
    }

    int opt = 1;
    setsockopt(server_socket, SOL_SOCKET, SO_REUSEADDR, &opt, sizeof(opt));

    struct sockaddr_in address;
    address.sin_family = AF_INET;
    address.sin_addr.s_addr = INADDR_ANY;
    address.sin_port = htons(PORT);

    if (bind(server_socket, (struct sockaddr*)&address, sizeof(address)) < 0) {
        perror("[-] Bind failed");
        close(server_socket);
        free(password);
        return;
    }

    if (listen(server_socket, 5) < 0) {
        perror("[-] Listen failed");
        close(server_socket);
        free(password);
        return;
    }

    printf("\n==============================\n");
    printf("          LSS v0.5 (C)\n");
    printf("     Lightweight Shell Share\n");
    printf("==============================\n\n");
    printf("Listening on port %d...\n\n", PORT);

    while (1) {
        struct sockaddr_in client_addr;
        socklen_t addrlen = sizeof(client_addr);
        int client_sock = accept(server_socket, (struct sockaddr*)&client_addr, &addrlen);

        if (client_sock < 0) {
            break;
        }

        char ip_str[INET_ADDRSTRLEN];
        inet_ntop(AF_INET, &(client_addr.sin_addr), ip_str, INET_ADDRSTRLEN);
        printf("[+] Connection from %s:%d\n", ip_str, ntohs(client_addr.sin_port));

        handle_client(client_sock, password, &client_addr);
        close(client_sock);
    }

    close(server_socket);
    free(password);
}

void get_terminal_size(uint16_t *rows, uint16_t *cols) {
    struct winsize ws;
    if (ioctl(STDOUT_FILENO, TIOCGWINSZ, &ws) == 0) {
        *rows = ws.ws_row;
        *cols = ws.ws_col;
    } else {
        *rows = 24;
        *cols = 80;
    }
}

void send_resize(int sock) {
    uint16_t rows, cols;
    get_terminal_size(&rows, &cols);

    uint16_t buf[2];
    buf[0] = htons(rows);
    buf[1] = htons(cols);

    send_packet(sock, RESIZE, buf, 4);
}

void sigwinch_handler(int sig) {
    (void)sig;
    if (g_client_sock != -1) {
        send_resize(g_client_sock);
    }
}

void restore_terminal(void) {
    if (g_in_raw_mode) {
        tcsetattr(STDIN_FILENO, TCSADRAIN, &g_old_termios);
        g_in_raw_mode = 0;
    }
}

void run_client(const char *server_ip) {
    char *password = load_password();
    int pass_allocated = 0;

    if (!password) {
        char *p = getpass("LSS Password: ");
        if (p) password = strdup(p);
        else password = strdup("");
        pass_allocated = 1;
    }

    int sock = socket(AF_INET, SOCK_STREAM, 0);
    if (sock < 0) {
        perror("[-] Socket creation failed");
        if (pass_allocated) free(password);
        return;
    }

    struct sockaddr_in serv_addr;
    serv_addr.sin_family = AF_INET;
    serv_addr.sin_port = htons(PORT);

    if (inet_pton(AF_INET, server_ip, &serv_addr.sin_addr) <= 0) {
        printf("[-] Invalid address / Address not supported\n");
        close(sock);
        if (pass_allocated) free(password);
        return;
    }

    printf("LSS: connecting to %s:%d...\n", server_ip, PORT);

    if (connect(sock, (struct sockaddr*)&serv_addr, sizeof(serv_addr)) < 0) {
        perror("[-] Connection failed");
        close(sock);
        if (pass_allocated) free(password);
        return;
    }

    if (send_packet(sock, AUTH, password, strlen(password)) < 0) {
        printf("[-] Failed to send auth.\n");
        close(sock);
        if (pass_allocated) free(password);
        return;
    }

    uint8_t type;
    void *data = NULL;
    uint32_t len = 0;

    if (recv_packet(sock, &type, &data, &len) < 0) {
        printf("[-] Server closed connection.\n");
        close(sock);
        if (pass_allocated) free(password);
        return;
    }

    if (type == AUTH_FAIL) {
        if (data) free(data);
        printf("[-] Wrong password.\n");

        char *new_pass = getpass("New password: ");
        char new_pass_copy[256];
        strncpy(new_pass_copy, new_pass ? new_pass : "", sizeof(new_pass_copy));

        close(sock);

        sock = socket(AF_INET, SOCK_STREAM, 0);
        if (connect(sock, (struct sockaddr*)&serv_addr, sizeof(serv_addr)) < 0) {
            perror("[-] Connection failed");
            if (pass_allocated) free(password);
            return;
        }

        send_packet(sock, AUTH, new_pass_copy, strlen(new_pass_copy));

        if (recv_packet(sock, &type, &data, &len) < 0 || type != AUTH_OK) {
            printf("[-] Authentication failed.\n");
            if (data) free(data);
            close(sock);
            if (pass_allocated) free(password);
            return;
        }

        save_password(new_pass_copy);
    } else if (type != AUTH_OK) {
        printf("[-] Authentication failed.\n");
        if (data) free(data);
        close(sock);
        if (pass_allocated) free(password);
        return;
    }

    if (data) free(data);
    printf("[+] Authenticated.\n[+] Starting shell...\n\n");

    tcgetattr(STDIN_FILENO, &g_old_termios);
    struct termios raw = g_old_termios;
    cfmakeraw(&raw);
    tcsetattr(STDIN_FILENO, TCSADRAIN, &raw);
    g_in_raw_mode = 1;
    atexit(restore_terminal);

    g_client_sock = sock;
    signal(SIGWINCH, sigwinch_handler);

    send_resize(sock);

    fd_set readfds;
    char buf[BUFFER_SIZE];
    int running = 1;

    while (running) {
        FD_ZERO(&readfds);
        FD_SET(STDIN_FILENO, &readfds);
        FD_SET(sock, &readfds);

        int max_fd = (sock > STDIN_FILENO) ? sock : STDIN_FILENO;

        if (select(max_fd + 1, &readfds, NULL, NULL, NULL) < 0) {
            if (errno == EINTR) continue;
            break;
        }

        if (FD_ISSET(STDIN_FILENO, &readfds)) {
            ssize_t n = read(STDIN_FILENO, buf, sizeof(buf));
            if (n <= 0) break;

            if (send_packet(sock, DATA, buf, n) < 0) break;

            if (memchr(buf, 0x04, n) != NULL) {
                break;
            }
        }

        if (FD_ISSET(sock, &readfds)) {
            if (recv_packet(sock, &type, &data, &len) < 0) break;

            if (type == DATA && len > 0) {
                write(STDOUT_FILENO, data, len);
            }
            if (data) free(data);
        }
    }

    restore_terminal();
    close(sock);
    g_client_sock = -1;
    if (pass_allocated) free(password);

    printf("\n\n[LSS] Disconnected.\n");
}

void change_password(void) {
    char *old_pass = load_password();

    if (!old_pass) {
        printf("No LSS password exists yet.\n");

        char *p1 = getpass("Create password: ");
        if (!p1 || strlen(p1) == 0) {
            printf("Password cannot be empty.\n");
            return;
        }
        char p1_copy[256];
        strncpy(p1_copy, p1, sizeof(p1_copy));

        char *p2 = getpass("Confirm password: ");
        if (!p2 || strcmp(p1_copy, p2) != 0) {
            printf("Passwords do not match.\n");
            return;
        }

        save_password(p1_copy);
        printf("Password created.\n");
        return;
    }

    char *current = getpass("Current password: ");
    if (!current || strcmp(current, old_pass) != 0) {
        printf("Wrong password.\n");
        free(old_pass);
        return;
    }
    free(old_pass);

    char *p1 = getpass("New password: ");
    if (!p1 || strlen(p1) == 0) {
        printf("Password cannot be empty.\n");
        return;
    }
    char p1_copy[256];
    strncpy(p1_copy, p1, sizeof(p1_copy));

    char *p2 = getpass("Confirm new password: ");
    if (!p2 || strcmp(p1_copy, p2) != 0) {
        printf("Passwords do not match.\n");
        return;
    }

    save_password(p1_copy);
    printf("Password changed.\n");
}

void usage(void) {
    printf("\nLSS - Lightweight Shell Share v0.5 (C Sürümü)\n\n"
           "Server:\n"
           "    lss server\n\n"
           "Connect:\n"
           "    lss c <IP>\n"
           "    lss connect <IP>\n\n"
           "Change local server password:\n"
           "    lss passwd\n\n"
           "Examples:\n"
           "    lss server\n"
           "    lss c 192.168.1.100\n"
           "    lss passwd\n\n");
}

int main(int argc, char *argv[]) {
    if (argc < 2) {
        usage();
        return 0;
    }

    if (strcmp(argv[1], "server") == 0) {
        run_server();
    } else if (strcmp(argv[1], "c") == 0 || strcmp(argv[1], "connect") == 0) {
        if (argc < 3) {
            printf("Usage: lss c <server-ip>\n");
            return 1;
        }
        run_client(argv[2]);
    } else if (strcmp(argv[1], "passwd") == 0) {
        change_password();
    } else {
        printf("Unknown command: %s\n", argv[1]);
        usage();
    }

    return 0;
}
EOF

# 5. Derleme
echo "[+] Kodu derlemek için $COMPILER çalıştırılıyor..."
$COMPILER -O2 "$SOURCE_FILE" -o "$OUTPUT_BIN" $LDFLAGS

# 6. Çalıştırılabilir Dosyayı Sistem PATH Dizini Altına Taşıma
echo "[+] Sistem komutu olarak yükleniyor..."

if [ -w "$INSTALL_DIR" ]; then
    mv "$OUTPUT_BIN" "$INSTALL_DIR/lss"
    chmod +x "$INSTALL_DIR/lss"
else
    echo "[!] $INSTALL_DIR dizinine yazma yetkisi gerekiyor (sudo istenebilir)..."
    sudo mv "$OUTPUT_BIN" "$INSTALL_DIR/lss"
    sudo chmod +x "$INSTALL_DIR/lss"
fi

echo "[+] Başarılı! LSS sistemi kuruldu."
echo "Artık terminalde 'lss' komutunu doğrudan kullanabilirsin."
