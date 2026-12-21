function [wavelets, context] = prepareWavelets(ecg, fs, retain, wavelets, bank)
% PREPAREWAVELETS Prepare the wavelet excerpts and private context for one ECG.
%
%   [WAVELETS, CONTEXT] = PREPAREWAVELETS(ECG, FS, RETAIN, WAVELETS, BANK) sets up
%   overlapping excerpts. RETAIN keeps all five aligned scales. Supply WAVELETS to reuse
%   the transform for this ECG or BANK to reuse the filters for FS.
%   Pass [] for either optional resource. CONTEXT holds the sampling
%   frequency, excerpt margins and fixed delineation scales.

% These settings also apply when reusing an existing transform.
context.fs = fs;
context.initialExclusion = 0.050;
context.preBeatContext = 0.2;
context.postBeatContext = 0.45;
context.primaryScale = 4;
context.fallbackScale = 5;
context.crossingScale = 3;
context.fallbackCrossingScale = 4;

% Reuse the transform when the caller already processed this ECG.
if ~isempty(wavelets)
    return;
end

% An older bank may have the same fs but different coefficients.
if isempty(bank) || isfield(bank, 'design')
    bank = waveletbank(fs);
end

% Only the samples outside the overlap advance the next excerpt.
blockLength = 2^16 / 250 * fs;
step = round(blockLength) + 1 - bank.begoverlap - bank.endoverlap;
if step < 1
    error('wavedet:ExcerptLength', 'The excerpt length must exceed the overlap.');
end

% Reserve enough excerpts even when FS gives a fractional step.
numSamples = numel(ecg);
remainingSamples = max(0, numSamples - round(blockLength));
capacity = 1 + ceil(remainingSamples / floor(step));
emptyBlock = struct('start', [], 'stop', [], 'first', [], 'last', [], 'coefficients', []);
blocks = repmat(emptyBlock, 1, capacity);
blockCount = 0;

% START and STOP select the ECG samples to filter. FIRST and LAST are
% the recording coordinates of the first and last rows of the transform.
blockStart = 1;
blockStop = 0;
while blockStop < numSamples
    % Compute both limits from the same unrounded start for fractional FS.
    blockStop = min(round(blockStart + blockLength - 1), numSamples);
    blockStart = round(blockStart);

    % At 250 Hz all scales share the interval supported by the coarsest filter.
    if fs == 250
        first = blockStart + bank.lengths(5) - 1;
        last = blockStop - bank.delays(5);
    else
        first = blockStart;
        last = blockStop;
    end
    if first > last
        error('wavedet:InsufficientData', 'The ECG is too short for the five-scale wavelet bank.');
    end

    % Store coefficients for reuse or let the detector process one block at a time.
    block = struct('start', blockStart, 'stop', blockStop, ...
        'first', first, 'last', last, 'coefficients', []);
    if retain
        block.coefficients = waveletBlock(ecg, bank, block);
    end
    blockCount = blockCount + 1;
    blocks(blockCount) = block;
    blockStart = blockStop + 2 - bank.endoverlap - bank.begoverlap;
end

wavelets = struct('ecg', ecg, 'fs', fs, 'filters', bank, 'blocks', blocks(1:blockCount));
end
