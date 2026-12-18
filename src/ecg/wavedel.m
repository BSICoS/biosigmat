function fiducials = wavedel(ecg, fs, beatTimes, varargin)
% WAVEDEL Delineate P, QRS and T waves at supplied ECG beat times.
%
%   FIDUCIALS = WAVEDEL(ECG, FS, BEATTIMES) delineates a finite single-lead
%   ECG sampled at FS Hz. Supply QRS times from WAVEDET or beat times from
%   another detector, in seconds from the first sample. The finite marks
%   must be strictly increasing on the sample grid. An empty list returns
%   empty columns. A NaN keeps its place and separates neighboring beats.
%
%   The returned struct has one column per fiducial, in seconds:
%     qrsTimes, rWaveTimes                  QRS mark used and morphological R
%     pWaveOnsetTimes, pWaveTimes,          P onset, peak, second peak and end
%       pPrimeWaveTimes, pWaveOffsetTimes
%     qrsOnsetTimes, qWaveTimes,            QRS onset, Q, S, R prime and end
%       sWaveTimes, rPrimeWaveTimes, qrsOffsetTimes
%     tWaveOnsetTimes, tWaveTimes,          T onset, peak, second peak and end
%       tPrimeWaveTimes, tWaveOffsetTimes
%   A boundary beyond the wavelet filter support is NaN. Other measurable
%   fiducials are retained. A finite QRS mark can still yield P, QRS
%   boundaries and T when no R is identifiable.
%
%   FIDUCIALS = WAVEDEL(ECG, FS, BEATTIMES, WAVELETS) reuses the wavelets
%   returned by WAVEDET on the same ECG and sampling frequency.
%
%   FIDUCIALS = WAVEDEL(..., 'FilterBank', BANK) uses filters prepared by
%   WAVELETBANK(FS) to transform this ECG. With no bank the filters are
%   prepared internally. If WAVELETS are also supplied, their transform is
%   reused and the filter bank must still match FS.
%
%   FIDUCIALS = WAVEDEL(..., 'RefineQRS', false) keeps the supplied sample
%   positions. By default the marks are realigned to the principal QRS
%   deflection when its wavelet slopes can be identified.
%
%   WAVEDEL(..., 'Params', PARAMS) uses all or part of a WAVELETPARAMS
%   struct. Omitted fields keep their defaults. Pass the same settings to
%   both functions for consistent QRS morphology. Wavelets store no settings.
%
%   Example:
%     [~, qrsTimes, wavelets] = wavedet(ecg, fs);
%     fiducials = wavedel(ecg, fs, qrsTimes, wavelets);
%     qt = fiducials.tWaveOffsetTimes - fiducials.qrsOnsetTimes;
%
%     bank = waveletbank(fs);
%     externalMarks = pantompkins(ecg, fs);
%     fiducials = wavedel(ecg, fs, externalMarks, 'FilterBank', bank);
%
%   See also WAVEDET, WAVELETPARAMS, WAVELETBANK, PANTOMPKINS

narginchk(3, 10);
nargoutchk(0, 1);

parser = inputParser;
addWaveletInputs(parser, mfilename, fs);
addRequired(parser, 'beatTimes', @(x) isnumeric(x) && isreal(x) && ...
    (isvector(x) || isequal(size(x), [0 0])) && ~any(isinf(x(:))));
addOptional(parser, 'wavelets', [], @(x) isequal(x, []) || (isstruct(x) && isscalar(x)));
addParameter(parser, 'RefineQRS', true, @(x) islogical(x) && isscalar(x));
parse(parser, ecg, fs, beatTimes, varargin{:});
params = waveletparams(parser.Results.Params);
ecg = double(ecg(:));
fs = double(fs);
beatTimes = double(beatTimes(:));
wavelets = parser.Results.wavelets;

% Check physical times before rounding to the ECG sample grid.
valid = isfinite(beatTimes);
if any(beatTimes(valid) < 0 | beatTimes(valid) > (numel(ecg) - 1) / fs)
    error('wavedel:BeatOutOfBounds', 'Beat times must lie within the ECG.');
end
beatSamples = round(beatTimes * fs) + 1;
if any(diff(beatSamples(valid)) <= 0)
    error('wavedel:BeatOrder', 'Finite beat times must identify strictly increasing samples.');
end
if ~isempty(wavelets)
    if ~all(isfield(wavelets, {'ecg', 'fs', 'filters', 'blocks'})) || ...
            ~isequal(wavelets.fs, fs) || ~isequal(wavelets.ecg, ecg)
        error('wavedel:WaveletMismatch', 'Supply wavelets from wavedet on the same ECG and sampling frequency.');
    end
end

% Each row links a public time in seconds to its sampled QRS, P or T mark.
fields = {
    'rWaveTimes',       'R'
    'qrsTimes',         'qrs'
    'pWaveOnsetTimes',  'Pon'
    'pWaveTimes',       'P'
    'pPrimeWaveTimes',  'Pprima'
    'pWaveOffsetTimes', 'Poff'
    'qrsOnsetTimes',    'QRSon'
    'qWaveTimes',       'Q'
    'sWaveTimes',       'S'
    'rPrimeWaveTimes',  'Rprima'
    'qrsOffsetTimes',   'QRSoff'
    'tWaveOnsetTimes',  'Ton'
    'tWaveTimes',       'T'
    'tPrimeWaveTimes',  'Tprima'
    'tWaveOffsetTimes', 'Toff'
    };
fiducials = struct();
for k = 1:size(fields, 1)
    fiducials.(fields{k, 1}) = nan(size(beatTimes));
end
if ~any(valid)
    return;
end

[wavelets, context] = prepareWavelets(ecg, fs, true, wavelets, parser.Results.FilterBank);
if parser.Results.RefineQRS
    beatSamples(valid) = refineWaveletMarks(beatSamples(valid), wavelets, params);
end

% Restart beat history at each missing mark, keeping the ECG continuous.
changes = diff([false; valid; false]);
starts = find(changes == 1);
stops = find(changes == -1) - 1;
for run = 1:numel(starts)
    rows = starts(run):stops(run);
    [marks, ~, rowToMark] = unique(beatSamples(rows));
    [position, processed] = delineateBeats(wavelets, params, context, marks);

    % Edge marks can lack wave context. Marks that refined to the same
    % sample share the delineation but keep their separate output rows.
    for k = 1:size(fields, 1)
        samples = nan(size(marks));
        samples(processed) = position.(fields{k, 2});
        fiducials.(fields{k, 1})(rows) = (samples(rowToMark) - 1) / fs;
    end
    fiducials.qrsTimes(rows) = (beatSamples(rows) - 1) / fs;
end
end


%% DELINEATEBEATS
function [position, processed] = delineateBeats(wavelets, p, context, marks)
% DELINEATEBEATS Delineate a consecutive run of supplied QRS marks.
%
%   [POSITION, PROCESSED] = DELINEATEBEATS(WAVELETS, P, CONTEXT, MARKS) locates the
%   QRS, T and P of each usable mark in recording samples. PROCESSED gives
%   its index in MARKS. Overlapping excerpts share the last annotation.

fs = wavelets.fs;
missing = nan(1, numel(marks));
position = struct('Pon', missing, 'P', missing, 'Poff', missing, 'Pprima', missing, ...
    'QRSon', missing, 'Q', missing, 'R', missing, 'Rprima', missing, ...
    'S', missing, 'QRSoff', missing, 'qrs', zeros(size(missing)), ...
    'Ton', missing, 'T', missing, 'Tprima', missing, 'Toff', missing);
processed = zeros(1, numel(marks));
numBeats = 0;
lastAnnotation = 1;
annotationType = 0;

