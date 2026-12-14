import Base
import ../laws/layers_sqfs.bend as L
import ../src/layers/sqfs.bend as Q

# Proofs of laws/layers_sqfs.bend.

def L.layers_sqfs.magic():
  {==}

def L.layers_sqfs.meta():
  {==}

def L.layers_sqfs.block():
  {==}

def L.layers_sqfs.block_log():
  {==}

def L.layers_sqfs.meta_raw():
  {==}

def L.layers_sqfs.block_raw():
  {==}

def L.layers_sqfs.none():
  {==}

def L.layers_sqfs.zlib():
  {==}

def L.layers_sqfs.types():
  {==}

def L.layers_sqfs.types_ext():
  {==}

def L.layers_sqfs.flags_xattrs():
  {==}

def L.layers_sqfs.flags_none():
  {==}

def L.layers_sqfs.rdev():
  {==}

def L.layers_sqfs.rdev_big_minor():
  {==}

def L.layers_sqfs.frame_header():
  {==}

def L.layers_sqfs.framed_len():
  {==}

def L.layers_sqfs.framed_len_two_blocks():
  {==}

def L.layers_sqfs.ref_root():
  {==}

def L.layers_sqfs.ref_second_block():
  {==}

def L.layers_sqfs.inode_reg():
  {==}

def L.layers_sqfs.inode_sym():
  {==}

def L.layers_sqfs.inode_dir():
  {==}

def L.layers_sqfs.blocks_three():
  {==}

def L.layers_sqfs.blocks_none():
  {==}

def L.layers_sqfs.listing_etc():
  {==}

def L.layers_sqfs.listing_root():
  {==}

def L.layers_sqfs.listing_empty():
  {==}

def L.layers_sqfs.listing_new_block():
  {==}

def L.layers_sqfs.near():
  {==}

def L.layers_sqfs.id_block():
  {==}

def L.layers_sqfs.lz4():
  {==}

def L.layers_sqfs.flags_z_xattrs():
  {==}

def L.layers_sqfs.flags_z_none():
  {==}

def L.layers_sqfs.opts_z():
  {==}

def L.layers_sqfs.data_z():
  {==}

def L.layers_sqfs.words():
  {==}

def L.layers_sqfs.reword_big():
  {==}

def L.layers_sqfs.reword_none():
  {==}

def L.layers_sqfs.image_z_sb():
  {==}

def L.layers_sqfs.image_z_opts():
  {==}

def L.layers_sqfs.image_raw_sb():
  {==}

def L.layers_sqfs.image_raw_rest():
  {==}

def L.layers_sqfs.compressed_start(zstd):
  match zstd:
    case True{}:
      {==}
    case False{}:
      {==}

def L.layers_sqfs.extent_collision(at, start, ws):
  {==}

def L.layers_sqfs.extent_candidate(at, start, ws):
  {==}

def L.layers_sqfs.extent_small(p):
  {==}

def L.layers_sqfs.codec_fallback(mode):
  {==}

def L.layers_sqfs.xz_start():
  {==}

def L.layers_sqfs.xz_flags(has):
  {==}

def L.layers_sqfs.wide_codec():
  {==}

def L.layers_sqfs.wide_start():
  {==}

def L.layers_sqfs.wide_xz(large):
  {==}

def L.layers_sqfs.wide_lz4(large):
  {==}

def L.layers_sqfs.wide_dense(large):
  {==}

def L.layers_sqfs.frame_empty_tail(tail):
  {==}

def L.layers_sqfs.frame_one_tail(byte, tail):
  {==}

def L.layers_sqfs.small_level(level):
  {==}

def L.layers_sqfs.small_wide():
  {==}

def L.layers_sqfs.small_threshold(level):
  {==}

def L.layers_sqfs.small_empty(enc):
  match enc:
    case Q.EncWide{}:
      {==}
    case Q.EncZstd{level}:
      {==}
    case Q.EncLz4{}:
      {==}
    case Q.EncXz{}:
      {==}
