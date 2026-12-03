function [wavelets, p] = prepareWavelets(ecg, fs, retain, wavelets)
% PREPAREWAVELETS Prepare the wavelet excerpts and parameters for one ECG.
%
%   [WAVELETS, P] = PREPAREWAVELETS(ECG, FS, RETAIN) sets up the filter
%   bank and overlapping excerpts. RETAIN keeps all five aligned scales.
%   Supplying the detector's WAVELETS as a fourth input reuses them.

p = waveletDefaults(fs);
p.freq = fs;
if nargin == 4 && ~isempty(wavelets)
    % Older wavelet caches store the designed bank under the MAT-file field name.
    storedField = 'q_filters';
    if ~isfield(wavelets.filters, 'scaleFilters') && isfield(wavelets.filters, storedField)
        wavelets.filters.scaleFilters = wavelets.filters.(storedField);
        wavelets.filters = rmfield(wavelets.filters, storedField);
    end
    return;
end

bank = waveletFilters(fs);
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
        first = start + bank.l(5) - 1;
        last = stop - bank.d(5);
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


%% WAVELETFILTERS
function F = waveletFilters(fs)
% WAVELETFILTERS Wavelet filter bank used by wavedet for a sampling frequency.
%
%   F = WAVELETFILTERS(FS) reproduces the choice made by the
%   F = WAVELETFILTERS(FS) selects the filter bank for FS.
%     - FS in {128, 200, 250, 360, 500, 1000} Hz: quadratic spline filters
%       adapted from 250 Hz (splineFilters), applied with applySplineFilters.
%       F.design = 0. Overlaps between excerpts: l5 + 2*FS before, d5 after.
%     - any other FS: filters designed for FS (designWaveletFilters), taken
%       from the cached files when available, applied with applyDesignedFilters.
%       F.design = 1. Overlaps between excerpts: FS before and after.
%
%   Fields: fs, design, q (1x5 cell, design 0), l (1x5 lengths), d (1x5
%   delays), scaleFilters (design 1), begoverlap, endoverlap, description.

F = struct('fs', fs, 'design', 0, 'q', {{}}, 'l', [], 'd', [], ...
    'scaleFilters', [], 'begoverlap', [], 'endoverlap', [], 'description', '');

[q1, q2, q3, q4, q5, ok] = splineFilters(fs);

if ok
    F.design = 0;
    F.q = {q1, q2, q3, q4, q5};
    F.l = cellfun(@length, F.q);
    F.d = floor((F.l - 1) / 2);
    F.begoverlap = F.l(5) + 2 * fs;    % l5 + 2 s
    F.endoverlap = F.d(5);
    F.description = 'quadratic spline filters';
else
    F.design = 1;
    numScales = 5;
    cache = fullfile(fileparts(mfilename('fullpath')), ...
        ['wt_filters_' num2str(numScales) ' scales_' num2str(fs) ' Hz.mat']);
    if exist(cache, 'file')
        storedField = 'q_filters';   % Variable name in the distributed MAT files
        stored = load(cache, storedField);
        F.scaleFilters = stored.(storedField);
        F.description = 'designed filters (cached)';
    else
        F.scaleFilters = designWaveletFilters(numScales, fs);
        F.description = 'designed filters (designWaveletFilters)';
    end
    F.begoverlap = fs;
    F.endoverlap = fs;
end
end


