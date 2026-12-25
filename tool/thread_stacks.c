// SPDX-License-Identifier: AGPL-3.0-or-later
// Loaded into the test app on Linux by tool/test_player.sh: after SIGUSR2 every
// thread writes where it stands to the error output. A debugger cannot do it,
// because strace already looks into the app and takes it along when it ends.
#define _GNU_SOURCE
#include <dirent.h>
#include <errno.h>
#include <execinfo.h>
#include <semaphore.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/prctl.h>
#include <sys/syscall.h>
#include <time.h>
#include <unistd.h>

static sem_t written;

// In the thread that is asked. Names and places only, never what is in memory.
static void write_stack(int signal) {
  (void)signal;
  char name[17] = "", line[64];
  void *places[64];
  prctl(PR_GET_NAME, name);
  int length = snprintf(line, sizeof line, "Thread %ld %s\n", syscall(SYS_gettid), name);
  if (write(STDERR_FILENO, line, (size_t)length) < 0) return;
  // The first two are this function and the signal.
  int count = backtrace(places, 64);
  if (count > 2) backtrace_symbols_fd(places + 2, count - 2, STDERR_FILENO);
  sem_post(&written);
}

static void ask_every_thread(int signal) {
  (void)signal;
  DIR *threads = opendir("/proc/self/task");
  if (!threads) return;
  for (struct dirent *entry; (entry = readdir(threads));) {
    long thread = atol(entry->d_name);
    if (thread <= 0) continue;
    if (thread == syscall(SYS_gettid)) {
      write_stack(0);
      sem_trywait(&written);
      continue;
    }
    if (syscall(SYS_tgkill, getpid(), thread, SIGRTMAX - 1)) continue;
    // One after the other. The threads of the graphics take no signals.
    struct timespec until;
    clock_gettime(CLOCK_REALTIME, &until);
    until.tv_nsec += 100000000;
    if (until.tv_nsec >= 1000000000) {
      until.tv_nsec -= 1000000000;
      until.tv_sec++;
    }
    int answer;
    while ((answer = sem_timedwait(&written, &until)) && errno == EINTR) {}
    if (answer) {
      char line[64];
      int length = snprintf(line, sizeof line, "Thread %ld takes no signals\n", thread);
      if (write(STDERR_FILENO, line, (size_t)length) < 0) break;
    }
  }
  closedir(threads);
  static const char end[] = "End of the threads\n";
  if (write(STDERR_FILENO, end, sizeof end - 1) < 0) return;
}

__attribute__((constructor)) static void prepare(void) {
  // The first call loads a library, which a signal must not do.
  void *place[1];
  backtrace(place, 1);
  sem_init(&written, 0, 0);
  struct sigaction action;
  memset(&action, 0, sizeof action);
  action.sa_flags = SA_RESTART;
  action.sa_handler = write_stack;
  sigaction(SIGRTMAX - 1, &action, NULL);
  action.sa_handler = ask_every_thread;
  sigaction(SIGUSR2, &action, NULL);
}
