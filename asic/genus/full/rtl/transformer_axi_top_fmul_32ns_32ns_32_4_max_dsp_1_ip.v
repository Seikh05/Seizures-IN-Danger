// Portable ASIC implementation of the HLS operator interface.
`timescale 1ns/1ps
module transformer_axi_top_fmul_32ns_32ns_32_4_max_dsp_1_ip (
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
reg [47:0] product;
reg signed [11:0] exponent;
reg sign_bit, special, valid;
reg [31:0] exception;
wire [47:0] norm = product[47] ? product : product << 1;
always @(posedge aclk) if (aclken) begin
    valid <= s_axis_a_tvalid && s_axis_b_tvalid;
    product <= {1'b1,a[22:0]} * {1'b1,b[22:0]};
    exponent <= $signed({1'b0,a[30:23]}) + $signed({1'b0,b[30:23]}) - 12'sd127;
    sign_bit <= a[31] ^ b[31];
    special <= is_zero(a) || is_zero(b) || (&a[30:23]) || (&b[30:23]);
    if (is_nan(a) || is_nan(b) || (is_inf(a) && is_zero(b)) || (is_inf(b) && is_zero(a)))
        exception <= QNAN;
    else
        exception <= {a[31]^b[31],(is_inf(a)||is_inf(b)) ? 8'hff : 8'd0,23'd0};
    m_axis_result_tvalid <= valid;
    m_axis_result_tdata <= special ? exception : pack_fp(sign_bit,
        exponent + $signed({1'b0,product[47]}), {norm[47:22],|norm[21:0]});
end
endmodule
