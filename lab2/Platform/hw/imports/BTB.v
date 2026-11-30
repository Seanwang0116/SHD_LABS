// -----------------------------------------------------------------------------
// BTB — Branch Target Buffer (indirect-jump target predictor for JALR)
//
// A direct-mapped table with a partial tag.
//
//   index = rd_pc[IDX_W+1 : 2]                 (default 5 bits -> 32 entries)
//   tag   = rd_pc[IDX_W+TAG_W+1 : IDX_W+2]     (default 8 bits)
//
// Lookup is combinational; update is one write per resolved JALR.
// -----------------------------------------------------------------------------
module BTB #(
    parameter IDX_W = 5,     // log2(entries); 5 -> 32 entries
    parameter TAG_W = 8      // partial-tag width
)(
    input  wire        clk,
    input  wire        rst_n,
    // lookup for the PC currently being fetched (combinational)
    input  wire [31:0] rd_pc,
    output wire        hit,
    output wire [31:0] target,
    // update when a JALR resolves in EX
    input  wire        upd_en,
    input  wire [31:0] upd_pc,
    input  wire [31:0] upd_target
);
    localparam N = (1 << IDX_W);

    reg             valid      [0:N-1];
    reg [TAG_W-1:0] tag_arr    [0:N-1];
    reg [31:0]      target_arr [0:N-1];

    wire [IDX_W-1:0] rd_idx = rd_pc[IDX_W+1 : 2];
    wire [TAG_W-1:0] rd_tag = rd_pc[IDX_W+TAG_W+1 : IDX_W+2];
    assign hit    = valid[rd_idx] && (tag_arr[rd_idx] == rd_tag);
    assign target = target_arr[rd_idx];

    wire [IDX_W-1:0] wr_idx = upd_pc[IDX_W+1 : 2];
    wire [TAG_W-1:0] wr_tag = upd_pc[IDX_W+TAG_W+1 : IDX_W+2];

    integer i;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (i = 0; i < N; i = i + 1) valid[i] <= 1'b0;   // only valid is reset
        end else if (upd_en) begin
            valid[wr_idx]      <= 1'b1;
            tag_arr[wr_idx]    <= wr_tag;
            target_arr[wr_idx] <= upd_target;
        end
    end
endmodule
