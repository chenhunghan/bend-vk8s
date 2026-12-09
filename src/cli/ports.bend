import Base

# The host ports of one vk8s home (docs/ref/isolated-instances.md; vk8s's
# own design, vcluster has no image cache, layer filler or node host).
#
# Three daemons of a home listen on fixed host ports: the image cache
# (`vk8s cache serve`, four ports from 15001), the layer filler (`vk8s
# layers serve`, 32000) and the macOS node host (16400 + k, k in 1..16).
# A second home on the same host sets other ports, so its daemons and
# clusters never reach the first home's:
#
# - VK8S_CACHE_PORT: the first of the cache's four ports (default 15001).
# - VK8S_LAYERS_PORT: the filler's port (default 32000).
# - VK8S_NODEHOST_PORT: the node host's base (default 16400).
#
# Unset (or the default itself) is the default. Any other value lies in
# 32001..32767 with its whole block (cache 4 ports, filler 1, node host
# 17 with the base): above the filler's default, below the ephemeral
# ranges of Linux (32768-60999) and macOS (49152-65535), and clear of
# the ports a cluster forwards (10000-21999, Cli.host_ports). The three
# blocks do not overlap.
#
# The first command with non-default ports writes them to ~/.vk8s/ports;
# every later command reads it and refuses other values (Ports.settle).
# ~/.vk8s/reserved-ports lists API ports another home records; create
# treats them as taken (Ports.taken).

type Ports is Data:
  Ports{cache: U32, layers: U32, nodehost: U32}

def Ports.cache_default() -> U32:
  15001

def Ports.layers_default() -> U32:
  32000

def Ports.nodehost_default() -> U32:
  16400

def Ports.default() -> Ports:
  Ports{15001, 32000, 16400}

def Ports.cache(p: Ports) -> U32:
  match p:
    case Ports{c, l, n}:
      c

def Ports.layers(p: Ports) -> U32:
  match p:
    case Ports{c, l, n}:
      l

def Ports.nodehost(p: Ports) -> U32:
  match p:
    case Ports{c, l, n}:
      n

def Ports.cache_env() -> String:
  "VK8S_CACHE_PORT"

def Ports.layers_env() -> String:
  "VK8S_LAYERS_PORT"

def Ports.nodehost_env() -> String:
  "VK8S_NODEHOST_PORT"

# The files under a home's ~/.vk8s.
def Ports.file_name() -> String:
  "ports"

def Ports.reserved_name() -> String:
  "reserved-ports"

# The range of every non-default value.
def Ports.lo() -> U32:
  32001

def Ports.hi() -> U32:
  32767

# How many ports each block holds.
def Ports.cache_size() -> U32:
  4

def Ports.nodehost_size() -> U32:
  17

# Whether the block of size ports from v lies in Ports.lo..Ports.hi.
def Ports.inside(+v: U32, +size: U32) -> Bool:
  U32.is_ge(v, Ports.lo()) && U32.is_le(v, Ports.hi()) && U32.is_le((v + (size - 1 : U32) : U32), Ports.hi())

# Whether v is a value a setting with default d and block size takes.
def Ports.accept(+v: U32, +d: U32, +size: U32) -> Bool:
  Bool.or(U32.is_eq(v, d), Ports.inside(v, size))

def Ports.range_note(+size: U32) -> String:
  "must lie in " ++ U32.show(Ports.lo()) ++ ".." ++ U32.show(Ports.hi()) ++ Bool.pick(String, U32.is_eq(size, 1), "",
    " with all its " ++ U32.show(size) ++ " ports (at most " ++ U32.show((Ports.hi() - (size - 1 : U32) : U32)) ++ ")")

def Ports.refused(+name: String, +text: String, +d: U32, +size: U32) -> String:
  name ++ "=" ++ text ++ ": a vk8s port setting " ++ Ports.range_note(size) ++ ", or be unset for the default " ++ U32.show(d)

def Ports.one.num(m: Maybe<&2, U32>, +name: String, +text: String, +d: U32, +size: U32) -> Result<&2, &2, String, U32>:
  match m:
    case None{}:
      Fail{Ports.refused(name, text, d, size)}
    case Some{+v}:
      Bool.pick(Result<&2, &2, String, U32>, Ports.accept(v, d, size), Done{v}, Fail{Ports.refused(name, text, d, size)})

def Ports.one.go(empty: Bool, +name: String, +text: String, +d: U32, +size: U32) -> Result<&2, &2, String, U32>:
  match empty:
    case True{}:
      Done{d}
    case False{}:
      Ports.one.num(U32.read(text), name, text, d, size)

# One setting's value (text, trimmed): the default when empty.
def Ports.one(+name: String, +text: String, +d: U32, +size: U32) -> Result<&2, &2, String, U32>:
  +t = String.trim(text)
  Ports.one.go(String.is_empty(t), name, t, d, size)

