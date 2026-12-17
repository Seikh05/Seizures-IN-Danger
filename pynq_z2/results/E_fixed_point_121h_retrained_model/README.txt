Retrained model, bit-accurate FPGA fixed-point model (kernel_pc, same arithmetic as the HLS IP) run on the PC over all
83 validation (42, 61.0 h, 6 seizures) and test (41, 60.6 h, 3 seizures) recordings = 121.6 h, 218,839 windows.
Alarm rule chosen on validation only: 3 flagged windows in a row.

TEST (60.6 h), 3 in a row: 3/3 seizures, 11 false alarms = 0.18 per hour,
  windows TP 86 FN 22 FP 126 TN 108785: precision 40.57 %, sensitivity 79.63 %, specificity 99.88 %.
VALIDATION (61.0 h), 3 in a row: 6/6 seizures, 1 false alarm = 0.02 per hour.
Original deployed model, same test set: 3/3 seizures, 13.88 false alarms/h (1 window), 8.25/h (2 in a row, its chosen rule).

Board (PYNQ-Z2) vs this PC model: 0 different decisions on the 9 board-run recordings (16,191 windows).
Kaggle float32 vs fixed point: 1 different decision in 218,839 windows.
Same 9 patients as training (split by recording): not patient-independent; 3 test seizures only.
Files: score_output.txt (full output), per_recording.csv (1-window rule), 2_run_on_pc.py, 3_score.py.
