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
    [marks, ~, which] = unique(beatSamples(rows));
    [position, processed] = delineateBeats(wavelets, p, marks);

    % Edge marks can lack wave context. Marks that refined to the same
    % sample share the delineation but keep their separate output rows.
    for k = 1:size(fields, 1)
        samples = nan(size(marks));
        samples(processed) = position.(fields{k, 2});
        fiducials.(fields{k, 1})(rows) = (samples(which) - 1) / fs;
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
processed = zeros(1, 0);
numBeats = 0;
lastAnnotation = 1;
annotationType = 0;

% Some wavelet search windows use fractional sample limits.
previousWarning = warning('off', 'MATLAB:colon:nonIntegerIndex');
restoreWarning = onCleanup(@() warning(previousWarning)); %#ok<NASGU>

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
    if ~isempty(processed)
        indices = indices(indices > processed(end));
    end
    if isempty(indices)
        continue;
    end
    samples = block.first:block.last;
    times = local(indices)';
    interval = [numBeats + 1, numBeats + numel(indices)];
    numBeats = interval(2);
    position.qrs(interval(1):interval(2)) = marks(indices);
    processed = [processed, indices(:)']; %#ok<AGROW>
    w = block.coefficients;

    [position, lastBeat, lastAnnotation] = delineateQrs(samples, times, ...
        position, w, interval, p, lastAnnotation, annotationType);

    % Delineate T before P so a preceding T can limit the P search.
    position = twave_delineation(samples, times, position, w, interval, p);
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
    position = pwave_delineation(samples, times, position, w, interval, lastAnnotation, p);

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
    offset = block.first - 1;
    coefficients = block.coefficients;
    if k == 1 && offset > 0
        coefficients = [nan(offset, 5); coefficients];
        offset = 0;
    end
    if k == numel(blocks) && block.last < numel(wavelets.ecg)
        coefficients = [coefficients; nan(numel(wavelets.ecg) - block.last, 5)];
    end
    rows = firstRow:lastRow;
    refined(rows) = refine_qrs(marks(rows) - offset, coefficients, wavelets.fs, p) + offset;
    firstRow = lastRow + 1;
end
end


%% REFINE_QRS
function q = refine_qrs(qrs, w, fs, p)
% REFINE_QRS Locate the main QRS wavelet zero crossing near each supplied mark.
%
%   Q = REFINE_QRS(QRS, W, FS, P) pairs opposite slopes on scale 3, follows
%   them to scales 2 and 1, and selects the first crossing on scale 1. If
%   a candidate fails, keep the supplied sample. W is aligned with QRS.

qrs = double(qrs(:));
n = numel(qrs);
N = size(w, 1);
q = qrs;


win = round(p.qrs_ext_window * fs);
timelap = ceil(p.timelapthr * fs);
neighb = ceil(p.nghbhd * fs);

for k = 1:n
    a = max(1, qrs(k) - win);
    b = min(N, qrs(k) + win);
    if b - a < 2

        continue
    end
    seg = w(a:b, 3);
    ext = modulus_maxima(seg, 2, 0, 0);               % modulus maxima at scale 2^3
    ext = ext(~isnan(seg(ext)));
    if numel(ext) < 2

        continue
    end
    ext = ext + a - 1;                        % record samples
    [~, i1] = max(abs(w(ext, 3)));
    e1 = ext(i1);
    s1 = sign(w(e1, 3));
    partners = ext(sign(w(ext, 3)) == -s1 & abs(ext - e1) <= timelap);
    if isempty(partners)

        continue
    end
    [~, i2] = max(abs(w(partners, 3)));
    pair = sort([e1, partners(i2)]);

    m1 = zeros(1, 2);
    for j = 1:2
        s = sign(w(pair(j), 3));
        m2 = follow(w(:, 2), pair(j), s, neighb);
        m1(j) = follow(w(:, 1), m2, s, neighb);
    end
    if m1(2) <= m1(1)

        continue
    end
    z = zero_crossing(w(m1(1):min(m1(1) + timelap, N), 1));
    if isempty(z) || isnan(w(m1(1), 1))

        continue
    end
    q(k) = z + m1(1) - 1;
end
end

%% FOLLOW
function m = follow(x, pos, s, neighb)
% FOLLOW Track a modulus maximum to the next finer wavelet scale.
%
%   M = FOLLOW(X, POS, S, NEIGHB) selects the strongest maximum of sign S
%   in POS +/- NEIGHB, retaining POS when none is found.
a = max(1, pos - neighb);
b = min(numel(x), pos + neighb);
seg = x(a:b);
c = modulus_maxima(seg, 2, 0, s);
c = c(~isnan(seg(c)));
if isempty(c)
    m = pos;
else
    [~, i] = max(abs(seg(c)));
    m = c(i) + a - 1;
end
end


%% TWAVE_DELINEATION
function position = twave_delineation(samp, time, position, w, intervalo, p)
% TWAVE_DELINEATION Delineate the T waves of one excerpt.
%
%   POSITION = TWAVE_DELINEATION(SAMP, TIME, POSITION, W, INTERVALO, P)
%   adds T peaks and boundaries in recording samples to POSITION.
%
%   For each beat (Martinez et al. 2004, sec. II-D, step 3):
%     1. Search window after the QRS: from max(inivent_tol after qrs,
%        inivent_tol_S after S, QRSoff) to finvent_max * RR (or finvent_max
%        s if RR <= 1 s), limited to the next beat minus
%        min(40% RR, finvent_tol). RR is exponentially averaged
%        (rrant_average) when it is within [rrant_mintol, rrant_maxtol] of
%        the previous one.
%     2. Largest positive and negative modulus maxima of W(:,scale) in the
%        window. There is a T wave if one of them exceeds umbraldetT times
%        the RMS of W(:,scale) in the RR and the window is longer than
%        min_vent; otherwise the same is tried at scale2 (twave_scale5).
%     3. Opposite maxima before/after the main one are significant if
%        larger than umbralsig times it and closer than Tmax_Tmin_time_min;
%        if both exist, the smaller is dropped unless larger than
%        umbralsig * Tmax_Tmin_bifasic times the main one (biphasic T).
%     4. T peak (and T') at the zero crossings of W(:,scalezerocros)
%        between the maxima for upright, inverted and biphasic waves.
%     5. T onset / end: waveBoundary on W(:,scale) from the first
%        / last maximum, within T_bound_tol, thresholds Kton / Ktoff; the
%        end is limited to the window.
%
%   Inputs as qrs_delineation; uses position.qrs, S and QRSoff of the
%   beats. Outputs Ton, T, Tprima and Toff in record samples.
%
%   Uses the twavef and t5 wavelet morphology rules.
fs = p.freq;

% ------------------------------------------------------------ parameters
Kton=p.Kton;
Ktoff=p.Ktoff;
umbraldetT = p.umbraldetT;
umbralsig = p.umbralsig;
rrant_mintol=p.rrant_mintol;
rrant_maxtol=p.rrant_maxtol;
rrant_average=p.rrant_average;
inivent_tol= p.inivent_tol;
inivent_tol_S=p.inivent_tol_S;
finvent_tol=p.finvent_tol;
finvent_max= p.finvent_max;
scale=p.scale;
scale2=p.scale2;
scalezerocros=p.scalezerocros;
scalezerocros2=p.scalezerocros2;
min_vent=p.min_vent;   % sec
Tmax_Tmin_time_min= p.Tmax_Tmin_time_min;   % sec
Tmax_Tmin_bifasic=p.Tmax_Tmin_bifasic;   % extra criteria
T_bound_tol=p.T_bound_tol;

% Initialization of auxiliary variables
if length(time)>1
    rrant = time(2)-time(1);
else
    aux=find(position.qrs~=0);
    if length(aux)>1
        rrant= diff(position.qrs(aux(end-1):aux(end)));
    else
        rrant=fs;
    end
end

% for the case in which the first RR is very wrong
if rrant<rrant_mintol*fs || rrant>rrant_maxtol*fs;
    rrant=rrant_mintol*fs;
end

T = []; Tprima=[]; picon=[]; picoff=[]; Ton=[]; Toff=[];

for i = 1:length(time)   % For each beat

    if (i>1),
        if (rrant_maxtol*rrant>(time(i)-time(i-1)))&&(time(i)-time(i-1)>rrant_mintol*rrant),
            rrmed = rrant_average(1)*rrant + rrant_average(2)*(time(i)-time(i-1));   % Exponentially averaged RR new value
        else
            rrmed = rrant;   % Exponentially averaged RR old value
        end
    else   % Only for the first in each segment of the ECG
        rrmed = rrant;
    end
    rrant = rrmed;   % For next segment
    inivent = round(inivent_tol*fs);   % Begining of window


    if ~isempty(position.S(i+intervalo(1)-1));
        inivent = max(inivent, position.S(i+intervalo(1)-1)-samp(1)+1-time(i)+round(inivent_tol_S*fs));
    end

    if rrmed <= fs && i~=length(time) && (rrant_maxtol*rrant>(time(i+1)-time(i)))&&(time(i+1)-time(i)>rrant_mintol*rrant)
        finvent = round(finvent_max*fs);   % End of window
    else
        finvent = round(rrmed*finvent_max);
    end

    if i~=length(time),   % For last beat in the segment
        finvent = min(finvent,time(i+1)-time(i)-min(round((time(i+1)-time(i))*0.4),round(finvent_tol*fs)));
    elseif i~=1
        finvent = min(finvent,time(i)-time(i-1)-round(finvent_tol*fs));
    elseif length(aux)>1
        finvent = min(finvent,diff(position.qrs(aux(end-1):aux(end)))-round(finvent_tol*fs));
    end

    % We work at scale 4 (in general).
    if isempty(position.QRSoff(i+intervalo(1)-1)),   % Should never happen, but...
        begwin = min(inivent + time(i),length(w));
    else
        begwin = min(max(inivent + time(i), position.QRSoff(i+intervalo(1)-1)-samp(1)+1+1),length(w));
    end

    endwin = max(1,min(finvent + time(i),length(w)));

    % Positive maxima and negative minima in the window
    maxpos = begwin + modulus_maxima(w(begwin+1:endwin,scale),2,0,+1);
    minpos = begwin + modulus_maxima(w(begwin+1:endwin,scale),2,0,-1);
    [maxim ind] = max(w(maxpos,scale));   % The biggest of the positive
    maxpos = maxpos(ind);
    [minim ind] = min(w(minpos,scale));   % The biggest of the negative
    minpos = minpos(ind);

    if isempty(maxpos),   % If no local positive maximum
        % The maximum will be the first
        % or the last sample
        if (w(begwin,scale)>=w(endwin,scale)) && w(begwin,scale)>0,
            maxpos = begwin; maxim = w(maxpos,scale);
        elseif (w(endwin,scale)>=w(begwin,scale)) && w(endwin,scale)>0,
            maxpos = endwin; maxim = w(maxpos,scale);
        end
    end
    if isempty(minpos),
        % the minimum will be the first
        % or the last sample
        if (w(begwin,scale)<=w(endwin,scale)) && w(begwin,scale)<0,
            minpos = begwin; minim = w(minpos,scale);
        elseif (w(endwin,scale)<=w(begwin,scale)) && w(endwin,scale)<0,
            minpos = endwin; minim = w(minpos,scale);
        end
    end

    absmax = abs(maxim);
    absmin = abs(minim);

    if i<length(time),
        veficaz = sqrt(mean(w(time(i):time(i+1),scale).^2));
    else
        veficaz = sqrt(mean(w(time(i):end,scale).^2));
    end

    hay_onda = ((absmax>umbraldetT*veficaz)|(absmin>umbraldetT*veficaz));
    if isempty(hay_onda)
        hay_onda = 0;
    end

    if endwin-begwin<(min_vent*fs) || isnan(hay_onda)   % window shorter than min_vent: no T wave
        hay_onda =0;
    end

    % Is there a wave?
    if hay_onda,
        if absmax >= absmin,   % the greatest modulus maximum is the maximum
            % Now we search the two minima nearest to maxpos, one before and one after
            minapos = max(modulus_maxima(w(begwin+1:maxpos-1,scale),2,0,-1));
            minapos = begwin + minapos;   % Position of the negative minimum before the maximum
            if isempty(minapos) && (maxpos ~= begwin) && (w(begwin,scale)<0),
                minapos = begwin;   % If no local minimum before the maximum, take the first sample
            end
            minppos = min(modulus_maxima(w(maxpos+1:endwin,scale),2,0,-1));
            minppos = maxpos + minppos;   % Position of the positive maximum after the minimum
            if isempty(minppos) && (maxpos ~= endwin) && (w(endwin,scale)<0),
                minppos = endwin;   % If no local minimum after the maximum, take the last sample
            end

            mina = abs(w(minapos,scale));   % Amplitude of minimum before maximum
            minp = abs(w(minppos,scale));   % Amplitude of minimum after maximum

            if (mina < umbralsig*absmax),   % If mina is not big enough
                mina =[];   % forget it

            elseif (maxpos-minapos>Tmax_Tmin_time_min*fs),   % or if ther are more than Tmax_Tmin_time_min sec to maxpos
                mina = [];
            end
            if (minp < umbralsig*absmax),   % If minp is not big enough
                minp =[];   % forget it
            elseif (minppos-maxpos>Tmax_Tmin_time_min*fs),   % and also if there are more than Tmax_Tmin_time_min sec to maxpos
                minp =[];
            end

            if ~isnan(mina)&~isnan(minp),
                if (mina >= minp)&&(minp < umbralsig*absmax*Tmax_Tmin_bifasic),
                    minp = [];
                elseif (minp> mina)&&(mina < umbralsig*absmax*Tmax_Tmin_bifasic),
                    mina = [];
                end
            end

            % Test which modulus maxima are significative and find zero crossings
            if isempty(mina),
                if isempty(minp),
                    % only upwards T wave
                    if maxpos - minapos > 2,
                        ind = zero_crossing(flipud(w(minapos:maxpos,scalezerocros)));   % Scale scalezerocros !!!
                        T = maxpos - ind +1;   % Zero crossing = T wave position
                        picoff = maxpos;   % wavelet  peak to detect offset
                    elseif isempty(minapos);   % If there were no minimum, there is no zero crossing
                        T = adjacentExtremum('before', w(begwin:maxpos,scale),maxpos);   % Take the minimum at scale scale
                        if ~isempty(T)
                            picoff = maxpos;
                        else
                            picoff = [];
                        end
                    else   % unknown case
                    end
                else   % minp exists (is significative) but mina not
                    % normal T wave
                    if minppos -maxpos >2,
                        ind = zero_crossing(w(maxpos:minppos,scalezerocros));
                        if isempty(ind)
                            ind = zero_crossing(w(maxpos:minppos,scale));
                        end
                        T = maxpos + ind -1;
                        picon = maxpos;   % For determining onset and offset
                        picoff = minppos;
                    else   % unknown case
                    end
                end
            else
                if isempty(minp),   % mina exists (is significative) but minp not
                    % inverted T wave
                    if maxpos -minapos >2,
                        ind = zero_crossing(w(minapos:maxpos,scalezerocros));   % wavelet zero crossing is T wave peak
                        if isempty(ind)
                            ind = zero_crossing(w(minapos:maxpos,scale));   % wavelet zero crossing is T wave peak
                        end
                        T = minapos + ind -1;
                        picon = minapos;
                        picoff = maxpos;
                    else   % unknown case
                    end
                else   % both mina and minp are significative.  Biphasic wave.
                    % biphasic neg-pos T wave
                    if maxpos - minapos > 2,
                        ind = zero_crossing(flipud(w(minapos:maxpos,scalezerocros)));
                        if isempty(ind)
                            ind = zero_crossing(flipud(w(minapos:maxpos,scale)));

                        end
                        T = maxpos - ind +1;
                        picon = minapos;
                    else   % unknown case
                    end
                    if minppos - maxpos > 2,
                        ind = zero_crossing(flipud(w(maxpos:minppos,scalezerocros)));
                        if isempty(ind)
                            %DUVIDA 18Nov05
                            ind = zero_crossing(flipud(w(maxpos:minppos,scale)));
                        end
                        %DUVIDA 18Nov05
                        Tprima = minppos- ind +1;
                        picoff = minppos;
                    else   % unknown case
                    end
                end
            end
        else   % If the greatest modulus maximum is the minimum
            % Search two maxima, one before and one after the minimum
            maxapos = max(modulus_maxima(w(begwin+1:minpos-1,scale),2,0,1));
            maxapos = begwin + maxapos;
            if isempty(maxapos) && (minpos ~= begwin) && (w(begwin,scale)>0),
                maxapos = begwin;
            end
            maxppos = min(modulus_maxima(w(minpos+1:endwin,scale),2,0,1));
            maxppos = minpos + maxppos;
            if isempty(maxppos) && (minpos ~= endwin) && (w(endwin,scale)>0),
                maxppos = endwin;
            end
            maxa = abs(w(maxapos,scale));
            maxp = abs(w(maxppos,scale)) ;   % See if they are significative
            if (maxa < umbralsig*absmin)
                maxa =[];
            elseif (minpos-maxapos>Tmax_Tmin_time_min*fs),
                maxa = [];
            end
            if (maxp < umbralsig*absmin),
                maxp =[];
            elseif (maxppos-minpos>Tmax_Tmin_time_min*fs),
                maxp = [];
            end
            if ~isnan(maxa)&~isnan(maxp),
                if (maxa >= maxp)&&(maxp < umbralsig*absmin*Tmax_Tmin_bifasic),
                    maxp = [];
                elseif (maxp> maxa)&&(maxa < umbralsig*absmin*Tmax_Tmin_bifasic),
                    maxa = [];
                end
            end
            % Test which modulus maxima are significative and find zero crossings
            if isempty(maxa),
                if isempty(maxp),
                    % only downwards T wave
                    if minpos - maxapos > 2,
                        ind = zero_crossing(flipud(w(maxapos:minpos,scalezerocros)));   % Scale scalezerocros
                        if isempty(ind)
                            ind = zero_crossing(flipud(w(maxapos:minpos,scale)));
                        end
                        T = minpos - ind +1;
                        picoff = minpos;
                    elseif isempty(maxapos);   % If there were no maximum, there is no zero crossing.
                        T = adjacentExtremum('before', w(begwin:minpos,scale),minpos);   % peak at scale 2^scale
                        if ~isempty(T)
                            picoff = minpos;
                        else
                            picoff = [];
                        end
                    else   % unknown case
                    end
                else   % maxp is signficative, but not maxa
                    % inverted T wave
                    if maxppos -minpos >2,
                        ind = zero_crossing(w(minpos:maxppos,scalezerocros));
                        if isempty(ind)
                            ind = zero_crossing(w(minpos:maxppos,scale));
                        end
                        T = minpos + ind -1;
                        picon = minpos;   % For calculating onset and offset
                        picoff = maxppos;
                    else   % unknown case
                    end
                end
            else
                if isempty(maxp),   % maxa is significative, but not maxp
                    % normal T wave
                    if minpos -maxapos >2,
                        ind = zero_crossing(w(maxapos:minpos,scalezerocros));
                        if isempty(ind)
                            ind = zero_crossing(w(maxapos:minpos,scale));
                        end
                        T = maxapos + ind -1;
                        picon = maxapos;
                        picoff = minpos;
                    else   % unknown case
                    end
                else   % both maxa and maxp are significative.  Biphasic wave.
                    % biphasic pos-neg T wave
                    if minpos - maxapos > 2,
                        ind = zero_crossing(flipud(w(maxapos:minpos,scalezerocros)));
                        if isempty(ind)
                            ind = zero_crossing(flipud(w(maxapos:minpos,scale)));
                        end
                        T = minpos - ind +1;
                        picon = maxapos;
                    else   % unknown case
                    end
                    if maxppos - minpos > 2,
                        ind = zero_crossing(flipud(w(minpos:maxppos,scalezerocros)));
                        if isempty(ind)
                            %DUVIDA 18Nov05
                            ind = zero_crossing(flipud(w(minpos:maxppos,scale)));
                        end
                        %DUVIDA 18Nov05
                        Tprima = maxppos- ind +1;
                        picoff = maxppos;
                    else   % unknown case
                    end
                end
            end
        end

        % T wave onset and offset detection


        if ~isempty(picon),
            Ton = waveBoundary('onset', picon, w(max(begwin,picon-T_bound_tol*fs):picon,scale), Kton);
        end
        if ~isempty(picoff),
            Toff=waveBoundary('offset', picoff, w(picoff:min([size(w,1) picoff+T_bound_tol*fs ]) ,scale) , Ktoff);
            if (Toff > endwin),
                Toff = endwin;
            end
        end
    else
        % same window and thresholds as at scale 2^scale

        maxpos = begwin + modulus_maxima(w(begwin+1:endwin,scale2),2,0,+1);
        minpos = begwin + modulus_maxima(w(begwin+1:endwin,scale2),2,0,-1);
        [maxim ind] = max(w(maxpos,scale2));   % The biggest of the positive
        maxpos = maxpos(ind);
        [minim ind] = min(w(minpos,scale2));   % The biggest of the negative
        minpos = minpos(ind);
        if isempty(maxpos),   % If no local positive maximum
            % The maximum will be the first
            % or the last sample
            if (w(begwin,scale2)>=w(endwin,scale2)) && w(begwin,scale2)>0,
                maxpos = begwin; maxim = w(maxpos,scale2);
            elseif (w(endwin,scale2)>=w(begwin,scale2)) && w(endwin,scale2)>0,
                maxpos = endwin; maxim = w(maxpos,scale2);
            end
        end
        if isempty(minpos),
            % the minimum will be the first
            % or the last sample
            if (w(begwin,scale2)<=w(endwin,scale2)) && w(begwin,scale2)<0,
                minpos = begwin; minim = w(minpos,scale2);
            elseif (w(endwin,scale2)<=w(begwin,scale2)) && w(endwin,scale2)<0,
                minpos = endwin; minim = w(minpos,scale2);
            end
        end

        absmax = abs(maxim);
        absmin = abs(minim);
        if i<length(time),
            veficaz = sqrt(mean(w(time(i):time(i+1),scale2).^2));
        else
            veficaz = sqrt(mean(w(time(i):end,scale2).^2));
        end
        hay_ondascale2 = ((absmax>umbraldetT*veficaz)|(absmin>umbraldetT*veficaz));

        if endwin-begwin<(min_vent*fs)   % window shorter than min_vent: no T wave
            hay_ondascale2 =0;
        end
        if hay_ondascale2,
            % look for the T wave at scale 2^scale2 (legacy script t5)
            [T, Tprima, picon, picoff, Ton, Toff] = twave_scale5( ...
                w, begwin, endwin, maxpos, minpos, absmax, absmin, p);
        end
    end
    % Is there a wave

    % Filling the structure with positions
    if isempty(Ton), Ton = NaN; end;
    if isempty(Toff), Toff = NaN;  end;
    if isempty(T), T=NaN; end;
    if isempty(Tprima), Tprima=NaN; end;
    pos.Ton(i) = Ton;
    pos.Toff(i) = Toff;
    pos.T(i) = T;
    pos.Tprima(i) = Tprima;
    T = []; Tprima=[]; picon=[]; picoff=[]; Ton=[]; Toff=[];

end
position.Ton(intervalo(1):intervalo(2)) = pos.Ton+samp(1)-1;
position.Toff(intervalo(1):intervalo(2))= pos.Toff+samp(1)-1;
position.T(intervalo(1):intervalo(2)) = pos.T+samp(1)-1;
position.Tprima(intervalo(1):intervalo(2)) = pos.Tprima+samp(1)-1;
end

%% TWAVE_SCALE5
function [T, Tprima, picon, picoff, Ton, Toff] = twave_scale5(w, begwin, endwin, maxpos, minpos, absmax, absmin, p)
% TWAVE_SCALE5 T wave at scale 2^scale2.
%
%   TWAVE_SCALE5(W, BEGWIN, ENDWIN, MAXPOS, MINPOS, ABSMAX, ABSMIN, P)
%   returns the T peaks, boundary slopes, limits at scale 5, with
%   zero crossings at scalezerocros (fallback scalezerocros2). Called when
%   no T wave is found at scale 2^scale. Kept as in the legacy script,
%   including its known differences with the main case (e.g. the T' zero
%   crossing of the biphasic -+ wave and picoff of the downwards-only wave).
    fs = p.freq;
    scale2 = p.scale2;
    scalezerocros = p.scalezerocros;
    scalezerocros2 = p.scalezerocros2;
    umbralsig = p.umbralsig;
    Tmax_Tmin_time_min = p.Tmax_Tmin_time_min;
    Tmax_Tmin_bifasic = p.Tmax_Tmin_bifasic;
    T_bound_tol = p.T_bound_tol;
    Kton = p.Kton;
    Ktoff = p.Ktoff;
    T = []; Tprima = []; picon = []; picoff = []; Ton = []; Toff = [];

    if absmax >= absmin,   % the greatest modulus maximum is the maximum
        % Now we search the two minima nearest to maxpos, one before and one after
        minapos = max(modulus_maxima(w(begwin+1:maxpos-1,scale2),2,0,-1));
        minapos = begwin + minapos;   % Position of the negative minimum before the maximum
        if isempty(minapos) && (maxpos ~= begwin) && (w(begwin,scale2)<0),
            minapos = begwin;   % If no local minimum before the maximum, take the first sample
        end
        minppos = min(modulus_maxima(w(maxpos+1:endwin,scale2),2,0,-1));
        minppos = maxpos + minppos;   % Position of the positive maximum after the minimum
        if isempty(minppos) && (maxpos ~= endwin) && (w(endwin,scale2)<0),
            minppos = endwin;   % If no local minimum after the maximum, take the last sample
        end

        mina = abs(w(minapos,scale2));   % Amplitude of minimum before maximum
        minp = abs(w(minppos,scale2));   % Amplitude of minimum after maximum

        if (mina < umbralsig*absmax),   % If mina is not big enough
            mina =[];   % forget it
        elseif (maxpos-minapos>Tmax_Tmin_time_min*fs),   % or if ther are more than 150 ms to maxpos
            mina = [];
        end
        if (minp < umbralsig*absmax),   % If minp is not big enough
            minp =[];   % forget it
        elseif (minppos-maxpos>Tmax_Tmin_time_min*fs),   % and also if there are more than 150 ms to maxpos
            minp =[];
        end

        if ~isnan(mina)&~isnan(minp),
            if (mina >= minp)&&(minp < umbralsig*absmax*Tmax_Tmin_bifasic),
                minp = [];
            elseif (minp> mina)&&(mina < umbralsig*absmax*Tmax_Tmin_bifasic),
                mina = [];
            end
        end

        % Test which modulus maxima are significative and find zero crossings
        if isempty(mina),
            if isempty(minp),
                % only upwards T wave
                if maxpos - minapos > 2,
                    ind = zero_crossing(flipud(w(minapos:maxpos,scalezerocros)));   % Scale scalezerocros !!!
                    if isempty(ind)
                        ind = zero_crossing(flipud(w(minapos:maxpos,scale2)));
                    end
                    T = maxpos - ind +1;   % Zero crossing = T wave position
                    picoff = maxpos;   % wavelet  peak to detect offset
                elseif isempty(minapos);   % If there were no minimum, there is no zero crossing
                    T = adjacentExtremum('before', w(begwin:maxpos,scale2),maxpos);   % Take the minimum at scale scale2
                    if ~isempty(T)
                        picoff = maxpos;
                    else
                        picoff = [];
                    end
                else   % unknown case
                end
            else   % minp exists (is significative) but mina not
                % normal T wave
                if minppos -maxpos >2,
                    ind = zero_crossing(w(maxpos:minppos,scalezerocros));
                    if isempty(ind)
                        ind = zero_crossing(w(maxpos:minppos,scalezerocros2));
                    end
                    T = maxpos + ind -1;
                    picon = maxpos;   % For determining onset and offset
                    picoff = minppos;
                else   % unknown case
                end
            end
        else
            if isempty(minp),   % mina exists (is significative) but minp not
                % inverted T wave
                if maxpos -minapos >2,
                    ind = zero_crossing(w(minapos:maxpos,scalezerocros));   % wavelet zero crossing is T wave peak
                    if isempty(ind)
                        ind = zero_crossing(w(minapos:maxpos,scalezerocros2));
                    end
                    T = minapos + ind -1;
                    picon = minapos;
                    picoff = maxpos;
                else   % unknown case
                end
            else   % both mina and minp are significative.  Biphasic wave.
                % biphasic neg-pos T wave
                if maxpos - minapos > 2,
                    ind = zero_crossing(flipud(w(minapos:maxpos,scalezerocros)));
                    if isempty(ind)
                        ind = zero_crossing(flipud(w(minapos:maxpos,scalezerocros2)));
                    end
                    T = maxpos - ind +1;
                    picon = minapos;
                else   % unknown case
                end
                if minppos - maxpos > 2,
                    ind = zero_crossing(flipud(w(maxpos:minppos,scalezerocros)));
                    if isempty(ind)
                        ind = zero_crossing(flipud(w(minapos:maxpos,scalezerocros2)));
                    end
                    Tprima = maxpos + ind -1;
                    picoff = minppos;
                else   % unknown case
                end
            end
        end
    else   % If the greatest modulus maximum is the minimum
        % Search two maxima, one before and one after the minimum
        maxapos = max(modulus_maxima(w(begwin+1:minpos-1,scale2),2,0,1));
        maxapos = begwin + maxapos;
        if isempty(maxapos) && (minpos ~= begwin) && (w(begwin,scale2)>0),
            maxapos = begwin;
        end
        maxppos = min(modulus_maxima(w(minpos+1:endwin,scale2),2,0,1));
        maxppos = minpos + maxppos;
        if isempty(maxppos) && (minpos ~= endwin) && (w(endwin,scale2)>0),
            maxppos = endwin;
        end
        maxa = abs(w(maxapos,scale2));
        maxp = abs(w(maxppos,scale2));
        % See if they are significative
        if (maxa < umbralsig*absmin)
            maxa =[];
        elseif (minpos-maxapos>Tmax_Tmin_time_min*fs),
            maxa = [];
        end
        if (maxp < umbralsig*absmin),
            maxp =[];
        elseif (maxppos-minpos>Tmax_Tmin_time_min*fs),
            maxp = [];
        end
        if ~isnan(maxa)&~isnan(maxp),
            if (maxa >= maxp)&&(maxp < umbralsig*absmin*Tmax_Tmin_bifasic),
                maxp = [];
            elseif (maxp> maxa)&&(maxa < umbralsig*absmin*Tmax_Tmin_bifasic),
                maxa = [];
            end
        end
        % Test which modulus maxima are significative and find zero crossings
        if isempty(maxa),
            if isempty(maxp),
                % only downwards T wave
                if minpos - maxapos > 2,
                    ind = zero_crossing(flipud(w(maxapos:minpos,scalezerocros)));   % Scale scalezerocros
                    if isempty(ind)
                        ind = zero_crossing(flipud(w(maxapos:minpos,scalezerocros2)));
                    end
                    T = minpos - ind +1;
                    picoff = minpos;
                elseif isempty(maxapos);   % If there were no maximum, there is no zero crossing.
                    T = adjacentExtremum('before', w(begwin:minpos,scale2),minpos);   % peak at scale 2^scale2
                    if ~isempty(T)
                        picoff = maxpos;
                    else
                        picoff = [];
                    end
                else   % unknown case
                end
            else   % maxp is signficative, but not maxa
                % inverted T wave
                if maxppos -minpos >2,
                    ind = zero_crossing(w(minpos:maxppos,scalezerocros));
                    if isempty(ind)
                        ind = zero_crossing(w(minpos:maxppos,scalezerocros2));
                    end
                    T = minpos + ind -1;
                    picon = minpos;   % For calculating onset and offset
                    picoff = maxppos;
                else   % unknown case
                end
            end
        else
            if isempty(maxp),   % maxa is significative, but not maxp
                % normal T wave
                if minpos -maxapos >2,
                    ind = zero_crossing(w(maxapos:minpos,scalezerocros));
                    if isempty(ind)
                        ind = zero_crossing(w(maxapos:minpos,scalezerocros2));
                    end
                    T = maxapos + ind -1;
                    picon = maxapos;
                    picoff = minpos;
                else   % unknown case
                end
            else   % both maxa and maxp are significative.  Biphasic wave.
                % biphasic pos-neg T wave
                if minpos - maxapos > 2,
                    ind = zero_crossing(flipud(w(maxapos:minpos,scalezerocros)));
                    if isempty(ind)
                        ind = zero_crossing(flipud(w(maxapos:minpos,scalezerocros2)));
                    end
                    T = minpos - ind +1;
                    picon = maxapos;
                else   % unknown case
                end
                if maxppos - minpos > 2,
                    ind = zero_crossing(flipud(w(minpos:maxppos,scalezerocros)));
                    if isempty(ind)

                        ind = zero_crossing(flipud(w(minpos:maxppos,scalezerocros2)));
                    end
                    Tprima = minpos + ind -1;
                    picoff = maxppos;
                else   % unknown case
                end
            end
        end
    end

    % T wave onset and end
    if ~isempty(picon),
        Ton = waveBoundary('onset', picon, w(max(begwin,picon-T_bound_tol*fs):picon,scale2), Kton);
    end

    if ~isempty(picoff),
        Toff=waveBoundary('offset', picoff, w(picoff:min([size(w,1) picoff+T_bound_tol*fs ]) ,scale2) , Ktoff);
        if (Toff > endwin),
            Toff = endwin;
        end
    end
end


%% PWAVE_DELINEATION
function position = pwave_delineation(samp, time, position, w, intervalo, ultimo_anot, p)
% PWAVE_DELINEATION Delineate the P waves of one excerpt.
%
%   POSITION = PWAVE_DELINEATION(SAMP, TIME, POSITION, W, INTERVALO,
%   ULTIMO_ANOT, P) adds P peaks and boundaries in recording samples.
%
%   For each beat (Martinez et al. 2004, sec. II-D, step 4, R. Almeida):
%     1. Search window before the QRS onset (or before qrs minus
%        finvent_tol_P if there is no onset): from inivent_tol_P before it
%        (but not before the T end, T peak, QRS end or qrs of the previous
%        beat, nor before the last annotation of the previous excerpt) to
%        finvent_tol_P before it. No P wave if the window is shorter than
%        min_vent_P.
%     2. Largest positive and negative modulus maxima of W(:,4) in the
%        window (pwave_peaks). There is a P wave if they are closer than
%        0.11 s and both exceed umbraldetP times the RMS of W(:,4) in the
%        previous RR; otherwise the same is tried at W(:,5).
%     3. A third extreme on the other side larger than umbralsig times the
%        main one makes the wave biphasic. Locate P and any second peak
%        at the zero crossings between the extrema.
%     4. P onset / end: waveBoundary on the same scale from the
%        first / last extreme, within P_bound_tol, thresholds Kpon / Kpoff
%        (the end is limited to the window). If the onset or the end is not
%        found, the P wave is discarded.
%
%   Inputs as qrs_delineation, plus ultimo_anot (last annotation of the
%   previous excerpt, record sample). Outputs Pon, P, Pprima and Poff
%   in record samples.
%
%   Logic identical to the legacy pwavef + pwave_task1. The fixed options
%   of the legacy code (variable "changes" = [1 2 4 5]) are kept.
fs = p.freq;

P = [];  picon=[]; picoff=[]; Pon=[]; Poff=[];
Pprima=[];
changes=[1 2 4 5];   % 3 look for peak on scale 3 instead of scale n

% ------------------------------------------------------------ parameters

umbraldetP=p.umbraldetP;
umbralsig=p.umbralsig;
Kpon= p.Kpon;
Kpoff=p.Kpoff;

if ~isempty(intervalo)
    for i = 1:length(unique(intervalo(1):intervalo(end)))
        maxapos=[];
        minapos=[];
        minppos=[];
        maxppos=[];
        % First know (or guess) were is the QRS onset for this beat

        if ~isnan(position.QRSon(i+intervalo(1)-1)) && (position.QRSon(i+intervalo(1)-1)-samp(1)+1)<time(i)
            qrson = position.QRSon(i+intervalo(1)-1)-samp(1)+1;
        else
            qrson = time(i) - p.finvent_tol_P*fs;
        end

        inivent = round(p.inivent_tol_P*fs);
        if (i-1+intervalo(1)-1)>1,   % Protection, window to begin after Toff of last beat
            if ~isnan(position.Toff(i-1+intervalo(1)-1)),
                inivent = min(inivent, qrson-(position.Toff(i-1+intervalo(1)-1)-samp(1)+1));
            elseif ~isnan(position.T(i-1+intervalo(1)-1)),
                inivent = min(inivent, qrson-(position.T(i-1+intervalo(1)-1)-samp(1)+1));
            elseif ~isnan(position.QRSoff(i-1+intervalo(1)-1)),
                inivent = min(inivent, qrson-(position.QRSoff(i-1+intervalo(1)-1)-samp(1)+1));
            else
                inivent = min(inivent, round(qrson-(position.qrs(i-1+intervalo(1)-1)-samp(1)+1)));
            end
        end
       finvent = round(p.finvent_tol_P*fs);
        ultimo_anot = ultimo_anot - samp(1)+1;
        % last anotation of the previous segment can overlap with the present one
        if (i==1 && ultimo_anot>=1),   % Protection in case it is the first beat
            begwin = round(max([1 qrson-inivent+1 ultimo_anot+1]));
        else
            begwin = round(max(1, qrson-inivent+1));
        end
        endwin =  round(max(1,qrson- finvent+1));
        if endwin-begwin>=p.min_vent_P*fs;
            n=4;   % We work at scale 4 first
            [hay_onda, maxpos, minpos, absmax, absmin] = pwave_peaks(w, begwin, endwin, n, intervalo, time, i, umbraldetP, fs);
            if ~hay_onda,   % look in the scale 5
                n=5;
                [hay_onda, maxpos, minpos, absmax, absmin] = pwave_peaks(w, begwin, endwin, n, intervalo, time, i, umbraldetP, fs);
            end
        else
            hay_onda=0;
        end
        % deciding the morphology and marking the peak(s), onset and offset on the scale n
        if hay_onda && (sum(changes==2)==1 || n==4)

            if sum(changes==3)==1
                m=3;   % zero crossings in the m scale
            else
                m=n;   % zero crossings in the m=n scale
            end
            if sum(changes==1)==1   % look for other significant extreme points - biphasic P waves
                if absmax>absmin   % look for a minimum in opposite side to absmin
                    if maxpos < minpos,   % look for a minimum before maxpos
                        minapos = begwin + modulus_maxima(w(begwin+1:maxpos,n),2,0,-1);   % minimum of minima
                        [minaim ind] = min(w(minapos,n));
                        minapos = minapos(ind);
                        if abs(minaim)<umbralsig*absmax;   % non significant
                            minapos=[];
                        end
                    else   % look for a minimum after maxpos
                        minppos = maxpos + modulus_maxima(w(maxpos+1:endwin,n),2,0,-1);   % minimum of minima
                        [minpim ind] = min(w(minppos,n));
                        minppos = minppos(ind);
                        if abs(minpim)<umbralsig*absmax   % non significant
                            minppos=[];
                        end
                    end
                else   % look for a maximum in opposite side to absmax
                    if minpos<maxpos,   % look for a maximum before minpos
                        maxapos = begwin + modulus_maxima(w(begwin+1:minpos,n),2,0,1);   % maximum of maxima
                        [maxaim ind] = max(w(maxapos,n));
                        maxapos = maxapos(ind);
                        if abs(maxaim)<umbralsig*absmin   % non significant
                            maxapos=[];
                        end
                    else   % look for a maximum after minpos
                        maxppos = minpos + modulus_maxima(w(minpos+1:endwin,n),2,0,1);   % maximum of maxima
                        [maxpim ind] = max(w(maxppos,n));
                        maxppos = maxppos(ind);
                        if abs(maxpim)<umbralsig*absmin   % non significant
                            maxppos=[];
                        end
                    end
                end
            end
            if isempty(maxapos)&& isempty(minapos)&&isempty(maxppos)&& isempty(minppos)
                if maxpos < minpos   % normal P wave
                    if minpos - maxpos >2,
                        ind = zero_crossing(w(maxpos:minpos,m));   % First zero crossing after maxpos
                        if isempty(ind) && sum(changes==5)==1   % look in  the n scale
                            ind = zero_crossing(w(maxpos:minpos,n));
                        end
                        P = maxpos + ind -1;
                        picon = maxpos;   % For detecting onset and offset
                        picoff = minpos;
                    end
                else   % inverted P wave
                    if maxpos -minpos >2,
                        ind = zero_crossing(w(minpos:maxpos,m));   % First zero crossing after minpos
                        if isempty(ind) && sum(changes==5)==1   % look in  the n scale
                            ind = zero_crossing(w(minpos:maxpos,n));
                        end
                        P = minpos + ind -1;
                        picon = minpos;   % For detecting onset and offset
                        picoff = maxpos;
                    end
                end
            elseif ~isempty(maxapos)|| ~isempty(maxppos)   % P bifasica + -
                [extra]= sort([minpos maxpos maxapos maxppos]);
                if extra(2)-extra(1) >2,
                    ind = zero_crossing(w(extra(1):extra(2),m));   % First zero crossing after picon
                    if isempty(ind) && sum(changes==5)==1   % look in  the n scale
                        ind = zero_crossing(w(extra(1):extra(2),n));
                    end
                    P = extra(1) + ind -1;
                    picon=extra(1);   % For detecting onset, offset
                end
                if extra(3)-extra(2) >2,
                    ind = zero_crossing(w(extra(2):extra(3),m));   % First zero crossing after extra
                    if isempty(ind) && sum(changes==5)==1   % look in  the n scale
                        ind = zero_crossing(w(extra(2):extra(3),n));
                    end
                    Pprima = extra(2) + ind -1;
                    picoff=extra(3);   % For detecting onset, offset
                end
            elseif ~isempty(minapos)|| ~isempty(minppos)   % P bifasica - +
                [extra]= sort([minpos maxpos minapos minppos]);   % For detecting onset, offset and intermediate extreme
                if extra(2)-extra(1) >2,
                    ind = zero_crossing(w(extra(1):extra(2),m));   % First zero crossing after picon
                    if isempty(ind) && sum(changes==5)==1   % look in  the n scale
                        ind = zero_crossing(w(extra(1):extra(2),n));
                    end
                    P = extra(1) + ind -1;
                    picon=extra(1);   % For detecting onset, offset
                end
                if extra(3)-extra(2) >2,
                    ind = zero_crossing(w(extra(2):extra(3),m));   % First zero crossing after extra
                    if isempty(ind) && sum(changes==5)==1   % look in  the n scale
                        ind = zero_crossing(w(extra(2):extra(3),n));
                    end
                    Pprima = extra(2) + ind -1;
                    picoff=extra(3);   % For detecting onset, offset
                end
            end
            % P wave onset and offset detection
            if ~isempty(picon),
                Pon = waveBoundary('onset', picon, w(max(begwin,picon-p.P_bound_tol*fs):picon,n), Kpon);
            end
            if ~isempty(picoff),
                Poff=waveBoundary('offset', picoff, w(picoff:min(picoff+p.P_bound_tol*fs,endwin),n), Kpoff);
            end
            if isempty(P)&& sum(changes==4)==1
                Pon=[];Poff=[];P=[];
            end
            if (isempty(Pon) || isempty(Poff)),
                Pon=[];Poff=[];P=[];   % Why?!!!!!!!!!
            end
            maxapos=[]; maxppos=[];minapos=[];minppos=[];
            maxpos=[]; minpos=[];
        else
            maxpos=[]; minpos=[];
        end
        % If maxima too small or too separated, there is no P wave
        % Filling the structure with positions
        if isempty(Pon), Pon = NaN; end;
        if isempty(Poff), Poff = NaN; end;
        if isempty(P), P=NaN; n=NaN; end;
        if isempty(Pprima), Pprima=NaN; end;
        if isempty(picoff), picoff=NaN; end;
        if isempty(picon), picon=NaN; end;
        pos.Pon(i) = Pon;
        pos.Poff(i) = Poff;
        pos.P(i) = P;
        pos.Pprima(i) = Pprima;
        P = [];  picon=[]; picoff=[]; Pon=[]; Poff=[];
        Pprima=[];
    end

    if exist('pos','var')
        position.Pon(intervalo(1):intervalo(2)) = pos.Pon+samp(1)-1;
        position.Poff(intervalo(1):intervalo(2))=  pos.Poff+samp(1)-1;
        position.P(intervalo(1):intervalo(2)) = pos.P+samp(1)-1;
        position.Pprima(intervalo(1):intervalo(2)) = pos.Pprima+samp(1)-1;
    elseif ~isempty(intervalo)
        position.Pon(intervalo(1):intervalo(2)) = NaN;
        position.Poff(intervalo(1):intervalo(2))=  NaN;
        position.P(intervalo(1):intervalo(2)) = NaN;
        position.Pprima(intervalo(1):intervalo(2)) = NaN;
    end
end
end

%% PWAVE_PEAKS
function [hay_onda, maxpos, minpos, absmax, absmin] = pwave_peaks(w, begwin, endwin, n, intervalo, time, i, umbraldetP, fs)
% PWAVE_PEAKS Main extremes of a P wave at scale 2^n.
%
%   PWAVE_PEAKS(W, BEGWIN, ENDWIN, N, INTERVALO, TIME, I, UMBRALDETP, FS) finds the
%   largest positive (maxpos) and negative (minpos) modulus maxima of
%   W(:,n) in [begwin, endwin] (or the window ends if there are none), and
%   whether they form a P wave: closer than 0.11 s and both above
%   umbraldetP times the RMS of W(:,n) in the previous RR (VEFICAZ).
    maxpos = begwin + modulus_maxima(w(begwin+1:endwin,n),2,0,+1);
    minpos = begwin + modulus_maxima(w(begwin+1:endwin,n),2,0,-1);
    [maxim ind] = max(w(maxpos,n));
    maxpos = maxpos(ind);
    [minim ind] = min(w(minpos,n));
    minpos = minpos(ind);

    % If no local maxima and minima, take first or last sample
    if isempty(maxpos),
        if (w(begwin,n)>=w(endwin,n)) && w(begwin,n)>0,
            maxpos = begwin; maxim = w(maxpos,n);
        elseif (w(endwin,n)>=w(begwin,n)) && w(endwin,n)>0,
            maxpos = endwin; maxim = w(maxpos,n);
        end
    end
    if isempty(minpos),
        if (w(begwin,n)<=w(endwin,n)) && w(begwin,n)<0,
            minpos = begwin; minim = w(minpos,n);
        elseif (w(endwin,n)<=w(begwin,n)) && w(endwin,n)<0,
            minpos = endwin; minim = w(minpos,n);
        end
    end

    absmax = abs(maxim);
    absmin = abs(minim);

    % Calculate Veficaz (Vrms) for the beat at scale n

    if  intervalo(1)~=intervalo(2) || length(intervalo)~=2 || (length(time)==1 && intervalo(i)~=1),
        if i~=1
            veficaz = sqrt(mean(w(time(i-1):time(i),n).^2));
        else   % Other ones
            veficaz = sqrt(mean(w(1:time(i),n)).^2);
        end
    else
        if intervalo(i)~=1
            veficaz = sqrt(mean(w(time(1):time(2),n).^2));
        else   % Other ones
            veficaz = sqrt(mean(w(1:time(1),n)).^2);
        end
    end

    hay_onda = (abs(maxpos-minpos)<0.11*fs)& ((absmax>umbraldetP*veficaz)&(absmin>umbraldetP*veficaz));
    if isempty(hay_onda)
        hay_onda = 0;
    end
    % If maxima too small or too separated, there is no P wave
end
