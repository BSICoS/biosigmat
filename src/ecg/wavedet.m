function [rWaveTimes, qrsTimes, wavelets] = wavedet(ecg, fs, varargin)
% WAVEDET Detect ECG beats and locate the morphological R wave.
%
%   RWAVETIMES = WAVEDET(ECG, FS) detects QRS complexes in a finite
%   single-lead ECG sampled at FS Hz. It returns a column vector of R
%   times in seconds from the first sample. A beat without an identifiable
%   R, such as a QS complex, retains its position with a NaN.
%
%   [RWAVETIMES, QRSTIMES] = WAVEDET(ECG, FS) also returns the principal
%   wavelet mark of each QRS. This mark may fall on R, S or R prime.
%   Pass QRSTIMES to WAVEDEL to delineate every detected beat.
%
%   [RWAVETIMES, QRSTIMES, WAVELETS] = WAVEDET(ECG, FS) retains the
%   five-scale wavelet coefficients for reuse with the same ECG and FS.
%   Otherwise the detector releases each excerpt after processing it.
%
%   WAVEDET(..., 'FilterBank', BANK) uses filters prepared by
%   WAVELETBANK(FS). Omit this option to prepare the filters internally.
%   The same bank can be used on other ECG recordings sampled at FS.
%
%   WAVEDET(..., 'Params', PARAMS) uses all or part of a WAVELETPARAMS
%   struct. Omitted fields keep their defaults. Pass the same settings to
%   both functions for consistent QRS morphology. Wavelets store no settings.
%
%   Example:
%     [rWaveTimes, qrsTimes, wavelets] = wavedet(ecg, fs);
%     fiducials = wavedel(ecg, fs, qrsTimes, wavelets);
%
%     bank = waveletbank(fs);
%     r1 = wavedet(ecg1, fs, 'FilterBank', bank);
%     r2 = wavedet(ecg2, fs, 'FilterBank', bank);
%
%   See also WAVELETPARAMS, WAVELETBANK, WAVEDEL, PANTOMPKINS

narginchk(2, 6);
nargoutchk(0, 3);

parser = inputParser;
addWaveletInputs(parser, mfilename, fs);
parse(parser, ecg, fs, varargin{:});
params = waveletparams(parser.Results.Params);
ecg = double(ecg(:));
fs = double(fs);

[wavelets, context] = prepareWavelets(ecg, fs, nargout >= 3, [], parser.Results.FilterBank);

% Carry the last QRS and refractory period across overlapping excerpts.
capacity = round((numel(ecg) - 1) / fs * 2);
position = struct('qrs', zeros(1, capacity), 'R', nan(1, capacity));
lastQrs = 1;
context.currentRefractoryPeriod = params.detection.refractoryPeriod;
numBeats = 0;
lastAnnotation = 1;
annotationType = 0;

firstNewSample = 1;
for k = 1:numel(wavelets.blocks)
    block = wavelets.blocks(k);
    samples = block.first:block.last;
    w = block.coefficients;
    if isempty(w)
        w = waveletBlock(ecg, wavelets.filters, block);
    end

    % Detect QRS complexes using the thresholds of this excerpt.
    scaleRms = sqrt(mean(w(:, 1:4).^2, 1, 'omitnan'));
    % Keep the excerpt RMS above and exclude padding from peak searches.
    [support, w] = waveletSupport(wavelets.filters, block, w);
    context.waveletSupport = support - block.first + 1;
    [position, lastQrs, beatRange, numBeats, blockQrs, context] = ...
        detectQrsBlock(position, firstNewSample, samples, w, scaleRms, ...
        lastQrs, numBeats, lastAnnotation, params, context);
    firstNewSample = block.last;
    if isempty(blockQrs)
        continue;
    end

    % Use QRS morphology to distinguish R from S or R prime at the main mark.
    [position, lastBeat, lastAnnotation] = delineateQrs(samples, blockQrs, ...
        position, w, beatRange, params, context, lastAnnotation, annotationType);
    if lastBeat > 0
        if isfinite(position.QRSoff(lastBeat))
            lastAnnotation = position.QRSoff(lastBeat);
            annotationType = 6;
        else
            lastAnnotation = position.qrs(lastBeat);
            annotationType = 5;
        end
    end
