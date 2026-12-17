// Run on Linux with musl, e.g. musl-gcc -pthread tests/guest_spawn.c -o spawn && ./spawn
#define _GNU_SOURCE
#include "../host/effs/guest_spawn.h"
#undef NDEBUG
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int sentinel;
static char* executable;

static void success(pid_t pid) {
  int status;
  assert(waitpid(pid, &status, 0) == pid);
  assert(WIFEXITED(status) && WEXITSTATUS(status) == 0);
}

static void* commands(void* unused) {
  (void)unused;
  for (int i = 0; i < 16; ++i) {
    int pipes[3][2];
    for (int j = 0; j < 3; ++j) assert(pipe2(pipes[j], O_CLOEXEC) == 0);
    char* args[] = {strrchr(executable, '/') + 1, "command", NULL};
    int extra = open("/dev/null", O_RDONLY);
    assert(extra >= 3);
    pid_t pid;
    assert(!vk_guest_spawn(&pid, args, environ, NULL, pipes));
    assert(fcntl(extra, F_GETFD) == 0);
    close(extra);
    close(pipes[0][0]);
    close(pipes[1][1]);
    close(pipes[2][1]);
    assert(write(pipes[0][1], "I", 1) == 1);
    close(pipes[0][1]);
    success(pid);
    char c;
    assert(read(pipes[1][0], &c, 1) == 1 && c == 'O');
    assert(read(pipes[2][0], &c, 1) == 1 && c == 'E');
    close(pipes[1][0]);
    close(pipes[2][0]);
    assert(fcntl(sentinel, F_GETFD) == 0);
  }
  return NULL;
}

int main(int argc, char** argv) {
  sigset_t mask;
  if (argc > 1) {
    int service = !strcmp(argv[1], "service");
    assert((getsid(0) == getpid()) == service);
    assert(!sigprocmask(SIG_BLOCK, NULL, &mask));
    assert(sigismember(&mask, SIGUSR1) == !service);
    assert(signal(SIGPIPE, SIG_IGN) == SIG_DFL);
    for (int fd = 3; fd < 128; ++fd)
      assert(fcntl(fd, F_GETFD) == -1 && errno == EBADF);
    assert(fcntl(512, F_GETFD) == -1 && errno == EBADF);
    char c;
    if (service) {
      assert(!strcmp(getenv("VK_TEST"), "ok"));
      assert(read(0, &c, 1) == 0);
    } else {
      assert(read(0, &c, 1) == 1 && c == 'I');
    }
    assert(write(1, "O", 1) == 1 && write(2, "E", 1) == 1);
    return 0;
  }
  executable = realpath(argv[0], NULL);
  assert(executable);
  char* dir = strndup(executable, strrchr(executable, '/') - executable);
  assert(!setenv("PATH", *dir ? dir : "/", 1));
  free(dir);
  signal(SIGPIPE, SIG_IGN);
  sigemptyset(&mask);
  sigaddset(&mask, SIGUSR1);
  assert(!pthread_sigmask(SIG_BLOCK, &mask, NULL));
  sentinel = fcntl(0, F_DUPFD, 512);
  assert(sentinel == 512);
  char log[] = "/tmp/vk-spawn-XXXXXX";
  int fd = mkstemp(log);
  assert(fd >= 3);
  char* service[] = {executable, "service", NULL};
  char* env[] = {"VK_TEST=ok", NULL};
  pthread_t worker;
  assert(!pthread_create(&worker, NULL, commands, NULL));
  for (int i = 0; i < 16; ++i) {
    pid_t pid;
    assert(!vk_guest_spawn(&pid, service, env, log, NULL));
    success(pid);
    assert(fcntl(fd, F_GETFD) == 0 && fcntl(sentinel, F_GETFD) == 0);
  }
  assert(!pthread_join(worker, NULL));
  char result[33];
  assert(read(fd, result, sizeof result) == 32);
  assert(!memcmp(result, "OEOEOEOEOEOEOEOEOEOEOEOEOEOEOEOE", 32));
  pid_t pid = -1;
  char* missing[] = {"/no/such/file", NULL};
  assert(vk_guest_spawn(&pid, missing, env, NULL, NULL) == ENOENT);
  assert(vk_guest_spawn(&pid, service, env, "/", NULL) == EISDIR);
  assert(pid == -1 && waitpid(-1, NULL, WNOHANG) == -1 && errno == ECHILD);
  assert(!pthread_sigmask(SIG_BLOCK, NULL, &mask) && sigismember(&mask, SIGUSR1));
  assert(signal(SIGPIPE, SIG_DFL) == SIG_IGN);
  close(fd);
  close(sentinel);
  // A launch with all standard streams closed must still report errors.
  pid = fork();
  assert(pid >= 0);
  if (!pid) {
    close(0);
    close(1);
    close(2);
    pid_t sub;
    if (vk_guest_spawn(&sub, missing, env, log, NULL) != ENOENT) _exit(1);
    if (vk_guest_spawn(&sub, service, env, log, NULL)) _exit(2);
    success(sub);
    _exit(0);
  }
  success(pid);
  unlink(log);
  free(executable);
  puts("PASS guest spawn");
}
