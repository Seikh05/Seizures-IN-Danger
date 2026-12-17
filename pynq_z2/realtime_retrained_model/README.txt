Retrained model (Kaggle, full CHB-MIT training recordings) for the SAME bitstream (eeg_z2.bit / .hwh from ../realtime).
On the board: put these files in realtime_new/ next to links to eeg_z2.bit, eeg_z2.hwh, cwt_filters.npz and the EDF files.

Changed vs. the original model: weights.bin, normalization.npz, threshold (rt_lib.py THRESHOLD 0.9063416912442429,
logit cut 2.2698) and the alarm rule (3 flagged windows in a row, chosen on validation recordings).
Architecture, input features and hardware are unchanged.

Training: all 487,506 windows of the 190 training recordings (489 seizure), 100,000 normal + 1:20 seizure windows per
epoch, best epoch 10 by validation AP 0.765 (training_log.csv, kaggle_results.txt = float32 GPU results).

Notebooks: C_multi_recording (all windows of the 9 seizure recordings, as fast as possible),
A2_replay_new_model (real-time replay, 3-in-a-row alarm), E_live_display (live BioAmp display).
