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
%   Missing fiducials are NaN. A finite QRS mark can still yield P, QRS
%   boundaries and T when no R is identifiable.
%
%   FIDUCIALS = WAVEDEL(ECG, FS, BEATTIMES, WAVELETS) reuses the wavelets
%   returned by WAVEDET on the same ECG and sampling frequency.
%
%   FIDUCIALS = WAVEDEL(..., 'RefineQRS', false) keeps the supplied sample
%   positions. By default the marks are realigned to the principal QRS
%   deflection when its wavelet slopes can be identified.
%
%   Example:
%     [~, qrsTimes, wavelets] = wavedet(ecg, fs);
%     fiducials = wavedel(ecg, fs, qrsTimes, wavelets);
%     qt = fiducials.tWaveOffsetTimes - fiducials.qrsOnsetTimes;
%
%   See also WAVEDET, PANTOMPKINS


narginchk(3, 6);
nargoutchk(0, 1);

parser = inputParser;
addWaveletInputs(parser, mfilename);
addRequired(parser, 'beatTimes', @(x) isnumeric(x) && isreal(x) && ...
    (isvector(x) || isequal(size(x), [0 0])) && ~any(isinf(x(:))));
addOptional(parser, 'wavelets', [], @(x) isequal(x, []) || (isstruct(x) && isscalar(x)));
addParameter(parser, 'RefineQRS', true, @(x) islogical(x) && isscalar(x));
parse(parser, ecg, fs, beatTimes, varargin{:});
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

[wavelets, p] = prepareWavelets(ecg, fs, true, wavelets);
if parser.Results.RefineQRS
    beatSamples(valid) = refineWaveletMarks(beatSamples(valid), wavelets, p);
end

% Restart beat history at each missing mark, keeping the ECG continuous.
changes = diff([false; valid; false]);
starts = find(changes == 1);
stops = find(changes == -1) - 1;
for run = 1:numel(starts)
    rows = starts(run):stops(run);
    [marks, ~, rowToMark] = unique(beatSamples(rows));
    [position, processed] = delineateBeats(wavelets, p, marks);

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
function [position, processed] = delineateBeats(wavelets, p, marks)
% DELINEATEBEATS Delineate a consecutive run of supplied QRS marks.
%
%   [POSITION, PROCESSED] = DELINEATEBEATS(WAVELETS, P, MARKS) locates the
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
    first = max(ceil(fs * p.firstmin), firstNewSample - block.first + 1 - ceil(fs));
    local = marks - block.first + 1;
    indices = find(local >= first & local > p.pwaveout * fs & ...
        block.last - marks >= p.twaveout * fs);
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
    w = block.coefficients;

    [position, lastBeat, lastAnnotation] = delineateQrs(samples, blockQrs, ...
        position, w, beatRange, p, lastAnnotation, annotationType);

    % Delineate T before P so a preceding T can limit the P search.
    position = delineateTWaves(samples, blockQrs, position, w, beatRange, p);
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
    position = delineatePWaves(samples, blockQrs, position, w, beatRange, lastAnnotation, p);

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
    coefficients = block.coefficients;
    if leftPadding > 0 || rightPadding > 0
        coefficients = [nan(leftPadding,5); block.coefficients; nan(rightPadding,5)];
    end
    rows = firstRow:lastRow;
    refined(rows) = refineQrs(marks(rows) - offset, coefficients, wavelets.fs, p) + offset;
    firstRow = lastRow + 1;
end
end


%% REFINEQRS
function q = refineQrs(qrs, w, fs, p)
% REFINEQRS Locate the main QRS wavelet zero crossing near each supplied mark.
%
%   Q = REFINEQRS(QRS, W, FS, P) pairs opposite slopes on scale 3, follows
%   them to scales 2 and 1, and selects the first crossing on scale 1. If
%   a candidate fails, keep the supplied sample. W is aligned with QRS.

qrs = double(qrs(:));
n = numel(qrs);
N = size(w, 1);
q = qrs;


halfWindow = round(p.refinementHalfWindow * fs);
crossingWindow = ceil(p.timelapthr * fs);
searchRadius = ceil(p.nghbhd * fs);

for k = 1:n
    a = max(1, qrs(k) - halfWindow);
    b = min(N, qrs(k) + halfWindow);
    if b - a < 2

        continue
    end
    % Pair the strongest scale-3 slope with a nearby slope of opposite sign.
    seg = w(a:b, 3);
    ext = modulusMaxima(seg, 2, 0, 0);               % modulus maxima at scale 2^3
    ext = ext(~isnan(seg(ext)));
    if numel(ext) < 2

        continue
    end
    ext = ext + a - 1;                        % record samples
    [~, i1] = max(abs(w(ext, 3)));
    e1 = ext(i1);
    s1 = sign(w(e1, 3));
    partners = ext(sign(w(ext, 3)) == -s1 & abs(ext - e1) <= crossingWindow);
    if isempty(partners)

        continue
    end
    [~, i2] = max(abs(w(partners, 3)));
    pair = sort([e1, partners(i2)]);

    % Follow both slopes to scale 1 and locate their zero crossing.
    m1 = zeros(1, 2);
    for j = 1:2
        s = sign(w(pair(j), 3));
        m2 = follow(w(:, 2), pair(j), s, searchRadius);
        m1(j) = follow(w(:, 1), m2, s, searchRadius);
    end
    if m1(2) <= m1(1)

        continue
    end
    z = zeroCrossing(w(m1(1):min(m1(1) + crossingWindow, N), 1));
    if isempty(z) || isnan(w(m1(1), 1))

        continue
    end
    q(k) = z + m1(1) - 1;
end
end

%% FOLLOW
function m = follow(x, pos, s, searchRadius)
% FOLLOW Track a modulus maximum to the next finer wavelet scale.
%
%   M = FOLLOW(X, POS, S, SEARCHRADIUS) selects the strongest maximum of sign S
%   in POS +/- SEARCHRADIUS, retaining POS when none is found.
a = max(1, pos - searchRadius);
b = min(numel(x), pos + searchRadius);
seg = x(a:b);
c = modulusMaxima(seg, 2, 0, s);
c = c(~isnan(seg(c)));
if isempty(c)
    m = pos;
else
    [~, i] = max(abs(seg(c)));
    m = c(i) + a - 1;
end
end


