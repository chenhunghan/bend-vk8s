import Base
import ../src/guest/proxy_entry.bend as PX
import ../src/guest/firewall.bend as F
import ../src/guest/containerd.bend as D
import ../src/guest/cni.bend as C
import ../src/guest/kine.bend as K
import ../src/guest/multicall.bend as M

# The caller owns a new private work directory and its cleanup. Commands
# run with literal argv entries. No shell evaluates paths or Go source.
def MC.argv(xs: +List<String>) -> List<String>:
  match xs:
    case Nil{}:
      []
    case Con{h, t}:
      Con{h, MC.argv(t)}

def MC.result(prog: String, r: U32 & (String & String)) -> IO(String):
  match r:
    case (0, (out, err)):
      IO.pure(String, out)
    case (st, (out, err)):
      IO.die(String, 1, prog ++ " failed (" ++ U32.show(st) ++ "): " ++ err ++ out)

def MC.run(+prog: String, args: +List<String>) -> IO(String):
  do IO<String>:
    r : U32 & (String & String) <- IO.try(U32 & (String & String), Process.run(prog, MC.argv(args), "", 1048576, 3600000))
    MC.result(prog, r)

def MC.optional.got(r: Result<&1, &1, U32 & String, U32 & (String & String)>) -> Maybe<&2, String>:
  match r:
    case Done{(0, (out, err))}:
      Some{String.trim(out)}
    case _:
      None{}

def MC.optional(prog: String, args: +List<String>) -> IO(Maybe<&2, String>):
  do IO<Maybe<&2, String>>:
    r : Result<&1, &1, U32 & String, U32 & (String & String)> <- Process.run(prog, MC.argv(args), "", 65536, 30000)
    return MC.optional.got(r)

def MC.exists(path: String) -> IO(Bool):
  do IO<Bool>:
    r : Maybe<&2, String> <- MC.optional("test", ["-f", path])
    return Maybe.is_some(&2, String, r)

def MC.check(ok: Bool, why: String) -> IO(Unit):
  match ok:
    case True{}:
      IO.pure(Unit, Unit{})
    case False{}:
      IO.die(Unit, 1, why)

def MC.digest(r: Maybe<&2, String>, file: String) -> IO(String):
  match r:
    case Some{hash}:
      IO.pure(String, hash)
    case None{}:
      MC.run("sha256sum", [file])

def MC.hash(+file: String) -> IO(String):
  do IO<String>:
    r : Maybe<&2, String> <- MC.optional("shasum", ["-a", "256", file])
    MC.digest(r, file)

def MC.verify(file: String, +expected: String, label: String) -> IO(Unit):
  do IO<Unit>:
    +hash : String <- MC.hash(file)
    MC.check(String.starts_with(hash, expected ++ " "), "unexpected SHA-256 for " ++ label ++ ", expected " ++ expected ++ ", got " ++ hash)

def MC.close(pair: File & Result<&1, &1, U32 & String, Unit>) -> IO(Unit):
  (g, r) = pair
  do IO<Unit>:
    File.close(g)
    IO.pass(Unit, r)

def MC.write(path: String, text: String) -> IO(Unit):
  do IO<Unit>:
    f : File <- IO.try(File, File.open(path, "w"))
    pair : File & Result<&1, &1, U32 & String, Unit> <- File.write(f, text)
    MC.close(pair)

def MC.entry(+file: String, +dest: String, output: String, i: U32) -> IO(Unit):
  do IO<Unit>:
    body : String <- MC.run("cat", [file])
    +entry : String = M.Multi.adapt(body, i)
    MC.check(Bool.not(String.is_empty(entry)), "review changed upstream entry point " ++ file)
    _ : String <- MC.run("mkdir", [dest])
    MC.write(dest ++ "/" ++ output, entry)

def MC.entries(names: +List<String>, +i: U32, +src: String, +cmd: String) -> IO(Unit):
  match names:
    case Nil{}:
      IO.pure(Unit, Unit{})
    case Con{+name, t}:
      do IO<Unit>:
        +dest : String = cmd ++ "/" ++ M.Multi.entry(i)
        +file : String = src ++ "/cmd/" ++ name ++ "/" ++ M.Multi.source(name)
        MC.entry(file, dest, "entry.go", i)
        MC.entries(t, (i + 1 : U32), src, cmd)

def MC.source(have: Bool, +archive: String) -> IO(Unit):
  match have:
    case True{}:
      IO.pure(Unit, Unit{})
    case False{}:
      do IO<Unit>:
        _ : String <- MC.run("curl", ["-fsSL", "--retry", "3", "-o", archive,
          "https://codeload.github.com/kubernetes/kubernetes/tar.gz/" ++ M.Multi.commit()])
        IO.pure(Unit, Unit{})

def MC.extract(done: Bool, +work: String, +archive: String) -> IO(Unit):
  match done:
    case True{}:
      IO.pure(Unit, Unit{})
    case False{}:
      do IO<Unit>:
        MC.verify(archive, M.Multi.source_hash(), archive)
        _ : String <- MC.run("tar", ["-xzf", archive, "-C", work])
        IO.pure(Unit, Unit{})

def MC.compiler.for(+compiler: String, work: String) -> IO(+List<String>):
  do IO<+List<String>>:
    path : String <- IO.try(String, IO.get_env("PATH"))
    goroot : String <- MC.run("env", ["GOENV=off", "GOWORK=off", "GOTOOLCHAIN=" ++ compiler, "go", "env", "GOROOT"])
    +env : +List<String> = M.Multi.base_env(work, String.trim(goroot), path)
    +ver : String <- MC.run("env", List.append(&2, String, env, ["go", "version"]))
    MC.check(String.starts_with(ver, "go version " ++ compiler ++ " "), "unexpected compiler " ++ ver)
    return env

def MC.compiler(work: String) -> IO(+List<String>):
  MC.compiler.for(M.Multi.go(), work)

def MC.adapt(+path: String, hash: String, adapt: String -> String) -> IO(Unit):
  do IO<Unit>:
    MC.verify(path, hash, path)
    body : String <- MC.run("cat", [path])
    MC.write(path, adapt(body))

