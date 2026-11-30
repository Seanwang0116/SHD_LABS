// -----------------------------------------------
// TLB
// 4 entries, fully associative, round-robin replacement.
// -----------------------------------------------

module mmu_tlb
#(
    parameter PPN_SIZE = 20
)
(
     input                  clk_i
    ,input                  rst_i
    ,input  [PPN_SIZE-1:0]  addr_i      // VPN to look up; in an update cycle, the VPN being written
    ,input  [31:0]          entry_i
    ,input                  update_i

    ,output                 hit_o
    ,output                 valid_o
    ,output [31:0]          entry_o
);

localparam N = 4;

reg [PPN_SIZE-1:0]  vpn_q   [0:N-1];
reg [31:0]          entry_q [0:N-1];
reg [N-1:0]         valid_q;
reg [1:0]           next_q;             // round-robin: the entry the next new page goes to

// lookup: at most one entry matches (a page is written only when it misses, or over its own entry)
wire [N-1:0] match;
genvar k;
generate
    for (k = 0; k < N; k = k + 1) begin : g_match
        assign match[k] = valid_q[k] && (vpn_q[k] == addr_i);
    end
endgenerate

reg [31:0] entry_r;
reg [1:0]  match_idx;
integer i;
always @(*) begin
    entry_r   = 32'b0;
    match_idx = 2'd0;
    for (i = 0; i < N; i = i + 1)
        if (match[i]) begin
            entry_r   = entry_r | entry_q[i];
            match_idx = i[1:0];
        end
end

assign hit_o   = |match;
assign entry_o = entry_r;
assign valid_o = |valid_q;

// an update for a page already present rewrites that entry; otherwise it takes entry next_q
wire [1:0] wr_idx = hit_o ? match_idx : next_q;

always @(posedge clk_i or negedge rst_i) begin
    if (~rst_i) begin
        valid_q <= {N{1'b0}};
        next_q  <= 2'd0;
        for (i = 0; i < N; i = i + 1) begin
            vpn_q[i]   <= {PPN_SIZE{1'b0}};
            entry_q[i] <= 32'b0;
        end
    end else if (update_i) begin
        vpn_q[wr_idx]   <= addr_i;
        entry_q[wr_idx] <= entry_i;
        valid_q[wr_idx] <= 1'b1;
        if (!hit_o) next_q <= next_q + 2'd1;
    end
end

endmodule
