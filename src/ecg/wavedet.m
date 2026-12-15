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
%   Example:
%     [rWaveTimes, qrsTimes, wavelets] = wavedet(ecg, fs);
%     fiducials = wavedel(ecg, fs, qrsTimes, wavelets);
%
%     bank = waveletbank(fs);
%     r1 = wavedet(ecg1, fs, 'FilterBank', bank);
%     r2 = wavedet(ecg2, fs, 'FilterBank', bank);
%
%   See also WAVELETBANK, WAVEDEL, PANTOMPKINS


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
    % Keep the excerpt RMS above and exclude padding from peak searches.
    [support, w] = waveletSupport(wavelets.filters, block, w);
    p.waveletSupport = support - block.first + 1;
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
search = waveletSearch();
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
n = search.modulusMaxima(w(:,4),first,thresholds(4),0);

if ~isempty(n)
    polarity = sign(w(n,4))';   % Maximum or minimum?
    searchRadius = ceil(fs*p.nghbhd);   % Definition of neighborhood 25 ms.
    m = zeros(4,length(n));
    m(4,:) = n';   % Positions of maximum moduli
    for scale = 3:-1:1
        for k = 1:size(m,2)
            center = m(scale+1,k);
            firstSample = center - searchRadius;
            lastSample = min(center + searchRadius, size(w,1));
            segment = w(max(firstSample,1):lastSample, scale);
            peaks = search.modulusMaxima(segment, 2, thresholds(scale), polarity(k));
            % Main detection indexes peaks relative to the nominal window start.
            peaks = firstSample - 1 + peaks;
            if isscalar(peaks)
                m(scale,k) = peaks;
            elseif ~isempty(peaks)
                amplitudes = abs(w(peaks,scale));
                if peakRatio > 1 && any(isfinite(amplitudes) & amplitudes > 0)
                    [~, index] = max(amplitudes);
                else
                    [~, index] = min(abs(center - peaks));
                end
                m(scale,k) = peaks(index);
            end
        end
        % Discard lines that could not be followed to this scale.
        missing = m(scale,:) == 0;
        m(:,missing) = [];
        polarity(missing) = [];
    end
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
        pa = search.adjacentExtremum('before', w(max(1,m(2,ii)-round(p.pictime*fs)):m(2,ii),2),m(2,ii));
        % first peak before detected qrs position at scale 2
        pp = search.adjacentExtremum('after', w(m(2,ii):min(size(w,1),m(2,ii)+round(p.pictime*fs)),2),m(2,ii));
        if isempty(pa) && isempty(pp)
            linesToRemove(ii) = true;
        end
    end
    m(:,linesToRemove)=[];
    polarity(linesToRemove)=[];
    % Mark each QRS at the scale-1 zero crossing between opposite slopes.
    crossingWindow = ceil(p.timelapthr*fs);
    [blockQrs, candidateAmplitude] = pairQrsSlopes(w(:,1), m, polarity, thresinterval, crossingWindow);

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
search = waveletSearch();
freq = p.freq;

searchbackRegularityMargin=p.searchbackRegularityMargin;
peakRatio=p.peakRatio;
crossingWindow = ceil(p.timelapthr*freq);

% Halve all scale thresholds and halve the scale-4 threshold once more.
thresholds = thresholds/2;
thresholds(4) = thresholds(4)/2;

n = search.modulusMaxima(w(:,4),2,thresholds(4),0);   % Search maximum moduli at scale 4
searchRadius = ceil(freq*p.nghbhd);

% Each column follows one candidate from scale 4 to the finer scales.
m = zeros(4,length(n));
polarity = sign(w(n,4))';
if ~isempty(n)
    m(4,:) = n';
end

for scale = 3:-1:1
    for k = 1:size(m,2)
        center = m(scale+1,k);
        firstSampleInWindow = max(center - searchRadius, 1);
        lastSampleInWindow = min(center + searchRadius, size(w,1));
        segment = w(firstSampleInWindow:lastSampleInWindow, scale);
        peaks = search.modulusMaxima(segment, 2, thresholds(scale), polarity(k));
        peaks = firstSampleInWindow - 1 + peaks;
        if isscalar(peaks)
            m(scale,k) = peaks;
        elseif ~isempty(peaks)
            amplitudes = abs(w(peaks,scale));
            % Search-back follows the strongest peak only if it stands alone.
            if nnz(max(amplitudes)./amplitudes < peakRatio) == 1
                [~, index] = max(amplitudes);
            else
                [~, index] = min(abs(center - peaks));
            end
            m(scale,k) = peaks(index);
        end
    end
    missing = m(scale,:) == 0;
    m(:,missing) = [];
    polarity(missing) = [];
end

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
    pa = search.adjacentExtremum('before', w(max(1,m(2,ii)-round(p.pictime*freq)):m(2,ii),2),m(2,ii));
    % first peak before detected qrs position at scale 2
    pp = search.adjacentExtremum('after', w(m(2,ii):min(size(w,1),m(2,ii)+round(p.pictime*freq)),2),m(2,ii));

    if isempty(pa) || isempty(pp)
        linesToRemove(ii) = true;
    end
end

m(:,linesToRemove)=[];
polarity(linesToRemove)=[];

% Pair opposite slopes and mark the first scale-1 zero crossing.
[candidateSamples, candidateAmplitude] = pairQrsSlopes(w(:,1), m, polarity, thresinterval, crossingWindow);

% Keep the stronger candidate within each refractory interval.
candidateSamples = resolveRefractoryPeriod(candidateSamples, candidateAmplitude, ceil(p.refrper(end)*freq));
recoveredQrs = candidateSamples +firstSample -1;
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
