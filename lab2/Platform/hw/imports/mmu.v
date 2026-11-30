//-----------------------------------------------------------------
// MMU
//-----------------------------------------------------------------

`include "../riscv_defs.v"

module mmu
#(
     parameter  D_ADDR_MIN = 32'h60000000
    ,parameter  D_ADDR_MAX = 32'hFFFFFFFF
    ,parameter  SUPPORT_CDMA = 1
    ,parameter  SUPPORT_ROM = 1
)
(
     input          clk_i
    ,input          rst_i
    ,input  [31:0]  satp_i
    ,input  [1:0]   priv_i          // current privilege level (`PRIV_USER / `PRIV_SUPER / `PRIV_MACHINE)
    ,input          mstatus_sum_i   // mstatus.SUM
    ,input          mstatus_mxr_i   // mstatus.MXR
    ,input          sfence_i        // 1 while an sfence.vma is executing

    // LSU Interface
    ,input  [31:0]  fetch_pc_i
    ,input          fetch_rd_i
    ,input  [31:0]  lsu_in_addr_i
    ,input  [31:0]  lsu_in_data_i
    ,input          lsu_in_rd_i
    ,input          lsu_in_wr_i
    ,input  [ 3:0]  lsu_in_mask_i
    ,input          lsu_in_flush_i
    ,input          lsu_in_invalidate_i
    ,input          lsu_in_writeback_i
    ,input          lsu_in_zero_i
    ,input          lsu_in_i_invalidate_i

    ,output [31:0]  fetch_out_value_o
    ,output         fetch_out_valid_o
    ,output [31:0]  lsu_out_value_o
    ,output         lsu_out_valid_o

    // Dcache Interface
    ,input  [31:0]  dcache_in_value_i
    ,input          dcache_in_valid_i

    ,output [31:0]  dcache_addr_o
    ,output [31:0]  dcache_value_o
    ,output         dcache_rd_o        
    ,output         dcache_wr_o        
    ,output [ 3:0]  dcache_mask_o      
    ,output reg     dcache_flush_o     
    ,output reg     dcache_invalidate_o
    ,output reg     dcache_writeback_o 
    ,output reg     dcache_zero_o
 
    // CDMA
    // only input, reuse dcache output
    ,input [31:0]   cdma_data_i
    ,input          cdma_valid_i
    ,input [1:0]    cdma_exception_i
    ,output         cdma_wr_o
    ,output         cdma_rd_o

    // Icache Interface
    ,input  [31:0]  icache_in_value_i
    ,input  [31:0]  bootrom_in_value_i
    ,input          icache_in_valid_i
    ,output [31:0]  icache_addr_o
    ,output         icache_rd_o
    ,output reg     icache_invalidate_o

    // exception 
    ,input  [1:0]   dcache_exception_i
    ,input          icache_exception_i
    ,output         read_except_o     
    ,output         write_except_o
    ,output         exe_except_o  
    ,output         fetch_recheck_o    // F8: re-raises fetch_rd_i once (OR-ed in by PipelineCPU)
);

localparam PPN_SIZE             = 20;

wire itlb_req = fetch_rd_i;
wire dtlb_req = lsu_in_rd_i || lsu_in_wr_i;
// ---- PAGING DEADLOCK FIX (robust) ----
reg walk_is_i;        // 1 = active PTW walk serves the ITLB
reg i_outstanding;    // an instruction fetch is requested but not yet delivered
wire i_need = fetch_rd_i || i_outstanding;
// 4B: invalidate both TLBs when satp changes or sfence.vma executes
reg  [31:0] satp_q;
wire tlb_flush = (satp_i != satp_q) || sfence_i;
// a page walk that was in progress when the TLB was cleared read the old page table
// (or ran with the old satp): it is dropped, neither written to the TLB nor reported as a fault,
// and the access walks again. Without this, a walk started before a satp write / sfence.vma
// writes its stale translation after the flush.
reg         walk_stale_q;
wire        walk_dropped;
// the TLB was cleared or satp changed: the entry an outstanding fetch was judged
// against no longer translates it, so the fetch must be judged again
wire        tlb_ctx_change = tlb_flush || (satp_i != satp_q);

wire [31:0] itlb_entry_o;
wire [31:0] dtlb_entry_o;
wire itlb_hit, dtlb_hit;
wire itlb_valid, dtlb_valid;

reg  [31:0] update_entry;
wire        is_pte;
wire        is_update;

