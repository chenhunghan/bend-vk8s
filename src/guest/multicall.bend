import Base
import ./firewall.bend as FW
import ./kine.bend as K
import ./controller_entry.bend as CE

# The upstream revision, source digest, compiler and output digests move
# together. Complete builds share an executable between roles. The worker
# entry points require cgo and a toolchain-specific ELF pin.
def Multi.major() -> String:
  "1"

def Multi.minor() -> String:
  "36"

def Multi.version() -> String:
  "v" ++ Multi.major() ++ "." ++ Multi.minor() ++ ".6"

def Multi.commit() -> String:
  "1b2171b110bb2a2542e1322035c6583ec86eb976"

def Multi.source_hash() -> String:
  "53f24f30a8d3db882e3965d8296f57552cef170a9972e1c0d5b3f3d363505c68"

def Multi.go() -> String:
  "go1.26.10"

# Each APIInstaller builds one service serially. Reuse documentation
# only for identical query parameters in that service. The exported
# AddObjectParams still returns independent mutable parameters.
def Multi.installer_path() -> String:
  "/staging/src/k8s.io/apiserver/pkg/endpoints/installer.go"

def Multi.installer_hash() -> String:
  "3d1ff85c47417cdacadc44a06c039f58c4f595060a33331546c63b16b2ef37f9"

def Multi.query_line.go(+line: String, +text: String, options: Bool, pretty: Bool) -> String:
  match options:
    case True{}:
      indent = String.take(line, Nat.sub(String.length(line), String.length(text)))
      indent ++ "if err := docs.add(" ++ String.drop(text, String.length("if err := AddObjectParams("))
    case False{}:
      match pretty:
        case True{}:
          "\t\t\t\tParam(docs.query(ws, \"string\", " ++ String.drop(line, String.length("\t\t\t\tParam(ws.QueryParameter("))
        case False{}:
          line

def Multi.query_line(+line: String) -> String:
  +text = String.trim(line)
  Multi.query_line.go(line, text, String.starts_with(text, "if err := AddObjectParams("),
    String.starts_with(line, "\t\t\t\tParam(ws.QueryParameter(\"pretty\", "))

def Multi.query_lines(lines: +List<String>) -> +List<String>:
  match lines:
    case Nil{}:
      []
    case Con{h, t}:
      Con{Multi.query_line(h), Multi.query_lines(t)}

def Multi.installer(body: String) -> String:
  params = K.Kine.splice(Multi.query_lines(String.lines(body)), 1195n, 1195n,
    "\t\t\t\troute.Param(docs.query(ws, typeToJSON(sf.Type.String()), jsonName, desc))")
  cache = K.Kine.splice(params, 1157n, 1156n,
    "\treturn queryDocs(nil).add(ws, route, obj, excludedNames...)\n}\n\n"
    ++ "type queryDocs map[[3]string]*restful.Parameter\n\n"
    ++ "func (docs queryDocs) query(ws *restful.WebService, dataType, name, desc string) *restful.Parameter {\n"
    ++ "\tkey := [3]string{name, desc, dataType}\n"
    ++ "\tif p := docs[key]; p != nil {\n\t\treturn p\n\t}\n"
    ++ "\tp := ws.QueryParameter(name, desc).DataType(dataType)\n"
    ++ "\tif docs != nil {\n\t\tdocs[key] = p\n\t}\n\treturn p\n}\n\n"
    ++ "func (docs queryDocs) add(ws *restful.WebService, route *restful.RouteBuilder, obj interface{}, excludedNames ...string) error {")
  handler = K.Kine.splice(cache, 287n, 287n,
    "func (a *APIInstaller) registerResourceHandlers(path string, storage rest.Storage, ws *restful.WebService, docs queryDocs) (*metav1.APIResource, *storageversion.ResourceInfo, error) {")
  String.join(K.Kine.splice(handler, 209n, 210n,
    "\tdocs := make(queryDocs)\n\tfor _, path := range paths {\n"
    ++ "\t\tapiResource, resourceInfo, err := a.registerResourceHandlers(path, a.group.Storage[path], ws, docs)"), "\n")

# Registration stacks are only printed when two handlers claim a path.
# Keep return PCs until then. CallersFrames also expands inlined frames.
def Multi.mux_path() -> String:
  "/staging/src/k8s.io/apiserver/pkg/server/mux/pathrecorder.go"

def Multi.mux_hash() -> String:
  "b109f235fd9ac28acd7244f3121dc15207d8bf0bc026a596cfdd2a7d9f555c62"

def Multi.mux(body: String) -> String:
  trace = K.Kine.splice(String.lines(body), 107n, 108n,
    "type registrationStack []uintptr\n\n"
    ++ "func (s registrationStack) String() string {\n"
    ++ "\tframes := runtime.CallersFrames(s)\n\tvar b strings.Builder\n"
    ++ "\tfor {\n\t\tf, more := frames.Next()\n"
    ++ "\t\tfmt.Fprintf(&b, \"%s\\n\\t%s:%d\\n\", f.Function, f.File, f.Line)\n"
    ++ "\t\tif !more { return b.String() }\n\t}\n}\n\n"
    ++ "func (m *PathRecorderMux) trackCallers(path string) {\n"
    ++ "\tvar buf [64]uintptr\n\tpcs := buf[:]\n"
    ++ "\tn := runtime.Callers(2, pcs)\n"
    ++ "\tfor n == len(pcs) {\n\t\tpcs = make([]uintptr, 2*n)\n"
    ++ "\t\tn = runtime.Callers(2, pcs)\n\t}\n"
    ++ "\tstack := append(registrationStack(nil), pcs[:n]...)")
  init = K.Kine.splice(trace, 90n, 90n, "\t\tpathStacks:      map[string]registrationStack{},")
  fields = K.Kine.splice(init, 55n, 55n, "\tpathStacks map[string]registrationStack")
  String.join(K.Kine.splice(fields, 22n, 22n, "\t\"runtime\""), "\n")

# CurlyRouter uses tokens. Without a colon the pinned template generator
# only emits quoted literals and fixed capture groups. Bound that fast
# path to short, valid UTF-8 expressions. Validate all others eagerly.
def Multi.route_path() -> String:
  "/vendor/github.com/emicklei/go-restful/v3/path_expression.go"

def Multi.route_hash() -> String:
  "e57648399f77c03f3da37b3f5ab6c7cad2d46e49b1f7a3b61c0ee1d1081fdfb6"

