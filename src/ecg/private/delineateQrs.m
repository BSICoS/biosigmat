function [position, lastBeat, lastAnnotation] = delineateQrs(samples, blockQrs, ...
    position, w, beatRange, p, context, lastAnnotation, annotationType)
% DELINEATEQRS Locate QRS morphology and reconcile the excerpt overlap.
%
%   [POSITION, LASTBEAT, LASTANNOTATION] = DELINEATEQRS(SAMPLES, BLOCKQRS,
%   POSITION, W, BEATRANGE, P, CONTEXT, LASTANNOTATION, ANNOTATIONTYPE) locates the
%   component waves and limits for the supplied QRS times. LASTBEAT is the
%   last beat usable for the next excerpt. LASTANNOTATION is adjusted if a
%   new QRS onset overlaps the previous QRS or T.

[position, onsetPeaks] = locateQrsWaves(samples, blockQrs, position, w, beatRange, p, context);
lastBeat = beatRange(2);
missingOnset = find(isnan(min(onsetPeaks, [], 1)), 1, 'last');
if ~isempty(missingOnset)
    lastBeat = lastBeat - missingOnset;
end
firstBeat = beatRange(1);
if position.QRSon(firstBeat) < lastAnnotation
    if annotationType == 10 && ...
            position.qrs(firstBeat) - position.QRSon(firstBeat) < ...
            position.Toff(firstBeat - 1) - position.T(firstBeat - 1)
        position.Toff(firstBeat - 1) = NaN;
        lastAnnotation = position.Tprima(firstBeat - 1);
        if isnan(lastAnnotation)
            lastAnnotation = position.T(firstBeat - 1);
        end
    elseif annotationType == 6 && ...
            position.qrs(firstBeat) - position.QRSon(firstBeat) < ...
            position.QRSoff(firstBeat - 1) - position.qrs(firstBeat - 1)
        lastAnnotation = position.qrs(firstBeat - 1);
    end
    if position.QRSon(firstBeat) < lastAnnotation
        position.QRSon(firstBeat) = NaN;
    end
end
end


%% LOCATEQRSWAVES
function [position, onsetPeaks] = locateQrsWaves(recordSamples, blockQrs, position, w, beatRange, p, context)
% LOCATEQRSWAVES Delineate the QRS complexes of one excerpt.
%
%   [POSITION, ONSETPEAKS] = LOCATEQRSWAVES(RECORDSAMPLES, BLOCKQRS, POSITION,
%   W, BEATRANGE, P, CONTEXT) labels the QRS deflections and their boundaries.
%
%   For each beat (Martinez et al. 2004, sec. II-D, step 2; R. Almeida, PhD thesis):
%     1. Find the scale-2 extrema on either side of the main QRS mark
%        within qrsHalfWindow. If their signs match, look for a
%        stronger opposite slope nearby. Peaks of the same sign above
%        a fraction of the largest slope can extend the main wave.
%     2. Search backwards for up to two scale-1 zero crossings. Check
%        each crossing against the neighbouring scale-2 slope.
%     3. Repeat forwards, using scale 2 for a negative main wave.
%     4. The waves are labelled Q, R, S, R' depending on the polarity of the
%        main wave and on which waves exist.
%     5. QRS onset/end: waveBoundary on W(:,2) from the first/last
%        wave peak, within qrsOnsetWindow / qrsOffsetWindow, with threshold
%        factor qOnsetFactor (Q wave) or rOnsetFactor (R/S first), sOffsetFactor (S last) or rOffsetFactor (R/R'
%        last). Waves too far from the onset/end are dropped and the
%        onset/end recomputed. R prime has independent offset limits
%        relative to the main mark and to R prime itself.
%
%   Inputs include recordSamples (recording sample for each row of w),
%   blockQrs (beat positions in w), position (recording fiducials),
%   w (excerpt wavelets), beatRange ([first last] beat numbers), public
%   settings p and the private block context.
%   Outputs include the QRS limits and Q, R, S and R prime in record
%   samples, plus the scale-2 slope used to locate each QRS onset.

search = waveletSearch();
fs = context.fs;

