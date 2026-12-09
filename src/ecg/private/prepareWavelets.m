function [wavelets, p] = prepareWavelets(ecg, fs, retain, wavelets, bank)
% PREPAREWAVELETS Prepare the wavelet excerpts and parameters for one ECG.
%
%   [WAVELETS, P] = PREPAREWAVELETS(ECG, FS, RETAIN, WAVELETS, BANK) sets up overlapping
%   excerpts. RETAIN keeps all five aligned scales. Supply WAVELETS to reuse
%   the transform for this ECG or BANK to reuse the filters for FS.
%   Pass [] for either optional resource to compute it when needed.

p = waveletDefaults(fs);
p.freq = fs;
if ~isempty(wavelets)
    % Older wavelet caches store the designed bank under the MAT-file field name.
    storedField = 'q_filters';
    if ~isfield(wavelets.filters, 'scaleFilters') && isfield(wavelets.filters, storedField)
        wavelets.filters.scaleFilters = wavelets.filters.(storedField);
        wavelets.filters = rmfield(wavelets.filters, storedField);
    end
    return;
end

if isempty(bank)
    bank = wavedetfilters(fs);
end
step = round(p.blockLength) + 1 - bank.begoverlap - bank.endoverlap;
if step < 1
    error('wavedet:ExcerptLength', 'The excerpt length must exceed the overlap.');
end
% Reserve enough excerpts even when FS gives a fractional step.
capacity = 1 + ceil(max(0,numel(ecg) - round(p.blockLength)) / floor(step));
emptyBlock = struct('start', [], 'stop', [], 'first', [], 'last', [], 'coefficients', []);
blocks = repmat(emptyBlock, 1, capacity);
blockCount = 0;
start = 1;
stop = 0;
while stop < numel(ecg)
    stop = min(round(start + p.blockLength - 1), numel(ecg));
    start = round(start);
    if bank.design == 0
        first = start + bank.lengths(5) - 1;
        last = stop - bank.delays(5);
    else
        first = start;
        last = stop;
    end
    block = struct('start', start, 'stop', stop, 'first', first, ...
        'last', last, 'coefficients', []);
    if first > last
        error('wavedet:InsufficientData', 'The ECG is too short for the five-scale wavelet bank.');
    end
    if retain
        block.coefficients = waveletBlock(ecg, bank, block);
    end
    blockCount = blockCount + 1;
    blocks(blockCount) = block;
    start = stop + 2 - bank.endoverlap - bank.begoverlap;
end
wavelets = struct('ecg', ecg, 'fs', fs, 'filters', bank, 'blocks', blocks(1:blockCount));
end


%% WAVELETDEFAULTS
function p = waveletDefaults(fs)
% WAVELETDEFAULTS Set the parameters of the single-lead WaveDet algorithm.
%
%   P = WAVELETDEFAULTS(FS) returns the detection, QRS morphology and P/T
%   delineation settings for FS Hz. Timing constants are in seconds.

p = struct();

% Overlapping excerpts for threshold estimation.
% At 250 Hz each excerpt spans 2^16 samples (about 262 s).
p.blockLength = 2^16 / 250 * fs;

% Link QRS maxima across scales and reject isolated or redundant candidates.
p.firstmin      = 0.050;       % time discarded at the beginning of an excerpt
p.nghbhd        = 0.025;       % neighbourhood for maxima across scales
p.peakRatio  = 1.2;         % a modulus peakRatio times larger than the others is chosen
p.thmax         = 5 + log(5);  % maximum log(abs(W(:,3))) in a maximum line
p.searchbackThreshold = 5 + log(5);  % not used
p.thfraction    = 0.5;         % tolerance below the average log(abs(W(:,3))) in a maximum line
p.intvlthr2     = 0.15;        % interval to consider isolated maximum lines
p.intvlthr1     = 0.12;        % interval to consider redundant maximum lines
p.redundancyWindowFactor = 1.5;   % reduction of intvlthr1 if redundancy persists
p.pictime       = 0.1;         % search window for associated maximum lines (extra check)
p.timelapthr    = 0.125;       % maximum interval between two associated maximum lines
p.refrper       = 0.275;       % refractory period after a QRS detection
p.refractoryReduction = 0;        % reduction factor of refrper (values >= 1 are set to 0.9)
p.refrperdef    = 0.275;       % internal state of the adaptive refractory period (no effect)
p.rrmaxmaxlim   = 0.3;         % search-back if RR > rrmaxmaxlim
p.rrmaxlim      = 1.5;         % search-back if RR > rrmaxlim * median(RR)
p.rrmaxlimsec   = 1.5;         % search-back if RR > rrmaxlimsec
p.minSearchbackWindow = 0.1;      % search-back only if RR > minSearchbackWindow
p.gapthrs       = 2;           % fraction of mean(RR) to decide that there is a final gap
p.pwaveout      = 0.2;         % minimum time before a beat for it to be complete in an excerpt
p.twaveout      = 0.45;        % minimum time after a beat for it to be complete in an excerpt
% Lower thresholds for search-back in long RR intervals.
p.searchbackRegularityMargin = 0.5;  % thfraction for search-back (follows thfraction unless set)
p.searchbackRedundancyFactor = 2;  % redundancyWindowFactor for search-back