def Multi.routes(body: String) -> String:
  +lines = String.lines(body)
  +head tail = List.take(&2, String, lines, 19n) List.drop(&2, String, lines, 34n)
  fields decl = List.take(&2, String, head, 11n) List.drop(&2, String, head, 11n)
  String.join(fields, "\n") ++ "\n\t\"sync\"\n\t\"unicode/utf8\"\n" ++ String.join(decl, "\n")
    ++ "\n\tMatcher routeMatcher\n\tSource string\n\ttokens []string\n}\n\n"
    ++ "type routeMatcher struct {\n\tsource string\n\tonce sync.Once\n\tre *regexp.Regexp\n}\n\n"
    ++ "func (m *routeMatcher) regexp() *regexp.Regexp {\n"
    ++ "\tm.once.Do(func() { if m.re == nil { m.re = regexp.MustCompile(m.source) } })\n\treturn m.re\n}\n\n"
    ++ "func (m *routeMatcher) MatchString(s string) bool { return m.regexp().MatchString(s) }\n"
    ++ "func (m *routeMatcher) FindStringSubmatch(s string) []string { return m.regexp().FindStringSubmatch(s) }\n\n"
    ++ "func newPathExpression(path string) (*pathExpression, error) {\n"
    ++ "\texpr, literals, names, count, tokens := templateToRegularExpression(path)\n"
    ++ "\tvar re *regexp.Regexp\n"
    ++ "\tif len(expr) > 512 || strings.Contains(path, \":\") || !utf8.ValidString(expr) {\n"
    ++ "\t\tvar err error\n\t\tre, err = regexp.Compile(expr)\n\t\tif err != nil { return nil, err }\n\t}\n"
    ++ "\treturn &pathExpression{literals, names, count, routeMatcher{source: expr, re: re}, expr, tokens}, nil\n}\n"
    ++ String.join(tail, "\n")

# In GenericPLEG identical running/exited container IDs and states cannot
# generate lifecycle events. Keep the upstream reinspection and cache
# paths, including when a reinspection was requested during the scan.
def Multi.pleg_hash() -> String:
  "683e8f6e94554970d51a467eea0638ccc291248d475eac90d3a42bfad5297cd3"

def Multi.pleg(body: String) -> String:
  call = K.Kine.splice(String.lines(body), 340n, 341n,
    "\tallContainers := lifecycleCandidates(oldPod, pod)")
  String.join(call, "\n") ++ "\n"
    ++ "func sameLifecycle(a, b []*kubecontainer.Container) bool {\n"
    ++ "\tif len(a) != len(b) { return false }\n"
    ++ "\tfor i, c := range a {\n"
    ++ "\t\tif c.State != kubecontainer.ContainerStateRunning && c.State != kubecontainer.ContainerStateExited { return false }\n"
    ++ "\t\tif c.ID != b[i].ID || c.State != b[i].State { return false }\n"
    ++ "\t}\n\treturn true\n}\n\n"
    ++ "func lifecycleCandidates(old, current *kubecontainer.Pod) []*kubecontainer.Container {\n"
    ++ "\tif old != nil && current != nil && sameLifecycle(old.Containers, current.Containers) && sameLifecycle(old.Sandboxes, current.Sandboxes) {\n"
    ++ "\t\treturn nil\n\t}\n\treturn getContainersFromPods(old, current)\n}\n"

def Multi.cgroup_hash() -> String:
  "d1ffd45654de8134b702d665e021c4c2deb29430aaeff3d4640dc674fb7df6cc"

def Multi.cadvisor_hash() -> String:
  "60f187a097a92ec82c5f66b32fa8904315903d99d5235847eada1d34bd1f2fa0"

# Keep each original opener. Most cgroup files contain a single number.
# Read short files on the stack, then use the upstream growing buffer for
# larger files. A short read is not EOF and the caller owns the descriptor.
def Multi.cgroup_read(body: String) -> String:
  reader = K.Kine.splice(String.lines(body), 38n, 40n,
    "\treturn ReadOpenedFile(fd)\n}\n\n"
    ++ "func ReadOpenedFile(fd *os.File) (string, error) {\n"
    ++ "\tvar data [512]byte\n"
    ++ "\tfor used := 0; used < len(data); {\n"
    ++ "\t\tn, err := fd.Read(data[used:])\n"
    ++ "\t\tused += n\n"
    ++ "\t\tif err != nil {\n"
    ++ "\t\t\tif err == io.EOF { err = nil }\n"
    ++ "\t\t\treturn string(data[:used]), err\n\t\t}\n\t}\n"
    ++ "\tvar buf bytes.Buffer\n"
    ++ "\tbuf.Grow(2 * len(data))\n\tbuf.Write(data[:])\n"
    ++ "\t_, err := buf.ReadFrom(fd)")
  String.join(K.Kine.splice(reader, 6n, 6n, "\t\"fmt\"\n\t\"io\""), "\n")

def Multi.cadvisor_read(body: String) -> String:
  trim = K.Kine.splice(String.lines(body), 251n, 251n, "\treturn strings.TrimSpace(out)")
  String.join(K.Kine.splice(trim, 243n, 243n,
    "\tfd, err := os.Open(cgroupFile)\n"
    ++ "\tvar out string\n\tif err == nil {\n"
    ++ "\t\tout, err = cgroups.ReadOpenedFile(fd)\n\t\tfd.Close()\n\t}"), "\n")

def Multi.vol_dir() -> String:
  "/pkg/kubelet/volumemanager/"

def Multi.actual_hash() -> String:
  "ec51debecdfd14c284f2768600b6fe538c979123667765f3acb49a077e8e887f"

def Multi.desired_hash() -> String:
  "9f352d1517fe4b6e350eae6f47ea80bd10f7ea129758ba6aa143882d5f459107"

def Multi.reconcile_hash() -> String:
  "249151da3f2e1ce6c2507549132953a71856f6476a33d00c1c92e25f94a0f6cb"

def Multi.populator_hash() -> String:
  "8f42b90c41ac0c5eb2bee6dbb755b9de669ec0db3db2e0f7168bdd96b146835b"

# The fast polling loops consume fresh snapshots synchronously. Give
# each call its own small array. Keep the public methods and alternate
# implementations untouched, and grow normally for shared volumes.
def Multi.volume_scan(+name: String, +item: String, +iface: String, +impl: String, +owner: String, +out: String, +size: String) -> String:
  "\treturn " ++ owner ++ ".fill" ++ name ++ "(nil)\n}\n\n"
  ++ "func " ++ name ++ "Into(state " ++ iface ++ ", buf []" ++ item ++ ") []" ++ item ++ " {\n"
  ++ "\tif c, ok := state.(*" ++ impl ++ "); ok { return c.fill" ++ name ++ "(buf[:0]) }\n"
  ++ "\treturn state." ++ name ++ "()\n}\n\n"
  ++ "func (" ++ owner ++ " *" ++ impl ++ ") fill" ++ name ++ "(" ++ out ++ " []" ++ item ++ ") []" ++ item ++ " {\n"
  ++ "\t" ++ owner ++ ".RLock()\n\tdefer " ++ owner ++ ".RUnlock()\n"
  ++ "\tif " ++ out ++ " == nil || cap(" ++ out ++ ") < len(" ++ size ++ ") {\n"
  ++ "\t\t" ++ out ++ " = make([]" ++ item ++ ", 0, len(" ++ size ++ "))\n\t}"

