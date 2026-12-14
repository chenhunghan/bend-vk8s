import Base
import ../src/guest/firewall.bend as F

# Proposed: kube-router v2.12.0 pkg/cmd/kube-router.go builds six
# informers. pkg/controllers/netpol/network_policy_controller.go
# consumes only Pods, Namespaces and NetworkPolicies. The original
# service, endpoint slice and node watches are unused by this controller.
law firewall.informers:
  for services: String
  for slices: String
  for +pods: String
  for nodes: String
  for +namespaces: String
  for +policies: String
  {F.Firewall.lines([services, slices, pods, nodes, namespaces, policies], 157)
    == [pods, namespaces, policies] : +List<String>}

law firewall.run:
  for +line: String
  {F.Firewall.lines([line], 298) == [line] : +List<String>}

law firewall.cleanup:
  for +line: String
  {F.Firewall.lines([line], 114) == [line] : +List<String>}

law firewall.unknown:
  {F.Firewall.known("custom  kube-router") == False{} : Bool}
