// Stand-ins for interpreting host/init.bend off Linux.
io_eff(CID(Proc.signal), function (pid, sig) { return 38; });
io_eff(CID(Sys.term), function () { return 0; });
io_eff(CID(Sys.pending), function () { return 0; });
io_eff(CID(Sys.setenv), function (name, value) { return 0; });
io_eff(CID(Sys.clock), function () { return io_tup(1, io_tup(0, 0)); });
