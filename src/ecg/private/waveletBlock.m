function w = waveletBlock(ecg, bank, block)
% WAVELETBLOCK Compute the five aligned wavelet scales of one excerpt.
%
%   W = WAVELETBLOCK(ECG, BANK, BLOCK) filters the samples from BLOCK.start
%   to BLOCK.stop. Row one corresponds to BLOCK.first on the ECG grid.

x = ecg(block.start:block.stop);
if bank.design == 0
    % Remove the initial FIR transient, then compensate each scale's delay.
    w = spline_wt(x', bank.q{1}, bank.q{2}, bank.q{3}, bank.q{4}, bank.q{5});
    w = w(bank.l(5):end, :);
    aligned = zeros(block.last - block.first + 1, 5);
    for scale = 1:5
        first = bank.d(scale) + 1;
        aligned(:, scale) = w(first:first + size(aligned, 1) - 1, scale);
    end
    w = aligned;
else
    w = qs_wt(x, 1:5, bank.q_filters);
    w = reshape(w, numel(x), 5);
end
end


%% SPLINE_WT
function wt = spline_wt(x, q1, q2, q3, q4, q5)
% SPLINE_WT Wavelet transform with the quadratic spline filters.
%
%   WT = SPLINE_WT(X, Q1, ..., Q5) filters the row vector X with the
%   filters of spline_filters (causal FIR filtering). WT is length(X) x 5;
%   the filter delays are compensated by waveletBlock.

lx = length(x);
wt = zeros(lx,5);

wt(:,1) = filter(q1,1,x)';
wt(:,2) = filter(q2,1,x)';
wt(:,3) = filter(q3,1,x)';
wt(:,4) = filter(q4,1,x)';
wt(:,5) = filter(q5,1,x)';
end


%% QS_WT
function wt = qs_wt(x, scales, q_filters)
% QS_WT Apply the designed WaveDet filter bank to an ECG excerpt.
%
%   WT = QS_WT(X, SCALES, Q_FILTERS) returns sample-aligned wavelets
%   for SCALES. Samples without full filter support are zero at both
%   excerpt edges. Adapted from Mariano Llamedo Soria.

    [CantSamp, CantSig] = size(x);
    wt = zeros(CantSamp, CantSig, numel(scales));
    for ii = 1:numel(scales)
        % The FIR stage delays add. Their convolution spans 2*delay+1 samples.
        delay = round(sum(grpdelay(q_filters(scales(ii)), 1)));
        filterLength = 2*delay + 1;
        if CantSamp < filterLength
            error('wavedet:InsufficientData', 'The ECG is too short for the designed wavelet bank.');
        end
        aux = filter(q_filters(scales(ii)), x);
        % Causal output 2*delay+1 is centered on ECG sample delay+1.
        wt(delay+1:CantSamp-delay, :, ii) = aux(filterLength:end, :);
    end
end
