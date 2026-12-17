// Process supervision for vk8s as PID 1: start a program in its own
// session with its output appended to a log, and reap every exited child
// (orphans reparented to PID 1 included).
// Programs are started here, never with Base's Process.run, whose waitpid
// on its own child would race this reaper.

#include <spawn.h>
#include <sys/wait.h>
#include <signal.h>
#include <fcntl.h>
#include <string.h>

extern char** environ;

static char** proc_argv(Env e, Term prog, Term xs, u32* argc, int* bad) {
  u64 len = 0;
  u32 cap = 8;
  char** argv = io_mem(calloc(cap, sizeof(char*)));
  argv[0] = io_cstr(e, prog, &len);
  if (io_nul(argv[0], len)) *bad = 1;
  *argc = 1;
  while (term_aux(xs) == CID(Con)) {
    Term pair[2];
    spare_free(e, cls_fit(2), ctr_take(e, xs, 2, pair));
    char* a = io_cstr(e, pair[0], &len);
    if (io_nul(a, len)) *bad = 1;
    if (*argc + 1 >= cap) { cap *= 2; argv = io_mem(realloc(argv, cap * sizeof(char*))); }
    argv[(*argc)++] = a;
    xs = pair[1];
  }
  argv[*argc] = NULL;
  return argv;
}

// The words NAME=VALUE of a list, NULL-terminated; *bad when one has a
// NUL, no "=" or an empty name.
static __attribute__((unused)) char** proc_words(Env e, Term xs, u32* n, int* bad) {
  u64 len = 0;
  u32 cap = 8;
  char** ws = io_mem(calloc(cap, sizeof(char*)));
  *n = 0;
  while (term_aux(xs) == CID(Con)) {
    Term pair[2];
    spare_free(e, cls_fit(2), ctr_take(e, xs, 2, pair));
    char* a = io_cstr(e, pair[0], &len);
    if (io_nul(a, len) || strchr(a, '=') == NULL || a[0] == '=') *bad = 1;
    if (*n + 1 >= cap) { cap *= 2; ws = io_mem(realloc(ws, cap * sizeof(char*))); }
    ws[(*n)++] = a;
    xs = pair[1];
  }
  ws[*n] = NULL;
  return ws;
}

// The child's environment: the words, then every variable of this
// process that no word names (what `env WORD... PROG` gives PROG). The
// array is malloc'ed; its strings are the words' and environ's.
static __attribute__((unused)) char** proc_envp(char** words, u32 n) {
  u32 m = 0;
  while (environ[m] != NULL) m++;
  char** envp = io_mem(calloc((size_t)n + m + 1, sizeof(char*)));
  u32 k = 0;
  for (u32 i = 0; i < n; i++) envp[k++] = words[i];
  for (u32 j = 0; j < m; j++) {
    int named = 0;
    for (u32 i = 0; i < n && !named; i++) {
      size_t l = (size_t)(strchr(words[i], '=') - words[i]) + 1;
      named = strncmp(environ[j], words[i], l) == 0;
    }
    if (!named) envp[k++] = environ[j];
  }
  envp[k] = NULL;
  return envp;
}

#ifdef __linux__
#include <pthread.h>
#include <sched.h>

// The child inherits the calling thread's affinity. Use a short-lived
// thread so a failed spawn or affinity change cannot pin PID 1 or a later
// child. The parent joins before freeing the arguments and file actions.
typedef struct {
  pid_t* child;
  char** argv;
  char** envp;
#ifdef VK8S_MUSL_GUEST
  const char* log;
#else
  posix_spawn_file_actions_t* acts;
  posix_spawnattr_t* attr;
#endif
  int code;
} ProcPinned;

static int proc_launch(ProcPinned* p) {
#ifdef VK8S_MUSL_GUEST
  return vk_guest_spawn(p->child, p->argv, p->envp, p->log, NULL);
#else
  return posix_spawn(p->child, p->argv[0], p->acts, p->attr, p->argv, p->envp);
#endif
}

static void* proc_pinned(void* arg) {
  ProcPinned* p = arg;
  cpu_set_t set;
  CPU_ZERO(&set);
  CPU_SET(0, &set);
  if (sched_setaffinity(0, sizeof set, &set) != 0)
    perror("vk8s-init: could not pin service to CPU 0");
  p->code = proc_launch(p);
  return NULL;
}
#endif

