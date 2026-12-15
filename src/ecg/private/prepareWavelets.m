function [wavelets, p] = prepareWavelets(ecg, fs, retain, wavelets, bank)
% PREPAREWAVELETS Prepare the wavelet excerpts and parameters for one ECG.
%
%   [WAVELETS, P] = PREPAREWAVELETS(ECG, FS, RETAIN, WAVELETS, BANK) sets up overlapping
%   excerpts. RETAIN keeps all five aligned scales. Supply WAVELETS to reuse
%   the transform for this ECG or BANK to reuse the filters for FS.
%   Pass [] for either optional resource to compute it when needed.

p = waveletDefaults(fs);
p.freq = fs;

% Reuse the transform when the caller already processed this ECG.
if ~isempty(wavelets)
    return;
end

% An older bank may have the same fs but different coefficients.
if isempty(bank) || isfield(bank, 'design')
    bank = waveletbank(fs);
end

% Only the samples outside the overlap advance the next excerpt.
step = round(p.blockLength) + 1 - bank.begoverlap - bank.endoverlap;
if step < 1
    error('wavedet:ExcerptLength', 'The excerpt length must exceed the overlap.');
end

% Reserve enough excerpts even when FS gives a fractional step.
numSamples = numel(ecg);
remainingSamples = max(0, numSamples - round(p.blockLength));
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
    blockStop = min(round(blockStart + p.blockLength - 1), numSamples);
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


%% WAVELETDEFAULTS
function p = waveletDefaults(fs)
% WAVELETDEFAULTS Set the parameters of the single-lead WaveDet algorithm.
%
%   P = WAVELETDEFAULTS(FS) returns the detection, QRS morphology and P/T
%   delineation settings for FS Hz. Time windows are in seconds unless noted.

p = struct();

% Overlapping excerpts for threshold estimation.
% At 250 Hz each excerpt spans 2^16 samples (about 262 s).
p.blockLength = 2^16 / 250 * fs;  % samples before rounding

% Link QRS maxima across scales and reject isolated or redundant candidates.
p.firstmin = 0.050;                 % initial interval excluded from the scale-4 search
p.nghbhd = 0.025;                   % half-width for linking maxima across scales
p.peakRatio = 1.2;                  % amplitude ratio for competing peaks
p.thmax = 5 + log(5);               % upper bound on the log-magnitude threshold
p.thfraction = 0.5;                 % margin below the mean log magnitude at scale 3
p.intvlthr2 = 0.15;                 % separation used to reject isolated lines
p.intvlthr1 = 0.12;                 % window for resolving redundant lines
p.redundancyWindowFactor = 1.5;     % multiplier for the redundancy window
p.pictime = 0.1;                    % search for nearby scale-2 extrema
p.timelapthr = 0.125;               % maximum time from the first slope to a crossing

% Enforce a refractory interval and search long gaps for missed beats.
p.refrper = 0.275;                  % refractory period after a QRS
p.refractoryReduction = 0;          % zero disables adaptive shortening
p.refrperdef = 0.275;               % initial state for refractory-period updates
p.rrmaxmaxlim = 0.3;                % minimum preceding RR for the relative test
p.rrmaxlim = 1.5;                   % relative threshold in multiples of the median RR
p.rrmaxlimsec = 1.5;                % absolute RR threshold in seconds
p.minSearchbackWindow = 0.1;        % minimum interval left after refractory margins
p.gapthrs = 2;                      % final gap threshold in multiples of the median RR

% Minimum context around a QRS mark for delineation.
p.pwaveout = 0.2;                   % before the QRS
p.twaveout = 0.45;                  % after the QRS

% Lower thresholds for search-back in long RR intervals.
p.searchbackRegularityMargin = 0.5; % extra margin below the log-magnitude threshold
p.searchbackRedundancyFactor = 2;   % multiplier for the redundancy window

% Refine QRS marks supplied by another detector.
p.refinementHalfWindow = 0.12;      % search on either side of the supplied mark