end

% Report both marks in seconds from the first ECG sample.
keep = position.qrs > 0;
rSamples = position.R(keep);
qrsSamples = position.qrs(keep);
rWaveTimes = (rSamples(:) - 1) / fs;
qrsTimes = (qrsSamples(:) - 1) / fs;
end


%% DETECTQRSBLOCK
function [position, lastQrs, beatRange, numBeats, blockQrs, context] = detectQrsBlock( ...
    position, firstNewSample, recordSamples, w, scaleRms, lastQrs, numBeats, lastAnnotation, p, context)
% DETECTQRSBLOCK Detect the QRS complexes of one excerpt.
%
%   [POSITION, LASTQRS, BEATRANGE, NUMBEATS, BLOCKQRS, CONTEXT] =
%   DETECTQRSBLOCK(POSITION, FIRSTNEWSAMPLE, RECORDSAMPLES, W, SCALERMS,
%   LASTQRS, NUMBEATS, LASTANNOTATION, P, CONTEXT) detects this excerpt's beats.
%
%   Detection with the wavelet transform (Martinez et al. 2004, sec. II-D, step 1):
%     1. Modulus maxima at scale 2^4 above thresholds(4) are followed down to
%        scales 2^3, 2^2 and 2^1 (largest maximum of the same sign within
%        +-linkHalfWindow). Each chain is a "maximum line".
%     2. Lines are discarded if their regularity (log of the modulus at 2^3)
%        is too low (maxLogThreshold, logMargin), if they are isolated (isolationWindow) or
%        redundant (pairWindow, redundancyWindowFactor, redundancyPeakRatio), or if there is no
%        peak around them at scale 2^2 (adjacentPeakWindow).
%     3. Each pair of opposite-sign lines closer than pairWindow defines a
%        QRS: its fiducial point is the zero crossing of W(:,1) between them
%        (searched up to crossingWindow after the first line).
%     4. Candidates closer than refractoryPeriod are resolved keeping the one with
%        the largest amplitude.
%     5. Search-back (searchBackQrs, with search-back thresholds) in RR intervals
%        too long (rrRatio, minPreviousRr, maxRr, minWindow), at the
%        beginning and in a final gap (finalGapRatio).
%     6. Beats not complete in this excerpt (preBeatContext, postBeatContext), already
%        detected in the previous one (refractoryPeriod) or before the last
%        annotation of the previous excerpt (lastAnnotation) are dropped.
%
%   Inputs
%     position        fiducial samples for the recording
%     firstNewSample  last sample analysed in the previous excerpt
%     recordSamples   recording sample for each row of w
%     w               wavelet transform of the excerpt (rows x 5)
%     scaleRms        RMS at scales 1 to 4 before masking
%     lastQrs         last detected QRS in recording samples
%     numBeats        number of beats detected so far
%     lastAnnotation  last annotated sample of the previous excerpt
%     p               public settings from waveletparams
%     context         sampling frequency, excerpt margins and detector state
%
%   Outputs
%     beatRange       [first last] beat numbers for this excerpt
%     blockQrs        QRS positions as rows of w
%     context         updated refractory period for the next excerpt
%     The recording positions, last QRS and beat count are updated as well.
%
search = waveletSearch();
fs = context.fs;
thresholds = scaleRms .* p.detection.thresholds;
searchThresholds = scaleRms .* p.searchback.thresholds;
refractoryPeriod = context.currentRefractoryPeriod;
beatRange = [];
first = firstNewSample - round(recordSamples(1)) + 1;
first = max(ceil(fs * context.initialExclusion), first - ceil(1 * fs));

% Follow same-polarity modulus maxima from scale 4 down to scale 1.
% Each column of lines tracks one candidate across the four scales.
scale4Peaks = search.modulusMaxima(w(:, 4), first, thresholds(4), 0);