% Search windows and amplitude thresholds around the main QRS deflection.
qrsOnsetWindow = p.qrs.onsetWindow;
qrsOffsetWindow = p.qrs.offsetWindow;

maxOnsetDelay = p.qrs.maxOnsetDelay;

support = context.waveletSupport(:, 2);
rOnsetFactor = p.qrs.rOnsetFactor;
rOffsetFactor = p.qrs.rOffsetFactor;
sOffsetFactor = p.qrs.sOffsetFactor;
% Keep fiducials in excerpt samples until all beats have been delineated.
missing = nan(1, numel(blockQrs));
blockMarks = struct('QRSon', missing, 'Q', missing, 'R', missing, 'Rprima', missing, ...
    'S', missing, 'QRSoff', missing);
onsetPeaks = missing;
for i = 1:length(blockQrs)
    qrs = blockQrs(i);
    [leftSlope, rightSlope, maxSlope, positive, supported] = flankingSlopes( ...
        qrs, w, support, fs, p.qrs);
    if ~supported
        continue
    end

    % Search both sides outwards from the main slopes, then label the complex.
    [preCrossing, preSlope, preValue, outerPreCrossing, outerPreSlope, outerPreValue] = ...
        sideWaves(qrs, leftSlope, -1, positive, w, maxSlope, fs, p.qrs);
    [postCrossing, postSlope, postValue, outerPostCrossing, outerPostSlope, outerPostValue] = ...
        sideWaves(qrs, rightSlope, 1, positive, w, maxSlope, fs, p.qrs);
    [Q, R, S, rPrime] = labelWaves(qrs, positive, preCrossing, preValue, ...
        outerPreCrossing, outerPreValue, postCrossing, postValue, outerPostCrossing, outerPostValue);

    onsetFactor = p.qrs.qOnsetFactor;   % constants used for onset and offset detection
    offsetFactor = sOffsetFactor;

    % Identify the first wave in the complex

    if ~isempty(Q)
        firstWave = Q;
    elseif ~isempty(R)
        firstWave = R; onsetFactor = rOnsetFactor;
    else
        firstWave = S;
        onsetFactor = rOnsetFactor;
    end

    % Identify the last wave in the complex
    if ~isempty(rPrime)
        lastWave = rPrime; offsetFactor = rOffsetFactor;
    elseif ~isempty(S)
        lastWave = S;
    else
        lastWave = R;
        offsetFactor = rOffsetFactor;
    end

    % Trace onset and offset from the slopes of the first and last deflections.

    if (firstWave == qrs)
        onsetSlope = leftSlope;
    elseif (firstWave == preCrossing)
        onsetSlope = preSlope;
    elseif (firstWave == outerPreCrossing)
        onsetSlope = outerPreSlope;
    else
        error('Imposible Condition')
    end

    if (lastWave == qrs)
        offsetSlope = rightSlope;
    elseif (lastWave == postCrossing)
        offsetSlope = postSlope;
    elseif (lastWave == outerPostCrossing)
        offsetSlope = outerPostSlope;
    else
        error('Imposible Condition')
    end

    % Trace the onset backwards from the first slope.

    [qrsOnset, onsetLimit] = search.waveBoundary('onset', onsetSlope, ...
        w(max(1, onsetSlope - round(qrsOnsetWindow * fs)):onsetSlope, 2), ...
            onsetFactor, support);

    % Recheck the morphology if the onset is too far from Q or R.
    if ~isempty(Q) && ~isempty(firstWave) && firstWave == Q && Q ~= qrs
        if ((qrs - onsetLimit) >= maxOnsetDelay * fs) || (Q - onsetLimit >= p.qrs.maxQDelay * fs)
            firstWave = R;
            if (firstWave == qrs)
                onsetSlope = leftSlope;
            elseif (firstWave == preCrossing)
                onsetSlope = preSlope;
            elseif (firstWave == outerPreCrossing)
                onsetSlope = outerPreSlope;
            end
            % New search
            [qrsOnset, onsetLimit] = search.waveBoundary('onset', onsetSlope, ...
                w(max(1, onsetSlope - round(qrsOnsetWindow * fs)):onsetSlope, 2), rOnsetFactor, ...
                    support);
            Q = [];
        end
    end

    if ~isempty(R) && ~isempty(firstWave) && ~isempty(lastWave) && ...
            firstWave == R && lastWave ~= R && qrs ~= R
        if ((qrs - onsetLimit) > maxOnsetDelay * fs) || (R - onsetLimit >= p.qrs.maxRDelay * fs)

            %check qrs morphology
            if isempty(rPrime) == 1
                firstWave = S;
                R = [];
            else   % Reclassify S and R prime as Q and R.
                R = rPrime;
                Q = S;
                S = [];
                rPrime = [];
                firstWave = Q;
            end
            if (firstWave == qrs)
                onsetSlope = leftSlope;
            elseif (firstWave == preCrossing)
                onsetSlope = preSlope;
            elseif (firstWave == outerPreCrossing)
                onsetSlope = outerPreSlope;
            end
            qrsOnset = search.waveBoundary('onset', onsetSlope, ...
                w(max(1, onsetSlope - round(qrsOnsetWindow * fs)):onsetSlope, 2), sOffsetFactor, support);

        end
    end

    % Trace the offset forwards from the last slope.

    [qrsOffset, offsetLimit] = search.waveBoundary('offset', offsetSlope, ...
        w(offsetSlope:min(size(w, 1), offsetSlope + round(qrsOffsetWindow * fs)), 2), ...
            offsetFactor, support);

    % Recheck the final deflection if the offset is too far from R prime or S.
    if ~isempty(rPrime) && ~isempty(lastWave) && lastWave == rPrime && rPrime ~= qrs
        if ((offsetLimit - qrs) > p.qrs.maxOffsetFromQrs * fs) || ...
                (offsetLimit - rPrime > p.qrs.maxOffsetFromRPrime * fs)
            lastWave = S;
            if (lastWave == qrs)
                offsetSlope = rightSlope;
            elseif (lastWave == postCrossing)
                offsetSlope = postSlope;
            elseif (lastWave == outerPostCrossing)
                offsetSlope = outerPostSlope;
            end
            [qrsOffset, offsetLimit] = search.waveBoundary('offset', offsetSlope, ...
                w(offsetSlope:min(size(w, 1), offsetSlope + round(qrsOffsetWindow * fs)), 2), ...
                    offsetFactor, support);
            rPrime = [];
        end
    end
    if ~isempty(S) && ~isempty(lastWave) && ~isempty(firstWave) && ...
            lastWave == S && firstWave ~= S && S ~= qrs
        if ((offsetLimit - qrs) > p.qrs.maxOffsetFromQrsForS * fs) || ...
                (offsetLimit - S > p.qrs.maxOffsetFromS * fs)
            lastWave = R;
            if (lastWave == qrs)
                offsetSlope = rightSlope;
            elseif (lastWave == postCrossing)
                offsetSlope = postSlope;
            elseif (lastWave == outerPostCrossing)
                offsetSlope = outerPostSlope;
            end
            qrsOffset = search.waveBoundary('offset', offsetSlope, ...
                w(offsetSlope:min(size(w, 1), offsetSlope + round(qrsOffsetWindow * fs)), 2), rOffsetFactor, support);
            S = [];
        end
    end

    if ~isempty(onsetSlope)
        onsetPeaks(i) = onsetSlope;
    end

    % Keep one entry per beat, including missing deflections.
    if isempty(qrsOnset), qrsOnset = NaN;  end
    if isempty(qrsOffset), qrsOffset = NaN; end
    if isempty(R), R = NaN; end
    if isempty(S), S = NaN; end
    if isempty(Q), Q = NaN; end
    if isempty(rPrime), rPrime = NaN; end

    blockMarks.QRSon(i) = qrsOnset;
    blockMarks.Q(i) = Q;
    blockMarks.R(i) = R;
    blockMarks.S(i) = S;
    blockMarks.Rprima(i) = rPrime;
    blockMarks.QRSoff(i) = qrsOffset;