blocks = wavelets.blocks;
activeBlocks = find([blocks.last] >= marks(1) & [blocks.first] <= marks(end));
for k = activeBlocks
    block = blocks(k);
    firstNewSample = 1;
    if k > 1
        firstNewSample = blocks(k - 1).last;
    end

    % Use the first excerpt with sufficient wavelet context on both sides.
    first = max(ceil(fs * context.initialExclusion), firstNewSample - block.first + 1 - ceil(fs));
    local = marks - block.first + 1;
    indices = find(local >= first & local > context.preBeatContext * fs & ...
        block.last - marks >= context.postBeatContext * fs);
    if numBeats > 0
        indices = indices(indices > processed(numBeats));
    end
    if isempty(indices)
        continue;
    end
    samples = block.first:block.last;
    blockQrs = local(indices)';
    beatRange = [numBeats + 1, numBeats + numel(indices)];
    numBeats = beatRange(2);
    position.qrs(beatRange(1):beatRange(2)) = marks(indices);
    processed(beatRange(1):beatRange(2)) = indices;
    % Search supported coefficients while retaining the original amplitude reference.
    [support, w] = waveletSupport(wavelets.filters, block, block.coefficients);
    context.waveletSupport = support - block.first + 1;

    [position, lastBeat, lastAnnotation] = delineateQrs(samples, blockQrs, ...
        position, w, beatRange, p, context, lastAnnotation, annotationType);

    % Delineate T before P so a preceding T can limit the P search.
    position = delineateTWaves(samples, blockQrs, position, w, block.coefficients, beatRange, p, context);
    position.QRSon(position.R <= position.QRSon + 1) = NaN;
    position.QRSoff(position.QRSoff >= position.Ton - 1) = NaN;
    position.QRSoff(position.QRSoff >= position.T - 1) = NaN;
    position.QRSoff(position.QRSoff <= position.qrs + 1) = NaN;
    position.QRSoff(position.R >= position.QRSoff - 1) = NaN;
    position.Toff(position.Toff <= position.T + 1) = NaN;
    position.Ton(position.Ton >= position.T - 1) = NaN;
    previous = 1:numBeats-1;
    following = previous + 1;
    position.QRSoff(previous(position.QRSoff(previous) >= position.R(following))) = NaN;
    position.QRSoff(previous(position.QRSoff(previous) >= position.qrs(following))) = NaN;
    position.Toff(previous(position.Toff(previous) >= position.qrs(following))) = NaN;
    position = delineatePWaves(samples, blockQrs, position, w, block.coefficients, beatRange, lastAnnotation, p, context);

    if lastBeat > 0
        % Keep the last available annotation for the next excerpt.
        candidates = [position.Toff(lastBeat), position.Tprima(lastBeat), ...
            position.T(lastBeat), position.QRSoff(lastBeat), position.qrs(lastBeat)];
        types = [10, 9, 8, 6, 5];
        chosen = find(isfinite(candidates), 1);
        lastAnnotation = candidates(chosen);
        annotationType = types(chosen);
    end
end

% Return only the processed marks, in the same order as the supplied run.
processed = processed(1:numBeats);
names = fieldnames(position);
for k = 1:numel(names)
    position.(names{k}) = position.(names{k})(1:numBeats);
end
pNames = {'Pon', 'P', 'Pprima', 'Poff'};
for k = 1:numel(pNames)
    values = position.(pNames{k});
    values(values >= position.qrs | values >= position.QRSon) = NaN;
    position.(pNames{k}) = values;
end
end


%% REFINEWAVELETMARKS
function refined = refineWaveletMarks(marks, wavelets, p)
% REFINEWAVELETMARKS Realign supplied QRS samples on the cached wavelets.
%
%   REFINED = REFINEWAVELETMARKS(MARKS, WAVELETS, P) uses the excerpt with
%   the most context around a mark in an overlap. At the physical recording
%   ends unavailable coefficients remain NaN. Input order is preserved.

refined = marks;
blocks = wavelets.blocks;
firstRow = 1;
for k = 1:numel(blocks)
    block = blocks(k);
    if k < numel(blocks)
        boundary = floor((block.last + blocks(k + 1).first) / 2);
        lastRow = find(marks <= boundary, 1, 'last');
    else
        lastRow = numel(marks);
    end
    if isempty(lastRow) || lastRow < firstRow
        continue;
    end
    % Retain the original recording coordinates at the first and last
    % excerpt. Padding restores the unavailable filter transient at an edge.
    leftPadding = 0;
    rightPadding = 0;
    if k == 1
        leftPadding = block.first - 1;
    end
    if k == numel(blocks)
        rightPadding = numel(wavelets.ecg) - block.last;
    end
    offset = block.first - 1 - leftPadding;
    [~, coefficients] = waveletSupport(wavelets.filters, block, block.coefficients);
    if leftPadding > 0 || rightPadding > 0
        coefficients = [nan(leftPadding,5); coefficients; nan(rightPadding,5)];
    end
    rows = firstRow:lastRow;
    refined(rows) = refineQrs(marks(rows) - offset, coefficients, wavelets.fs, p) + offset;
    firstRow = lastRow + 1;
end
end


%% REFINEQRS
function refined = refineQrs(qrs, w, fs, p)
% REFINEQRS Locate the main QRS wavelet zero crossing near each supplied mark.
%
%   REFINED = REFINEQRS(QRS, W, FS, P) pairs opposite slopes on scale 3, follows
%   them to scales 2 and 1, and selects the first crossing on scale 1. If
%   a candidate fails, keep the supplied sample. W is aligned with QRS.

search = waveletSearch();
qrs = double(qrs(:));
numMarks = numel(qrs);
numSamples = size(w, 1);
refined = qrs;

halfWindow = round(p.refinement.halfWindow * fs);
crossingWindow = ceil(p.refinement.crossingWindow * fs);
searchRadius = ceil(p.refinement.linkHalfWindow * fs);

for k = 1:numMarks
    windowStart = max(1, qrs(k) - halfWindow);
    windowEnd = min(numSamples, qrs(k) + halfWindow);
    if windowEnd - windowStart < 2
        continue
    end
    % Pair the strongest scale-3 slope with a nearby slope of opposite sign.
    segment = w(windowStart:windowEnd, 3);
    peaks = search.modulusMaxima(segment, 2, 0, 0);
    peaks = peaks(~isnan(segment(peaks)));
    if numel(peaks) < 2
        continue
    end
    peaks = peaks + windowStart - 1;
    [~, peakIndex] = max(abs(w(peaks, 3)));
    mainPeak = peaks(peakIndex);
    mainSign = sign(w(mainPeak, 3));
    partners = peaks(sign(w(peaks, 3)) == -mainSign & abs(peaks - mainPeak) <= crossingWindow);
    if isempty(partners)
        continue
    end
    [~, partnerIndex] = max(abs(w(partners, 3)));
    pair = sort([mainPeak, partners(partnerIndex)]);

    % Follow both slopes to scale 1 and locate their zero crossing.
    scale1Peaks = zeros(1, 2);
    for j = 1:2
        polarity = sign(w(pair(j), 3));
        scale2Peak = follow(w, 2, pair(j), polarity, searchRadius);
        scale1Peaks(j) = follow(w, 1, scale2Peak, polarity, searchRadius);
    end
    if scale1Peaks(2) <= scale1Peaks(1)
        continue
    end
    crossing = search.zeroCrossing(w(scale1Peaks(1):min(scale1Peaks(1) + crossingWindow, numSamples), 1));
    if isempty(crossing) || isnan(w(scale1Peaks(1), 1))
        continue
    end
    refined(k) = crossing + scale1Peaks(1) - 1;