%% SPLINEFILTERS
function [q1, q2, q3, q4, q5, ok] = splineFilters(fs)
% SPLINEFILTERS Quadratic spline wavelet filters for scales 2^1..2^5.
%
%   [Q1, ..., Q5, OK] = SPLINEFILTERS(FS) returns the equivalent FIR
%   filters of the quadratic spline wavelet transform (Martinez et al.
%   2004, sec. II-A) at scales 2^1 to 2^5, designed at 250 Hz from the
%   prototype filters h = [1 3 3 1]/8 and g = 2*[1 -1], and adapted to FS by
%   interpolation/decimation so that their analog frequency responses are
%   similar. OK is false when FS is not one of 128, 200, 250, 360, 500 and
%   1000 Hz (then the filter bank must be designed with designWaveletFilters).
ok = true;
h = 0.125*[1 3 3 1];
g = 2*[1 -1];
h2 = kron(h,[1 0]);
g2 = kron(g,[1 0]);
h4 = kron(h,[1 zeros(1,3)]);
g4 = kron(g,[1 zeros(1,3)]);
h8 = kron(h,[1 zeros(1,7)]);
g8 = kron(g,[1 zeros(1,7)]);
g16=kron(g,[1 zeros(1,15)]);
q1 = g;
q2 = conv(h,g2);
q3 = conv(conv(h,h2),g4);
q4 = conv(conv(conv(h,h2),h4),g8);
q5 = conv(conv(conv(conv(h,h2),h4),h8),g16);
l1 = find(q1~=0, 1, 'last');
l2 = find(q2~=0, 1, 'last');
l3 = find(q3~=0, 1, 'last');
l4 = find(q4~=0, 1, 'last');
l5 = find(q5~=0, 1, 'last');
q1 = q1(1:l1)';
q2 = q2(1:l2)';
q3 = q3(1:l3)';
q4 = q4(1:l4)';
q5 = q5(1:l5)';
if fs~=250
if fs == 500
   q1 = interp([0;q1;0],2,1); q1 = q1(2:end-2);
   q2 = interp([0;q2;0],2,3); q2 = q2(2:end-2);
   q3 = interp([0;q3;0],2,7); q3 = q3(2:end-2);
   q4 = interp([0;q4;0],2,7); q4 = q4(2:end-2);
   q5 = interp([0;q5;0],2,7); q5 = q5(2:end-2);
elseif (fs == 1000)
   q1 = interp([0;q1;0],4,1); q1 = q1(2:end-4);
   q2 = interp([0;q2;0],4,3); q2 = q2(2:end-4);
   q3 = interp([0;q3;0],4,7); q3 = q3(2:end-4);
   q4 = interp([0;q4;0],4,7); q4 = q4(2:end-4);
   q5 = interp([0;q5;0],4,7); q5 = q5(2:end-4);
elseif fs == 200
   q2 = interp([0;q2;0],4,3,0.4); q2 = q2(2:end-4);
   q3 = interp([0;q3;0],4,7,0.4); q3 = q3(2:end-4);
   q4 = interp([0;q4;0],4,7,0.4); q4 = q4(2:end-4);
   q5 = interp([0;q5;0],4,7,0.4); q5 = q5(2:end-4);
   q2 = q2(4:5:end);
   q3 = q3(5:5:end);
   q4 = q4(2:5:end);
   q5 = q5(2:5:end);
   q1 = 1.1*[5/4, -5/4];
elseif fs == 360
   q1 = interp([0;q1;0],6,1); q1 = q1(2:end-6);
   q2 = interp([0;q2;0],6,3); q2 = q2(2:end-6);
   q3 = interp([0;q3;0],6,7); q3 = q3(2:end-6);
   q4 = interp([0;q4;0],6,7); q4 = q4(2:end-6);
   q5 = interp([0;q5;0],6,7); q5 = q5(2:end-6);
   q1=q1(4:5:end);
   q2=q2(1:5:end);
   q3=q3(5:5:end);
   q4=q4(3:5:end);
   q5=q5(3:5:end);
   q1 = interp([0;q1;0],6,1); q1 = q1(2:end-6);
   q2 = interp([0;q2;0],6,3); q2 = q2(2:end-6);
   q3 = interp([0;q3;0],6,7); q3 = q3(2:end-6);
   q4 = interp([0;q4;0],6,7); q4 = q4(2:end-6);
   q5 = interp([0;q5;0],6,7); q5 = q5(2:end-6);
   q1 = q1(2:5:end);
   q2 = q2(5:5:end);
   q3 = q3(4:5:end);
   q4 = q4(4:5:end);
   q5 = q5(4:5:end);
