// Module-local helpers. Binary32, round to nearest/even; flush subnormals.
function is_nan;
    input [31:0] x;
    begin is_nan = (&x[30:23]) && (|x[22:0]); end
endfunction
function is_inf;
    input [31:0] x;
    begin is_inf = x[30:0] == 31'h7f800000; end
endfunction
function is_zero;
    input [31:0] x;
    begin is_zero = x[30:23] == 0; end
endfunction

// sig[26] is the hidden bit. Low three bits are guard, round and sticky.
function [31:0] pack_fp;
    input sign_bit;
    input signed [11:0] exponent; // biased exponent, before rounding
    input [26:0] sig;
    reg [24:0] rounded;
    reg signed [11:0] biased;
    begin
        rounded = {1'b0,sig[26:3]} + (sig[2] && (|sig[1:0] || sig[3]));
        biased = exponent + $signed({1'b0,rounded[24]});
        if (!sig[26] || biased <= 0)
            pack_fp = {sign_bit,31'd0};
        else if (biased >= 255)
            pack_fp = {sign_bit,8'hff,23'd0};
        else
            pack_fp = {sign_bit,biased[7:0],rounded[22:0]};
    end
endfunction
localparam [31:0] QNAN = 32'h7fc00000;