end
end


%% FOLLOW
function peak = follow(w, scale, center, polarity, searchRadius)
% FOLLOW Track a modulus maximum to the next finer wavelet scale.
%
%   PEAK = FOLLOW(W, SCALE, CENTER, POLARITY, SEARCHRADIUS) selects the strongest maximum
%   of the given POLARITY within SEARCHRADIUS of CENTER. Keep CENTER if absent.
search = waveletSearch();
windowStart = max(1, center - searchRadius);
windowEnd = min(size(w, 1), center + searchRadius);
segment = w(windowStart:windowEnd, scale);
peaks = search.modulusMaxima(segment, 2, 0, polarity);
peaks = peaks(~isnan(segment(peaks)));
if isempty(peaks)
    peak = center;
else
    [~, peakIndex] = max(abs(segment(peaks)));
    peak = peaks(peakIndex) + windowStart - 1;
end
end


%% DELINEATETWAVES
function position = delineateTWaves(recordSamples, blockQrs, position, w, referenceWavelets, beatRange, p, context)
% DELINEATETWAVES Delineate the T waves of one excerpt.
%
%   POSITION = DELINEATETWAVES(RECORDSAMPLES, BLOCKQRS, POSITION, W, REFERENCEWAVELETS, BEATRANGE, P, CONTEXT)
%   adds T peaks and boundaries in recording samples to POSITION.
%
%   For each beat (Martinez et al. 2004, sec. II-D, step 3):
%     1. Start after the latest of the delays from QRS and S and the QRS
%        offset. Scale the smoothed RR by windowEndFactor, using shortRrLimit
%        for short regular intervals. Reserve the smaller of marginBeforeNextQrs
%        and marginRrFraction times the next RR. Update the estimate only
%        for RR ratios strictly between minRrRatio and maxRrRatio.
%     2. Largest positive and negative modulus maxima of W(:,scale) in the
%        window. There is a T wave if one of them exceeds tDetectionFraction times
%        the RMS of W(:,scale) in the RR and the window is longer than
%        minTWindow; otherwise the same is tried at fallbackScale (delineateFallbackTWave).
%     3. Opposite maxima before/after the main one are significant if
%        larger than secondaryPeakFraction times it and closer than maxTPeakSeparation;
%        if both exist, the smaller is dropped unless larger than
%        secondaryPeakFraction * biphasicTFactor times the main one (biphasic T).
%     4. T peak (and T') at the zero crossings of W(:,crossingScale)
%        between the maxima for upright, inverted and biphasic waves.
%     5. T onset / end: waveBoundary on W(:,scale) from the first
%        / last maximum, within tBoundaryWindow, thresholds onsetFactor / offsetFactor; the
%        end is limited to the window.
%
%   Inputs as locateQrsWaves; uses position.qrs, S and QRSoff of the
%   beats. Outputs Ton, T, Tprima and Toff in record samples.
%
%   Uses the twavef and t5 wavelet morphology rules.
search = waveletSearch();
fs = context.fs;

% Window limits, amplitude thresholds and scales for the T-wave search.
onsetFactor = p.t.onsetFactor;
offsetFactor = p.t.offsetFactor;
tDetectionFraction = p.t.detectionFraction;
secondaryPeakFraction = p.t.secondaryPeakFraction;
minRrRatio = p.t.minRrRatio;
maxRrRatio = p.t.maxRrRatio;
rrSmoothingFactor = p.t.rrSmoothingFactor;
tMarginBeforeNextQrs = p.t.marginBeforeNextQrs;
tWindowEndFactor = p.t.windowEndFactor;
scale = context.primaryScale;
fallbackScale = context.fallbackScale;
crossingScale = context.crossingScale;
minTWindow = p.t.minWindow;   % sec
maxTPeakSeparation = p.t.maxPeakSeparation;   % sec
biphasicTFactor = p.t.biphasicFactor;
tBoundaryWindow = p.t.boundaryWindow;

% Seed the RR estimate from this excerpt or the previous detected beats.
if length(blockQrs) > 1
    previousRr = blockQrs(2) - blockQrs(1);
else
    detectedBeats = find(position.qrs ~= 0);
    if length(detectedBeats) > 1
        previousRr = diff(position.qrs(detectedBeats(end - 1):detectedBeats(end)));
    else
        previousRr = p.t.isolatedRr * fs;
    end
end

% Use the minimum RR when the initial estimate is outside the accepted range.
if previousRr < p.t.minInitialRr * fs || previousRr > p.t.maxInitialRr * fs
    previousRr = p.t.minInitialRr * fs;
end

T = []; tPrime = []; onsetSlope = []; offsetSlope = []; Ton = []; Toff = [];

for i = 1:length(blockQrs)
    % Adapt the T-wave window to the recent RR interval and nearby QRS marks.
    if (i > 1)
        if (maxRrRatio * previousRr > (blockQrs(i) - blockQrs(i - 1))) ...
            && (blockQrs(i) - blockQrs(i - 1) > minRrRatio * previousRr)
            smoothedRr = (1 - rrSmoothingFactor) * previousRr + rrSmoothingFactor * (blockQrs(i) - blockQrs(i - 1));
        else
            smoothedRr = previousRr;
        end
    else   % Only for the first in each segment of the ECG
        smoothedRr = previousRr;
    end
    previousRr = smoothedRr;
    startOffset = round(p.t.minDelayAfterQrs * fs);

    if ~isempty(position.S(i + beatRange(1) - 1))
        startOffset = ...
            max(startOffset, position.S(i + beatRange(1) - 1) - recordSamples(1) + 1 - blockQrs(i) + round(p.t.minDelayAfterS * fs));
    end

    if smoothedRr <= p.t.shortRrLimit * fs && i ~= length(blockQrs) ...
        && (maxRrRatio * previousRr > (blockQrs(i + 1) - blockQrs(i))) && (blockQrs(i + 1) - blockQrs(i) > minRrRatio * previousRr)
        endOffset = round(tWindowEndFactor * p.t.shortRrLimit * fs);
    else
        endOffset = round(smoothedRr * tWindowEndFactor);
    end

    if i ~= length(blockQrs)
        endOffset = min(endOffset, blockQrs(i + 1) - blockQrs(i) ...
            - min(round((blockQrs(i + 1) - blockQrs(i)) * p.t.marginRrFraction), round(tMarginBeforeNextQrs * fs)));
    elseif i ~= 1
        endOffset = min(endOffset, blockQrs(i) - blockQrs(i - 1) - round(tMarginBeforeNextQrs * fs));
    elseif length(detectedBeats) > 1
        endOffset = ...
            min(endOffset, diff(position.qrs(detectedBeats(end - 1):detectedBeats(end))) - round(tMarginBeforeNextQrs * fs));
    end

    % The T-wave window starts after QRS offset when it is available.
    if isempty(position.QRSoff(i + beatRange(1) - 1))   % Should never happen, but...
        windowStart = min(startOffset + blockQrs(i), length(w));
    else
        windowStart = ...
            min(max(startOffset + blockQrs(i), position.QRSoff(i + beatRange(1) - 1) - recordSamples(1) + 1 + 1), length(w));
    end

    windowEnd = max(1, min(endOffset + blockQrs(i), length(w)));

    % Positive maxima and negative minima in the window
    [maxPos, minPos, maxMagnitude, minMagnitude] = windowExtrema(w, windowStart, windowEnd, scale);

    if i < length(blockQrs)
        referenceAmplitude = sqrt(mean(referenceWavelets(blockQrs(i):blockQrs(i + 1), scale).^2));
    else
        referenceAmplitude = sqrt(mean(referenceWavelets(blockQrs(i):end, scale).^2));
    end

    hasTWave = ...
        ((maxMagnitude > tDetectionFraction * referenceAmplitude)|(minMagnitude > tDetectionFraction * referenceAmplitude));
    if isempty(hasTWave)
        hasTWave = 0;
    end

    if windowEnd - windowStart < (minTWindow * fs) || isnan(hasTWave)   % window shorter than minTWindow: no T wave
        hasTWave = 0;
    end

    % The order of the significant slopes determines T polarity and any second peak.
    if hasTWave
        if maxMagnitude >= minMagnitude
            % Find the nearest minimum on each side of the dominant maximum.
            minBefore = max(search.modulusMaxima(w(windowStart + 1:maxPos - 1, scale), 2, 0, -1));
            minBefore = windowStart + minBefore;
            if isempty(minBefore) && (maxPos ~= windowStart) && (w(windowStart, scale) < 0)
                minBefore = windowStart;   % If no local minimum before the maximum, take the first sample
            end
            minAfter = min(search.modulusMaxima(w(maxPos + 1:windowEnd, scale), 2, 0, -1));
            minAfter = maxPos + minAfter;
            if isempty(minAfter) && (maxPos ~= windowEnd) && (w(windowEnd, scale) < 0)
                minAfter = windowEnd;   % If no local minimum after the maximum, take the last sample
            end

            minBeforeMag = abs(w(minBefore, scale));
            minAfterMag = abs(w(minAfter, scale));

            if (minBeforeMag < secondaryPeakFraction * maxMagnitude)
                minBeforeMag = [];

            elseif (maxPos - minBefore > maxTPeakSeparation * fs)   % or if ther are more than maxTPeakSeparation sec to maxPos
                minBeforeMag = [];
            end
            if (minAfterMag < secondaryPeakFraction * maxMagnitude)
                minAfterMag = [];
            elseif (minAfter - maxPos > maxTPeakSeparation * fs)
                minAfterMag = [];
            end

            % Require stronger evidence for a second T peak than for a single peak.
            if ~isempty(minBeforeMag) && ~isempty(minAfterMag) && ~isnan(minBeforeMag) && ~isnan(minAfterMag)
                if (minBeforeMag >= minAfterMag) ...
                    && (minAfterMag < secondaryPeakFraction * maxMagnitude * biphasicTFactor)
                    minAfterMag = [];
                elseif (minAfterMag > minBeforeMag) ...
                    && (minBeforeMag < secondaryPeakFraction * maxMagnitude * biphasicTFactor)
                    minBeforeMag = [];
                end
            end

            % Each significant pair of opposite slopes can define one T peak.
            if isempty(minBeforeMag)
                if isempty(minAfterMag)
                    % only upwards T wave
                    if maxPos - minBefore > 2
                        crossing = search.zeroCrossing(flipud(w(minBefore:maxPos, crossingScale)));
                        T = maxPos - crossing + 1;
                        offsetSlope = maxPos;
                    elseif isempty(minBefore)
                        T = search.adjacentExtremum('before', w(windowStart:maxPos, scale), maxPos);
                        if ~isempty(T)
                            offsetSlope = maxPos;
                        else
                            offsetSlope = [];
                        end
                    end
                else
                    % normal T wave
                    if minAfter - maxPos > 2
                        crossing = search.zeroCrossing(w(maxPos:minAfter, crossingScale));
                        if isempty(crossing)
                            crossing = search.zeroCrossing(w(maxPos:minAfter, scale));
                        end
                        T = maxPos + crossing - 1;
                        onsetSlope = maxPos;   % For determining onset and offset
                        offsetSlope = minAfter;
                    end
                end
            else
                if isempty(minAfterMag)
                    % inverted T wave
                    if maxPos - minBefore > 2
                        crossing = search.zeroCrossing(w(minBefore:maxPos, crossingScale));
                        if isempty(crossing)
                            crossing = search.zeroCrossing(w(minBefore:maxPos, scale));
                        end
                        T = minBefore + crossing - 1;
                        onsetSlope = minBefore;
                        offsetSlope = maxPos;
                    end
                else
                    % biphasic neg-blockMarks T wave
                    if maxPos - minBefore > 2
                        crossing = search.zeroCrossing(flipud(w(minBefore:maxPos, crossingScale)));
                        if isempty(crossing)
                            crossing = search.zeroCrossing(flipud(w(minBefore:maxPos, scale)));

                        end
                        T = maxPos - crossing + 1;
                        onsetSlope = minBefore;
                    end
                    if minAfter - maxPos > 2
                        crossing = search.zeroCrossing(flipud(w(maxPos:minAfter, crossingScale)));
                        if isempty(crossing)
                            crossing = search.zeroCrossing(flipud(w(maxPos:minAfter, scale)));
                        end
                        tPrime = minAfter - crossing + 1;
                        offsetSlope = minAfter;
                    end
                end
            end
        else
            % Search two maxima, one before and one after the minimum
            maxBefore = max(search.modulusMaxima(w(windowStart + 1:minPos - 1, scale), 2, 0, 1));
            maxBefore = windowStart + maxBefore;
            if isempty(maxBefore) && (minPos ~= windowStart) && (w(windowStart, scale) > 0)
                maxBefore = windowStart;
            end
            maxAfter = min(search.modulusMaxima(w(minPos + 1:windowEnd, scale), 2, 0, 1));
            maxAfter = minPos + maxAfter;
            if isempty(maxAfter) && (minPos ~= windowEnd) && (w(windowEnd, scale) > 0)
                maxAfter = windowEnd;
            end
            maxBeforeMag = abs(w(maxBefore, scale));
            maxAfterMag = abs(w(maxAfter, scale));
            if (maxBeforeMag < secondaryPeakFraction * minMagnitude)
                maxBeforeMag = [];
            elseif (minPos - maxBefore > maxTPeakSeparation * fs)
                maxBeforeMag = [];
            end
            if (maxAfterMag < secondaryPeakFraction * minMagnitude)
                maxAfterMag = [];
            elseif (maxAfter - minPos > maxTPeakSeparation * fs)
                maxAfterMag = [];
            end

            % Require stronger evidence for a second T peak than for a single peak.
            if ~isempty(maxBeforeMag) && ~isempty(maxAfterMag) && ~isnan(maxBeforeMag) && ~isnan(maxAfterMag)
                if (maxBeforeMag >= maxAfterMag) ...
                    && (maxAfterMag < secondaryPeakFraction * minMagnitude * biphasicTFactor)
                    maxAfterMag = [];
                elseif (maxAfterMag > maxBeforeMag) ...
                    && (maxBeforeMag < secondaryPeakFraction * minMagnitude * biphasicTFactor)
                    maxBeforeMag = [];
                end
            end
            % Each significant pair of opposite slopes can define one T peak.
            if isempty(maxBeforeMag)
                if isempty(maxAfterMag)
                    % only downwards T wave
                    if minPos - maxBefore > 2
                        crossing = search.zeroCrossing(flipud(w(maxBefore:minPos, crossingScale)));
                        if isempty(crossing)
                            crossing = search.zeroCrossing(flipud(w(maxBefore:minPos, scale)));
                        end
                        T = minPos - crossing + 1;
                        offsetSlope = minPos;
                    elseif isempty(maxBefore)
                        T = search.adjacentExtremum('before', w(windowStart:minPos, scale), minPos);
                        if ~isempty(T)
                            offsetSlope = minPos;
                        else
                            offsetSlope = [];
                        end
                    end
                else
                    % inverted T wave
                    if maxAfter - minPos > 2
                        crossing = search.zeroCrossing(w(minPos:maxAfter, crossingScale));
                        if isempty(crossing)
                            crossing = search.zeroCrossing(w(minPos:maxAfter, scale));
                        end
                        T = minPos + crossing - 1;
                        onsetSlope = minPos;   % For calculating onset and offset
                        offsetSlope = maxAfter;
                    end
                end
            else
                if isempty(maxAfterMag)
                    % normal T wave
                    if minPos - maxBefore > 2
                        crossing = search.zeroCrossing(w(maxBefore:minPos, crossingScale));
                        if isempty(crossing)
                            crossing = search.zeroCrossing(w(maxBefore:minPos, scale));
                        end
                        T = maxBefore + crossing - 1;
                        onsetSlope = maxBefore;
                        offsetSlope = minPos;
                    end
                else
                    % biphasic blockMarks-neg T wave
                    if minPos - maxBefore > 2
                        crossing = search.zeroCrossing(flipud(w(maxBefore:minPos, crossingScale)));
                        if isempty(crossing)
                            crossing = search.zeroCrossing(flipud(w(maxBefore:minPos, scale)));
                        end
                        T = minPos - crossing + 1;
                        onsetSlope = maxBefore;
                    end
                    if maxAfter - minPos > 2
                        crossing = search.zeroCrossing(flipud(w(minPos:maxAfter, crossingScale)));
                        if isempty(crossing)
                            crossing = search.zeroCrossing(flipud(w(minPos:maxAfter, scale)));
                        end
                        tPrime = maxAfter - crossing + 1;
                        offsetSlope = maxAfter;
                    end
                end
            end
        end

        % Trace the outer slopes to the T-wave onset and offset.

        if ~isempty(onsetSlope)
            windowSamples = max(windowStart, onsetSlope - tBoundaryWindow * fs):onsetSlope;
            Ton = search.waveBoundary('onset', onsetSlope, w(round(windowSamples), scale), ...
                onsetFactor, context.waveletSupport(:, scale));
        end
        if ~isempty(offsetSlope)
            windowSamples = offsetSlope:min(size(w, 1), offsetSlope + tBoundaryWindow * fs);
            Toff = search.waveBoundary('offset', offsetSlope, w(windowSamples, scale), ...
                offsetFactor, context.waveletSupport(:, scale));
            if (Toff > windowEnd)
                Toff = windowEnd;
            end
        end
    else
        % Retry the same window and amplitude criterion at the fallback scale.

        [maxPos, minPos, ...
            maxMagnitude, minMagnitude] = windowExtrema(w, windowStart, windowEnd, fallbackScale);
        if i < length(blockQrs)
            referenceAmplitude = sqrt(mean(referenceWavelets(blockQrs(i):blockQrs(i + 1), fallbackScale).^2));
        else
            referenceAmplitude = sqrt(mean(referenceWavelets(blockQrs(i):end, fallbackScale).^2));
        end
        hasFallbackTWave = ...
            ((maxMagnitude > tDetectionFraction * referenceAmplitude)|(minMagnitude > tDetectionFraction * referenceAmplitude));

        if windowEnd - windowStart < (minTWindow * fs)   % window shorter than minTWindow: no T wave
            hasFallbackTWave = 0;
        end
        if hasFallbackTWave
            [T, tPrime, ~, ~, Ton, Toff] = delineateFallbackTWave( ...
                w, windowStart, windowEnd, maxPos, minPos, maxMagnitude, minMagnitude, p, context);
        end
    end

    % Store missing landmarks as NaN before processing the next beat.
    if isempty(Ton), Ton = NaN; end
    if isempty(Toff), Toff = NaN;  end
    if isempty(T), T = NaN; end
    if isempty(tPrime), tPrime = NaN; end
    blockMarks.Ton(i) = Ton;
    blockMarks.Toff(i) = Toff;
    blockMarks.T(i) = T;
    blockMarks.Tprima(i) = tPrime;
    T = []; tPrime = []; onsetSlope = []; offsetSlope = []; Ton = []; Toff = [];

end
position.Ton(beatRange(1):beatRange(2)) = blockMarks.Ton + recordSamples(1) - 1;
position.Toff(beatRange(1):beatRange(2)) = blockMarks.Toff + recordSamples(1) - 1;
position.T(beatRange(1):beatRange(2)) = blockMarks.T + recordSamples(1) - 1;
position.Tprima(beatRange(1):beatRange(2)) = blockMarks.Tprima + recordSamples(1) - 1;
end


%% DELINEATEFALLBACKTWAVE
function [T, tPrime, onsetSlope, offsetSlope, Ton, Toff] = delineateFallbackTWave( ...
    w, windowStart, windowEnd, maxPos, minPos, maxMagnitude, minMagnitude, p, context)
% DELINEATEFALLBACKTWAVE Locate T peaks and boundaries at the fallback scale.
%
%   DELINEATEFALLBACKTWAVE(W, WINDOWSTART, WINDOWEND, MAXPOS, MINPOS, MAXMAGNITUDE, MINMAGNITUDE, P, CONTEXT)
%   returns the T peaks, boundary slopes and limits. Look for
%   zero crossings at crossingScale and retry at fallbackCrossingScale.
%   The fallback search differs from the main search in the
%   handling of the second peak in a negative-positive T wave
%   and the offset slope of a downward-only wave.
    search = waveletSearch();
    fs = context.fs;
    fallbackScale = context.fallbackScale;
    crossingScale = context.crossingScale;
    fallbackCrossingScale = context.fallbackCrossingScale;
    secondaryPeakFraction = p.t.secondaryPeakFraction;
    maxTPeakSeparation = p.t.maxPeakSeparation;
    biphasicTFactor = p.t.biphasicFactor;
    tBoundaryWindow = p.t.boundaryWindow;
    onsetFactor = p.t.onsetFactor;
    offsetFactor = p.t.offsetFactor;
    T = []; tPrime = []; onsetSlope = []; offsetSlope = []; Ton = []; Toff = [];

    if maxMagnitude >= minMagnitude
        % Find the nearest minimum on each side of the dominant maximum.
        minBefore = max(search.modulusMaxima(w(windowStart + 1:maxPos - 1, fallbackScale), 2, 0, -1));
        minBefore = windowStart + minBefore;
        if isempty(minBefore) && (maxPos ~= windowStart) && (w(windowStart, fallbackScale) < 0)
            minBefore = windowStart;   % If no local minimum before the maximum, take the first sample
        end
        minAfter = min(search.modulusMaxima(w(maxPos + 1:windowEnd, fallbackScale), 2, 0, -1));
        minAfter = maxPos + minAfter;
        if isempty(minAfter) && (maxPos ~= windowEnd) && (w(windowEnd, fallbackScale) < 0)
            minAfter = windowEnd;   % If no local minimum after the maximum, take the last sample
        end

        minBeforeMag = abs(w(minBefore, fallbackScale));
        minAfterMag = abs(w(minAfter, fallbackScale));

        if (minBeforeMag < secondaryPeakFraction * maxMagnitude)
            minBeforeMag = [];
        elseif (maxPos - minBefore > maxTPeakSeparation * fs)
            minBeforeMag = [];
        end
        if (minAfterMag < secondaryPeakFraction * maxMagnitude)
            minAfterMag = [];
        elseif (minAfter - maxPos > maxTPeakSeparation * fs)
            minAfterMag = [];
        end

        % Require stronger evidence for a second T peak than for a single peak.
        if ~isempty(minBeforeMag) && ~isempty(minAfterMag) && ~isnan(minBeforeMag) && ~isnan(minAfterMag)
            if (minBeforeMag >= minAfterMag) ...
                && (minAfterMag < secondaryPeakFraction * maxMagnitude * biphasicTFactor)
                minAfterMag = [];
            elseif (minAfterMag > minBeforeMag) ...
                && (minBeforeMag < secondaryPeakFraction * maxMagnitude * biphasicTFactor)
                minBeforeMag = [];
            end
        end

        % Each significant pair of opposite slopes can define one T peak.
        if isempty(minBeforeMag)
            if isempty(minAfterMag)
                % only upwards T wave
                if maxPos - minBefore > 2
                    crossing = search.zeroCrossing(flipud(w(minBefore:maxPos, crossingScale)));
                    if isempty(crossing)
                        crossing = search.zeroCrossing(flipud(w(minBefore:maxPos, fallbackScale)));
                    end
                    T = maxPos - crossing + 1;
                    offsetSlope = maxPos;
                elseif isempty(minBefore)
                    T = search.adjacentExtremum('before', w(windowStart:maxPos, fallbackScale), maxPos);
                    if ~isempty(T)
                        offsetSlope = maxPos;
                    else
                        offsetSlope = [];
                    end
                end
            else
                % normal T wave
                if minAfter - maxPos > 2
                    crossing = search.zeroCrossing(w(maxPos:minAfter, crossingScale));
                    if isempty(crossing)
                        crossing = search.zeroCrossing(w(maxPos:minAfter, fallbackCrossingScale));
                    end
                    T = maxPos + crossing - 1;
                    onsetSlope = maxPos;   % For determining onset and offset
                    offsetSlope = minAfter;
                end
            end
        else
            if isempty(minAfterMag)
                % inverted T wave
                if maxPos - minBefore > 2
                    crossing = search.zeroCrossing(w(minBefore:maxPos, crossingScale));
                    if isempty(crossing)
                        crossing = search.zeroCrossing(w(minBefore:maxPos, fallbackCrossingScale));
                    end
                    T = minBefore + crossing - 1;
                    onsetSlope = minBefore;
                    offsetSlope = maxPos;
                end
            else
                % biphasic neg-blockMarks T wave
                if maxPos - minBefore > 2
                    crossing = search.zeroCrossing(flipud(w(minBefore:maxPos, crossingScale)));
                    if isempty(crossing)
                        crossing = search.zeroCrossing(flipud(w(minBefore:maxPos, fallbackCrossingScale)));
                    end
                    T = maxPos - crossing + 1;
                    onsetSlope = minBefore;
                end
                if minAfter - maxPos > 2
                    crossing = search.zeroCrossing(flipud(w(maxPos:minAfter, crossingScale)));
                    if isempty(crossing)
                        crossing = search.zeroCrossing(flipud(w(minBefore:maxPos, fallbackCrossingScale)));
                    end
                    tPrime = maxPos + crossing - 1;
                    offsetSlope = minAfter;
                end
            end
        end
    else
        % Search two maxima, one before and one after the minimum
        maxBefore = max(search.modulusMaxima(w(windowStart + 1:minPos - 1, fallbackScale), 2, 0, 1));
        maxBefore = windowStart + maxBefore;
        if isempty(maxBefore) && (minPos ~= windowStart) && (w(windowStart, fallbackScale) > 0)
            maxBefore = windowStart;
        end
        maxAfter = min(search.modulusMaxima(w(minPos + 1:windowEnd, fallbackScale), 2, 0, 1));
        maxAfter = minPos + maxAfter;
        if isempty(maxAfter) && (minPos ~= windowEnd) && (w(windowEnd, fallbackScale) > 0)
            maxAfter = windowEnd;
        end
        maxBeforeMag = abs(w(maxBefore, fallbackScale));
        maxAfterMag = abs(w(maxAfter, fallbackScale));
        if (maxBeforeMag < secondaryPeakFraction * minMagnitude)
            maxBeforeMag = [];
        elseif (minPos - maxBefore > maxTPeakSeparation * fs)
            maxBeforeMag = [];
        end
        if (maxAfterMag < secondaryPeakFraction * minMagnitude)
            maxAfterMag = [];
        elseif (maxAfter - minPos > maxTPeakSeparation * fs)
            maxAfterMag = [];
        end

        % Require stronger evidence for a second T peak than for a single peak.
        if ~isempty(maxBeforeMag) && ~isempty(maxAfterMag) && ~isnan(maxBeforeMag) && ~isnan(maxAfterMag)
            if (maxBeforeMag >= maxAfterMag) ...
                && (maxAfterMag < secondaryPeakFraction * minMagnitude * biphasicTFactor)
                maxAfterMag = [];
            elseif (maxAfterMag > maxBeforeMag) ...
                && (maxBeforeMag < secondaryPeakFraction * minMagnitude * biphasicTFactor)
                maxBeforeMag = [];
            end
        end
        % Each significant pair of opposite slopes can define one T peak.
        if isempty(maxBeforeMag)
            if isempty(maxAfterMag)
                % only downwards T wave
                if minPos - maxBefore > 2
                    crossing = search.zeroCrossing(flipud(w(maxBefore:minPos, crossingScale)));
                    if isempty(crossing)
                        crossing = search.zeroCrossing(flipud(w(maxBefore:minPos, fallbackCrossingScale)));
                    end
                    T = minPos - crossing + 1;
                    offsetSlope = minPos;
                elseif isempty(maxBefore)
                    T = search.adjacentExtremum('before', w(windowStart:minPos, fallbackScale), minPos);
                    if ~isempty(T)
                        offsetSlope = maxPos;
                    else
                        offsetSlope = [];
                    end
                end
            else
                % inverted T wave
                if maxAfter - minPos > 2
                    crossing = search.zeroCrossing(w(minPos:maxAfter, crossingScale));
                    if isempty(crossing)
                        crossing = search.zeroCrossing(w(minPos:maxAfter, fallbackCrossingScale));
                    end
                    T = minPos + crossing - 1;
                    onsetSlope = minPos;   % For calculating onset and offset
                    offsetSlope = maxAfter;
                end
            end
        else
            if isempty(maxAfterMag)
                % normal T wave
                if minPos - maxBefore > 2
                    crossing = search.zeroCrossing(w(maxBefore:minPos, crossingScale));
                    if isempty(crossing)
                        crossing = search.zeroCrossing(w(maxBefore:minPos, fallbackCrossingScale));
                    end
                    T = maxBefore + crossing - 1;
                    onsetSlope = maxBefore;
                    offsetSlope = minPos;
                end
            else
                % biphasic blockMarks-neg T wave
                if minPos - maxBefore > 2
                    crossing = search.zeroCrossing(flipud(w(maxBefore:minPos, crossingScale)));
                    if isempty(crossing)
                        crossing = search.zeroCrossing(flipud(w(maxBefore:minPos, fallbackCrossingScale)));
                    end
                    T = minPos - crossing + 1;
                    onsetSlope = maxBefore;
                end
                if maxAfter - minPos > 2
                    crossing = search.zeroCrossing(flipud(w(minPos:maxAfter, crossingScale)));
                    if isempty(crossing)

                        crossing = search.zeroCrossing(flipud(w(minPos:maxAfter, fallbackCrossingScale)));
                    end
                    tPrime = minPos + crossing - 1;
                    offsetSlope = maxAfter;
                end
            end
        end
    end

    % T wave onset and end
    if ~isempty(onsetSlope)
        windowSamples = max(windowStart, onsetSlope - tBoundaryWindow * fs):onsetSlope;
        Ton = search.waveBoundary('onset', onsetSlope, w(round(windowSamples), fallbackScale), ...
            onsetFactor, context.waveletSupport(:, fallbackScale));
    end

    if ~isempty(offsetSlope)
        windowSamples = offsetSlope:min(size(w, 1), offsetSlope + tBoundaryWindow * fs);
        Toff = search.waveBoundary('offset', offsetSlope, w(windowSamples, fallbackScale), ...
            offsetFactor, context.waveletSupport(:, fallbackScale));
        if (Toff > windowEnd)
            Toff = windowEnd;
        end
    end
end


%% DELINEATEPWAVES
function position = ...
    delineatePWaves(recordSamples, blockQrs, position, w, referenceWavelets, beatRange, lastAnnotation, p, context)
% DELINEATEPWAVES Delineate the P waves of one excerpt.
%
%   POSITION = DELINEATEPWAVES(RECORDSAMPLES, BLOCKQRS, POSITION, W, REFERENCEWAVELETS, BEATRANGE,
%   LASTANNOTATION, P, CONTEXT) adds P peaks and boundaries in recording samples.
%
%   For each beat (Martinez et al. 2004, sec. II-D, step 4, R. Almeida):
%     1. Search window before the QRS onset (or before qrs minus
%        marginBeforeQrs if there is no onset): from windowLookback before it
%        (but not before the T end, T peak, QRS end or qrs of the previous
%        beat, nor before the last annotation of the previous excerpt) to
%        marginBeforeQrs before it. No P wave if the window is shorter than
%        minWindow.
%     2. Largest positive and negative modulus maxima of W(:,4) in the
%        window (findPWavePeaks). There is a P wave if they are closer than
%        the configured slope separation and both exceed the amplitude threshold for the previous RR
%        (see findPWavePeaks). Otherwise the same test is applied at scale 5.
%     3. A third extreme on the other side larger than secondaryPeakFraction times the
%        main one makes the wave biphasic. Locate P and any second peak
%        at the zero crossings between the extrema.
%     4. P onset / end: waveBoundary on the same scale from the
%        first / last extreme, within boundaryWindow, thresholds onsetFactor / offsetFactor
%        (the end is limited to the window). If the onset or the end is not
%        found, the P wave is discarded.
%
%   Inputs as locateQrsWaves, plus lastAnnotation (last annotation of the
%   previous excerpt, record sample). Outputs Pon, P, Pprima and Poff
%   in record samples.
search = waveletSearch();
fs = context.fs;

P = [];  onsetSlope = []; offsetSlope = []; Pon = []; Poff = [];
pPrime = [];

% Detection and boundary thresholds for the P wave.

pSettings = p.p;
secondaryPeakFraction = pSettings.secondaryPeakFraction;
onsetFactor = pSettings.onsetFactor;
offsetFactor = pSettings.offsetFactor;

if ~isempty(beatRange)
    for i = 1:numel(blockQrs)
        maxBefore = [];
        minBefore = [];
        minAfter = [];
        maxAfter = [];
        % Anchor the P-wave window to QRS onset, using the QRS mark as fallback.

        if ~isnan(position.QRSon(i + beatRange(1) - 1)) ...
            && (position.QRSon(i + beatRange(1) - 1) - recordSamples(1) + 1) < blockQrs(i)
            qrsOnset = position.QRSon(i + beatRange(1) - 1) - recordSamples(1) + 1;
        else
            qrsOnset = blockQrs(i) - pSettings.marginBeforeQrs * fs;
        end

        startOffset = round(pSettings.windowLookback * fs);
        if (i - 1 + beatRange(1) - 1) > 1
            if ~isnan(position.Toff(i - 1 + beatRange(1) - 1))
                startOffset = ...
                    min(startOffset, qrsOnset-(position.Toff(i - 1 + beatRange(1) - 1) - recordSamples(1) + 1));
            elseif ~isnan(position.T(i - 1 + beatRange(1) - 1))
                startOffset = ...
                    min(startOffset, qrsOnset-(position.T(i - 1 + beatRange(1) - 1) - recordSamples(1) + 1));
            elseif ~isnan(position.QRSoff(i - 1 + beatRange(1) - 1))
                startOffset = ...
                    min(startOffset, qrsOnset-(position.QRSoff(i - 1 + beatRange(1) - 1) - recordSamples(1) + 1));
            else
                startOffset = ...
                    min(startOffset, round(qrsOnset-(position.qrs(i - 1 + beatRange(1) - 1) - recordSamples(1) + 1)));
            end
        end
        endOffset = round(pSettings.marginBeforeQrs * fs);
        lastAnnotation = lastAnnotation - recordSamples(1) + 1;
        % In the overlap, start after the previous excerpt's last annotation.
        if (i == 1 && lastAnnotation >= 1)
            windowStart = round(max([1 qrsOnset-startOffset+1 lastAnnotation+1]));
        else
            windowStart = round(max(1, qrsOnset - startOffset + 1));
        end
        windowEnd = round(max(1, qrsOnset - endOffset + 1));
        % Search scale 4 first, then scale 5 if its extrema do not qualify.
        if windowEnd - windowStart >= pSettings.minWindow * fs
            scale = 4;
            [hasPWave, maxPos, minPos, maxMagnitude, minMagnitude] = findPWavePeaks( ...
                w, referenceWavelets, windowStart, windowEnd, scale, beatRange, blockQrs, i, pSettings, fs);
            if ~hasPWave
                scale = 5;
                [hasPWave, maxPos, minPos, maxMagnitude, minMagnitude] = findPWavePeaks( ...
                    w, referenceWavelets, windowStart, windowEnd, scale, beatRange, blockQrs, i, pSettings, fs);
            end
        else
            hasPWave = 0;
        end
        % Use slope polarity and zero crossings to locate one or two P peaks.
        if hasPWave
            % Look for a significant third extremum in biphasic P waves.
            if maxMagnitude > minMagnitude
                if maxPos < minPos
                    minBefore = ...
                        windowStart + search.modulusMaxima(w(windowStart + 1:maxPos, scale), 2, 0, -1);
                    [minBeforeValue, peakIndex] = min(w(minBefore, scale));
                    minBefore = minBefore(peakIndex);
                    if abs(minBeforeValue) < secondaryPeakFraction * maxMagnitude
                        minBefore = [];
                    end
                else
                    minAfter = maxPos + search.modulusMaxima(w(maxPos + 1:windowEnd, scale), 2, 0, -1);
                    [minAfterValue, peakIndex] = min(w(minAfter, scale));
                    minAfter = minAfter(peakIndex);
                    if abs(minAfterValue) < secondaryPeakFraction * maxMagnitude
                        minAfter = [];
                    end
                end
            else
                if minPos < maxPos
                    maxBefore = windowStart + search.modulusMaxima(w(windowStart + 1:minPos, scale), 2, 0, 1);
                    [maxBeforeValue, peakIndex] = max(w(maxBefore, scale));
                    maxBefore = maxBefore(peakIndex);
                    if abs(maxBeforeValue) < secondaryPeakFraction * minMagnitude
                        maxBefore = [];
                    end
                else
                    maxAfter = minPos + search.modulusMaxima(w(minPos + 1:windowEnd, scale), 2, 0, 1);
                    [maxAfterValue, peakIndex] = max(w(maxAfter, scale));
                    maxAfter = maxAfter(peakIndex);
                    if abs(maxAfterValue) < secondaryPeakFraction * minMagnitude
                        maxAfter = [];
                    end
                end
            end
            if isempty(maxBefore) && isempty(minBefore) && isempty(maxAfter) && isempty(minAfter)
                if maxPos < minPos   % normal P wave
                    if minPos - maxPos > 2
                        crossing = search.zeroCrossing(w(maxPos:minPos, scale));
                        P = maxPos + crossing - 1;
                        onsetSlope = maxPos;
                        offsetSlope = minPos;
                    end
                else   % inverted P wave
                    if maxPos - minPos > 2
                        crossing = search.zeroCrossing(w(minPos:maxPos, scale));
                        P = minPos + crossing - 1;
                        onsetSlope = minPos;
                        offsetSlope = maxPos;
                    end
                end
            elseif ~isempty(maxBefore) || ~isempty(maxAfter)   % positive-negative P wave
                [slopePositions] = sort([minPos maxPos maxBefore maxAfter]);
                if slopePositions(2) - slopePositions(1) > 2
                    crossing = search.zeroCrossing(w(slopePositions(1):slopePositions(2), scale));
                    P = slopePositions(1) + crossing - 1;
                    onsetSlope = slopePositions(1);
                end
                if slopePositions(3) - slopePositions(2) > 2
                    crossing = search.zeroCrossing(w(slopePositions(2):slopePositions(3), scale));
                    pPrime = slopePositions(2) + crossing - 1;
                    offsetSlope = slopePositions(3);
                end
            elseif ~isempty(minBefore) || ~isempty(minAfter)   % negative-positive P wave
                [slopePositions] = sort([minPos maxPos minBefore minAfter]);
                if slopePositions(2) - slopePositions(1) > 2
                    crossing = search.zeroCrossing(w(slopePositions(1):slopePositions(2), scale));
                    P = slopePositions(1) + crossing - 1;
                    onsetSlope = slopePositions(1);
                end
                if slopePositions(3) - slopePositions(2) > 2
                    crossing = search.zeroCrossing(w(slopePositions(2):slopePositions(3), scale));
                    pPrime = slopePositions(2) + crossing - 1;
                    offsetSlope = slopePositions(3);
                end
            end
            % P wave onset and offset detection
            if ~isempty(onsetSlope)
                windowSamples = max(windowStart, onsetSlope - pSettings.boundaryWindow * fs):onsetSlope;
                Pon = search.waveBoundary('onset', onsetSlope, w(round(windowSamples), scale), ...
                    onsetFactor, context.waveletSupport(:, scale));
            end
            if ~isempty(offsetSlope)
                windowSamples = offsetSlope:min(offsetSlope + pSettings.boundaryWindow * fs, windowEnd);
                Poff = search.waveBoundary('offset', offsetSlope, w(windowSamples, scale), ...
                    offsetFactor, context.waveletSupport(:, scale));
            end
            if isempty(P) || isempty(Pon) || isempty(Poff)
                Pon = []; Poff = []; P = [];   % A P wave needs its peak and both boundaries.
            end
            maxPos = []; minPos = [];
        else
            maxPos = []; minPos = [];
        end
        % Store missing landmarks as NaN before processing the next beat.
        if isempty(Pon), Pon = NaN; end
        if isempty(Poff), Poff = NaN; end
        if isempty(P), P = NaN; scale = NaN; end
        if isempty(pPrime), pPrime = NaN; end
        blockMarks.Pon(i) = Pon;
        blockMarks.Poff(i) = Poff;
        blockMarks.P(i) = P;
        blockMarks.Pprima(i) = pPrime;
        P = [];  onsetSlope = []; offsetSlope = []; Pon = []; Poff = [];
        pPrime = [];
    end

    if exist('blockMarks', 'var')
        position.Pon(beatRange(1):beatRange(2)) = blockMarks.Pon + recordSamples(1) - 1;
        position.Poff(beatRange(1):beatRange(2)) = blockMarks.Poff + recordSamples(1) - 1;
        position.P(beatRange(1):beatRange(2)) = blockMarks.P + recordSamples(1) - 1;
        position.Pprima(beatRange(1):beatRange(2)) = blockMarks.Pprima + recordSamples(1) - 1;
    elseif ~isempty(beatRange)
        position.Pon(beatRange(1):beatRange(2)) = NaN;
        position.Poff(beatRange(1):beatRange(2)) = NaN;
        position.P(beatRange(1):beatRange(2)) = NaN;
        position.Pprima(beatRange(1):beatRange(2)) = NaN;
    end
end
end


%% FINDPWAVEPEAKS
function [hasPWave, maxPos, minPos, maxMagnitude, minMagnitude] = findPWavePeaks( ...
    w, referenceWavelets, windowStart, windowEnd, scale, beatRange, blockQrs, i, pSettings, fs)
% FINDPWAVEPEAKS Locate the strongest slopes at the selected P-wave scale.
%
%   FINDPWAVEPEAKS(W, REFERENCEWAVELETS, WINDOWSTART, WINDOWEND, SCALE, BEATRANGE, BLOCKQRS, I,
%   PSETTINGS, FS) finds the largest positive and negative extrema of
%   W(:,scale) in [windowStart, windowEnd] (or the window ends if there are none), and
%   whether they form a P wave. The extrema must be less than the configured slope separation apart
%   and both must exceed the detection fraction times the reference amplitude.
    [maxPos, minPos, maxMagnitude, minMagnitude] = windowExtrema(w, windowStart, windowEnd, scale);

    % Scale the threshold to the preceding RR. At the left edge, the reference
    % uses the absolute mean of the available samples.
    if  beatRange(1) ~= beatRange(2) || length(beatRange) ~= 2 || (isscalar(blockQrs) && beatRange(i) ~= 1)
        if i ~= 1
            referenceAmplitude = sqrt(mean(referenceWavelets(blockQrs(i - 1):blockQrs(i), scale).^2));
        else   % Other ones
            referenceAmplitude = sqrt(mean(referenceWavelets(1:blockQrs(i), scale)).^2);
        end
    else
        if beatRange(i) ~= 1
            referenceAmplitude = sqrt(mean(referenceWavelets(blockQrs(1):blockQrs(2), scale).^2));
        else   % Other ones
            referenceAmplitude = sqrt(mean(referenceWavelets(1:blockQrs(1), scale)).^2);
        end
    end

    threshold = pSettings.detectionFraction * referenceAmplitude;
    hasPWave = (abs(maxPos - minPos) < pSettings.maxPeakSeparation * fs) ...
        & (maxMagnitude > threshold) & (minMagnitude > threshold);
    if isempty(hasPWave)
        hasPWave = 0;
    end
end


%% WINDOWEXTREMA
function [maxPos, minPos, maxMagnitude, minMagnitude] = windowExtrema(w, windowStart, windowEnd, scale)
% WINDOWEXTREMA Find the strongest positive and negative slopes in a wave window.
%
%   [MAXPOS, MINPOS, MAXMAGNITUDE, MINMAGNITUDE] = WINDOWEXTREMA(W,
%   WINDOWSTART, WINDOWEND, SCALE) finds signed modulus maxima on SCALE.
%   For each missing polarity, the corresponding extremum at either end can
%   supply the slope. An endpoint tie selects the first sample. A missing
%   slope has an empty position and magnitude.

search = waveletSearch();
window = w(windowStart+1:windowEnd, scale);
positive = windowStart + search.modulusMaxima(window, 2, 0, 1);
negative = windowStart + search.modulusMaxima(window, 2, 0, -1);
[maxValue, index] = max(w(positive, scale));
maxPos = positive(index);
[minValue, index] = min(w(negative, scale));
minPos = negative(index);

ends = [windowStart, windowEnd];
if isempty(maxPos)
    [maxValue, index] = max(w(ends, scale));
    if maxValue > 0
        maxPos = ends(index);
    end
    maxValue = w(maxPos, scale);
end
if isempty(minPos)
    [minValue, index] = min(w(ends, scale));
    if minValue < 0
        minPos = ends(index);
    end
    minValue = w(minPos, scale);
end
maxMagnitude = abs(maxValue);
minMagnitude = abs(minValue);
end
