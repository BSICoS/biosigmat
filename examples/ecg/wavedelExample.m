% WAVEDELEXAMPLE Example demonstrating wavelet-based delineation of P, QRS and T waves.
%
% This example detects QRS complexes in the 256 Hz Medicom ECG with wavedet
% and passes their times to wavedel. The P, QRS and T fiducials are shown
% over the full recording. A single beat illustrates the P, QRS and T
% search settings.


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


%% Plot the fiducials on the full ECG
% Group the marks by wave so the peaks, onsets and ends can be inspected
% separately. Each row specifies the times, legend label and marker shape.
pMarks = {fiducials.pWaveOnsetTimes,  'P onset',             '<'
    fiducials.pWaveTimes,       'P',                   'o'
    fiducials.pPrimeWaveTimes,  'P'' (second peak)',   'd'
    fiducials.pWaveOffsetTimes, 'P end',               '>'};
% The QRS reference is the principal deflection after refinement.
% Its dot can coincide with R, R prime or a negative deflection.
qrsMarks = {fiducials.qrsOnsetTimes,   'QRS onset',          '<'
    fiducials.qWaveTimes,      'Q',                  'v'
    fiducials.rWaveTimes,      'R',                  's'
    fiducials.sWaveTimes,      'S',                  '^'
    fiducials.rPrimeWaveTimes, 'R''',                'd'
    fiducials.qrsTimes,        'QRS reference',      '.'
    fiducials.qrsOffsetTimes,  'QRS end',            '>'};
tMarks = {fiducials.tWaveOnsetTimes,  'T onset',             '<'
    fiducials.tWaveTimes,       'T',                   'o'
    fiducials.tPrimeWaveTimes,  'T'' (second peak)',   'd'
    fiducials.tWaveOffsetTimes, 'T end',               '>'};
waveMarks = {pMarks, qrsMarks, tMarks};
waveTitles = {'P wave', 'QRS complex', 'T wave'};

figure('Name', 'ECG fiducials', 'Position', [100 100 1050 740]);
tiledlayout(3, 1, 'TileSpacing', 'compact', 'Padding', 'compact');
ax = gobjects(3, 1);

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
                'MarkerSize', 6, 'DisplayName', panelMarks{k, 2});
        end
    end
    title(waveTitles{panel});
    ylabel('ECG (a.u.)');
    grid on;
    legend('Location', 'eastoutside', 'NumColumns', 2);
end

xlabel(ax(3), 'Time (s)');

% Zoom into any panel to inspect the same beats on all three time axes
linkaxes(ax, 'x');
xlim(ax(1), [t(1) t(end)]);

%% Relate the delineation settings to one beat
% The shaded bands illustrate nominal windows from prepareWavelets, in ms.
% These are internal defaults, not input arguments. The actual searches
% also respect nearby waves, RR intervals and the available filter support.
% For example, P starts no earlier than the previous T end. The T search
% must also clear the QRS end and minTDelayAfterS (50 ms after S).
beat = 104;
reference = fiducials.qrsTimes(beat);
block = wavelets.blocks(1);
samples = block.first:block.last;
timeMs = 1000 * (t(samples) - reference);
visible = timeMs >= -420 & timeMs <= 420;
qrsOnsetMs = 1000 * (fiducials.qrsOnsetTimes(beat) - reference);
pWindow = qrsOnsetMs + [-340 -50];  % pWindowLookback, pMarginBeforeQrs
qrsWindow = [-100 100];             % qrsHalfWindow
tStart = 100;                       % minTDelayAfterQrs
pColor = [0.09 0.43 0.72];
qrsColor = [0 0.45 0.40];
tColor = [0.80 0.34 0.06];

figure('Name', 'WaveDel search windows', 'Position', [80 80 1050 760]);
layout = tiledlayout(5, 1, 'TileSpacing', 'compact', 'Padding', 'compact');
title(layout, {'Beat 104   |   Nominal search windows and delineated peaks', ...
    'Blue: P     Green: QRS     Orange: T     Solid lines: peaks     Dashed levels: thresholds'});
ax = gobjects(5, 1);
ax(1) = nexttile;
plot(timeMs(visible), ecg(samples(visible)), 'Color', [0.25 0.25 0.25]);
hold on;
peaks = [fiducials.pWaveTimes(beat) fiducials.rWaveTimes(beat) fiducials.tWaveTimes(beat)];
peakMs = 1000 * (peaks - reference);
plot(peakMs, ecg(round(peaks * fs) + 1), 'ko', 'MarkerSize', 5);
text(peakMs + 10, ecg(round(peaks * fs) + 1), {'P', 'R', 'T'}, 'FontWeight', 'bold');
xline(qrsOnsetMs, ':', 'QRS onset', 'LabelOrientation', 'horizontal', ...
    'LabelHorizontalAlignment', 'left');
ylim padded;
ylabel('ECG (a.u.)');
grid on;

% Scale 2 sets QRS morphology. Scale 3 is the first choice for T crossings.
% For P and T, try scale 4 first and scale 5 if the primary search fails.
% The dashed segments show the magnitude tests for this interior beat.
% To inspect boundaries, check pBoundaryWindow (100 ms), qrsOnsetWindow
% and qrsOffsetWindow (80 ms each), and tBoundaryWindow (120 ms).
% These windows start at the outer slopes, not at the ECG peaks.
% P requires both slopes above threshold. T requires at least one.
qrsRows = round(fiducials.qrsTimes(beat-1:beat+1) * fs) + 2 - block.first;
scaleNotes = {'QRS slopes   |   qrsHalfWindow = 100 ms on either side', ...
    'Primary T crossing   |   crossingScale = 3, minTDelayAfterQrs = 100 ms', ...
    'P and T slopes   |   pDetectionFraction = 0.02, tDetectionFraction = 0.25', ...
    'Fallback slopes   |   pWindowLookback = 340 ms, pMarginBeforeQrs = 50 ms before QRS onset'};
for scale = 2:5
    ax(scale) = nexttile;
    detail = block.coefficients(:, scale);
    plot(timeMs(visible), detail(visible), 'Color', [0.25 0.25 0.25]);
    hold on;
    if scale == 2
        xregion(qrsWindow(1), qrsWindow(2), 'FaceColor', qrsColor, 'FaceAlpha', 0.12);
        xline(0, 'Color', qrsColor);
    else
        xline(tStart, '--', 'Color', tColor);
        xline(peakMs(3), 'Color', tColor);
    end
    if scale >= 4
        xregion(pWindow(1), pWindow(2), 'FaceColor', pColor, 'FaceAlpha', 0.10);
        xline(peakMs(1), 'Color', pColor);
        pLevel = 0.02 * rms(detail(qrsRows(1):qrsRows(2)));
        tLevel = 0.25 * rms(detail(qrsRows(2):qrsRows(3)));
        plot(pWindow, pLevel * [1 -1; 1 -1], '--', 'Color', pColor);
        plot([tStart 420], tLevel * [1 -1; 1 -1], '--', 'Color', tColor);
    end
    title(scaleNotes{scale - 1});
    ylabel(sprintf('Scale %d', scale));
    grid on;
end
linkaxes(ax, 'x');
xlim(ax(1), [-420 420]);
xlabel('Time from QRS reference (ms)');