def Multi.actual_volumes(body: String) -> String:
  # No detach candidate means no result storage. Reserve the original
  # upper bound on the first hit to avoid repeated growth in a bulk drain.
  lazy = K.Kine.splice(String.lines(body), 1174n, 1176n,
    "\tunmountedVolumes := []AttachedVolume{}\n"
    ++ "\tfor _, volumeObj := range asw.attachedVolumes {\n"
    ++ "\t\tif len(volumeObj.mountedPods) == 0 {\n"
    ++ "\t\t\tif len(unmountedVolumes) == 0 { unmountedVolumes = make([]AttachedVolume, 0, len(asw.attachedVolumes)) }")
  mounted = K.Kine.splice(lazy, 1060n, 1062n,
    Multi.volume_scan("GetAllMountedVolumes", "MountedVolume", "ActualStateOfWorld", "actualStateOfWorld", "asw", "mountedVolume", "asw.attachedVolumes"))
  # The default single node has 11 volumes after system rollout.
  String.join(K.Kine.splice(mounted, 1057n, 1057n, "\nconst SnapshotCapacity = 16\n"), "\n")

def Multi.desired_volumes(body: String) -> String:
  String.join(K.Kine.splice(String.lines(body), 587n, 590n,
    Multi.volume_scan("GetVolumesToMount", "VolumeToMount", "DesiredStateOfWorld", "desiredStateOfWorld", "dsw", "volumesToMount", "dsw.volumesToMount")), "\n")

def Multi.mount_loop(owner: String) -> String:
  "\tvar snapshot [cache.SnapshotCapacity]cache.VolumeToMount\n"
  ++ "\tfor _, volumeToMount := range cache.GetVolumesToMountInto(" ++ owner ++ ".desiredStateOfWorld, snapshot[:0]) {"

def Multi.reconcile_volumes(body: String) -> String:
  mount = K.Kine.splice(String.lines(body), 171n, 171n, Multi.mount_loop("rc"))
  String.join(K.Kine.splice(mount, 150n, 150n,
    "\tvar snapshot [cache.SnapshotCapacity]cache.MountedVolume\n"
    ++ "\tfor _, mountedVolume := range cache.GetAllMountedVolumesInto(rc.actualStateOfWorld, snapshot[:0]) {"), "\n")

def Multi.populate_volumes(body: String) -> String:
  String.join(K.Kine.splice(String.lines(body), 202n, 202n, Multi.mount_loop("dswp")), "\n")

def Multi.pod_mounts_path() -> String:
  "/pkg/kubelet/cm/pod_container_manager_linux.go"

def Multi.pod_mounts_hash() -> String:
  "73797b23f60f0f13fd412813116ebb76d8e187ffe76f3c55884c946a852d4ae6"

# On cgroup v2 every controller points to the same hierarchy. Keep a
# fresh set per cleanup so subsequent passes see new and removed pods.
def Multi.pod_mounts(body: String) -> String:
  String.join(K.Kine.splice(String.lines(body), 270n, 270n,
    "\tscanned := make(map[string]struct{})\n"
    ++ "\tfor _, val := range m.subsystems.MountPoints {\n"
    ++ "\t\tif _, seen := scanned[val]; seen { continue }\n"
    ++ "\t\tscanned[val] = struct{}{}"), "\n")

def Multi.delay_path() -> String:
  "/staging/src/k8s.io/client-go/util/workqueue/delaying_queue.go"

def Multi.delay_hash() -> String:
  "6a69f92137eb880d6b335a5a1aad1fb98f38cfe14a9aeb9528c5b2accfe8fcb3"

# A real queue needs its timer, buffer and worker only on the first delay.
# Shutdown either waits for startup or consumes the same Once without
# starting anything. Keep custom queues and simulated clocks eager.
def Multi.delays(body: String) -> String:
  send = K.Kine.splice(String.lines(body), 266n, 266n,
    "\tcase q.waitingForAddCh <- &waitFor[T]{data: item, readyAt: readyAt}:")
  start = K.Kine.splice(send, 262n, 262n,
    "\treadyAt := q.clock.Now().Add(duration)\n"
    ++ "\tif q.start != nil { q.startOnce.Do(q.start) }")
  stop = K.Kine.splice(start, 244n, 244n,
    "\t\tq.startOnce.Do(func(){})\n\t\tif q.heartbeat != nil { q.heartbeat.Stop() }")
  fields = K.Kine.splice(stop, 172n, 172n,
    "\tstartOnce sync.Once\n\tstart func()")
  worker = K.Kine.splice(fields, 157n, 157n,
    "\tret.start = func() {\n"
    ++ "\t\tret.heartbeat = c.NewTicker(maxWait)\n"
    ++ "\t\tret.waitingForAddCh = make(chan *waitFor[T], 1000)\n"
    ++ "\t\tgo ret.waitingLoop(logger)\n\t}\n"
    ++ "\t_, real := c.(clock.RealClock)\n\t_, standard := q.(*Typed[T])\n"
    ++ "\tif !real || !standard { ret.startOnce.Do(ret.start) }")
  init = K.Kine.splice(worker, 150n, 153n,
    "\t\tclock: c,\n\t\tstopCh: make(chan struct{}),")
  String.join(K.Kine.splice(init, 147n, 147n,
    "func newDelayingQueue[T comparable](logger klog.Logger, c clock.WithTicker, q TypedInterface[T], name string, provider MetricsProvider) *delayingType[T] {"), "\n")

def Multi.workqueue_path() -> String:
  "/staging/src/k8s.io/client-go/util/workqueue/queue.go"

def Multi.workqueue_hash() -> String:
  "9e71bf364d9aa9e8a4d8689183585d9dbb083df9c7ee1125e57586b9398cec7a"

# Only Get starts processing. Publish the last zero before parking under
# the same lock, so a concurrent Get cannot miss the restart. Shutdown
# takes that lock before waiting and no later Get can add a goroutine.
def Multi.workqueue(body: String) -> String:
  tick = K.Kine.splice(String.lines(body), 365n, 365n,
    "\t\t\tif q.updateUnfinishedWork() { return }")
  park = K.Kine.splice(tick, 356n, 357n,
    "\t\tif q.processing.Len() == 0 {\n"
    ++ "\t\t\t_, real := q.clock.(clock.RealClock)\n"
    ++ "\t\t\t_, standard := q.metrics.(*defaultQueueMetrics[T])\n"
    ++ "\t\t\tq.metricsParked = real && standard\n"
    ++ "\t\t\treturn q.metricsParked\n\t\t}\n\t}\n\treturn false\n}")
  method = K.Kine.splice(park, 351n, 351n,
    "func (q *Typed[T]) updateUnfinishedWork() bool {")
  restart = K.Kine.splice(method, 280n, 280n,
    "\tq.processing.Insert(item)\n"
    ++ "\tif q.metricsParked && !q.shuttingDown {\n"
    ++ "\t\tq.metricsParked = false\n\t\tq.wg.Go(q.updateUnfinishedWorkLoop)\n\t}")
  String.join(K.Kine.splice(restart, 211n, 211n,
    "\tmetricsParked bool // protected by cond.L\n"), "\n")

# The listener delivers the first notification directly. The pinned
# RingGrowing allocates 16 slots on the first queued event and doubles
# as needed. A zero initial size leaves delivery and backpressure intact.
def Multi.informer_path() -> String:
  "/staging/src/k8s.io/client-go/tools/cache/shared_informer.go"

def Multi.informer_hash() -> String:
  "eb72ac949ea6d0e693c8fd06c7a7109efc7575eac8c64bd16a74a45f271ce469"

def Multi.informer(body: String) -> String:
  String.join(K.Kine.splice(String.lines(body), 372n, 372n, "\tinitialBufferSize = 0"), "\n")

