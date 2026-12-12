import Base
import ../laws/layers_snap.bend as L

# Proofs of laws/layers_snap.bend: every law computes on both sides.

def L.layers_snap.mounts_no_parent():
  {==}

def L.layers_snap.mounts_overlay():
  {==}

def L.layers_snap.view_one_parent():
  {==}

def L.layers_snap.view_two_parents():
  {==}

def L.layers_snap.view_no_parent():
  {==}

def L.layers_snap.mounts_again():
  {==}

def L.layers_snap.mounts_committed():
  {==}

def L.layers_snap.mounts_missing():
  {==}

def L.layers_snap.prepare_dirs():
  {==}

def L.layers_snap.commit_no_parent():
  {==}

def L.layers_snap.commit_rebase_onto_base():
  {==}

def L.layers_snap.commit_same_parent():
  {==}

def L.layers_snap.commit_keeps_parent():
  {==}

def L.layers_snap.commit_other_parent():
  {==}

def L.layers_snap.commit_active_parent():
  {==}

def L.layers_snap.commit_rebased_parent():
  {==}

def L.layers_snap.commit_missing():
  {==}

def L.layers_snap.commit_name_taken():
  {==}

def L.layers_snap.commit_view():
  {==}

def L.layers_snap.stat_active():
  {==}

def L.layers_snap.stat_committed():
  {==}

def L.layers_snap.stat_transitivity():
  {==}

def L.layers_snap.stat_missing():
  {==}

def L.layers_snap.prepare_then_view_same_key():
  {==}

def L.layers_snap.prepare_twice():
  {==}

def L.layers_snap.view_twice():
  {==}

def L.layers_snap.prepare_missing_parent():
  {==}

def L.layers_snap.prepare_active_parent():
  {==}

def L.layers_snap.update_labels():
  {==}

def L.layers_snap.update_label_paths():
  {==}

def L.layers_snap.update_all_labels():
  {==}

def L.layers_snap.update_parent_refused():
  {==}

def L.layers_snap.remove_with_child():
  {==}

def L.layers_snap.remove_missing():
  {==}

def L.layers_snap.remove_dir():
  {==}

def L.layers_snap.removed_is_gone():
  {==}

def L.layers_snap.usage_active():
  {==}

def L.layers_snap.usage_view():
  {==}

def L.layers_snap.list_sorted():
  {==}

def L.layers_snap.cleanup():
  {==}

def L.layers_snap.remote_layer():
  {==}

def L.layers_snap.remote_layer_held():
  {==}

def L.layers_snap.remote_layer_committed():
  {==}

def L.layers_snap.remote_key_not_created():
  {==}

def L.layers_snap.container_on_shared_layers():
  {==}

def L.layers_snap.view_shared_layer():
  {==}

def L.layers_snap.remote_layer_missing():
  {==}

def L.layers_snap.remote_layer_again():
  {==}

def L.layers_snap.remote_layer_released():
  {==}

def L.layers_snap.remote_layer_in_use():
  {==}

def L.layers_snap.usage_shared_layer():
  {==}

def L.layers_snap.walk_gc_root():
  {==}

def L.layers_snap.walk_active():
  {==}

def L.layers_snap.walk_view():
  {==}

def L.layers_snap.walk_committed():
  {==}

def L.layers_snap.walk_any():
  {==}

def L.layers_snap.walk_name_and_label():
  {==}

def L.layers_snap.walk_parent():
  {==}

def L.layers_snap.walk_has_parent():
  {==}

def L.layers_snap.walk_label_present():
  {==}

def L.layers_snap.walk_label_value():
  {==}

def L.layers_snap.walk_no_filter():
  {==}

def L.layers_snap.walk_invalid():
  {==}

def L.layers_snap.walk_v2():
  {==}

def L.layers_snap.usage_shared_layer_recorded():
  {==}

def L.layers_snap.usage_shared_layer_unrecorded():
  {==}

def L.layers_snap.usage_shared_layer_other_record():
  {==}

def L.layers_snap.usage_v2_active():
  {==}

def L.layers_snap.usage_v2_committed_local():
  {==}

def L.layers_snap.usage_v2_view():
  {==}

def L.layers_snap.usage_v2_missing():
  {==}

def L.layers_snap.layers_v3():
  {==}

def L.layers_snap.layers_v3_none():
  {==}

def L.layers_snap.mixed_upper_unpacked():
  {==}

def L.layers_snap.mixed_upper_unpacked_container():
  {==}

def L.layers_snap.mixed_upper_unpacked_held():
  {==}

def L.layers_snap.mixed_lower_unpacked():
  {==}

def L.layers_snap.mixed_lower_unpacked_held():
  {==}

def L.layers_snap.mixed_lower_unpacked_parent():
  {==}

def L.layers_snap.mixed_lower_unpacked_container():
  {==}

def L.layers_snap.mixed_lower_unpacked_in_use():
  {==}

def L.layers_snap.mixed_middle_unpacked():
  {==}

def L.layers_snap.lookup_hit(ss, key, s):
  match ss:
    case Nil{}:
      {==}
    case Con{h, t}:
      {==}

def L.layers_snap.empty_parent(ss):
  {==}
