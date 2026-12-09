import Base
import ../laws/ports.bend as L
import ../src/cli/ports.bend as PT

def L.ports.default():
  {==}

def L.ports.default.no_file():
  {==}

def L.ports.default.spelled():
  {==}

def L.ports.range():
  {==}

def L.ports.range.message():
  {==}

def L.ports.range.refused(v, d, size, e, h):
  %Equal.sym(Bool, U32.is_eq(v, d), False{}, e) : {Bool.or(_, PT.Ports.inside(v, size)) == False{} : Bool}
  %Equal.sym(Bool, PT.Ports.inside(v, size), False{}, h) : {Bool.or(False{}, _) == False{} : Bool}
  {==}

def L.ports.file():
  {==}

def L.ports.file.write_due():
  {==}

def L.ports.settle.read():
  {==}

def L.ports.settle.differs():
  {==}

def L.ports.settle.no_file():
  {==}

def L.ports.taken():
  {==}

def L.ports.cache_span():
  {==}
