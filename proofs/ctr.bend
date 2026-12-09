import Base
import ../laws/ctr.bend as L
import ../src/guest/container.bend as C

def L.ctr.addresses():
  {==}

def L.ctr.names():
  {==}

def L.ctr.node_dir():
  {==}

def L.ctr.slot.free():
  {==}

def L.ctr.slot.first():
  {==}

def L.ctr.slots():
  {==}

def L.ctr.setting():
  {==}

def L.ctr.ip_bridge():
  {==}

def L.ctr.ip_node():
  {==}

def L.ctr.rules():
  {==}

def L.ctr.net_cleanup():
  {==}

def L.ctr.net_cleanup.quoted():
  {==}

def L.ctr.ip_del():
  {==}

def L.ctr.cgroup_dirs():
  {==}

def L.ctr.enables():
  {==}

def L.ctr.missing_controllers():
  {==}

def L.ctr.root():
  {==}

def L.ctr.preflight_message():
  {==}

def L.ctr.preflight_no_cgroup2():
  {==}

def L.ctr.preflight_ok():
  {==}

def L.ctr.modules():
  {==}

def L.ctr.resolv.upstream():
  {==}

def L.ctr.resolv.host():
  {==}

def L.ctr.resolv.fallback():
  {==}

def L.ctr.env_cp():
  {==}

def L.ctr.env_worker():
  {==}

def L.ctr.linux():
  {==}

def L.ctr.config():
  {==}

def L.ctr.commands():
  {==}

def L.ctr.status.running():
  {==}

def L.ctr.status.gone():
  {==}

def L.ctr.arch_env.amd64():
  {==}

def L.ctr.arch_env.other(env):
  {==}

def L.ctr.modules.v2():
  {==}

def L.ctr.slot_registry():
  {==}

def L.ctr.slot_commands():
  {==}

def L.ctr.free():
  {==}

def L.ctr.free.first():
  {==}

def L.ctr.owns():
  {==}

def L.ctr.isolate():
  {==}

def L.ctr.ipt():
  {==}

def L.ctr.rules.v2():
  {==}

def L.ctr.list_rules():
  {==}

def L.ctr.net_cleanup.v2():
  {==}

def L.ctr.rules_gone():
  {==}

def L.ctr.delete_paths():
  {==}

def L.ctr.leftovers():
  {==}

def L.ctr.leftovers.none():
  {==}

def L.ctr.delete_failed():
  {==}

def L.ctr.unowned_message():
  {==}

def L.ctr.want_images():
  {==}

def L.ctr.layers_on():
  {==}

def L.ctr.store():
  {==}

def L.ctr.layers_env_on():
  {==}

def L.ctr.layers_env_off(k, env):
  {==}

def L.ctr.route_localnet():
  {==}

def L.ctr.layers_rules_on():
  {==}

def L.ctr.layers_rules_off(c, k):
  {==}

def L.ctr.layers_rules_undo():
  {==}

def L.ctr.layers_modules():
  {==}

def L.ctr.json_v2_off(s, n, x):
  match s:
    case C.Spec{c, nd, r, d, sh, a, e}:
      {==}

def L.ctr.sets.v2.plain(images):
  {==}

def L.ctr.sets.v2.both():
  {==}

def L.ctr.sets.v2.gvisor():
  {==}

def L.ctr.asset_mounts.v2():
  {==}

def L.ctr.delete_ms():
  {==}

def L.ctr.ip_veths_del():
  {==}

def L.ctr.layers_on_v2():
  {==}

def L.ctr.layers_on_v2_was_on():
  {==}

def L.ctr.layers_note_v2():
  {==}

def L.ctr.layers_rules_at.default(k, c, on):
  match on:
    case True{}:
      {==}
    case False{}:
      {==}

def L.ctr.layers_rules_at():
  {==}

def L.ctr.layers_env_v2():
  {==}