def Ports.last(+v: U32, +size: U32) -> U32:
  (v + (size - 1 : U32) : U32)

# Whether the blocks [a, a + m - 1] and [b, b + n - 1] share a port.
def Ports.meet(+a: U32, +m: U32, +b: U32, +n: U32) -> Bool:
  U32.is_le(a, Ports.last(b, n)) && U32.is_le(b, Ports.last(a, m))

def Ports.span(+v: U32, +size: U32) -> String:
  Bool.pick(String, U32.is_eq(size, 1), U32.show(v), U32.show(v) ++ "-" ++ U32.show(Ports.last(v, size)))

# Whether any two of the three blocks share a port.
def Ports.overlap(p: Ports) -> Bool:
  match p:
    case Ports{+c, +l, +n}:
      Ports.meet(c, Ports.cache_size(), l, 1) || Ports.meet(c, Ports.cache_size(), n, Ports.nodehost_size()) || Ports.meet(l, 1, n, Ports.nodehost_size())

def Ports.overlap_msg(p: Ports) -> String:
  match p:
    case Ports{+c, +l, +n}:
      "the vk8s port blocks overlap: image cache " ++ Ports.span(c, Ports.cache_size()) ++ " (" ++ Ports.cache_env() ++ "), layer filler "
        ++ Ports.span(l, 1) ++ " (" ++ Ports.layers_env() ++ "), node host " ++ Ports.span(n, Ports.nodehost_size()) ++ " ("
        ++ Ports.nodehost_env() ++ "); choose values in " ++ U32.show(Ports.lo()) ++ ".." ++ U32.show(Ports.hi()) ++ " whose blocks do not overlap"

def Ports.apart(+p: Ports) -> Result<&2, &2, String, Ports>:
  Bool.pick(Result<&2, &2, String, Ports>, Ports.overlap(p), Fail{Ports.overlap_msg(p)}, Done{p})

def Ports.of.n(r: Result<&2, &2, String, U32>, +c: U32, +l: U32) -> Result<&2, &2, String, Ports>:
  match r:
    case Fail{e}:
      Fail{e}
    case Done{+n}:
      Ports.apart(Ports{c, l, n})

def Ports.of.l(r: Result<&2, &2, String, U32>, +c: U32, +n: String) -> Result<&2, &2, String, Ports>:
  match r:
    case Fail{e}:
      Fail{e}
    case Done{+l}:
      Ports.of.n(Ports.one(Ports.nodehost_env(), n, Ports.nodehost_default(), Ports.nodehost_size()), c, l)

def Ports.of.c(r: Result<&2, &2, String, U32>, +l: String, +n: String) -> Result<&2, &2, String, Ports>:
  match r:
    case Fail{e}:
      Fail{e}
    case Done{+c}:
      Ports.of.l(Ports.one(Ports.layers_env(), l, Ports.layers_default(), 1), c, n)

# The ports the three settings name (VK8S_CACHE_PORT, VK8S_LAYERS_PORT,
# VK8S_NODEHOST_PORT; "" when unset), or why they are refused.
def Ports.of(+c: String, +l: String, +n: String) -> Result<&2, &2, String, Ports>:
  Ports.of.c(Ports.one(Ports.cache_env(), c, Ports.cache_default(), Ports.cache_size()), l, n)

def Ports.done(r: Result<&2, &2, String, Ports>) -> Bool:
  match r:
    case Done{p}:
      True{}
    case Fail{e}:
      False{}

# Whether the settings are taken (not refused).
def Ports.ok(+c: String, +l: String, +n: String) -> Bool:
  Ports.done(Ports.of(c, l, n))

def Ports.is_default(p: Ports) -> Bool:
  match p:
    case Ports{+c, +l, +n}:
      U32.is_eq(c, Ports.cache_default()) && U32.is_eq(l, Ports.layers_default()) && U32.is_eq(n, Ports.nodehost_default())

# ~/.vk8s/ports: one NAME=VALUE line per setting.
def Ports.file(p: Ports) -> String:
  match p:
    case Ports{+c, +l, +n}:
      Ports.cache_env() ++ "=" ++ U32.show(c) ++ "\n" ++ Ports.layers_env() ++ "=" ++ U32.show(l) ++ "\n" ++ Ports.nodehost_env() ++ "="
        ++ U32.show(n) ++ "\n"

# The settings as one line, for messages.
def Ports.show(p: Ports) -> String:
  match p:
    case Ports{+c, +l, +n}:
      Ports.cache_env() ++ "=" ++ U32.show(c) ++ " " ++ Ports.layers_env() ++ "=" ++ U32.show(l) ++ " " ++ Ports.nodehost_env() ++ "=" ++ U32.show(n)

def Ports.line.pick(hit: Bool, +v: String, more: String) -> String:
  match hit:
    case True{}:
      v
    case False{}:
      more

