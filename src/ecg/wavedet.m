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
%   WAVEDETFILTERS(FS). Omit this option to prepare the filters internally.
%   The same bank can be used on other ECG recordings sampled at FS.
%
%   Example:
%     [rWaveTimes, qrsTimes, wavelets] = wavedet(ecg, fs);
%     fiducials = wavedel(ecg, fs, qrsTimes, wavelets);
%
%     bank = wavedetfilters(fs);
%     r1 = wavedet(ecg1, fs, 'FilterBank', bank);
%     r2 = wavedet(ecg2, fs, 'FilterBank', bank);
%
%   See also WAVEDETFILTERS, WAVEDEL, PANTOMPKINS


narginchk(2, 4);
nargoutchk(0, 3);

parser = inputParser;
addWaveletInputs(parser, mfilename, fs);
parse(parser, ecg, fs, varargin{:});
ecg = double(ecg(:));
fs = double(fs);

[wavelets, p] = prepareWavelets(ecg, fs, nargout >= 3, [], parser.Results.FilterBank);

% Carry the last QRS and refractory period across overlapping excerpts.
capacity = round((numel(ecg) - 1) / fs * 2);
position = struct('qrs', zeros(1, capacity), 'R', nan(1, capacity));
lastQrs = 1;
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
    threshold = 0.5 * sqrt(mean(w.^2, 1, 'omitnan'));
    threshold(4) = 2 * threshold(4);
    [position, lastQrs, beatRange, numBeats, blockQrs, p] = ...
        detectQrsBlock(position, firstNewSample, samples, w, threshold(:), ...
        lastQrs, numBeats, lastAnnotation, p);
    firstNewSample = block.last;
    if isempty(blockQrs)
        continue;
    end

    % Use QRS morphology to distinguish R from S or R prime at the main mark.
    [position, lastBeat, lastAnnotation] = delineateQrs(samples, blockQrs, ...
        position, w, beatRange, p, lastAnnotation, annotationType);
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

% Give the returned transform its own mutable MATLAB filter objects.
if nargout >= 3 && ~isempty(parser.Results.FilterBank) && wavelets.filters.design == 1
    for scale = 1:numel(wavelets.filters.scaleFilters)
        wavelets.filters.scaleFilters(scale) = copy(wavelets.filters.scaleFilters(scale));
    end
end
end


%% DETECTQRSBLOCK
function [position, lastQrs, beatRange, numBeats, blockQrs, p] = detectQrsBlock( ...
    position, firstNewSample, recordSamples, w, thresholds, lastQrs, numBeats, lastAnnotation, p)
% DETECTQRSBLOCK Detect the QRS complexes of one excerpt.
%
%   [POSITION, LASTQRS, BEATRANGE, NUMBEATS, BLOCKQRS, P] =
%   DETECTQRSBLOCK(POSITION, FIRSTNEWSAMPLE, RECORDSAMPLES, W, THRESHOLDS,
%   LASTQRS, NUMBEATS, LASTANNOTATION, P) detects this excerpt's beats.
%
%   Detection with the wavelet transform (Martinez et al. 2004, sec. II-D, step 1):
%     1. Modulus maxima at scale 2^4 above thresholds(4) are followed down to
%        scales 2^3, 2^2 and 2^1 (largest maximum of the same sign within
%        +-nghbhd). Each chain is a "maximum line".
%     2. Lines are discarded if their regularity (log of the modulus at 2^3)
%        is too low (thmax, thfraction), if they are isolated (intvlthr2) or
%        redundant (intvlthr1, redundancyWindowFactor, peakRatio), or if there is no
%        peak around them at scale 2^2 (pictime).
%     3. Each pair of opposite-sign lines closer than intvlthr1 defines a
%        QRS: its fiducial point is the zero crossing of W(:,1) between them
%        (searched up to timelapthr after the first line).
%     4. Candidates closer than refrper are resolved keeping the one with
%        the largest amplitude.
%     5. Search-back (searchBackQrs, with lower thresholds) in RR intervals
%        too long (rrmaxlim, rrmaxmaxlim, rrmaxlimsec, minSearchbackWindow), at the
%        beginning and in a final gap (gapthrs).
%     6. Beats not complete in this excerpt (pwaveout, twaveout), already
%        detected in the previous one (refrper) or before the last
%        annotation of the previous excerpt (lastAnnotation) are dropped.
%
%   Inputs
%     position        fiducial samples for the recording
%     firstNewSample  last sample analysed in the previous excerpt
%     recordSamples   recording sample for each row of w
%     w               wavelet transform of the excerpt (rows x 5)
%     thresholds      detection threshold at each scale (5x1)
%     lastQrs         last detected QRS in recording samples
%     numBeats        number of beats detected so far
%     lastAnnotation  last annotated sample of the previous excerpt
%     p               parameters from waveletDefaults
%
%   Outputs
%     beatRange       [first last] beat numbers for this excerpt
%     blockQrs        QRS positions as rows of w
%     p               refractory period history, updated if adaptation is enabled
%     The recording positions, last QRS and beat count are updated as well.
%
%   Logic identical to the legacy fiducialf (BioSigBrowser, R. Almeida,
%   J.P. Martinez), except for one fix: see the NOTE in the search-back of
%   the initial gap.
fs = p.freq;
if p.refractoryReduction>=1
    p.refractoryReduction=0.9;
