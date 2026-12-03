function [rWaveTimes, qrsTimes, wavelets] = wavedet(ecg, fs)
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
%   Example:
%     [rWaveTimes, qrsTimes, wavelets] = wavedet(ecg, fs);
%     fiducials = wavedel(ecg, fs, qrsTimes, wavelets);
%
%   See also WAVEDEL, PANTOMPKINS


narginchk(2, 2);
nargoutchk(0, 3);

parser = inputParser;
addWaveletInputs(parser, mfilename);
parse(parser, ecg, fs);
ecg = double(ecg(:));
fs = double(fs);

[wavelets, p] = prepareWavelets(ecg, fs, nargout >= 3);

% Carry the QRS history and refractory period across overlapping excerpts.
capacity = round((numel(ecg) - 1) / fs * 2);
position = struct('qrs', zeros(1, capacity), 'R', nan(1, capacity));
qrsHistory = [];
lastQrs = 1;
numBeats = 0;
lastAnnotation = 1;
annotationType = 0;

% Some wavelet search windows use fractional sample limits.
previousWarning = warning('off', 'MATLAB:colon:nonIntegerIndex');
restoreWarning = onCleanup(@() warning(previousWarning)); %#ok<NASGU>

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
    [position, qrsHistory, lastQrs, interval, numBeats, times, p] = ...
        qrs_detection(position, firstNewSample, samples, w, threshold(:), ...
        lastQrs, qrsHistory, numBeats, lastAnnotation, p);
    firstNewSample = block.last;
    if isempty(times)
        continue;
    end

    % Use QRS morphology to distinguish R from S or R prime at the main mark.
    [position, lastBeat, lastAnnotation] = delineateQrs(samples, times, ...
        position, w, interval, p, lastAnnotation, annotationType);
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


%% QRS_DETECTION
function [position, timeqrs, lastqrs, intervalo, numlatdet, time, p] = qrs_detection( ...
    position, firstnewsamp, samp, w, thr, lastqrs, timeqrs, numlatdet, ultimo_anot, p)
% QRS_DETECTION Detect the QRS complexes of one excerpt.
%
%   [POSITION, TIMEQRS, LASTQRS, INTERVALO, NUMLATDET, TIME, P] =
%   QRS_DETECTION(POSITION, FIRSTNEWSAMP, SAMP, W, THR, LASTQRS, TIMEQRS,
%   NUMLATDET, ULTIMO_ANOT, P) detects and records the beats of this excerpt.
%
%   Detection with the wavelet transform (Martinez et al. 2004, sec. II-D, step 1):
%     1. Modulus maxima at scale 2^4 above thr(4) are followed down to
%        scales 2^3, 2^2 and 2^1 (largest maximum of the same sign within
%        +-nghbhd). Each chain is a "maximum line".
%     2. Lines are discarded if their regularity (log of the modulus at 2^3)
%        is too low (thmax, thfraction), if they are isolated (intvlthr2) or
%        redundant (intvlthr1, intvlthr1_2, peakcriteria), or if there is no
%        peak around them at scale 2^2 (pictime).
%     3. Each pair of opposite-sign lines closer than intvlthr1 defines a
%        QRS: its fiducial point is the zero crossing of W(:,1) between them
%        (searched up to timelapthr after the first line).
%     4. Candidates closer than refrper are resolved keeping the one with
%        the largest amplitude.
%     5. Search-back (qrs_searchback, with lower thresholds) in RR intervals
%        too long (rrmaxlim, rrmaxmaxlim, rrmaxlimsec, rrmax_rbt), at the
%        beginning and in a final gap (gapthrs).
%     6. Beats not complete in this excerpt (pwaveout, twaveout), already
%        detected in the previous one (refrper) or before the last
%        annotation of the previous excerpt (ultimo_anot) are dropped.
%
%   Inputs
%     position      position struct (legacy fields); qrs is filled here
%     firstnewsamp  last sample analysed in the previous excerpt
%     samp          record sample of each row of w
%     w             wavelet transform of the excerpt (rows x 5)
%     thr           detection threshold at each scale (5x1)
%     lastqrs       last QRS detected so far (record sample)
%     timeqrs       QRS detected so far (record samples, row)
%     numlatdet     number of beats detected so far
%     ultimo_anot   last annotation of the previous excerpt (record sample)
%     p             parameters (waveletDefaults) with p.freq = fs
%
%   Outputs
%     intervalo     [first last] numbers of the beats of this excerpt
%     time          their positions as rows of w
%     p             parameters; p.refrper / p.refrperdef grow when the
%                   adaptive refractory period changes (refrper_reduc > 0)
%     (and the updated position, timeqrs, lastqrs, numlatdet)
%
%   Logic identical to the legacy fiducialf (BioSigBrowser, R. Almeida,
%   J.P. Martinez), except for one fix: see the NOTE in the search-back of
%   the initial gap.
fs = p.freq;
if p.refrper_reduc>=1
    p.refrper_reduc=0.9;