// M-mode is never translated (no MPRV): paging applies only to S and U
wire        vm_enable   = satp_i[`SATP_MODE_R] && (priv_i != `PRIV_MACHINE);
wire [ 8:0] vm_asid     = satp_i[`SATP_ASID_R];
wire [31:0] vm_ppn      = {satp_i[`SATP_PPN_R],12'b0};

wire [31:0] ptw_pte_addr_o;
wire [31:0] ptw_pte_value_o;
wire  [2:0] ptw_pte_fault_o;   // fault of a failed page walk, valid in that walk's UPDATE cycle only
wire  [2:0] ptw_pte_fault_raw; // mmu_ptw's pte_fault_o (stays set until the walker is idle)

reg [31:0] dcache_addr_r;
reg [31:0] icache_addr_r;
reg [ 3:0] dcache_mask_r;

// ---------------------------------------
// Output Control
//----------------------------------------

wire req_d_rd; 
wire req_d_wr;
wire req_i_rd;
wire vm_d_rd;
wire vm_d_wr;
wire vm_i_rd;

// faulting-access fix (F13, F14), see the block at the end of this module
wire d_checked;       // this data access hit the DTLB in this and the previous cycle
wire d_fault_done;    // end this data access as a page fault, without performing it
wire ptw_fail;        // the current UPDATE belongs to a failed page walk
reg  d_hit_q;
reg  d_walk_fault_q;

// instruction page fault (F8), see the block at the end of this module
wire i_new_req;       // a fetch request from the pipeline (fetch_rd_i that is not a recheck pulse)
wire i_judge;         // fetch_rd_i while the ITLB really holds the fetched page
reg  i_judge_q;       // exe_except_r is the verdict for the outstanding fetch
reg  i_judged_q;      // the outstanding fetch has been judged
reg  i_xfault_q;      // verdict for the outstanding fetch, kept until it is delivered
reg  i_walk_fault_q;  // the page walk for the outstanding fetch failed: deliver it as a fault
wire itlb_walk;       // itlb_miss, except in the cycle a failed fetch walk is delivered

// without addr error detection 
assign req_d_rd = lsu_in_rd_i;
assign req_d_wr = lsu_in_wr_i;
// a fetch request is held until the fetch is delivered, as in the translated path (vm_i_rd):
// paging may be turned off while a fetch is outstanding (a trap into M-mode)
assign req_i_rd = i_need;
// vm_d_rd / vm_d_wr: see the faulting-access block at the end of this module
assign vm_i_rd = i_need && itlb_hit;

// control cache output signal
wire dcache_rd_c = (vm_enable)? vm_d_rd : req_d_rd;
wire dcache_wr_c = (vm_enable)? vm_d_wr : req_d_wr;
wire icache_rd_c = (vm_enable)? vm_i_rd : req_i_rd;

wire d_flush     = (vm_enable)? (lsu_in_flush_i && dtlb_hit) : lsu_in_flush_i;
wire d_invalid   = (vm_enable)? (lsu_in_invalidate_i && dtlb_hit) : lsu_in_invalidate_i;
wire d_writeback = (vm_enable)? (lsu_in_writeback_i && dtlb_hit) : lsu_in_writeback_i;
wire d_zero      = (vm_enable)? (lsu_in_zero_i && dtlb_hit) : lsu_in_zero_i;

wire icache_valid;
wire dcache_valid;

// ============================== //
//           IF Selector          //
// ============================== //

localparam MAX_ROM_ADDR = 32'h0000_1000;
wire [31:0] fetch_value_w;
wire icache_valid_w;

// ---- STALE ICACHE RESPONSE FIX (F3) ----
// icache_plus has no request handshake: it looks up whatever address it is shown and refills it
// on a miss. Some refills are for addresses nobody waits for (the ROM region right after reset,
// or {stale ITLB PPN, pc[11:0]} while the ITLB walks for a new page, e.g. on a trap). Such a
// refill later raises icache_vld_o while a different fetch is pending, and that fetch receives
// the wrong line ("inst=0" as the first instruction after reset and after a trap).
// icache_vld_o is 1 only while the icache is idle, so a valid that follows a valid on the same
// line is the hit result for the address shown now. A refill completion is never preceded by a
// valid: it is ignored, and the icache re-delivers the line as a hit one cycle later.
reg        ic_vld_q;
reg [26:0] ic_line_q;
always @(posedge clk_i or negedge rst_i) begin
    if(~rst_i) begin ic_vld_q <= 1'b0; ic_line_q <= 27'b0; end
    else begin ic_vld_q <= icache_in_valid_i; ic_line_q <= icache_addr_o[31:5]; end