elseif fs == 128
   q1 = interp([0;q1;0],8,1); q1 = q1(2:end-8);
   q2 = interp([0;q2;0],8,3); q2 = q2(2:end-8);
   q3 = interp([0;q3;0],8,7); q3 = q3(2:end-8);
   q4 = interp([0;q4;0],8,7); q4 = q4(2:end-8);
   q5 = interp([0;q5;0],8,7); q5 = q5(2:end-8);
   q1=q1(2:5:end);
   q2=q2(3:5:end);
   q3=q3(5:5:end);
   q4=q4(4:5:end);
   q5=q5(2:5:end);
   q1 = interp([0;q1;0],8,1); q1 = q1(2:end-8);
   q2 = interp([0;q2;0],8,3); q2 = q2(2:end-8);
   q3 = interp([0;q3;0],8,7); q3 = q3(2:end-8);
   q4 = interp([0;q4;0],8,7); q4 = q4(2:end-8);
   q5 = interp([0;q5;0],8,7); q5 = q5(2:end-8);
   q1 = q1(4:5:end);
   q2 = q2(3:5:end);
   q3 = q3(1:5:end);
   q4 = q4(5:5:end);
   q5 = q5(3:5:end);
   q1 = q1([1 end]);
   q2 = q2(5:5:end);
   q3 = q3(5:5:end);
   q4 = q4(5:5:end);
   q5 = q5(2:5:end);
else
    ok = false;   % no adapted filters for this fs
end
end

end


%% DESIGNWAVELETFILTERS
function scaleFilters = designWaveletFilters(scales, fs, N)
% DESIGNWAVELETFILTERS Design the quadratic-spline wavelet filters for an ECG rate.
%
%   SCALEFILTERS = DESIGNWAVELETFILTERS(SCALES, FS, N) reproduces the reference
%   frequency responses at FS Hz using an optional filter order N.
%   Filter design by Mariano Llamedo Soria (2011).

if( nargin < 2 || isempty(fs) )
    fs = 250; %Hz
end

if( nargin < 3 || isempty(N) )
    N = max(10, round(fs*4/30 + 16+2/3));
end


% Check the requested order against the recommended design.
recommendedOrder = max(10, round(fs*4/30 + 16+2/3));
if( abs(N - recommendedOrder) > 0.1*N )
    warning(['Check the transfer functions of the differentiator filters designed. Recommended order N = ' num2str(recommendedOrder) ]);
end

% Match the scale responses of the original delineator designed at 250 Hz.
referenceFs = 250; %Hz
rateRatio = referenceFs/fs;