if ~isempty(scale4Peaks)
    [blockQrs, regularityThreshold] = qrsCandidates(w, scale4Peaks, thresholds, p, context, []);
    if ~isempty(blockQrs)
        % Respect the refractory period of the previous excerpt.
        if abs(recordSamples(blockQrs(1)) - lastQrs) < refractoryPeriod * fs
            blockQrs(1) = [];
        end
    end
    % Search long RR intervals again with lower detection thresholds.
    if ~isempty(blockQrs)
        if length(blockQrs) > 1
            rr = ([max(recordSamples(blockQrs(1)) - lastQrs, blockQrs(1)) blockQrs(2:end) - blockQrs(1:end-1)]);
            medianRr = [rr(1) 0.5*(rr(1) + rr(2)) median([rr(3:end); rr(2:end-1); rr(1:end-2)])];
            gapStarts = find((rr(2:end) > p.searchback.rrRatio * medianRr(1:end - 1)) ...
                & (rr(1:end - 1) > p.searchback.minPreviousRr * fs) |  rr(2:end) > p.searchback.maxRr * fs);
            % adaptive refractory period (only if refractoryReduction > 0)
            if p.detection.refractoryReduction > 0 && refractoryPeriod > p.detection.adaptationThreshold
                while sum(medianRr < refractoryPeriod * fs * p.detection.fastRrRatio)/length(medianRr) > p.detection.fastRrFraction
                    refractoryPeriod = refractoryPeriod * p.detection.refractoryReduction;
                end
                context.currentRefractoryPeriod = refractoryPeriod;
            end
            recoveredByGap = cell(1, numel(gapStarts));
            for k = 1:numel(gapStarts)
                beatIndex = gapStarts(k);
                searchSamples = ...
                    (blockQrs(beatIndex) + ceil(refractoryPeriod * fs)) : (blockQrs(beatIndex + 1) - ceil(refractoryPeriod * fs));
                if length(searchSamples) > p.searchback.minWindow * fs
                    recoveredByGap{k} = ...
                        searchBackQrs(w(searchSamples, :), searchSamples(1), searchThresholds, ...
                            regularityThreshold, p, context);
                end
            end
            blockQrs = [blockQrs recoveredByGap{:}];
        else   % only one detection
            if blockQrs > max(2, ceil(refractoryPeriod * fs))   % initial gap
                if isnan(regularityThreshold)
                    regularityThreshold = p.detection.maxLogThreshold;
                end
                recoveredQrs = ...
                    searchBackQrs(w(1:(blockQrs-ceil(refractoryPeriod * fs)), :), 1, searchThresholds, ...
                        regularityThreshold, p, context);
                blockQrs = [blockQrs recoveredQrs];
            end
        end
    else   % in case there is no detection, searchback anyway
        if isnan(regularityThreshold)
            regularityThreshold = p.detection.maxLogThreshold;
        end
        recoveredQrs = searchBackQrs(w, 1, searchThresholds, regularityThreshold, p, context);
        blockQrs = recoveredQrs;
    end
    if ~isempty(blockQrs)
        blockQrs = sort(blockQrs);
        if length(blockQrs) > 1
            rr = ([recordSamples(blockQrs(1)) - lastQrs, blockQrs(2:end) - blockQrs(1:end-1)]);
            medianRr = [rr(1) 0.5*(rr(1) + rr(2)) median([rr(3:end); rr(2:end-1); rr(1:end-2)])];
        else
            medianRr = 1;
        end
        if length(w) - blockQrs(end) > p.searchback.finalGapRatio * medianRr(end)
            searchSamples = (blockQrs(end) + ceil(refractoryPeriod * fs) : length(w));
            if length(searchSamples) > p.searchback.minWindow * fs
                recoveredQrs = ...
                    searchBackQrs(w(searchSamples, :), searchSamples(1), searchThresholds, ...
                        regularityThreshold, p, context);
                blockQrs = [blockQrs recoveredQrs];
            end
        end
        % The excerpt overlap provides P and T context at the block edges.
        if (blockQrs(1) <= context.preBeatContext * fs)
            blockQrs(1) = [];
        end
        % Exclude beats already annotated in the previous excerpt.
        if ~isempty(lastQrs)
            blockQrs(recordSamples(blockQrs) <= lastQrs + refractoryPeriod * fs) = [];
        end
        if ~isempty(blockQrs)
            if recordSamples(blockQrs(1)) <= lastAnnotation
                blockQrs(1) = [];
            end
            if (length(w) - blockQrs(end) < context.postBeatContext * fs)   % T wave not inside this excerpt:
                blockQrs(end) = [];   % the beat is detected in the next one
            end
            if ~isempty(blockQrs)
                lastQrs = recordSamples(blockQrs(end));
            end
        end
        beatRange = [numBeats+1 numBeats+length(blockQrs)];
        numBeats = beatRange(2);
        position.qrs(beatRange(1):beatRange(2)) = recordSamples(blockQrs);   % Fill QRS position
    end
