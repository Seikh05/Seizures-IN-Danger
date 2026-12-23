// Portable ASIC implementation of the HLS operator interface.
`timescale 1ns/1ps
module transformer_axi_top_fdiv_32ns_32ns_32_16_no_dsp_1_ip (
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
// Restoring division, two fractional quotient bits per pipeline stage.
wire [23:0] ma = {1'b1,a[22:0]};
wire [23:0] mb = {1'b1,b[22:0]};
wire adjust = ma < mb;
reg [23:0] rem_pipe [0:12];
reg [23:0] den_pipe [0:12];
reg [24:0] quot_pipe [0:12];
reg signed [11:0] exp_pipe [0:12];
reg sign_pipe [0:12];
reg valid_pipe [0:12];
reg special_pipe [0:12];
reg [31:0] exc_pipe [0:12];
always @(posedge aclk) if (aclken) begin
    rem_pipe[0] <= (adjust ? {ma,1'b0} : {1'b0,ma}) - mb;
    den_pipe[0] <= mb;
    quot_pipe[0] <= 25'd1;
    exp_pipe[0] <= 12'd127 + a[30:23] - b[30:23] - adjust;
    sign_pipe[0] <= a[31]^b[31];
    valid_pipe[0] <= s_axis_a_tvalid && s_axis_b_tvalid;
    special_pipe[0] <= is_zero(a) || is_zero(b) || (&a[30:23]) || (&b[30:23]);
    if (is_nan(a) || is_nan(b) || (is_inf(a) && is_inf(b)) || (is_zero(a) && is_zero(b)))
        exc_pipe[0] <= QNAN;
    else exc_pipe[0] <= {a[31]^b[31],(is_inf(a)||is_zero(b)) ? 8'hff : 8'd0,23'd0};
end
genvar i;
generate for (i=0;i<12;i=i+1) begin: digit_pair
    wire [24:0] trial1 = {rem_pipe[i],1'b0};
    wire bit1 = trial1 >= den_pipe[i];
    wire [23:0] rem1 = bit1 ? trial1 - den_pipe[i] : trial1;
    wire [24:0] trial2 = {rem1,1'b0};
    wire bit2 = trial2 >= den_pipe[i];
    always @(posedge aclk) if (aclken) begin
        rem_pipe[i+1] <= bit2 ? trial2 - den_pipe[i] : trial2;
        quot_pipe[i+1] <= {quot_pipe[i][22:0],bit1,bit2};
        den_pipe[i+1] <= den_pipe[i];
        exp_pipe[i+1] <= exp_pipe[i];
        sign_pipe[i+1] <= sign_pipe[i];
        valid_pipe[i+1] <= valid_pipe[i];
        special_pipe[i+1] <= special_pipe[i];
        exc_pipe[i+1] <= exc_pipe[i];
    end
end endgenerate
always @(posedge aclk) if (aclken) begin
    m_axis_result_tvalid <= valid_pipe[12];
    m_axis_result_tdata <= special_pipe[12] ? exc_pipe[12] :
        pack_fp(sign_pipe[12],exp_pipe[12],{quot_pipe[12],1'b0,|rem_pipe[12]});
end
endmodule