# The worker build can reuse this tree. Restore the upstream files
# immediately after compiling the control plane.
def MC.control_sources(node: Bool, restore: Bool, +src: String) -> IO(Unit):
  match node restore:
    case True{} _:
      IO.pure(Unit, Unit{})
    case False{} False{}:
      do IO<Unit>:
        MC.verify(src ++ M.Multi.english_path("default"), M.Multi.english_default_hash(), "kubectl default translations")
        MC.verify(src ++ M.Multi.english_path("en_US"), M.Multi.english_us_hash(), "kubectl en_US translations")
        +path : String = src ++ K.Kine.factory_path()
        _ : String <- MC.run("cp", [path, path ++ ".original"])
        MC.adapt(path, K.Kine.factory_hash(), K.Kine.factory)
        +registry : String = src ++ M.Multi.fake_path(True{})
        +clients : String = src ++ M.Multi.fake_path(False{})
        _ : String <- MC.run("cp", [registry, registry ++ ".original"])
        _ : String <- MC.run("cp", [clients, clients ++ ".original"])
        MC.adapt(registry, M.Multi.fake_hash(True{}), M.Multi.fake_register)
        MC.adapt(clients, M.Multi.fake_hash(False{}), M.Multi.fake_clients)
        +i18n : String = src ++ M.Multi.i18n_path()
        _ : String <- MC.run("cp", [i18n, i18n ++ ".original"])
        MC.adapt(i18n, M.Multi.i18n_hash(), M.Multi.i18n)
        +routes : String = src ++ M.Multi.route_path()
        _ : String <- MC.run("cp", [routes, routes ++ ".original"])
        MC.adapt(routes, M.Multi.route_hash(), M.Multi.routes)
        +installer : String = src ++ M.Multi.installer_path()
        _ : String <- MC.run("cp", [installer, installer ++ ".original"])
        MC.adapt(installer, M.Multi.installer_hash(), M.Multi.installer)
        +mux : String = src ++ M.Multi.mux_path()
        _ : String <- MC.run("cp", [mux, mux ++ ".original"])
        MC.adapt(mux, M.Multi.mux_hash(), M.Multi.mux)
        +schema : String = src ++ M.Multi.schema_path()
        _ : String <- MC.run("cp", [schema, schema ++ ".original"])
        MC.adapt(schema, M.Multi.schema_hash(), M.Multi.schemas)
        +static : String = src ++ M.Multi.static_path()
        _ : String <- MC.run("cp", [static, static ++ ".original"])
        MC.adapt(static, M.Multi.static_hash(), M.Multi.v2_routes)
        +v2 : String = src ++ M.Multi.v2_path()
        _ : String <- MC.run("cp", [v2, v2 ++ ".original"])
        MC.adapt(v2, M.Multi.v2_hash(), M.Multi.v2_handler)
        +b2 : String = src ++ M.Multi.builder_path(False{})
        +b3 : String = src ++ M.Multi.builder_path(True{})
        _ : String <- MC.run("cp", [b2, b2 ++ ".original"])
        MC.adapt(b2, M.Multi.builder_hash(False{}), M.Multi.builder2)
        _ : String <- MC.run("cp", [b3, b3 ++ ".original"])
        MC.adapt(b3, M.Multi.builder_hash(True{}), M.Multi.builder3)
        +tables : String = src ++ M.Multi.printers_path(False{})
        _ : String <- MC.run("cp", [tables, tables ++ ".original"])
        MC.adapt(tables, M.Multi.printers_hash(False{}), M.Multi.printers)
        +internal : String = src ++ M.Multi.printers_path(True{})
        _ : String <- MC.run("cp", [internal, internal ++ ".original"])
        MC.adapt(internal, M.Multi.printers_hash(True{}), M.Multi.internal_printers)
        +policy : String = src ++ M.Multi.policy_helper()
        +queue : String = src ++ M.Multi.queue_helper()
        _ : String <- MC.run("mv", [policy, policy ++ ".original"])
        _ : String <- MC.run("mv", [queue, queue ++ ".original"])
        IO.pure(Unit, Unit{})
    case False{} True{}:
      do IO<Unit>:
        +path : String = src ++ K.Kine.factory_path()
        _ : String <- MC.run("mv", [path ++ ".original", path])
        +registry : String = src ++ M.Multi.fake_path(True{})
        +clients : String = src ++ M.Multi.fake_path(False{})
        _ : String <- MC.run("mv", [registry ++ ".original", registry])
        _ : String <- MC.run("mv", [clients ++ ".original", clients])
        +i18n : String = src ++ M.Multi.i18n_path()
        _ : String <- MC.run("mv", [i18n ++ ".original", i18n])
        +routes : String = src ++ M.Multi.route_path()
        _ : String <- MC.run("mv", [routes ++ ".original", routes])
        +installer : String = src ++ M.Multi.installer_path()
        _ : String <- MC.run("mv", [installer ++ ".original", installer])
        +mux : String = src ++ M.Multi.mux_path()
        _ : String <- MC.run("mv", [mux ++ ".original", mux])
        +schema : String = src ++ M.Multi.schema_path()
        _ : String <- MC.run("mv", [schema ++ ".original", schema])
        +static : String = src ++ M.Multi.static_path()
        _ : String <- MC.run("mv", [static ++ ".original", static])
        +v2 : String = src ++ M.Multi.v2_path()
        _ : String <- MC.run("mv", [v2 ++ ".original", v2])
        +b2 : String = src ++ M.Multi.builder_path(False{})
        +b3 : String = src ++ M.Multi.builder_path(True{})
        _ : String <- MC.run("mv", [b2 ++ ".original", b2])
        _ : String <- MC.run("mv", [b3 ++ ".original", b3])
        +tables : String = src ++ M.Multi.printers_path(False{})
        _ : String <- MC.run("mv", [tables ++ ".original", tables])
        +internal : String = src ++ M.Multi.printers_path(True{})
        _ : String <- MC.run("mv", [internal ++ ".original", internal])
        +policy : String = src ++ M.Multi.policy_helper()
        +queue : String = src ++ M.Multi.queue_helper()
        _ : String <- MC.run("mv", [policy ++ ".original", policy])
        _ : String <- MC.run("mv", [queue ++ ".original", queue])
        IO.pure(Unit, Unit{})

def MC.node_overlay(node: Bool, cmd: String) -> IO(Unit):
  match node:
    case True{}:
      MC.write(cmd ++ "/node.json", M.Multi.node_overlay())
    case False{}:
      IO.pure(Unit, Unit{})

def MC.shared_file(restore: Bool, +path: String, hash: String, adapt: String -> String) -> IO(Unit):
  match restore:
    case True{}:
      do IO<Unit>:
        _ : String <- MC.run("mv", [path ++ ".original", path])
        IO.pure(Unit, Unit{})
    case False{}:
      do IO<Unit>:
        _ : String <- MC.run("cp", [path, path ++ ".original"])
        MC.adapt(path, hash, adapt)

