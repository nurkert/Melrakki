// SPDX-License-Identifier: AGPL-3.0-or-later
// For tool/test_player.sh on Linux: loaded into the test app, it pretends that
// the computer has 32 processors. Decoders take a thread, and with it memory
// for pictures, for each of them, and the machines that test have only a few.
#define _GNU_SOURCE
#include <dlfcn.h>
#include <sched.h>
#include <string.h>
#include <unistd.h>

enum { kProcessors = 32 };

long sysconf(int name) {
  if (name == _SC_NPROCESSORS_CONF || name == _SC_NPROCESSORS_ONLN) return kProcessors;
  return ((long (*)(int))dlsym(RTLD_NEXT, "sysconf"))(name);
}

int sched_getaffinity(pid_t process, size_t size, cpu_set_t *processors) {
  (void)process;
  memset(processors, 0, size);
  for (int i = 0; i < kProcessors; i++) CPU_SET_S(i, size, processors);
  return 0;
}
