import Base
import ../src/cli/upgrade.bend as U
import ../src/cli/extras.bend as X

# Spec for src/cli/upgrade.bend: vk8s create NAME --upgrade applies a
# change of the host sockets, or a new run of the node setup, to a running
# cluster without restarting its VMs.

# Proposed: vk8s design, not vcluster's: vcluster's create --upgrade
# always recreates the control plane (its docker driver stops and starts
# the container), and it has no VM, host sockets or setup script. The
# expected values come from what decides whether a running VM can take
# the change:
#   - bend-vmm's README: "--vsock PATH ... the guest's connection to host
#     port P reaches PATH_P" (a VM started without --vsock has no vsock
#     device, so its first host socket needs a new VM); --cpus, --memory,
#     --share, the disks and the kernel command line are fixed for the
#     VM's life.
#   - src/guest/extras.bend: containerd imports conf.d only when the node
#     booted with a setup script, so a first or a removed script needs a
#     new boot.
#   - cluster.env's KEY=value lines (src/cli/ctr.bend Ctr.setting).

def Laws.upgrade.env() -> String:
  "NAME=a\nGUEST=a\nPORT=10001\nCPUS=4\nMEMORY=8192\nSTORE=sqlite\nNODES=0\nWORKERS=\nKUBERNETES=v1.36.6\nLAN_WIRE=2\nCREATED=1\nGVISOR=0\n"
    ++ "IDLE_SLEEP=0s\nASSETS=/h/.vk8s/assets/v1\nMOUNT_0=ro:/src\nHOST_SOCKET_0=/run/a.sock=/tmp/a.sock\nNODE_SETUP=/src/setup.sh\n"

def Laws.upgrade.want(+cpus: U32, +extras: String) -> U.Want:
  U.Want{0, cpus, 8192, False{}, 0, "", "0", extras, "/h/.vk8s/assets/v1", True{}}

# A cluster whose VMs do not all run is booted, whatever changed.
law upgrade.stopped:
  for env: String
  for port: U32
  for cpus: U32
  for mem: U32
  for etcd: Bool
  for nodes: U32
  for gv: String
  for idle: String
  for ex: String
  for assets: String
  {U.Upgrade.decide(env, U.Want{port, cpus, mem, etcd, nodes, gv, idle, ex, assets, False{}}) == U.Reboot{"the cluster is not running"} : U.Plan}

# A host socket more, with the same mounts and setup given again: the new
# socket, and the setup runs again.
law upgrade.socket_added:
  {U.Upgrade.decide(Laws.upgrade.env(), Laws.upgrade.want(4, "MOUNT_0=ro:/src\nHOST_SOCKET_0=/run/a.sock=/tmp/a.sock\nHOST_SOCKET_1=/run/b.sock=/tmp/b.sock\nNODE_SETUP=/src/setup.sh\n"))
   == U.Live{[U.SockAdd{"/run/b.sock", "/tmp/b.sock"}], True{}} : U.Plan}

law upgrade.socket_removed:
  {U.Upgrade.decide(Laws.upgrade.env(), Laws.upgrade.want(4, "HOST_SOCKET_NONE=\n"))
   == U.Live{[U.SockDel{"/run/a.sock", "/tmp/a.sock"}], False{}} : U.Plan}

law upgrade.setup_again:
  {U.Upgrade.decide(Laws.upgrade.env(), Laws.upgrade.want(4, "NODE_SETUP=/src/setup.sh\n")) == U.Live{[], True{}} : U.Plan}

# Nothing to apply: a plain --upgrade boots, as before.
law upgrade.plain:
  {U.Upgrade.decide(Laws.upgrade.env(), Laws.upgrade.want(4, "")) == U.Reboot{"nothing to apply without a restart"} : U.Plan}

law upgrade.cpus:
  {U.Upgrade.decide(Laws.upgrade.env(), Laws.upgrade.want(2, "NODE_SETUP=/src/setup.sh\n")) == U.Reboot{"CPUs 4 -> 2"} : U.Plan}

law upgrade.mounts:
  {U.Upgrade.decide(Laws.upgrade.env(), Laws.upgrade.want(4, "MOUNT_0=rw:/src\nNODE_SETUP=/src/setup.sh\n")) == U.Reboot{"the mounts changed"} : U.Plan}

# A local build of the assets cannot be told apart from another one.
law upgrade.local_assets:
  {U.Upgrade.decide(Laws.upgrade.env(), U.Want{0, 4, 8192, False{}, 0, "", "0", "NODE_SETUP=/src/setup.sh\n", "", True{}})
   == U.Reboot{"the guest assets are a local build (VK8S_ASSETS)"} : U.Plan}

law upgrade.assets_id:
  {[U.Upgrade.assets_id("", "/h/.vk8s/assets/v1"), U.Upgrade.assets_id("/b/out", "/b/out")] == ["/h/.vk8s/assets/v1", ""] : List<&2, String>}

law upgrade.with_assets:
  {U.Upgrade.with_assets("NAME=a\nASSETS=/x\nPORT=1\n", "/y") == "NAME=a\nPORT=1\nASSETS=/y\n" : String}

law upgrade.action:
  {[U.Upgrade.action(U.Live{[U.SockAdd{"/g", "/h"}], True{}}), U.Upgrade.action(U.Live{[], True{}}),
    U.Upgrade.action(U.Live{[U.SockDel{"/g", "/h"}], False{}}), U.Upgrade.action(U.Reboot{"x"})]
   == ["node-extras sockets setup", "node-extras setup", "node-extras sockets", ""] : List<&2, String>}

# The same sockets in another order keep their record (and vsock ports).
law upgrade.host_order:
  {X.Extras.socks(U.Upgrade.host("HOST_SOCKET_0=/a=/x\nHOST_SOCKET_1=/b=/y\n", "HOST_SOCKET_0=/b=/y\nHOST_SOCKET_1=/a=/x\n"))
   == [X.HSock{"/a", "/x"}, X.HSock{"/b", "/y"}] : +List<X.HSock>}
