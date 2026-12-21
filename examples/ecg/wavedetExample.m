% WAVEDETEXAMPLE Example demonstrating wavelet-based QRS detection in ECG signals.
%
% This example uses wavedet to detect beats in the Medicom ECG sampled at
% 256 Hz. The first figure marks both the morphological R wave and the
% principal deflection of each QRS on the full recording. The scale plots show how
% the detector locates the QRS reference. A timing example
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

% For one ECG, let wavedet prepare the filters for fs internally.
params = waveletparams();
[rWaveTimes, qrsTimes, wavelets] = wavedet(ecg, fs, 'Params', params);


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
title('R peaks and principal QRS deflections');
legend('ECG', 'R peak', 'QRS reference (scale 1 zero crossing)', 'Location', 'best');

%% Follow the QRS reference from scale 4 to scale 1
% The detector links same-sign extrema across scales, then searches for a
% zero crossing between opposite slopes on scale 1. The reference is the
% sample nearest zero in the crossing pair. It need not be the first R.
% Dashed levels show the initial excerpt thresholds, before search-back.
% The labels use params.detection. The shaded interval starts at the reference.
beat = 106;
block = wavelets.blocks(1);
w = block.coefficients;
samples = block.first:block.last;
timeMs = 1000 * (t(samples) - qrsTimes(beat));
visible = timeMs >= -180 & timeMs <= 320;
detection = params.detection;
threshold = detection.thresholds .* sqrt(mean(w(:, 1:4).^2, 1, 'omitnan'));
refractoryMs = 1000 * detection.refractoryPeriod;
scaleNotes = {
    sprintf('QRS zero crossing   |   crossingWindow = %g ms from the first slope', 1000 * detection.crossingWindow)
    sprintf('Nearby extrema   |   adjacentPeakWindow = %g ms on either side', 1000 * detection.adjacentPeakWindow)
    sprintf('Competing slopes   |   redundancyPeakRatio = %g', detection.redundancyPeakRatio)
    sprintf('Link to finer scales   |   linkHalfWindow = %g ms on either side', 1000 * detection.linkHalfWindow)
    };

figure('Name', 'WaveDet detection scales', 'Position', [80 80 960 760]);
layout = tiledlayout(5, 1, 'TileSpacing', 'compact', 'Padding', 'compact');
title(layout, 'Beat 106   |   Dashed levels show the initial detection thresholds');
ax = gobjects(5, 1);
ax(1) = nexttile;
plot(timeMs(visible), ecg(samples(visible)), 'Color', [0.25 0.25 0.25]);
hold on;
xregion(0, refractoryMs, 'FaceColor', qrsColor, 'FaceAlpha', 0.10);
xline(1000 * (rWaveTimes(beat) - qrsTimes(beat)), '--', 'R', ...
    'Color', rColor, 'LabelOrientation', 'horizontal', 'LabelHorizontalAlignment', 'left');
xline(0, '-', 'R''', 'LabelOrientation', 'horizontal', 'Color', qrsColor);
title(sprintf('After a detection   |   refractoryPeriod = %g ms (shaded)', refractoryMs));
ylabel('ECG (a.u.)');
grid on;

for scale = 4:-1:1
    ax(6 - scale) = nexttile;
    plot(timeMs(visible), w(visible, scale), 'Color', [0.16 0.32 0.58]);
    yline([-1 1] * threshold(scale), '--', 'Color', rColor);
    xline(0, 'Color', qrsColor);
    if scale == 1
        hold on;
        plot(0, w(timeMs == 0, scale), 'o', 'MarkerFaceColor', qrsColor, 'Color', qrsColor);
    end
    title(scaleNotes{scale});
    ylabel(sprintf('Scale %d', scale));
    grid on;
end
linkaxes(ax, 'x');
xlim(ax(1), [-180 320]);
xlabel('Time from QRS reference (ms)');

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
bank = waveletbank(fs);  % Include this one-time cost in the batch time.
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
[reversedR, reversedQrs] = wavedet(reversedEcg, fs, 'Params', params);

detailSignals = {ecg, ecg, reversedEcg};
detailR = [rWaveTimes(recordedBeats); reversedR(reversedBeat)];
detailQrs = [qrsTimes(recordedBeats); reversedQrs(reversedBeat)];
panelTitles = {'105: reference = R', '106: reference = R''', '105 reversed: QS (no R)'};

figure('Name', 'Principal QRS deflections', 'Position', [80 80 1100 420]);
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
    ylim padded;
    grid on;
    xlabel('Time (s)');
    ylabel('ECG (a.u.)');
    title(panelTitles{panel});
    if panel == 1
        legend('ECG', 'R', 'QRS reference (R)', 'Location', 'southoutside');
    elseif panel == 2
        legend('ECG', 'R', 'QRS reference (R'')', 'Location', 'southoutside');
    else
        legend('Reversed ECG', 'QRS reference (QS)', 'Location', 'southoutside');
    end
end