def MC.kubelet_sources(+restore: Bool, +src: String) -> IO(Unit):
  do IO<Unit>:
    MC.shared_file(restore, src ++ "/pkg/kubelet/pleg/generic.go", M.Multi.pleg_hash(), M.Multi.pleg)
    MC.shared_file(restore, src ++ "/vendor/github.com/opencontainers/cgroups/file.go", M.Multi.cgroup_hash(), M.Multi.cgroup_read)
    MC.shared_file(restore, src ++ "/vendor/github.com/google/cadvisor/container/common/helpers.go", M.Multi.cadvisor_hash(), M.Multi.cadvisor_read)
    +dir : String = src ++ M.Multi.vol_dir()
    MC.shared_file(restore, dir ++ "cache/actual_state_of_world.go", M.Multi.actual_hash(), M.Multi.actual_volumes)
    MC.shared_file(restore, dir ++ "cache/desired_state_of_world.go", M.Multi.desired_hash(), M.Multi.desired_volumes)
    MC.shared_file(restore, dir ++ "reconciler/reconciler_common.go", M.Multi.reconcile_hash(), M.Multi.reconcile_volumes)
    MC.shared_file(restore, dir ++ "populator/desired_state_of_world_populator.go", M.Multi.populator_hash(), M.Multi.populate_volumes)

def MC.shared_sources(shared: Bool, restore: Bool, +src: String) -> IO(Unit):
  match shared restore:
    case False{} _:
      IO.pure(Unit, Unit{})
    case True{} False{}:
      do IO<Unit>:
        +server : String = src ++ M.Multi.server_path()
        +path : String = src ++ M.Multi.informer_path()
        _ : String <- MC.run("cp", [server, server ++ ".original"])
        MC.adapt(server, M.Multi.server_hash(), M.Multi.server)
        _ : String <- MC.run("cp", [path, path ++ ".original"])
        MC.adapt(path, M.Multi.informer_hash(), M.Multi.informer)
        +queue : String = src ++ M.Multi.workqueue_path()
        _ : String <- MC.run("cp", [queue, queue ++ ".original"])
        MC.adapt(queue, M.Multi.workqueue_hash(), M.Multi.workqueue)
        +delay : String = src ++ M.Multi.delay_path()
        _ : String <- MC.run("cp", [delay, delay ++ ".original"])
        MC.adapt(delay, M.Multi.delay_hash(), M.Multi.delays)
        +pods : String = src ++ M.Multi.pod_mounts_path()
        _ : String <- MC.run("cp", [pods, pods ++ ".original"])
        MC.adapt(pods, M.Multi.pod_mounts_hash(), M.Multi.pod_mounts)
        MC.kubelet_sources(False{}, src)
    case True{} True{}:
      do IO<Unit>:
        +server : String = src ++ M.Multi.server_path()
        +path : String = src ++ M.Multi.informer_path()
        _ : String <- MC.run("mv", [server ++ ".original", server])
        +queue : String = src ++ M.Multi.workqueue_path()
        +delay : String = src ++ M.Multi.delay_path()
        +pods : String = src ++ M.Multi.pod_mounts_path()
        MC.kubelet_sources(True{}, src)
        _ : String <- MC.run("mv", [pods ++ ".original", pods])
        _ : String <- MC.run("mv", [delay ++ ".original", delay])
        _ : String <- MC.run("mv", [queue ++ ".original", queue])
        _ : String <- MC.run("mv", [path ++ ".original", path])
        IO.pure(Unit, Unit{})

def MC.proxy_sources(shared: Bool, restore: Bool, +src: String) -> IO(Unit):
  match shared restore:
    case False{} _:
      IO.pure(Unit, Unit{})
    case True{} False{}:
      do IO<Unit>:
        +addon : String = src ++ "/cmd/kubeadm/app/phases/addons/proxy/"
        _ : String <- MC.run("cp", [addon ++ "proxy.go", addon ++ "proxy.go.original"])
        MC.verify(addon ++ "manifests.go", PX.Proxy.manifest_hash(), "kubeadm proxy template")
        MC.verify(addon ++ "proxy.go", PX.Proxy.source_hash(), "kubeadm proxy installer")
        body : String <- MC.run("cat", [addon ++ "proxy.go"])
        manifest : String <- MC.run("cat", [addon ++ "manifests.go"])
        MC.write(addon ++ "proxy.go", PX.Proxy.source(body, manifest))
    case True{} True{}:
      do IO<Unit>:
        +path : String = src ++ "/cmd/kubeadm/app/phases/addons/proxy/proxy.go"
        _ : String <- MC.run("mv", [path ++ ".original", path])
        IO.pure(Unit, Unit{})

def MC.command_sources(+node: Bool, +shared: Bool, +src: String, +cmd: String) -> IO(Unit):
  do IO<Unit>:
    _ : String <- MC.run("mkdir", [cmd])
    MC.entries(M.Multi.build_entries(node, shared), 0, src, cmd)
    MC.write(cmd ++ "/main.go", M.Multi.launcher_for(node, shared))
    MC.node_overlay(node && Bool.not(shared), cmd)

def MC.firewall.source(+work: String, +archive: String) -> IO(Unit):
  do IO<Unit>:
    MC.verify(archive, F.Firewall.archive(), archive)
    _ : String <- MC.run("tar", ["-xzf", archive, "-C", work])
    +src : String = work ++ "/kube-router-" ++ F.Firewall.commit()
    MC.adapt(src ++ "/pkg/cmd/kube-router.go", F.Firewall.command(), F.Firewall.adapt)

def MC.router.dep(+work: String, +vendor: String, +mod: String, +ver: String, hash: String) -> IO(Unit):
  do IO<Unit>:
    +zip : String = work ++ "/" ++ ver ++ ".zip"
    _ : String <- MC.run("curl", ["-fsSL", "--retry", "3", "-o", zip,
      "https://proxy.golang.org/github.com/" ++ mod ++ "/@v/" ++ ver ++ ".zip"])
    MC.verify(zip, hash, mod)
    _ : String <- MC.run("python3", ["-m", "zipfile", "-e", zip, work])
    _ : String <- MC.run("mv", [work ++ "/github.com/" ++ mod ++ "@" ++ ver, vendor ++ "/" ++ mod])
    IO.pure(Unit, Unit{})