def Ports.line(ls: +List<String>, +name: String) -> String:
  match ls:
    case Nil{}:
      ""
    case Con{+l, t}:
      Ports.line.pick(String.starts_with(String.trim(l), name ++ "="), String.drop(String.trim(l), Nat.add(String.length(name), 1n)), Ports.line(t, name))

# NAME's value in a NAME=VALUE file ("" when it has no line).
def Ports.get(+text: String, +name: String) -> String:
  Ports.line(String.lines(text), name)

def Ports.agree.num(m: Maybe<&2, U32>, +v: U32) -> Bool:
  match m:
    case None{}:
      False{}
    case Some{x}:
      U32.is_eq(x, v)

# Whether a setting (text, "" when unset) agrees with the home's value v.
def Ports.agree(+text: String, +v: U32) -> Bool:
  +t = String.trim(text)
  String.is_empty(t) || Ports.agree.num(U32.read(t), v)

def Ports.mismatch(+name: String, +v: U32, +path: String, +p: Ports) -> String:
  "this home uses ports " ++ Ports.show(p) ++ " (" ++ path ++ "); unset " ++ name ++ " or set it to " ++ U32.show(v)

def Ports.held.go(ok: Bool, +msg: String, rest: Result<&2, &2, String, Ports>) -> Result<&2, &2, String, Ports>:
  match ok:
    case True{}:
      rest
    case False{}:
      Fail{msg}

# The home's ports p, unless a setting names others.
def Ports.held(+c: String, +l: String, +n: String, +path: String, +p: Ports) -> Result<&2, &2, String, Ports>:
  Ports.held.go(Ports.agree(c, Ports.cache(p)), Ports.mismatch(Ports.cache_env(), Ports.cache(p), path, p),
    Ports.held.go(Ports.agree(l, Ports.layers(p)), Ports.mismatch(Ports.layers_env(), Ports.layers(p), path, p),
      Ports.held.go(Ports.agree(n, Ports.nodehost(p)), Ports.mismatch(Ports.nodehost_env(), Ports.nodehost(p), path, p), Done{p})))

def Ports.settle.file(r: Result<&2, &2, String, Ports>, +c: String, +l: String, +n: String, +path: String) -> Result<&2, &2, String, Ports>:
  match r:
    case Fail{e}:
      Fail{path ++ ": " ++ e}
    case Done{+p}:
      Ports.held(c, l, n, path, p)

def Ports.settle.go(have: Bool, +c: String, +l: String, +n: String, +path: String, +text: String) -> Result<&2, &2, String, Ports>:
  match have:
    case False{}:
      Ports.of(c, l, n)
    case True{}:
      Ports.settle.file(Ports.of(Ports.get(text, Ports.cache_env()), Ports.get(text, Ports.layers_env()), Ports.get(text, Ports.nodehost_env())),
        c, l, n, path)

# A command's ports: the settings c, l, n ("" when unset) when the home
# has no ports file (have), else the file's (text, at path), which a
# setting may repeat but not change.
def Ports.settle(+c: String, +l: String, +n: String, have: Bool, +path: String, +text: String) -> Result<&2, &2, String, Ports>:
  Ports.settle.go(have, c, l, n, path, text)

# Whether the command writes the ports file: the home has none yet and
# its ports are not the defaults.
def Ports.write_due(have: Bool, p: Ports) -> Bool:
  Bool.not(have) && Bool.not(Ports.is_default(p))

# --- Reserved API ports: ~/.vk8s/reserved-ports, one port per line,
# written by a test harness from another home's cluster.env files.

def Ports.reserved.keep(m: Maybe<&2, U32>, rest: List<&2, U32>) -> List<&2, U32>:
  match m:
    case None{}:
      rest
    case Some{v}:
      Con{v, rest}

def Ports.reserved.go(ls: +List<String>) -> List<&2, U32>:
  match ls:
    case Nil{}:
      Nil{}
    case Con{+l, t}:
      Ports.reserved.keep(U32.read(String.trim(l)), Ports.reserved.go(t))

# The ports the file lists; a line that is not a number does not count.
def Ports.reserved(+text: String) -> List<&2, U32>:
  Ports.reserved.go(String.lines(text))

def Ports.has(xs: List<&2, U32>, +p: U32) -> Bool:
  match xs:
    case Nil{}:
      False{}
    case Con{x, t}:
      U32.is_eq(x, p) || Ports.has(t, p)

# Whether create may not pick API port p: a cluster of this home records
# it (rec), or the reserved-ports file (text) lists it.
def Ports.taken(rec: Bool, +text: String, +p: U32) -> Bool:
  rec || Ports.has(Ports.reserved(text), p)

# The image cache's addresses, for messages: 127.0.0.1:15001-15004.
def Ports.cache_span(+base: U32) -> String:
  "127.0.0.1:" ++ Ports.span(base, Ports.cache_size())