% Reference wavelet filter responses at 250 Hz.
referenceFilters = { ...
    [2;-2] ...
    [0.250000000000000;0.750000000000000;0.500000000000000;-0.500000000000000;-0.750000000000000;-0.250000000000000;] ...
    [0.0312500000000000;0.0937500000000000;0.187500000000000;0.312500000000000;0.343750000000000;0.281250000000000;0.125000000000000;-0.125000000000000;-0.281250000000000;-0.343750000000000;-0.312500000000000;-0.187500000000000;-0.0937500000000000;-0.0312500000000000;] ...
    [0.00390625000000000;0.0117187500000000;0.0234375000000000;0.0390625000000000;0.0585937500000000;0.0820312500000000;0.109375000000000;0.140625000000000;0.160156250000000;0.167968750000000;0.164062500000000;0.148437500000000;0.121093750000000;0.0820312500000000;0.0312500000000000;-0.0312500000000000;-0.0820312500000000;-0.121093750000000;-0.148437500000000;-0.164062500000000;-0.167968750000000;-0.160156250000000;-0.140625000000000;-0.109375000000000;-0.0820312500000000;-0.0585937500000000;-0.0390625000000000;-0.0234375000000000;-0.0117187500000000;-0.00390625000000000;] ...
    [0.000488281250000000;0.00146484375000000;0.00292968750000000;0.00488281250000000;0.00732421875000000;0.0102539062500000;0.0136718750000000;0.0175781250000000;0.0219726562500000;0.0268554687500000;0.0322265625000000;0.0380859375000000;0.0444335937500000;0.0512695312500000;0.0585937500000000;0.0664062500000000;0.0727539062500000;0.0776367187500000;0.0810546875000000;0.0830078125000000;0.0834960937500000;0.0825195312500000;0.0800781250000000;0.0761718750000000;0.0708007812500000;0.0639648437500000;0.0556640625000000;0.0458984375000000;0.0346679687500000;0.0219726562500000;0.00781250000000000;-0.00781250000000000;-0.0219726562500000;-0.0346679687500000;-0.0458984375000000;-0.0556640625000000;-0.0639648437500000;-0.0708007812500000;-0.0761718750000000;-0.0800781250000000;-0.0825195312500000;-0.0834960937500000;-0.0830078125000000;-0.0810546875000000;-0.0776367187500000;-0.0727539062500000;-0.0664062500000000;-0.0585937500000000;-0.0512695312500000;-0.0444335937500000;-0.0380859375000000;-0.0322265625000000;-0.0268554687500000;-0.0219726562500000;-0.0175781250000000;-0.0136718750000000;-0.0102539062500000;-0.00732421875000000;-0.00488281250000000;-0.00292968750000000;-0.00146484375000000;-0.000488281250000000;] ...
    [6.10351562500000e-05;0.000183105468750000;0.000366210937500000;0.000610351562500000;0.000915527343750000;0.00128173828125000;0.00170898437500000;0.00219726562500000;0.00274658203125000;0.00335693359375000;0.00402832031250000;0.00476074218750000;0.00555419921875000;0.00640869140625000;0.00732421875000000;0.00830078125000000;0.00933837890625000;0.0104370117187500;0.0115966796875000;0.0128173828125000;0.0140991210937500;0.0154418945312500;0.0168457031250000;0.0183105468750000;0.0198364257812500;0.0214233398437500;0.0230712890625000;0.0247802734375000;0.0265502929687500;0.0283813476562500;0.0302734375000000;0.0322265625000000;0.0339965820312500;0.0355834960937500;0.0369873046875000;0.0382080078125000;0.0392456054687500;0.0401000976562500;0.0407714843750000;0.0412597656250000;0.0415649414062500;0.0416870117187500;0.0416259765625000;0.0413818359375000;0.0409545898437500;0.0403442382812500;0.0395507812500000;0.0385742187500000;0.0374145507812500;0.0360717773437500;0.0345458984375000;0.0328369140625000;0.0309448242187500;0.0288696289062500;0.0266113281250000;0.0241699218750000;0.0215454101562500;0.0187377929687500;0.0157470703125000;0.0125732421875000;0.00921630859375000;0.00567626953125000;0.00195312500000000;-0.00195312500000000;-0.00567626953125000;-0.00921630859375000;-0.0125732421875000;-0.0157470703125000;-0.0187377929687500;-0.0215454101562500;-0.0241699218750000;-0.0266113281250000;-0.0288696289062500;-0.0309448242187500;-0.0328369140625000;-0.0345458984375000;-0.0360717773437500;-0.0374145507812500;-0.0385742187500000;-0.0395507812500000;-0.0403442382812500;-0.0409545898437500;-0.0413818359375000;-0.0416259765625000;-0.0416870117187500;-0.0415649414062500;-0.0412597656250000;-0.0407714843750000;-0.0401000976562500;-0.0392456054687500;-0.0382080078125000;-0.0369873046875000;-0.0355834960937500;-0.0339965820312500;-0.0322265625000000;-0.0302734375000000;-0.0283813476562500;-0.0265502929687500;-0.0247802734375000;-0.0230712890625000;-0.0214233398437500;-0.0198364257812500;-0.0183105468750000;-0.0168457031250000;-0.0154418945312500;-0.0140991210937500;-0.0128173828125000;-0.0115966796875000;-0.0104370117187500;-0.00933837890625000;-0.00830078125000000;-0.00732421875000000;-0.00640869140625000;-0.00555419921875000;-0.00476074218750000;-0.00402832031250000;-0.00335693359375000;-0.00274658203125000;-0.00219726562500000;-0.00170898437500000;-0.00128173828125000;-0.000915527343750000;-0.000610351562500000;-0.000366210937500000;-0.000183105468750000;-6.10351562500000e-05;] ...
                };

