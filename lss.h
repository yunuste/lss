#ifndef LSS_H
#define LSS_H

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
#include <sys/wait.h>
#include <netinet/in.h>
#include <arpa/inet.h>

// Android / POSIX Uyumluluğu
#if defined(__ANDROID__)
#include <pty.h>
#elif defined(__FreeBSD__) || defined(__OpenBSD__) || defined(__NetBSD__) || defined(__APPLE__)
#include <libutil.h>
#else
#include <pty.h>
#endif

// Sabitler
#define LSS_VERSION "0.6.1"
#define DEFAULT_PORT 5000
#define BUFFER_SIZE 16384
#define MAX_PACKET_SIZE (1024 * 1024)

// Paket Tipleri
#define AUTH      1
#define AUTH_OK   2
#define AUTH_FAIL 3
#define DATA      4
#define RESIZE    5

// Yapılar (Structures)
typedef struct {
    int client_fd;
    int master_fd;
    volatile int running;
} ServerContext;

// Fonksiyon Prototipleri

// Parola Yönetimi
void get_password_file_path(char *path, size_t size);
char* load_password(void);
void save_password(const char *password);
char* server_password(void);
void change_password(void);

// Paket İşlemleri
int send_exact(int fd, const void *buf, size_t len);
int recv_exact(int fd, void *buf, size_t len);
int send_packet(int sock, uint8_t type, const void *data, uint32_t len);
int recv_packet(int sock, uint8_t *type, void **data_out, uint32_t *len_out);

// PTY ve Terminal İşlemleri
void set_pty_size(int fd, uint16_t rows, uint16_t cols);
void get_terminal_size(uint16_t *rows, uint16_t *cols);
void send_resize(int sock);
void restore_terminal(void);
void sigchld_handler(int sig);
void sigwinch_handler(int sig);

// Sunucu & İstemci
void* client_reader_thread(void *arg);
void handle_client(int client, const char *password, struct sockaddr_in *addr);
void run_server(int port);
void run_client(const char *server_ip, int port);

// Yardımcılar
void print_version(void);
void usage(void);

#endif // LSS_H