# Only a combined build needs the additional vendor entries. Keep the
# Kubernetes-only proxy-source fixture offline and the role trees reusable.
def MC.router.sources(shared: Bool, restore: Bool, +work: String, +src: String, +cmd: String) -> IO(Unit):
  match shared restore:
    case False{} _:
      IO.pure(Unit, Unit{})
    case True{} False{}:
      do IO<Unit>:
        +vendor : String = src ++ "/vendor/github.com"
        +modules : String = src ++ "/vendor/modules.txt"
        +router : String = vendor ++ "/cloudnativelabs/kube-router/v2"
        +archive : String = work ++ "/kube-router.tgz"
        _ : String <- MC.run("curl", ["-fsSL", "--retry", "3", "-o", archive,
          "https://codeload.github.com/cloudnativelabs/kube-router/tar.gz/" ++ F.Firewall.commit()])
        MC.firewall.source(work, archive)
        _ : String <- MC.run("mkdir", ["-p", vendor ++ "/cloudnativelabs/kube-router", vendor ++ "/coreos", vendor ++ "/hashicorp"])
        _ : String <- MC.run("mv", [work ++ "/kube-router-" ++ F.Firewall.commit(), router])
        # Only the routing code uses the Base64String YAML decoder.
        _ : String <- MC.run("mv", [router ++ "/pkg/utils/base64.go", router ++ "/base64.go.unused"])
        MC.router.dep(work, vendor, "coreos/go-iptables", "v0.8.0", F.Firewall.iptables())
        MC.router.dep(work, vendor, "hashicorp/go-version", "v1.9.0", F.Firewall.version_hash())
        _ : String <- MC.run("mv", [modules, modules ++ ".original"])
        body : String <- MC.run("cat", [modules ++ ".original"])
        MC.write(modules, body ++ F.Firewall.modules())
        +entry : String = router ++ "/cmd/kube-router/kube-router.go"
        MC.adapt(entry, F.Firewall.entry_hash(), F.Firewall.entry)
        MC.entry(entry, cmd ++ "/" ++ M.Multi.entry(7), "entry.go", 7)
        MC.write(cmd ++ "/main.go", M.Multi.router_launcher())
    case True{} True{}:
      do IO<Unit>:
        +vendor : String = src ++ "/vendor/github.com"
        +modules : String = src ++ "/vendor/modules.txt"
        +router : String = vendor ++ "/cloudnativelabs/kube-router/v2"
        _ : String <- MC.run("mv", [modules ++ ".original", modules])
        _ : String <- MC.run("rm", ["-rf", router, vendor ++ "/coreos/go-iptables", vendor ++ "/hashicorp/go-version"])
        IO.pure(Unit, Unit{})

def MC.dns.entry(+source: String, +dir: String) -> IO(Unit):
  do IO<Unit>:
    MC.verify(source, M.Multi.dns_run_hash(), "CoreDNS coremain/run.go")
    body : String <- MC.run("cat", [source])
    _ : String <- MC.run("mkdir", [dir])
    MC.write(dir ++ "/run.go", M.Multi.dns_run(body))
    MC.write(dir ++ "/main.go", M.Multi.dns_launcher())

# Select dependencies using the upstream non-cgo Linux build. The final
# cgo build keeps Kubernetes' existing packages wherever the graphs overlap.
def MC.dns.sources(shared: Bool, +work: String, +src: String, +env: +List<String>) -> IO(Unit):
  match shared:
    case False{}:
      IO.pure(Unit, Unit{})
    case True{}:
      do IO<Unit>:
        +dir : String = work ++ "/dns"
        _ : String <- MC.run("mkdir", [dir])
        +go : +List<String> = List.append(&2, String, env, ["GOWORK=off", "GOOS=linux", "GOARCH=arm64", "CGO_ENABLED=0", "go", "-C"])
        info : String <- MC.run("env", List.append(&2, String, go, [dir, "mod", "download", "-json", M.Multi.dns_module()]))
        MC.check(String.contains(info, M.Multi.dns_sum()), "unexpected CoreDNS module checksum")
        path : String <- MC.run("env", List.append(&2, String, go, [dir, "env", "GOMODCACHE"]))
        +cache : String = String.trim(path)
        +core : String = cache ++ "/" ++ M.Multi.dns_module()
        MC.verify(core ++ "/go.mod", M.Multi.dns_mod_hash(), "CoreDNS go.mod")
        MC.verify(core ++ "/go.sum", M.Multi.dns_sum_hash(), "CoreDNS go.sum")
        MC.dns.entry(core ++ "/coremain/run.go", dir ++ "/entry")
        packages : String <- MC.run("env", List.append(&2, String, go, [core, "list", "-mod=readonly", "-p", "1", "-deps",
          "-f", "{{if not .Standard}}{{.ImportPath}} {{.Dir}}{{end}}", "."]))
        MC.write(dir ++ "/packages", packages)
        _ : String <- MC.run("python3", ["scripts/guest/dns-overlay.py", src, cache, dir])
        IO.pure(Unit, Unit{})

def MC.build(+work: String, +archive: String, +arch: String, +node: Bool, +shared: Bool, +exe: String) -> IO(Unit):
  do IO<Unit>:
    +src : String = work ++ "/kubernetes-" ++ M.Multi.commit()
    +cmd : String = src ++ "/cmd/vk8s-multicall"
    extracted : Bool <- MC.exists(src ++ "/go.mod")
    MC.extract(extracted, work, archive)
    MC.command_sources(node, shared, src, cmd)
    MC.router.sources(shared, False{}, work, src, cmd)
    +base : +List<String> <- MC.compiler(work)
    MC.dns.sources(shared, work, src, base)
    env : +List<String> = M.Multi.tool_env(base, arch, node, shared)
    MC.proxy_sources(shared, False{}, src)
    MC.shared_sources(shared, False{}, src)
    MC.control_sources(node && Bool.not(shared), False{}, src)
    _ : String <- MC.run("env", M.Multi.build(env, src, exe, node, shared))
    MC.control_sources(node && Bool.not(shared), True{}, src)
    MC.proxy_sources(shared, True{}, src)
    MC.shared_sources(shared, True{}, src)
    MC.router.sources(shared, True{}, work, src, cmd)
    _ : String <- MC.run("mv", [cmd, work ++ "/entry-" ++ M.Multi.role(node)])
    IO.pure(Unit, Unit{})

def MC.links(names: +List<String>, +dir: String, +first: String) -> IO(Unit):
  match names:
    case Nil{}:
      IO.pure(Unit, Unit{})
    case Con{name, t}:
      do IO<Unit>:
        _ : String <- MC.run("ln", ["-s", first, dir ++ "/" ++ name])
        MC.links(t, dir, first)

