#!/usr/bin/env python3
# BTB example program (hand-assembled hex for the generic sim loader).
# usage: gen_btb.py [outdir]   (default: this folder; run_poc.sh / run_perf.sh pass their build folder)
import os, sys
OUT=sys.argv[1] if len(sys.argv) > 1 else os.path.dirname(os.path.abspath(__file__)); BASE=0x60000000
def I(imm,rs1,f3,rd,op): return ((imm&0xfff)<<20)|(rs1<<15)|(f3<<12)|(rd<<7)|op
def U(imm,rd,op): return ((imm&0xfffff)<<12)|(rd<<7)|op
def R(f7,rs2,rs1,f3,rd,op): return (f7<<25)|(rs2<<20)|(rs1<<15)|(f3<<12)|(rd<<7)|op
def Bt(off,rs1,rs2,f3):
    o=off&0x1fff; return ((o>>12&1)<<31)|((o>>5&0x3f)<<25)|(rs2<<20)|(rs1<<15)|(f3<<12)|((o>>1&0xf)<<8)|((o>>11&1)<<7)|0x63
def J(off,rd=0):
    o=off&0x1fffff; return ((o>>20&1)<<31)|((o>>1&0x3ff)<<21)|((o>>11&1)<<20)|((o>>12&0xff)<<12)|(rd<<7)|0x6f
addi=lambda rd,rs,im:I(im,rs,0,rd,0x13)
def li(rd,v):
    v&=0xffffffff; lo=((v&0xfff)^0x800)-0x800; hi=((v-lo)>>12)&0xfffff; return [U(hi,rd,0x37),addi(rd,rd,lo)]
jalr=lambda rd,rs,im:I(im,rs,0,rd,0x67)
csrr=lambda rd,c:I(c,0,2,rd,0x73)
csrrw=lambda rd,c,rs:I(c,rs,1,rd,0x73)
csrrsi=lambda rd,c,uimm:I(c,uimm,6,rd,0x73)
csrrci=lambda rd,c,uimm:I(c,uimm,7,rd,0x73)
NOP3=[0x13,0x13,0x13]
def pte(phys,flags): return ((phys>>12)<<10)|flags
PP,PR,PW,PX,PU = 1,2,4,8,16
# extra encoders for the secret-recovery attack
srl  =lambda rd,rs1,rs2:R(0,rs2,rs1,5,rd,0x33)
sll  =lambda rd,rs1,rs2:R(0,rs2,rs1,1,rd,0x33)
slt  =lambda rd,rs1,rs2:R(0,rs2,rs1,2,rd,0x33)
sub  =lambda rd,rs1,rs2:R(0x20,rs2,rs1,0,rd,0x33)
add  =lambda rd,rs1,rs2:R(0,rs2,rs1,0,rd,0x33)
and_ =lambda rd,rs1,rs2:R(0,rs2,rs1,7,rd,0x33)
xor  =lambda rd,rs1,rs2:R(0,rs2,rs1,4,rd,0x33)
or_  =lambda rd,rs1,rs2:R(0,rs2,rs1,6,rd,0x33)
andi =lambda rd,rs,im:I(im,rs,7,rd,0x13)
srli =lambda rd,rs,sh:I(sh,rs,5,rd,0x13)
sltiu=lambda rd,rs,im:I(im,rs,3,rd,0x13)
mv   =lambda rd,rs:addi(rd,rs,0)
NOP=0x13
def emit(name,words_at):            # words_at: dict addr->word
    lines=[]
    for a in sorted(words_at): lines+=['@%x'%((a-BASE)>>2),'%08x'%(words_at[a]&0xffffffff)]
    open(os.path.join(OUT,name+'.hex'),'w').write('\n'.join(lines)+'\n')
    print('wrote',name+'.hex','(%d words)'%len(words_at))