end

refrper=p.refrper(end);
peakcriteria=p.peakcriteria;
intervalo=[];
first = firstnewsamp-round(samp(1))+1;
first = max(ceil(fs*p.firstmin), first - ceil(1*fs));

n = modulus_maxima(w(:,4),first,thr(4),0);   % modulus maxima at scale 2^4 above the threshold

if ~isempty(n),
    signo = sign(w(n,4))';   % Maximum or minimum?
    neighb = ceil(fs*p.nghbhd);   % Definition of neighborhood 25 ms.
    m = zeros(4,length(n));
    m(4,:) = n';   % Positions of maximum moduli
    for k = 1:size(m,2),   % For each maximum at scale 4
        n3 = modulus_maxima(w(max(1,n(k)-neighb):min(n(k)+neighb,size(w,1)),3),2,thr(3),signo(k));
        n3 =n(k)-neighb-1+n3;   % Check the neighborhood at scale 3
        num = length(n3);
        if num>0,
            if num==1,   % If only one neighbour maximum
                m(3,k)= n3;   % at scale 3
            elseif num>1   % If more than one
                if ~isempty(find(max(abs(w(n3,3))./(abs(w(n3,3)))<peakcriteria))==1),
                    % If a modulus is more than peakcriteria times greater than others
                    [aux1,ind]=max(abs(w(n3,3)));
                    m(3,k)= n3(ind);
                else   % Choose the one with minimum distance
                    [aux1,ind]=min(abs(m(4,k)-n3));
                    m(3,k)= n3(ind);
                end
            end
        end
    end
    ind = find(m(3,:)==0);   % Discard all maximum lines with no
    m(:,ind) = [];   % associated maximum at scale 3
    signo(ind)= [];

    % Search for maximum modula in the neighborhood at scale 2
    for k = 1:size(m,2),
        n2 =modulus_maxima(w(max(1,m(3,k)-neighb):min(m(3,k)+neighb,size(w,1)),2),2,thr(2),signo(k));
        n2 =m(3,k)-neighb-1+n2;
        num = length(n2);
        if num>0,
            if num==1,   % If only one neighbour maximum
                m(2,k)= n2;   % at scale 2
            elseif num>1   % If more than one
                if ~isempty(find(max(abs(w(n2,2))./(abs(w(n2,2)))<peakcriteria))==1),
                    [aux1,ind]=max(abs(w(n2,2)));
                    m(2,k)= n2(ind);
                else   % shortest distance
                    [aux1,ind]=min(abs(m(3,k)-n2));
                    m(2,k)= n2(ind);
                end
            end
        end
    end

    ind = find(m(2,:)==0);   % Discard all maximum lines with no

    m(:,ind) = [];   % associated maximum at scale 2
    signo(ind)=[];

    for k = 1:size(m,2),
        n1 = modulus_maxima(w(max(1,m(2,k)-neighb):min(m(2,k)+neighb,size(w,1)),1),2,thr(1),signo(k));
        n1 =m(2,k)-neighb-1+n1;
        num = length(n1);
        if num>0,
            if num==1,   % If only one neighbour maximum
                m(1,k)= n1;   % at scale 1
            elseif num>1   % If more than one
                if ~isempty(find(max(abs(w(n1,1))./(abs(w(n1,1)))<peakcriteria))==1),
                    [aux1,ind]=max(abs(w(n1,1)));
                    m(1,k)= n1(ind);
                else   % shortest distance
                    [aux1,ind]=min(abs(m(2,k)-n1));
                    m(1,k)= n1(ind);
                end
            end
        end
    end
    ind = find(m(1,:)==0);   % Discard all maximum lines with no

    m(:,ind) = [];   % associated maximum at scale 1
    signo(ind)=[];
    %%%  Regularity Exponent Validation %%%%%%%%%
    alpha = log(abs(w(m(3,:),3)));
    %     %%%% SO
    %     %%%% SO: por ahorro computacional se puede eliminar el log, y en el
    %     %%%% SO: valor del threshold si queremos.
    th=min(p.thmax,mean(alpha)-p.thfraction);
    ind = find(alpha<=th);   % always empty?????!????1
    if ~isempty(ind)   % and high frequency noise peaks
        m(:,ind) = [];
        signo(ind)=[];
    end
    thresinterval2 = ceil(p.intvlthr2* fs);
    % threshold interval to consider isolated maximum lines
    ind = find( ((m(1,2:end-1)-m(1,1:end-2))>thresinterval2) ...
        &      (m(1,3:end)- m(1,2:end-1))>thresinterval2)+1;

    if size(m,2)<2 && ~isempty(ind), ind=1; end   % when only one maximum
    m(:,ind) = [];   % Discard isolated maximum lines
    signo(ind)=[];
    % Threshold interval for considering redundancy
    redundant= [];
    thresinterval = ceil(p.intvlthr1*fs);
    for l = find(signo>0),   % For each positive maximum line
        if ~any(redundant ==l),   % If it has not been declared redundant yet
            ind=find((m(3,:)>m(3,l)-p.intvlthr1_2*thresinterval)&(m(3,:)<m(3,l)+p.intvlthr1_2*thresinterval)&signo>0);
            if length(ind)>1,   % If more than one --> redundancy
                [mx,ind2]= max(abs(w(m(3,ind),3)));
                ind(ind2)=[];
                redundant = [redundant ind];
            end
        end
    end
    m(:,redundant)=[];   % Discard redundant lines
    signo(redundant)=[];
    redundant =[];
    for l = find(signo>0),   % For each remaining positive maximum line
        ind=find((m(3,:)>m(3,l)-thresinterval)&(m(3,:)<m(3,l)+thresinterval)&signo<0);
        % Search for negative minima near it
        if length(ind)>1,   % If more than one ---> redundancy
            aux = abs(w(m(3,ind),3)./(m(3,ind)'-m(3,l)));
            % auxiliary variable: height over distance
            [mx,indmx]=max(aux);
            ind2=ind;
            aux(indmx)=[]; ind2(indmx)=[];
            if all((mx./aux)>peakcriteria),
                redundant = [redundant ind2];
            else
                [aux,aux2]=min(abs(m(3,l)-m(3,ind)));
                ind(aux2)=[];
                redundant = [redundant ind];
            end
        end
    end
    m(:,redundant)=[];   % Discard redundant lines
    signo(redundant)=[];
    redundant =[];
    for l = find(signo<0),   % For each remaining negative minimum line
        ind = find((m(3,:)>m(3,l)-thresinterval)&(m(3,:)<m(3,l)+thresinterval)&signo>0);
        % Search for positive maxima near it
        if length(ind)>1,   % If more than one ----> redundancy
            aux = abs(w(m(3,ind),3)./(m(3,ind)'-m(3,l)));
            % auxiliary variable: height over distance
            [mx,indmx]=max(aux);
            ind2=ind;
            aux(indmx)=[]; ind2(indmx)=[];
            if all((mx./aux)>peakcriteria),
                redundant = [redundant ind2];
            else
                [aux,aux2]=min(abs(m(3,l)-m(3,ind)));
                ind(aux2)=[];   % RULE 1
                redundant = [redundant ind];
            end
        end
    end
    m(:,redundant)=[];   % Discard redundant lines
    signo(redundant)=[];
    %%%% isolated maximum lines resulting from Discarded redundant
    ind = find( ((m(1,2:end-1)-m(1,1:end-2))>thresinterval2) ...
        &      (m(1,3:end)- m(1,2:end-1))>thresinterval2)+1;
    if size(m,2)<2 && ~isempty(ind), ind=1; end   % when only one maximum
    m(:,ind) = [];   % Discard isolated maximum lines
    signo(ind)=[];
    if size(m,2)<2
        m=[];
        signo=[];
    end
    eliminar=[];
    %%%%extra protection
    for ii=1:size(m,2)
        pa = adjacentExtremum('before', w(max(1,m(2,ii)-round(p.pictime*fs)):m(2,ii),2),m(2,ii));
        % first peak before detected qrs position at scale 2
        pp = adjacentExtremum('after', w(m(2,ii):min(size(w,1),m(2,ii)+round(p.pictime*fs)),2),m(2,ii));
        if isempty(pa) && isempty(pp)   % NOV2011
            eliminar=[eliminar ii];
        end
    end
    m(:,eliminar)=[];
    signo(eliminar)=[];
     % QRS peak detection / wavelet Zero cross detection
    timelap = ceil(p.timelapthr*fs);   % the two maximum lines defining a QRS
    % should not be separated more than timelapthr
    time = [];
    aux=[];
    if size(m,2)>1
        for l = find(signo>0),   % For each positive maximum line
            if (l==1)   % Special case: first line
                if (signo(2)<0)&&(m(1,2)-m(1,1)<thresinterval),
                    ind = zero_crossing(w(m(1,l):min(m(1,l)+timelap,size(w,1)),1));
                    % Zero crossing at scale 1
                    time = [time ind+m(1,l)-1];
                    aux=[aux abs(w(m(1,l))-w(m(1,l+1)))];
                end
            elseif (l==size(m,2))   % Special case: last line
                if (signo(l-1)<0)&&(m(1,end)-m(1,end-1)<thresinterval),
                    ind = zero_crossing(w(m(1,l-1):min(m(1,l-1)+timelap,size(w,1)),1));
                    time = [time ind+m(1,l-1)-1];
                    aux=[aux abs(w(m(1,l-1))-w(m(1,l)))];
                end
            elseif signo(l+1)<0 && ((signo(l-1)>0) ...
                    || ((m(1,l+1)-m(1,l))<(m(1,l)-m(1,l-1))))
                ind = zero_crossing(w(m(1,l):min(m(1,l)+timelap,size(w,1)),1));
                time = [time ind+m(1,l)-1];
                aux=[aux abs(w(m(1,l))-w(m(1,l+1)))];
            elseif signo(l-1)<0,
                ind = zero_crossing(w(m(1,l-1):min(m(1,l-1)+timelap,size(w,1)),1));
                time = [time ind+m(1,l-1)-1];
                aux=[aux abs(w(m(1,l-1))-w(m(1,l)))];
            end
        end
    end
    % Refractary period after a QRS detection
    if ~isempty(time),
        rr = (time(2:end)-time(1:end-1));
        ind = find(rr<ceil(refrper*fs));
         for auxi=1:length(ind)
             [M,ii]=min([aux(ind(auxi)) aux(ind(auxi)+1)]);
             if ii==2, ind(auxi)=ind(auxi)+1; end
         end
        time(ind)=[];
        aux(ind)=[];
        if abs(samp(time(1)) - lastqrs)< refrper*fs,   % refractory period after the
            time(1)=[];
            aux(1)=[];
        end   % last beat of the previous excerpt
    end
    % search back if no detection in p.rrmaxlim RR median
    if ~isempty(time),
        if length(time)>1
            rr = ([max(samp(time(1))-lastqrs,time(1)) time(2:end)-time(1:end-1)]);
            rrmed = [rr(1) 0.5*(rr(1)+rr(2)) median([rr(3:end);rr(2:end-1);rr(1:end-2)])];
            ind = find((rr(2:end)>p.rrmaxlim*rrmed(1:end-1)) & (rr(1:end-1)>p.rrmaxmaxlim*fs) |  rr(2:end)>p.rrmaxlimsec*fs);
            % adaptive refractory period (only if refrper_reduc > 0)
            if p.refrper_reduc>0 && refrper>0.250
                while sum(rrmed<refrper*fs*4/3)/length(rrmed)>0.6
                    refrper=refrper*p.refrper_reduc;
                end
                if p.refrper(end)~=refrper
                    p.refrper(end+1)=refrper;
                    p.refrperdef(end+1)=samp(time(1));
                end
            end
            for l = ind,   % For all rr intervals greater than 1.5RR
                interv = (time(l)+ceil(refrper*fs)) : (time(l+1)-ceil(refrper*fs));
                if length(interv)>p.rrmax_rbt*fs,
                   nuevo = qrs_searchback(w(interv,:), interv(1), thr', th, p);
                    % qrs_searchback returns the new time of occurrence of a QRS
                    time = [time nuevo];
                end
            end
        else   % only one detection
            if time > max(p.gapthrs,ceil(refrper*fs))   % initial gap
                if (~exist('th','var') || isnan(th)), th = p.thmax ; end
                % NOTE: the legacy code indexed w(1:k) (first column only), which
                % made qrs_searchback fail; the whole transform is passed here.
                nuevo = qrs_searchback(w(1:(time-ceil(refrper*fs)),:), 1, thr', th, p);
            time = [time nuevo];
            end
        end
    else   % in case there is no detection, searchback anyway
        if (~exist('th','var') || isnan(th)), th = p.thmax ; end
        nuevo = qrs_searchback(w, 1, thr', th, p);
        time = nuevo;
    end
    if ~isempty(time),
        time = sort(time);
        if length(time)>1
            rr = ([samp(time(1))-lastqrs, time(2:end)-time(1:end-1)]);
            rrmed = [rr(1) 0.5*(rr(1)+rr(2)) median([rr(3:end);rr(2:end-1);rr(1:end-2)])];
        else
            rrmed =1;
        end
        if length(w)-time(end) >  p.gapthrs*rrmed,   % If there is a final "gap"
            interv= (time(end)+ceil(refrper*fs) : length(w));
            if length(interv)>p.rrmax_rbt*fs,
                nuevo = qrs_searchback(w(interv,:), interv(1), thr', th, p);
                time = [time nuevo];
            end
        end
        %%% The first and last beats must be complete, to detect P-wave and T-wave %%%
        %%% We use an overlap that assures that the beat will be complete always in
        %%% one of the segments.
        if (time(1) <= p.pwaveout*fs),
            time(1)=[];
        end
        % If the P-wave is not in the present segment, discard the beat, because the
        % the beat should have been detected in the last segment.
        if ~isempty(lastqrs)
            time(samp(time)<= lastqrs + refrper*fs)=[];
        end
        if ~isempty(time)
            if samp(time(1))<=ultimo_anot
                time(1)=[];
            end
            if (length(w)-time(end) < p.twaveout*fs),   % T wave not inside this excerpt:
                time(end)=[];   % the beat is detected in the next one
            end
            % If last beat's T-wave is not in 'sig', the beat is detected in next one
            if ~isempty(time)
                timeqrs = [timeqrs samp(time)];   % QRS times
                lastqrs = samp(time(end));
            end
        end
        intervalo = [numlatdet+1 numlatdet+length(time)];
        % numeration of the beats processed in this segment
        numlatdet = intervalo(2);
        position.qrs(intervalo(1):intervalo(2)) = samp(time);   % Fill QRS position
    end
else
    intervalo=[];time=[];
end
end


%% QRS_SEARCHBACK
function new = qrs_searchback(w, i, thres, thres_alpha, p)
% QRS_SEARCHBACK Search back for missed QRS complexes.
%
%   NEW = QRS_SEARCHBACK(W, I, THRES, THRES_ALPHA, P) repeats
%   the QRS detection of qrs_detection in an interval where no beat was
%   found, with lower thresholds:
%     - the thresholds are halved (scale 2^4: divided by 4),
%     - the regularity threshold is THRES_ALPHA - P.thfraction_sbk,
%     - redundancy is checked within P.intvlthr1_2_sbk * intvlthr1.
%   Isolated lines (more than intvlthr2 from their neighbours), a single
%   line, or two lines too far apart are discarded; lines without a peak
%   at scale 2^2 within pictime are discarded; candidates closer than
%   refrper keep the largest one.
%
%   W      wavelet transform of the interval (rows x 5)
%   I      row of the excerpt where the interval starts
%   THRES  detection thresholds of the excerpt (1x5)
%   NEW    positions of the new QRS (rows of the excerpt transform)
%
%   Logic identical to the legacy searchbk.
freq = p.freq;

thfraction_sbk=p.thfraction_sbk;
peakcriteria=p.peakcriteria;
timelap = ceil(p.timelapthr*freq);

thres = thres/2;   % When searching back we take half
thres(4) = thres(4)/2;   % so new thres(4) = old thres (4)/4

n = modulus_maxima(w(:,4),2,thres(4),0);   % Search maximum moduli at scale 4
neighb = ceil(freq*p.nghbhd);

m = zeros(4,length(n));
signo = sign(w(n,4))';
if ~isempty(n),
    m(4,:) = n';
end
new = [];

for k = 1:size(m,2),
    window = [max(n(k)-neighb,1), min(n(k)+neighb,size(w,1))];
    n3 = modulus_maxima(w(window(1):window(2),3),2,thres(3),signo(k));
    n3 =window(1)-1+n3;
    num = length(n3);
    if num>0,
        if num==1,
            m(3,k)= n3;
        elseif num>1
            if length(find(max(abs(w(n3,3)))./abs(w(n3,3))<peakcriteria))==1,
                [aux1,ind]=max(abs(w(n3,3)));
                m(3,k)= n3(ind);
            else   % minimum distance
                [aux1,ind]=min(abs(m(4,k)-n3));
                m(3,k)= n3(ind);
            end
        end
    end
end
ind = find(m(3,:)==0);
m(:,ind) = [];
signo(ind) = [];

% Search for maximum moduli in the neighborhood at scale 2
for k = 1:size(m,2),
    window = [max(m(3,k)-neighb,1), min(m(3,k)+neighb,size(w,1))];
    n2 =modulus_maxima(w(window(1):window(2),2),2,thres(2),signo(k));
    n2 =window(1)-1+n2;
    num = length(n2);
    if num>0,
        if num==1,
            m(2,k)= n2;
        elseif num>1
            if length(find(max(abs(w(n2,2)))./abs(w(n2,2))<peakcriteria))==1,
                [aux1,ind]=max(abs(w(n2,2)));
                m(2,k)= n2(ind);
            else   % shortest distance
                [aux1,ind]=min(abs(m(3,k)-n2));
                m(2,k)= n2(ind);
            end
        end
    end
end
ind = find(m(2,:)==0);
m(:,ind) = [];
signo(ind) = [];

for k = 1:size(m,2),
    window = [max(m(2,k)-neighb,1), min(m(2,k)+neighb,size(w,1))];
    n1 =modulus_maxima(w(window(1):window(2),1),2,thres(1),signo(k));
    n1 =window(1)-1+n1;
    num = length(n1);
    if num>0,
        if num==1,
            m(1,k)= n1;
        elseif num>1
            if length(find(max(abs(w(n1,1)))./abs(w(n1,1))<peakcriteria))==1,
                [aux1,ind]=max(abs(w(n1,1)));
                m(1,k)= n1(ind);
            else   % shortest distance
                [aux1,ind]=min(abs(m(2,k)-n1));
                m(1,k)= n1(ind);
            end
        end
    end
end

ind = find(m(1,:)==0);   % Discard all maximum lines with no
m(:,ind) = [];   % associated maximum at scale 1
signo(ind) = [];

% Regularity Exponent Validation
alpha = log(abs(w(m(3,:),3)));
ind = find(alpha <= thres_alpha-thfraction_sbk);
m(:,ind) = [];
signo(ind) = [];

thresinterval = ceil(p.intvlthr2 * freq);

if size(m,2)>2,
    ind = find( ((m(1,2:end-1)-m(1,1:end-2))>thresinterval) ...
        &      (m(1,3:end)- m(1,2:end-1))>thresinterval)+1;
    if (m(1,2)-m(1,1))>thresinterval,
        ind = [1 ind];
    end
    if (m(1,end)-m(1,end-1))>thresinterval,
        ind = [ind size(m,2)];
    end
    m(:,ind) =[];   % Discard isolated maximum lines
    signo(ind) = [];

elseif size(m,2)==2,   % If only two lines
    if (m(1,2)-m(1,1))>thresinterval,   % discard them if too separated
        m(:,1:2)=[];
        signo(1:2)=[];
    end
elseif size(m,2)==1,   % If only one, discard it
    m(:,1)=[];
    signo(1)=[];
end

% Threshold interval for considering redundancy
redundant= [];
thresinterval = ceil(p.intvlthr1*freq);

for l = find(signo>0),   % For each positive maximum line
    if ~any(redundant ==l),   % If it has not been declared redundant yet
        ind=find((m(3,:)>m(3,l)-p.intvlthr1_2_sbk*thresinterval)&(m(3,:)<m(3,l)+p.intvlthr1_2_sbk*thresinterval)&signo>0);
        if length(ind)>1,   % If more than one --> redundancy
            [mx,ind2]= max(abs(w(m(3,ind),3)));
            ind(ind2)=[];
            redundant = [redundant ind];
        end
    end
end

m(:,redundant)=[];   % Discard redundant lines
signo(redundant)=[];
redundant= [];

for l = find(signo>0),   % For each remaining positive maximum line
    ind = find((m(3,:)>m(3,l)-thresinterval)&(m(3,:)<m(3,l)+thresinterval)&signo<0);
    % Search for negative minima near it
    if length(ind)>1,   % If more than one ---> redundancy
        aux = abs(w(m(3,ind),3)./(m(3,ind)'-m(3,l)));
        % auxiliary variable: height over distance
        [mx,indmx]=max(aux);
        ind2=ind;
        aux(indmx)=[]; ind2(indmx)=[];
        if all((mx./aux)>peakcriteria),
            redundant = [redundant ind2];
        else
            [aux,aux2]=min(abs(m(3,l)-m(3,ind)));
            ind(aux2)=[];
            redundant = [redundant ind];
        end
    end
end
m(:,redundant)=[];   % Discard redundant lines
signo(redundant)=[];
redundant = [];
for l = find(signo<0),   % For each remaining negative minimum line
    ind = find((m(3,:)>m(3,l)-thresinterval)&(m(3,:)<m(3,l)+thresinterval)&signo>0);
    % Search for positive maxima near it
    if length(ind)>1,   % If more than one ----> redundancy
        aux = abs(w(m(3,ind),3)./(m(3,ind)'-m(3,l)));
        % auxiliary variable: height over distance
        [mx,indmx]=max(aux);
        ind2=ind;
        aux(indmx)=[]; ind2(indmx)=[];
        if all((mx./aux)>peakcriteria),
            redundant = [redundant ind2];
        else
            [aux,aux2]=min(abs(m(3,l)-m(3,ind)));
            ind(aux2)=[];
            redundant = [redundant ind];
        end
    end
end
m(:,redundant)=[];
signo(redundant)=[];

%%%%%%%%%%%%%% isolated maximum lines resulting from Discarded
%%%%%%%%%%%%%% redundant OUT1011

ind = find( ((m(1,2:end-1)-m(1,1:end-2))>thresinterval) ...
    &      (m(1,3:end)- m(1,2:end-1))>thresinterval)+1;

%     ind %#ok<NOPRT>

if size(m,2)<2 && ~isempty(ind), ind=1; end   % when only one maximum
m(:,ind) = [];   % Discard isolated maximum lines
signo(ind)=[];
if size(m,2)<2
    m=[];
    signo=[];
end

eliminar=[];
%%%%extra protection% OUT2011
for ii=1:size(m,2)
    pa = adjacentExtremum('before', w(max(1,m(2,ii)-round(p.pictime*freq)):m(2,ii),2),m(2,ii));
    % first peak before detected qrs position at scale 2
    pp = adjacentExtremum('after', w(m(2,ii):min(size(w,1),m(2,ii)+round(p.pictime*freq)),2),m(2,ii));

    if isempty(pa) || isempty(pp)
        eliminar=[eliminar ii];
    end
end

m(:,eliminar)=[];
signo(eliminar)=[];

% QRS peak detection / wavelet Zero cross detection
time = [];
aux=[];
if length(signo)>1,
    for l = find(signo>0),
        if (l==1)
            if (signo(2)<0)&&(m(1,2)-m(1,1)<thresinterval),
                ind = zero_crossing(w(m(1,l):min(m(1,l)+timelap,size(w,1)),1));
                % Zero crossing at scale 1
                time = [time ind+m(1,l)-1];
                aux=[aux abs(w(m(1,l))-w(m(1,l+1)))];
            end
        elseif (l==size(m,2))   % Special case: last line
            if (signo(l-1)<0)&&(m(1,end)-m(1,end-1)<thresinterval),
                ind = zero_crossing(w(m(1,l-1):min(m(1,l-1)+timelap,size(w,1)),1));
                time = [time ind+m(1,l-1)-1];
                aux=[aux abs(w(m(1,l-1))-w(m(1,l)))];
            end
        elseif signo(l+1)<0 && ((signo(l-1)>0) ...
                || ((m(1,l+1)-m(1,l))<(m(1,l)-m(1,l-1))))
            ind = zero_crossing(w(m(1,l):min(m(1,l)+timelap,size(w,1)),1));
            time = [time ind+m(1,l)-1];
            aux=[aux abs(w(m(1,l))-w(m(1,l+1)))];
        elseif signo(l-1)<0,
            ind = zero_crossing(w(m(1,l-1):min(m(1,l-1)+timelap,size(w,1)),1));
            time = [time ind+m(1,l-1)-1];
            aux=[aux abs(w(m(1,l-1))-w(m(1,l)))];
        end
    end
end

% Refractary period after a QRS detection (200 ms).
rr = (time(2:end)-time(1:end-1));
ind = find(rr<ceil(p.refrper(end)*freq));

%time(ind+1)=[]; % always the second one is eliminated!!! to be changed
for auxi=1:length(ind)
    [M,ii]=min([aux(ind(auxi)) aux(ind(auxi)+1)]);
    if ii==2, ind(auxi)=ind(auxi)+1; end
end
time(ind)=[];
aux(ind)=[];
new = time +i -1;
end
