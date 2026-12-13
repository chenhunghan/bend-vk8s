// No native directory notification on the interpreter lane.
io_eff(CID(PathEvent.wait), function (path, ms) { return io_fail(38); });
