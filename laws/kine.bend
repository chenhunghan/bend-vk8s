import Base
import ../src/guest/kine.bend as K

# Proposed: vk8s packages Kine only for the embedded endpoint of
# vcluster pkg/k8s/k8s.go StartKineWithDone. See Plan.kine_args.base.
law kine.sqlite:
  {K.Kine.registration() == "package endpoint\n\nimport _ \"github.com/k3s-io/kine/pkg/drivers/sqlite\"\n" : String}

# A missing or unpinned compiler preserves the supplied executable.
law kine.no_compiler:
  {K.Kine.output("") == "" : String}

law kine.unknown_compiler:
  {K.Kine.output("0.18.0") == "" : String}

# Proposed: keep ordinary handling intact and activate progress on demand.
law kine.progress:
  {K.Kine.watch_line("w.Progress(ws.Context())") == "\t\t\tbroadcast()\nw.Progress(ws.Context())" : String}

law kine.create:
  {K.Kine.watch_line("w.Create(ws.Context(), cr)") == "\t\t\tif cr.ProgressNotify { periodic() }\nw.Create(ws.Context(), cr)" : String}

# Proposed: pkg/broadcaster/broadcaster.go and pkg/logstructured/sqllog/sql.go
# each queue 100 batches. One more can be held by the forwarding goroutine.
law kine.watch_capacity:
  {K.Kine.watch_buffer() == (100 + 100 + 1 : U32) : U32}

# Proposed: the SQLite adaptations replace one line at a time.
# An edit to the middle line leaves both surrounding lines intact.
law kine.splice_one:
  for +before: String
  for old: String
  for +after: String
  for +body: String
  {K.Kine.splice([before, old, after], 2n, 2n, body) == [before, body, after] : +List<String>}

# Proposed: only the local SQLite address in Plan.kine_sock is eligible.
law kine.factory_socket:
  {K.Kine.factory_socket() == "unix:///var/lib/vcluster/kine.sock" : String}

# Proposed: an unknown compiler must never select the shared store binary.
law kine.ctl.no_compiler:
  {K.Kine.ctl_output("") == "" : String}

law kine.ctl.unknown_compiler:
  {K.Kine.ctl_output("0.18.0") == "" : String}