# Advertise the paired entry point only beside the verified executable.
def MC.marker(control: Bool, dir: String) -> IO(Unit):
  match control:
    case True{}:
      MC.write(dir ++ "/vk8s-paired-v1", "vk8s-paired-v1\n")
    case False{}:
      IO.pure(Unit, Unit{})

def MC.stage(names: +List<String>, +binary: String, +dir: String, expected: String) -> IO(Unit):
  match names:
    case Nil{}:
      IO.die(Unit, 1, "empty command set")
    case Con{+name, t}:
      do IO<Unit>:
        +dest : String = dir ++ "/" ++ name
        _ : String <- MC.run("mkdir", ["-p", dir])
        _ : String <- MC.run("cp", [binary, dest])
        MC.verify(dest, expected, binary)
        _ : String <- MC.run("chmod", ["755", dest])
        MC.links(t, dir, name)
        MC.marker(String.eq(name, "kube-apiserver"), dir)

def MC.prepare(hit: Bool, +work: String, +node: Bool, shared: Bool, +bin: String, hash: String) -> IO(Unit):
  match hit:
    case True{}:
      MC.stage(M.Multi.commands(node), bin, work ++ "/bin/" ++ M.Multi.role(node), hash)
    case False{}:
      do IO<Unit>:
        +archive : String = work ++ "/src.tgz"
        have : Bool <- MC.exists(archive)
        MC.source(have, archive)
        +exe : String = work ++ "/" ++ M.Multi.role(node) ++ ".exe"
        MC.build(work, archive, "arm64", node, shared, exe)
        MC.stage(M.Multi.commands(node), exe, work ++ "/bin/" ++ M.Multi.role(node), hash)
        _ : String <- MC.run("mv", [exe, bin])
        IO.pure(Unit, Unit{})

def MC.all(names: +List<String>, +root: String) -> IO(Bool):
  match names:
    case Nil{}:
      IO.pure(Bool, True{})
    case Con{name, t}:
      do IO<Bool>:
        ok : Bool <- MC.exists(root ++ "/" ++ name)
        rest : Bool <- MC.all(t, root)
        return ok && rest

# Both the package builder and the native watch tests use this exact tree.
def MC.kine.source(+work: String, +archive: String) -> IO(Unit):
  do IO<Unit>:
    +src : String = work ++ "/kine-" ++ K.Kine.commit()
    MC.verify(archive, K.Kine.source_hash(), archive)
    _ : String <- MC.run("tar", ["-xzf", archive, "-C", work])
    MC.write(src ++ "/pkg/endpoint/init.go", K.Kine.registration())
    MC.adapt(src ++ "/pkg/drivers/generic/generic.go", K.Kine.generic_hash(), K.Kine.generic)
    MC.adapt(src ++ "/pkg/drivers/sqlite/sqlite.go", K.Kine.sqlite_hash(), K.Kine.sqlite)
    MC.adapt(src ++ "/pkg/server/watch.go", K.Kine.watch_hash(), K.Kine.watch)
    MC.adapt(src ++ "/pkg/broadcaster/broadcaster.go", K.Kine.broadcaster_hash(), K.Kine.broadcaster)
    MC.adapt(src ++ "/pkg/logstructured/sqllog/sql.go", K.Kine.sqllog_hash(), K.Kine.sqllog)

def MC.kine.unpack(+work: String, archive: String) -> IO(Unit):
  do IO<Unit>:
    _ : String <- MC.run("mkdir", [work])
    MC.kine.source(work, archive)
    MC.write(work ++ "/cflags", K.Kine.cflags())

# Resolve for the guest target even when preparing native integration
# tests. Check the module graph and sums before the read-only build.
def MC.kine.ctl(pair: Bool, +src: String, +env: +List<String>) -> IO(Unit):
  match pair:
    case False{}:
      IO.pure(Unit, Unit{})
    case True{}:
      do IO<Unit>:
        MC.adapt(src ++ "/main.go", K.Kine.ctl_main_hash(), K.Kine.ctl_main)
        _ : String <- MC.run("env", K.Kine.ctl_modules(env, src))
        _ : String <- MC.run("env", K.Kine.ctl_resolve(env, src))
        MC.verify(src ++ "/go.mod", K.Kine.ctl_mod_hash(), "Kine with etcdctl go.mod")
        MC.verify(src ++ "/go.sum", K.Kine.ctl_sum_hash(), "Kine with etcdctl go.sum")

def MC.kine.ctl_source(+work: String, archive: String) -> IO(Unit):
  do IO<Unit>:
    MC.kine.unpack(work, archive)
    env : +List<String> <- MC.compiler(work)
    MC.kine.ctl(True{}, work ++ "/kine-" ++ K.Kine.commit(), env)

def MC.kine.build(pair: Bool, +work: String, exe: String) -> IO(Unit):
  do IO<Unit>:
    +archive : String = work ++ "/kine.tgz"
    +src : String = work ++ "/kine-" ++ K.Kine.commit()
    _ : String <- MC.run("curl", ["-fsSL", "--retry", "3", "-o", archive,
      "https://codeload.github.com/loft-sh/kine/tar.gz/" ++ K.Kine.commit()])
    MC.kine.source(work, archive)
    +env : +List<String> <- MC.compiler(work)
    MC.kine.ctl(pair, src, env)
    _ : String <- MC.run("env", K.Kine.build(env, src, exe))
    IO.pure(Unit, Unit{})

def MC.firewall.build(+work: String, exe: String) -> IO(Unit):
  do IO<Unit>:
    +archive : String = work ++ "/kube-router.tgz"
    +src : String = work ++ "/kube-router-" ++ F.Firewall.commit()
    _ : String <- MC.run("curl", ["-fsSL", "--retry", "3", "-o", archive,
      "https://codeload.github.com/cloudnativelabs/kube-router/tar.gz/" ++ F.Firewall.commit()])
    MC.firewall.source(work, archive)
    env : +List<String> <- MC.compiler.for(F.Firewall.go(), work)
    _ : String <- MC.run("env", F.Firewall.build(env, src, exe))
    IO.pure(Unit, Unit{})

# Single-command replacements verify the staged executable on both paths.
def MC.single.prepare(hit: Bool, +work: String, +bin: String, hash: String, +name: String, dir: String, build: @+dir0:String -> String -> IO(Unit)) -> IO(Unit):
  match hit:
    case True{}:
      MC.stage([name], bin, dir, hash)
    case False{}:
      do IO<Unit>:
        +exe : String = work ++ "/" ++ name ++ ".exe"
        build(work, exe)
        MC.stage([name], exe, dir, hash)
        _ : String <- MC.run("mv", [exe, bin])
        IO.pure(Unit, Unit{})