# Kubeadm's dry runs need the private fake client registry. Both
# constructors are the only readers in this pinned client-go package.
def Multi.fake_path(register: Bool) -> String:
  "/staging/src/k8s.io/client-go/kubernetes/fake/" ++ Bool.pick(String, register, "register.go", "clientset_generated.go")

def Multi.fake_hash(register: Bool) -> String:
  Bool.pick(String, register, "06678b5ae6e8a9a4d18a45b92e9eea25eeaa0b8fbf5b7e51cbd649ca5ccc3835",
    "5cc7df1503c516f0e8ad65d9e698561102351207a3014d2f98dc4d583639ac76")

def Multi.fake_register(body: String) -> String:
  close = K.Kine.splice(String.lines(body), 160n, 160n, "})")
  register = K.Kine.splice(close, 157n, 157n, "var vk8sRegister = sync.OnceFunc(func() {")
  String.join(K.Kine.splice(register, 21n, 21n, "import (\n\t\"sync\""), "\n")

def Multi.fake_clients(body: String) -> String:
  full = K.Kine.splice(String.lines(body), 206n, 206n, "func NewClientset(objects ...runtime.Object) *Clientset {\n\tvk8sRegister()")
  String.join(K.Kine.splice(full, 142n, 142n, "func NewSimpleClientset(objects ...runtime.Object) *Clientset {\n\tvk8sRegister()"), "\n")

# kubectl initializes translated help in every linked executable. Give
# gettext the same two embedded files without building a ZIP on each run.
def Multi.i18n_path() -> String:
  "/staging/src/k8s.io/kubectl/pkg/util/i18n/i18n.go"

def Multi.i18n_hash() -> String:
  "fc0596be3d12eee41207ff2f62c894115cf891f2bdb085a8492649945727b363"

# Both PO catalogs must still be identity translations. A release
# changing either file must pass TestEnglishIdentity before repinning.
def Multi.english_path(lang: String) -> String:
  "/staging/src/k8s.io/kubectl/pkg/util/i18n/translations/kubectl/" ++ lang ++ "/LC_MESSAGES/k8s.po"

def Multi.english_default_hash() -> String:
  "0dcb880253bd93e93b4b40939c6ddf157ef63c1e9e060712640960e6a7806192"

def Multi.english_us_hash() -> String:
  "7f9a4a670252a834ec7159b396c07c1fd02da0e7f34eb406456d0ddd8cdab260"

def Multi.i18n(body: String) -> String:
  lookup = K.Kine.splice(String.lines(body), 203n, 203n,
    "\tlazyLoadTranslations()\n"
    ++ "\tif bindEnglish != nil {\n"
    ++ "\t\tif len(args) == 0 { return defaultValue }\n"
    ++ "\t\tbindEnglish()\n\t}")
  load = K.Kine.splice(lookup, 154n, 183n,
    "\tcatalog := embeddedCatalog{root, langStr}\n"
    ++ "\tfor _, ext := range []string{\".po\", \".mo\"} {\n"
    ++ "\t\tif _, err := fs.Stat(translations, catalog.path(ext)); err != nil { return err }\n\t}\n"
    ++ "\tbind := func() {\n"
    ++ "\t\tgettext.BindLocale(gettext.New(\"k8s\", root+\".zip\", catalog))\n"
    ++ "\t\tgettext.SetDomain(\"k8s\")\n\t\tgettext.SetLanguage(langStr)\n\t}\n"
    ++ "\tif root == \"kubectl\" && (langStr == \"default\" || langStr == \"en_US\") {\n"
    ++ "\t\tbindEnglish = sync.OnceFunc(bind)\n\t} else {\n\t\tbindEnglish = nil\n\t\tbind()\n\t}")
  catalog = K.Kine.splice(load, 144n, 144n,
    "\n// The two pinned English catalogs contain only identity messages.\n"
    ++ "// Plurals still need gettext to distinguish known and missing keys.\n"
    ++ "var bindEnglish func()\n\ntype embeddedCatalog struct { root, lang string }\n\n"
    ++ "func (c embeddedCatalog) path(ext string) string {\n"
    ++ "\treturn \"translations/\" + c.root + \"/\" + c.lang + \"/LC_MESSAGES/k8s\" + ext\n}\n\n"
    ++ "func (c embeddedCatalog) LocaleList() []string { return []string{c.lang} }\n"
    ++ "func (c embeddedCatalog) String() string { return \"gettext.zipfs(\" + c.root + \".zip)\" }\n"
    ++ "func (c embeddedCatalog) LoadResourceFile(domain, lang, name string) ([]byte, error) {\n"
    ++ "\treturn nil, fs.ErrNotExist\n}\n\n"
    ++ "func (c embeddedCatalog) LoadMessagesFile(domain, lang, ext string) ([]byte, error) {\n"
    ++ "\tif domain != \"k8s\" || lang != c.lang || (ext != \".po\" && ext != \".mo\") {\n"
    ++ "\t\treturn nil, fs.ErrNotExist\n\t}\n\treturn translations.ReadFile(c.path(ext))\n}\n")
  String.join(K.Kine.splice(catalog, 20n, 21n, "\t\"io/fs\""), "\n")

# Kubernetes v1.36.6 builds the immutable V3 groups in InstallV3.
# The separate CRD and aggregator handlers still use UpdateGroupVersion.
def Multi.static_path() -> String:
  "/staging/src/k8s.io/apiserver/pkg/server/routes/openapi.go"

def Multi.static_hash() -> String:
  "9f1ca931689fd9688d3d60e4833652f6080f438b7446965360ad9c48aa93ae49"

# In v1.36.6 kube-apiserver prepares the entire delegation chain before
# starting its serving loops. The static v3 routes and field managers
# already own the schemas they need. Drop just the command's startup
# cache, leaving the generator in place for any later builder3 calls.
def Multi.server_path() -> String:
  "/cmd/kube-apiserver/app/server.go"

def Multi.server_hash() -> String:
  "44567c8da5add766a66065bd4cf8c2a922096a0325aea0ed08117afa78b108a2"

def Multi.server(body: String) -> String:
  String.join(K.Kine.splice(String.lines(body), 171n, 171n,
    "\t// Static v3 routes and field managers now own the schemas they need.\n"
    ++ "\t// Keep GetDefinitions for any later builders.\n"
    ++ "\tif v3 := completed.KubeAPIs.ControlPlane.Generic.OpenAPIV3Config; v3 != nil && v3.GetDefinitions != nil {\n"
    ++ "\t\tv3.Definitions = nil\n"
    ++ "\t}"), "\n")

def Multi.static_routes(body: String) -> String:
  String.join(K.Kine.splice(String.lines(body), 82n, 82n, "\t\topenAPIVersionedService.InstallStaticGroup(gv, spec)"), "\n")

