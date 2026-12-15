import Base
import ./pull.bend as P
import ../oci/size.bend as N
import ../cli/assets.bend as A
import ../guest/plan.bend as PL

# scripts/guest/dns-layer.sh checks both OCI digests and the decoded
# filesystem before packing the optional CoreDNS 1.14.2 arm64 asset.
def Dns.matches(fl: P.Fill) -> Bool:
  match fl:
    case P.Fill{chain, diff, parent, +desc, P.CGzip{}}:
      String.eq(chain, "sha256:fa5273d71c2e806132ed3270a08926d3ab163aa92c117066dbde566ee36e0498")
        && String.eq(diff, "sha256:d57ab43be2c98934f2fa548b6be4ea1d06d9b87d6c9c17a0a6550800475aaa6f")
        && String.eq(parent, "sha256:512ca4b17f9d265a7c0bf3d5cba716ac2f197dc057786c2c4fbb0625548f099c")
        && String.eq(P.Desc.digest(desc), "sha256:0f16a80168755f82fa2c2dd16febb5f7df078271c165e8f5ac6d5ce113e97de4")
        && N.Size.is_eq(P.Desc.size(desc), N.Size.of(20041647))
    case _:
      False{}

def Dns.fetch(+tmp: String, +base: String, +version: String, f: A.AssetFile) -> String:
  "umask 077; [ -z \"$VK8S_LAYER_COMPRESSION\" ] && [ \"$(uname -sm)\" = 'Darwin arm64' ] || exit 1; t="
    ++ PL.Plan.sh_quote(tmp) ++ "; " ++ A.Assets.fetch_one_strict(base, version, f)
    ++ "chmod 644 \"$t/dns-layer.img\""
