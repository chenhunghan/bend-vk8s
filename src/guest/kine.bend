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
    "669956889ed21f8c3e426e019ecbb16edaf2adf5566af26cd43ed5bc51ea5020",
    Bool.pick(String, String.eq(zig, "0.17.1"),
      "e66c22711b68c32fe7ee2efd96fa6725a55ced59fb0f889ee234abb1999b0190", ""))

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

# Verified source slices for the SQLite watch path. Refuse a different
# file before using any of the one-based line ranges below.
def Kine.broadcaster_hash() -> String:
  "fa66c0d3cf9aa3a9e075aad9efdef937f0b1c13587ac932f716dd73926ded81a"

def Kine.sqllog_hash() -> String:
  "e0c03d06ca90467606aca414d8e1dc5b225d3f60e6ec859dc82ed1fa4fd07bdf"

# Apply replacements from the end of the file toward the beginning.
def Kine.splice(+lines: +List<String>, first: Nat, last: Nat, body: String) -> +List<String>:
  before after = List.take(&2, String, lines, Nat.sub(first, 1n)) List.drop(&2, String, lines, last)
  List.append(&2, String, before, Con{body, after})

# Match while serializing the broadcast. The only callback is Kine's
# pure key filter. Never block on a consumer while holding the lock.
# The SQL path had two 100-batch queues and one batch in the forwarder.
def Kine.watch_buffer() -> U32:
  201

def Kine.broadcaster(body: String) -> String:
  deliver = Kine.splice(String.lines(body), 68n, 70n,
    "\t\tfor sub, filter := range b.subs {\n"
    ++ "\t\t\tbatch := item\n"
    ++ "\t\t\tif filter != nil {\n"
    ++ "\t\t\t\tvar ok bool\n"
    ++ "\t\t\t\tbatch, ok = filter(item)\n"
    ++ "\t\t\t\tif !ok { continue }\n"
    ++ "\t\t\t}\n"
    ++ "\t\t\tselect {\n\t\t\tcase sub <- batch:")
  subscribe = Kine.splice(deliver, 28n, 36n,
    "\tcapacity := 100\n"
    ++ "\tif filter != nil { capacity = " ++ U32.show(Kine.watch_buffer()) ++ " }\n"
    ++ "\tsub := make(chan server.Events, capacity)\n"
    ++ "\tif b.subs == nil { b.subs = make(map[chan server.Events]eventFilter) }\n"
    ++ "\tb.subs[sub] = filter\n"
    ++ "\tcontext.AfterFunc(ctx, func() { b.unsub(sub, true) })")
  wrapper = Kine.splice(subscribe, 19n, 19n,
    "\treturn b.SubscribeFiltered(ctx, connect, nil)\n}\n\n"
    ++ "type eventFilter func(server.Events) (server.Events, bool)\n\n"
    ++ "func (b *Broadcaster) SubscribeFiltered(ctx context.Context, connect ConnectFunc, filter eventFilter) (<-chan server.Events, error) {\n"
    ++ "\tb.Lock()")
  String.join(Kine.splice(wrapper, 15n, 15n, "\tsubs map[chan server.Events]eventFilter"), "\n")

# Reuse SQLLog's exact predicate, including the trailing slash rule.
# Allocate only for the matching events, keeping each subscriber's
# result slice independent of the source and of other subscribers.
def Kine.sqllog(body: String) -> String:
  lazy = Kine.splice(String.lines(body), 441n, 441n, "\tvar filteredEventList server.Events")
  direct = Kine.splice(lazy, 419n, 437n,
    "\tcheckPrefix := strings.HasSuffix(prefix, \"/\")\n"
    ++ "\tvalues, err := s.broadcaster.SubscribeFiltered(ctx, s.startWatch, func(batch server.Events) (server.Events, bool) {\n"
    ++ "\t\treturn filter(batch, checkPrefix, prefix)\n\t})\n"
    ++ "\tif err != nil { return nil }\n"
    ++ "\treturn values")
  String.join(direct, "\n")
