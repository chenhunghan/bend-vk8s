import Base
import ./coredns.bend as C
import ./plan.bend as P

# A node role may supply CoreDNS in the shared ARM64 executable.
# Only the managed single-node plan uses it. Keep the original manifest
# and a Deployment-only copy for rollback before admitting workers.
def LocalDns.enabled(bridge: Bool, marker: String) -> Bool:
  bridge && String.eq(marker, "coredns-1.14.2-arm64-v1\n")

def LocalDns.mount(name: String, path: String) -> String:
  "\n            - name: vk8s-" ++ name ++ "\n              mountPath: " ++ path ++ "\n              readOnly: true"

def LocalDns.volume(name: String, path: String, kind: String) -> String:
  "\n        - name: vk8s-" ++ name ++ "\n          hostPath:\n            path: " ++ path ++ "\n            type: " ++ kind

def LocalDns.pick(s: String, image: Bool, policy: Bool, mounts: Bool, volumes: Bool) -> String:
  match image policy mounts volumes:
    case True{} _ _ _:
      "          image: registry.k8s.io/pause:3.10.2\n          command: [\"/coredns\"]"
    case _ True{} _ _:
      "          imagePullPolicy: Never"
    case _ _ True{} _:
      s
      ++ LocalDns.mount("dns", "/coredns")
      ++ LocalDns.mount("loader", "/lib/ld-linux-aarch64.so.1")
      ++ LocalDns.mount("libs", "/usr/lib/aarch64-linux-gnu")
      ++ LocalDns.mount("ca", "/etc/ssl/certs/ca-certificates.crt")
    case _ _ _ True{}:
      s
      ++ LocalDns.volume("dns", P.Plan.bin() ++ "/kubelet", "File")
      ++ LocalDns.volume("loader", "/assets/guest/usr/lib/aarch64-linux-gnu/ld-linux-aarch64.so.1", "File")
      ++ LocalDns.volume("libs", "/assets/guest/usr/lib/aarch64-linux-gnu", "Directory")
      ++ LocalDns.volume("ca", "/assets/guest/etc/ssl/certs/ca-certificates.crt", "File")
    case _ _ _ _:
      s

def LocalDns.line(+s: String) -> String:
  LocalDns.pick(s,
    String.eq(s, "          image: coredns/coredns:1.14.2"),
    String.eq(s, "          imagePullPolicy: IfNotPresent"),
    String.eq(s, "          volumeMounts:"),
    String.eq(s, "      volumes:"))

def LocalDns.lines(xs: +List<String>) -> +List<String>:
  match xs:
    case Nil{}:
      []
    case Con{h, t}:
      Con{LocalDns.line(h), LocalDns.lines(t)}

def LocalDns.render(body: String) -> String:
  String.join(LocalDns.lines(String.lines(body)), "\n")

def LocalDns.deployment() -> String:
  +cfg = C.Coredns.default_cfg()
  C.Coredns.doc.deployment(C.Coredns.values(cfg), C.Coredns.vars(cfg))

def LocalDns.kubectl() -> String:
  "k() { " ++ P.Plan.bin() ++ "/kubectl --kubeconfig " ++ P.Plan.p("super-admin.conf") ++ " \"$@\"; }\n"

def LocalDns.start() -> String:
  LocalDns.kubectl()
  ++ "stock_dns() { k apply -f /etc/vk8s/coredns.yaml; exit $?; }\n"
  ++ "[ -s /run/vk8s-local-proxy ] || stock_dns\n"
  ++ "/bin/busybox ln -s " ++ P.Plan.bin() ++ "/kubelet /run/coredns || stock_dns\n"
  ++ "v=$(/run/coredns -version) || stock_dns\n"
  ++ "case \"$v\" in 'CoreDNS-1.14.2\nlinux/arm64,'*) ;; *) stock_dns ;; esac\n"
  ++ "k apply -f /run/vk8s-dns.yaml || stock_dns\n"
  ++ "echo v1 > /run/vk8s-local-dns || stock_dns\n"

# CoreDNS needs the API to become ready. PID 1 opens pod traffic only
# after its first successful policy sync. Waiting during boot deadlocks.
def LocalDns.check() -> String:
  LocalDns.kubectl()
  ++ "[ -s /run/vk8s-local-dns ] || exit 0\n"
  ++ "k -n kube-system rollout status deployment/coredns --timeout=45s && exit 0\n"
  ++ "[ -s /run/vk8s-local-dns ] || exit 0\n"
  ++ "cmd=$(k -n kube-system get deployment coredns -o 'jsonpath={.spec.template.spec.containers[0].command[0]}') || exit 1\n"
  ++ "[ \"$cmd\" = /coredns ] || exit 0\n"
  ++ "k apply -f /run/vk8s-stock-deployment.yaml || exit 1\n"
  ++ "/bin/busybox rm -f /run/vk8s-local-dns\n"

def LocalDns.after_sync(active: Bool) -> +List<P.Step>:
  match active:
    case True{}:
      [P.Spawn{"dns-rollout", P.Plan.busybox(), ["sh", "-c", LocalDns.check()]}]
    case False{}:
      []

def LocalDns.expand() -> String:
  "if [ -s /run/vk8s-local-dns ]; then\n"
  ++ "  k apply -f /run/vk8s-stock-deployment.yaml || exit 1\n"
  ++ "  k -n kube-system rollout status deployment/coredns --timeout=150s || exit 1\n"
  ++ "  /bin/busybox rm -f /run/vk8s-local-dns || exit 1\nfi\n"

def LocalDns.choose(on: Bool, body: String, original: P.Step, rest: +List<P.Step>) -> +List<P.Step>:
  match on:
    case False{}:
      Con{original, rest}
    case True{}:
      Con{P.Write{"/run/vk8s-stock-deployment.yaml", LocalDns.deployment()},
      Con{P.Write{"/run/vk8s-dns.yaml", LocalDns.render(body)},
      Con{P.Plan.bb(["sh", "-c", LocalDns.start()]), rest}}}

def LocalDns.apply(prog: String, args: +List<String>) -> Bool:
  match args:
    case ["--kubeconfig", kc, "apply", "-f", file]:
      String.eq(prog, P.Plan.bin() ++ "/kubectl") && String.eq(kc, P.Plan.p("super-admin.conf"))
        && String.eq(file, "/etc/vk8s/coredns.yaml")
    case _:
      False{}

def LocalDns.walk(steps: +List<P.Step>) -> +List<P.Step>:
  match steps:
    case Nil{}:
      []
    case Con{P.Write{+path, +body}, Con{P.Run{+prog, +args}, rest}}:
      on = String.eq(path, "/etc/vk8s/coredns.yaml") && LocalDns.apply(prog, args)
        && String.eq(body, C.Coredns.default_manifest())
      Con{P.Write{path, body}, LocalDns.choose(on, body, P.Run{prog, args}, LocalDns.walk(rest))}
    case Con{h, t}:
      Con{h, LocalDns.walk(t)}

def LocalDns.plan(on: Bool, steps: +List<P.Step>) -> +List<P.Step>:
  match on:
    case True{}:
      LocalDns.walk(steps)
    case False{}:
      steps
