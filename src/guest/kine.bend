import Base

# Plan.store runs Kine only with the SQLite endpoint. The etcd profile
# starts its own etcd. Only specialize the exact v1.36.6 ARM64 input.
def Kine.input() -> String:
  "948e988426883994f3f4602e9c1b1a7afe7acdf49a56325c56a1baf10c0e0a58"

def Kine.commit() -> String:
  "c56253a9ac18635d00239f7d760dbcdce6bdc9bb"

def Kine.source_hash() -> String:
  "1c2f3050fd6b42d5a96af5906a8803f4885e05271bb065b001767a7c568f744c"

def Kine.output(+zig: String) -> String:
  Bool.pick(String, String.eq(zig, "0.14.1"),
    "f5feeab22df00c2ae487564a3f3a365b914d81ceea65f0d5b4fef51e5117ddf7",
    Bool.pick(String, String.eq(zig, "0.17.1"),
      "8488f23f3f0cdc0c85c732e610b0aee4d4a7c71e17349b98b46ea33fec802eb8", ""))

# Replace only the list of blank imports in pkg/endpoint/init.go.
def Kine.registration() -> String:
  "package endpoint\n\nimport _ \"github.com/k3s-io/kine/pkg/drivers/sqlite\"\n"

def Kine.flags() -> String:
  +x = String.append(" -X ", "github.com/k3s-io/kine/pkg/version.")
  "-s -w" ++ x ++ "GitCommit=c56253a" ++ x ++ "Version=v0.14.16.vcluster.4 -linkmode=external -extldflags=-static"

def Kine.build(env: +List<String>, src: String, exe: String) -> +List<String>:
  List.append(&2, String, env, ["GOOS=linux", "GOARCH=arm64", "CGO_ENABLED=1",
    "CC=zig cc -target aarch64-linux-musl", "CGO_CFLAGS=-DSQLITE_USE_ALLOCA=1 -Os -g0", "CGO_LDFLAGS=-Os -g0",
    "go", "-C", src, "build", "-p", "1", "-mod=readonly", "-buildvcs=false", "-trimpath",
    "-ldflags=" ++ Kine.flags(), "-o", exe, "."])
