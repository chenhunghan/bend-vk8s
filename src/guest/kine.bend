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
    "87cd31de3114c841c0548cfb387aea8355fbb1bdcf108468cdcd5dcc96a18bb8",
    Bool.pick(String, String.eq(zig, "0.17.1"),
      "d3dcbe0ad14b8ff8eae80b906847047bfc036862fca5dbcb96e88abac82bd03f", ""))

# Replace only the list of blank imports in pkg/endpoint/init.go.
def Kine.registration() -> String:
  "package endpoint\n\nimport _ \"github.com/k3s-io/kine/pkg/drivers/sqlite\"\n"

def Kine.flags() -> String:
  +x = String.append(" -X ", "github.com/k3s-io/kine/pkg/version.")
  "-s -w" ++ x ++ "GitCommit=c56253a" ++ x ++ "Version=v0.14.16.vcluster.4 -linkmode=external -extldflags=-static"

# The default 1000-page WAL occupies about 4 MiB on an idle node.
# Apply defaults to each SQLite connection, including pool replacements.
# Checkpoint after 128 pages and keep at most 640 KiB on log reuse.
# A transaction or a pinned reader can still grow the WAL as needed.
def Kine.cflags() -> String:
  "-DSQLITE_USE_ALLOCA=1 -DSQLITE_DEFAULT_WAL_AUTOCHECKPOINT=128 -DSQLITE_DEFAULT_JOURNAL_SIZE_LIMIT=655360 -Os -g0"

