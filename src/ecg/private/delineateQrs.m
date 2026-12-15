function [position, lastBeat, lastAnnotation] = delineateQrs(samples, blockQrs, ...
    position, w, beatRange, p, lastAnnotation, annotationType)
% DELINEATEQRS Locate QRS morphology and reconcile the excerpt overlap.
%
%   [POSITION, LASTBEAT, LASTANNOTATION] = DELINEATEQRS(SAMPLES, BLOCKQRS,
%   POSITION, W, BEATRANGE, P, LASTANNOTATION, ANNOTATIONTYPE) locates the
%   component waves and limits for the supplied QRS times. LASTBEAT is the
%   last beat usable for the next excerpt. LASTANNOTATION is adjusted if a
%   new QRS onset overlaps the previous QRS or T.

[position, onsetPeaks] = locateQrsWaves(samples, blockQrs, position, w, beatRange, p);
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
function [position, onsetPeaks] = locateQrsWaves(recordSamples, blockQrs, position, w, beatRange, p)
% LOCATEQRSWAVES Delineate the QRS complexes of one excerpt.
%
%   [POSITION, ONSETPEAKS] = LOCATEQRSWAVES(RECORDSAMPLES, BLOCKQRS, POSITION,
%   W, BEATRANGE, P) labels the QRS deflections and their boundaries.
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
%        factor Kq (Q wave) or Kron (R/S first), Ks (S last) or Kroff (R/R'
%        last). Waves too far from the onset/end are dropped and the
%        onset/end recomputed (firstwaverestriction, Qwaverestriction,
%        Rwaverestriction, Rprimarestriction1, Srestriction1,
%        Srestriction2).
%
%   Inputs include recordSamples (recording sample for each row of w),
%   blockQrs (beat positions in w), position (recording fiducials),
%   w (excerpt wavelets), beatRange ([first last] beat numbers) and p.
%   Outputs: the QRS limits and Q, R, S and R prime in record samples,
%   plus the scale-2 wavelet slope used to locate each QRS onset.
%
%   Both R prime offset checks use Rprimarestriction1.
search = waveletSearch();
fs = p.freq;

% Search windows and amplitude thresholds around the main QRS deflection.
qrsHalfWindow = p.qrsHalfWindow;
qrsOnsetWindow = p.qrsOnsetWindow;
qrsOffsetWindow = p.qrsOffsetWindow;

prePeakWindow = p.prePeakWindow;
preCrossingWindow = p.preCrossingWindow;
peakBeforeCrossingWindow = p.peakBeforeCrossingWindow;
preNotchWindow = peakBeforeCrossingWindow;
secondPreCrossingWindow = peakBeforeCrossingWindow;
peakBeforeSecondCrossingWindow = peakBeforeCrossingWindow;

postPeakWindow = p.postPeakWindow;
postCrossingWindow = p.postCrossingWindow;
peakAfterCrossingWindow = p.peakAfterCrossingWindow;
postNotchWindow = p.qrsHalfWindow;
secondPostCrossingWindow = postCrossingWindow;
peakAfterSecondCrossingWindow = peakAfterCrossingWindow;

maxPreDelay = p.farza;
maxPreSpacing = p.farzaa;
maxPostDelay = p.farzp;
maxPostSpacing = p.farzpp;

maxOnsetDelay = p.firstwaverestriction;
maxQDelay = p.Qwaverestriction;
maxRDelay = p.Rwaverestriction;
maxOffsetFromQrs = p.Rprimarestriction1;
maxOffsetFromRPrime = p.Rprimarestriction1;   % legacy: p.Rprimarestriction2 is not used
maxSEndFromQrs = p.Srestriction1;
maxSEndFromS = p.Srestriction2;

notchFraction = p.umbral;
postFraction = p.umbral1p;
preFraction = p.umbral1a;
outerPreFraction = p.umbral2a;
outerPostFraction = p.umbral2p;

Kron = p.Kron;
Kroff = p.Kroff;
Kq = p.Kq;
Ks = p.Ks;
% Keep fiducials in excerpt samples until all beats have been delineated.
missing = nan(1, numel(blockQrs));
blockMarks = struct('QRSon', missing, 'Q', missing, 'R', missing, 'Rprima', missing, ...
    'S', missing, 'QRSoff', missing);
