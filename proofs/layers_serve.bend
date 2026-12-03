import Base
import ../laws/layers_serve.bend as L

# Proofs of laws/layers_serve.bend: every law computes to the same value
# on both sides, the general ones too (they reduce on their variables).

def L.layers_serve.cap():
  {==}

def L.layers_serve.wait_max():
  {==}

def L.layers_serve.open_max():
  {==}

def L.layers_serve.reads():
  {==}

def L.layers_serve.read_ms():
  {==}

def L.layers_serve.read_max():
  {==}

def L.layers_serve.read.empty():
  {==}

def L.layers_serve.read.part():
  {==}

def L.layers_serve.read.newline():
  {==}

def L.layers_serve.read.newline_first():
  {==}

def L.layers_serve.read.at_max():
  {==}

def L.layers_serve.read.over_max():
  {==}

def L.layers_serve.key():
  {==}

def L.layers_serve.key.layer(l, c):
  {==}

def L.layers_serve.accept.start():
  {==}

def L.layers_serve.accept.last():
  {==}

def L.layers_serve.accept.full():
  {==}

def L.layers_serve.accept.opened():
  {==}

def L.layers_serve.accept.closed():
  {==}

def L.layers_serve.accept.closed_zero():
  {==}

def L.layers_serve.admit.start(k):
  {==}

def L.layers_serve.admit.same_image():
  {==}

def L.layers_serve.admit.other_image():
  {==}

def L.layers_serve.admit.cap():
  {==}

def L.layers_serve.admit.cap_join():
  {==}

def L.layers_serve.admit.below_cap():
  {==}

def L.layers_serve.admit.wait_full():
  {==}

def L.layers_serve.admit.wait_last():
  {==}

def L.layers_serve.take.busy():
  {==}

def L.layers_serve.take.three():
  {==}

def L.layers_serve.woken.three():
  {==}

def L.layers_serve.woken.other():
  {==}

def L.layers_serve.done.three():
  {==}

def L.layers_serve.done.again():
  {==}

def L.layers_serve.done.others():
  {==}

def L.layers_serve.done.others_woken():
  {==}

def L.layers_serve.reply.had(after, e):
  {==}

def L.layers_serve.reply.after(e):
  {==}

def L.layers_serve.reply.failed():
  {==}

def L.layers_serve.reply.not_in_image():
  {==}

def L.layers_serve.reply.failed_long():
  {==}

def L.layers_serve.reply.bad():
  {==}

def L.layers_serve.reply.busy():
  {==}

def L.layers_serve.reply.bad_reads():
  {==}

def L.layers_serve.reply.busy_reads():
  {==}

def L.layers_serve.reply.not_in_image_reads():
  {==}
def L.layers_serve.spawn.on():
  {==}

def L.layers_serve.spawn.taken():
  {==}

def L.layers_serve.spawn.unset():
  {==}

def L.layers_serve.spawn.zero():
  {==}

def L.layers_serve.spawn.off(taken):
  {==}

def L.layers_serve.log():
  {==}

def L.layers_serve.ms.same_day():
  {==}

def L.layers_serve.ms.next_day():
  {==}

def L.layers_serve.ms.same():
  {==}

def L.layers_serve.ms.whole_ms():
  {==}

def L.layers_serve.ms.back_secs():
  {==}

def L.layers_serve.ms.back_ms():
  {==}

def L.layers_serve.ms.back_day():
  {==}

def L.layers_serve.phases.render():
  {==}

def L.layers_serve.phases.zero_render():
  {==}

def L.layers_serve.phases.total():
  {==}

def L.layers_serve.phases.add():
  {==}

def L.layers_serve.phases.add_zero():
  {==}

def L.layers_serve.phases.line():
  {==}

def L.layers_serve.fill.line():
  {==}

def L.layers_serve.spawn_v3_unset():
  {==}

def L.layers_serve.spawn_v3_zero():
  {==}

def L.layers_serve.spawn_v3_taken():
  {==}

def L.layers_serve.diff_line_once():
  {==}

def L.layers_serve.diff_line_read():
  {==}

def L.layers_serve.gc.first():
  {==}

def L.layers_serve.gc.every():
  {==}

def L.layers_serve.gc.lock(r):
  {==}

def L.layers_serve.gc.quiet():
  {==}

def L.layers_serve.gc.loud_removed(s, k, b):
  {==}

def L.layers_serve.gc.loud_skipped(k, b):
  {==}

def L.layers_serve.gc.loud_tmp(b):
  {==}

def L.layers_serve.gc.loud_blobs():
  {==}

def L.layers_serve.gc.line():
  {==}

def L.layers_serve.gc.busy():
  {==}
