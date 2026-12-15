import Base
import ./pull.bend as P
import ../oci/size.bend as N
import ../cli/assets.bend as A
import ../cli/manifest.bend as M
import ../guest/plan.bend as PL

def Dns.blob() -> String:
  "sha256:0f16a80168755f82fa2c2dd16febb5f7df078271c165e8f5ac6d5ce113e97de4"

# The mirror can start fetching the original 19 MiB blob before the
# layer filler publishes its packed copy. A late download survives the
# filler's cache expiry hint. Defer only speculative blob requests.
# A real GET still works even if the packed download fails.
def Dns.bundled(files: List<&2, A.AssetFile>) -> Bool:
  match files:
    case Con{A.AssetFile{"dns-layer.img.tgz", sum}, Nil{}}:
      True{}
    case _:
      False{}

def Dns.defer_if_pinned(candidate: Bool, +arch: String) -> Bool:
  match candidate:
    case False{}:
      False{}
    case True{}:
      Dns.bundled(A.Assets.set_files(["dns-layer"], M.Manifest.sets_for(arch)))

def Dns.defer_prefetch(blob: Bool, +digest: String, +arch: String) -> Bool:
  Dns.defer_if_pinned(blob && String.eq(arch, "arm64") && String.eq(digest, Dns.blob()), arch)

# scripts/guest/dns-layer.sh checks both OCI digests and the decoded
# filesystem before packing the optional CoreDNS 1.14.2 arm64 asset.
def Dns.matches(fl: P.Fill) -> Bool:
  match fl:
    case P.Fill{chain, diff, parent, +desc, P.CGzip{}}:
      String.eq(chain, "sha256:fa5273d71c2e806132ed3270a08926d3ab163aa92c117066dbde566ee36e0498")
        && String.eq(diff, "sha256:d57ab43be2c98934f2fa548b6be4ea1d06d9b87d6c9c17a0a6550800475aaa6f")
        && String.eq(parent, "sha256:512ca4b17f9d265a7c0bf3d5cba716ac2f197dc057786c2c4fbb0625548f099c")
        && String.eq(P.Desc.digest(desc), Dns.blob())
        && N.Size.is_eq(P.Desc.size(desc), N.Size.of(20041647))
    case _:
      False{}

def Dns.fetch(+tmp: String, +base: String, +version: String, f: A.AssetFile) -> String:
  "umask 077; [ -z \"$VK8S_LAYER_COMPRESSION\" ] && [ \"$(uname -sm)\" = 'Darwin arm64' ] || exit 1; t="
    ++ PL.Plan.sh_quote(tmp) ++ "; " ++ A.Assets.fetch_one_strict(base, version, f)
    ++ "chmod 644 \"$t/dns-layer.img\""