else
    beatRange = []; blockQrs = [];
end
end


%% SEARCHBACKQRS
function recoveredQrs = searchBackQrs(w, firstSample, thresholds, regularityThreshold, p, context)
% SEARCHBACKQRS Search back for missed QRS complexes.
%
%   RECOVEREDQRS = SEARCHBACKQRS(W, FIRSTSAMPLE, THRESHOLDS,
%   REGULARITYTHRESHOLD, P, CONTEXT) repeats QRS detection in a gap
%   with independent RMS multipliers, log margin and redundancy window.
%   Require adjacent scale-2 extrema on both sides during search-back.
%
%   W             wavelet transform of the search interval (rows x 5)
%   FIRSTSAMPLE   first row of the search interval in the excerpt
%   THRESHOLDS    detection thresholds for the excerpt (1x4)
%   RECOVEREDQRS  recovered QRS positions in excerpt samples
%
search = waveletSearch();
scale4Peaks = search.modulusMaxima(w(:, 4), 2, thresholds(4), 0);
recoveredQrs = qrsCandidates(w, scale4Peaks, thresholds, p, context, regularityThreshold);
recoveredQrs = recoveredQrs + firstSample - 1;
end


%% QRSCANDIDATES
function [samples, regularityThreshold] = qrsCandidates(w, scale4Peaks, thresholds, p, context, regularityThreshold)
% QRSCANDIDATES Link wavelet maxima and pair opposite slopes.
%
%   [SAMPLES, REGULARITYTHRESHOLD] = QRSCANDIDATES(W, SCALE4PEAKS,
%   THRESHOLDS, P, CONTEXT, REGULARITYTHRESHOLD) returns QRS samples
%   relative to W. An empty threshold selects initial detection. Supplying
%   the initial threshold applies the search-back criteria in a gap.
search = waveletSearch();
fs = context.fs;
searchBack = ~isempty(regularityThreshold);
searchRadius = ceil(fs * p.detection.linkHalfWindow);

% Each column follows one candidate from scale 4 to the finer scales.
lines = zeros(4, length(scale4Peaks));
polarity = sign(w(scale4Peaks, 4))';
if ~isempty(scale4Peaks)
    lines(4, :) = scale4Peaks';
end

for scale = 3:-1:1
    for k = 1:size(lines, 2)
        center = lines(scale + 1, k);
        % Search-back indexes peaks from the clipped window start.
        firstSample = center - searchRadius;
        if searchBack
            firstSample = max(firstSample, 1);
        end
        lastSample = min(center + searchRadius, size(w, 1));
        segment = w(max(firstSample, 1):lastSample, scale);
        peaks = search.modulusMaxima(segment, 2, thresholds(scale), polarity(k));
        peaks = firstSample - 1 + peaks;
        if isscalar(peaks)
            lines(scale, k) = peaks;
        elseif ~isempty(peaks)
            amplitudes = abs(w(peaks, scale));
            if searchBack
                % Search-back follows the strongest peak only if it stands alone.
                useStrongest = nnz(max(amplitudes)./amplitudes < p.searchback.peakRatio) == 1;
            else
                useStrongest = any(isfinite(amplitudes) & amplitudes > 0);
            end
            if useStrongest
                [~, index] = max(amplitudes);
            else
                [~, index] = min(abs(center - peaks));
            end
            lines(scale, k) = peaks(index);
        end
    end
    missing = lines(scale, :) == 0;
    lines(:, missing) = [];
    polarity(missing) = [];
end

