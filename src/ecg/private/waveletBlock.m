function w = waveletBlock(ecg, bank, block)
% WAVELETBLOCK Compute the five aligned wavelet scales of one excerpt.
%
%   W = WAVELETBLOCK(ECG, BANK, BLOCK) filters the samples from BLOCK.start
%   to BLOCK.stop. Row one corresponds to BLOCK.first on the ECG grid.

x = ecg(block.start:block.stop);
w = zeros(block.last - block.first + 1, 5);
for scale = 1:5
    kernel = bank.coefficients{scale};
    delay = bank.delays(scale);
    if numel(x) < numel(kernel)
        error('wavedet:InsufficientData', 'The ECG is too short for the five-scale wavelet bank.');
    end
    % Causal output k+delay belongs to ECG sample k. Outside the full
    % filter support, the aligned coefficient remains zero.
    first = max(block.first, block.start + numel(kernel) - 1 - delay);
    last = min(block.last, block.stop - delay);
    if first <= last
        filtered = filter(kernel, 1, x);
        w(first-block.first+1:last-block.first+1, scale) = ...
            filtered(first-block.start+delay+1:last-block.start+delay+1);
    end
end
end