onsetPeaks = missing;
for i = 1:length(blockQrs)
    qrs = blockQrs(i);
    Q = []; S = []; rPrime = []; outerPreCrossing = []; postCrossing = []; outerPostCrossing = [];
    % Round the window samples after clipping both limits to the excerpt.
    slopeSamples = max(qrs - qrsHalfWindow * fs, 1):min(size(w, 1), qrs + qrsHalfWindow * fs);
    maxSlope = max(abs(w(round(slopeSamples), 2)));

    % Locate the slopes flanking the main QRS mark at scale 2.
    leftSlope = search.adjacentExtremum('before', w(max(qrs-round(qrsHalfWindow * fs), 1):qrs, 2), qrs);
    rightSlope = ...
        search.adjacentExtremum('after', w(qrs:min(size(w, 1), qrs+round(qrsHalfWindow * fs)), 2), qrs);
    % Padding cannot establish the pair of slopes that labels QRS deflections.
    support = p.waveletSupport(:, 2);
    if qrs < support(1) || qrs > support(2) || ...
            (isempty(leftSlope) && qrs - round(qrsHalfWindow * fs) < support(1)) || ...
            (isempty(rightSlope) && qrs + round(qrsHalfWindow * fs) > support(2))
        continue;
    end
    leftValue = w(leftSlope, 2);   % Amplitudes of leftSlope and rightSlope at scale 2
    rightValue = w(rightSlope, 2);

    % For same-sign slopes, look on both sides for an opposite slope.
    if (sign(leftValue) == sign(rightValue))
        peakOffsets = search.modulusMaxima( ...
            w(rightSlope + 1:min(rightSlope + round(qrsHalfWindow * fs), size(w, 1)), 2), ...
            2, 0, -sign(rightValue));
        if peakOffsets
            alternateRight = rightSlope + peakOffsets(1);
        else
            alternateRight = [];
        end

        peakOffsets = search.modulusMaxima( ...
            flipud(w(max(1, leftSlope - round(prePeakWindow * fs)):leftSlope - 1, 2)), ...
            2, 0, -sign(leftValue));
        if peakOffsets
            alternateLeft = rightSlope - peakOffsets(1);
        else
            alternateLeft = [];
        end

        if isempty(alternateRight)
            if isempty(alternateLeft)
                % Nothing
            else
                leftSlope = alternateLeft; leftValue = w(alternateLeft, 2);
            end
        else
            if isempty(alternateLeft)
                rightSlope = alternateRight; rightValue = w(alternateRight, 2);
            else
                if abs(w(alternateRight, 2)) > abs(w(alternateLeft, 2))
                    rightSlope = alternateRight;
                    rightValue = w(alternateRight, 2);
                else
                    leftSlope = alternateLeft;
                    leftValue = w(alternateLeft, 2);
                end
            end
        end

    end

    % Extend the main slopes over nearby notches of the same polarity.
    leftNotches = search.modulusMaxima( ...
        flipud(w(max(1, leftSlope - round(prePeakWindow * fs)):leftSlope - 1, 2)), ...
        2, notchFraction * maxSlope, sign(w(leftSlope, 2)));
    rightNotches = search.modulusMaxima( ...
        w(rightSlope + 1:fix(min(rightSlope + round(postPeakWindow * fs), size(w, 1))), 2), ...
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

    if ~isempty(leftValue) && ~isempty(rightValue) && leftValue > 0 && rightValue < 0
        crossing = ...
            search.zeroCrossing(flipud(w(max(1, leftSlope - round(preCrossingWindow * fs)):leftSlope - 1, 1)));
        preCrossing = leftSlope - crossing;
        if ~isempty(preCrossing)
            peakOffsets = search.modulusMaxima( ...
                flipud(w(max(1, preCrossing - round(peakBeforeCrossingWindow * fs)):preCrossing, 2)), ...
                2, 0, -1);
            if peakOffsets
                preSlope = preCrossing - peakOffsets(1) + 1;
            else
                preSlope = [];
            end
            preValue = w(preSlope, 2);

            % For a notched slope, use the outer peak and the larger magnitude.
            peakOffsets = search.modulusMaxima( ...
                flipud(w(max(1, preSlope - round(preNotchWindow * fs)):preSlope - 1, 2)), ...
                2, outerPreFraction * maxSlope, sign(w(preSlope, 2)));
            if ~isempty(peakOffsets)
                peakOffsets = preSlope - peakOffsets(end);
                preSlope = peakOffsets;
                preValue = sign(w(peakOffsets, 2)) * max(abs(preValue), abs(w(peakOffsets, 2)));
            end

            if isempty(preSlope) || preValue > 0 || abs(preValue) < preFraction * maxSlope
                preCrossing = [];
            end

            if ~isempty(preCrossing)
                % Look for a second crossing before the first deflection.

                crossing = ...
                    search.zeroCrossing(flipud(w(max(1, preSlope - round(secondPreCrossingWindow * fs)):preSlope - 1, 1)));
                outerPreCrossing = preSlope - crossing;

                if ~isempty(outerPreCrossing)
                    peakOffsets = search.modulusMaxima( ...
                        flipud(w(max(1, outerPreCrossing - round(peakBeforeSecondCrossingWindow * fs)):outerPreCrossing, 2)), ...
                        2, 0, +1);
                    if peakOffsets
                        outerPreSlope = outerPreCrossing - peakOffsets(1) + 1;
                    else
                        outerPreSlope = [];
                    end
                    outerPreValue = w(outerPreSlope, 2);
                    if isempty(outerPreSlope) || outerPreValue < 0 || abs(outerPreValue) < outerPreFraction * maxSlope
                        outerPreCrossing = [];
                    end
                end
            end
        end

        % Repeat the search after the main wave for later QRS deflections.
        crossing = ...
            search.zeroCrossing(w(rightSlope + 1:min(size(w, 1), rightSlope + round(postCrossingWindow * fs)), 1));
        postCrossing = rightSlope + crossing;
        if ~isempty(postCrossing)
            peakOffsets = search.modulusMaxima( ...
                w(postCrossing:min(size(w, 1), postCrossing + round(peakAfterCrossingWindow * fs)), 2), ...
                2, 0, +1);
            if peakOffsets
                postSlope = postCrossing + peakOffsets(1) - 1;
            else
                postSlope = [];
            end
            postValue = w(postSlope, 2);

            % Use the outer slope of a notch and retain the larger magnitude.
            peakOffsets = search.modulusMaxima( ...
                w(postSlope + 1:min(size(w, 1), postSlope + round(postNotchWindow * fs)), 2), ...
                2, outerPostFraction * maxSlope, sign(w(postSlope, 2)));
            if ~isempty(peakOffsets)
                peakOffsets = postSlope + peakOffsets(end);
                postSlope = peakOffsets;
                postValue = sign(w(peakOffsets, 2)) * max(abs(postValue), abs(w(peakOffsets, 2)));
            end

            if isempty(postSlope) || postValue < 0 || abs(postValue) < postFraction * maxSlope
                postCrossing = [];
            end
            if ~isempty(postCrossing)
                crossing = ...
                    search.zeroCrossing(w(postSlope + 1:min(size(w, 1), postSlope + round(secondPostCrossingWindow * fs)), 1));
                outerPostCrossing = postSlope + crossing;
                if ~isempty(outerPostCrossing)   % and next peak after zero crossing
                    peakOffsets = search.modulusMaxima( ...
                        w(outerPostCrossing:min(size(w, 1), outerPostCrossing + round(peakAfterSecondCrossingWindow * fs)), 2), ...
                        2, 0, -1);
                    if peakOffsets
                        outerPostSlope = outerPostCrossing + peakOffsets(1) - 1;
                    else
                        outerPostSlope = [];
                    end

                    outerPostValue = w(outerPostSlope, 2);
                    if isempty(outerPostSlope) || outerPostValue > 0 || abs(outerPostValue) < outerPostFraction * maxSlope
                        outerPostCrossing = [];
                    end
                end
            end
        end

        % Reject isolated crossings too far from the main mark or their neighbour.
        if (isempty(outerPreCrossing)) & (qrs - preCrossing) > round(maxPreDelay * fs)
            preCrossing = [];
        end

        if ~isempty(outerPreCrossing) & (preCrossing - outerPreCrossing) > round( maxPreSpacing * fs)
            outerPreCrossing = [];
        end

        if isempty(outerPostCrossing) & (postCrossing - qrs) > round(maxPostDelay * fs)
            postCrossing = [];
        end
        if ~isempty(outerPostCrossing) & (outerPostCrossing - postCrossing) > round(maxPostSpacing * fs)
            outerPostCrossing = [];
        end

        % Label the deflections around a positive main wave.
        if isempty(preCrossing)
            R = qrs; S = postCrossing; rPrime = outerPostCrossing;   % RSR' or RS or R

        elseif isempty(postCrossing)
            if ~isempty(outerPreCrossing)
                R = outerPreCrossing; S = preCrossing; rPrime = qrs;   % RSR'
            else
                Q = preCrossing; R = qrs;   % QR
            end
        else
            if (~isempty(outerPostCrossing)) && (~isempty(outerPreCrossing))
                if (abs(outerPreValue) > abs(outerPostValue))   % Discard the weaker outer wave.
                    outerPostCrossing = [];
                else
                    outerPreCrossing = [];
                end
            end
            % Now there are no more than 4 possible waves
            if ~isempty(outerPostCrossing) && (isempty(outerPreCrossing))
                if abs(outerPostValue) > abs(preValue)
                    R = qrs; S = postCrossing; rPrime = outerPostCrossing;   % RSR'
                else
                    Q = preCrossing; R = qrs; S = postCrossing;   % QRS
                end
            elseif ~isempty(outerPreCrossing) && isempty(outerPostCrossing)
                if abs(outerPreValue) > abs(postValue)
                    R = outerPreCrossing; S = preCrossing; rPrime = qrs;   % RSR'
                else
                    Q = preCrossing; R = qrs; S = postCrossing;   % QRS
                end
            elseif preCrossing ~= qrs && postCrossing ~= qrs
                Q = preCrossing; R = qrs; S = postCrossing;   % QRS
            else
                if preCrossing == qrs
                  if preValue < 0
                     Q = preCrossing; R = postCrossing;
                  else
                     R = preCrossing; S = postCrossing;
                  end
                else
                    if postValue < 0
                        R = qrs; S = postCrossing;
                    else
                        Q = qrs; R = postCrossing;
                    end
                end
            end

        end
        % For a negative main wave, reverse the expected slope signs.
    else   % Negative QRS: Qrs qrS QS

        crossing = ...
            search.zeroCrossing(flipud(w(max(1, leftSlope - round(preCrossingWindow * fs)):leftSlope - 1, 1)));
        preCrossing = leftSlope - crossing;
        if ~isempty(preCrossing)
            peakOffsets = search.modulusMaxima( ...
                flipud(w(max(1, preCrossing - round(peakBeforeCrossingWindow * fs)):preCrossing, 2)), ...
                2, 0, +1);
            if peakOffsets
                preSlope = preCrossing - peakOffsets(1) + 1;
            else
                preSlope = [];
            end
            preValue = w(preSlope, 2);

            % Check for a notch on the preceding slope.
            peakOffsets = search.modulusMaxima( ...
                flipud(w(max(1, preSlope - round(preNotchWindow * fs)):preSlope - 1, 2)), ...
                2, outerPreFraction * maxSlope, sign(w(preSlope, 2)));
            if ~isempty(peakOffsets)
                peakOffsets = preSlope - peakOffsets(end);
                preSlope = peakOffsets;
                preValue = sign(w(peakOffsets, 2)) * max(abs(preValue), abs(w(peakOffsets, 2)));
            end

            if isempty(preSlope) || preValue < 0 || abs(preValue) < preFraction * maxSlope
                preCrossing = [];
            end
            if ~isempty(preCrossing)

                crossing = ...
                    search.zeroCrossing(flipud(w(max(1, preSlope - round(secondPreCrossingWindow * fs)):preSlope - 1, 1)));
                outerPreCrossing = preSlope - crossing;
                if ~isempty(outerPreCrossing)
                    peakOffsets = search.modulusMaxima( ...
                        flipud(w(max(1, outerPreCrossing - round(peakBeforeSecondCrossingWindow * fs)):outerPreCrossing, 2)), ...
                        2, 0, -1);
                    if peakOffsets
                        outerPreSlope = outerPreCrossing - peakOffsets(1) + 1;
                    else
                        outerPreSlope = [];
                    end
                    outerPreValue = w(outerPreSlope, 2);

                    if isempty(outerPreSlope) || outerPreValue > 0 || abs(outerPreValue) < outerPreFraction * maxSlope
                        outerPreCrossing = [];
                    end
                end
            end
        end

        % For a negative main wave, locate subsequent crossings on scale 2.
        crossing = ...
            search.zeroCrossing(w(rightSlope + 1:min(size(w, 1), rightSlope + round(postCrossingWindow * fs)), 2));
        if ~isempty(rightSlope) && ~isempty(crossing)
        postCrossing = rightSlope + crossing;
        end

        if ~isempty(postCrossing)
            peakOffsets = search.modulusMaxima( ...
                w(postCrossing:min(size(w, 1), postCrossing + round(peakAfterCrossingWindow * fs)), 2), ...
                2, 0, -1);
            if peakOffsets
                postSlope = postCrossing + peakOffsets(1) - 1;
            else
                postSlope = [];
            end
            postValue = w(postSlope, 2);

            % Check for a notch on the following slope.

            % This notch search can extend beyond the current beat.
            peakOffsets = search.modulusMaxima( ...
                w(postSlope + 1:min(size(w, 1), postSlope + round(postNotchWindow * fs)), 2), ...
                2, outerPostFraction * maxSlope, sign(w(postSlope, 2)));
            if ~isempty(peakOffsets)
                peakOffsets = postSlope + peakOffsets(end);
                postSlope = peakOffsets;
                postValue = sign(w(peakOffsets, 2)) * max(abs(postValue), abs(w(peakOffsets, 2)));
            end

            if isempty(postSlope) || postValue > 0 || abs(postValue) < postFraction * maxSlope
                postCrossing = [];
            end
            if ~isempty(postCrossing)
                crossing = ...
                    search.zeroCrossing(w(postSlope + 1:min(size(w, 1), postSlope + round(secondPostCrossingWindow * fs)), 2));
                outerPostCrossing = postSlope + crossing;
                if ~isempty(outerPostCrossing)
                    peakOffsets = search.modulusMaxima( ...
                        w(outerPostCrossing:min(size(w, 1), outerPostCrossing + round(peakAfterSecondCrossingWindow * fs)), 2), ...
                        2, 0, +1);
                    if peakOffsets
                        outerPostSlope = outerPostCrossing + peakOffsets(1) - 1;
                    else
                        outerPostSlope = [];
                    end

                    outerPostValue = w(outerPostSlope, 2);
                    if isempty(outerPostSlope) || outerPostValue < 0 || abs(outerPostValue) < outerPostFraction * maxSlope
                        outerPostCrossing = [];
                    end
                end
            end
        end

        % Reject isolated crossings too far from the main mark or their neighbour.
        if (isempty(outerPreCrossing)) & (qrs - preCrossing) > maxPreDelay * fs
            preCrossing = [];
        end
        if ~isempty(outerPreCrossing) & (preCrossing - outerPreCrossing) > maxPreSpacing * fs
            outerPreCrossing = [];
        end

        if isempty(outerPostCrossing) & (postCrossing - qrs) > maxPostDelay * fs
            postCrossing = [];
        end
        if ~isempty(outerPostCrossing) & (outerPostCrossing - postCrossing) > maxPostSpacing * fs
            outerPostCrossing = [];
        end

        % Label the deflections around a negative main wave.

        if isempty(preCrossing)
            Q = qrs; R = postCrossing; S = outerPostCrossing;   % (Q)RS
            if (isempty(postCrossing) && isempty(outerPostCrossing))   % no waves before nor after
                Q = []; S = qrs; end   % QS complex
        elseif isempty(postCrossing)
            Q = outerPreCrossing; R = preCrossing; S = qrs;
        else
            if (~isempty(outerPostCrossing)) && (~isempty(outerPreCrossing))
                if (abs(outerPreValue) > abs(outerPostValue))
                    outerPostCrossing = [];
                else
                    outerPreCrossing = [];
                end
            end
            % now there are not more than 4 possible waves
            if ~isempty(outerPostCrossing)
                if abs(outerPostValue) > abs(preValue)
                    Q = qrs; R = postCrossing; S = outerPostCrossing;   % (Q)RS
                else
                    R = preCrossing;   % R(S)R'
                    S = qrs;
                    rPrime = postCrossing;
                end
            elseif ~isempty(outerPreCrossing)
                if abs(outerPreValue) > abs(postValue)
                    Q = outerPreCrossing; R = preCrossing; S = qrs;
                else
                    R = preCrossing; S = qrs; rPrime = postCrossing;   % R(S)R'
                end
            else
                R = preCrossing; S = qrs; rPrime = postCrossing;   % R(S)R'
            end

        end

    end

    onsetFactor = Kq;   % constants used for onset and offset detection
    offsetFactor = Ks;

    % Identify the first wave in the complex

    if ~isempty(Q)
        firstWave = Q;
    elseif ~isempty(R)
        firstWave = R; onsetFactor = Kron;
    else
        firstWave = S;
        onsetFactor = Kron;
    end

    % Identify the last wave in the complex
    if ~isempty(rPrime)
        lastWave = rPrime; offsetFactor = Kroff;
    elseif ~isempty(S)
        lastWave = S;
    else
        lastWave = R;
        offsetFactor = Kroff;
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
            onsetFactor, p.waveletSupport(:, 2));

    % Recheck the morphology if the onset is too far from Q or R.
    if ~isempty(Q) && ~isempty(firstWave) && firstWave == Q && Q ~= qrs
        if ((qrs - onsetLimit) >= maxOnsetDelay * fs) || (Q - onsetLimit >= maxQDelay * fs)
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
                w(max(1, onsetSlope - round(qrsOnsetWindow * fs)):onsetSlope, 2), Kron, ...
                    p.waveletSupport(:, 2));
            Q = [];
        end
    end

    if ~isempty(R) && ~isempty(firstWave) && ~isempty(lastWave) && ...
            firstWave == R && lastWave ~= R && qrs ~= R
        if ((qrs - onsetLimit) > maxOnsetDelay * fs) || (R - onsetLimit >= maxRDelay * fs)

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
                w(max(1, onsetSlope - round(qrsOnsetWindow * fs)):onsetSlope, 2), Ks, p.waveletSupport(:, 2));

        end
    end

    % Trace the offset forwards from the last slope.

    [qrsOffset, offsetLimit] = search.waveBoundary('offset', offsetSlope, ...
        w(offsetSlope:min(size(w, 1), offsetSlope + round(qrsOffsetWindow * fs)), 2), ...
            offsetFactor, p.waveletSupport(:, 2));

    % Recheck the final deflection if the offset is too far from R prime or S.
    if ~isempty(rPrime) && ~isempty(lastWave) && lastWave == rPrime && rPrime ~= qrs
        if ((offsetLimit - qrs) > maxOffsetFromQrs * fs) || (offsetLimit - rPrime > maxOffsetFromRPrime * fs)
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
                    offsetFactor, p.waveletSupport(:, 2));
            rPrime = [];
        end
    end
    if ~isempty(S) && ~isempty(lastWave) && ~isempty(firstWave) && ...
            lastWave == S && firstWave ~= S && S ~= qrs
        if ((offsetLimit - qrs) > maxSEndFromQrs * fs) || (offsetLimit - S > maxSEndFromS * fs)
            lastWave = R;
            if (lastWave == qrs)
                offsetSlope = rightSlope;
            elseif (lastWave == postCrossing)
                offsetSlope = postSlope;
            elseif (lastWave == outerPostCrossing)
                offsetSlope = outerPostSlope;
            end
            qrsOffset = search.waveBoundary('offset', offsetSlope, ...
                w(offsetSlope:min(size(w, 1), offsetSlope + round(qrsOffsetWindow * fs)), 2), Kroff, p.waveletSupport(:, 2));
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