# The core /api/v1 delegate in v1.36.6 has no runtime V2 updates.
# The extension server needs both return values for its CRD controller.
# The V3 rewrite above changes only lines below InstallV2.
def Multi.v2_routes(body: String) -> String:
  # Capture the fixed services before installation completes. The builder
  # sets defaults on its config, so give the delayed build a private copy.
  routes = K.Kine.splice(String.lines(Multi.static_routes(body)), 44n, 43n,
    "\tservices := c.RegisteredWebServices()\n"
    ++ "\tfor _, ws := range services {\n"
    ++ "\t\tif ws.RootPath() == \"/api/v1\" {\n"
    ++ "\t\t\tcfg := *oa.Config\n"
    ++ "\t\t\troutes := restfuladapter.AdaptWebServices(services)\n"
    ++ "\t\t\thandler.RegisterStaticV2(func() (*spec.Swagger, error) {\n"
    ++ "\t\t\t\tdoc, err := builder2.BuildOpenAPISpecFromRoutes(routes, &cfg)\n"
    ++ "\t\t\t\tif err != nil { return nil, err }\n"
    ++ "\t\t\t\tdoc.Definitions = handler.PruneDefaults(doc.Definitions)\n"
    ++ "\t\t\t\treturn doc, nil\n"
    ++ "\t\t\t}, \"/openapi/v2\", mux)\n"
    ++ "\t\t\treturn nil, nil\n"
    ++ "\t\t}\n"
    ++ "\t}")
  String.join(routes, "\n")

# newOpenAPI stores a route adapter on the long-lived config. Capture
# that same pointer directly so the builder and its unused definitions
# can be collected. Keep looking up the current callback at call time.
def Multi.builder_path(v3: Bool) -> String:
  "/vendor/k8s.io/kube-openapi/pkg/" ++ Bool.pick(String, v3, "builder3", "builder") ++ "/openapi.go"

def Multi.builder_hash(v3: Bool) -> String:
  Bool.pick(String, v3,
    "e54be7145522cff216fb96c4b4d5c88625091d65f5d88f95ff149b117041c6e3",
    "4346638d6ca51d500b446cbbf5ccb29892d35a50ac613142c7d3bf1ceb9fc023")

def Multi.builder(body: String, +line: Nat) -> String:
  String.join(K.Kine.splice(String.lines(body), line, line,
    "\t\t\t\treturn config.GetOperationIDAndTags(restfulRouteAdapter.Route)"), "\n")

def Multi.builder2(body: String) -> String:
  Multi.builder(body, 116n)

def Multi.builder3(body: String) -> String:
  Multi.builder(body, 216n)

# The pinned storage constructors each register the same built-in table
# printers. Keep immutable defaults apart from per-generator additions.
def Multi.printers_path(internal: Bool) -> String:
  "/pkg/printers/" ++ Bool.pick(String, internal, "internalversion/printers.go", "tablegenerator.go")

def Multi.printers_hash(internal: Bool) -> String:
  Bool.pick(String, internal,
    "c78280860c091de962d16b0698d9cd6c9a59c3d9dfbc706d380f0e81926430d5",
    "5c6e815f91f5f163578ad9208f515ec9296b152c94eb3bac59b7b19b70652b6c")

def Multi.printers(body: String) -> String:
  duplicate = K.Kine.splice(String.lines(body), 137n, 137n,
    "\tif _, ok := h.handlerMap[objType]; ok || h.defaults[objType] != nil {")
  wide = K.Kine.splice(duplicate, 94n, 93n,
    "\t\tif options.Wide && shared {\n"
    ++ "\t\t\tcolumns = slices.Clone(columns)\n"
    ++ "\t\t}")
  lookup = K.Kine.splice(wide, 80n, 80n,
    "\thandler, shared := h.defaults[t]\n"
    ++ "\tok := shared\n"
    ++ "\tif !shared {\n"
    ++ "\t\thandler, ok = h.handlerMap[t]\n"
    ++ "\t}")
  field = K.Kine.splice(lookup, 55n, 54n,
    "\tdefaults map[reflect.Type]*handlerEntry")
  helper = K.Kine.splice(field, 50n, 49n,
    "func StaticHandlers(register func(PrintHandler)) func(PrintHandler) {\n"
    ++ "\tdefaults := sync.OnceValue(func() map[reflect.Type]*handlerEntry {\n"
    ++ "\t\treturn NewTableGenerator().With(register).handlerMap\n"
    ++ "\t})\n"
    ++ "\treturn func(h PrintHandler) {\n"
    ++ "\t\tif g, ok := h.(*HumanReadableGenerator); ok && g.defaults == nil && g.handlerMap != nil && len(g.handlerMap) == 0 {\n"
    ++ "\t\t\tg.defaults = defaults()\n"
    ++ "\t\t\treturn\n"
    ++ "\t\t}\n"
    ++ "\t\tregister(h)\n"
    ++ "\t}\n"
    ++ "}\n")
  String.join(K.Kine.splice(helper, 22n, 21n, "\t\"slices\"\n\t\"sync\""), "\n")

def Multi.internal_printers(body: String) -> String:
  String.join(K.Kine.splice(String.lines(body), 95n, 94n,
    "\tdefaultHandlers(h)\n"
    ++ "}\n\n"
    ++ "var defaultHandlers = printers.StaticHandlers(registerHandlers)\n\n"
    ++ "func registerHandlers(h printers.PrintHandler) {"), "\n")

def Multi.v2_path() -> String:
  "/vendor/k8s.io/kube-openapi/pkg/handler/handler.go"

def Multi.v2_hash() -> String:
  "f17111d3c7d11141633acd564e95c18eac76339cef0f4c066c330bac263c6abc"

def Multi.v2_handler(body: String) -> String:
  adapter = "\treturn o.withProto()\n"
    ++ "}\n"
    ++ "\n"
    ++ "// RegisterStaticV2 is for the built-in API delegate only. Transform\n"
    ++ "// serializes calls, retries failed conversions and caches the result.\n"
    ++ "// Keep the tree out of the input cache so GC can reclaim it.\n"
    ++ "func RegisterStaticV2(build func() (*spec.Swagger, error), path string, mux common.PathHandler) {\n"
    ++ "\to := &OpenAPIService{}\n"
    ++ "\to.jsonCache = cached.Transform(func(_ bool, _ string, _ error) (timedSpec, string, error) {\n"
    ++ "\t\tsource, err := build()\n"
    ++ "\t\tif err != nil { return timedSpec{}, \"\", err }\n"
    ++ "\t\tdata, err := source.MarshalJSON()\n"
    ++ "\t\tif err != nil { return timedSpec{}, \"\", err }\n"
    ++ "\t\tbuild = nil\n"
    ++ "\t\treturn timedSpec{spec: data, lastModified: time.Now()}, computeETag(data), nil\n"
    ++ "\t}, cached.Static(true, \"builtin\"))\n"
    ++ "\to.withProto().RegisterOpenAPIVersionedService(path, mux)\n"
    ++ "}\n"
    ++ "\n"
    ++ "func (o *OpenAPIService) withProto() *OpenAPIService {"
  String.join(K.Kine.splice(String.lines(body), 88n, 87n, adapter), "\n")

def Multi.schema_path() -> String:
  "/vendor/k8s.io/kube-openapi/pkg/handler3/handler.go"

def Multi.schema_hash() -> String:
  "bc071f2e56d0dfa2b965b77dd42d6b88227ed0d71e53f6caf40b287bed329530"