end

if ~isempty(beatRange)
    position.QRSon(beatRange(1):beatRange(2)) = blockMarks.QRSon + recordSamples(1) - 1;
    position.Q(beatRange(1):beatRange(2)) = blockMarks.Q + recordSamples(1) - 1;
    position.R(beatRange(1):beatRange(2)) = blockMarks.R + recordSamples(1) - 1;
    position.S(beatRange(1):beatRange(2)) = blockMarks.S + recordSamples(1) - 1;
    position.Rprima(beatRange(1):beatRange(2)) = blockMarks.Rprima + recordSamples(1) - 1;
    position.QRSoff(beatRange(1):beatRange(2)) = blockMarks.QRSoff + recordSamples(1) - 1;
end
end


%% FLANKINGSLOPES
function [leftSlope, rightSlope, maxSlope, positive, supported] = flankingSlopes(qrs, w, support, fs, p)
% FLANKINGSLOPES Locate the slopes flanking the main QRS mark.
%
%   [LEFTSLOPE, RIGHTSLOPE, MAXSLOPE, POSITIVE, SUPPORTED] = FLANKINGSLOPES(
%   QRS, W, SUPPORT, FS, P) returns the scale-2 slope positions, reference
%   magnitude and polarity. SUPPORTED is false at an unsupported ECG edge.
search = waveletSearch();
qrsHalfWindow = p.halfWindow;
notchFraction = p.notchFraction;
positive = false;
supported = false;
% Round the window samples after clipping both limits to the excerpt.
slopeSamples = max(qrs - qrsHalfWindow * fs, 1):min(size(w, 1), qrs + qrsHalfWindow * fs);
maxSlope = max(abs(w(round(slopeSamples), 2)));