end
wire icache_hit_valid = icache_in_valid_i && ic_vld_q && (icache_addr_o[31:5] == ic_line_q);

generate
if (SUPPORT_ROM) begin : gen_rom_support
    assign fetch_value_w = (icache_addr_o >= MAX_ROM_ADDR)? icache_in_value_i: bootrom_in_value_i;
    assign icache_valid_w = icache_hit_valid || (icache_addr_o <= MAX_ROM_ADDR);
end else begin :gen_only_icache
    assign fetch_value_w = icache_in_value_i;
    assign icache_valid_w = icache_hit_valid;
end
endgenerate

// ============================== //
//      Data Input Selection      //
// ============================== //

wire d_cachable_w;
wire d_cachable;
reg d_cacheable_pre;    // select current input is cdma or dcache
reg d_valid;
reg [31:0] data_i;
reg [1:0] d_execption_i;

generate 
if(SUPPORT_CDMA) begin : gen_cdma_support
    /* verilator lint_off CMPCONST */
    assign d_cachable = (dcache_addr_r >= D_ADDR_MIN) && (dcache_addr_r <= D_ADDR_MAX); 
    // support for cdma and dcache selection    
    always @(posedge clk_i or negedge rst_i)begin
        if(~rst_i)begin
            d_cacheable_pre <= 1;
        end else begin
            d_cacheable_pre <= d_cachable_w;
        end
    end
end else begin : gen_only_dcache
    // always choose dcache input
    assign d_cachable = 1;
    always @(posedge clk_i or negedge rst_i)begin
        if(~rst_i)begin
            d_cacheable_pre <= 1'b1;
        end else begin
            d_cacheable_pre <= 1'b1;    
        end
    end
end
endgenerate

always @(*)begin
    if(d_cacheable_pre)begin
        d_valid = dcache_in_valid_i;
        data_i = dcache_in_value_i;
        d_execption_i = dcache_exception_i;
    end else begin
        d_valid = cdma_valid_i;
        data_i = cdma_data_i;
        d_execption_i = cdma_exception_i;
    end
end

// ---------------------------------------
// Output Cache Controler
//----------------------------------------

wire [31:0] dcache_wb_data_value;
wire [31:0] d_ctrl_addr;
wire [31:0] d_ctrl_data;

mmu_cache_ctrl u_mmu_cache_ctrl(
    .clk_i           (clk_i),
    .rst_i           (rst_i),

    // mmu internal interface
    .mmu_dcache_rd_i (dcache_rd_c),
    .mmu_dcache_wr_i (dcache_wr_c),
    .mmu_dcache_addr_i(dcache_addr_r),
    .mmu_dcache_wr_data_i(lsu_in_data_i),
    .mmu_dcache_mask_i(dcache_mask_r),
    .mmu_cachable_i  (d_cachable),
    .mmu_d_oper_i    (d_invalid || d_writeback  || d_flush),
    .dcache_valid_o  (dcache_valid),
    .dcache_wb_data_o(dcache_wb_data_value),

    .mmu_icache_rd_i (icache_rd_c),
    .mmu_icache_addr_i(icache_addr_r),
    .mmu_i_oper_i(icache_invalidate_o),

    // mmu dcache & cdma interface
    .mmu_dcache_rd_o (dcache_rd_o),
    .mmu_dcache_wr_o (dcache_wr_o),
    .mmu_dcache_addr_o(dcache_addr_o),
    .mmu_dcache_wr_data_o(dcache_value_o),
    .mmu_dcache_mask_o(dcache_mask_o),
    .mmu_dcachable_o  (d_cachable_w),
    .dcache_mmu_valid_i(d_valid),
    .dcache_wb_data_i(data_i),

    .mmu_dma_rd_o (cdma_rd_o),
    .mmu_dma_wr_o (cdma_wr_o),

    // mmu icache interface
    .icache_mmu_valid_i(icache_valid_w),
    .icache_valid_o  (icache_valid),
    .mmu_icache_addr_o(icache_addr_o),
    .mmu_icache_rd_o (icache_rd_o)
);

