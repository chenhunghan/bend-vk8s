import Base
import ../src/guest/containerd.bend as D

def verify(name: String, ok: Bool) -> IO(Unit):
  IO.print(Bool.pick(String, ok, "PASS ", "FAIL ") ++ name)

def main() -> IO(Unit):
  do IO<Unit>:
    +launcher : String = D.Containerd.launcher()
    +daemon : String = "3767af0036181088921aefcf99fc3bbef208d88cc697b7a79b8960b6525c2470  containerd"
    +client : String = "a914e8d53d71ac29cb3971e445733af4a3c41db22c0e485e4b220ee8687d5d5c  ctr"
    verify("matched v2.2.3 pair", D.Containerd.known(daemon, client))
    verify("custom client", Bool.not(D.Containerd.known(daemon, "custom")))
    verify("swapped commands", Bool.not(D.Containerd.known(client, daemon)))
    verify("unsupported Zig", String.is_empty(D.Containerd.output("0.15.0")))
    verify("daemon entry", String.contains(launcher, "case \"containerd\": entry0.Main()"))
    verify("client entry", String.contains(launcher, "case \"ctr\": entry1.Main()"))
    verify("unknown command", String.contains(launcher, "default: os.Exit(64)"))
    verify("no shim", Bool.not(String.contains(launcher, "shim")))
    verify("paired build keeps plugins and standard library inlining", String.contains(
      String.join(D.Containerd.build([], ".", "paired"), " "),
      "-buildmode=pie -tags=urfave_cli_no_docs -gcflags=all=-l -gcflags=std= -buildvcs=false"))
    verify("only selected command initializes CLI", String.eq(
      D.Containerd.cli("func init() {\n}\nfunc New() {\n\tapp := cli.NewApp()\n}\n"),
      "func setupCLI() {\n}\nfunc New() {\n\tsetupCLI()\n\tapp := cli.NewApp()\n}\n"))
    verify("missing app constructor", String.is_empty(D.Containerd.cli("func init() {\n}\n")))
    verify("ambiguous CLI setup", String.is_empty(D.Containerd.cli("func init() {\nfunc init() {\n\tapp := cli.NewApp()\n")))
