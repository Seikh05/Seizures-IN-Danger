// Portable ASIC implementation of the HLS operator interface.
`timescale 1ns/1ps
module transformer_axi_top_fpext_32ns_64_2_no_dsp_1_ip (
    input wire s_axis_a_tvalid,
    input wire [31:0] s_axis_a_tdata,
    output wire m_axis_result_tvalid,
    output wire [63:0] m_axis_result_tdata
);
`include "eeg_fp_common.vh"
wire [31:0] a = s_axis_a_tdata;
wire [10:0] double_exponent = {3'd0,a[30:23]} + 11'd896;
assign m_axis_result_tvalid = s_axis_a_tvalid;
assign m_axis_result_tdata = is_nan(a) ? 64'h7ff8000000000000 :
    is_inf(a) ? {a[31],11'h7ff,52'd0} :
    is_zero(a) ? {a[31],63'd0} : {a[31],double_exponent,a[22:0],29'd0};
endmodule