% Locate the slopes flanking the main QRS mark at scale 2.
leftSlope = search.adjacentExtremum('before', w(max(qrs-round(qrsHalfWindow * fs), 1):qrs, 2), qrs);
rightSlope = ...
    search.adjacentExtremum('after', w(qrs:min(size(w, 1), qrs+round(qrsHalfWindow * fs)), 2), qrs);
% Padding cannot establish the pair of slopes that labels QRS deflections.
if qrs < support(1) || qrs > support(2) || ...
        (isempty(leftSlope) && qrs - round(qrsHalfWindow * fs) < support(1)) || ...
        (isempty(rightSlope) && qrs + round(qrsHalfWindow * fs) > support(2))
    return
end
leftValue = w(leftSlope, 2);   % Amplitudes of leftSlope and rightSlope at scale 2
rightValue = w(rightSlope, 2);

% For same-sign slopes, look on both sides for an opposite slope.
if (sign(leftValue) == sign(rightValue))
    peakOffsets = search.modulusMaxima( ...
        w(rightSlope + 1:min(rightSlope + round(p.postOppositeWindow * fs), size(w, 1)), 2), ...
        2, 0, -sign(rightValue));
    if peakOffsets
        alternateRight = rightSlope + peakOffsets(1);
    else
        alternateRight = [];
    end

    peakOffsets = search.modulusMaxima( ...
        flipud(w(max(1, leftSlope - round(p.preOppositeWindow * fs)):leftSlope - 1, 2)), ...
        2, 0, -sign(leftValue));
    if peakOffsets
        alternateLeft = leftSlope - peakOffsets(1);
    else
        alternateLeft = [];
    end

    if ~isempty(alternateLeft) && (isempty(alternateRight) || abs(w(alternateLeft, 2)) >= abs(w(alternateRight, 2)))
        leftSlope = alternateLeft;
        leftValue = w(leftSlope, 2);
    elseif ~isempty(alternateRight)
        rightSlope = alternateRight;
        rightValue = w(rightSlope, 2);
    end
end

% Extend the main slopes over nearby notches of the same polarity.
leftNotches = search.modulusMaxima( ...
    flipud(w(max(1, leftSlope - round(p.prePeakWindow * fs)):leftSlope - 1, 2)), ...
    2, notchFraction * maxSlope, sign(w(leftSlope, 2)));
