`timescale 1ns/1ps
// AXI-Lite control master and single-outstanding AXI4 memory slave.
module transformer_smoke_tb;
reg clk = 0, reset_n = 0;
always #5 clk = ~clk;
localparam FEATURES = 32'h00400000, LOGIT = 32'h00500000;
wire arvalid, rready, awvalid, wvalid, wlast, bready;
wire [31:0] araddr, awaddr, wdata;
wire [7:0] arlen, awlen;
wire [3:0] wstrb;
reg reading = 0, writing = 0, bvalid = 0;
reg [31:0] read_address, write_address;
reg [7:0] left;
reg [31:0] weights [0:602368], features [0:1471];
wire [31:0] rdata = read_address >= FEATURES ?
    features[(read_address-FEATURES)>>2] : weights[read_address>>2];

reg aw = 0, wd = 0;
reg [5:0] sa;
reg [31:0] sd;
wire awready, wready, response;
transformer_axi_top dut (
    .ap_clk(clk), .ap_rst_n(reset_n),
    .s_axi_control_AWVALID(aw), .s_axi_control_AWADDR(sa), .s_axi_control_AWREADY(awready),
    .s_axi_control_WVALID(wd), .s_axi_control_WDATA(sd), .s_axi_control_WSTRB(4'hf),
    .s_axi_control_WREADY(wready), .s_axi_control_BREADY(1'b1), .s_axi_control_BVALID(response),
    .s_axi_control_ARVALID(1'b0), .s_axi_control_ARADDR(6'd0), .s_axi_control_RREADY(1'b1),
    .m_axi_gmem_ARVALID(arvalid), .m_axi_gmem_ARREADY(!reading),
    .m_axi_gmem_ARADDR(araddr), .m_axi_gmem_ARLEN(arlen),
    .m_axi_gmem_RVALID(reading), .m_axi_gmem_RREADY(rready), .m_axi_gmem_RDATA(rdata),
    .m_axi_gmem_RLAST(left==0), .m_axi_gmem_RID(1'b0), .m_axi_gmem_RUSER(1'b0),
    .m_axi_gmem_RRESP(2'b00),
    .m_axi_gmem_AWVALID(awvalid), .m_axi_gmem_AWREADY(!writing && !bvalid),
    .m_axi_gmem_AWADDR(awaddr), .m_axi_gmem_AWLEN(awlen),
    .m_axi_gmem_WVALID(wvalid), .m_axi_gmem_WREADY(writing), .m_axi_gmem_WLAST(wlast),
    .m_axi_gmem_WDATA(wdata), .m_axi_gmem_WSTRB(wstrb),
    .m_axi_gmem_BVALID(bvalid), .m_axi_gmem_BREADY(bready),
    .m_axi_gmem_BID(1'b0), .m_axi_gmem_BUSER(1'b0), .m_axi_gmem_BRESP(2'b00)
);
integer count = 0, out_file;
always @(posedge clk) begin
    if (arvalid && !reading) begin
        reading <= 1;
        read_address <= araddr;
        left <= arlen;
    end
    if (reading && rready) begin
        if ((^rdata) === 1'bx) $fatal(1,"Unmapped memory read %h",read_address);
        if (left==0) reading <= 0;
        left <= left-1;
        read_address <= read_address+4;
    end
    if (bvalid && bready) bvalid <= 0;
    if (awvalid && !writing && !bvalid) begin
        if (awlen != 0) $fatal(1,"Expected a single result beat");
        writing <= 1;
        write_address <= awaddr;
    end
    if (writing && wvalid) begin
        if (write_address !== LOGIT || wstrb !== 4'hf || wlast !== 1)
            $fatal(1,"Invalid logit write");
        $display("Window %0d: result bits %h", count, wdata);
        $fdisplay(out_file,"%h",wdata);
        writing <= 0;
        bvalid <= 1;
        count <= count+1;
    end
end

task write_reg(input [5:0] address, input [31:0] value);
    begin
        @(negedge clk); aw=1; sa=address;
        do @(posedge clk); while (!awready);
        @(negedge clk); aw=0; wd=1; sd=value;
        do @(posedge clk); while (!wready);
        @(negedge clk); wd=0;
        do @(posedge clk); while (!response);
    end
endtask

integer window_id;
initial begin
    $readmemh("weights.hex",weights);
    $readmemh("features.hex",features);
    out_file = $fopen("logits.hex","w");
    if (!out_file) $fatal;
    repeat (8) @(negedge clk);
    reset_n=1;
    write_reg('h10,0);
    write_reg('h20,LOGIT);
    for (window_id=0; window_id<2; window_id=window_id+1) begin
        write_reg('h18,FEATURES+window_id*736*4);
        write_reg('h00,1);
        wait (count == window_id+1);
        wait (dut.ap_done);
        repeat (8) @(negedge clk);
    end
    $fclose(out_file);
    $finish;
end
initial begin
    repeat (12000000) @(posedge clk);
    $fatal(1,"Timeout after %0d result writes",count);
end
endmodule
