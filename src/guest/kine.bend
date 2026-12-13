import Base

# Plan.store runs Kine only with the SQLite endpoint. The etcd profile
# starts its own etcd. Only specialize the exact v1.36.6 ARM64 input.
def Kine.input() -> String:
  "948e988426883994f3f4602e9c1b1a7afe7acdf49a56325c56a1baf10c0e0a58"

def Kine.commit() -> String:
  "c56253a9ac18635d00239f7d760dbcdce6bdc9bb"

def Kine.source_hash() -> String:
  "1c2f3050fd6b42d5a96af5906a8803f4885e05271bb065b001767a7c568f744c"

def Kine.output(+zig: String) -> String:
  Bool.pick(String, String.eq(zig, "0.14.1"),
    "78c30f43453d1b1575747bb4ef2e3a745453ffa416bade9703967be9f6cce1ac",
    Bool.pick(String, String.eq(zig, "0.17.1"),
      "426a146e9f54d55689927c6c1a54a0d050c469fc52fadf0960d32f866b183bb5", ""))

# Replace only the list of blank imports in pkg/endpoint/init.go.
def Kine.registration() -> String:
  "package endpoint\n\nimport _ \"github.com/k3s-io/kine/pkg/drivers/sqlite\"\n"

def Kine.flags() -> String:
  +x = String.append(" -X ", "github.com/k3s-io/kine/pkg/version.")
  "-s -w" ++ x ++ "GitCommit=c56253a" ++ x ++ "Version=v0.14.16.vcluster.4 -linkmode=external -extldflags=-static"

def Kine.build(env: +List<String>, src: String, exe: String) -> +List<String>:
  List.append(&2, String, env, ["GOOS=linux", "GOARCH=arm64", "CGO_ENABLED=1",
    "CC=zig cc -target aarch64-linux-musl", "CGO_CFLAGS=-DSQLITE_USE_ALLOCA=1 -Os -g0", "CGO_LDFLAGS=-Os -g0",
    "go", "-C", src, "build", "-p", "1", "-mod=readonly", "-buildvcs=false", "-trimpath",
    "-ldflags=" ++ Kine.flags(), "-o", exe, "."])

# Kine starts two progress goroutines per stream. Watch requests and
# creation are serialized by Watch's receive loop. Wrap the pinned
# launch lines so the first relevant request starts each loop once.
# Both loops retain the stream context and upstream scheduling.
def Kine.watch_hash() -> String:
  "9ee25d373c903ff0ecdf417dbf9ad63ac2440ff00865b368a17e8bb61fb7477f"

def Kine.watch_line(+line: String) -> String:
  +s = String.trim(line)
  Bool.pick(String, String.ends_with(s, ", w.ProgressIfSynced, false)"),
    "\t// vk8s starts Kine progress timers on first use.\n\tperiodic := sync.OnceFunc(func() { " ++ s ++ " })",
  Bool.pick(String, String.ends_with(s, ", w.ProgressAll, false)"),
    "\tbroadcast := sync.OnceFunc(func() { " ++ s ++ " })",
  Bool.pick(String, String.eq(s, "w.Create(ws.Context(), cr)"),
    "\t\t\tif cr.ProgressNotify { periodic() }\n" ++ line,
  Bool.pick(String, String.eq(s, "w.Progress(ws.Context())"),
    "\t\t\tbroadcast()\n" ++ line, line))))

def Kine.watch_lines(lines: +List<String>) -> +List<String>:
  match lines:
    case Nil{}:
      []
    case Con{h, t}:
      Con{Kine.watch_line(h), Kine.watch_lines(t)}

def Kine.watch(body: String) -> String:
  String.join(Kine.watch_lines(String.lines(body)), "\n")
