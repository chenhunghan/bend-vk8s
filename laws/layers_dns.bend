import Base
import ../src/layers/dns.bend as D
import ../src/cli/assets.bend as A

# Proposed: an unpinned release keeps normal speculation. A single
# CoreDNS archive permits deferral only for the matching ARM64 blob.
law layers_dns.unpinned:
  {D.Dns.bundled([]) == False{} : Bool}

law layers_dns.pinned:
  for +sum: String
  {D.Dns.bundled([A.AssetFile{"dns-layer.img.tgz", sum}]) == True{} : Bool}

law layers_dns.manifest:
  for +digest: String
  for +arch: String
  {D.Dns.defer_prefetch(False{}, digest, arch) == False{} : Bool}
