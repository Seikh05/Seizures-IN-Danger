Live real-time chain: BioAmp EXG Pill -> ADS1115 -> PYNQ-Z2 (wavelet on ARM, Transformer on FPGA), one decision every 2 s.
The single live channel is copied into all 23 model inputs: these runs measure TIMING, not seizure classification.

run          mean latency  worst    FPGA mean  flagged  clipped  note
run1_still   505.4 ms      649.2 ms 27.01 ms   10/29    4        artifacts (blinks/movement) flagged
run2_still   505.2 ms      614.4 ms 27.02 ms   6/29     3        26 s clean, all normal; artifacts flagged
run3_eyes_closed 464.9 ms  495.6 ms 27.02 ms   0/29     24       electrode contact problem: use for timing only
run3_still   473.3 ms      625.9 ms 27.02 ms   0/29     0        clean run, nothing flagged
All 116 decisions kept up with real time (2 s budget).