%% DELINEATETWAVES
function position = delineateTWaves(recordSamples, blockQrs, position, w, beatRange, p)
% DELINEATETWAVES Delineate the T waves of one excerpt.
%
%   POSITION = DELINEATETWAVES(RECORDSAMPLES, BLOCKQRS, POSITION, W, BEATRANGE, P)
%   adds T peaks and boundaries in recording samples to POSITION.
%
%   For each beat (Martinez et al. 2004, sec. II-D, step 3):
%     1. Search window after the QRS: from max(minTDelayAfterQrs after qrs,
%        minTDelayAfterS after S, QRSoff) to tWindowEndFactor * RR (or tWindowEndFactor
%        s if RR <= 1 s), limited to the next beat minus
%        min(40% RR, tMarginBeforeNextQrs). RR is exponentially averaged
%        (rrWeights) when it is within [minRrRatio, maxRrRatio] of
%        the previous one.
%     2. Largest positive and negative modulus maxima of W(:,scale) in the
%        window. There is a T wave if one of them exceeds tDetectionFraction times
%        the RMS of W(:,scale) in the RR and the window is longer than
%        minTWindow; otherwise the same is tried at scale2 (delineateFallbackTWave).
%     3. Opposite maxima before/after the main one are significant if
%        larger than secondaryPeakFraction times it and closer than maxTPeakSeparation;
%        if both exist, the smaller is dropped unless larger than
%        secondaryPeakFraction * biphasicTFactor times the main one (biphasic T).
%     4. T peak (and T') at the zero crossings of W(:,crossingScale)
%        between the maxima for upright, inverted and biphasic waves.
%     5. T onset / end: waveBoundary on W(:,scale) from the first
%        / last maximum, within tBoundaryWindow, thresholds Kton / Ktoff; the
%        end is limited to the window.
%
%   Inputs as locateQrsWaves; uses position.qrs, S and QRSoff of the
%   beats. Outputs Ton, T, Tprima and Toff in record samples.
%
%   Uses the twavef and t5 wavelet morphology rules.
fs = p.freq;

% Window limits, amplitude thresholds and scales for the T-wave search.
Kton=p.Kton;
Ktoff=p.Ktoff;
tDetectionFraction = p.tDetectionFraction;
secondaryPeakFraction = p.secondaryPeakFraction;
minRrRatio=p.minRrRatio;
maxRrRatio=p.maxRrRatio;
rrWeights=p.rrWeights;
minTDelayAfterQrs= p.minTDelayAfterQrs;
minTDelayAfterS=p.minTDelayAfterS;
tMarginBeforeNextQrs=p.tMarginBeforeNextQrs;
tWindowEndFactor= p.tWindowEndFactor;
scale=p.scale;
scale2=p.scale2;
crossingScale=p.crossingScale;
minTWindow=p.minTWindow;   % sec
maxTPeakSeparation= p.maxTPeakSeparation;   % sec
biphasicTFactor=p.biphasicTFactor;   % extra criteria
tBoundaryWindow=p.tBoundaryWindow;

% Seed the RR estimate from this excerpt or the previous detected beats.
if length(blockQrs)>1
    previousRr = blockQrs(2)-blockQrs(1);
else
    detectedBeats=find(position.qrs~=0);
    if length(detectedBeats)>1
        previousRr= diff(position.qrs(detectedBeats(end-1):detectedBeats(end)));
    else
        previousRr=fs;
    end
end

% for the case in which the first RR is very wrong
if previousRr<minRrRatio*fs || previousRr>maxRrRatio*fs
    previousRr=minRrRatio*fs;
end

T = []; Tprima=[]; onsetSlope=[]; offsetSlope=[]; Ton=[]; Toff=[];

for i = 1:length(blockQrs)   % For each beat
    % Adapt the T-wave window to the recent RR interval and nearby QRS marks.
    if (i>1)
        if (maxRrRatio*previousRr>(blockQrs(i)-blockQrs(i-1)))&&(blockQrs(i)-blockQrs(i-1)>minRrRatio*previousRr)
            smoothedRr = rrWeights(1)*previousRr + rrWeights(2)*(blockQrs(i)-blockQrs(i-1));   % Exponentially averaged RR new value
        else
            smoothedRr = previousRr;   % Exponentially averaged RR old value
        end
    else   % Only for the first in each segment of the ECG
        smoothedRr = previousRr;
    end
    previousRr = smoothedRr;   % For next segment
    startOffset = round(minTDelayAfterQrs*fs);


    if ~isempty(position.S(i+beatRange(1)-1))
        startOffset = max(startOffset, position.S(i+beatRange(1)-1)-recordSamples(1)+1-blockQrs(i)+round(minTDelayAfterS*fs));
    end

    if smoothedRr <= fs && i~=length(blockQrs) && (maxRrRatio*previousRr>(blockQrs(i+1)-blockQrs(i)))&&(blockQrs(i+1)-blockQrs(i)>minRrRatio*previousRr)
        endOffset = round(tWindowEndFactor*fs);   % End of window
    else
        endOffset = round(smoothedRr*tWindowEndFactor);
    end

    if i~=length(blockQrs)
        endOffset = min(endOffset,blockQrs(i+1)-blockQrs(i)-min(round((blockQrs(i+1)-blockQrs(i))*0.4),round(tMarginBeforeNextQrs*fs)));
    elseif i~=1
        endOffset = min(endOffset,blockQrs(i)-blockQrs(i-1)-round(tMarginBeforeNextQrs*fs));
    elseif length(detectedBeats)>1
        endOffset = min(endOffset,diff(position.qrs(detectedBeats(end-1):detectedBeats(end)))-round(tMarginBeforeNextQrs*fs));
    end

    % The T-wave window starts after QRS offset when it is available.
    if isempty(position.QRSoff(i+beatRange(1)-1))   % Should never happen, but...
        windowStart = min(startOffset + blockQrs(i),length(w));
    else
        windowStart = min(max(startOffset + blockQrs(i), position.QRSoff(i+beatRange(1)-1)-recordSamples(1)+1+1),length(w));
    end

    windowEnd = max(1,min(endOffset + blockQrs(i),length(w)));

    % Positive maxima and negative minima in the window
    maxpos = windowStart + modulusMaxima(w(windowStart+1:windowEnd,scale),2,0,+1);
    minpos = windowStart + modulusMaxima(w(windowStart+1:windowEnd,scale),2,0,-1);
    [maxim, ind] = max(w(maxpos,scale));   % The biggest of the positive
    maxpos = maxpos(ind);
    [minim, ind] = min(w(minpos,scale));   % The biggest of the negative
    minpos = minpos(ind);

    if isempty(maxpos)   % If no local positive maximum
        % The maximum will be the first
        % or the last sample
        if (w(windowStart,scale)>=w(windowEnd,scale)) && w(windowStart,scale)>0
            maxpos = windowStart; maxim = w(maxpos,scale);
        elseif (w(windowEnd,scale)>=w(windowStart,scale)) && w(windowEnd,scale)>0
            maxpos = windowEnd; maxim = w(maxpos,scale);
        end
    end
    if isempty(minpos)
        % the minimum will be the first
        % or the last sample
        if (w(windowStart,scale)<=w(windowEnd,scale)) && w(windowStart,scale)<0
            minpos = windowStart; minim = w(minpos,scale);
        elseif (w(windowEnd,scale)<=w(windowStart,scale)) && w(windowEnd,scale)<0
            minpos = windowEnd; minim = w(minpos,scale);
        end
    end

    absmax = abs(maxim);
    absmin = abs(minim);

    if i<length(blockQrs)
        referenceAmplitude = sqrt(mean(w(blockQrs(i):blockQrs(i+1),scale).^2));
    else
        referenceAmplitude = sqrt(mean(w(blockQrs(i):end,scale).^2));
    end

    hasTWave = ((absmax>tDetectionFraction*referenceAmplitude)|(absmin>tDetectionFraction*referenceAmplitude));
    if isempty(hasTWave)
        hasTWave = 0;
    end

    if windowEnd-windowStart<(minTWindow*fs) || isnan(hasTWave)   % window shorter than minTWindow: no T wave
        hasTWave =0;
    end

    % The order of the significant slopes determines T polarity and any second peak.
    if hasTWave
        if absmax >= absmin   % the greatest modulus maximum is the maximum
            % Now we search the two minima nearest to maxpos, one before and one after
            minapos = max(modulusMaxima(w(windowStart+1:maxpos-1,scale),2,0,-1));
            minapos = windowStart + minapos;   % Position of the negative minimum before the maximum
            if isempty(minapos) && (maxpos ~= windowStart) && (w(windowStart,scale)<0)
                minapos = windowStart;   % If no local minimum before the maximum, take the first sample
            end
            minppos = min(modulusMaxima(w(maxpos+1:windowEnd,scale),2,0,-1));
            minppos = maxpos + minppos;   % Position of the positive maximum after the minimum
            if isempty(minppos) && (maxpos ~= windowEnd) && (w(windowEnd,scale)<0)
                minppos = windowEnd;   % If no local minimum after the maximum, take the last sample
            end

            mina = abs(w(minapos,scale));   % Amplitude of minimum before maximum
            minp = abs(w(minppos,scale));   % Amplitude of minimum after maximum

            if (mina < secondaryPeakFraction*absmax)   % If mina is not big enough
                mina =[];   % forget it

            elseif (maxpos-minapos>maxTPeakSeparation*fs)   % or if ther are more than maxTPeakSeparation sec to maxpos
                mina = [];
            end
            if (minp < secondaryPeakFraction*absmax)   % If minp is not big enough
                minp =[];   % forget it
            elseif (minppos-maxpos>maxTPeakSeparation*fs)   % and also if there are more than maxTPeakSeparation sec to maxpos
                minp =[];
            end

            if ~isempty(mina) && ~isempty(minp) && ~isnan(mina) && ~isnan(minp)
                if (mina >= minp)&&(minp < secondaryPeakFraction*absmax*biphasicTFactor)
                    minp = [];
                elseif (minp> mina)&&(mina < secondaryPeakFraction*absmax*biphasicTFactor)
                    mina = [];
                end
            end

            % Test which modulus maxima are significative and find zero crossings
            if isempty(mina)
                if isempty(minp)
                    % only upwards T wave
                    if maxpos - minapos > 2
                        ind = zeroCrossing(flipud(w(minapos:maxpos,crossingScale)));   % Scale crossingScale !!!
                        T = maxpos - ind +1;   % Zero crossing = T wave position
                        offsetSlope = maxpos;   % wavelet  peak to detect offset
                    elseif isempty(minapos)   % If there were no minimum, there is no zero crossing
                        T = adjacentExtremum('before', w(windowStart:maxpos,scale),maxpos);   % Take the minimum at scale scale
                        if ~isempty(T)
                            offsetSlope = maxpos;
                        else
                            offsetSlope = [];
                        end
                    else   % unknown case
                    end
                else   % minp exists (is significative) but mina not
                    % normal T wave
                    if minppos -maxpos >2
                        ind = zeroCrossing(w(maxpos:minppos,crossingScale));
                        if isempty(ind)
                            ind = zeroCrossing(w(maxpos:minppos,scale));
                        end
                        T = maxpos + ind -1;
                        onsetSlope = maxpos;   % For determining onset and offset
                        offsetSlope = minppos;
                    else   % unknown case
                    end
                end
            else
                if isempty(minp)   % mina exists (is significative) but minp not
                    % inverted T wave
                    if maxpos -minapos >2
                        ind = zeroCrossing(w(minapos:maxpos,crossingScale));   % wavelet zero crossing is T wave peak
                        if isempty(ind)
                            ind = zeroCrossing(w(minapos:maxpos,scale));   % wavelet zero crossing is T wave peak
                        end
                        T = minapos + ind -1;
                        onsetSlope = minapos;
                        offsetSlope = maxpos;
                    else   % unknown case
                    end
                else   % both mina and minp are significative.  Biphasic wave.
                    % biphasic neg-pos T wave
                    if maxpos - minapos > 2
                        ind = zeroCrossing(flipud(w(minapos:maxpos,crossingScale)));
                        if isempty(ind)
                            ind = zeroCrossing(flipud(w(minapos:maxpos,scale)));

                        end
                        T = maxpos - ind +1;
                        onsetSlope = minapos;
                    else   % unknown case
                    end
                    if minppos - maxpos > 2
                        ind = zeroCrossing(flipud(w(maxpos:minppos,crossingScale)));
                        if isempty(ind)
                            %DUVIDA 18Nov05
                            ind = zeroCrossing(flipud(w(maxpos:minppos,scale)));
                        end
                        %DUVIDA 18Nov05
                        Tprima = minppos- ind +1;
                        offsetSlope = minppos;
                    else   % unknown case
                    end
                end
            end
        else   % If the greatest modulus maximum is the minimum
            % Search two maxima, one before and one after the minimum
            maxapos = max(modulusMaxima(w(windowStart+1:minpos-1,scale),2,0,1));
            maxapos = windowStart + maxapos;
            if isempty(maxapos) && (minpos ~= windowStart) && (w(windowStart,scale)>0)
                maxapos = windowStart;
            end
            maxppos = min(modulusMaxima(w(minpos+1:windowEnd,scale),2,0,1));
            maxppos = minpos + maxppos;
            if isempty(maxppos) && (minpos ~= windowEnd) && (w(windowEnd,scale)>0)
                maxppos = windowEnd;
            end
            maxa = abs(w(maxapos,scale));
            maxp = abs(w(maxppos,scale)) ;   % See if they are significative
            if (maxa < secondaryPeakFraction*absmin)
                maxa =[];
            elseif (minpos-maxapos>maxTPeakSeparation*fs)
                maxa = [];
            end
            if (maxp < secondaryPeakFraction*absmin)
                maxp =[];
            elseif (maxppos-minpos>maxTPeakSeparation*fs)
                maxp = [];
            end
            if ~isempty(maxa) && ~isempty(maxp) && ~isnan(maxa) && ~isnan(maxp)
                if (maxa >= maxp)&&(maxp < secondaryPeakFraction*absmin*biphasicTFactor)
                    maxp = [];
                elseif (maxp> maxa)&&(maxa < secondaryPeakFraction*absmin*biphasicTFactor)
                    maxa = [];
                end
            end
            % Test which modulus maxima are significative and find zero crossings
            if isempty(maxa)
                if isempty(maxp)
                    % only downwards T wave
                    if minpos - maxapos > 2
                        ind = zeroCrossing(flipud(w(maxapos:minpos,crossingScale)));   % Scale crossingScale
                        if isempty(ind)
                            ind = zeroCrossing(flipud(w(maxapos:minpos,scale)));
                        end
                        T = minpos - ind +1;
                        offsetSlope = minpos;
                    elseif isempty(maxapos)   % If there were no maximum, there is no zero crossing.
                        T = adjacentExtremum('before', w(windowStart:minpos,scale),minpos);   % peak at scale 2^scale
                        if ~isempty(T)
                            offsetSlope = minpos;
                        else
                            offsetSlope = [];
                        end
                    else   % unknown case
                    end
                else   % maxp is signficative, but not maxa
                    % inverted T wave
                    if maxppos -minpos >2
                        ind = zeroCrossing(w(minpos:maxppos,crossingScale));
                        if isempty(ind)
                            ind = zeroCrossing(w(minpos:maxppos,scale));
                        end
                        T = minpos + ind -1;
                        onsetSlope = minpos;   % For calculating onset and offset
                        offsetSlope = maxppos;
                    else   % unknown case
                    end
                end
            else
                if isempty(maxp)   % maxa is significative, but not maxp
                    % normal T wave
                    if minpos -maxapos >2
                        ind = zeroCrossing(w(maxapos:minpos,crossingScale));
                        if isempty(ind)
                            ind = zeroCrossing(w(maxapos:minpos,scale));
                        end
                        T = maxapos + ind -1;
                        onsetSlope = maxapos;
                        offsetSlope = minpos;
                    else   % unknown case
                    end
                else   % both maxa and maxp are significative.  Biphasic wave.
                    % biphasic pos-neg T wave
                    if minpos - maxapos > 2
                        ind = zeroCrossing(flipud(w(maxapos:minpos,crossingScale)));
                        if isempty(ind)
                            ind = zeroCrossing(flipud(w(maxapos:minpos,scale)));
                        end
                        T = minpos - ind +1;
                        onsetSlope = maxapos;
                    else   % unknown case
                    end
                    if maxppos - minpos > 2
                        ind = zeroCrossing(flipud(w(minpos:maxppos,crossingScale)));
                        if isempty(ind)
                            %DUVIDA 18Nov05
                            ind = zeroCrossing(flipud(w(minpos:maxppos,scale)));
                        end
                        %DUVIDA 18Nov05
                        Tprima = maxppos- ind +1;
                        offsetSlope = maxppos;
                    else   % unknown case
                    end
                end
            end
        end

        % Trace the outer slopes to the T-wave onset and offset.


        if ~isempty(onsetSlope)
            windowSamples = max(windowStart,onsetSlope-tBoundaryWindow*fs):onsetSlope;
            Ton = waveBoundary('onset', onsetSlope, w(round(windowSamples),scale), Kton);
        end
        if ~isempty(offsetSlope)
            windowSamples = offsetSlope:min(size(w,1),offsetSlope+tBoundaryWindow*fs);
            Toff = waveBoundary('offset', offsetSlope, w(windowSamples,scale), Ktoff);
            if (Toff > windowEnd)
                Toff = windowEnd;
            end
        end
    else
        % Retry the same window and amplitude criterion at the fallback scale.

        maxpos = windowStart + modulusMaxima(w(windowStart+1:windowEnd,scale2),2,0,+1);
        minpos = windowStart + modulusMaxima(w(windowStart+1:windowEnd,scale2),2,0,-1);
        [maxim, ind] = max(w(maxpos,scale2));   % The biggest of the positive
        maxpos = maxpos(ind);
        [minim, ind] = min(w(minpos,scale2));   % The biggest of the negative
        minpos = minpos(ind);
        if isempty(maxpos)   % If no local positive maximum
            % The maximum will be the first
            % or the last sample
            if (w(windowStart,scale2)>=w(windowEnd,scale2)) && w(windowStart,scale2)>0
                maxpos = windowStart; maxim = w(maxpos,scale2);
            elseif (w(windowEnd,scale2)>=w(windowStart,scale2)) && w(windowEnd,scale2)>0
                maxpos = windowEnd; maxim = w(maxpos,scale2);
            end
        end
        if isempty(minpos)
            % the minimum will be the first
            % or the last sample
            if (w(windowStart,scale2)<=w(windowEnd,scale2)) && w(windowStart,scale2)<0
                minpos = windowStart; minim = w(minpos,scale2);
            elseif (w(windowEnd,scale2)<=w(windowStart,scale2)) && w(windowEnd,scale2)<0
                minpos = windowEnd; minim = w(minpos,scale2);
            end
        end

        absmax = abs(maxim);
        absmin = abs(minim);
        if i<length(blockQrs)
            referenceAmplitude = sqrt(mean(w(blockQrs(i):blockQrs(i+1),scale2).^2));
        else
            referenceAmplitude = sqrt(mean(w(blockQrs(i):end,scale2).^2));
        end
        hasFallbackTWave = ((absmax>tDetectionFraction*referenceAmplitude)|(absmin>tDetectionFraction*referenceAmplitude));

        if windowEnd-windowStart<(minTWindow*fs)   % window shorter than minTWindow: no T wave
            hasFallbackTWave =0;
        end
        if hasFallbackTWave
            [T, Tprima, ~, ~, Ton, Toff] = delineateFallbackTWave( ...
                w, windowStart, windowEnd, maxpos, minpos, absmax, absmin, p);
        end
    end

    % Store missing landmarks as NaN before processing the next beat.
    if isempty(Ton), Ton = NaN; end
    if isempty(Toff), Toff = NaN;  end
    if isempty(T), T=NaN; end
    if isempty(Tprima), Tprima=NaN; end
    pos.Ton(i) = Ton;
    pos.Toff(i) = Toff;
    pos.T(i) = T;
    pos.Tprima(i) = Tprima;
    T = []; Tprima=[]; onsetSlope=[]; offsetSlope=[]; Ton=[]; Toff=[];

end
position.Ton(beatRange(1):beatRange(2)) = pos.Ton+recordSamples(1)-1;
position.Toff(beatRange(1):beatRange(2))= pos.Toff+recordSamples(1)-1;
position.T(beatRange(1):beatRange(2)) = pos.T+recordSamples(1)-1;
position.Tprima(beatRange(1):beatRange(2)) = pos.Tprima+recordSamples(1)-1;
end

%% DELINEATEFALLBACKTWAVE
function [T, Tprima, onsetSlope, offsetSlope, Ton, Toff] = delineateFallbackTWave( ...
    w, windowStart, windowEnd, maxpos, minpos, absmax, absmin, p)
% DELINEATEFALLBACKTWAVE T wave at scale 2^scale2.
%
%   DELINEATEFALLBACKTWAVE(W, WINDOWSTART, WINDOWEND, MAXPOS, MINPOS, ABSMAX, ABSMIN, P)
%   returns the T peaks, boundary slopes, limits at scale 5, with
%   zero crossings at crossingScale (fallback fallbackCrossingScale). Called when
%   no T wave is found at scale 2^scale. Kept as in the legacy script,
%   including its known differences with the main case (e.g. the T' zero
%   crossing of the biphasic -+ wave and offsetSlope of the downwards-only wave).
    fs = p.freq;
    scale2 = p.scale2;
    crossingScale = p.crossingScale;
    fallbackCrossingScale = p.fallbackCrossingScale;
    secondaryPeakFraction = p.secondaryPeakFraction;
    maxTPeakSeparation = p.maxTPeakSeparation;
    biphasicTFactor = p.biphasicTFactor;
    tBoundaryWindow = p.tBoundaryWindow;
    Kton = p.Kton;
    Ktoff = p.Ktoff;
    T = []; Tprima = []; onsetSlope = []; offsetSlope = []; Ton = []; Toff = [];

    if absmax >= absmin   % the greatest modulus maximum is the maximum
        % Now we search the two minima nearest to maxpos, one before and one after
        minapos = max(modulusMaxima(w(windowStart+1:maxpos-1,scale2),2,0,-1));
        minapos = windowStart + minapos;   % Position of the negative minimum before the maximum
        if isempty(minapos) && (maxpos ~= windowStart) && (w(windowStart,scale2)<0)
            minapos = windowStart;   % If no local minimum before the maximum, take the first sample
        end
        minppos = min(modulusMaxima(w(maxpos+1:windowEnd,scale2),2,0,-1));
        minppos = maxpos + minppos;   % Position of the positive maximum after the minimum
        if isempty(minppos) && (maxpos ~= windowEnd) && (w(windowEnd,scale2)<0)
            minppos = windowEnd;   % If no local minimum after the maximum, take the last sample
        end

        mina = abs(w(minapos,scale2));   % Amplitude of minimum before maximum
        minp = abs(w(minppos,scale2));   % Amplitude of minimum after maximum

        if (mina < secondaryPeakFraction*absmax)   % If mina is not big enough
            mina =[];   % forget it
        elseif (maxpos-minapos>maxTPeakSeparation*fs)   % or if ther are more than 150 ms to maxpos
            mina = [];
        end
        if (minp < secondaryPeakFraction*absmax)   % If minp is not big enough
            minp =[];   % forget it
        elseif (minppos-maxpos>maxTPeakSeparation*fs)   % and also if there are more than 150 ms to maxpos
            minp =[];
        end

        if ~isempty(mina) && ~isempty(minp) && ~isnan(mina) && ~isnan(minp)
            if (mina >= minp)&&(minp < secondaryPeakFraction*absmax*biphasicTFactor)
                minp = [];
            elseif (minp> mina)&&(mina < secondaryPeakFraction*absmax*biphasicTFactor)
                mina = [];
            end
        end

        % Test which modulus maxima are significative and find zero crossings
        if isempty(mina)
            if isempty(minp)
                % only upwards T wave
                if maxpos - minapos > 2
                    ind = zeroCrossing(flipud(w(minapos:maxpos,crossingScale)));   % Scale crossingScale !!!
                    if isempty(ind)
                        ind = zeroCrossing(flipud(w(minapos:maxpos,scale2)));
                    end
                    T = maxpos - ind +1;   % Zero crossing = T wave position
                    offsetSlope = maxpos;   % wavelet  peak to detect offset
                elseif isempty(minapos)   % If there were no minimum, there is no zero crossing
                    T = adjacentExtremum('before', w(windowStart:maxpos,scale2),maxpos);   % Take the minimum at scale scale2
                    if ~isempty(T)
                        offsetSlope = maxpos;
                    else
                        offsetSlope = [];
                    end
                else   % unknown case
                end
            else   % minp exists (is significative) but mina not
                % normal T wave
                if minppos -maxpos >2
                    ind = zeroCrossing(w(maxpos:minppos,crossingScale));
                    if isempty(ind)
                        ind = zeroCrossing(w(maxpos:minppos,fallbackCrossingScale));
                    end
                    T = maxpos + ind -1;
                    onsetSlope = maxpos;   % For determining onset and offset
                    offsetSlope = minppos;
                else   % unknown case
                end
            end
        else
            if isempty(minp)   % mina exists (is significative) but minp not
                % inverted T wave
                if maxpos -minapos >2
                    ind = zeroCrossing(w(minapos:maxpos,crossingScale));   % wavelet zero crossing is T wave peak
                    if isempty(ind)
                        ind = zeroCrossing(w(minapos:maxpos,fallbackCrossingScale));
                    end
                    T = minapos + ind -1;
                    onsetSlope = minapos;
                    offsetSlope = maxpos;
                else   % unknown case
                end
            else   % both mina and minp are significative.  Biphasic wave.
                % biphasic neg-pos T wave
                if maxpos - minapos > 2
                    ind = zeroCrossing(flipud(w(minapos:maxpos,crossingScale)));
                    if isempty(ind)
                        ind = zeroCrossing(flipud(w(minapos:maxpos,fallbackCrossingScale)));
                    end
                    T = maxpos - ind +1;
                    onsetSlope = minapos;
                else   % unknown case
                end
                if minppos - maxpos > 2
                    ind = zeroCrossing(flipud(w(maxpos:minppos,crossingScale)));
                    if isempty(ind)
                        ind = zeroCrossing(flipud(w(minapos:maxpos,fallbackCrossingScale)));
                    end
                    Tprima = maxpos + ind -1;
                    offsetSlope = minppos;
                else   % unknown case
                end
            end
        end
    else   % If the greatest modulus maximum is the minimum
        % Search two maxima, one before and one after the minimum
        maxapos = max(modulusMaxima(w(windowStart+1:minpos-1,scale2),2,0,1));
        maxapos = windowStart + maxapos;
        if isempty(maxapos) && (minpos ~= windowStart) && (w(windowStart,scale2)>0)
            maxapos = windowStart;
        end
        maxppos = min(modulusMaxima(w(minpos+1:windowEnd,scale2),2,0,1));
        maxppos = minpos + maxppos;
        if isempty(maxppos) && (minpos ~= windowEnd) && (w(windowEnd,scale2)>0)
            maxppos = windowEnd;
        end
        maxa = abs(w(maxapos,scale2));
        maxp = abs(w(maxppos,scale2));
        % See if they are significative
        if (maxa < secondaryPeakFraction*absmin)
            maxa =[];
        elseif (minpos-maxapos>maxTPeakSeparation*fs)
            maxa = [];
        end
        if (maxp < secondaryPeakFraction*absmin)
            maxp =[];
        elseif (maxppos-minpos>maxTPeakSeparation*fs)
            maxp = [];
        end
        if ~isempty(maxa) && ~isempty(maxp) && ~isnan(maxa) && ~isnan(maxp)
            if (maxa >= maxp)&&(maxp < secondaryPeakFraction*absmin*biphasicTFactor)
                maxp = [];
            elseif (maxp> maxa)&&(maxa < secondaryPeakFraction*absmin*biphasicTFactor)
                maxa = [];
            end
        end
        % Test which modulus maxima are significative and find zero crossings
        if isempty(maxa)
            if isempty(maxp)
                % only downwards T wave
                if minpos - maxapos > 2
                    ind = zeroCrossing(flipud(w(maxapos:minpos,crossingScale)));   % Scale crossingScale
                    if isempty(ind)
                        ind = zeroCrossing(flipud(w(maxapos:minpos,fallbackCrossingScale)));
                    end
                    T = minpos - ind +1;
                    offsetSlope = minpos;
                elseif isempty(maxapos)   % If there were no maximum, there is no zero crossing.
                    T = adjacentExtremum('before', w(windowStart:minpos,scale2),minpos);   % peak at scale 2^scale2
                    if ~isempty(T)
                        offsetSlope = maxpos;
                    else
                        offsetSlope = [];
                    end
                else   % unknown case
                end
            else   % maxp is signficative, but not maxa
                % inverted T wave
                if maxppos -minpos >2
                    ind = zeroCrossing(w(minpos:maxppos,crossingScale));
                    if isempty(ind)
                        ind = zeroCrossing(w(minpos:maxppos,fallbackCrossingScale));
                    end
                    T = minpos + ind -1;
                    onsetSlope = minpos;   % For calculating onset and offset
                    offsetSlope = maxppos;
                else   % unknown case
                end
            end
        else
            if isempty(maxp)   % maxa is significative, but not maxp
                % normal T wave
                if minpos -maxapos >2
                    ind = zeroCrossing(w(maxapos:minpos,crossingScale));
                    if isempty(ind)
                        ind = zeroCrossing(w(maxapos:minpos,fallbackCrossingScale));
                    end
                    T = maxapos + ind -1;
                    onsetSlope = maxapos;
                    offsetSlope = minpos;
                else   % unknown case
                end
            else   % both maxa and maxp are significative.  Biphasic wave.
                % biphasic pos-neg T wave
                if minpos - maxapos > 2
                    ind = zeroCrossing(flipud(w(maxapos:minpos,crossingScale)));
                    if isempty(ind)
                        ind = zeroCrossing(flipud(w(maxapos:minpos,fallbackCrossingScale)));
                    end
                    T = minpos - ind +1;
                    onsetSlope = maxapos;
                else   % unknown case
                end
                if maxppos - minpos > 2
                    ind = zeroCrossing(flipud(w(minpos:maxppos,crossingScale)));
                    if isempty(ind)

                        ind = zeroCrossing(flipud(w(minpos:maxppos,fallbackCrossingScale)));
                    end
                    Tprima = minpos + ind -1;
                    offsetSlope = maxppos;
                else   % unknown case
                end
            end
        end
    end

    % T wave onset and end
    if ~isempty(onsetSlope)
        windowSamples = max(windowStart,onsetSlope-tBoundaryWindow*fs):onsetSlope;
        Ton = waveBoundary('onset', onsetSlope, w(round(windowSamples),scale2), Kton);
    end

    if ~isempty(offsetSlope)
        windowSamples = offsetSlope:min(size(w,1),offsetSlope+tBoundaryWindow*fs);
        Toff = waveBoundary('offset', offsetSlope, w(windowSamples,scale2), Ktoff);
        if (Toff > windowEnd)
            Toff = windowEnd;
        end
    end
end


%% DELINEATEPWAVES
function position = delineatePWaves(recordSamples, blockQrs, position, w, beatRange, lastAnnotation, p)
% DELINEATEPWAVES Delineate the P waves of one excerpt.
%
%   POSITION = DELINEATEPWAVES(RECORDSAMPLES, BLOCKQRS, POSITION, W, BEATRANGE,
%   LASTANNOTATION, P) adds P peaks and boundaries in recording samples.
%
%   For each beat (Martinez et al. 2004, sec. II-D, step 4, R. Almeida):
%     1. Search window before the QRS onset (or before qrs minus
%        pMarginBeforeQrs if there is no onset): from pWindowLookback before it
%        (but not before the T end, T peak, QRS end or qrs of the previous
%        beat, nor before the last annotation of the previous excerpt) to
%        pMarginBeforeQrs before it. No P wave if the window is shorter than
%        minPWindow.
%     2. Largest positive and negative modulus maxima of W(:,4) in the
%        window (findPWavePeaks). There is a P wave if they are closer than
%        0.11 s and both exceed the amplitude threshold for the previous RR
%        (see findPWavePeaks). Otherwise the same test is applied at scale 5.
%     3. A third extreme on the other side larger than secondaryPeakFraction times the
%        main one makes the wave biphasic. Locate P and any second peak
%        at the zero crossings between the extrema.
%     4. P onset / end: waveBoundary on the same scale from the
%        first / last extreme, within pBoundaryWindow, thresholds Kpon / Kpoff
%        (the end is limited to the window). If the onset or the end is not
%        found, the P wave is discarded.
%
%   Inputs as locateQrsWaves, plus lastAnnotation (last annotation of the
%   previous excerpt, record sample). Outputs Pon, P, Pprima and Poff
%   in record samples.
%
%   Logic identical to the legacy P-wave routines. The fixed options
%   of the legacy code (variable "changes" = [1 2 4 5]) are kept.
fs = p.freq;

P = [];  onsetSlope=[]; offsetSlope=[]; Pon=[]; Poff=[];
Pprima=[];
changes=[1 2 4 5];   % 3 look for peak on scale 3 instead of scale n

% Detection and boundary thresholds for the P wave.

pDetectionFraction=p.pDetectionFraction;
secondaryPeakFraction=p.secondaryPeakFraction;
Kpon= p.Kpon;
Kpoff=p.Kpoff;

if ~isempty(beatRange)
    for i = 1:length(unique(beatRange(1):beatRange(end)))
        maxapos=[];
        minapos=[];
        minppos=[];
        maxppos=[];
        % Anchor the P-wave window to QRS onset, using the QRS mark as fallback.

        if ~isnan(position.QRSon(i+beatRange(1)-1)) && (position.QRSon(i+beatRange(1)-1)-recordSamples(1)+1)<blockQrs(i)
            qrson = position.QRSon(i+beatRange(1)-1)-recordSamples(1)+1;
        else
            qrson = blockQrs(i) - p.pMarginBeforeQrs*fs;
        end

        startOffset = round(p.pWindowLookback*fs);
        if (i-1+beatRange(1)-1)>1   % Protection, window to begin after Toff of last beat
            if ~isnan(position.Toff(i-1+beatRange(1)-1))
                startOffset = min(startOffset, qrson-(position.Toff(i-1+beatRange(1)-1)-recordSamples(1)+1));
            elseif ~isnan(position.T(i-1+beatRange(1)-1))
                startOffset = min(startOffset, qrson-(position.T(i-1+beatRange(1)-1)-recordSamples(1)+1));
            elseif ~isnan(position.QRSoff(i-1+beatRange(1)-1))
                startOffset = min(startOffset, qrson-(position.QRSoff(i-1+beatRange(1)-1)-recordSamples(1)+1));
            else
                startOffset = min(startOffset, round(qrson-(position.qrs(i-1+beatRange(1)-1)-recordSamples(1)+1)));
            end
        end
       endOffset = round(p.pMarginBeforeQrs*fs);
        lastAnnotation = lastAnnotation - recordSamples(1)+1;
        % In the overlap, start after the previous excerpt's last annotation.
        if (i==1 && lastAnnotation>=1)   % Protection in case it is the first beat
            windowStart = round(max([1 qrson-startOffset+1 lastAnnotation+1]));
        else
            windowStart = round(max(1, qrson-startOffset+1));
        end
        windowEnd =  round(max(1,qrson- endOffset+1));
        % Search scale 4 first, then scale 5 if its extrema do not qualify.
        if windowEnd-windowStart>=p.minPWindow*fs
            n=4;   % We work at scale 4 first
            [hasPWave, maxpos, minpos, absmax, absmin] = findPWavePeaks(w, windowStart, windowEnd, n, beatRange, blockQrs, i, pDetectionFraction, fs);
            if ~hasPWave   % look in the scale 5
                n=5;
                [hasPWave, maxpos, minpos, absmax, absmin] = findPWavePeaks(w, windowStart, windowEnd, n, beatRange, blockQrs, i, pDetectionFraction, fs);
            end
        else
            hasPWave=0;
        end
        % Use slope polarity and zero crossings to locate one or two P peaks.
        if hasPWave && (sum(changes==2)==1 || n==4)

            if sum(changes==3)==1
                m=3;   % zero crossings in the m scale
            else
                m=n;   % zero crossings in the m=n scale
            end
            if sum(changes==1)==1   % look for other significant extreme points - biphasic P waves
                if absmax>absmin   % look for a minimum in opposite side to absmin
                    if maxpos < minpos   % look for a minimum before maxpos
                        minapos = windowStart + modulusMaxima(w(windowStart+1:maxpos,n),2,0,-1);   % minimum of minima
                        [minaim, ind] = min(w(minapos,n));
                        minapos = minapos(ind);
                        if abs(minaim)<secondaryPeakFraction*absmax   % non significant
                            minapos=[];
                        end
                    else   % look for a minimum after maxpos
                        minppos = maxpos + modulusMaxima(w(maxpos+1:windowEnd,n),2,0,-1);   % minimum of minima
                        [minpim, ind] = min(w(minppos,n));
                        minppos = minppos(ind);
                        if abs(minpim)<secondaryPeakFraction*absmax   % non significant
                            minppos=[];
                        end
                    end
                else   % look for a maximum in opposite side to absmax
                    if minpos<maxpos   % look for a maximum before minpos
                        maxapos = windowStart + modulusMaxima(w(windowStart+1:minpos,n),2,0,1);   % maximum of maxima
                        [maxaim, ind] = max(w(maxapos,n));
                        maxapos = maxapos(ind);
                        if abs(maxaim)<secondaryPeakFraction*absmin   % non significant
                            maxapos=[];
                        end
                    else   % look for a maximum after minpos
                        maxppos = minpos + modulusMaxima(w(minpos+1:windowEnd,n),2,0,1);   % maximum of maxima
                        [maxpim, ind] = max(w(maxppos,n));
                        maxppos = maxppos(ind);
                        if abs(maxpim)<secondaryPeakFraction*absmin   % non significant
                            maxppos=[];
                        end
                    end
                end
            end
            if isempty(maxapos)&& isempty(minapos)&&isempty(maxppos)&& isempty(minppos)
                if maxpos < minpos   % normal P wave
                    if minpos - maxpos >2
                        ind = zeroCrossing(w(maxpos:minpos,m));   % First zero crossing after maxpos
                        if isempty(ind) && sum(changes==5)==1   % look in  the n scale
                            ind = zeroCrossing(w(maxpos:minpos,n));
                        end
                        P = maxpos + ind -1;
                        onsetSlope = maxpos;   % For detecting onset and offset
                        offsetSlope = minpos;
                    end
                else   % inverted P wave
                    if maxpos -minpos >2
                        ind = zeroCrossing(w(minpos:maxpos,m));   % First zero crossing after minpos
                        if isempty(ind) && sum(changes==5)==1   % look in  the n scale
                            ind = zeroCrossing(w(minpos:maxpos,n));
                        end
                        P = minpos + ind -1;
                        onsetSlope = minpos;   % For detecting onset and offset
                        offsetSlope = maxpos;
                    end
                end
            elseif ~isempty(maxapos)|| ~isempty(maxppos)   % P bifasica + -
                [extra]= sort([minpos maxpos maxapos maxppos]);
                if extra(2)-extra(1) >2
                    ind = zeroCrossing(w(extra(1):extra(2),m));   % First zero crossing after onsetSlope
                    if isempty(ind) && sum(changes==5)==1   % look in  the n scale
                        ind = zeroCrossing(w(extra(1):extra(2),n));
                    end
                    P = extra(1) + ind -1;
                    onsetSlope=extra(1);   % For detecting onset, offset
                end
                if extra(3)-extra(2) >2
                    ind = zeroCrossing(w(extra(2):extra(3),m));   % First zero crossing after extra
                    if isempty(ind) && sum(changes==5)==1   % look in  the n scale
                        ind = zeroCrossing(w(extra(2):extra(3),n));
                    end
                    Pprima = extra(2) + ind -1;
                    offsetSlope=extra(3);   % For detecting onset, offset
                end
            elseif ~isempty(minapos)|| ~isempty(minppos)   % P bifasica - +
                [extra]= sort([minpos maxpos minapos minppos]);   % For detecting onset, offset and intermediate extreme
                if extra(2)-extra(1) >2
                    ind = zeroCrossing(w(extra(1):extra(2),m));   % First zero crossing after onsetSlope
                    if isempty(ind) && sum(changes==5)==1   % look in  the n scale
                        ind = zeroCrossing(w(extra(1):extra(2),n));
                    end
                    P = extra(1) + ind -1;
                    onsetSlope=extra(1);   % For detecting onset, offset
                end
                if extra(3)-extra(2) >2
                    ind = zeroCrossing(w(extra(2):extra(3),m));   % First zero crossing after extra
                    if isempty(ind) && sum(changes==5)==1   % look in  the n scale
                        ind = zeroCrossing(w(extra(2):extra(3),n));
                    end
                    Pprima = extra(2) + ind -1;
                    offsetSlope=extra(3);   % For detecting onset, offset
                end
            end
            % P wave onset and offset detection
            if ~isempty(onsetSlope)
                windowSamples = max(windowStart,onsetSlope-p.pBoundaryWindow*fs):onsetSlope;
                Pon = waveBoundary('onset', onsetSlope, w(round(windowSamples),n), Kpon);
            end
            if ~isempty(offsetSlope)
                windowSamples = offsetSlope:min(offsetSlope+p.pBoundaryWindow*fs,windowEnd);
                Poff = waveBoundary('offset', offsetSlope, w(windowSamples,n), Kpoff);
            end
            if isempty(P)&& sum(changes==4)==1
                Pon=[];Poff=[];P=[];
            end
            if (isempty(Pon) || isempty(Poff))
                Pon=[];Poff=[];P=[];   % Both P-wave boundaries are required.
            end
            maxpos=[]; minpos=[];
        else
            maxpos=[]; minpos=[];
        end
        % Store missing landmarks as NaN before processing the next beat.
        if isempty(Pon), Pon = NaN; end
        if isempty(Poff), Poff = NaN; end
        if isempty(P), P=NaN; n=NaN; end
        if isempty(Pprima), Pprima=NaN; end
        pos.Pon(i) = Pon;
        pos.Poff(i) = Poff;
        pos.P(i) = P;
        pos.Pprima(i) = Pprima;
        P = [];  onsetSlope=[]; offsetSlope=[]; Pon=[]; Poff=[];
        Pprima=[];
    end

    if exist('pos','var')
        position.Pon(beatRange(1):beatRange(2)) = pos.Pon+recordSamples(1)-1;
        position.Poff(beatRange(1):beatRange(2))=  pos.Poff+recordSamples(1)-1;
        position.P(beatRange(1):beatRange(2)) = pos.P+recordSamples(1)-1;
        position.Pprima(beatRange(1):beatRange(2)) = pos.Pprima+recordSamples(1)-1;
    elseif ~isempty(beatRange)
        position.Pon(beatRange(1):beatRange(2)) = NaN;
        position.Poff(beatRange(1):beatRange(2))=  NaN;
        position.P(beatRange(1):beatRange(2)) = NaN;
        position.Pprima(beatRange(1):beatRange(2)) = NaN;
    end
end
end

%% FINDPWAVEPEAKS
function [hasPWave, maxpos, minpos, absmax, absmin] = findPWavePeaks( ...
    w, windowStart, windowEnd, n, beatRange, blockQrs, i, pDetectionFraction, fs)
% FINDPWAVEPEAKS Main extremes of a P wave at scale 2^n.
%
%   FINDPWAVEPEAKS(W, WINDOWSTART, WINDOWEND, N, BEATRANGE, BLOCKQRS, I,
%   PDETECTIONFRACTION, FS) finds the largest positive and negative extrema of
%   W(:,n) in [windowStart, windowEnd] (or the window ends if there are none), and
%   whether they form a P wave. The extrema must be less than 0.11 s apart
%   and both must exceed pDetectionFraction times the reference amplitude.
    maxpos = windowStart + modulusMaxima(w(windowStart+1:windowEnd,n),2,0,+1);
    minpos = windowStart + modulusMaxima(w(windowStart+1:windowEnd,n),2,0,-1);
    [maxim, ind] = max(w(maxpos,n));
    maxpos = maxpos(ind);
    [minim, ind] = min(w(minpos,n));
    minpos = minpos(ind);

    % If no local maxima and minima, take first or last sample
    if isempty(maxpos)
        if (w(windowStart,n)>=w(windowEnd,n)) && w(windowStart,n)>0
            maxpos = windowStart; maxim = w(maxpos,n);
        elseif (w(windowEnd,n)>=w(windowStart,n)) && w(windowEnd,n)>0
            maxpos = windowEnd; maxim = w(maxpos,n);
        end
    end
    if isempty(minpos)
        if (w(windowStart,n)<=w(windowEnd,n)) && w(windowStart,n)<0
            minpos = windowStart; minim = w(minpos,n);
        elseif (w(windowEnd,n)<=w(windowStart,n)) && w(windowEnd,n)<0
            minpos = windowEnd; minim = w(minpos,n);
        end
    end

    absmax = abs(maxim);
    absmin = abs(minim);

    % Scale the threshold to the preceding RR. At the left edge, the reference
    % uses the absolute mean of the available samples.
    if  beatRange(1)~=beatRange(2) || length(beatRange)~=2 || (isscalar(blockQrs) && beatRange(i)~=1)
        if i~=1
            referenceAmplitude = sqrt(mean(w(blockQrs(i-1):blockQrs(i),n).^2));
        else   % Other ones
            referenceAmplitude = sqrt(mean(w(1:blockQrs(i),n)).^2);
        end
    else
        if beatRange(i)~=1
            referenceAmplitude = sqrt(mean(w(blockQrs(1):blockQrs(2),n).^2));
        else   % Other ones
            referenceAmplitude = sqrt(mean(w(1:blockQrs(1),n)).^2);
        end
    end

    hasPWave = (abs(maxpos-minpos)<0.11*fs)& ((absmax>pDetectionFraction*referenceAmplitude)&(absmin>pDetectionFraction*referenceAmplitude));
    if isempty(hasPWave)
        hasPWave = 0;
    end
end
