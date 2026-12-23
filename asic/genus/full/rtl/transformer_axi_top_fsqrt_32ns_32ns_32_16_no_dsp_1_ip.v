// Portable ASIC implementation of the HLS operator interface.
`timescale 1ns/1ps
module transformer_axi_top_fsqrt_32ns_32ns_32_16_no_dsp_1_ip (
    input wire aclk, aclken,
    input wire s_axis_a_tvalid,
    input wire [31:0] s_axis_a_tdata,
    output reg m_axis_result_tvalid,
    output reg [31:0] m_axis_result_tdata
);
`include "eeg_fp_common.vh"
wire [31:0] a = s_axis_a_tdata;
// Digit-by-digit nonnegative integer root. Two binary root digits per stage.
// The radicand is scaled to give 24 significand bits plus a guard bit.
wire odd_exp = !a[23]; // unbiased exponent = biased exponent - 127
wire [51:0] rad [0:13];
wire [27:0] rem_chain [0:13];
wire [25:0] root [0:13];
wire [7:0] exp_chain [0:13];
wire special [0:13], valid [0:13];
wire [31:0] exception [0:13];
assign rad[0] = odd_exp ? {2'd0,1'b1,a[22:0],26'd0} : {3'd0,1'b1,a[22:0],25'd0};
assign rem_chain[0] = 0;
assign root[0] = 0;
assign exp_chain[0] = ({1'b0,a[30:23]} + 9'd127) >> 1;
assign special[0] = a[31] || is_zero(a) || (&a[30:23]);
assign valid[0] = s_axis_a_tvalid;
assign exception[0] = is_zero(a) ? {a[31],31'd0} :
    ((a[31] || is_nan(a)) ? QNAN : 32'h7f800000);
genvar i;
generate for (i=0;i<13;i=i+1) begin: digit_pair
    wire [27:0] brought1 = {rem_chain[i][25:0],rad[i][51:50]};
    wire [27:0] trial1 = {root[i],2'b01};
    wire bit1 = brought1 >= trial1;
    wire [27:0] rem1 = bit1 ? brought1 - trial1 : brought1;
    wire [25:0] root1 = {root[i][24:0],bit1};
    wire [27:0] brought2 = {rem1[25:0],rad[i][49:48]};
    wire [27:0] trial2 = {root1,2'b01};
    wire bit2 = brought2 >= trial2;
    reg [27:0] r;
    reg [25:0] q;
    reg [51:0] digits;
    reg [7:0] exponent;
    reg special_q, valid_q;
    reg [31:0] exc_q;
    always @(posedge aclk) if (aclken) begin
        r <= bit2 ? brought2 - trial2 : brought2;
        q <= {root1[24:0],bit2};
        digits <= rad[i] << 4;
        exponent <= exp_chain[i];
        special_q <= special[i];
        valid_q <= valid[i];
        exc_q <= exception[i];
    end
    assign rem_chain[i+1] = r;
    assign root[i+1] = q;
    assign rad[i+1] = digits;
    assign exp_chain[i+1] = exponent;
    assign special[i+1] = special_q;
    assign valid[i+1] = valid_q;
    assign exception[i+1] = exc_q;
end endgenerate
always @(posedge aclk) if (aclken) begin
    m_axis_result_tvalid <= valid[13];
    m_axis_result_tdata <= special[13] ? exception[13] :
        pack_fp(1'b0,{4'd0,exp_chain[13]}, {root[13][24:0],1'b0,|rem_chain[13]});
end
endmodule
