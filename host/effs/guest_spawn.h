// Linux musl guest only. musl has no spawn closefrom action. Fork with
// signals blocked so all descriptor changes affect only the child's table.
// The guest kernel supports close_range even before /proc is mounted.
#pragma once
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <signal.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <unistd.h>

static void vk_exec_error(int fd) {
  int error = errno;
  while (write(fd, &error, sizeof error) < 0 && errno == EINTR) {}
  _exit(127);
}

static void vk_redirect(int report, int target, const char* path, int flags) {
  int fd = open(path, flags, 0644);
  if (fd < 0) vk_exec_error(report);
  if (fd != target) {
    if (dup2(fd, target) < 0) vk_exec_error(report);
    close(fd);
  }
}

// pipes selects Base Process.run (PATH lookup, inherited mask and session).
// Proc.start instead passes a literal executable, environment and optional log.
static int vk_guest_spawn(pid_t* child, char** argv, char** envp,
                          const char* log, int pipes[3][2]) {
  int channel[2];
  if (pipe2(channel, O_CLOEXEC) < 0) return errno;
  int report = channel[1];
  if (report < 3) {
    report = fcntl(channel[1], F_DUPFD_CLOEXEC, 3);
    int error = errno;
    close(channel[1]);
    if (report < 0) {
      close(channel[0]);
      return error;
    }
  }

  int null_in = !pipes && access("/dev/null", R_OK) == 0;
  sigset_t all, mask;
  sigfillset(&all);
  int code = pthread_sigmask(SIG_BLOCK, &all, &mask);
  if (code) {
    close(channel[0]);
    close(report);
    return code;
  }
  pid_t pid = _Fork();
  if (pid == 0) {
    close(channel[0]);
    // Clear caught handlers before unblocking. Preserve ignored dispositions
    // except SIGPIPE, which both Bend launch paths explicitly reset.
    struct sigaction def = {.sa_handler = SIG_DFL};
    sigemptyset(&def.sa_mask);
    for (int i = 1; i < NSIG; ++i) {
      struct sigaction old;
      if (i == SIGKILL || i == SIGSTOP) continue;
      if (sigaction(i, NULL, &old) < 0) {
        if (errno == EINVAL) continue; // musl internal signals
        vk_exec_error(report);
      }
      if ((i == SIGPIPE || (old.sa_handler != SIG_IGN && old.sa_handler != SIG_DFL))
          && sigaction(i, &def, NULL) < 0) vk_exec_error(report);
    }
    if (pipes) {
      if (dup2(pipes[0][0], 0) < 0 || dup2(pipes[1][1], 1) < 0 ||
          dup2(pipes[2][1], 2) < 0) vk_exec_error(report);
    } else {
      if (setsid() < 0) vk_exec_error(report);
      sigemptyset(&mask);
      if (null_in) vk_redirect(report, 0, "/dev/null", O_RDONLY);
      if (log) {
        vk_redirect(report, 1, log, O_WRONLY | O_CREAT | O_APPEND);
        if (dup2(1, 2) < 0) vk_exec_error(report);
      }
    }
    // Only the status pipe remains above stderr, and exec closes it.
    if (report != 3) {
      if (dup3(report, 3, O_CLOEXEC) < 0) vk_exec_error(report);
      report = 3;
    }
    if (syscall(SYS_close_range, 4U, ~0U, 0U) < 0 ||
        sigprocmask(SIG_SETMASK, &mask, NULL) < 0) vk_exec_error(report);
    if (pipes) execvp(argv[0], argv); // musl searches PATH on the stack
    else execve(argv[0], argv, envp);
    vk_exec_error(report);
  }
  code = pid < 0 ? errno : 0;
  pthread_sigmask(SIG_SETMASK, &mask, NULL);
  close(report);
  if (pid > 0) {
    // EOF means exec succeeded. A child setup failure returns its errno
    // synchronously and never hands a zombie to the supervisor.
    ssize_t n;
    do n = read(channel[0], &code, sizeof code); while (n < 0 && errno == EINTR);
    if (n == 0) {
      *child = pid;
    } else {
      if (n != sizeof code) {
        code = n < 0 ? errno : EIO;
        kill(pid, SIGKILL);
      }
      while (waitpid(pid, NULL, 0) < 0 && errno == EINTR) {}
    }
  }
  close(channel[0]);
  return code;
}
