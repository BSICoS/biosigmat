% WAVEDETEXAMPLE Example demonstrating wavelet-based QRS detection in ECG signals.
%
% This example uses wavedet to detect beats in the Medicom ECG sampled at
% 256 Hz. The first figure marks both the morphological R wave and the
% principal deflection of each QRS on the full recording. A timing example
% compares internal preparation with reuse of a filter bank. The final figure
% compares two recorded beats and shows how reversing the lead polarity
% can produce a QS complex with a QRS mark and no identifiable R wave.


% Add required paths for source code and fixtures
addpath(fullfile('..', '..', 'src', 'ecg'));
addpath(fullfile('..', '..', 'fixtures', 'ecg'));

% Define path to fixture data
fixturesPath = fullfile(pwd, '..', '..', 'fixtures', 'ecg');

% Load the ECG and its time axis from the CSV file
signalsData = readtable(fullfile(fixturesPath, 'medicom_mtd_ecg_respiration.csv'));
ecg = signalsData.ecg;
t = signalsData.time;
fs = 256;  % Sampling frequency (Hz)

% Low-pass filter the ECG to remove high-frequency noise.
[b, a] = butter(4, 20 / (fs/2), 'low');
ecg = filtfilt(b, a, ecg);

% For one ECG, let wavedet prepare the filters for fs internally.
[rWaveTimes, qrsTimes] = wavedet(ecg, fs);


%% Plot detections on the full ECG
% Mark each finite time at its ECG sample. For a beat without an R wave,
% the QRS mark can still be displayed and passed to wavedel.
rTimes = rWaveTimes(isfinite(rWaveTimes));
qrsMarks = qrsTimes(isfinite(qrsTimes));
rColor = [0.80 0.34 0.06];
qrsColor = [0 0.45 0.40];

figure('Name', 'WaveDet beat detection');
plot(t, ecg, 'Color', [0.25 0.25 0.25]);
hold on;
% When the marks coincide, the QRS dot is visible inside the R square.
plot(rTimes, ecg(round(rTimes * fs) + 1), 's', 'Color', rColor, 'MarkerSize', 7);
plot(qrsMarks, ecg(round(qrsMarks * fs) + 1), 'o', 'Color', qrsColor, ...
    'MarkerFaceColor', qrsColor, 'MarkerSize', 3);
xlim([t(1) t(end)]);
grid on;
xlabel('Time (s)');
ylabel('ECG (a.u.)');
title('Detected R waves and QRS marks');
legend('ECG', 'Morphological R', 'QRS mark', 'Location', 'best');

%% Reuse a filter bank across recordings at the same sampling frequency
% Each pass uses the same ECG here so both loops do identical detection work.
% In a batch, each pass could use a different recording at the same fs.
% Both loops filter the ECG on every pass. When delineating that same ECG,
% pass the third output of wavedet to wavedel to reuse the transform as well.
numPasses = 8;
tic;
for pass = 1:numPasses
    [rInternal, qrsInternal] = wavedet(ecg, fs);
end
internalSeconds = toc;

tic;
bank = wavedetfilters(fs);  % Include this one-time cost in the batch time.
for pass = 1:numPasses
    [rWithBank, qrsWithBank] = wavedet(ecg, fs, 'FilterBank', bank);
end
reuseSeconds = toc;

assert(isequaln(rInternal, rWithBank) && isequaln(qrsInternal, qrsWithBank));
% The time saved depends on the record length, sampling frequency and machine.
fprintf('%d passes: internal %.3f s, shared bank %.3f s (internal/shared %.2fx).\n', ...
    numPasses, internalSeconds, reuseSeconds, internalSeconds / reuseSeconds);

%% Compare R, R prime and QS in individual beats
% In the recorded lead the principal QRS mark is on R in beat 105 and on
% R prime in beat 106. Reverse the lead and repeat detection to illustrate
% a QS morphology using beat 105. Only the third panel uses the reversed ECG.
recordedBeats = [105 106];
reversedBeat = recordedBeats(1);
reversedEcg = -ecg;
[reversedR, reversedQrs] = wavedet(reversedEcg, fs);

detailSignals = {ecg, ecg, reversedEcg};
detailR = [rWaveTimes(recordedBeats); reversedR(reversedBeat)];
detailQrs = [qrsTimes(recordedBeats); reversedQrs(reversedBeat)];
panelTitles = {'Beat 105 (R)', 'Beat 106 (R prime)', 'Beat 105, reversed (QS)'};

figure('Name', 'R waves and QRS marks');
for panel = 1:numel(detailQrs)
    subplot(1, 3, panel);
    lead = detailSignals{panel};
    r = detailR(panel);
    qrs = detailQrs(panel);
    limits = qrs + [-0.24 0.28];
    visible = t >= limits(1) & t <= limits(2);
    plot(t(visible), lead(visible), 'Color', [0.25 0.25 0.25]);
    hold on;
    if isfinite(r)
        plot(r, lead(round(r * fs) + 1), 's', 'Color', rColor, 'MarkerSize', 10);
    end
    plot(qrs, lead(round(qrs * fs) + 1), 'o', 'Color', qrsColor, ...
        'MarkerFaceColor', qrsColor, 'MarkerSize', 5);
    xlim(limits);
    grid on;
    xlabel('Time (s)');
    ylabel('ECG (a.u.)');
    title(panelTitles{panel});
    if panel == 1
        legend('ECG', 'Morphological R', 'QRS mark', 'Location', 'best');
    end
end