def MC.single(known: Bool, cache: String, +work: String, +hash: String, +name: String, role: String, build: @+dir0:String -> String -> IO(Unit)) -> IO(Unit):
  match known:
    case False{}:
      IO.pure(Unit, Unit{})
    case True{}:
      do IO<Unit>:
        +bin : String = cache ++ "/" ++ name ++ "-arm64-" ++ hash
        hit : Bool <- MC.exists(bin)
        MC.single.prepare(hit, work, bin, hash, name, work ++ "/bin/" ++ role, build)

def MC.kine.known(ready: Bool, +path: String, digest: String) -> IO(Bool):
  match ready:
    case False{}:
      IO.pure(Bool, False{})
    case True{}:
      do IO<Bool>:
        link : String <- MC.run("find", [path, "-type", "l", "-print"])
        original : String <- MC.hash(path)
        return String.is_empty(link) && String.starts_with(original, digest ++ " ")

def MC.kine.stage(known: Bool, pair: Bool, +zig: String, cache: String, +work: String) -> IO(Unit):
  match known pair:
    case False{} _:
      IO.pure(Unit, Unit{})
    case True{} False{}:
      MC.single(True{}, cache, work, K.Kine.output(zig), "kine", "control-plane", MC.kine.build(False{}))
    case True{} True{}:
      do IO<Unit>:
        MC.single(True{}, cache, work, K.Kine.ctl_output(zig), "kine", "control-plane", MC.kine.build(True{}))
        MC.links(["etcdctl"], work ++ "/bin/control-plane", "kine")

def MC.kine(+inputs: String, cache: String, work: String, +zig: String) -> IO(Unit):
  do IO<Unit>:
    +daemon : String = inputs ++ "/kine"
    +client : String = inputs ++ "/etcdctl"
    have : Bool <- MC.exists(daemon)
    +known : Bool <- MC.kine.known(have && Bool.not(String.is_empty(K.Kine.output(zig))), daemon, K.Kine.input())
    ctl : Bool <- MC.exists(client)
    pair : Bool <- MC.kine.known(known && ctl && Bool.not(String.is_empty(K.Kine.ctl_output(zig))), client, K.Kine.ctl_input())
    MC.kine.stage(known, pair, zig, cache, work)

def MC.firewall.stage(+known: Bool, shared: Bool, cache: String, +work: String) -> IO(Unit):
  match known shared:
    case True{} True{}:
      MC.links(["kube-router"], work ++ "/bin/node", "kubelet")
    case _ _:
      MC.single(known, cache, work, F.Firewall.output(), "kube-router", "node", MC.firewall.build)

def MC.firewall(ready: Bool, shared: Bool, +input: String, cache: String, work: String) -> IO(Unit):
  match ready:
    case False{}:
      IO.pure(Unit, Unit{})
    case True{}:
      do IO<Unit>:
        links : String <- MC.run("find", [input, "-type", "l", "-print"])
        original : String <- MC.hash(input)
        MC.firewall.stage(String.is_empty(links) && F.Firewall.known(original), shared, cache, work)

def MC.pinned(skip: Bool, node: Bool, shared: Bool, cache: String, work: String, +hash: String) -> IO(Unit):
  match skip:
    case True{}:
      IO.pure(Unit, Unit{})
    case False{}:
      do IO<Unit>:
        +bin : String = M.Multi.cache(cache, "arm64", hash)
        hit : Bool <- MC.exists(bin)
        MC.prepare(hit, work, node, shared, bin, hash)

def MC.cni.files(files: +List<String>, +folder: String, +dest: String, +i: U32, first: Bool) -> IO(Unit):
  match files:
    case Nil{}:
      IO.pure(Unit, Unit{})
    case Con{+name, rest}:
      do IO<Unit>:
        body : String <- MC.run("cat", [folder ++ "/" ++ name])
        +entry : String = C.Cni.adapt(body, i, first)
        MC.check(Bool.not(String.is_empty(entry)), "review changed CNI source " ++ name)
        MC.write(dest ++ "/" ++ name, entry)
        MC.cni.files(rest, folder, dest, i, False{})

def MC.cni.entries(names: +List<String>, +src: String, +i: U32) -> IO(Unit):
  match names:
    case Nil{}:
      IO.pure(Unit, Unit{})
    case Con{+name, rest}:
      do IO<Unit>:
        +dest : String = src ++ "/" ++ M.Multi.entry(i)
        _ : String <- MC.run("mkdir", [dest])
        MC.cni.files(C.Cni.files(name), src ++ "/plugins/" ++ C.Cni.folder(name), dest, i, True{})
        MC.cni.entries(rest, src, (i + 1 : U32))

def MC.cni.build(+work: String, exe: String) -> IO(Unit):
  do IO<Unit>:
    +archive : String = work ++ "/cni.tgz"
    +src : String = work ++ "/plugins-" ++ C.Cni.commit()
    _ : String <- MC.run("curl", ["-fsSL", "--retry", "3", "-o", archive,
      "https://codeload.github.com/containernetworking/plugins/tar.gz/" ++ C.Cni.commit()])
    MC.verify(archive, C.Cni.source_hash(), archive)
    _ : String <- MC.run("tar", ["-xzf", archive, "-C", work])
    MC.cni.entries(C.Cni.commands(), src, 0)
    MC.write(src ++ "/main.go", C.Cni.launcher())
    env : +List<String> <- MC.compiler(work)
    _ : String <- MC.run("env", C.Cni.build(env, src, exe))
    IO.pure(Unit, Unit{})

def MC.cni.prepare(hit: Bool, +work: String, +bin: String, +dir: String) -> IO(Unit):
  match hit:
    case True{}:
      MC.stage(C.Cni.commands(), bin, dir, C.Cni.output())
    case False{}:
      do IO<Unit>:
        +exe : String = work ++ "/cni.exe"
        MC.cni.build(work, exe)
        MC.stage(C.Cni.commands(), exe, dir, C.Cni.output())
        _ : String <- MC.run("mv", [exe, bin])
        IO.pure(Unit, Unit{})

def MC.cni.known(names: +List<String>, +dir: String) -> IO(Bool):
  match names:
    case Nil{}:
      IO.pure(Bool, True{})
    case Con{+name, t}:
      do IO<Bool>:
        hash : String <- MC.hash(dir ++ "/" ++ name)
        rest : Bool <- MC.cni.known(t, dir)
        return C.Cni.known(name, hash) && rest