gridSize = 1024;


designedFilters = cell(1, scales);
for ii = 1:scales

    % Sample the frequency response on a logarithmic grid.
    frequencyGrid = logspace(-3, 0, gridSize) * pi;

    [referenceMagnitude, F] = freqz(referenceFilters{ii},1, frequencyGrid);
    F = F * rateRatio / pi;
    referenceMagnitude = abs(referenceMagnitude);

    % Find the end of the band where the slope behaves as a differentiator.
    logGainSlope = diff( log10(referenceMagnitude) );
    passbandEnd = find(logGainSlope < 0.95*logGainSlope(1), 1, 'first');


    % Design the differentiator with the specified transition bandwidth.
    transitionBandwidth = min(70, 251 * exp(-0.63*ii));
    filterOrder = round(N*1.8.^((ii*0.4 -0.6)));
    % The differentiator requires an even order.
    if( rem(filterOrder,2) ~= 0 )
        filterOrder = filterOrder + 1;
    end
    d = fdesign.differentiator('n,fp,fst', filterOrder, F(passbandEnd), min( 0.95, F(passbandEnd)+(transitionBandwidth*2/fs) ) );
    Hd = design(d,'equiripple');

    % Match the gain of the designed differentiator to the reference response.
    referenceGain = freqz(referenceFilters{ii},1, frequencyGrid);
    referenceGain = abs(referenceGain);

    designedGain = freqz(Hd, F * pi);
    designedGain = abs(designedGain);

    gainMatchIndex = round(passbandEnd/2);
    gainCorrection = referenceGain(gainMatchIndex)/designedGain(gainMatchIndex);

    % Scale the differentiating band.
    Hd.Numerator = Hd.Numerator * gainCorrection;
    designedGain = designedGain * gainCorrection;


    % Design a magnitude correction for the rest of the response.
    [~, peakIndex] = max(referenceMagnitude);

    lastSharedBandIndex = find( designedGain > 0.5 & referenceGain > 0.5, 1, 'last');

    if( peakIndex >= lastSharedBandIndex)
        peakIndex = passbandEnd;
    end
    correctionBand = peakIndex:lastSharedBandIndex;

    % Keep unit gain in the differentiating band and attenuate to 0.001 at Nyquist.
    compensationFrequencies = [0 max(0.9*F(passbandEnd), (F(peakIndex)-F(passbandEnd))/2) F(correctionBand) 1];
    compensationGains = [1 1 referenceMagnitude(correctionBand)./designedGain(correctionBand) 1e-3];
    W = ones(1, length(compensationFrequencies));
    W(3:end-1) = 10;

    % Design the magnitude compensation filter.
    d = fdesign.arbmag('N,F,A', filterOrder, compensationFrequencies, compensationGains);
    compensationFilter = design(d,'firls', 'weights', W, 'FilterStructure', 'dfsymfir');

    % Cascade the differentiator and magnitude compensation stages.
    Hd = dfilt.cascade(Hd, compensationFilter);

    designedFilters{ii} = Hd;

end
scaleFilters = [designedFilters{:}];
end