end

refrper=p.refrper(end);
peakRatio=p.peakRatio;
beatRange=[];
first = firstNewSample-round(recordSamples(1))+1;
first = max(ceil(fs*p.firstmin), first - ceil(1*fs));

% Follow same-polarity modulus maxima from scale 4 down to scale 1.
% Each column of m tracks one candidate across the four scales.
n = modulusMaxima(w(:,4),first,thresholds(4),0);

if ~isempty(n)
    polarity = sign(w(n,4))';   % Maximum or minimum?
    searchRadius = ceil(fs*p.nghbhd);   % Definition of neighborhood 25 ms.
    m = zeros(4,length(n));
    m(4,:) = n';   % Positions of maximum moduli
    for k = 1:size(m,2)   % For each maximum at scale 4
        n3 = modulusMaxima(w(max(1,n(k)-searchRadius):min(n(k)+searchRadius,size(w,1)),3),2,thresholds(3),polarity(k));
        n3 =n(k)-searchRadius-1+n3;   % Check the neighborhood at scale 3
        num = length(n3);
        if num>0
            if num==1   % If only one neighbour maximum
                m(3,k)= n3;   % at scale 3
            elseif num>1   % If more than one
                amplitudes = abs(w(n3,3));
                if peakRatio > 1 && any(isfinite(amplitudes) & amplitudes > 0)
                    % Main detection follows the strongest of the available peaks.
                    [~,ind]=max(amplitudes);
                    m(3,k)= n3(ind);
                else   % Choose the one with minimum distance
                    [~,ind]=min(abs(m(4,k)-n3));
                    m(3,k)= n3(ind);
                end
            end
        end
    end
    ind = find(m(3,:)==0);   % Discard all maximum lines with no
    m(:,ind) = [];   % associated maximum at scale 3
    polarity(ind)= [];

    % Search for maximum modula in the neighborhood at scale 2
    for k = 1:size(m,2)
        n2 =modulusMaxima(w(max(1,m(3,k)-searchRadius):min(m(3,k)+searchRadius,size(w,1)),2),2,thresholds(2),polarity(k));
        n2 =m(3,k)-searchRadius-1+n2;
        num = length(n2);
        if num>0
            if num==1   % If only one neighbour maximum
                m(2,k)= n2;   % at scale 2
            elseif num>1   % If more than one
                amplitudes = abs(w(n2,2));
                if peakRatio > 1 && any(isfinite(amplitudes) & amplitudes > 0)
                    [~,ind]=max(amplitudes);
                    m(2,k)= n2(ind);
                else   % shortest distance
                    [~,ind]=min(abs(m(3,k)-n2));
                    m(2,k)= n2(ind);
                end
            end
        end
    end

    ind = find(m(2,:)==0);   % Discard all maximum lines with no

    m(:,ind) = [];   % associated maximum at scale 2
    polarity(ind)=[];

    for k = 1:size(m,2)
        n1 = modulusMaxima(w(max(1,m(2,k)-searchRadius):min(m(2,k)+searchRadius,size(w,1)),1),2,thresholds(1),polarity(k));
        n1 =m(2,k)-searchRadius-1+n1;
        num = length(n1);
        if num>0
            if num==1   % If only one neighbour maximum
                m(1,k)= n1;   % at scale 1
            elseif num>1   % If more than one
                amplitudes = abs(w(n1,1));
                if peakRatio > 1 && any(isfinite(amplitudes) & amplitudes > 0)
                    [~,ind]=max(amplitudes);
                    m(1,k)= n1(ind);
                else   % shortest distance
                    [~,ind]=min(abs(m(2,k)-n1));
                    m(1,k)= n1(ind);
                end
            end
        end
    end
    ind = find(m(1,:)==0);   % Discard all maximum lines with no

    m(:,ind) = [];   % associated maximum at scale 1
    polarity(ind)=[];
    % Reject weak maxima lines using their log magnitude at scale 3.
    alpha = log(abs(w(m(3,:),3)));
    th=min(p.thmax,mean(alpha)-p.thfraction);
    ind = find(alpha<=th);
    if ~isempty(ind)
        m(:,ind) = [];
        polarity(ind)=[];
    end
    thresinterval2 = ceil(p.intvlthr2* fs);
    % threshold interval to consider isolated maximum lines
    ind = find( ((m(1,2:end-1)-m(1,1:end-2))>thresinterval2) ...
        &      (m(1,3:end)- m(1,2:end-1))>thresinterval2)+1;

    if size(m,2)<2 && ~isempty(ind), ind=1; end   % when only one maximum
    m(:,ind) = [];   % Discard isolated maximum lines
    polarity(ind)=[];
    % Threshold interval for considering redundancy
    redundant = false(1, size(m,2));
    thresinterval = ceil(p.intvlthr1*fs);
    for l = find(polarity>0)   % For each positive maximum line
        if ~redundant(l)   % If it has not been declared redundant yet
            ind=find((m(3,:)>m(3,l)-p.redundancyWindowFactor*thresinterval)&(m(3,:)<m(3,l)+p.redundancyWindowFactor*thresinterval)&polarity>0);
            if length(ind)>1   % If more than one --> redundancy
                [~,ind2]= max(abs(w(m(3,ind),3)));
                ind(ind2)=[];
                redundant(ind) = true;
            end
        end
    end
    m(:,redundant)=[];   % Discard redundant lines
    polarity(redundant)=[];
    redundant = false(1, size(m,2));
    for l = find(polarity>0)   % For each remaining positive maximum line
        ind=find((m(3,:)>m(3,l)-thresinterval)&(m(3,:)<m(3,l)+thresinterval)&polarity<0);
        % Search for negative minima near it
        if length(ind)>1   % If more than one ---> redundancy
            heightPerSample = abs(w(m(3,ind),3)./(m(3,ind)'-m(3,l)));
            [mx,indmx]=max(heightPerSample);
            ind2=ind;
            heightPerSample(indmx)=[]; ind2(indmx)=[];
            if all((mx./heightPerSample)>peakRatio)
                redundant(ind2) = true;
            else
                [~,aux2]=min(abs(m(3,l)-m(3,ind)));
                ind(aux2)=[];
                redundant(ind) = true;
            end
        end
    end
    m(:,redundant)=[];   % Discard redundant lines
    polarity(redundant)=[];
    redundant = false(1, size(m,2));
    for l = find(polarity<0)   % For each remaining negative minimum line
        ind = find((m(3,:)>m(3,l)-thresinterval)&(m(3,:)<m(3,l)+thresinterval)&polarity>0);
        % Search for positive maxima near it
        if length(ind)>1   % If more than one ----> redundancy
            heightPerSample = abs(w(m(3,ind),3)./(m(3,ind)'-m(3,l)));
            [mx,indmx]=max(heightPerSample);
            ind2=ind;
            heightPerSample(indmx)=[]; ind2(indmx)=[];
            if all((mx./heightPerSample)>peakRatio)
                redundant(ind2) = true;
            else
                [~,aux2]=min(abs(m(3,l)-m(3,ind)));
                ind(aux2)=[];   % RULE 1
                redundant(ind) = true;
            end
        end
    end
    m(:,redundant)=[];   % Discard redundant lines
    polarity(redundant)=[];
    % Removing redundant lines can leave previously supported lines isolated.
    ind = find( ((m(1,2:end-1)-m(1,1:end-2))>thresinterval2) ...
        &      (m(1,3:end)- m(1,2:end-1))>thresinterval2)+1;
    if size(m,2)<2 && ~isempty(ind), ind=1; end   % when only one maximum
    m(:,ind) = [];   % Discard isolated maximum lines
    polarity(ind)=[];
    if size(m,2)<2
        m=[];
        polarity=[];
    end
    linesToRemove = false(1, size(m,2));
    % Require a nearby scale-2 extremum on at least one side.
    for ii=1:size(m,2)
        pa = adjacentExtremum('before', w(max(1,m(2,ii)-round(p.pictime*fs)):m(2,ii),2),m(2,ii));
        % first peak before detected qrs position at scale 2
        pp = adjacentExtremum('after', w(m(2,ii):min(size(w,1),m(2,ii)+round(p.pictime*fs)),2),m(2,ii));
        if isempty(pa) && isempty(pp)
            linesToRemove(ii) = true;
        end
    end
    m(:,linesToRemove)=[];
    polarity(linesToRemove)=[];
    % Mark each QRS at the scale-1 zero crossing between opposite slopes.
    crossingWindow = ceil(p.timelapthr*fs);   % the two maximum lines defining a QRS
    % should not be separated more than timelapthr
    samplesByLine = cell(1, size(m,2));
    amplitudeByLine = cell(1, size(m,2));
    if size(m,2)>1
        for l = find(polarity>0)   % For each positive maximum line
            if (l==1)   % Special case: first line
                if (polarity(2)<0)&&(m(1,2)-m(1,1)<thresinterval)
                    ind = zeroCrossing(w(m(1,l):min(m(1,l)+crossingWindow,size(w,1)),1));
                    % Zero crossing at scale 1
                    samplesByLine{l} = ind+m(1,l)-1;
                    amplitudeByLine{l} = abs(w(m(1,l))-w(m(1,l+1)));
                end
            elseif (l==size(m,2))   % Special case: last line
                if (polarity(l-1)<0)&&(m(1,end)-m(1,end-1)<thresinterval)
                    ind = zeroCrossing(w(m(1,l-1):min(m(1,l-1)+crossingWindow,size(w,1)),1));
                    samplesByLine{l} = ind+m(1,l-1)-1;
                    amplitudeByLine{l} = abs(w(m(1,l-1))-w(m(1,l)));
                end
            elseif polarity(l+1)<0 && ((polarity(l-1)>0) ...
                    || ((m(1,l+1)-m(1,l))<(m(1,l)-m(1,l-1))))
                ind = zeroCrossing(w(m(1,l):min(m(1,l)+crossingWindow,size(w,1)),1));
                samplesByLine{l} = ind+m(1,l)-1;
                amplitudeByLine{l} = abs(w(m(1,l))-w(m(1,l+1)));
            elseif polarity(l-1)<0
                ind = zeroCrossing(w(m(1,l-1):min(m(1,l-1)+crossingWindow,size(w,1)),1));
                samplesByLine{l} = ind+m(1,l-1)-1;
                amplitudeByLine{l} = abs(w(m(1,l-1))-w(m(1,l)));
            end
        end
    end
    blockQrs = [samplesByLine{:}];
    candidateAmplitude = [amplitudeByLine{:}];

    % Keep the stronger candidate within each refractory interval.
    if ~isempty(blockQrs)
        blockQrs = resolveRefractoryPeriod(blockQrs, candidateAmplitude, ceil(refrper*fs));
        if abs(recordSamples(blockQrs(1)) - lastQrs)< refrper*fs   % refractory period after the
            blockQrs(1)=[];
        end   % last beat of the previous excerpt
    end
    % Search long RR intervals again with lower detection thresholds.
    if ~isempty(blockQrs)
        if length(blockQrs)>1
            rr = ([max(recordSamples(blockQrs(1))-lastQrs,blockQrs(1)) blockQrs(2:end)-blockQrs(1:end-1)]);
            medianRr = [rr(1) 0.5*(rr(1)+rr(2)) median([rr(3:end);rr(2:end-1);rr(1:end-2)])];
            ind = find((rr(2:end)>p.rrmaxlim*medianRr(1:end-1)) & (rr(1:end-1)>p.rrmaxmaxlim*fs) |  rr(2:end)>p.rrmaxlimsec*fs);
            % adaptive refractory period (only if refractoryReduction > 0)
            if p.refractoryReduction>0 && refrper>0.250
                while sum(medianRr<refrper*fs*4/3)/length(medianRr)>0.6
                    refrper=refrper*p.refractoryReduction;
                end
                if p.refrper(end)~=refrper
                    p.refrper(end+1)=refrper;
                    p.refrperdef(end+1)=recordSamples(blockQrs(1));
                end
            end
            recoveredByGap = cell(1, numel(ind));
            for k = 1:numel(ind)
                l = ind(k);
                searchSamples = (blockQrs(l)+ceil(refrper*fs)) : (blockQrs(l+1)-ceil(refrper*fs));
                if length(searchSamples)>p.minSearchbackWindow*fs
                    recoveredByGap{k} = searchBackQrs(w(searchSamples,:), searchSamples(1), thresholds', th, p);
                end
            end
            blockQrs = [blockQrs recoveredByGap{:}];
        else   % only one detection
            if blockQrs > max(p.gapthrs,ceil(refrper*fs))   % initial gap
                if (~exist('th','var') || isnan(th)), th = p.thmax ; end
                % NOTE: the legacy code indexed w(1:k) (first column only), which
                % made searchBackQrs fail; the whole transform is passed here.
                recoveredQrs = searchBackQrs(w(1:(blockQrs-ceil(refrper*fs)),:), 1, thresholds', th, p);
                blockQrs = [blockQrs recoveredQrs];
            end
        end
    else   % in case there is no detection, searchback anyway
        if (~exist('th','var') || isnan(th)), th = p.thmax ; end
        recoveredQrs = searchBackQrs(w, 1, thresholds', th, p);
        blockQrs = recoveredQrs;
    end
    if ~isempty(blockQrs)
        blockQrs = sort(blockQrs);
        if length(blockQrs)>1
            rr = ([recordSamples(blockQrs(1))-lastQrs, blockQrs(2:end)-blockQrs(1:end-1)]);
            medianRr = [rr(1) 0.5*(rr(1)+rr(2)) median([rr(3:end);rr(2:end-1);rr(1:end-2)])];
        else
            medianRr =1;
        end
        if length(w)-blockQrs(end) >  p.gapthrs*medianRr   % If there is a final "gap"
            searchSamples= (blockQrs(end)+ceil(refrper*fs) : length(w));
            if length(searchSamples)>p.minSearchbackWindow*fs
                recoveredQrs = searchBackQrs(w(searchSamples,:), searchSamples(1), thresholds', th, p);
                blockQrs = [blockQrs recoveredQrs];
            end
        end
        % The excerpt overlap provides P and T context at the block edges.
        if (blockQrs(1) <= p.pwaveout*fs)
            blockQrs(1)=[];
        end
        % If the P-wave is not in the present segment, discard the beat, because the
        % the beat should have been detected in the last segment.
        if ~isempty(lastQrs)
            blockQrs(recordSamples(blockQrs)<= lastQrs + refrper*fs)=[];
        end
        if ~isempty(blockQrs)
            if recordSamples(blockQrs(1))<=lastAnnotation
                blockQrs(1)=[];
            end
            if (length(w)-blockQrs(end) < p.twaveout*fs)   % T wave not inside this excerpt:
                blockQrs(end)=[];   % the beat is detected in the next one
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
    beatRange=[];blockQrs=[];
end
end


%% SEARCHBACKQRS
function recoveredQrs = searchBackQrs(w, firstSample, thresholds, regularityThreshold, p)
% SEARCHBACKQRS Search back for missed QRS complexes.
%
%   RECOVEREDQRS = SEARCHBACKQRS(W, FIRSTSAMPLE, THRESHOLDS,
%   REGULARITYTHRESHOLD, P) repeats QRS detection in a gap
%   with lower thresholds:
%     - the thresholds are halved (scale 2^4: divided by 4),
%     - the regularity threshold is REGULARITYTHRESHOLD - P.searchbackRegularityMargin,
%     - redundancy is checked within P.searchbackRedundancyFactor * intvlthr1.
%   Isolated lines (more than intvlthr2 from their neighbours), a single
%   line, or two lines too far apart are discarded; lines without a peak
%   at scale 2^2 within pictime are discarded; candidates closer than
%   refrper keep the largest one.
%
%   W             wavelet transform of the search interval (rows x 5)
%   FIRSTSAMPLE   first row of the search interval in the excerpt
%   THRESHOLDS    detection thresholds for the excerpt (1x5)
%   RECOVEREDQRS  recovered QRS positions in excerpt samples
%
%   Logic identical to the legacy searchbk.
freq = p.freq;

searchbackRegularityMargin=p.searchbackRegularityMargin;
peakRatio=p.peakRatio;
crossingWindow = ceil(p.timelapthr*freq);

% Halve all scale thresholds and halve the scale-4 threshold once more.
thresholds = thresholds/2;
thresholds(4) = thresholds(4)/2;

n = modulusMaxima(w(:,4),2,thresholds(4),0);   % Search maximum moduli at scale 4
searchRadius = ceil(freq*p.nghbhd);

% Each column follows one candidate from scale 4 to the finer scales.
m = zeros(4,length(n));
polarity = sign(w(n,4))';
if ~isempty(n)
    m(4,:) = n';
end

for k = 1:size(m,2)
    window = [max(n(k)-searchRadius,1), min(n(k)+searchRadius,size(w,1))];
    n3 = modulusMaxima(w(window(1):window(2),3),2,thresholds(3),polarity(k));
    n3 =window(1)-1+n3;
    num = length(n3);
    if num>0
        if num==1
            m(3,k)= n3;
        elseif num>1
            amplitudes = abs(w(n3,3));
            if nnz(max(amplitudes)./amplitudes < peakRatio) == 1
                [~,ind]=max(amplitudes);
                m(3,k)= n3(ind);
            else   % minimum distance
                [~,ind]=min(abs(m(4,k)-n3));
                m(3,k)= n3(ind);
            end
        end
    end
end
ind = find(m(3,:)==0);
m(:,ind) = [];
polarity(ind) = [];

% Search for maximum moduli in the neighborhood at scale 2
for k = 1:size(m,2)
    window = [max(m(3,k)-searchRadius,1), min(m(3,k)+searchRadius,size(w,1))];
    n2 =modulusMaxima(w(window(1):window(2),2),2,thresholds(2),polarity(k));
    n2 =window(1)-1+n2;
    num = length(n2);
    if num>0
        if num==1
            m(2,k)= n2;
        elseif num>1
            amplitudes = abs(w(n2,2));
            if nnz(max(amplitudes)./amplitudes < peakRatio) == 1
                [~,ind]=max(amplitudes);
                m(2,k)= n2(ind);
            else   % shortest distance
                [~,ind]=min(abs(m(3,k)-n2));
                m(2,k)= n2(ind);
            end
        end
    end
end
ind = find(m(2,:)==0);
m(:,ind) = [];
polarity(ind) = [];

for k = 1:size(m,2)
    window = [max(m(2,k)-searchRadius,1), min(m(2,k)+searchRadius,size(w,1))];
    n1 =modulusMaxima(w(window(1):window(2),1),2,thresholds(1),polarity(k));
    n1 =window(1)-1+n1;
    num = length(n1);
    if num>0
        if num==1
            m(1,k)= n1;
        elseif num>1
            amplitudes = abs(w(n1,1));
            if nnz(max(amplitudes)./amplitudes < peakRatio) == 1
                [~,ind]=max(amplitudes);
                m(1,k)= n1(ind);
            else   % shortest distance
                [~,ind]=min(abs(m(2,k)-n1));
                m(1,k)= n1(ind);
            end
        end
    end
end

ind = find(m(1,:)==0);   % Discard all maximum lines with no
m(:,ind) = [];   % associated maximum at scale 1
polarity(ind) = [];

% Reject weak maxima lines using the lower search-back threshold.
alpha = log(abs(w(m(3,:),3)));
ind = find(alpha <= regularityThreshold-searchbackRegularityMargin);
m(:,ind) = [];
polarity(ind) = [];

thresinterval = ceil(p.intvlthr2 * freq);

if size(m,2)>2
    ind = find( ((m(1,2:end-1)-m(1,1:end-2))>thresinterval) ...
        &      (m(1,3:end)- m(1,2:end-1))>thresinterval)+1;
    if (m(1,2)-m(1,1))>thresinterval
        ind = [1 ind];
    end
    if (m(1,end)-m(1,end-1))>thresinterval
        ind = [ind size(m,2)];
    end
    m(:,ind) =[];   % Discard isolated maximum lines
    polarity(ind) = [];

elseif size(m,2)==2   % If only two lines
    if (m(1,2)-m(1,1))>thresinterval   % discard them if too separated
        m(:,1:2)=[];
        polarity(1:2)=[];
    end
elseif size(m,2)==1   % If only one, discard it
    m(:,1)=[];
    polarity(1)=[];
end

% Threshold interval for considering redundancy
redundant = false(1, size(m,2));
thresinterval = ceil(p.intvlthr1*freq);

for l = find(polarity>0)   % For each positive maximum line
    if ~redundant(l)   % If it has not been declared redundant yet
        ind=find((m(3,:)>m(3,l)-p.searchbackRedundancyFactor*thresinterval)&(m(3,:)<m(3,l)+p.searchbackRedundancyFactor*thresinterval)&polarity>0);
        if length(ind)>1   % If more than one --> redundancy
            [~,ind2]= max(abs(w(m(3,ind),3)));
            ind(ind2)=[];
            redundant(ind) = true;
        end
    end
end

m(:,redundant)=[];   % Discard redundant lines
polarity(redundant)=[];
redundant = false(1, size(m,2));

for l = find(polarity>0)   % For each remaining positive maximum line
    ind = find((m(3,:)>m(3,l)-thresinterval)&(m(3,:)<m(3,l)+thresinterval)&polarity<0);
    % Search for negative minima near it
    if length(ind)>1   % If more than one ---> redundancy
        heightPerSample = abs(w(m(3,ind),3)./(m(3,ind)'-m(3,l)));
        [mx,indmx]=max(heightPerSample);
        ind2=ind;
        heightPerSample(indmx)=[]; ind2(indmx)=[];
        if all((mx./heightPerSample)>peakRatio)
            redundant(ind2) = true;
        else
            [~,aux2]=min(abs(m(3,l)-m(3,ind)));
            ind(aux2)=[];
            redundant(ind) = true;
        end
    end
end
m(:,redundant)=[];   % Discard redundant lines
polarity(redundant)=[];
redundant = false(1, size(m,2));
for l = find(polarity<0)   % For each remaining negative minimum line
    ind = find((m(3,:)>m(3,l)-thresinterval)&(m(3,:)<m(3,l)+thresinterval)&polarity>0);
    % Search for positive maxima near it
    if length(ind)>1   % If more than one ----> redundancy
        heightPerSample = abs(w(m(3,ind),3)./(m(3,ind)'-m(3,l)));
        [mx,indmx]=max(heightPerSample);
        ind2=ind;
        heightPerSample(indmx)=[]; ind2(indmx)=[];
        if all((mx./heightPerSample)>peakRatio)
            redundant(ind2) = true;
        else
            [~,aux2]=min(abs(m(3,l)-m(3,ind)));
            ind(aux2)=[];
            redundant(ind) = true;
        end
    end
end
m(:,redundant)=[];
polarity(redundant)=[];

% Remove lines left isolated after pruning redundant neighbours.

ind = find( ((m(1,2:end-1)-m(1,1:end-2))>thresinterval) ...
    &      (m(1,3:end)- m(1,2:end-1))>thresinterval)+1;


if size(m,2)<2 && ~isempty(ind), ind=1; end   % when only one maximum
m(:,ind) = [];   % Discard isolated maximum lines
polarity(ind)=[];
if size(m,2)<2
    m=[];
    polarity=[];
end

linesToRemove = false(1, size(m,2));
% During search-back, require a scale-2 extremum on both sides.
for ii=1:size(m,2)
    pa = adjacentExtremum('before', w(max(1,m(2,ii)-round(p.pictime*freq)):m(2,ii),2),m(2,ii));
    % first peak before detected qrs position at scale 2
    pp = adjacentExtremum('after', w(m(2,ii):min(size(w,1),m(2,ii)+round(p.pictime*freq)),2),m(2,ii));

    if isempty(pa) || isempty(pp)
        linesToRemove(ii) = true;
    end
end

m(:,linesToRemove)=[];
polarity(linesToRemove)=[];

% Pair opposite slopes and mark the first scale-1 zero crossing.
samplesByLine = cell(1, size(m,2));
amplitudeByLine = cell(1, size(m,2));
if length(polarity)>1
    for l = find(polarity>0)
        if (l==1)
            if (polarity(2)<0)&&(m(1,2)-m(1,1)<thresinterval)
                ind = zeroCrossing(w(m(1,l):min(m(1,l)+crossingWindow,size(w,1)),1));
                % Zero crossing at scale 1
                samplesByLine{l} = ind+m(1,l)-1;
                amplitudeByLine{l} = abs(w(m(1,l))-w(m(1,l+1)));
            end
        elseif (l==size(m,2))   % Special case: last line
            if (polarity(l-1)<0)&&(m(1,end)-m(1,end-1)<thresinterval)
                ind = zeroCrossing(w(m(1,l-1):min(m(1,l-1)+crossingWindow,size(w,1)),1));
                samplesByLine{l} = ind+m(1,l-1)-1;
                amplitudeByLine{l} = abs(w(m(1,l-1))-w(m(1,l)));
            end
        elseif polarity(l+1)<0 && ((polarity(l-1)>0) ...
                || ((m(1,l+1)-m(1,l))<(m(1,l)-m(1,l-1))))
            ind = zeroCrossing(w(m(1,l):min(m(1,l)+crossingWindow,size(w,1)),1));
            samplesByLine{l} = ind+m(1,l)-1;
            amplitudeByLine{l} = abs(w(m(1,l))-w(m(1,l+1)));
        elseif polarity(l-1)<0
            ind = zeroCrossing(w(m(1,l-1):min(m(1,l-1)+crossingWindow,size(w,1)),1));
            samplesByLine{l} = ind+m(1,l-1)-1;
            amplitudeByLine{l} = abs(w(m(1,l-1))-w(m(1,l)));
        end
    end
end

candidateSamples = [samplesByLine{:}];
candidateAmplitude = [amplitudeByLine{:}];

% Keep the stronger candidate within each refractory interval.
candidateSamples = resolveRefractoryPeriod(candidateSamples, candidateAmplitude, ceil(p.refrper(end)*freq));
recoveredQrs = candidateSamples +firstSample -1;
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