def MC.cni.stage(known: Bool, +work: String, cache: String) -> IO(Unit):
  match known:
    case False{}:
      IO.pure(Unit, Unit{})
    case True{}:
      do IO<Unit>:
        +dir : String = work ++ "/bin/node/cni"
        +bin : String = cache ++ "/cni-arm64-" ++ C.Cni.output()
        hit : Bool <- MC.exists(bin)
        MC.cni.prepare(hit, work, bin, dir ++ "/bin")
        MC.write(dir ++ "/vk8s-shared-v1", "bridge\n")

def MC.cni.check(complete: Bool, +root: String, work: String, cache: String) -> IO(Unit):
  match complete:
    case False{}:
      IO.pure(Unit, Unit{})
    case True{}:
      do IO<Unit>:
        links : String <- MC.run("find", [root, "-type", "l", "-print"])
        top : String <- MC.run("env", ["LC_ALL=C", "ls", "-1A", root])
        files : String <- MC.run("env", ["LC_ALL=C", "ls", "-1A", root ++ "/bin"])
        known : Bool <- MC.cni.known(C.Cni.commands(), root ++ "/bin")
        MC.cni.stage(known && String.is_empty(links) && C.Cni.exact(top, files), work, cache)

def MC.runtime.cli(+file: String) -> IO(Unit):
  do IO<Unit>:
    body : String <- MC.run("cat", [file])
    +adapted : String = D.Containerd.cli(body)
    MC.check(Bool.not(String.is_empty(adapted)), "review changed CLI initialization " ++ file)
    MC.write(file, adapted)

def MC.runtime.build(+work: String, exe: String) -> IO(Unit):
  do IO<Unit>:
    +archive : String = work ++ "/containerd.tgz"
    +src : String = work ++ "/containerd-" ++ D.Containerd.commit()
    _ : String <- MC.run("curl", ["-fsSL", "--retry", "3", "-o", archive,
      "https://codeload.github.com/containerd/containerd/tar.gz/" ++ D.Containerd.commit()])
    MC.verify(archive, D.Containerd.source_hash(), archive)
    _ : String <- MC.run("tar", ["-xzf", archive, "-C", work])
    MC.runtime.cli(src ++ "/cmd/containerd/command/main.go")
    MC.runtime.cli(src ++ "/cmd/ctr/app/main.go")
    MC.entry(src ++ "/cmd/containerd/main.go", src ++ "/" ++ M.Multi.entry(0), "main.go", 0)
    MC.entry(src ++ "/cmd/ctr/main.go", src ++ "/" ++ M.Multi.entry(1), "main.go", 1)
    MC.write(src ++ "/main.go", D.Containerd.launcher())
    env : +List<String> <- MC.compiler(work)
    _ : String <- MC.run("env", D.Containerd.build(env, src, exe))
    IO.pure(Unit, Unit{})

def MC.runtime.prepare(hit: Bool, +work: String, +bin: String, hash: String) -> IO(Unit):
  match hit:
    case True{}:
      MC.stage(D.Containerd.commands(), bin, work ++ "/bin/node", hash)
    case False{}:
      do IO<Unit>:
        +exe : String = work ++ "/containerd.exe"
        MC.runtime.build(work, exe)
        MC.stage(D.Containerd.commands(), exe, work ++ "/bin/node", hash)
        _ : String <- MC.run("mv", [exe, bin])
        IO.pure(Unit, Unit{})

def MC.runtime.stage(known: Bool, work: String, cache: String, +hash: String) -> IO(Unit):
  match known:
    case False{}:
      IO.pure(Unit, Unit{})
    case True{}:
      do IO<Unit>:
        +bin : String = cache ++ "/containerd-arm64-" ++ hash
        hit : Bool <- MC.exists(bin)
        MC.runtime.prepare(hit, work, bin, hash)

def MC.runtime.check(complete: Bool, +root: String, work: String, cache: String, hash: String) -> IO(Unit):
  match complete:
    case False{}:
      IO.pure(Unit, Unit{})
    case True{}:
      do IO<Unit>:
        +daemon : String = root ++ "/containerd"
        +client : String = root ++ "/ctr"
        links : String <- MC.run("find", [daemon, client, "-type", "l", "-print"])
        a : String <- MC.hash(daemon)
        b : String <- MC.hash(client)
        MC.runtime.stage(String.is_empty(links) && D.Containerd.known(a, b), work, cache, hash)

# Stage the control-plane links only after verifying the shared target.
# Both standalone and classic mount node below the same bin directory.
def MC.roles(hash: String, +control: Bool, node: Bool, +worker: String, +cache: String, +work: String) -> IO(Unit):
  match hash:
    case "":
      do IO<Unit>:
        MC.pinned(Bool.not(control), False{}, False{}, cache, work, M.Multi.control_hash())
        MC.pinned(Bool.not(node) || String.is_empty(worker), True{}, False{}, cache, work, worker)
    case shared:
      do IO<Unit>:
        MC.pinned(False{}, True{}, True{}, cache, work, shared)
        MC.write(work ++ "/bin/node/vk8s-dns-v1", M.Multi.dns_marker())
        +dir : String = work ++ "/bin/control-plane"
        _ : String <- MC.run("mkdir", [dir])
        MC.links(M.Multi.commands(False{}), dir, "kubelet")
        MC.marker(True{}, dir)

def MC.guest(ok: Bool, +inputs: String, +cache: String, +work: String) -> IO(Unit):
  match ok:
    case False{}:
      IO.pure(Unit, Unit{})
    case True{}:
      do IO<Unit>:
        _ : String <- MC.run("mkdir", [work, work ++ "/bin"])
        _ : String <- MC.run("mkdir", ["-p", cache])
        version : Maybe<&2, String> <- MC.optional("zig", ["version"])
        +zig : String = Maybe.default(&2, String, version, "")
        +control : Bool <- MC.all(M.Multi.commands(False{}), inputs)
        +node : Bool <- MC.all(M.Multi.commands(True{}), inputs)
        +worker : String = M.Multi.node_hash(zig)
        +shared : String = M.Multi.shared_hash(control, node, zig)
        MC.roles(shared, control, node, worker, cache, work)
        MC.kine(inputs, cache, work, zig)
        +router : String = inputs ++ "/kube-router"
        firewall : Bool <- MC.exists(router)
        MC.firewall(firewall, Bool.not(String.is_empty(shared)), router, cache, work)
        cni : Bool <- MC.all(C.Cni.commands(), inputs ++ "/cni/bin")
        runtime : Bool <- MC.all(D.Containerd.commands(), inputs)
        +hash : String = D.Containerd.output(zig)
        MC.runtime.check(runtime && Bool.not(String.is_empty(hash)), inputs, work, cache, hash)
        MC.cni.check(cni && Bool.not(String.is_empty(worker)), inputs ++ "/cni", work, cache)