rightNotches = search.modulusMaxima( ...
    w(rightSlope + 1:fix(min(rightSlope + round(p.postPeakWindow * fs), size(w, 1))), 2), ...
    2, notchFraction * maxSlope, sign(w(rightSlope, 2)));

if ~isempty(leftNotches)
    leftNotches = leftSlope - leftNotches(end);
    leftSlope = leftNotches;
    leftValue = max(w(leftNotches, 2), leftValue);
end

if ~isempty(rightNotches)
    rightNotches = rightSlope + rightNotches(end);
    rightSlope = rightNotches;
    rightValue = max(rightValue, w(rightNotches, 2));
end

% The sign of the flanking slopes determines the polarity of the main wave.
positive = ~isempty(leftValue) && ~isempty(rightValue) && leftValue > 0 && rightValue < 0;
supported = true;
end


%% SIDEWAVES
function [crossing, slope, value, outerCrossing, outerSlope, outerValue] = ...
    sideWaves(qrs, mainSlope, step, positive, w, maxSlope, fs, p)
% SIDEWAVES Locate up to two deflections on one side of the main QRS wave.
%
%   [CROSSING, SLOPE, VALUE, OUTERCROSSING, OUTERSLOPE, OUTERVALUE] =
%   SIDEWAVES(QRS, MAINSLOPE, STEP, POSITIVE, W, MAXSLOPE, FS, P) searches
%   before (-1) or after (+1) the main slope. Missing deflections have
%   empty crossings. Positions are excerpt samples.
search = waveletSearch();
crossing = []; slope = []; value = [];
outerCrossing = []; outerSlope = []; outerValue = [];
if isempty(mainSlope)
    return
end

% Select direction-specific windows and amplitude thresholds.
if step < 0
    crossingWindow = p.preCrossingWindow;
    slopeWindow = p.preSlopeWindow;
    notchWindow = p.preNotchWindow;
    secondWindow = p.secondPreCrossingWindow;
    fraction = p.preFraction;
    outerFraction = p.outerPreFraction;
    maxDelay = p.maxPreDelay * fs;
    maxSpacing = p.maxPreSpacing * fs;
else
    crossingWindow = p.postCrossingWindow;
    slopeWindow = p.postSlopeWindow;
    notchWindow = p.postNotchWindow;
    secondWindow = p.secondPostCrossingWindow;
    fraction = p.postFraction;
    outerFraction = p.outerPostFraction;
    maxDelay = p.maxPostDelay * fs;
    maxSpacing = p.maxPostSpacing * fs;
end

% Only a negative main wave uses scale 2 for subsequent crossings.
crossingScale = 1;
polarity = step;
if positive
    maxDelay = round(maxDelay);
    maxSpacing = round(maxSpacing);
else
    polarity = -step;
    if step > 0
        crossingScale = 2;
    end
end

% Find a crossing from the main slope, then a slope from that crossing.
samples = outward(mainSlope, step, round(crossingWindow * fs), size(w, 1));
offset = search.zeroCrossing(w(samples, crossingScale));
if isempty(offset)
    return
end
candidate = samples(offset);
samples = [candidate outward(candidate, step, round(slopeWindow * fs), size(w, 1))];
peaks = search.modulusMaxima(w(samples, 2), 2, 0, polarity);
if isempty(peaks)
    return
end
slope = samples(peaks(1));
value = w(slope, 2);

% For a notched slope, use the outer peak and the larger magnitude.
samples = outward(slope, step, round(notchWindow * fs), size(w, 1));
peaks = search.modulusMaxima(w(samples, 2), 2, outerFraction * maxSlope, sign(value));
if ~isempty(peaks)
    slope = samples(peaks(end));
    value = sign(w(slope, 2)) * max(abs(value), abs(w(slope, 2)));
end
if polarity * value < 0 || abs(value) < fraction * maxSlope
    return
end
crossing = candidate;