def Multi.schema_cache() -> String:
  "// Built-in groups are immutable. Both encodings share the JSON tag\n"
    ++ "// and modification time. Dynamic groups still use the upstream caches.\n"
    ++ "type staticSchema struct {\n"
    ++ "\tsync.Mutex\n"
    ++ "\tsource *spec3.OpenAPI\n"
    ++ "\ttag string\n"
    ++ "\tmodified time.Time\n"
    ++ "\tjson, proto staticWire\n"
    ++ "}\n"
    ++ "\n"
    ++ "// Keep one durable representation per encoding. GC can discard the\n"
    ++ "// expanded bytes between bursts. Readers never mutate the shared slice.\n"
    ++ "type staticWire struct {\n"
    ++ "\traw, packed []byte\n"
    ++ "\tsize int\n"
    ++ "\thot sync.Pool\n"
    ++ "}\n"
    ++ "\n"
    ++ "var schemaWriters = sync.Pool{New: func() any {\n"
    ++ "\tw, _ := flate.NewWriter(io.Discard, flate.BestSpeed)\n"
    ++ "\treturn w\n"
    ++ "}}\n"
    ++ "\n"
    ++ "func (w *staticWire) store(b []byte, full bool) {\n"
    ++ "\tw.size = len(b)\n"
    ++ "\tif len(b) >= 4096 {\n"
    ++ "\t\tvar buf bytes.Buffer\n"
    ++ "\t\tz := schemaWriters.Get().(*flate.Writer)\n"
    ++ "\t\tz.Reset(&buf)\n"
    ++ "\t\t_, err := z.Write(b)\n"
    ++ "\t\tend := z.Close()\n"
    ++ "\t\tz.Reset(io.Discard)\n"
    ++ "\t\tschemaWriters.Put(z)\n"
    ++ "\t\tif err == nil && end == nil && buf.Len() < len(b) {\n"
    ++ "\t\t\tw.packed = bytes.Clone(buf.Bytes())\n"
    ++ "\t\t\tif full { w.hot.Put(&b) }\n"
    ++ "\t\t\treturn\n"
    ++ "\t\t}\n"
    ++ "\t}\n"
    ++ "\tw.raw = b\n"
    ++ "}\n"
    ++ "\n"
    ++ "func (w *staticWire) read() ([]byte, error) {\n"
    ++ "\tif w.packed == nil { return w.raw, nil }\n"
    ++ "\tp, _ := w.hot.Get().(*[]byte)\n"
    ++ "\tif p == nil {\n"
    ++ "\t\tr := flate.NewReader(bytes.NewReader(w.packed))\n"
    ++ "\t\tb := make([]byte, w.size)\n"
    ++ "\t\t_, err := io.ReadFull(r, b)\n"
    ++ "\t\tr.Close()\n"
    ++ "\t\tif err != nil { return nil, err }\n"
    ++ "\t\tp = &b\n"
    ++ "\t}\n"
    ++ "\tw.hot.Put(p)\n"
    ++ "\treturn *p, nil\n"
    ++ "}\n"
    ++ "\n"
    ++ "func (s *staticSchema) get(full bool) (timedSpec, string, error) {\n"
    ++ "\ts.Lock()\n"
    ++ "\tdefer s.Unlock()\n"
    ++ "\treturn s.jsonLocked(full)\n"
    ++ "}\n"
    ++ "\n"
    ++ "func (s *staticSchema) jsonLocked(full bool) (timedSpec, string, error) {\n"
    ++ "\tif s.tag == \"\" {\n"
    ++ "\t\tb, err := json.Marshal(s.source)\n"
    ++ "\t\tif err != nil { return timedSpec{}, \"\", err }\n"
    ++ "\t\ts.source = nil\n"
    ++ "\t\ts.tag = computeETag(b)\n"
    ++ "\t\ts.modified = time.Now()\n"
    ++ "\t\ts.json.store(b, full)\n"
    ++ "\t\tif full { return timedSpec{spec: b, lastModified: s.modified}, s.tag, nil }\n"
    ++ "\t}\n"
    ++ "\tif !full { return timedSpec{}, s.tag, nil }\n"
    ++ "\tb, err := s.json.read()\n"
    ++ "\tif err != nil { return timedSpec{}, \"\", err }\n"
    ++ "\treturn timedSpec{spec: b, lastModified: s.modified}, s.tag, nil\n"
    ++ "}\n"
    ++ "\n"
    ++ "// cached.Transform would retain both its JSON input and protobuf output.\n"
    ++ "func (s *staticSchema) protobuf() (timedSpec, string, error) {\n"
    ++ "\ts.Lock()\n"
    ++ "\tdefer s.Unlock()\n"
    ++ "\tif s.proto.size == 0 {\n"
    ++ "\t\tts, _, err := s.jsonLocked(true)\n"
    ++ "\t\tif err != nil { return timedSpec{}, \"\", err }\n"
    ++ "\t\tb, err := ToV3ProtoBinary(ts.spec)\n"
    ++ "\t\tif err != nil { return timedSpec{}, \"\", err }\n"
    ++ "\t\ts.proto.store(b, true)\n"
    ++ "\t\treturn timedSpec{spec: b, lastModified: s.modified}, s.tag, nil\n"
    ++ "\t}\n"
    ++ "\tb, err := s.proto.read()\n"
    ++ "\tif err != nil { return timedSpec{}, \"\", err }\n"
    ++ "\treturn timedSpec{spec: b, lastModified: s.modified}, s.tag, nil\n"
    ++ "}\n"
    ++ "\n"
    ++ "func (o *OpenAPIService) InstallStaticGroup(group string, spec *spec3.OpenAPI) {\n"
    ++ "\ts := &staticSchema{source: spec}\n"
    ++ "\tg := &openAPIV3Group{}\n"
    ++ "\tg.jsonCache = cached.Func(func() (timedSpec, string, error) { return s.get(true) })\n"
    ++ "\tg.discovery = cached.Func(func() (timedSpec, string, error) { return s.get(false) })\n"
    ++ "\tg.pbCache = cached.Func(s.protobuf)\n"
    ++ "\to.mutex.Lock()\n"
    ++ "\tdefer o.mutex.Unlock()\n"
    ++ "\to.v3Schema[group] = g\n"
    ++ "\to.discoveryCache.Store(o.buildDiscoveryCacheLocked())\n"
    ++ "}\n"

def Multi.schemas(body: String) -> String:
  update = K.Kine.splice(String.lines(body), 191n, 191n,
    "\tif old, ok := o.v3Schema[group]; !ok || old.discovery != nil {")
  discovery = K.Kine.splice(update, 149n, 148n,
    "\t\tif group.discovery != nil { caches[gvName] = group.discovery }")
  field = K.Kine.splice(discovery, 80n, 79n, "\tdiscovery cached.Value[timedSpec]")
  imports = K.Kine.splice(field, 21n, 20n, "\t\"compress/flate\"\n\t\"io\"")
  String.join(imports, "\n") ++ "\n" ++ Multi.schema_cache()

# These v1.36.6 test helpers have ordinary Go filenames. They initialize
# fake clients in every control-plane process. Kubeadm needs its own
# fake client for dry runs, so keep the worker source tree intact.
def Multi.policy_helper() -> String:
  "/staging/src/k8s.io/apiserver/pkg/admission/plugin/policy/generic/policy_test_context.go"