// The spawn of Proc.start and Proc.start_env: envp NULL is this
// process's environment.
static Term proc_spawn(Env e, Term prog, Term args, Term logt, char** envp, int bad, int pin) {
  u32 argc = 0; u64 len = 0;
  char** argv = proc_argv(e, prog, args, &argc, &bad);
  char* log = io_cstr(e, logt, &len);
  int code = bad ? EINVAL : 0;
  pid_t child = -1;
#ifndef VK8S_MUSL_GUEST
  posix_spawn_file_actions_t acts;
  posix_spawnattr_t attr;
  int acts_ok = 0, attr_ok = 0;
  if (code == 0) { code = posix_spawn_file_actions_init(&acts); acts_ok = code == 0; }
  // Early in boot /dev is not mounted yet: then stdin stays the console.
  if (code == 0 && access("/dev/null", R_OK) == 0)
    code = posix_spawn_file_actions_addopen(&acts, 0, "/dev/null", O_RDONLY, 0);
  if (code == 0 && len > 0) {
    code = posix_spawn_file_actions_addopen(&acts, 1, log, O_WRONLY | O_CREAT | O_APPEND, 0644);
    if (code == 0) code = posix_spawn_file_actions_adddup2(&acts, 1, 2);
  }
#ifndef __APPLE__
  if (code == 0) code = posix_spawn_file_actions_addclosefrom_np(&acts, 3);
#endif
  if (code == 0) { code = posix_spawnattr_init(&attr); attr_ok = code == 0; }
  if (code == 0) {
    sigset_t def; sigemptyset(&def); sigaddset(&def, SIGPIPE);
    sigset_t none; sigemptyset(&none);
    short flags = POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK;
#ifdef POSIX_SPAWN_SETSID
    flags |= POSIX_SPAWN_SETSID;
#endif
    code = posix_spawnattr_setsigdefault(&attr, &def);
    if (code == 0) code = posix_spawnattr_setsigmask(&attr, &none);
    if (code == 0) code = posix_spawnattr_setflags(&attr, flags);
  }
#endif
  if (code == 0) {
    char** vars = envp != NULL ? envp : environ;
#ifdef __linux__
#ifdef VK8S_MUSL_GUEST
    ProcPinned p = {&child, argv, vars, len ? log : NULL, 0};
#else
    ProcPinned p = {&child, argv, vars, &acts, &attr, 0};
#endif
    pthread_t thread;
    if (pin && getpid() == 1 && pthread_create(&thread, NULL, proc_pinned, &p) == 0) {
      pthread_join(thread, NULL);
      code = p.code;
    } else {
      code = proc_launch(&p);
    }
#else
    code = posix_spawn(&child, argv[0], &acts, &attr, argv, vars);
#endif
  }
#ifndef VK8S_MUSL_GUEST
  if (attr_ok) posix_spawnattr_destroy(&attr);
  if (acts_ok) posix_spawn_file_actions_destroy(&acts);
#endif
  for (u32 i = 0; i < argc; i++) free(argv[i]);
  free(argv); free(log);
  return code != 0 ? io_fail(e, code, NULL) : io_done(e, (Term)(u32)child);
}

// Proc.start(prog, args, log): log "" keeps the console.
Term proc_start_run(Env e, Term* f, IoWork* w) {
  return proc_spawn(e, f[0], f[1], f[2], NULL, 0, 0);
}

// Proc.start_env(prog, args, env, log, pin): Proc.start with the words
// NAME=VALUE of env in the child's environment, each in place of an
// inherited variable of that name (no `busybox env` in between).
#ifdef CID(Proc.start_env)
Term proc_start_env_run(Env e, Term* f, IoWork* w) {
  u32 n = 0; int bad = 0;
  char** words = proc_words(e, f[2], &n, &bad);
  char** envp = proc_envp(words, n);
  Term r = proc_spawn(e, f[0], f[1], f[3], envp, bad, (u32)f[4]);
  for (u32 i = 0; i < n; i++) free(words[i]);
  free(words); free(envp);
  return r;
}
#endif

// Proc.reap(): every exited child as (pid, status); status is the exit code,
// or 128 + the signal.
Term proc_reap_run(Env e, Term* f, IoWork* w) {
  Term list = term_pak(CID(Nil), 0);
  for (;;) {
    int st = 0;
    pid_t p = waitpid(-1, &st, WNOHANG);
    if (p <= 0) break;
    u32 code = WIFEXITED(st) ? (u32)WEXITSTATUS(st) : WIFSIGNALED(st) ? 128 + (u32)WTERMSIG(st) : 1;
    list = io_node(e, CID(Con), io_tup(e, (Term)(u32)p, (Term)code), list);
  }
  return list;
}

static void __attribute__((constructor)) proc_use(void) {
  io_eff(CID(Proc.start), proc_start_run);
#ifdef CID(Proc.start_env)
  io_eff(CID(Proc.start_env), proc_start_env_run);
#endif
  io_eff(CID(Proc.reap), proc_reap_run);
}
