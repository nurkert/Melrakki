// SPDX-License-Identifier: AGPL-3.0-or-later
// For tool/test_player.sh on a Mac: loaded into the test app, it reports each
// file that the app or a library of the system opens for writing or writes to,
// each port, and each address that it connects to. Looking at the open files from time to time is not enough:
// AVFoundation's temporary files live for a few milliseconds. Not seen are
// files that another process writes.
#include <arpa/inet.h>
#include <fcntl.h>
#include <stdarg.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/uio.h>
#include <unistd.h>

#define REPLACE(name)                                                  \
  __attribute__((used, section("__DATA,__interpose"))) static struct { \
    const void *with, *what;                                           \
  } entry_##name = {(const void *)my_##name, (const void *)name};

// Without a buffer or a lock, because it runs inside everything.
static void say(const char *what, const char *name) {
  char line[1200];
  int length = snprintf(line, sizeof line, "\nTRACE %s %s\n", what, name);
  if (length > (int)sizeof line) length = sizeof line;
  struct iovec piece = {line, length};
  writev(STDERR_FILENO, &piece, 1);
}

static void say_file(int file) {
  struct stat info;
  char path[1024];
  if (file > STDERR_FILENO && fstat(file, &info) == 0 && S_ISREG(info.st_mode) &&
      fcntl(file, F_GETPATH, path) == 0) {
    say("file", path);
  }
}

static int my_open(const char *path, int flags, ...) {
  va_list rest;
  va_start(rest, flags);
  int mode = va_arg(rest, int);
  va_end(rest);
  int file = open(path, flags, mode);
  if (flags & O_ACCMODE) say_file(file);
  return file;
}
REPLACE(open)

static int my_openat(int folder, const char *path, int flags, ...) {
  va_list rest;
  va_start(rest, flags);
  int mode = va_arg(rest, int);
  va_end(rest);
  int file = openat(folder, path, flags, mode);
  if (flags & O_ACCMODE) say_file(file);
  return file;
}
REPLACE(openat)

static FILE *my_fopen(const char *path, const char *mode) {
  FILE *file = fopen(path, mode);
  if (file && strpbrk(mode, "wa+")) say_file(fileno(file));
  return file;
}
REPLACE(fopen)

static int my_mkstemp(char *path) {
  int file = mkstemp(path);
  say_file(file);
  return file;
}
REPLACE(mkstemp)

static int my_mkstemps(char *path, int suffix) {
  int file = mkstemps(path, suffix);
  say_file(file);
  return file;
}
REPLACE(mkstemps)

static int my_mkostemp(char *path, int flags) {
  int file = mkostemp(path, flags);
  say_file(file);
  return file;
}
REPLACE(mkostemp)

static ssize_t my_write(int file, const void *bytes, size_t count) {
  say_file(file);
  return write(file, bytes, count);
}
REPLACE(write)

static ssize_t my_pwrite(int file, const void *bytes, size_t count, off_t at) {
  say_file(file);
  return pwrite(file, bytes, count, at);
}
REPLACE(pwrite)

static ssize_t my_writev(int file, const struct iovec *pieces, int count) {
  say_file(file);
  return writev(file, pieces, count);
}
REPLACE(writev)

static void *my_mmap(void *at, size_t size, int rights, int flags, int file, off_t from) {
  if (rights & PROT_WRITE && flags & MAP_SHARED) say_file(file);
  return mmap(at, size, rights, flags, file, from);
}
REPLACE(mmap)

static void say_address(const char *what, const struct sockaddr *address) {
  char host[INET6_ADDRSTRLEN] = "?", all[INET6_ADDRSTRLEN + 8];
  int port;
  if (address && address->sa_family == AF_INET) {
    const struct sockaddr_in *four = (const struct sockaddr_in *)address;
    inet_ntop(AF_INET, &four->sin_addr, host, sizeof host);
    port = ntohs(four->sin_port);
  } else if (address && address->sa_family == AF_INET6) {
    const struct sockaddr_in6 *six = (const struct sockaddr_in6 *)address;
    inet_ntop(AF_INET6, &six->sin6_addr, host, sizeof host);
    port = ntohs(six->sin6_port);
  } else {
    return;
  }
  snprintf(all, sizeof all, "%s:%d", host, port);
  say(what, all);
}

static int my_bind(int socket, const struct sockaddr *address, socklen_t size) {
  say_address("port", address);
  return bind(socket, address, size);
}
REPLACE(bind)

static int my_connect(int socket, const struct sockaddr *address, socklen_t size) {
  say_address("connection", address);
  return connect(socket, address, size);
}
REPLACE(connect)

static int my_connectx(int socket, const sa_endpoints_t *ends, sae_associd_t association,
                       unsigned int flags, const struct iovec *pieces, unsigned int count,
                       size_t *sent, sae_connid_t *id) {
  if (ends) say_address("connection", ends->sae_dstaddr);
  return connectx(socket, ends, association, flags, pieces, count, sent, id);
}
REPLACE(connectx)