assign fetch_out_value_o    = fetch_value_w;
assign fetch_out_valid_o    = (vm_enable)?((icache_valid && itlb_hit) || i_walk_fault_q):(icache_valid);
assign lsu_out_value_o      = dcache_wb_data_value;
// lsu_out_valid_o: see the faulting-access block at the end of this module

always @(*)begin
    dcache_addr_r = 32'h0;
    icache_addr_r = 32'h0;
    dcache_mask_r = 0;

    if(!vm_enable)
        dcache_addr_r = lsu_in_addr_i;
    else if(is_pte)
        dcache_addr_r = ptw_pte_addr_o;
    else
        dcache_addr_r = {dtlb_entry_o[29:10],lsu_in_addr_i[11:0]};
    
    if(!vm_enable)
        icache_addr_r = fetch_pc_i;
    else
        icache_addr_r = {itlb_entry_o[29:10],fetch_pc_i[11:0]};


    if(dcache_rd_c)
        dcache_mask_r = 4'hf;
    else if(dcache_wr_c)
        dcache_mask_r = lsu_in_mask_i;
    else
        dcache_mask_r = 4'h0;
end

// Others signal
always @(posedge clk_i or negedge rst_i) begin
    if(~rst_i)begin
        dcache_invalidate_o <= 1'b0;
        dcache_flush_o <= 1'b0;
        dcache_writeback_o <= 1'b0;
        dcache_zero_o <= 1'b0;
        icache_invalidate_o <= 1'b0;
    end else begin
        dcache_invalidate_o <= d_invalid;
        dcache_flush_o <= d_flush;
        dcache_writeback_o <= d_writeback;
        dcache_zero_o <= d_zero;
        icache_invalidate_o <= lsu_in_i_invalidate_i;
    end
end

// ============================= //
//      Page Fault Exeption      //
// ============================= //

// 4A privilege check (RISC-V privileged spec, Sv32)
//   U-mode : may only touch pages with U=1
//   S-mode : may read/write U=1 pages only when mstatus.SUM=1; may never execute U=1 pages
//   M-mode : not restricted by the U bit
wire d_user_page = dtlb_entry_o[`PAGE_USER];
wire i_user_page = itlb_entry_o[`PAGE_USER];
wire d_priv_ok = (priv_i == `PRIV_USER)  ?  d_user_page
               : (priv_i == `PRIV_SUPER) ? (~d_user_page || mstatus_sum_i)
               : 1'b1;
wire i_priv_ok = (priv_i == `PRIV_USER)  ?  i_user_page
               : (priv_i == `PRIV_SUPER) ? ~i_user_page
               : 1'b1;

// exception register
reg read_except_r;
reg write_except_r;
reg exe_except_r;

// F15: the permission check above may use a DTLB/ITLB entry left over from before paging was
// turned off; a page fault exists only while paging is on
assign read_except_o = read_except_r && vm_enable;
assign write_except_o = write_except_r && vm_enable;
// exe_except_o: see the instruction-page-fault block at the end of this module

always @(posedge clk_i or negedge rst_i)begin
    if(~rst_i)begin
        read_except_r <= 1'b0;
        write_except_r <= 1'b0;
        exe_except_r <= 1'b0; 
    end else begin
        // 4A: check the entry that actually translates this access (hit, not just
        // valid), and add the privilege check (U bit vs priv_i, SUM, MXR)
        read_except_r  <= ptw_pte_fault_o[0] || (vm_enable && dtlb_hit && lsu_in_rd_i &&
            (~(dtlb_entry_o[`PAGE_READ] || (mstatus_mxr_i && dtlb_entry_o[`PAGE_EXEC])) || ~d_priv_ok));
        write_except_r <= ptw_pte_fault_o[1] || (vm_enable && dtlb_hit && lsu_in_wr_i &&
            (~dtlb_entry_o[`PAGE_WRITE] || ~d_priv_ok));
        exe_except_r   <= ptw_pte_fault_o[2] || (vm_enable && itlb_hit && fetch_rd_i &&
            (~itlb_entry_o[`PAGE_EXEC] || ~i_priv_ok));
    end
end

// ---------------------------------------
// TLB
//----------------------------------------

reg [19:0] itlb_vpn_i;
reg [19:0] dtlb_vpn_i;

