import Base
import ../src/guest/local_dns.bend as D
import ../src/guest/plan.bend as P

# Proposed: local DNS can only replace an explicitly supported solo node's
# default Deployment. Other images and plans retain the upstream install.
law local_dns.disabled:
  for +steps: +List<P.Step>
  {D.LocalDns.plan(False{}, steps) == steps : +List<P.Step>}

law local_dns.no_bridge:
  for marker: String
  {D.LocalDns.enabled(False{}, marker) == False{} : Bool}

law local_dns.missing_marker:
  {D.LocalDns.enabled(True{}, "") == False{} : Bool}

law local_dns.fallback:
  for body: String
  for +s: P.Step
  for +rest: +List<P.Step>
  {D.LocalDns.choose(False{}, body, s, rest) == Con{s, rest} : +List<P.Step>}
