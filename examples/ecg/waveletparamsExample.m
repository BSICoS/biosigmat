% WAVELETPARAMSEXAMPLE Example demonstrating how to tune ECG wavelet settings.
%
% This example changes one setting at a time on the Medicom ECG. The values
% deliberately suppress some marks to illustrate their effects. They are
% not recommendations for this recording.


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

% Create a waveletparams object with default settings and modify some of its properties.
% Changes are not recommended for this recording, but they illustrate how to tune the wavelet settings.
params = waveletparams();

params.detection.refractoryPeriod = 0.2;
params.qrs.halfWindow = 0.12;
params.p.detectionFraction = 0.04;
params.t.detectionFraction = 0.3;

[rWaveTimes, qrsTimes, wavelets] = wavedet(ecg, fs, 'Params', params);
fiducials = wavedel(ecg, fs, qrsTimes, wavelets);