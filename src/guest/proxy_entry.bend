import Base
import ./kine.bend as K

# ARM64 only. Keep the upstream DaemonSet's command, kubeconfig,
# RBAC, xtables lock, module mount and rollout strategy. The guest
# executable dispatches by the name inside the pod.
def Proxy.mount(name: String, path: String) -> String:
  "        - name: vk8s-" ++ name ++ "\n          mountPath: " ++ path ++ "\n          readOnly: true"

def Proxy.volume(name: String, path: String, kind: String) -> String:
  "      - name: vk8s-" ++ name ++ "\n        hostPath:\n          path: " ++ path ++ "\n          type: " ++ kind

def Proxy.mounts() -> String:
  Proxy.mount("command", "/usr/local/bin/kube-proxy")
  ++ "\n" ++ Proxy.mount("tools", "/usr/sbin")
  ++ "\n" ++ Proxy.mount("loader", "/lib/ld-linux-aarch64.so.1")
  ++ "\n" ++ Proxy.mount("libs", "/usr/lib/aarch64-linux-gnu")

def Proxy.volumes() -> String:
  Proxy.volume("command", "/var/lib/vcluster/bin/kubelet", "File")
  ++ "\n" ++ Proxy.volume("tools", "/assets/guest/usr/sbin", "Directory")
  ++ "\n" ++ Proxy.volume("loader", "/assets/guest/usr/lib/aarch64-linux-gnu/ld-linux-aarch64.so.1", "File")
  ++ "\n" ++ Proxy.volume("libs", "/assets/guest/usr/lib/aarch64-linux-gnu", "Directory")

# cmd/kubeadm/app/phases/addons/proxy/manifests.go at v1.36.6.
# The pause image is already pinned for the sandbox. Its non-root
# default does not match kube-proxy's privileged root process.
def Proxy.manifest(body: String) -> String:
  ds = List.take(&2, String, String.lines(body), 114n)
  volumes = K.Kine.splice(ds, 101n, 100n, Proxy.volumes())
  mounts = K.Kine.splice(volumes, 85n, 84n, Proxy.mounts())
  user = K.Kine.splice(mounts, 84n, 83n, "          runAsUser: 0\n          runAsGroup: 0")
  image = K.Kine.splice(user, 76n, 77n, "        image: registry.k8s.io/pause:3.10.2\n        imagePullPolicy: Never")
  String.join(List.drop(&2, String, image, 54n), "\n") ++ "\n"

# Apply only to the guest-managed addon invocation and exact upstream
# image. Stock kubeadm keeps its normal behavior for other invocations.
def Proxy.source(body: String, manifest: String) -> String:
  adapter = "\ttemplate := KubeProxyDaemonSet19\n"
    ++ "\tif os.Getenv(\"VK8S_LOCAL_PROXY\") == \"v1\" && images.GetKubernetesImage(constants.KubeProxy, cfg) == \"registry.k8s.io/kube-proxy:v1.36.6\" {\n"
    ++ "\t\ttemplate = `\n" ++ Proxy.manifest(manifest) ++ "`\n\t}\n"
    ++ "\tdaemonSetbytes, err := kubeadmutil.ParseTemplate(template, struct{ Image, ProxyConfigMap, ProxyConfigMapKey string }{"
  call = K.Kine.splice(String.lines(body), 249n, 249n, adapter)
  String.join(K.Kine.splice(call, 24n, 23n, "\t\"os\""), "\n") ++ "\n"

def Proxy.manifest_hash() -> String:
  "b389718aad0e65acd8c70e8b58c985fd0cd55ccc104a3d86fec21e143c67767f"

def Proxy.source_hash() -> String:
  "b1abf740d7027a960f49fce26ef3943ecfb9ca75b76d4b97be948943435570e9"
