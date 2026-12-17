Retrained model on the PYNQ-Z2 board: all windows of the 9 seizure recordings of the validation (6) and test (3) splits.
CSV columns: start_s, logit, seconds (board time per window). Threshold logit 2.2698.

Board vs Kaggle float32: 16,191 windows, 1 different decision (chb01_15, a window at the threshold);
largest score difference 0.031-0.050, 0.236 on chb02_16+. Board time per window 511.7-515.1 ms mean, 605 ms worst.

Same 9 recordings (9 h), alarm rule chosen on validation for each model:
                           seizures  false alarms  FP windows  precision  sensitivity (windows)
original model, 2 in a row   9/9        34            75        76.49 %     74.39 %
retrained model, 3 in a row  9/9         0             0       100.00 %     62.50 %
Test recordings only (chb01_03, chb03_36, chb05_06): original 3/3, 16 false alarms; retrained 3/3, 0 false alarms.
Detection delay (retrained, 3 in a row): 2-22 s after the first seizure window.
All 9 recordings contain a seizure. Board vs bit-accurate PC model on these 9: 0 different decisions.
Continuous-EEG false-alarm rate: see ../E_fixed_point_121h_retrained_model (test 0.18 per hour).
