import Base
import ../laws/layers_tar.bend as L

# Proofs of laws/layers_tar.bend: every law computes on both sides.

def L.layers_tar.basic_file():
  {==}

def L.layers_tar.basic_symlink():
  {==}

def L.layers_tar.basic_hard_link():
  {==}

def L.layers_tar.basic_char_device():
  {==}

def L.layers_tar.basic_fifo():
  {==}

def L.layers_tar.pax():
  {==}

def L.layers_tar.gnu_long_name():
  {==}

def L.layers_tar.ustar_prefix():
  {==}

def L.layers_tar.whiteouts():
  {==}

def L.layers_tar.host_names_case():
  {==}

def L.layers_tar.host_names_meta():
  {==}

def L.layers_tar.root_skipped():
  {==}

def L.layers_tar.dir_twice():
  {==}

def L.layers_tar.path_clean():
  {==}

def L.layers_tar.path_root():
  {==}

def L.layers_tar.refuse_dotdot():
  {==}

def L.layers_tar.refuse_absolute():
  {==}

def L.layers_tar.refuse_symlink_escape():
  {==}

def L.layers_tar.refuse_hard_link_outside():
  {==}

def L.layers_tar.refuse_duplicate():
  {==}

def L.layers_tar.refuse_bad_checksum():
  {==}

def L.layers_tar.refuse_whiteout_dot():
  {==}

def L.layers_tar.refuse_whiteout_dotdot():
  {==}

def L.layers_tar.absolute_never(s):
  {==}

def L.layers_tar.reserved_prefix_hashed(s):
  {==}

def L.layers_tar.non_ascii_hashed(s):
  {==}

def L.layers_tar.hashed_prefix(s):
  {==}

def L.layers_tar.field_nul(tail):
  {==}

def L.layers_tar.field_full(tail):
  {==}

def L.layers_tar.skip_checksum(c, tail):
  match tail:
    case Nil{}:
      {==}
    case Con{b, rest}:
      {==}

def L.layers_tar.oct_width(tail):
  match tail:
    case Nil{}:
      {==}
    case Con{b, rest}:
      {==}

def L.layers_tar.oct_interior():
  {==}

def L.layers_tar.oct_size():
  {==}

def L.layers_tar.oct_overflow():
  {==}

def L.layers_tar.image_name(nodes, dir, name):
  {==}