def Kine.build(env: +List<String>, src: String, exe: String) -> +List<String>:
  List.append(&2, String, env, ["GOOS=linux", "GOARCH=arm64", "CGO_ENABLED=1",
    "CC=zig cc -target aarch64-linux-musl", "CGO_CFLAGS=" ++ Kine.cflags(), "CGO_LDFLAGS=-Os -g0",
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

# The stock control-plane disk ships etcdctl 3.6.16. Link its public
# command entry point with Kine only for an exact pair of release inputs.
def Kine.ctl_input() -> String:
  "f5d3b165f488b0d3d22e5116764e80ffebe6fa3314d9d85c26b39be80764f087"

def Kine.ctl_output(+zig: String) -> String:
  Bool.pick(String, String.eq(zig, "0.14.1"),
    "ee4f00554c99e106529b82548d16a50805488e3e94c9bb00073e2a2b346a512d",
    Bool.pick(String, String.eq(zig, "0.17.1"),
      "bab2c0024fa93f97c89654c0ba5a96b74c04d298d7ff5bf74216c504c6776b59", ""))

def Kine.ctl_main_hash() -> String:
  "3b9adeb44093951c872e6c36a25920fbe4eeb4e9dd2f1d70bbb37301936548ab"

def Kine.ctl_main(body: String) -> String:
  dispatch = Kine.splice(String.lines(body), 13n, 12n,
    "\tif filepath.Base(os.Args[0]) == \"etcdctl\" { ctlv3.MustStart(); return }")
  String.join(Kine.splice(dispatch, 7n, 6n,
    "\t\"path/filepath\"\n\t\"go.etcd.io/etcd/etcdctl/v3/ctlv3\""), "\n")

def Kine.ctl_modules(env: +List<String>, src: String) -> +List<String>:
  List.append(&2, String, env, ["go", "-C", src, "mod", "edit",
    "-require=go.etcd.io/etcd/etcdctl/v3@v3.6.16", "-require=go.etcd.io/etcd/server/v3@v3.6.16"])

def Kine.ctl_resolve(env: +List<String>, src: String) -> +List<String>:
  List.append(&2, String, env, ["GOOS=linux", "GOARCH=arm64", "CGO_ENABLED=1",
    "go", "-C", src, "list", "-mod=mod", "-deps", "-buildvcs=false", "."])

def Kine.ctl_mod_hash() -> String:
  "82d28346ac6c92811b86a4ea8b9aafbc9eced5ee3621ed961cdbe493a3dc5940"

def Kine.ctl_sum_hash() -> String:
  "c8e56af36eef6ad88ffac79940d07901d8e92a66e348b3ccbac06dbd839e2506"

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

# The unique (name, prev_revision) index also covers binary name scans.
# Keep the NOCASE index for LIKE and index only compaction candidates.
# IF NOT EXISTS leaves all indexes of existing databases untouched.
def Kine.sqlite_hash() -> String:
  "ca68222400b0ff204d25e9129974f9159dd91c1885c9980e881a41b44326c68a"

def Kine.generic_hash() -> String:
  "77fdc017ad681672f587279f9f7f5dbcea0c48071fc1f0d4463299eb8db6a231"

def Kine.sqlite_queries() -> String:
  "\tdialect.SQLitePointQueries = make(map[string]string, 6)\n"
    ++ "\tfor _, query := range []string{dialect.GetCurrentSQL, dialect.GetCurrentValSQL,\n"
    ++ "\t\tdialect.ListRevisionStartSQL, dialect.ListRevisionStartValSQL,\n"
    ++ "\t\tdialect.GetRevisionAfterSQL, dialect.GetRevisionAfterValSQL} {\n"
    ++ "\t\tdialect.SQLitePointQueries[query] = strings.Replace(query, \"GROUP BY mkv.name\", \"GROUP BY +mkv.name\", 1)\n\t}"

# Prepare only the poll query and the two common point reads, once
# after schema setup. Bind keys and revisions on each use. Never retain
# user-selected limits or query results. DB.Close owns their lifetime.
def Kine.sqlite_reads() -> String:
  "\tpoint := dialect.SQLitePointQueries[dialect.GetCurrentValSQL]\n"
    ++ "\tpoll := strings.Replace(dialect.AfterOldValSQL, \"LIKE ?\", \"LIKE '%'\", 1)\n"
    ++ "\tif cfg.PollBatchSize > 0 { poll += fmt.Sprintf(\" LIMIT %d\", cfg.PollBatchSize) }\n"
    ++ "\tdialect.SQLitePoll, dialect.SQLitePollLimit = poll, cfg.PollBatchSize\n"
    ++ "\tdialect.SQLiteReads = make(map[string]*sql.Stmt, 3)\n"
    ++ "\tfor _, query := range []string{point, point + \" LIMIT 1\", poll} {\n"
    ++ "\t\tif stmt, err := dialect.DB.PrepareContext(ctx, query); err == nil {\n"
    ++ "\t\t\tdialect.SQLiteReads[query] = stmt\n\t\t}\n\t}"

def Kine.sqlite(body: String) -> String:
  enable = Kine.splice(String.lines(body), 145n, 145n, Kine.sqlite_queries() ++ "\n" ++ Kine.sqlite_reads())
  compact = Kine.splice(enable, 43n, 43n,
    "\t\t`CREATE INDEX IF NOT EXISTS kine_id_compact_rev_key_with_prev_revision_index ON kine(id, prev_revision) WHERE name != 'compact_rev_key' AND prev_revision != 0`,")
  String.join(Kine.splice(compact, 38n, 41n,
    "\t\t`CREATE INDEX IF NOT EXISTS vk8s_name_like ON kine (name COLLATE NOCASE)`,\n"
    ++ "\t\t`CREATE INDEX IF NOT EXISTS kine_id_deleted_index ON kine(id) WHERE deleted != 0`,"), "\n")

# Unary + leaves the group key's value and binary collation intact
# but prevents SQLite from preferring the ordered binary index for
# GROUP BY over a selective LIKE range. Keep scans for wildcard lists.
def Kine.point_lookup() -> String:
  "func (d *Generic) pointQuery(query, prefix string) string {\n"
    ++ "\tif strings.HasPrefix(prefix, \"/\") && !strings.ContainsAny(prefix, \"%_\") {\n"
    ++ "\t\tif point, ok := d.SQLitePointQueries[query]; ok { return point }\n\t}\n\treturn query\n}"

def Kine.generic(body: String) -> String:
  poll = Kine.splice(String.lines(body), 412n, 412n,
    "\tif prefix == \"%\" && limit == d.SQLitePollLimit && d.SQLitePoll != \"\" { return d.query(ctx, d.SQLitePoll, rev) }\n"
    ++ "\tsql := d.AfterOldValSQL")
  after = Kine.splice(poll, 373n, 373n, "\tsql = d.pointQuery(sql, prefix)\n\tif limit > 0 {")
  start = Kine.splice(after, 362n, 362n, "\t\tsql = d.pointQuery(sql, prefix)\n\t\tif limit > 0 {")
  current = Kine.splice(start, 348n, 348n, "\tsql = d.pointQuery(sql, prefix)\n\tif limit > 0 {")
  helper = Kine.splice(current, 340n, 340n, "\n" ++ Kine.point_lookup() ++ "\n")
  read = Kine.splice(helper, 268n, 268n,
    "\tif stmt := d.SQLiteReads[sql]; stmt != nil { return stmt.QueryContext(ctx, args...) }\n"
    ++ "\treturn d.DB.QueryContext(ctx, sql, args...)")
  # QueryRow holds its connection until Scan. Only count the destination
  # after scanning the source and finding legacy rows to migrate.
  defer_count = Kine.splice(read, 137n, 137n,
    "\tcountKine := d.queryRow(ctx, \"SELECT COUNT(*) FROM kine\")\n"
    ++ "\tif err := countKine.Scan(&count); err != nil || count != 0 {")
  migrate = Kine.splice(defer_count, 127n, 131n,
    "\tvar count int\n\tcountKV := d.queryRow(ctx, \"SELECT COUNT(*) FROM key_value\")")
  String.join(Kine.splice(migrate, 81n, 81n, "\tSQLitePointQueries map[string]string\n\tSQLiteReads map[string]*sql.Stmt\n"
    ++ "\tSQLitePoll string\n\tSQLitePollLimit int64"), "\n")

# Kubernetes v1.36.6 storagebackend/factory/etcd3.go. Only edit the
# resource client, endpoint checks and cleanup paths in newETCD3Storage.
def Kine.factory_hash() -> String:
  "411f42eea548b4e91a974b712cbdd98c89b2f7a00f4664e5d795770bb30ee2a7"

def Kine.factory_path() -> String:
  "/staging/src/k8s.io/apiserver/pkg/storage/storagebackend/factory/etcd3.go"

def Kine.factory_socket() -> String:
  "unix:///var/lib/vcluster/kine.sock"

def Kine.factory_adapter() -> String:
  "// Only the local, uncredentialed Kine endpoint with default tracing.\n"
    ++ "// Probes, the compactor and all other transports keep their own clients.\n"
    ++ "func vk8sLocal(c storagebackend.TransportConfig) bool {\n"
    ++ "\treturn len(c.ServerList) == 1 && c.ServerList[0] == \"" ++ Kine.factory_socket() ++ "\" &&\n"
    ++ "\t\tc.CertFile == \"\" && c.KeyFile == \"\" && c.TrustedCAFile == \"\" && c.EgressLookup == nil &&\n"
    ++ "\t\treflect.TypeOf(c.TracerProvider) == reflect.TypeOf(tracing.NewNoopTracerProvider())\n"
    ++ "}\n"
    ++ "\n"
    ++ "var vk8sConn struct {\n"
    ++ "\tsync.Mutex\n"
    ++ "\tclient *kubernetes.Client\n"
    ++ "\tusers  int\n"
    ++ "}\n"
    ++ "\n"
    ++ "func vk8sStorageClient(c storagebackend.TransportConfig) (*kubernetes.Client, *clientv3.Client, func(), error) {\n"
    ++ "\tif !vk8sLocal(c) {\n"
    ++ "\t\tclient, err := newETCD3Client(c)\n"
    ++ "\t\tif err != nil {\n"
    ++ "\t\t\treturn nil, nil, nil, err\n"
    ++ "\t\t}\n"
    ++ "\t\treturn client, client.Client, func() { _ = client.Close() }, nil\n"
    ++ "\t}\n"
    ++ "\n"
    ++ "\tvk8sConn.Lock()\n"
    ++ "\tdefer vk8sConn.Unlock()\n"
    ++ "\tif vk8sConn.client == nil {\n"
    ++ "\t\tclient, err := newETCD3Client(c)\n"
    ++ "\t\tif err != nil {\n"
    ++ "\t\t\treturn nil, nil, nil, err\n"
    ++ "\t\t}\n"
    ++ "\t\tvk8sConn.client = client\n"
    ++ "\t}\n"
    ++ "\tvk8sConn.users++\n"
    ++ "\tbase := vk8sConn.client.Client\n"
    ++ "\n"
    ++ "\t// The store decorates KV and owns its watch streams. Never copy a\n"
    ++ "\t// client mutex or let one resource's destruction cancel another.\n"
    ++ "\tview := clientv3.NewCtxClient(base.Ctx(), clientv3.WithZapLogger(base.GetLogger()))\n"
    ++ "\tview.KV = base.KV\n"
    ++ "\tview.Watcher = clientv3.NewWatcher(base)\n"
    ++ "\tview.Lease = clientv3.NewLease(base)\n"
    ++ "\tclient := &kubernetes.Client{Client: view}\n"
    ++ "\tclient.Kubernetes = client\n"
    ++ "\n"
    ++ "\trelease := sync.OnceFunc(func() {\n"
    ++ "\t\t_ = view.Close()\n"
    ++ "\t\tvk8sConn.Lock()\n"
    ++ "\t\tvk8sConn.users--\n"
    ++ "\t\tlast := vk8sConn.users == 0\n"
    ++ "\t\tif last {\n"
    ++ "\t\t\tvk8sConn.client = nil\n"
    ++ "\t\t}\n"
    ++ "\t\tvk8sConn.Unlock()\n"
    ++ "\t\tif last {\n"
    ++ "\t\t\t_ = base.Close()\n"
    ++ "\t\t}\n"
    ++ "\t})\n"
    ++ "\treturn client, base, release, nil\n"
    ++ "}\n"

def Kine.factory(body: String) -> String:
  destroy = Kine.splice(String.lines(body), 479n, 479n, "\t\t\treleaseClient()")
  check = Kine.splice(destroy, 470n, 470n,
    "\t// NewCtxClient has no endpoints. Probe watch progress on the transport,\n"
    ++ "\t// with the same gates as etcd3.New in this revision of store.go.\n"
    ++ "\tif transport != client.Client && (utilfeature.DefaultFeatureGate.Enabled(genericfeatures.ConsistentListFromCache) || utilfeature.DefaultFeatureGate.Enabled(genericfeatures.WatchList)) {\n"
    ++ "\t\tetcdfeature.DefaultFeatureSupportChecker.CheckClient(transport.Ctx(), transport, storage.RequestWatchProgress)\n"
    ++ "\t}\n\tvar once sync.Once")
  store = Kine.splice(check, 467n, 467n, "\t\treleaseClient()")
  monitor = Kine.splice(store, 447n, 447n, "\t\treleaseClient()")
  status = Kine.splice(monitor, 444n, 444n,
    "\tstopDBSizeMonitor, err := startDBSizeMonitorPerEndpoint(transport, c.DBMetricPollInterval)")
  client = Kine.splice(status, 435n, 435n,
    "\tclient, transport, releaseClient, err := vk8sStorageClient(c.Transport)")
  # Only the API server opens etcd clients. Keep the environment choice
  # at init, but allocate zap's sampler once, on the first actual dial.
  dial = Kine.splice(client, 355n, 355n, "\t\tLogger:               etcd3ClientLogger(),")
  logger = Kine.splice(dial, 93n, 97n,
    "\tlevel := etcdClientDebugLevel()\n"
    ++ "\tetcd3ClientLogger = sync.OnceValue(func() *zap.Logger {\n"
    ++ "\t\tl, err := logutil.CreateDefaultZapLogger(level)\n"
    ++ "\t\tif err != nil { l = zap.NewNop() }\n"
    ++ "\t\treturn l.Named(\"etcd-client\")\n\t})")
  lazy = Kine.splice(logger, 80n, 80n, "var etcd3ClientLogger func() *zap.Logger")
  feature = Kine.splice(lazy, 53n, 53n,
    "\tetcdfeature \"k8s.io/apiserver/pkg/storage/feature\"\n\t\"k8s.io/apiserver/pkg/storage/storagebackend\"")
  String.join(Kine.splice(feature, 27n, 27n, "\t\"path\"\n\t\"reflect\""), "\n") ++ "\n" ++ Kine.factory_adapter()