def MC.probe(+dir: String, +name: String, args: +List<String>, +expected: String) -> IO(Unit):
  do IO<Unit>:
    argv : +List<String> = List.append(&2, String, ["-i", "HOME=" ++ dir, "PATH=/usr/bin:/bin", dir ++ "/" ++ name], args)
    r : U32 & (String & String) <- IO.try(U32 & (String & String), Process.run("env", MC.argv(argv), "", 1048576, 15000))
    out : String <- MC.result(name, r)
    MC.check(String.contains(out, expected), "unexpected " ++ name ++ " response, expected " ++ expected)

def MC.smoke(names: +List<String>, +dir: String) -> IO(Unit):
  match names:
    case Nil{}:
      IO.pure(Unit, Unit{})
    case Con{+name, t}:
      do IO<Unit>:
        MC.probe(dir, name, M.Multi.version_args(name), M.Multi.version())
        MC.probe(dir, name, ["--help"], name)
        IO.print("PASS " ++ name ++ " version and help")
        MC.smoke(t, dir)

def MC.standalone(names: +List<String>, +arch: String, archive: String, +work: String) -> IO(Unit):
  match names:
    case Nil{}:
      IO.die(Unit, 1, "empty command set")
    case Con{+name, +t}:
      do IO<Unit>:
        MC.check(M.Multi.target(arch), "expected native, arm64 or amd64")
        +dir : String = work ++ "/bin"
        _ : String <- MC.run("mkdir", [work, dir])
        MC.build(work, archive, arch, False{}, False{}, dir ++ "/" ++ name)
        MC.links(t, dir, name)
        MC.smoke(Bool.pick(+List<String>, String.eq(arch, "native"), Con{name, t}, []), dir)

# Expose the guest build inputs for the native compatibility test.
def MC.proxy_source(+dir: String, archive: String) -> IO(Unit):
  do IO<Unit>:
    _ : String <- MC.run("mkdir", [dir])
    MC.extract(False{}, dir, archive)
    +src : String = dir ++ "/kubernetes-" ++ M.Multi.commit()
    MC.command_sources(True{}, True{}, src, src ++ "/cmd/vk8s-multicall")
    MC.write(dir ++ "/ldflags", M.Multi.ldflags(True{}))
    MC.proxy_sources(True{}, False{}, src)
    MC.shared_sources(True{}, False{}, src)
    MC.control_sources(False{}, False{}, src)

def MC.main(args: List<String>, +cwd: String) -> IO(Unit):
  match args:
    case [p, "guest", version, arch, inputs, cache, work]:
      MC.guest(M.Multi.supported(version, arch), M.Multi.path(cwd, inputs), M.Multi.path(cwd, cache), M.Multi.path(cwd, work))
    case [p, "proxy-source", archive, work]:
      MC.proxy_source(M.Multi.path(cwd, work), M.Multi.path(cwd, archive))
    case [p, "dns-entry", upstream, work]:
      MC.dns.entry(M.Multi.path(cwd, upstream), M.Multi.path(cwd, work))
    case [p, "dns-source", src, work]:
      do IO<Unit>:
        +dir : String = M.Multi.path(cwd, work)
        env : +List<String> <- MC.compiler(dir)
        MC.dns.sources(True{}, dir, M.Multi.path(cwd, src), env)
    case [p, "shared-source", archive, work]:
      do IO<Unit>:
        +dir : String = M.Multi.path(cwd, work)
        +src : String = dir ++ "/kubernetes-" ++ M.Multi.commit()
        MC.proxy_source(dir, M.Multi.path(cwd, archive))
        MC.router.sources(True{}, False{}, dir, src, src ++ "/cmd/vk8s-multicall")
        MC.write(dir ++ "/ldflags", M.Multi.ldflags(True{}) ++ F.Firewall.ldflags())
    case [p, "node-source", archive, work]:
      do IO<Unit>:
        +dir : String = M.Multi.path(cwd, work)
        _ : String <- MC.run("mkdir", [dir])
        MC.extract(False{}, dir, M.Multi.path(cwd, archive))
        +src : String = dir ++ "/kubernetes-" ++ M.Multi.commit()
        MC.command_sources(True{}, False{}, src, src ++ "/cmd/vk8s-multicall")
    case [p, "storage-source", archive, work]:
      do IO<Unit>:
        +dir : String = M.Multi.path(cwd, work)
        _ : String <- MC.run("mkdir", [dir])
        MC.extract(False{}, dir, M.Multi.path(cwd, archive))
        MC.control_sources(False{}, False{}, dir ++ "/kubernetes-" ++ M.Multi.commit())
    case [p, "firewall-source", archive, work]:
      do IO<Unit>:
        +dir : String = M.Multi.path(cwd, work)
        _ : String <- MC.run("mkdir", [dir])
        MC.firewall.source(dir, M.Multi.path(cwd, archive))
    case [p, "kine-ctl-source", archive, work]:
      MC.kine.ctl_source(M.Multi.path(cwd, work), M.Multi.path(cwd, archive))
    case [p, "kine-source", archive, work]:
      MC.kine.unpack(M.Multi.path(cwd, work), M.Multi.path(cwd, archive))
    case [p, "build", arch, archive, work]:
      MC.standalone(M.Multi.commands(False{}), arch, M.Multi.path(cwd, archive), M.Multi.path(cwd, work))
    case _:
      IO.die(Unit, 1, "usage: guest VERSION ARCH INPUTS CACHE WORK | build ARCH ARCHIVE WORK | proxy-source ARCHIVE WORK | shared-source ARCHIVE WORK | dns-entry RUN_GO WORK | dns-source SHARED_TREE WORK | node-source ARCHIVE WORK | storage-source ARCHIVE WORK | kine-source ARCHIVE WORK | kine-ctl-source ARCHIVE WORK | firewall-source ARCHIVE WORK")

def main() -> IO(Unit):
  do IO<Unit>:
    args : List<String> <- IO.args()
    cwd : String <- MC.run("pwd", [])
    MC.main(args, String.trim(cwd))