% Delineate QRS deflections and their boundaries.
p.Kron = 20;                        % QRS onset threshold factor
p.Kroff = 14;                       % QRS end threshold factor
p.Kq = 15;                          % Q wave threshold factor
p.Ks = 8;                           % S wave threshold factor

% Minimum slope amplitudes relative to the largest scale-2 slope.
p.umbral = 0.2;                     % nearby slopes of the same polarity
p.umbral1p = 0.09;                  % first following deflection
p.umbral1a = 0.06;                  % first preceding deflection
p.umbral2a = 0.15;                  % second preceding deflection
p.umbral2p = 0.18;                  % second following deflection

% Search for the main QRS slopes and their neighboring deflections.
p.qrsHalfWindow = 0.1;              % half length of the initial QRS delineation window
p.prePeakWindow = 0.07;             % peak before the leading slope
p.preCrossingWindow = 0.08;         % zero crossing before the leading slope
p.peakBeforeCrossingWindow = 0.08;  % peak before the preceding crossing
p.postPeakWindow = 0.13;            % peak after the trailing slope
p.postCrossingWindow = 0.13;        % zero crossing after the trailing slope
p.peakAfterCrossingWindow = 0.08;   % peak after the following crossing
p.farza = 0.16;                     % main mark to the preceding crossing
p.farzaa = 0.16;                    % between the two preceding crossings
p.farzp = 0.16;                     % main mark to the following crossing
p.farzpp = 0.16;                    % between the two following crossings

% Limit the distances from the QRS boundaries to the detected deflections.
p.qrsOnsetWindow = 0.08;            % search window for the QRS onset
p.qrsOffsetWindow = 0.08;           % search window for the QRS end
p.firstwaverestriction = 0.12;      % QRS onset to the main mark
p.Qwaverestriction = 0.05;          % QRS onset to Q
p.Rwaverestriction = 0.08;          % QRS onset to R
p.Rprimarestriction1 = 0.12;        % main mark to QRS offset for R prime
p.Rprimarestriction2 = 0.05;        % unused (both checks use Rprimarestriction1)
p.Srestriction1 = 0.27;             % main mark to QRS offset for S
p.Srestriction2 = 0.15;             % S to QRS offset

% Search for T after QRS, with a window adapted to the RR interval.
p.Kton = 4;                         % T onset threshold factor
p.Ktoff = 2.5;                      % T end threshold factor
p.tDetectionFraction = 0.25;        % fraction of the RMS at the selected T scale
p.secondaryPeakFraction = 1/8;      % relative threshold for second P and T peaks
p.minRrRatio = 0.5;                 % lower RR ratio for updating the estimate
p.maxRrRatio = 1.5;                 % upper RR ratio for updating the estimate
p.rrWeights = [0.8 0.2];            % previous estimate and latest RR, respectively
p.minTDelayAfterQrs = 0.1;
p.minTDelayAfterS = 0.05;
p.tMarginBeforeNextQrs = 0.240;
p.tWindowEndFactor = 0.6;

% Locate T-wave slopes and their zero crossings.
p.scale = 4;                        % primary scale for T slopes
p.scale2 = 5;                       % fallback scale for T slopes
p.crossingScale = 3;                % primary scale for T zero crossings
p.fallbackCrossingScale = 4;        % fallback scale for T zero crossings
p.minTWindow = 0.1;                 % minimum search window length
p.maxTPeakSeparation = 0.2;
p.biphasicTFactor = 2.5;
p.tBoundaryWindow = 0.12;

% Search for P before QRS onset.
p.pDetectionFraction = 0.02;        % fraction of the P-wave reference amplitude
p.pWindowLookback = 0.34;
p.pMarginBeforeQrs = 0.05;
p.Kpon = 2;                         % P onset threshold factor
p.Kpoff = 1.1;                      % P end threshold factor
p.pBoundaryWindow = 0.1;
p.minPWindow = 0.1;                 % minimum search window length
end