mmu_tlb #(
    .PPN_SIZE(PPN_SIZE)
)ITLB(
    .clk_i    (clk_i),
    .rst_i    (rst_i),
    .addr_i   (itlb_vpn_i),
    .entry_i  (update_entry),
    .update_i (is_update && walk_is_i && ~ptw_fail && ~walk_dropped),    // a failed walk leaves the ITLB unchanged
    .flush_i  (tlb_flush),
    .hit_o    (itlb_hit),
    .valid_o  (itlb_valid),
    .entry_o  (itlb_entry_o)
);

mmu_tlb #(
    .PPN_SIZE(PPN_SIZE)
)DTLB(
    .clk_i    (clk_i),
    .rst_i    (rst_i),
    .addr_i   (dtlb_vpn_i),
    .entry_i  (update_entry),
    .update_i (is_update && ~walk_is_i && ~ptw_fail && ~walk_dropped),   // a failed walk leaves the DTLB unchanged
    .flush_i  (tlb_flush),
    .hit_o    (dtlb_hit),
    .valid_o  (dtlb_valid),
    .entry_o  (dtlb_entry_o)
);

always @(*)begin
    itlb_vpn_i      = 20'b0;
    dtlb_vpn_i      = 20'b0;
    update_entry    = 32'b0;

    if(is_update)
    begin
        if(walk_is_i) begin itlb_vpn_i = ptw_pte_addr_o[19:0]; update_entry = ptw_pte_value_o; end
        else          begin dtlb_vpn_i = ptw_pte_addr_o[19:0]; update_entry = ptw_pte_value_o; end
    end
    else 
    begin
        itlb_vpn_i = fetch_pc_i[31:12];
        dtlb_vpn_i = lsu_in_addr_i[31:12];
    end
end

// ---------------------------------------
// PTW
//----------------------------------------

wire itlb_miss = i_need && ~itlb_hit;
wire dtlb_miss = dtlb_req && ~dtlb_hit;

wire [31:0] ptw_resp_data_i  = dcache_wb_data_value;
wire        ptw_resp_valid_i = dcache_valid;
wire        ptw_req_valid_i  = (itlb_walk || (dtlb_miss && ~d_walk_fault_q)) && vm_enable;
wire        ptw_error_i      = d_execption_i[0];
wire [31:0] ptw_req_addr_i;

// walk for the fetch address only when the ITLB actually misses (not merely because a
// fetch is still outstanding); otherwise a DTLB miss would walk the wrong address
assign ptw_req_addr_i = (itlb_walk) ? fetch_pc_i : 
                        (dtlb_req) ? lsu_in_addr_i : 32'b0;

mmu_ptw ptw(
    .clk_i        (clk_i),
    .rst_i        (rst_i),
    .satp_i       (satp_i),
    .req_addr_i   (ptw_req_addr_i),
    .req_valid_i  (ptw_req_valid_i),
    .resp_data_i  (ptw_resp_data_i),
    .resp_valid_i (ptw_resp_valid_i),
    .pte_errow_i  (ptw_error_i),
    .req_target_i ({itlb_walk, lsu_in_wr_i, lsu_in_rd_i}),
    .pte_addr_o   (ptw_pte_addr_o),
    .pte_value_o  (ptw_pte_value_o),
    .update_o     (is_update),
    .pte_fault_o  (ptw_pte_fault_raw),
    .ptw_work_o   (is_pte)
);

always @(posedge clk_i or negedge rst_i) begin
    if(~rst_i) begin walk_is_i<=1'b0; i_outstanding<=1'b0; satp_q<=32'b0; end
    else begin
        satp_q <= satp_i;
        if(ptw_req_valid_i && !is_pte) walk_is_i <= itlb_walk;
        if(i_new_req)          i_outstanding <= 1'b1;  // new request takes priority
        else if(fetch_out_valid_o) i_outstanding <= 1'b0;
    end
end

