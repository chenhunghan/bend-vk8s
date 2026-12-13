import Base
import ../src/guest/controllers.bend as C
import ../src/guest/plan.bend as P

# Proposed: vk8s guest protocol for the two private-node daemons
# from vcluster pkg/k8s/k8s.go StartK8S. Pairing is specific to vk8s.
law controllers.other_role:
  for +marker: String
  {C.Pair.enabled(False{}, marker) == False{} : Bool}

law controllers.no_marker:
  {C.Pair.enabled(True{}, "") == False{} : Bool}

law controllers.disabled:
  for +c: P.Cfg
  for +steps: +List<P.Step>
  {C.Pair.plan(False{}, c, steps) == steps : +List<P.Step>}

law controllers.mismatch:
  for prog: String
  for ma: +List<String>
  for sa: +List<String>
  for tail: +List<P.Step>
  for +orig: +List<P.Step>
  {C.Pair.join(False{}, prog, ma, sa, tail, orig) == orig : +List<P.Step>}

law controllers.argv:
  for +prog: String
  for +ma: +List<String>
  for +sa: +List<String>
  for +tail: +List<P.Step>
  for orig: +List<P.Step>
  {C.Pair.join(True{}, prog, ma, sa, tail, orig) ==
    Con{P.Daemon{"kube-controller-manager", prog,
      Con{"--vk8s-paired-v1", List.append(&2, String, ma, Con{"--", sa})}}, tail} : +List<P.Step>}
