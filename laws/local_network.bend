import Base
import ../src/guest/local_network.bend as L
import ../src/guest/plan.bend as P

# Proposed: vk8s-specific local bridge and live expansion protocol.
law local_network.disabled:
  for +steps: +List<P.Step>
  {L.LocalNet.plan(False{}, steps) == steps : +List<P.Step>}

law local_network.classic:
  for action: String
  for +normal: +List<P.Step>
  {L.LocalNet.request(True{}, action, normal) == normal : +List<P.Step>}

law local_network.other:
  for +s: P.Step
  {L.LocalNet.pick(False{}, s) == s : P.Step}

law local_network.expand:
  for normal: +List<P.Step>
  {L.LocalNet.request(False{}, "local-pods-expand-v1", normal) ==
    [P.Plan.bb(["sh", "-c", L.LocalNet.activate()])] : +List<P.Step>}
