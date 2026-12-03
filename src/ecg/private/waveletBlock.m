function w = waveletBlock(ecg, bank, block)
% WAVELETBLOCK Compute the five aligned wavelet scales of one excerpt.
%
%   W = WAVELETBLOCK(ECG, BANK, BLOCK) filters the samples from BLOCK.start
%   to BLOCK.stop. Row one corresponds to BLOCK.first on the ECG grid.

x = ecg(block.start:block.stop);
if bank.design == 0
    % Remove the initial FIR transient, then compensate each scale's delay.
    w = applySplineFilters(x', bank.q{1}, bank.q{2}, bank.q{3}, bank.q{4}, bank.q{5});
    w = w(bank.l(5):end, :);
    aligned = zeros(block.last - block.first + 1, 5);
    for scale = 1:5
        first = bank.d(scale) + 1;
        aligned(:, scale) = w(first:first + size(aligned, 1) - 1, scale);
    end
    w = aligned;
else
    w = applyDesignedFilters(x, 1:5, bank.scaleFilters);
    w = reshape(w, numel(x), 5);
end
end


%% APPLYSPLINEFILTERS
function wt = applySplineFilters(x, q1, q2, q3, q4, q5)
% APPLYSPLINEFILTERS Wavelet transform with the quadratic spline filters.
%
%   WT = APPLYSPLINEFILTERS(X, Q1, ..., Q5) filters the row vector X with the
%   filters of splineFilters (causal FIR filtering). WT is length(X) x 5;
%   the filter delays are compensated by waveletBlock.

lx = length(x);
wt = zeros(lx,5);

wt(:,1) = filter(q1,1,x)';
wt(:,2) = filter(q2,1,x)';
wt(:,3) = filter(q3,1,x)';
wt(:,4) = filter(q4,1,x)';
wt(:,5) = filter(q5,1,x)';
end


%% APPLYDESIGNEDFILTERS
function wt = applyDesignedFilters(x, scales, scaleFilters)
% APPLYDESIGNEDFILTERS Apply the designed WaveDet filter bank to an ECG excerpt.
%
%   WT = APPLYDESIGNEDFILTERS(X, SCALES, SCALEFILTERS) returns sample-aligned wavelets
%   for SCALES. Samples without full filter support are zero at both
%   excerpt edges. Adapted from Mariano Llamedo Soria.

    [numSamples, numSignals] = size(x);
    wt = zeros(numSamples, numSignals, numel(scales));
    for scaleIndex = 1:numel(scales)
        % The FIR stage delays add. Their convolution spans 2*delay+1 samples.
        delay = round(sum(grpdelay(scaleFilters(scales(scaleIndex)), 1)));
        filterLength = 2*delay + 1;
        if numSamples < filterLength
            error('wavedet:InsufficientData', 'The ECG is too short for the designed wavelet bank.');
        end
        filtered = filter(scaleFilters(scales(scaleIndex)), x);
        % Causal output 2*delay+1 is centered on ECG sample delay+1.
        wt(delay+1:numSamples-delay, :, scaleIndex) = filtered(filterLength:end, :);
    end
end
