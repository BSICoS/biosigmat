% WAVELETBANKEXAMPLE Example demonstrating the five ECG wavelet filters.
%
% This example prepares a filter bank for the 256 Hz Medicom ECG and
% compares the impulse response, frequency response and ECG coefficients
% of each scale. Read down the columns from fine to coarse scales.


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

% The filters depend only on fs. The wavelet coefficients depend on the ECG.
bank = waveletbank(fs);
[~, qrsTimes, wavelets] = wavedet(ecg, fs, 'FilterBank', bank);

% This recording fits in one excerpt. Its first row corresponds to block.first.
block = wavelets.blocks(1);
samples = block.first:block.last;
visible = t(samples) >= qrsTimes(104) - 0.4 & t(samples) <= qrsTimes(104) + 0.4;
timeMs = 1000 * (t(samples(visible)) - qrsTimes(104));


%% Compare the filters and their response to the same beat
% The middle column shows the actual gain, without normalizing each filter.
% The dashed line on the right follows the same QRS reference across scales.
figure('Name', 'ECG wavelet bank', 'Position', [80 80 1100 760]);
layout = tiledlayout(5, 3, 'TileSpacing', 'compact', 'Padding', 'compact');
title(layout, 'Wavelet bank at 256 Hz   |   Medicom beat 104');
colors = lines(5);
for scale = 1:5
    % Center the impulse response using the delay applied by wavedet.
    kernel = bank.coefficients{scale};
    lagMs = 1000 * ((0:numel(kernel)-1) - bank.delays(scale)) / fs;
    nexttile;
    plot(lagMs, kernel, '.-', 'Color', colors(scale, :));
    xlim(1000 * [-1 1] * max(bank.delays) / fs);
    ylabel(sprintf('Scale %d', scale));
    grid on;
    if scale == 1, title('Impulse response'); end
    if scale == 5, xlabel('Lag (ms)'); end

    nexttile;
    [response, frequency] = freqz(kernel, 1, 2048, fs);
    plot(frequency, abs(response), 'Color', colors(scale, :), 'LineWidth', 1.3);
    xlim([0 fs/2]);
    grid on;
    if scale == 1, title('Magnitude response'); end
    if scale == 5, xlabel('Frequency (Hz)'); end

    nexttile;
    plot(timeMs, block.coefficients(visible, scale), 'Color', colors(scale, :));
    xline(0, '--');
    xlim([-400 400]);
    grid on;
    if scale == 1, title('ECG wavelet coefficients'); end
    if scale == 5, xlabel('Time from QRS reference (ms)'); end
end
