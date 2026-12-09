import Base
import ../src/cli/ports.bend as PT

# Spec for src/cli/ports.bend: the host ports of one vk8s home.
#
# Proposed: every law in this file (docs/ref/isolated-instances.md, the
# owner's approved design of 2026-12-09). vcluster has no image cache,
# layer filler or node host; the defaults are today's vk8s ports
# (src/guest/plan.bend Plan.mirrors, src/layers/ask.bend Ask.port.v2,
# src/cli/nodehost.bend Nh.port), the range is the design's: above the
# filler's default and below the ephemeral ranges of Linux
# (net.ipv4.ip_local_port_range 32768-60999) and macOS (49152-65535).

# Proposed: no setting gives 15001, 32000, 16400, and writes no file.
law ports.default:
  {[PT.Ports.of("", "", ""), PT.Ports.settle("", "", "", False{}, "/h/.vk8s/ports", ""), Done{PT.Ports.default()}]
   == [Done{PT.Ports{15001, 32000, 16400}}, Done{PT.Ports{15001, 32000, 16400}}, Done{PT.Ports{15001, 32000, 16400}}]
   : List<&2, Result<&2, &2, String, PT.Ports>>}
law ports.default.no_file:
  {[PT.Ports.write_due(False{}, PT.Ports.default()), PT.Ports.is_default(PT.Ports.default())] == [False{}, True{}] : List<&2, Bool>}
# The default itself, spelled out, is the default.
law ports.default.spelled:
  {PT.Ports.of("15001", " 32000 ", "16400") == Done{PT.Ports{15001, 32000, 16400}} : Result<&2, &2, String, PT.Ports>}

# Proposed: a non-default value outside 32001..32767 (its whole block
# inside), a value that is not a number, or blocks that overlap, are
# refused.
law ports.range:
  {[PT.Ports.ok("32100", "32110", "32200"), PT.Ports.ok("32001", "32750", "32751"),
    PT.Ports.ok("32000", "", ""), PT.Ports.ok("32765", "", ""), PT.Ports.ok("15002", "", ""), PT.Ports.ok("x", "", ""),
    PT.Ports.ok("", "32768", ""), PT.Ports.ok("", "15001", ""), PT.Ports.ok("", "", "32752"), PT.Ports.ok("", "", "16401"),
    PT.Ports.ok("32100", "32103", ""), PT.Ports.ok("32100", "32104", ""), PT.Ports.ok("", "32216", "32200"),
    PT.Ports.ok("32216", "", "32200"), PT.Ports.ok("32217", "", "32200")]
   == [True{}, True{},
    False{}, False{}, False{}, False{},
    False{}, False{}, False{}, False{},
    False{}, True{}, False{},
    False{}, True{}] : List<&2, Bool>}
# The refusal names the setting and the range.
law ports.range.message:
  {[PT.Ports.of("40000", "", ""), PT.Ports.of("", "32000x", ""), PT.Ports.of("32100", "32101", "")] ==
   [Fail{"VK8S_CACHE_PORT=40000: a vk8s port setting must lie in 32001..32767 with all its 4 ports (at most 32764), or be unset for the default 15001"},
    Fail{"VK8S_LAYERS_PORT=32000x: a vk8s port setting must lie in 32001..32767, or be unset for the default 32000"},
    Fail{"the vk8s port blocks overlap: image cache 32100-32103 (VK8S_CACHE_PORT), layer filler 32101 (VK8S_LAYERS_PORT), node host 16400-16416 (VK8S_NODEHOST_PORT); choose values in 32001..32767 whose blocks do not overlap"}]
   : List<&2, Result<&2, &2, String, PT.Ports>>}
# For every value: one that is neither the default nor inside the range is
# refused.
law ports.range.refused:
  for +v: U32
  for +d: U32
  for +size: U32
  for e: {U32.is_eq(v, d) == False{} : Bool}
  for h: {PT.Ports.inside(v, size) == False{} : Bool}
  {PT.Ports.accept(v, d, size) == False{} : Bool}

# Proposed: the ports file. The first command with non-default ports
# writes them; later commands read them, and a setting may repeat a
# value but not change it.
law ports.file:
  {PT.Ports.file(PT.Ports{32100, 32110, 32200}) == "VK8S_CACHE_PORT=32100\nVK8S_LAYERS_PORT=32110\nVK8S_NODEHOST_PORT=32200\n" : String}
law ports.file.write_due:
  {[PT.Ports.write_due(False{}, PT.Ports{32100, 32000, 16400}), PT.Ports.write_due(True{}, PT.Ports{32100, 32110, 32200})] == [True{}, False{}] : List<&2, Bool>}
law ports.settle.read:
  {[PT.Ports.settle("", "", "", True{}, "/h/.vk8s/ports", "VK8S_CACHE_PORT=32100\nVK8S_LAYERS_PORT=32110\nVK8S_NODEHOST_PORT=32200\n"),
    PT.Ports.settle("32100", "", "32200", True{}, "/h/.vk8s/ports", "VK8S_CACHE_PORT=32100\nVK8S_LAYERS_PORT=32110\nVK8S_NODEHOST_PORT=32200\n")]
   == [Done{PT.Ports{32100, 32110, 32200}}, Done{PT.Ports{32100, 32110, 32200}}] : List<&2, Result<&2, &2, String, PT.Ports>>}
law ports.settle.differs:
  {PT.Ports.settle("", "32120", "", True{}, "/h/.vk8s/ports", "VK8S_CACHE_PORT=32100\nVK8S_LAYERS_PORT=32110\nVK8S_NODEHOST_PORT=32200\n")
   == Fail{"this home uses ports VK8S_CACHE_PORT=32100 VK8S_LAYERS_PORT=32110 VK8S_NODEHOST_PORT=32200 (/h/.vk8s/ports); unset VK8S_LAYERS_PORT or set it to 32110"}
   : Result<&2, &2, String, PT.Ports>}
# A home with no file and a setting for another home's default refuses
# nothing: only the file pins a home's ports.
law ports.settle.no_file:
  {PT.Ports.settle("32100", "", "", False{}, "/h/.vk8s/ports", "VK8S_CACHE_PORT=32200\n") == Done{PT.Ports{32100, 32000, 16400}} : Result<&2, &2, String, PT.Ports>}

# Proposed: reserved-ports lists API ports create treats as taken.
law ports.taken:
  {[PT.Ports.taken(False{}, "11000\n12001\n", 12001), PT.Ports.taken(False{}, " 11000 \n\nx\n", 11000), PT.Ports.taken(False{}, "11000\n", 11001),
    PT.Ports.taken(True{}, "", 11001), PT.Ports.taken(False{}, "", 11001)]
   == [True{}, True{}, False{}, True{}, False{}] : List<&2, Bool>}
law ports.cache_span:
  {[PT.Ports.cache_span(15001), PT.Ports.cache_span(32100)] == ["127.0.0.1:15001-15004", "127.0.0.1:32100-32103"] : List<&2, String>}