% Reject weak maxima lines using their log magnitude at scale 3.
logMagnitude = log(abs(w(lines(3, :), 3)));
isolationLimit = ceil(p.detection.isolationWindow * fs);
pairLimit = ceil(p.detection.pairWindow * fs);
if searchBack
    threshold = regularityThreshold - p.searchback.logMargin;
    windowFactor = p.searchback.redundancyWindowFactor;
    finalLimit = pairLimit;
else
    regularityThreshold = min(p.detection.maxLogThreshold, mean(logMagnitude) - p.detection.logMargin);
    threshold = regularityThreshold;
    windowFactor = p.detection.redundancyWindowFactor;
    finalLimit = isolationLimit;
end
weak = logMagnitude <= threshold;
lines(:, weak) = [];
polarity(weak) = [];

% Removing redundant lines can leave previously supported lines isolated.
[lines, polarity] = removeIsolated(lines, polarity, isolationLimit, searchBack);
[lines, polarity] = removeRedundant(w(:, 3), lines, polarity, pairLimit, ...
    windowFactor, p.detection.redundancyPeakRatio);
[lines, polarity] = removeIsolated(lines, polarity, finalLimit, false);

% Require a nearby scale-2 extremum on at least one side, both in search-back.
linesToRemove = false(1, size(lines, 2));
peakRadius = round(p.detection.adjacentPeakWindow * fs);
for lineIndex = 1:size(lines, 2)
    center = lines(2, lineIndex);
    peakBefore = search.adjacentExtremum('before', w(max(1, center - peakRadius):center, 2), center);
    peakAfter = ...
        search.adjacentExtremum('after', w(center:min(size(w, 1), center + peakRadius), 2), center);
    if searchBack
        linesToRemove(lineIndex) = isempty(peakBefore) || isempty(peakAfter);
    else
        linesToRemove(lineIndex) = isempty(peakBefore) && isempty(peakAfter);
    end
end
lines(:, linesToRemove) = [];
polarity(linesToRemove) = [];

% Pair opposite slopes and retain the stronger QRS within each refractory interval.
crossingWindow = ceil(p.detection.crossingWindow * fs);
[samples, amplitudes] = pairQrsSlopes(w(:, 1), lines, polarity, pairLimit, crossingWindow);
samples = resolveRefractoryPeriod(samples, amplitudes, ceil(context.currentRefractoryPeriod * fs));
end


%% REMOVEISOLATED
function [lines, polarity] = removeIsolated(lines, polarity, limit, checkEdges)
% REMOVEISOLATED Discard maxima lines with no close neighbour.
%
%   [LINES, POLARITY] = REMOVEISOLATED(LINES, POLARITY, LIMIT, CHECKEDGES)
%   compares scale-1 distances to LIMIT in samples. CHECKEDGES includes
%   the first and last lines during the initial search-back pass.
gaps = diff(lines(1, :)) > limit;
isolated = find(gaps(1:end-1) & gaps(2:end)) + 1;
if checkEdges && ~isempty(gaps)
    if gaps(1)
        isolated = [1 isolated];
    end
    if gaps(end)
        isolated = [isolated size(lines, 2)];
    end
end
lines(:, isolated) = [];
polarity(isolated) = [];
if size(lines, 2) < 2
    lines = zeros(4, 0);
    polarity = [];
end
end


%% REMOVEREDUNDANT
function [lines, polarity] = removeRedundant(detail, lines, polarity, pairLimit, windowFactor, peakRatio)
% REMOVEREDUNDANT Select nearby maxima lines on scale 3.
%
%   [LINES, POLARITY] = REMOVEREDUNDANT(DETAIL, LINES, POLARITY, PAIRLIMIT,
%   WINDOWFACTOR, PEAKRATIO) uses scale-3 DETAIL to resolve competing
%   slopes within the redundancy and pairing windows.
% Keep the strongest positive line in each redundancy window.
redundant = false(1, size(lines, 2));
for lineIndex = find(polarity > 0)
    if ~redundant(lineIndex)
        neighbors = find((lines(3, :) > lines(3, lineIndex) - windowFactor * pairLimit) ...
            & (lines(3, :) < lines(3, lineIndex) + windowFactor * pairLimit) & polarity > 0);
        if length(neighbors) > 1
            [~, strongestIndex] = max(abs(detail(lines(3, neighbors))));
            neighbors(strongestIndex) = [];
            redundant(neighbors) = true;
        end
    end
