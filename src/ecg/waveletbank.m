function bank = waveletbank(fs)
% WAVELETBANK Prepare the five wavelet filters for an ECG sampling frequency.
%
%   BANK = WAVELETBANK(FS) returns the filter bank used by WAVEDET and
%   WAVEDEL at FS Hz. BANK.fs is the sampling frequency, BANK.coefficients
%   contains the five FIR impulse responses from finest to coarsest scale
%   and BANK.delays gives their alignment offsets in samples.
%
%   The 250 Hz quadratic-spline filters are resampled with antialiasing
%   at other frequencies. FS is the only filter design parameter.
%
%   Prepare BANK once when processing several recordings at the same FS.
%   Each call still computes the wavelet transform of its own ECG. To reuse
%   the transform when delineating that same ECG, pass the third output of
%   WAVEDET to WAVEDEL.
%
%   Example:
%     bank = waveletbank(fs);
%     [~, qrsTimes, wavelets] = wavedet(ecg1, fs, 'FilterBank', bank);
%     fiducials = wavedel(ecg1, fs, qrsTimes, wavelets);
%     rWaveTimes = wavedet(ecg2, fs, 'FilterBank', bank);
%
%   See also WAVEDET, WAVEDEL

narginchk(1, 1);
validateattributes(fs, {'numeric'}, {'real', 'scalar', 'finite', 'positive'}, mfilename, 'fs');
fs = double(fs);

% Build the equivalent quadratic-spline FIR at each dyadic scale.
h = [1 3 3 1]/8;
g = [2 -2];
lowpass = 1;
coefficients = cell(1, 5);
for scale = 1:5
    spacing = 2^(scale-1);
    difference = zeros(1, spacing + 1);
    difference(1:spacing:end) = g;
    reference = conv(lowpass, difference).';
    if fs == 250
        coefficients{scale} = reference;
    else
        coefficients{scale} = resampleScale(reference, fs);
    end
    if scale < 5
        smoothing = zeros(1, 3*spacing + 1);
        smoothing(1:spacing:end) = h;
        lowpass = conv(lowpass, smoothing);
    end
end

lengths = cellfun(@numel, coefficients);
delays = floor((lengths - 1)/2);
bank = struct('fs', fs, 'coefficients', {coefficients}, 'lengths', lengths, ...
    'delays', delays, 'begoverlap', fs, 'endoverlap', fs);
if fs == 250
    % Preserve the reference transform's original excerpt boundaries.
    bank.begoverlap = lengths(5) + 2*fs;
    bank.endoverlap = delays(5);
end
end


%% RESAMPLESCALE
function coefficients = resampleScale(reference, fs)
% RESAMPLESCALE Adapt one centered 250 Hz wavelet response to the ECG grid.
%
%   COEFFICIENTS = RESAMPLESCALE(REFERENCE, FS) returns an odd-length,
%   antisymmetric FIR at FS Hz with the reference slope near zero frequency.
%
%   The 500 Hz intermediate grid places the half-sample reference center
%   on a sample. Both changes of rate use a Kaiser FIR with beta 5.

halfLength = 10;
beta = 5;
referenceLength = numel(reference);
padding = halfLength + 2;
intermediate = resample([zeros(padding,1); reference; zeros(padding,1)], ...
    2, 1, halfLength, beta);
center = 2*padding + referenceLength;  % One-based index on the 500 Hz grid.
radius = referenceLength - 1 + 2*halfLength;
intermediate = intermediate(center + (-radius:radius));

% Align the center with the output grid and retain both antialiasing tails.
[up, down] = rat(fs/500);
margin = ceil(halfLength*max(1, down/up)) + 2;
centerOffset = down*ceil((radius + margin)/down);
padding = zeros(centerOffset - radius, 1);
adapted = resample([padding; intermediate; padding], up, down, halfLength, beta);
outputRadius = ceil(radius*up/down + halfLength*max(1, up/down));
lags = (-outputRadius:outputRadius).';
coefficients = adapted(1 + (centerOffset/down)*up + lags);
coefficients = (coefficients - flipud(coefficients))/2;

% The first moment fixes the differentiator slope in physical frequency.
referenceLags = (0:referenceLength-1).' - (referenceLength-1)/2;
targetMoment = (fs/250)*sum(reference.*referenceLags);
coefficients = coefficients * (targetMoment/sum(coefficients.*lags));
end
