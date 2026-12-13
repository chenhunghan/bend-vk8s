// One notification, parked on Bend's descriptor loop. Watch the parent
// because the marker usually doesn't exist and may be renamed into place.
#include <fcntl.h>
#include <unistd.h>
#include <sys/stat.h>
#ifdef __APPLE__
#include <sys/event.h>
#elif defined(__linux__)
#include <sys/inotify.h>
#endif

#ifdef CID(PathEvent.wait)
static void path_event_close(IoWork* w) {
  int dir = (int)w->hand;
  if (dir >= 0) close(dir);
  close((int)w->word);
}

static Term path_event_finish(Env e, IoWork* w) {
  path_event_close(w);
  return io_done(e, term_pak(CID(Unit), 0));
}

static Term path_event_wait(Env e, Term* f, IoWork* w) {
  u64 len;
  char* path = io_cstr(e, f[0], &len);
  char* slash = strrchr(path, '/');
  if (slash) *slash = 0;
  const char* parent = !slash ? "." : slash == path ? "/" : path;
  int dir = -1, fd = -1, err = ENOSYS;
#ifdef __APPLE__
  dir = open(parent, O_EVTONLY | O_CLOEXEC);
  if (dir >= 0 && (fd = kqueue()) >= 0) {
    struct kevent ev;
    EV_SET(&ev, dir, EVFILT_VNODE, EV_ADD | EV_ONESHOT,
           NOTE_WRITE | NOTE_DELETE | NOTE_RENAME | NOTE_REVOKE, 0, NULL);
    if (fcntl(fd, F_SETFD, FD_CLOEXEC) >= 0 &&
        kevent(fd, &ev, 1, NULL, 0, NULL) == 0) goto armed;
  }
  err = errno;
#elif defined(__linux__)
  fd = inotify_init1(IN_NONBLOCK | IN_CLOEXEC);
  if (fd >= 0 && inotify_add_watch(fd, parent, IN_CREATE | IN_MOVED_TO |
                                  IN_DELETE_SELF | IN_MOVE_SELF) >= 0) goto armed;
  err = errno;
#endif
  free(path);
  if (dir >= 0) close(dir);
  if (fd >= 0) close(fd);
  return io_fail(e, err, NULL);

armed:
  if (slash) *slash = '/';
  // Close the registration race. Bend checks the marker after every
  // wake, including unrelated changes and the periodic safety timeout.
  struct stat st;
  int rc = lstat(path, &st);
  err = errno;
  free(path);
  w->word = (u32)fd;
  w->hand = dir;
  if (rc == 0) return path_event_finish(e, w);
  if (err != ENOENT) {
    path_event_close(w);
    return io_fail(e, err, NULL);
  }
  return io_wait_on(w, fd, POLLIN, io_until((u32)f[1]), path_event_finish);
}

static void __attribute__((constructor)) path_event_use(void) {
  io_eff(CID(PathEvent.wait), path_event_wait);
}
#endif