end

lines(:, redundant) = [];
polarity(redundant) = [];

% Use positive anchors first, then repeat with the remaining negative lines.
for signAnchor = [1 -1]
    redundant = false(1, size(lines, 2));
    for lineIndex = find(polarity == signAnchor)
        neighbors = find((lines(3, :) > lines(3, lineIndex) - pairLimit) ...
            & (lines(3, :) < lines(3, lineIndex) + pairLimit) & polarity == -signAnchor);
        if length(neighbors) > 1
            heightPerSample = abs(detail(lines(3, neighbors)) ./ (lines(3, neighbors)'-lines(3, lineIndex)));
            [bestRatio, bestIndex] = max(heightPerSample);
            otherLines = neighbors;
            heightPerSample(bestIndex) = []; otherLines(bestIndex) = [];
            if all((bestRatio./heightPerSample) > peakRatio)
                redundant(otherLines) = true;
            else
                [~, nearestIndex] = min(abs(lines(3, lineIndex) - lines(3, neighbors)));
                neighbors(nearestIndex) = [];
                redundant(neighbors) = true;
            end
        end
    end
    lines(:, redundant) = [];
    polarity(redundant) = [];
end
end


%% PAIRQRSSLOPES
function [samples, amplitudes] = pairQrsSlopes(detail, lines, polarity, maxEdgeDistance, crossingWindow)
% PAIRQRSSLOPES Locate a QRS candidate from two opposite wavelet slopes.
%
%   [SAMPLES, AMPLITUDES] = PAIRQRSSLOPES(DETAIL, LINES, POLARITY,
%   MAXEDGEDISTANCE, CROSSINGWINDOW) uses scale-1 DETAIL and the first row
%   of LINES. At an outer line the neighbour must be within MAXEDGEDISTANCE.
%   At an interior positive line choose the closest adjacent negative line,
%   preferring the preceding one on a tie. Search from the earlier slope
%   through CROSSINGWINDOW samples ahead for the first zero crossing.
%   Return candidate samples and slope differences for refractory selection.

search = waveletSearch();
lineCount = size(lines,2);
samplesByLine = cell(1,lineCount);
amplitudeByLine = cell(1,lineCount);
if lineCount > 1
    peaks = lines(1,:);
    for k = find(polarity > 0)
        if k == 1
            if polarity(2) >= 0 || peaks(2) - peaks(1) >= maxEdgeDistance
                continue;
            end
            left = 1;
        elseif k == lineCount
            if polarity(k-1) >= 0 || peaks(k) - peaks(k-1) >= maxEdgeDistance
                continue;
            end
            left = k-1;
        elseif polarity(k+1) < 0 && (polarity(k-1) > 0 || peaks(k+1)-peaks(k) < peaks(k)-peaks(k-1))
            left = k;
        elseif polarity(k-1) < 0
            left = k-1;
        else
            continue;
        end
        first = peaks(left);
        last = min(first + crossingWindow, numel(detail));
        crossing = search.zeroCrossing(detail(first:last));
        if isempty(crossing)
            continue;
        end
        samplesByLine{k} = crossing + first - 1;
        amplitudeByLine{k} = abs(detail(first) - detail(peaks(left+1)));
    end
end
samples = [samplesByLine{:}];
amplitudes = [amplitudeByLine{:}];
end


%% RESOLVEREFRACTORYPERIOD
function samples = resolveRefractoryPeriod(samples, amplitudes, refractorySamples)
% RESOLVEREFRACTORYPERIOD Discard the weaker candidate in each close QRS pair.
%
%   SAMPLES = RESOLVEREFRACTORYPERIOD(SAMPLES, AMPLITUDES, REFRACTORYSAMPLES)
%   compares adjacent candidates less than REFRACTORYSAMPLES apart on the
%   original list. Equal amplitudes discard the earlier candidate.

discard = find(diff(samples) < refractorySamples);
for k = 1:numel(discard)
    pair = discard(k):discard(k)+1;
    [~, weaker] = min(amplitudes(pair));
    discard(k) = pair(weaker);
end
samples(discard) = [];
end