% Look for an outer deflection of opposite polarity.
samples = outward(slope, step, round(secondWindow * fs), size(w, 1));
offset = search.zeroCrossing(w(samples, crossingScale));
if ~isempty(offset)
    candidate = samples(offset);
    samples = [candidate outward(candidate, step, round(slopeWindow * fs), size(w, 1))];
    peaks = search.modulusMaxima(w(samples, 2), 2, 0, -polarity);
    if ~isempty(peaks)
        outerSlope = samples(peaks(1));
        outerValue = w(outerSlope, 2);
        if polarity * outerValue <= 0 && abs(outerValue) >= outerFraction * maxSlope
            outerCrossing = candidate;
        end
    end
end

% Reject isolated crossings too far from the main mark or their neighbour.
if isempty(outerCrossing)
    if abs(crossing - qrs) > maxDelay
        crossing = [];
    end
elseif abs(outerCrossing - crossing) > maxSpacing
    outerCrossing = [];
end
end


%% OUTWARD
function samples = outward(start, step, count, limit)
% OUTWARD Return excerpt samples beyond a slope in search order.
%
%   SAMPLES = OUTWARD(START, STEP, COUNT, LIMIT) takes up to COUNT samples
%   after START in direction STEP, clipped to the interval [1, LIMIT].
last = max(1, min(limit, start + step * count));
samples = start + step:step:last;
end


%% LABELWAVES
function [Q, R, S, rPrime] = labelWaves(qrs, positive, preCrossing, preValue, ...
    outerPreCrossing, outerPreValue, postCrossing, postValue, outerPostCrossing, outerPostValue)
% LABELWAVES Assign Q, R, S and R prime around the main deflection.
%
%   [Q, R, S, RPRIME] = LABELWAVES(QRS, POSITIVE, PRECROSSING, PREVALUE,
%   OUTERPRECROSSING, OUTERPREVALUE, POSTCROSSING, POSTVALUE,
%   OUTERPOSTCROSSING, OUTERPOSTVALUE) uses the main polarity and relative
%   slope magnitudes. Absent deflections return empty positions.
Q = []; S = []; rPrime = [];

% With deflections on only one side, polarity fixes the morphology.
if isempty(preCrossing)
    if positive
        R = qrs; S = postCrossing; rPrime = outerPostCrossing;   % RSR' or RS or R
    elseif isempty(postCrossing)
        R = []; S = qrs;   % QS complex
    else
        Q = qrs; R = postCrossing; S = outerPostCrossing;   % (Q)RS
    end
    return
elseif isempty(postCrossing)
    if ~positive
        Q = outerPreCrossing; R = preCrossing; S = qrs;
    elseif ~isempty(outerPreCrossing)
        R = outerPreCrossing; S = preCrossing; rPrime = qrs;   % RSR'
    else
        Q = preCrossing; R = qrs;   % QR
    end
    return
end

% Keep the stronger outer wave, then compare it to the opposite inner wave.
if ~isempty(outerPostCrossing) && ~isempty(outerPreCrossing)
    if abs(outerPreValue) > abs(outerPostValue)
        outerPostCrossing = [];
    else
        outerPreCrossing = [];
    end
end
if ~isempty(outerPostCrossing) && abs(outerPostValue) > abs(preValue)
    if positive
        R = qrs; S = postCrossing; rPrime = outerPostCrossing;
    else
        Q = qrs; R = postCrossing; S = outerPostCrossing;
    end
    return
elseif ~isempty(outerPreCrossing) && abs(outerPreValue) > abs(postValue)
    if positive
        R = outerPreCrossing; S = preCrossing; rPrime = qrs;
    else
        Q = outerPreCrossing; R = preCrossing; S = qrs;
    end
    return
end

if ~positive
    R = preCrossing; S = qrs; rPrime = postCrossing;   % R(S)R'
elseif isempty(outerPreCrossing) && isempty(outerPostCrossing) && preCrossing == qrs
    if preValue < 0
        Q = preCrossing; R = postCrossing;
    else
        R = preCrossing; S = postCrossing;
    end
elseif isempty(outerPreCrossing) && isempty(outerPostCrossing) && postCrossing == qrs
    if postValue < 0
        R = qrs; S = postCrossing;
    else
        Q = qrs; R = postCrossing;
    end
else
    Q = preCrossing; R = qrs; S = postCrossing;   % QRS
end
end
