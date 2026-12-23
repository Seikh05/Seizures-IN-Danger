// Portable ASIC implementation of the HLS operator interface.
`timescale 1ns/1ps
module transformer_axi_top_fadd_32ns_32ns_32_5_full_dsp_1_ip (
    input wire aclk, aclken,
    input wire s_axis_a_tvalid,
    input wire [31:0] s_axis_a_tdata,
    input wire s_axis_b_tvalid,
    input wire [31:0] s_axis_b_tdata,
    output reg m_axis_result_tvalid,
    output reg [31:0] m_axis_result_tdata
);
`include "eeg_fp_common.vh"
wire [31:0] a = s_axis_a_tdata;
wire [31:0] b = s_axis_b_tdata;
// Align the smaller magnitude, preserving shifted-out bits for rounding.
wire swap = a[30:0] < b[30:0];
wire [31:0] large_arg = swap ? b : a;
wire [31:0] small_arg = swap ? a : b;
wire [7:0] distance = large_arg[30:23] - small_arg[30:23];
wire [26:0] small_sig = {1'b1,small_arg[22:0],3'b0};
wire [26:0] shifted = small_sig >> distance;
wire sticky = (shifted << distance) != small_sig;

reg [26:0] lhs, rhs;
reg subtract, sign1, sign2, valid1, valid2, special1, special2;
reg [7:0] exp1, exp2;
reg [31:0] exc1, exc2;
reg [27:0] sum;
integer k;
reg [4:0] left_shift;
reg [26:0] normalized;
reg signed [11:0] biased;
always @* begin
    left_shift = 0;
    for (k=0; k<27; k=k+1)
        if (sum[k]) left_shift = 26-k;
    if (sum[27]) begin
        normalized = {sum[27:2],|sum[1:0]};
        biased = {4'b0,exp2} + 12'd1;
    end else begin
        normalized = sum[26:0] << left_shift;
        biased = {4'b0,exp2} - left_shift;
    end
end
always @(posedge aclk) if (aclken) begin
    lhs <= {1'b1,large_arg[22:0],3'b0};
    rhs <= shifted | sticky;
    subtract <= a[31] ^ b[31];
    sign1 <= large_arg[31];
    exp1 <= large_arg[30:23];
    valid1 <= s_axis_a_tvalid && s_axis_b_tvalid;
    special1 <= is_zero(a) || is_zero(b) || (&a[30:23]) || (&b[30:23]);
    if (is_nan(a) || is_nan(b) || (is_inf(a) && is_inf(b) && (a[31] != b[31])))
        exc1 <= QNAN;
    else if (is_zero(a) && is_zero(b))
        exc1 <= {a[31]&b[31],31'd0};
    else exc1 <= large_arg;
    valid2 <= valid1;
    special2 <= special1;
    exc2 <= exc1;
    sign2 <= sign1;
    exp2 <= exp1;
    sum <= subtract ? {1'b0,lhs}-{1'b0,rhs} : {1'b0,lhs}+{1'b0,rhs};
    m_axis_result_tvalid <= valid2;
    m_axis_result_tdata <= special2 ? exc2 :
        (sum == 0 ? 32'd0 : pack_fp(sign2,biased,normalized));
end
endmodule