% Refine QRS marks supplied by another detector.
p.refinementHalfWindow = 0.12;    % half window around an external mark to look for the main QRS wave

% Delineate QRS deflections and their boundaries.
p.Kron  = 20;                  % QRS onset threshold factor
p.Kroff = 14;                  % QRS end threshold factor
p.Kq    = 15;                  % Q wave threshold factor
p.Ks    = 8;                   % S wave threshold factor
p.umbral   = 0.2;              % relative threshold for waves after the main QRS wave
p.umbral1p = 0.09;
p.umbral1a = 0.06;
p.umbral2a = 0.15;
p.umbral2p = 0.18;
p.qrsHalfWindow = 0.1;            % half length of the initial QRS delineation window
p.prePeakWindow = 0.07;           % search window for the peak before pa
p.preCrossingWindow = 0.08;       % search window for the zero before pa
p.peakBeforeCrossingWindow = 0.08;  % search window for the peak before za
p.postPeakWindow = 0.13;          % search window for the peak after pp
p.postCrossingWindow = 0.13;      % search window for the zero after pp
p.peakAfterCrossingWindow = 0.08;  % half window for the peak after zp
p.farza  = 0.16;               % maximum time between za and qrs
p.farzaa = 0.16;               % maximum time between zaa and za
p.farzp  = 0.16;               % maximum time between zp and qrs
p.farzpp = 0.16;               % maximum time between zp and zpp
p.qrsOnsetWindow = 0.08;          % search window for the QRS onset
p.qrsOffsetWindow = 0.08;         % search window for the QRS end
p.firstwaverestriction = 0.12;
p.Qwaverestriction     = 0.05;
p.Rwaverestriction     = 0.08;
p.Rprimarestriction1   = 0.12;
p.Rprimarestriction2   = 0.05;   % not used: Rprimarestriction1 is applied
p.Srestriction1        = 0.27;
p.Srestriction2        = 0.15;

% Search for T after QRS, with a window adapted to the RR interval.
p.Kton  = 4;                   % T onset threshold factor
p.Ktoff = 2.5;                 % T end threshold factor
p.tDetectionFraction = 0.25;      % detection threshold, relative to the RMS of W(:,4) in the RR
p.secondaryPeakFraction = 1/8;    % to decide whether there are 2, 1 or no peaks (also used by the P wave)
p.minRrRatio = 0.5;               % minimum RR used for the T window
p.maxRrRatio = 1.5;               % maximum RR used for the exponentially averaged RR
p.rrWeights = [0.8 0.2];          % weights of the exponentially averaged RR
p.minTDelayAfterQrs = 0.1;
p.minTDelayAfterS = 0.05;
p.tMarginBeforeNextQrs = 0.240;
p.tWindowEndFactor = 0.6;
p.scale          = 4;          % scale for T wave detection
p.scale2         = 5;          % alternative scale for T wave detection
p.crossingScale = 3;
p.fallbackCrossingScale = 4;
p.minTWindow = 0.1;               % minimum search window length
p.maxTPeakSeparation = 0.2;
p.biphasicTFactor = 2.5;
p.tBoundaryWindow = 0.12;

% Search for P before QRS onset.
p.pDetectionFraction = 0.02;      % detection threshold, relative to the RMS of W(:,4) in the RR
p.pWindowLookback = 0.34;
p.pMarginBeforeQrs = 0.05;
p.Kpon  = 2;                   % P onset threshold factor
p.Kpoff = 1.1;                 % P end threshold factor
p.pBoundaryWindow = 0.1;
p.minPWindow = 0.1;               % minimum search window length
end
