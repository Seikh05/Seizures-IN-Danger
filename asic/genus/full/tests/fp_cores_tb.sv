`timescale 1ns/1ps
module fp_cores_tb;
reg clk = 0;
reg ce, va, vb;
reg [31:0] a, b;
wire [5:0] valid;
wire [31:0] d0,d1,d2,d3,d4;
wire [63:0] d5;
transformer_axi_top_fadd_32ns_32ns_32_5_full_dsp_1_ip dut0 (
    .aclk(clk), .aclken(ce),
    .s_axis_a_tvalid(va), .s_axis_a_tdata(a),
    .s_axis_b_tvalid(vb), .s_axis_b_tdata(b),
    .m_axis_result_tvalid(valid[0]), .m_axis_result_tdata(d0)
);
transformer_axi_top_fmul_32ns_32ns_32_4_max_dsp_1_ip dut1 (
    .aclk(clk), .aclken(ce),
    .s_axis_a_tvalid(va), .s_axis_a_tdata(a),
    .s_axis_b_tvalid(vb), .s_axis_b_tdata(b),
    .m_axis_result_tvalid(valid[1]), .m_axis_result_tdata(d1)
);
transformer_axi_top_fdiv_32ns_32ns_32_16_no_dsp_1_ip dut2 (
    .aclk(clk), .aclken(ce),
    .s_axis_a_tvalid(va), .s_axis_a_tdata(a),
    .s_axis_b_tvalid(vb), .s_axis_b_tdata(b),
    .m_axis_result_tvalid(valid[2]), .m_axis_result_tdata(d2)
);
transformer_axi_top_fsqrt_32ns_32ns_32_16_no_dsp_1_ip dut3 (
    .aclk(clk), .aclken(ce),
    .s_axis_a_tvalid(va), .s_axis_a_tdata(a),

    .m_axis_result_tvalid(valid[3]), .m_axis_result_tdata(d3)
);
transformer_axi_top_fexp_32ns_32ns_32_10_full_dsp_1_ip dut4 (
    .aclk(clk), .aclken(ce),
    .s_axis_a_tvalid(va), .s_axis_a_tdata(a),

    .m_axis_result_tvalid(valid[4]), .m_axis_result_tdata(d4)
);
transformer_axi_top_fpext_32ns_64_2_no_dsp_1_ip dut5 (

    .s_axis_a_tvalid(va), .s_axis_a_tdata(a),

    .m_axis_result_tvalid(valid[5]), .m_axis_result_tdata(d5)
);
integer stimulus, result, count;
initial begin
    stimulus = $fopen("fp_stimulus.txt","r");
    result = $fopen("fp_observed.txt","w");
    if (!stimulus || !result) $fatal(1, "Missing test file");
    while (!$feof(stimulus)) begin
        count = $fscanf(stimulus,"%h %h %d %d %d\n",a,b,ce,va,vb);
        if (count == 5) begin
            #5 clk = 1;
            #1 $fdisplay(result,"%b %h %h %h %h %h %h",valid,d0,d1,d2,d3,d4,d5);
            #4 clk = 0;
        end
    end
    $fclose(stimulus);
    $fclose(result);
    $finish;
end
endmodule
