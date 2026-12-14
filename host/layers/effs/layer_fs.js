// The layer file effects run only native (layer_fs.c). These stand-ins
// let `bend` check and interpret programs that use them elsewhere: every
// effect fails with ENOSYS (38), so no file is ever made here. A File
// handed to an effect comes back beside the failure.
const LAYER_FS_ENOSYS = 38;
io_eff(CID(LayerFs.read), function (file, off_hi, off_lo, max) { return io_tup(file, io_fail(LAYER_FS_ENOSYS)); });
io_eff(CID(LayerFs.read_padded), function (file, off_hi, off_lo, max) { return io_tup(file, io_fail(LAYER_FS_ENOSYS)); });
io_eff(CID(LayerFs.copy), function (file, off_hi, off_lo, len_hi, len_lo, dst) {
  return io_tup(file, io_fail(LAYER_FS_ENOSYS));
});
io_eff(CID(LayerFs.make), function (kind, path, arg) { return io_fail(LAYER_FS_ENOSYS); });
io_eff(CID(LayerFs.fsync_dir), function (path) { return io_fail(LAYER_FS_ENOSYS); });
io_eff(CID(LayerFs.full_sync), function (path) { return io_fail(LAYER_FS_ENOSYS); });
io_eff(CID(LayerFs.rename_dir), function (from, to) { return io_fail(LAYER_FS_ENOSYS); });
io_eff(CID(LayerFs.remove_tree), function (path) { return io_fail(LAYER_FS_ENOSYS); });
io_eff(CID(LayerFs.create), function (path) { return io_fail(LAYER_FS_ENOSYS); });
io_eff(CID(LayerFs.put_at), function (dst, at_hi, at_lo, bytes) { return io_tup(dst, io_fail(LAYER_FS_ENOSYS)); });
io_eff(CID(LayerFs.copy_at), function (file, off_hi, off_lo, len_hi, len_lo, dst, at_hi, at_lo) {
  return io_tup(file, io_tup(dst, io_fail(LAYER_FS_ENOSYS)));
});
io_eff(CID(LayerFs.sync_file), function (dst) { return io_tup(dst, io_fail(LAYER_FS_ENOSYS)); });
io_eff(CID(LayerFs.release_unused), function () { return { $: CID(Unit) }; });
io_eff(CID(LayerFs.zstd_ready), function () { return 0; });
io_eff(CID(LayerFs.xz_ready), function () { return 0; });
io_eff(CID(LayerFs.small_block), function (file, hi, lo, len, span, dst, at, level) {
  return io_tup(file, io_tup(dst, io_fail(LAYER_FS_ENOSYS)));
});
io_eff(CID(LayerFs.compressed_blocks), function (file, hi, lo, len, block, dst, at, level) {
  return io_tup(file, io_tup(dst, io_fail(LAYER_FS_ENOSYS)));
});
io_eff(CID(LayerFs.equal_at), function (file, hi, lo, other_hi, other_lo, len) {
  return io_tup(file, 0);
});