def Multi.queue_helper() -> String:
  "/pkg/scheduler/backend/queue/testing.go"

def Multi.control_hash() -> String:
  "826828dde8dff09cf76b100d12d80d35dda011901ca2e75f9d466181076d037e"

def Multi.node_hash(+zig: String) -> String:
  Bool.pick(String, String.eq(zig, "0.14.1"),
    "a4c9265083435737891d140139e8f0a891f3672a5eab7144e4bdc143a4ee1af4",
    Bool.pick(String, String.eq(zig, "0.17.1"),
      "33363ccf5999af23bf57eaddcf9a66d6064eaba738f2b25861dc83d15168719e", ""))

# Keep a partial input independent. Full guests mount node and control-plane
# together, so all six names can resolve to one executable on the node disk.
def Multi.shared_hash(control: Bool, node: Bool, +zig: String) -> String:
  match control node:
    case True{} True{}:
      Bool.pick(String, String.eq(zig, "0.14.1"),
        "e6d6816bd76ae287510da14ecdc5a1e36426b6f2031a639c56a15c2f66da500c",
        Bool.pick(String, String.eq(zig, "0.17.1"),
          "182cfd0d98d93a4b434c1bb3c19a0c8697e89a88a78c2a352dfbf09a47f80772", ""))
    case _ _:
      ""

def Multi.supported(version: String, arch: String) -> Bool:
  String.eq(version, Multi.version()) && String.eq(arch, "arm64")

def Multi.commands(node: Bool) -> +List<String>:
  match node:
    case True{}:
      ["kubelet", "kubeadm"]
    case False{}:
      ["kube-apiserver", "kube-controller-manager", "kube-scheduler", "kubectl"]

def Multi.entries(node: Bool, shared: Bool) -> +List<String>:
  match shared:
    case False{}:
      Multi.commands(node)
    case True{}:
      List.append(&2, String, Multi.commands(False{}), Multi.commands(True{}))

# Only the six role commands are downloaded. The seventh entry is built
# from the same verified source and invoked through the pod's bind mount.
def Multi.build_entries(node: Bool, shared: Bool) -> +List<String>:
  match shared:
    case True{}:
      List.append(&2, String, Multi.entries(node, True{}), ["kube-proxy"])
    case False{}:
      Multi.entries(node, False{})

def Multi.standard_source(+name: String) -> String:
  Bool.pick(String, String.eq(name, "kube-apiserver"), "apiserver.go",
    Bool.pick(String, String.eq(name, "kube-controller-manager"), "controller-manager.go",
      Bool.pick(String, String.eq(name, "kube-scheduler"), "scheduler.go", name ++ ".go")))

def Multi.source(+name: String) -> String:
  Bool.pick(String, String.eq(name, "kube-proxy"), "proxy.go", Multi.standard_source(name))

def Multi.entry(i: U32) -> String:
  "entry" ++ U32.show(i)

# Keep all upstream imports, comments and command-specific startup logic.
# Accept exactly one package declaration and one entry point.
def Multi.count(lines: +List<String>, +key: String) -> U32:
  match lines:
    case Nil{}:
      0
    case Con{h, t}:
      (Bool.pick(U32, String.eq(h, key), 1, 0) + Multi.count(t, key) : U32)

def Multi.rewrite(lines: +List<String>, +pkg: String) -> +List<String>:
  match lines:
    case Nil{}:
      []
    case Con{+h, t}:
      line = Bool.pick(String, String.eq(h, "package main"), "package " ++ pkg,
        Bool.pick(String, String.eq(h, "func main() {"), "func Main() {", h))
      Con{line, Multi.rewrite(t, pkg)}

def Multi.adapt(+text: String, i: U32) -> String:
  +lines = String.lines(text)
  p f = Multi.count(lines, "package main") Multi.count(lines, "func main() {")
  Bool.pick(String, U32.is_eq(p, 1) && U32.is_eq(f, 1),
    String.join(Multi.rewrite(lines, Multi.entry(i)), "\n"), "")

# Emit the role's closed dispatch table into the Go main package. No
# argument from the cluster is interpreted as a package or source name.
def Multi.imports(+root: String, names: +List<String>, +i: U32) -> String:
  match names:
    case Nil{}:
      ""
    case Con{h, t}:
      "\"" ++ root ++ "/" ++ Multi.entry(i) ++ "\"\n" ++ Multi.imports(root, t, (i + 1 : U32))

def Multi.cases.with_dns(names: +List<String>, +i: U32, +dns: Bool) -> String:
  match names:
    case Nil{}:
      ""
    case Con{+h, t}:
      # CoreDNS exports Run directly. Keep all numbered entries stable.
      Bool.pick(String, dns && String.eq(h, "kube-proxy"), "case \"coredns\": coremain.Run()\n", "")
        ++ "case \"" ++ h ++ "\": " ++ Multi.entry(i) ++ ".Main()\n" ++ Multi.cases.with_dns(t, (i + 1 : U32), dns)

def Multi.cases(names: +List<String>, i: U32) -> String:
  Multi.cases.with_dns(names, i, False{})

def Multi.simple(root: String, +names: +List<String>) -> String:
  imports cases = Multi.imports(root, names, 0) Multi.cases(names, 0)
  "package main\nimport (\n\"os\"\n\"path/filepath\"\n" ++ imports
    ++ ")\nfunc main(){\nswitch filepath.Base(os.Args[0]) {\n" ++ cases
    ++ "default: os.Exit(64)\n}\n}\n"

def Multi.controllers(node: Bool) -> String:
  match node:
    case True{}:
      ""
    case False{}:
      CE.Controller.entry()

def Multi.paired(node: Bool) -> String:
  match node:
    case True{}:
      ""
    case False{}:
      "if filepath.Base(os.Args[0]) == \"kube-controller-manager\" && len(os.Args)>1 && os.Args[1]==\"--vk8s-paired-v1\" { controllers(os.Args[2:]); return }\n"

def Multi.dispatch.with_dns(+worker: Bool, +names: +List<String>, +dns: Bool) -> String:
  imports cases = Multi.imports("k8s.io/kubernetes/cmd/vk8s-multicall", names, 0) Multi.cases.with_dns(names, 0, dns)
  plugins = Bool.pick(String, dns, "_ \"github.com/coredns/coredns/core/plugin\"\n\"github.com/coredns/coredns/coremain\"\n", "")
  "package main\nimport (\n" ++ plugins ++ "\"os\"\n\"path/filepath\"\n" ++ imports
    ++ ")\n" ++ Multi.controllers(worker) ++ "func main(){\n" ++ Multi.paired(worker)
    ++ "switch filepath.Base(os.Args[0]) {\n" ++ cases
    ++ "default: os.Exit(64)\n}\n}\n"

def Multi.dispatch(worker: Bool, names: +List<String>) -> String:
  Multi.dispatch.with_dns(worker, names, False{})

def Multi.launcher_for(+node: Bool, +shared: Bool) -> String:
  Multi.dispatch(node && Bool.not(shared), Multi.build_entries(node, shared))