# ---- btb_call: N indirect calls to a fixed function; measures that BTB
#      predicts the call+ret so cycle count drops vs baseline. ----
# ---- btb_call_nopred: the same, but first sets sbtbcfg.BPD (CSR 0x5C0 bit 0) =
#      the cost of turning prediction off (5A defense). A core without that CSR
#      ignores the write, so there it runs like btb_call. ----
def gen_btb_call(N=500, name='btb_call', nopred=False):
    m={}; pc=BASE
    def put(w):
        nonlocal pc; m[pc]=w; pc+=4
    if nopred:
        put(csrrsi(0,0x5C0,1))           # csrsi sbtbcfg, 1   (BPD = 1)
    FUNC=BASE+0x400            # function body address (fixed)
    for w in li(5,FUNC): put(w)          # t0 = FUNC
    for w in li(8,N): put(w)             # s0 = N
    loop=pc
    put(jalr(1,5,0))                     # jalr ra,0(t0)   indirect call
    put(addi(8,8,-1))                    # s0--
    put(Bt(loop-pc,8,0,1))               # bne s0,x0,loop
    spin=pc; put(J(0))                   # spin
    # function at FUNC: addi a0,a0,1 ; ret (jalr x0,0(ra))
    m[FUNC]=addi(10,10,1); m[FUNC+4]=jalr(0,1,0)
    emit(name,m)
    open(os.path.join(OUT,name+'.done'),'w').write('%x\n'%spin)
    print('%s spin=%08x'%(name,spin))

# ---- bpd_all / bpd_half: the csr workloads of run_perf.sh. Each round is timed into x12
#      (csrr cycle before and after; one warm-up round, then N timed rounds):
#        bpd_all   sbtbcfg.BPD = 1 for the whole program; a round = one indirect call
#        bpd_half  a round = a normal call, then a call with BPD = 1 just around it
#      The protected function returns from the LAST word of a 32-byte I-cache line, and the
#      next line is never executed ("cold" code, see perf_lib.inc). Without a prediction the
#      core fetches that line first and waits for memory (about LAT cycles), so the cost of
#      BPD grows with LAT. Before each round (not timed) a jump chain through two lines of
#      the same I-cache set (+8 KiB, +16 KiB) pushes the cold line out again (2-way, FIFO).
#      A core without the CSR ignores the writes. ----
csrr_cycle=lambda rd:csrr(rd,0xC00)
def gen_bpd(N=100, name='bpd_all', half=False):
    m={}; pc=BASE
    def put(w):
        nonlocal pc; m[pc]=w; pc+=4
    FUNC=BASE+0x400                      # normal function: return JALR at 0x404 (index 1)
    PFUNC=BASE+0x458                     # protected function: return JALR at 0x45c (index 23, last word)
    COLD=BASE+0x460                      # its fall-through line, never executed
    E1, E2 = COLD+0x2000, COLD+0x4000    # same I-cache set
    if not half:
        put(csrrsi(0,0x5C0,1))           # csrsi sbtbcfg, 1   (BPD = 1 for the whole program)
    for w in li(5,FUNC): put(w)          # t0 = normal function
    for w in li(9,PFUNC): put(w)         # s1 = protected function
    for w in li(8,N+1): put(w)           # s0 = N + 1 rounds (the first one is a warm-up)
    put(addi(12,0,0))                    # x12 = 0
    loop=pc
    put(J(E1-pc))                        # evict the cold line (not timed)
    back=pc
    put(csrr_cycle(7))
    if half:
        put(jalr(1,5,0))                 # normal call (BPD = 0)
        put(csrrsi(0,0x5C0,1))           # BPD = 1
        put(jalr(1,9,0))                 # protected call
        put(csrrci(0,0x5C0,1))           # BPD = 0
    else:
        put(jalr(1,9,0))                 # the call (BPD = 1)
    put(csrr_cycle(28))
    put(sub(6,28,7)); put(add(12,12,6))  # x12 += cycles of this round
    put(addi(6,0,N+1))
    put(Bt(8,8,6,1))                     # bne s0, x6: not the warm-up round
    put(addi(12,0,0))                    #   end of the warm-up round: restart the sum
    put(addi(8,8,-1))                    # s0--
    put(Bt(loop-pc,8,0,1))               # bne s0,x0,loop
    spin=pc; put(J(0))                   # spin
    m[FUNC]=addi(10,10,1); m[FUNC+4]=jalr(0,1,0)
    m[PFUNC]=addi(10,10,2); m[PFUNC+4]=jalr(0,1,0)
    m[E1]=J(E2-E1); m[E2]=J(back-E2)
    js=[a for a,w in m.items() if w&0x7f==0x67]
    assert len(set((a>>2)&31 for a in js))==len(js), 'two JALRs share an original-BTB index'
    assert ((PFUNC+4)>>2)&7==7 and COLD==PFUNC+8
    emit(name,m)
    open(os.path.join(OUT,name+'.done'),'w').write('%x\n'%spin)
    print('%s spin=%08x'%(name,spin))

if __name__=='__main__':
    gen_btb_call()
    gen_btb_call(name='btb_call_nopred', nopred=True)
    gen_bpd(name='bpd_all')
    gen_bpd(name='bpd_half', half=True)
