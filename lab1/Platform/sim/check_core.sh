# Lab 1 (provided by the TAs): pick the core to test. Sourced by sim/poc/run_poc.sh and
# sim/perf/run_perf.sh; not meant to be run on its own.
#
# In Lab 1 you change only the two files in hw/defenses/<name>/:
#   flush/   mmu.v  mmu_tlb.v    the TLB is cleared when satp changes and on sfence.vma
#   asid/    mmu.v  mmu_tlb.v    the TLB entries carry an ASID; cleared on sfence.vma
# hw/imports/ (and riscv_defs.v) must stay as handed out: it is the original
# core, the baseline every script compares with. CORE_SHA256 lists its files (line endings
# ignored).
#
#   DEFENSE=<name>   your core = imports/ with mmu.v and mmu_tlb.v taken from defenses/<name>/
#   (unset)          your core = the original core
#
# Needs PLATFORM and OUT. Sets SRC, DEFENSE_DESC, and writes the iverilog file lists
#   $OUT/orig.files   original core (imports/)
#   $OUT/yours.files  your core
# On a problem it prints what is wrong and exits with status 2.

SRC="$PLATFORM/hw"
mkdir -p "$OUT"
DEFENSE_DESC=$(python3 - "$SRC" "$PLATFORM/sim/CORE_SHA256" "${DEFENSE-}" "$OUT" <<'PY'
import hashlib, os, sys
src, sums, defense, out = sys.argv[1:5]
def die(*lines):
    print('\n'.join(lines), file=sys.stderr); sys.exit(2)
if not os.path.isfile(sums):
    die('check_core: missing %s (it comes with the lab; get it again from the handout)' % sums)
want = {}
for line in open(sums):
    if line.strip() and not line.startswith('#'):
        h, f = line.split(None, 1); want[f.strip()] = h
changed, missing = [], []
for f, h in sorted(want.items()):
    p = os.path.join(src, f)
    if not os.path.isfile(p):
        missing.append(f)
    elif hashlib.sha256(open(p, 'rb').read().replace(b'\r\n', b'\n')).hexdigest() != h:
        changed.append(f)
extra = sorted('imports/' + f for f in os.listdir(os.path.join(src, 'imports'))
               if f.endswith(('.v', '.vh')) and 'imports/' + f not in want)
if changed or missing or extra:
    die('check_core: hw/imports/ must stay as handed out (it is the original core).',
        *['  changed : ' + f for f in changed], *['  missing : ' + f for f in missing],
        *['  new file: ' + f for f in extra],
        'Put your changes in hw/defenses/<name>/ (flush or asid) and run with',
        'DEFENSE=<name>; restore imports/ from the handout (e.g. git checkout -- hw/imports).')
# the defenses and the files each one may change
DEFS = {'flush': ('mmu.v', 'mmu_tlb.v'), 'asid': ('mmu.v', 'mmu_tlb.v')}
core = sorted(os.path.join(src, f) for f in want
              if f.startswith('imports/') and f.endswith('.v'))
def write(name, files):
    with open(os.path.join(out, name), 'w') as fh: fh.write('\n'.join(files) + '\n')
write('orig.files', core)
if not defense:
    write('yours.files', core); print(''); sys.exit(0)
if defense not in DEFS:
    die('check_core: DEFENSE=%s is not a Lab 1 defense' % defense,
        'Valid names: %s (the folders in hw/defenses/)' % ', '.join(DEFS))
OWN = DEFS[defense]
mine = os.path.join(src, 'defenses', defense)
if not os.path.isdir(mine):
    die('check_core: no such folder hw/defenses/%s/ (get it again from the handout)' % defense)
have = sorted(os.listdir(mine))
other = [f for f in have if f not in OWN and not f.startswith('.')]
lack = [f for f in OWN if f not in have]
if other or lack:
    die('check_core: defenses/%s/ must hold exactly %s' % (defense, ', '.join(OWN)),
        *['  extra   : ' + f for f in other], *['  missing : ' + f for f in lack],
        'New modules go inside these files.')
write('yours.files', [f for f in core if os.path.basename(f) not in OWN] + [os.path.join(mine, f) for f in OWN])
print('defenses/%s/' % defense)
PY
) || exit 2