def Multi.router_entries() -> +List<String>:
  List.append(&2, String, Multi.build_entries(True{}, True{}), ["kube-router"])

def Multi.router_launcher() -> String:
  Multi.dispatch(False{}, Multi.router_entries())

def Multi.dns_launcher() -> String:
  Multi.dispatch.with_dns(False{}, Multi.router_entries(), True{})

# CoreDNS 1.14.2 coremain/run.go registers global flags in init.
# Keep that initialization local to the command using those flags.
def Multi.dns_module() -> String:
  "github.com/coredns/coredns@v1.14.2"

def Multi.dns_sum() -> String:
  "\"Sum\": \"h1:L6ECLwm4Fjg7NJamtGBFDBjk/uqvCJjfgAEhrxh5zJo=\""

def Multi.dns_mod_hash() -> String:
  "f0b793dac86aa21537b037d374112c5c50ada52a98f88ad4170ee24ce0de2feb"

def Multi.dns_sum_hash() -> String:
  "71a4d804be68b48e22ee59235733ea2a7e2127edc6c8dec2db8d00c2a21723ad"

def Multi.dns_marker() -> String:
  "coredns-1.14.2-arm64-v1\n"

def Multi.dns_run_hash() -> String:
  "7e2b3741676524fe54a369dbd77b535776366b6941386b0dc345506f9767ff6d"

def Multi.dns_run(body: String) -> String:
  String.join(K.Kine.splice(String.lines(body), 19n, 19n,
    "func init() {\n if filepath.Base(os.Args[0])!=\"coredns\" {return}"), "\n")

def Multi.launcher(node: Bool) -> String:
  Multi.launcher_for(node, False{})

def Multi.metadata(+pkg: String) -> String:
  +x = " -X k8s.io/" ++ pkg ++ "."
  x ++ "gitVersion=" ++ Multi.version() ++ x ++ "gitMajor=" ++ Multi.major() ++ x ++ "gitMinor=" ++ Multi.minor()
    ++ x ++ "gitCommit=" ++ Multi.commit() ++ x ++ "gitTreeState=dirty"
    ++ x ++ "buildDate=2026-10-27T12:02:52Z"

def Multi.ldflags(node: Bool) -> String:
  "-s -w" ++ Bool.pick(String, node, " -linkmode=internal", "")
    ++ Multi.metadata("client-go/pkg/version") ++ Multi.metadata("component-base/version")

def Multi.musl_loader() -> String:
  " -I /lib/ld-musl-aarch64.so.1"

# cgo discovers its dynamic imports with an intermediate link. Request
# a shared object so Zig 0.14 also records musl symbols there. Go links
# the executable internally and sets its interpreter via -I.
def Multi.compile_env(node: Bool, musl: Bool) -> +List<String>:
  match node:
    case True{}:
      Bool.pick(+List<String>, musl,
        ["CGO_ENABLED=1", "CC=zig cc -target aarch64-linux-musl -dynamic", "CGO_CFLAGS=-O2 -g0", "CGO_LDFLAGS=-O2 -g0 -shared"],
        ["CGO_ENABLED=1", "CC=zig cc -target aarch64-linux-gnu.2.17", "CGO_CFLAGS=-O2 -g0", "CGO_LDFLAGS=-O2 -g0"])
    case False{}:
      ["CGO_ENABLED=0"]

def Multi.role(node: Bool) -> String:
  Bool.pick(String, node, "node", "control-plane")

def Multi.base_env(work: String, +root: String, path: String) -> +List<String>:
  ["-u", "GOOS", "-u", "GOARCH", "-u", "GOWORK", "-u", "GOEXPERIMENT", "-u", "GOARM64", "-u", "GOAMD64",
     "-u", "CGO_CPPFLAGS", "-u", "CGO_CXXFLAGS", "-u", "CGO_FFLAGS",
     "GOENV=off", "GOFLAGS=", "GOTOOLCHAIN=local", "GOMAXPROCS=2", "GOMEMLIMIT=1450MiB",
     "GOROOT=" ++ root, "PATH=" ++ root ++ "/bin:" ++ path, "GOCACHE=" ++ work ++ "/objects"]

def Multi.tool_env(base: +List<String>, +arch: String, node: Bool, musl: Bool) -> +List<String>:
  target = Bool.pick(+List<String>, String.eq(arch, "native"), ["GOPROXY=off"], ["GOPROXY=off", "GOOS=linux", "GOARCH=" ++ arch])
  List.append(&2, String, base,
    List.append(&2, String, target, Multi.compile_env(node, musl)))

# kubeadm uses the generic CLI printers. Only the unused builder and
# filename flags pull in cli-runtime/resource and Kustomize. Hide these
# three files from the node build alone. kubectl needs the full package.
def Multi.node_overlay() -> String:
  +dir : String = "\"staging/src/k8s.io/cli-runtime/pkg/genericclioptions/"
  "{\"Replace\":{" ++ dir ++ "builder_flags.go\":\"\","
    ++ dir ++ "builder_flags_fake.go\":\"\"," ++ dir ++ "filename_flags.go\":\"\"}}"

def Multi.overlay_flags(node: Bool) -> +List<String>:
  Bool.pick(+List<String>, node, ["-overlay=cmd/vk8s-multicall/node.json"], [])

# For shared commands, avoid inlining across the application and its
# dependencies. Go uses the last matching flag, so the standard library
# (including the runtime) keeps the compiler's normal optimizations.
def Multi.compact_flags() -> +List<String>:
  ["-gcflags=all=-l", "-gcflags=std="]

def Multi.role_flags(node: Bool, shared: Bool) -> +List<String>:
  match shared:
    case True{}:
      Con{"-overlay=../dns/overlay.json", Multi.compact_flags()}
    case False{}:
      Multi.overlay_flags(node)

def Multi.build(env: +List<String>, src: String, exe: String, +node: Bool, +shared: Bool) -> +List<String>:
  args : +List<String> = ["go", "-C", src, "build", "-p", "1", "-mod=vendor", "-buildvcs=false", "-trimpath",
    "-tags=selinux,notest,grpcnotrace" ++ Bool.pick(String, shared, ",datadog.no_waf", ""), "-ldflags=" ++ Multi.ldflags(node) ++ Bool.pick(String, shared, FW.Firewall.ldflags() ++ Multi.musl_loader(), "")]
  List.append(&2, String, env, List.append(&2, String, args,
    List.append(&2, String, Multi.role_flags(node, shared), ["-o", exe, "./cmd/vk8s-multicall"])))

def Multi.cache(cache: String, arch: String, expected: String) -> String:
  cache ++ "/kube-" ++ Multi.version() ++ "-" ++ arch ++ "-" ++ expected

def Multi.path(+cwd: String, +p: String) -> String:
  Bool.pick(String, String.starts_with(p, "/"), p, cwd ++ "/" ++ p)

def Multi.target(+arch: String) -> Bool:
  String.eq(arch, "native") || String.eq(arch, "arm64") || String.eq(arch, "amd64")

def Multi.version_args(name: String) -> +List<String>:
  Bool.pick(+List<String>, String.eq(name, "kubectl"), ["version", "--client"], ["--version"])
