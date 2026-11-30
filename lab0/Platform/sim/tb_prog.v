// -----------------------------------------------------------------------------
// Generic small-program testbench (no board, no TFLM, no UART).
//   PipelineCPU + real icache_plus + real dcache_pro + behavioral DDR.
//   A 2-instruction ROM stub jumps to 0x60000000 where the program is loaded.
//
//   +prog=<hex>  : $readmemh image. Addresses are written as @<word-index>
//                  where word-index = (phys_addr - 0x60000000) >> 2.
//   +done=<hex>  : finish when this PC retires (optional). Spin detection
//                  (same PC retiring > 50 times in a row) ends the run either way.
//   +max=<n>     : cycle cap (default 2,000,000)
//   +lat=<n>     : memory refill latency in cycles (default 12)
//   +dump=<n>    : number of integer registers x0..x(n-1) to print (default 16)
// -----------------------------------------------------------------------------
`timescale 1ns/1ps
module tb_prog;
    reg clk = 0, rst_n = 0;
    always #5 clk = ~clk;

    wire [31:0] i_addr, inst_ic;
    reg  [31:0] inst_rom;
    wire        i_inval, i_vld, i_exc;
    wire [3:0]  d_mask;
    wire        d_wr, d_rd, d_wb, d_inv, d_fl;
    wire [31:0] d_addr, d_wdata, d_rdata;
    wire        d_vld;
    wire [1:0]  d_exc;
    wire [31:0] cdma_do, cdma_ao;
    wire        cdma_rd, cdma_wr;

    // ---- behavioral DDR, single 8MB window at 0x60000000 (enough for PoCs) ----
    localparam [31:0] BASE = 32'h60000000, TOP = 32'h60800000;
    reg [31:0] mem [0:2097151];          // 2M words = 8 MB
    integer    i;
    reg [8*256-1:0] prog_hex;

    function [31:0] rdw(input [31:0] a);
        if (a >= BASE && a < TOP) rdw = mem[(a - BASE) >> 2];
        else                      rdw = 32'h0;
    endfunction
    task wrw(input [31:0] a, input [31:0] d);
        if (a >= BASE && a < TOP) mem[(a - BASE) >> 2] = d;
    endtask

    // ROM stub: lui t0,0x60000 ; jalr x0,0(t0)  -> jump to program _start
    reg [31:0] rom [0:3];
    initial begin
        rom[0]=32'h600002b7; rom[1]=32'h00028067; rom[2]=32'h00000013; rom[3]=32'h00000013;
    end
    always @(posedge clk) inst_rom <= rom[i_addr[3:2]];

    PipelineCPU dut(
        .clk(clk), .rst_n(rst_n),
        .i_mem_addr(i_addr), .inst_icache_i(inst_ic), .inst_bootrom_i(inst_rom),
        .i_mem_invalidate(i_inval), .i_valid(i_vld), .i_mem_exception(i_exc),
        .d_mem_ctrl(d_mask), .d_mem_wr_en(d_wr), .d_mem_rd_en(d_rd),
        .d_mem_addr(d_addr), .d_mem_wr_data(d_wdata),
        .d_mem_writeback(d_wb), .d_mem_invalidate(d_inv), .d_mem_flush(d_fl),
        .d_mem_rd_data(d_rdata), .d_mem_valid(d_vld), .d_mem_exception(d_exc),
        .cdma_data_o(cdma_do), .cdma_addr_o(cdma_ao), .cdma_rd_o(cdma_rd), .cdma_wr_o(cdma_wr),
        .cdma_valid_i(1'b0), .cdma_data_i(32'b0), .cdma_exception_i(2'b0)
    );

    // ---- shared refill / writeback model ----
    wire [31:0] im_addr, dm_addr;
    wire        i_req_rm, d_rm, d_wm;
    wire [255:0] d_wdata_l;
    integer     LAT;
    reg  irdy=0, icomp=0; reg [255:0] idat=0; integer icnt=0;
    reg  drdy=0, dcomp=0, wrdy=0, wcomp=0; reg [255:0] ddat=0; integer dcnt=0, wcnt=0; reg [31:0] da=0;

    function [255:0] rdline(input [31:0] a); integer k; begin
        for (k=0;k<8;k=k+1) rdline[k*32 +: 32] = rdw(a + k*4);
    end endfunction

    always @(posedge clk) begin
        irdy<=0; icomp<=0; drdy<=0; dcomp<=0; wrdy<=0; wcomp<=0;
        if (i_req_rm && !irdy && icnt==0) begin irdy<=1; icnt<=LAT; end
        else if (icnt>1) icnt<=icnt-1;
        else if (icnt==1) begin icnt<=0; icomp<=1; idat<=rdline({im_addr[31:5],5'd0}); end   // line-aligned
        if (d_rm && !drdy && dcnt==0) begin drdy<=1; dcnt<=LAT; da<=dm_addr; end
        else if (dcnt>1) dcnt<=dcnt-1;
        else if (dcnt==1) begin dcnt<=0; dcomp<=1; ddat<=rdline(da); end
        if (d_wm && !wrdy && wcnt==0) begin wrdy<=1; wcnt<=LAT;
            for (i=0;i<8;i=i+1) wrw(dm_addr + i*4, d_wdata_l[i*32 +: 32]);
        end
        else if (wcnt>1) wcnt<=wcnt-1;
        else if (wcnt==1) begin wcnt<=0; wcomp<=1; end
    end

    icache_plus ic(
        .clk(clk), .rst_n(rst_n), .pc_i(i_addr), .invalidate_i(i_inval),
        .cpu_inst_o(inst_ic), .i_exception(i_exc), .icache_vld_o(i_vld),
        .rm_rdy(irdy), .mem_addr(im_addr), .rm_success(1'b1), .rm_complete(icomp),
        .req_rm(i_req_rm), .rm_data(idat)
    );
    dcache_pro dc(
        .clk(clk), .rst_n(rst_n), .cpu_daddr_i(d_addr), .cpu_data_i(d_wdata),
        .mask_i(d_mask), .cpu_req_wr(d_wr), .cpu_req_rd(d_rd),
        .cpu_data_o(d_rdata), .dcache_data_vld_o(d_vld), .d_exception(d_exc),
        .invalidate_i(d_inv), .flush_i(d_fl), .writeback_i(d_wb),
        .mem_addr(dm_addr), .rm_rdy(drdy), .rm_data(ddat), .rm_success(1'b1),
        .rm_complete(dcomp), .rm_vld(d_rm),
        .wm_rdy(wrdy), .wm_data(d_wdata_l), .wm_vld(d_wm), .wm_success(1'b1), .wm_complete(wcomp)
    );

    // ---- run control: finish on done-PC retire, spin detection, or cap ----
    integer cyc, maxc, dumpn, retired;
    reg [31:0] donepc, last_wbpc; integer same_pc;
    reg use_done;

    task dump; integer r; begin
        $display("[TB] finished at cycle %0d, retired %0d instructions", cyc, retired);
        for (r=0;r<dumpn;r=r+1)
            $display("    x%0d = %08h", r, dut.m_Register.regs[r]);
    end endtask

    initial begin
        cyc=0; retired=0; same_pc=0; last_wbpc=32'hffffffff;
        for (i=0;i<2097152;i=i+1) mem[i]=32'h0;
        if (!$value$plusargs("prog=%s", prog_hex)) begin $display("TB-ERR: need +prog"); $finish(0); end
        $readmemh(prog_hex, mem);
        if (!$value$plusargs("max=%d", maxc))   maxc  = 2000000;
        if (!$value$plusargs("lat=%d", LAT))    LAT   = 12;
        if (!$value$plusargs("dump=%d", dumpn)) dumpn = 16;
        use_done = $value$plusargs("done=%h", donepc);
        #33 rst_n = 1;
    end

    always @(posedge clk) if (rst_n) begin
        cyc <= cyc + 1;
        if (dut.WB_pc_valid_out && dut.WB_is_impl_out) begin
            retired <= retired + 1;
            if (use_done && dut.WB_pc_out == donepc) begin
                $display("\n[TB] reached done PC %08h", donepc); dump; $finish(0);
            end
        end
        // spin auto-detect: committed PC stuck on the same instruction
        if (dut.WB_pc_valid_out && dut.WB_is_impl_out) begin
            if (dut.WB_pc_out == last_wbpc) same_pc <= same_pc + 1;
            else begin same_pc <= 0; last_wbpc <= dut.WB_pc_out; end
        end
        // With +done the spin check still runs: a program stuck in its final
        // "j ." can no longer reach the done PC, so stop now, not at the cap.
        if (same_pc > 50) begin
            if (use_done)
                $display("\n[TB] spin detected at PC %08h before done PC %08h retired", last_wbpc, donepc);
            else
                $display("\n[TB] spin detected at PC %08h", last_wbpc);
            dump; $finish(0);
        end
        if (cyc > maxc) begin
            $display("\n[TB] TIMEOUT at cycle %0d (last retired PC %08h)", cyc, last_wbpc); dump; $finish(0);
        end
    end
endmodule
