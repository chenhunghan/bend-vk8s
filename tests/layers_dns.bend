import Base
import ../src/cli/assets.bend as A
import ../src/layers/dns.bend as D
import ../src/layers/pull.bend as P
import ../src/layers/store.bend as Y
import ../src/oci/size.bend as N

# CoreDNS 1.14.2 arm64, last layer of the official OCI export. Derive
# the chain and compression using the same functions as Pull.fills.go.
def candidate(+parent: String, +diff: String, blob: String, size: U32, +media: String) -> Bool:
  D.Dns.matches(P.Fill{Y.Lay.chain(parent, diff), diff, parent, P.Desc{media, blob, N.Size.of(size)}, P.Pull.comp(media)})

def check(label: String, hit: Bool) -> IO(Unit):
  IO.print(Bool.pick(String, hit, "PASS ", "FAIL ") ++ label)

def main() -> IO(Unit):
  do IO<Unit>:
    +parent : String = "sha256:512ca4b17f9d265a7c0bf3d5cba716ac2f197dc057786c2c4fbb0625548f099c"
    +diff : String = "sha256:d57ab43be2c98934f2fa548b6be4ea1d06d9b87d6c9c17a0a6550800475aaa6f"
    +blob : String = "sha256:0f16a80168755f82fa2c2dd16febb5f7df078271c165e8f5ac6d5ce113e97de4"
    +mt : String = "application/vnd.oci.image.layer.v1.tar+gzip"
    check("Docker Hub export", candidate(parent, diff, blob, 20041647, "application/vnd.docker.image.rootfs.diff.tar.gzip"))
    check("CoreDNS OCI descriptor", candidate(parent, diff, blob, 20041647, mt))
    check("other parent", Bool.not(candidate("", diff, blob, 20041647, mt)))
    check("other diffID", Bool.not(candidate(parent, parent, blob, 20041647, mt)))
    check("other blob", Bool.not(candidate(parent, diff, diff, 20041647, mt)))
    check("other length", Bool.not(candidate(parent, diff, blob, 20041646, mt)))
    check("other encoding", Bool.not(candidate(parent, diff, blob, 20041647, "application/vnd.oci.image.layer.v1.tar+zstd")))
    check("one pinned archive", D.Dns.bundled([A.AssetFile{"dns-layer.img.tgz", "digest"}]))
    check("unpublished layer", Bool.not(D.Dns.bundled([])))
    check("different archive", Bool.not(D.Dns.bundled([A.AssetFile{"node.img.tgz", "digest"}])))
    check("ambiguous archive", Bool.not(D.Dns.bundled([A.AssetFile{"dns-layer.img.tgz", "a"}, A.AssetFile{"dns-layer.img.tgz", "b"}])))
    check("manifest requests stay eager", Bool.not(D.Dns.defer_prefetch(False{}, blob, "arm64")))
    check("other blobs stay eager", Bool.not(D.Dns.defer_prefetch(True{}, diff, "arm64")))
    check("other platforms stay eager", Bool.not(D.Dns.defer_prefetch(True{}, blob, "amd64")))