// ---- FAULTING ACCESS FIX (F13, F14) ----
// read_except_r / write_except_r are registers: they judge an access one cycle after the DTLB
// starts hitting it. Sending the access to the dcache in that first cycle let a store the check
// rejects reach memory anyway (F13). A data access is therefore sent only once the DTLB has hit it
// for two cycles (d_checked), and only if the except register for it is 0; if it is 1 the access
// ends at once as a fault (lsu_out_valid_o with the except register set) and is never performed.
// A failed page walk gives no translation, so the access used to wait forever (F14): the DTLB is
// not written, and in the next cycle the access ends as a fault the same way.
// mmu_ptw keeps its fault flag set until the walker is idle, so a stale flag could show up during
// the next walk; ptw_pte_fault_o is limited to the UPDATE cycle of the walk that failed (a failed
// walk returns a zero PTE, a successful one always has V=1).
wire d_req = lsu_in_rd_i || lsu_in_wr_i;
assign ptw_fail        = is_update && ~ptw_pte_value_o[`PAGE_PRESENT] && ~walk_dropped;
// (and to the side the walk served: mmu_ptw latches all three target bits at the start)
assign ptw_pte_fault_o = ptw_pte_fault_raw & {3{ptw_fail}} & {walk_is_i, ~walk_is_i, ~walk_is_i};
assign d_checked       = vm_enable && dtlb_hit && d_hit_q;
assign d_fault_done    = (d_checked && ~is_pte &&
                          ((lsu_in_rd_i && read_except_r) || (lsu_in_wr_i && write_except_r)))
                         || d_walk_fault_q;
assign vm_d_rd = (lsu_in_rd_i && d_checked && ~read_except_r) || is_pte;
assign vm_d_wr =  lsu_in_wr_i && d_checked && ~write_except_r;
assign lsu_out_valid_o = (vm_enable) ? ((dcache_valid && dtlb_hit) || d_fault_done) : dcache_valid;

always @(posedge clk_i or negedge rst_i) begin
    if(~rst_i) begin
        d_hit_q        <= 1'b0;
        d_walk_fault_q <= 1'b0;
    end else begin
        d_hit_q        <= vm_enable && dtlb_hit && d_req && ~lsu_out_valid_o;
        d_walk_fault_q <= ptw_fail && ~walk_is_i && d_req && ~d_walk_fault_q;
    end
end

// ---- INSTRUCTION PAGE FAULT (F8) ----
// exe_except_r (the permission check above) judges a fetch in the cycle after fetch_rd_i. fetch_rd_i is a
// one-cycle request and the instruction is delivered at least two cycles later, and a request that
// misses the ITLB was never judged against the entry its walk brings in. So:
//  - a verdict counts only if the ITLB really held the fetched page in the fetch_rd_i cycle
//    (itlb_hit, and not an UPDATE cycle, where itlb_vpn_i is not the fetch address); it is kept in
//    i_xfault_q until the fetch is delivered;
//  - when an outstanding fetch first hits the ITLB without a verdict (after its walk),
//    fetch_recheck_o raises fetch_rd_i once more (OR-ed in by PipelineCPU) so that check judges it;
//  - a failed walk for the fetch is not written to the ITLB; the fetch is delivered as a fault in
//    the next cycle (i_walk_fault_q), exe_except_r being set by ptw_pte_fault_o[2].
// lsu turns a faulting fetch into a NOP that carries the fault to EX, where CSR raises mcause 12.
assign itlb_walk       = itlb_miss && ~i_walk_fault_q;
assign fetch_recheck_o = vm_enable && i_outstanding && itlb_hit && ~is_update && ~i_judged_q;
assign i_new_req       = fetch_rd_i && ~fetch_recheck_o;
assign i_judge         = fetch_rd_i && vm_enable && itlb_hit && ~is_update;
assign exe_except_o    = vm_enable && ((i_walk_fault_q || i_judge_q) ? exe_except_r : i_xfault_q);

always @(posedge clk_i or negedge rst_i) begin
    if(~rst_i) begin
        i_judge_q      <= 1'b0;
        i_judged_q     <= 1'b0;
        i_xfault_q     <= 1'b0;
        i_walk_fault_q <= 1'b0;
    end else begin
        i_judge_q      <= i_judge;
        i_judged_q     <= ~tlb_ctx_change &&   // judged again after a flush / satp change
                          (i_judge || (i_judged_q && ~i_new_req && ~fetch_out_valid_o));
        i_xfault_q     <= (i_new_req || fetch_out_valid_o) ? 1'b0 :
                          i_judge_q ? exe_except_r : i_xfault_q;
        i_walk_fault_q <= ptw_fail && walk_is_i && i_need && ~i_walk_fault_q;
    end
end
// stale page walks: a TLB clear during a walk (is_pte) marks it; its UPDATE cycle is dropped
assign walk_dropped = is_update && (walk_stale_q || tlb_flush);
always @(posedge clk_i or negedge rst_i) begin
    if(~rst_i) walk_stale_q <= 1'b0;
    else if(!is_pte) walk_stale_q <= 1'b0;   // idle or UPDATE: the next walk starts clean
    else if(tlb_flush) walk_stale_q <= 1'b1;
end
endmodule
