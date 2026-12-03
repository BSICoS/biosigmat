% WAVEDELEXAMPLE Example demonstrating wavelet-based delineation of P, QRS and T waves.
%
% This example detects QRS complexes in the 256 Hz Medicom ECG with wavedet
% and passes their times to wavedel. The P, QRS and T fiducials are shown
% over the full recording alongside the RR, PR, QRS duration and QT
% measurements. A final example illustrates how a missing beat mark affects
% the search for the preceding T wave.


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

% Use the principal QRS mark so a beat without an R wave can be delineated.
% Pass the detector's wavelets to reuse the coefficients for this recording.
[~, qrsTimes, wavelets] = wavedet(ecg, fs);
fiducials = wavedel(ecg, fs, qrsTimes, wavelets);

% Measure the intervals in seconds. A missing fiducial leaves the
% corresponding interval NaN, including either RR interval next to a missing R.
rr = diff(fiducials.rWaveTimes);
pr = fiducials.qrsOnsetTimes - fiducials.pWaveOnsetTimes;
qrsDuration = fiducials.qrsOffsetTimes - fiducials.qrsOnsetTimes;
qt = fiducials.tWaveOffsetTimes - fiducials.qrsOnsetTimes;


%% Plot the fiducials and intervals on the full ECG
% Group the marks by wave so the peaks, onsets and ends can be inspected
% separately. Each row specifies the times, legend label and marker shape.
pMarks = {fiducials.pWaveOnsetTimes,  'P onset', '<'
          fiducials.pWaveTimes,       'P',       'o'
          fiducials.pPrimeWaveTimes,  'P prime', 'd'
          fiducials.pWaveOffsetTimes, 'P end',   '>'};
qrsMarks = {fiducials.qrsOnsetTimes,   'QRS onset', '<'
            fiducials.qWaveTimes,      'Q',         'v'
            fiducials.rWaveTimes,      'R',         's'
            fiducials.sWaveTimes,      'S',         '^'
            fiducials.rPrimeWaveTimes, 'R prime',   'd'
            fiducials.qrsTimes,        'QRS mark',  '.'
            fiducials.qrsOffsetTimes,  'QRS end',   '>'};
tMarks = {fiducials.tWaveOnsetTimes,  'T onset', '<'
          fiducials.tWaveTimes,       'T',       'o'
          fiducials.tPrimeWaveTimes,  'T prime', 'd'
          fiducials.tWaveOffsetTimes, 'T end',   '>'};
waveMarks = {pMarks, qrsMarks, tMarks};
waveTitles = {'P wave', 'QRS complex', 'T wave'};

figure('Name', 'ECG waves and intervals', 'Position', [100 100 1050 740]);
tiledlayout(4, 1, 'TileSpacing', 'compact', 'Padding', 'compact');
ax = gobjects(4, 1);

% Plot the available P, QRS and T fiducials on the recorded ECG
for panel = 1:3
    ax(panel) = nexttile;
    plot(t, ecg, 'Color', [0.3 0.3 0.3], 'DisplayName', 'ECG');
    hold on;
    panelMarks = waveMarks{panel};
    for k = 1:size(panelMarks, 1)
        marks = panelMarks{k, 1};
        marks = marks(isfinite(marks));
        if ~isempty(marks)
            plot(marks, ecg(round(marks * fs) + 1), panelMarks{k, 3}, ...
                'MarkerSize', 5, 'DisplayName', panelMarks{k, 2});
        end
    end
    title(waveTitles{panel});
    ylabel('ECG (a.u.)');
    grid on;
    legend('Location', 'eastoutside', 'NumColumns', 2);
end

% Associate each RR with its second R wave and the other intervals with their QRS
ax(4) = nexttile;
plot(fiducials.rWaveTimes(2:end), rr, '.', fiducials.qrsTimes, pr, '.', ...
    fiducials.qrsTimes, qrsDuration, '.', fiducials.qrsTimes, qt, '.');
legend('RR', 'PR', 'QRS duration', 'QT', 'Location', 'eastoutside', 'NumColumns', 2);
title('ECG intervals');
xlabel('Time (s)');
ylabel('Interval (s)');
grid on;

% Zoom into any panel to inspect the same beats on all four time axes
linkaxes(ax, 'x');
xlim(ax(1), [t(1) t(end)]);

%% Compare two ways of passing a missing beat to the delineator
% Simulate a missed detection by replacing the second of four QRS times
% with NaN. Keeping that position breaks the RR history. Deleting it makes
% beats 1 and 3 appear consecutive, which can extend the first T search
% into the next QRS. Both calls use the same recorded ECG and wavelets.
beatTimesWithGap = qrsTimes(1:4);
beatTimesWithGap(2) = NaN;
withPlaceholder = wavedel(ecg, fs, beatTimesWithGap, wavelets);
withoutPlaceholder = wavedel(ecg, fs, qrsTimes([1 3 4]), wavelets);

% Compare the two T peaks around the unmarked QRS
figure('Name', 'First T wave after a missing QRS mark');
visible = t >= 0.5 & t <= 1.45;
plot(t(visible), ecg(visible), 'Color', [0.3 0.3 0.3]);
hold on;
tPeaks = [withPlaceholder.tWaveTimes(1) withoutPlaceholder.tWaveTimes(1)];
plot(tPeaks(1), interp1(t, ecg, tPeaks(1)), 'o', 'MarkerSize', 8);
plot(tPeaks(2), interp1(t, ecg, tPeaks(2)), 's', 'MarkerSize', 8);
xline(qrsTimes(2), ':');
legend('ECG', 'T with NaN mark retained', 'T with mark deleted', 'Unmarked QRS', ...
    'Location', 'best');
xlabel('Time (s)');
ylabel('ECG (a.u.)');
grid on;
