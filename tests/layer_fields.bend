import Base
import ../src/oci/grammar.bend as G
import ../src/layers/fill.bend as F

# The OCI sha256 encoding has exactly 64 lowercase hex digits. Exercise
# both ends of the string and both length boundaries.
def T.check(name: String, ok: Bool) -> IO(Unit):
  IO.print(Bool.pick(String, ok, "PASS ", "FAIL ") ++ name)

def T.field(k: String, l: String, expected: String) -> Bool:
  String.eq(Maybe.default(&2, String, F.Fill.field(k, l), "(missing)"), expected)

def main() -> IO(Unit):
  do IO<Unit>:
    +digits : String = "0123456789abcdef"
    +full : String = digits ++ digits ++ digits ++ digits
    +short : String = String.drop(full, 1n)
    T.check("lowercase hex", G.Gram.hex64(full))
    T.check("missing digit", Bool.not(G.Gram.hex64(short)))
    T.check("extra digit", Bool.not(G.Gram.hex64(full ++ "0")))
    T.check("uppercase first", Bool.not(G.Gram.hex64("A" ++ short)))
    T.check("nonhex last", Bool.not(G.Gram.hex64(short ++ "g")))
    T.check("empty digest", Bool.not(G.Gram.hex64("")))
    T.check("empty parent", T.field("parent ", "parent ", ""))
    T.check("keep whitespace", T.field("holder ", "holder  a b ", " a b "))
    T.check("short line", T.field("chain ", "chain", "(missing)"))
    T.check("wrong separator", T.field("chain ", "chain: abc", "(missing)"))
    T.check("empty prefix", T.field("", "size 1024", "size 1024"))
