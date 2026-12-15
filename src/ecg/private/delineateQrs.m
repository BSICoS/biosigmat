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
%     1. The main wave is defined by the modulus maxima pa (before) and pp
%        (after) of W(:,2) around the fiducial point qrs, within
%        +-qrsHalfWindow. If both have the same sign, the stronger opposite one
%        nearby is used (prePeakWindow). Peaks of the same sign larger than
%        umbral*dermax just before/after (prePeakWindow, postPeakWindow) extend
%        the main wave (dermax: max |W(:,2)| in +-qrsHalfWindow).
%     2. Waves before the main one: zero crossings of W(:,1) before pa
%        (za, preCrossingWindow) and before the previous peak (zaa), kept only if
%        the peak of W(:,2) that defines them is significant (umbral1a,
%        umbral2a) and close enough (farza, farzaa).
%     3. Waves after the main one: idem after pp (zp, zpp; postCrossingWindow,
%        peakAfterCrossingWindow, umbral1p, umbral2p, farzp, farzpp).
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
%   Logic identical to the legacy qrswavef. Known legacy behaviours kept:
%   Rprimarestriction2 is not used (Rprimarestriction1 is used instead);
%   in negative QRS, zp/zpp are zero crossings of W(:,2) instead of W(:,1).
search = waveletSearch();
fs = p.freq;

% Search windows and amplitude thresholds around the main QRS deflection.
qrsHalfWindow=p.qrsHalfWindow;
qrsOnsetWindow=p.qrsOnsetWindow;
qrsOffsetWindow=p.qrsOffsetWindow;

prePeakWindow=p.prePeakWindow;
preCrossingWindow=p.preCrossingWindow;
peakBeforeCrossingWindow=p.peakBeforeCrossingWindow;
preNotchWindow=peakBeforeCrossingWindow;
secondPreCrossingWindow=peakBeforeCrossingWindow;
peakBeforeSecondCrossingWindow=peakBeforeCrossingWindow;

postPeakWindow=p.postPeakWindow;
postCrossingWindow=p.postCrossingWindow;
peakAfterCrossingWindow=p.peakAfterCrossingWindow;
postNotchWindow=p.qrsHalfWindow;
secondPostCrossingWindow=postCrossingWindow;
peakAfterSecondCrossingWindow=peakAfterCrossingWindow;

farza=p.farza;
farzaa=p.farzaa;
farzp=p.farzp;
farzpp=p.farzpp;

firstwaverestriction=p.firstwaverestriction;
Qwaverestriction=p.Qwaverestriction;
Rwaverestriction=p.Rwaverestriction;
Rprimarestriction1=p.Rprimarestriction1;
Rprimarestriction2=p.Rprimarestriction1;   % legacy: p.Rprimarestriction2 is not used
Srestriction1=p.Srestriction1;
Srestriction2=p.Srestriction2;

umbral=p.umbral;
umbral1p = p.umbral1p;
umbral1a= p.umbral1a;
umbral2a = p.umbral2a;
umbral2p = p.umbral2p;

Kron=p.Kron;
Kroff=p.Kroff;
Kq=p.Kq;
Ks=p.Ks;
% Keep fiducials in excerpt samples until all beats have been delineated.
missing = nan(1, numel(blockQrs));
pos = struct('QRSon', missing, 'Q', missing, 'R', missing, 'Rprima', missing, ...
    'S', missing, 'QRSoff', missing);
onsetPeaks = missing;
for i = 1:length(blockQrs)
    qrs = blockQrs(i);
    Q=[]; S=[]; Rprima=[]; zaa=[]; zp=[]; zpp=[];
    % Round the window samples after clipping both limits to the excerpt.
    slopeSamples = max(qrs-qrsHalfWindow*fs,1):min(size(w,1),qrs+qrsHalfWindow*fs);
    maxSlope = max(abs(w(round(slopeSamples),2)));

    % pa and pp are scale-2 slope peaks before and after the main QRS mark.
    pa = search.adjacentExtremum('before', w(max(qrs-round(qrsHalfWindow*(fs)),1):qrs,2),qrs);
    pp = search.adjacentExtremum('after', w(qrs:min(size(w,1),qrs+round(qrsHalfWindow*(fs))),2),qrs);
    % Padding cannot establish the pair of slopes that labels QRS deflections.
    support = p.waveletSupport(:, 2);
    if qrs < support(1) || qrs > support(2) || ...
            (isempty(pa) && qrs-round(qrsHalfWindow*fs) < support(1)) || ...
            (isempty(pp) && qrs+round(qrsHalfWindow*fs) > support(2))
        continue;
    end
    apa = w(pa,2);   % Amplitudes of pa and pp at scale 2
    app = w(pp,2);

    % For same-sign slopes, look on both sides for an opposite slope.
    if (sign(apa)==sign(app))
        paux =search.modulusMaxima(w(pp+1:min(pp+round(qrsHalfWindow*(fs)),size(w,1)),2),2,0,-sign(app));
        if paux
            pp2 = pp + paux(1);
        else
            pp2= [];
        end
        % If there is the next 100 ms some modulus maximum of the contrary sign of app

        paux=search.modulusMaxima(flipud(w(max(1,pa-round(prePeakWindow*(fs))):pa-1,2)),2,0,-sign(apa));
        if paux
            pa2 = pp - paux(1);
        else
            pa2=[];
        end
        % If there is the next 70 ms some modulus maximum of the contrary sign of apa

        if isempty(pp2)
            if isempty(pa2)
                % Nothing
            else
                pa = pa2; apa = w(pa2,2);
            end
        else
            if isempty(pa2)
                pp = pp2; app = w(pp2,2);
            else
                if abs(w(pp2,2))> abs(w(pa2,2))
                    pp = pp2;
                    app = w(pp2,2);
                else
                    pa = pa2;
                    apa = w(pa2,2);
                end
            end
        end

    end

    % Extend the main slopes over nearby notches of the same polarity.
    paa = search.modulusMaxima(flipud(w(max(1,pa-round(prePeakWindow*(fs))):pa-1,2)),2,umbral*maxSlope,sign(w(pa,2)));
    ppp = search.modulusMaxima(w(pp+1:fix(min(pp+round(postPeakWindow*(fs)),size(w,1))),2),2,umbral*maxSlope,sign(w(pp,2)));


    if ~isempty(paa)
        paa = pa - paa(end);
        pa = paa;
        apa = max(w(paa,2),apa);
    end

    if ~isempty(ppp)
        ppp = pp + ppp(end);
        pp = ppp;
        app = max(app,w(ppp,2));
    end

    % The sign of the flanking slopes determines the polarity of the main wave.

    if ~isempty(apa) && ~isempty(app) && apa > 0 && app < 0
        ind = search.zeroCrossing(flipud(w(max(1,pa-round(preCrossingWindow*(fs))):pa-1,1)));
        za = pa -ind;   % previous zero
        if ~isempty(za)
            paux= search.modulusMaxima(flipud(w(max(1,za-round(peakBeforeCrossingWindow*(fs))):za,2)),2,0,-1);
            if paux
                pantza = za - paux(1)+1;
            else
                pantza = [];
            end
            apantza = w(pantza,2);

            % For a notched slope, use the outer peak and the larger magnitude.
            paux =search.modulusMaxima(flipud(w(max(1,pantza-round(preNotchWindow*(fs))):pantza-1,2)),2,umbral2a*maxSlope,sign(w(pantza,2)));
            if ~isempty(paux)
                paux = pantza -paux(end);
                pantza = paux;
                apantza = sign(w(paux,2))*max(abs(apantza), abs(w(paux,2)));
            end

            if isempty(pantza) || apantza > 0 || abs(apantza) < umbral1a*maxSlope
                za = [];
            end

            if ~isempty(za)   % If we are interested in the zero crossing "za"
                % Search for the zero crossign before "za", called "zaa"

                ind = search.zeroCrossing(flipud(w(max(1,pantza-round(secondPreCrossingWindow*(fs))):pantza-1,1)));
                zaa = pantza-ind;

                if ~isempty(zaa)
                    paux= search.modulusMaxima(flipud(w(max(1,zaa-round(peakBeforeSecondCrossingWindow*(fs))):zaa,2)),2,0,+1);   % Search positive peak before "zaa"
                    if paux
                        pantzaa = zaa - paux(1)+1;
                    else
                        pantzaa = [];
                    end
                    apantzaa = w(pantzaa,2);   % Amplitude of the peak anterior to zaa: apantzaa
                    if isempty(pantzaa) || apantzaa < 0 || abs(apantzaa) < umbral2a*maxSlope
                        zaa=[];
                    end
                end
            end
        end

        % Repeat the search after the main wave for later QRS deflections.
        ind = search.zeroCrossing(w(pp+1:min(size(w,1),pp+round(postCrossingWindow*(fs))),1));
        zp = pp + ind;
        if ~isempty(zp)
            paux= search.modulusMaxima(w(zp:min(size(w,1),zp+round(peakAfterCrossingWindow*(fs))),2),2,0,+1);
            if paux
                ppostzp = zp + paux(1)-1;
            else
                ppostzp = [];
            end
            appostzp = w(ppostzp,2);   % Amplitude of ppostzp at scale 2

            %  Protection against waves with cracks
            %  If there is another peak of the same sign as ppostzp just after it, take it as the position of
            %  the peak, and as amplitude, the maximum of the two.
            paux =search.modulusMaxima(w(ppostzp+1:min(size(w,1),ppostzp+round(postNotchWindow*(fs))),2),2,umbral2p*maxSlope,sign(w(ppostzp,2)));
            if ~isempty(paux)
                paux = ppostzp + paux(end);
                ppostzp = paux;
                appostzp = sign(w(paux,2))* max(abs(appostzp), abs(w(paux,2)));
            end

            if isempty(ppostzp) || appostzp < 0 || abs(appostzp) < umbral1p*maxSlope
                zp=[];   % forget it and zp
            end
            if ~isempty(zp)
                ind = search.zeroCrossing(w(ppostzp+1:min(size(w,1),ppostzp+round(secondPostCrossingWindow*(fs))),1));
                zpp = ppostzp + ind;
                if ~isempty(zpp)   % and next peak after zero crossing
                    paux= search.modulusMaxima(w(zpp:min(size(w,1),zpp+round(peakAfterSecondCrossingWindow*(fs))),2),2,0,-1);
                    if paux
                        ppostzpp = zpp + paux(1)-1;
                    else
                        ppostzpp = [];
                    end

                    appostzpp = w(ppostzpp,2);
                    if isempty(ppostzpp) || appostzpp > 0 || abs(appostzpp) < umbral2p*maxSlope
                        zpp=[];
                    end
                end
            end
        end

        if (isempty(zaa))& (qrs-za)>round(farza*(fs))
            za = [];   % If first zero in the wavelet before qrs is too far from QRS
        end   % forget it

        if ~isempty(zaa) & (za - zaa)>round( farzaa*(fs))
            zaa=[];   % If zaa is too far from za, forget it
        end

        if isempty(zpp) & (zp-qrs)>round(farzp*(fs))
            zp = [];   % If zp is too far from qrs, forget it
        end
        if ~isempty(zpp) & (zpp-zp)>round(farzpp*(fs))
            zpp = [];
        end

        % wave label asignation
        if isempty(za)
            R=qrs; S=zp; Rprima=zpp;   % RSR' or RS or R

        elseif isempty(zp)
            if ~isempty(zaa)
                R=zaa; S=za; Rprima = qrs;   % RSR'
            else
                Q=za; R=qrs;   % QR
            end
        else
            if (~isempty(zpp))&&(~isempty(zaa))
                if (abs(apantzaa)>abs(appostzpp))   % Forget the smaller of the two extreme waves
                    zpp=[];
                else
                    zaa=[];
                end
            end
            % Now there are no more than 4 possible waves
            if ~isempty(zpp)&&(isempty(zaa))
                if abs(appostzpp)>abs(apantza)
                    R = qrs; S = zp; Rprima = zpp;   % RSR'
                else
                    Q = za; R = qrs; S=zp;   % QRS
                end
            elseif ~isempty(zaa)&& isempty(zpp)
                if abs(apantzaa)>abs(appostzp)   % ...
                    R=zaa; S=za; Rprima=qrs;   % RSR'
                else
                    Q=za; R=qrs; S=zp;   % QRS
                end
            elseif za~=qrs && zp~=qrs
                Q=za; R=qrs; S=zp;   % QRS
            else   % MAR06;2012
                if za==qrs   % strange case R==Q???
                  if apantza<0
                     Q=za; R=zp;
                  else
                     R=za; S=zp;
                  end
                else
                    if appostzp<0
                        R=qrs; S=zp;
                    else
                        Q=qrs; R=zp;
                    end
                end
            end

        end
        % We begin again in case the qrs peak is negative: the process is similar
    else   % Negative QRS: Qrs qrS QS

        ind = search.zeroCrossing(flipud(w(max(1,pa-round(preCrossingWindow*(fs))):pa-1,1)));
        za = pa -ind;   % previous zero. za: zero anterior
        if ~isempty(za)
            paux= search.modulusMaxima(flipud(w(max(1,za-round(peakBeforeCrossingWindow*(fs))):za,2)),2,0,+1);
            if paux
                pantza = za - paux(1)+1;
            else
                pantza = [];
            end
            apantza = w(pantza,2);

            %  Protection against waves with cracks
            % 0.05 why, when it was changed?
            paux =search.modulusMaxima(flipud(w(max(1,pantza-round(preNotchWindow*(fs))):pantza-1,2)),2,umbral2a*maxSlope,sign(w(pantza,2)));
            if ~isempty(paux)
                paux = pantza -paux(end);
                pantza = paux;
                apantza = sign(w(paux,2))*max(abs(apantza), abs(w(paux,2)));
            end

            if isempty(pantza) || apantza < 0 || abs(apantza) < umbral1a*maxSlope
                za = [];
            end
            if ~isempty(za)

                ind = search.zeroCrossing(flipud(w(max(1,pantza-round(secondPreCrossingWindow*(fs))):pantza-1,1)));
                zaa = pantza-ind;
                if ~isempty(zaa)
                    paux= search.modulusMaxima(flipud(w(max(1,zaa-round(peakBeforeSecondCrossingWindow*(fs))):zaa,2)),2,0,-1);
                    if paux
                        pantzaa = zaa - paux(1)+1;
                    else
                        pantzaa = [];
                    end
                    apantzaa = w(pantzaa,2);

                    if isempty(pantzaa) || apantzaa > 0 || abs(apantzaa) < umbral2a*maxSlope
                        zaa=[];
                    end
                end
            end
        end

        ind = search.zeroCrossing(w(pp+1:min(size(w,1),pp+round(postCrossingWindow*(fs))),2));
        if ~isempty(pp) && ~isempty(ind)
        zp = pp + ind;
        end

        if ~isempty(zp)
            paux= search.modulusMaxima(w(zp:min(size(w,1),zp+round(peakAfterCrossingWindow*(fs))),2),2,0,-1);
            if paux
                ppostzp = zp + paux(1)-1;
            else
                ppostzp = [];
            end
            appostzp = w(ppostzp,2);

            %  Protection against waves with cracks
            paux =search.modulusMaxima(w(ppostzp+1:min(size(w,1),ppostzp+round(postNotchWindow*(fs))),2),2,umbral2p*maxSlope,sign(w(ppostzp,2)));   % note: this search is not limited to the current beat
            if ~isempty(paux)
                paux = ppostzp + paux(end);
                ppostzp = paux;
                appostzp = sign(w(paux,2))*max(abs(appostzp), abs(w(paux,2)));
            end

            if isempty(ppostzp) || appostzp > 0 || abs(appostzp) < umbral1p*maxSlope
                zp=[];
            end
            if ~isempty(zp)
                ind = search.zeroCrossing(w(ppostzp+1:min(size(w,1),ppostzp+round(secondPostCrossingWindow*(fs))),2));
                zpp = ppostzp + ind;
                if ~isempty(zpp)
                    paux= search.modulusMaxima(w(zpp:min(size(w,1),zpp+round(peakAfterSecondCrossingWindow*(fs))),2),2,0,+1);
                    if paux
                        ppostzpp = zpp + paux(1)-1;
                    else
                        ppostzpp = [];
                    end

                    appostzpp = w(ppostzpp,2);
                    if isempty(ppostzpp) || appostzpp < 0 || abs(appostzpp) < umbral2p*maxSlope
                        zpp=[];
                    end
                end
            end
        end

        if (isempty(zaa)) & (qrs-za)>farza*(fs)
            za = [];   % first wave too far from qrs: forget it
        end
        if ~isempty(zaa) & (za - zaa)> farzaa*(fs)
            zaa=[];
        end

        if isempty(zpp) & (zp-qrs)>farzp*(fs)
            zp = [];
        end
        if ~isempty(zpp) & (zpp-zp)>farzpp*(fs)
            zpp = [];
        end

        % wave label asignation

        if isempty(za)
            Q= qrs; R= zp; S=zpp;   % (Q)RS
            if (isempty(zp) && isempty(zpp))   % no waves before nor after
                Q=[]; S=qrs; end   % QS complex
        elseif isempty(zp)
            Q=zaa; R=za; S=qrs;
        else
            if (~isempty(zpp)) && (~isempty(zaa))
                if (abs(apantzaa)>abs(appostzpp))   % forget the smaller of the extreme waves
                    zpp=[];
                else
                    zaa=[];
                end
            end
            % now there are not more than 4 possible waves
            if ~isempty(zpp)
                if abs(appostzpp)>abs(apantza)
                    Q = qrs; R = zp;S = zpp;   % (Q)RS
                else
                    R = za;   % R(S)R'
                    S = qrs;
                    Rprima = zp;
                end
            elseif ~isempty(zaa)
                if abs(apantzaa)>abs(appostzp)
                    Q=zaa; R=za; S=qrs;
                else
                    R=za; S=qrs; Rprima=zp;   % R(S)R'
                end
            else
                R=za; S=qrs; Rprima=zp;   % R(S)R'
            end

        end

    end

    Konset = Kq;   % constants used for onset and offset detection
    Koffset = Ks;

    % Identify the first wave in the complex

    if ~isempty(Q)
        firstwave = Q;
    elseif ~isempty(R)
        firstwave =R; Konset=Kron;
    else
        firstwave = S;
        Konset = Kron;
    end

    % Identify the last wave in the complex
    if ~isempty(Rprima)
        lastwave = Rprima; Koffset = Kroff;
    elseif ~isempty(S)
        lastwave = S;
    else
        lastwave = R;
        Koffset=Kroff;
    end

    % Trace onset and offset from the slopes of the first and last deflections.

    if (firstwave == qrs)
        piconset=pa;
    elseif (firstwave == za)
        piconset=pantza;
    elseif (firstwave == zaa)
        piconset = pantzaa;
    else
        error('Imposible Condition')
    end

    if (lastwave == qrs)
        picoffset=pp;
    elseif (lastwave == zp)
        picoffset=ppostzp;
    elseif (lastwave == zpp)
        picoffset = ppostzpp;
    else
        error('Imposible Condition')
    end

    % Application of derivative criteria: onset of QRS

    % Search onset by means of a threshold in the wavelet related to the amplitude of the wavelet at the peak
    [qrson, onsetLimit] = search.waveBoundary('onset', piconset, ...
        w(max(1,piconset-round(qrsOnsetWindow*(fs))):piconset,2), Konset, p.waveletSupport(:, 2));

    % Protection of onsets too far from qrs
    % If qrs onset more than 120 ms before R wave, there is no Q wave.
    if ~isempty(Q) && ~isempty(firstwave) && firstwave == Q && Q ~= qrs
        if ((qrs-onsetLimit)>=firstwaverestriction*(fs))||(Q-onsetLimit>=Qwaverestriction*(fs))
            firstwave = R;
            if (firstwave == qrs)
                piconset=pa;
            elseif (firstwave == za)
                piconset=pantza;
            elseif (firstwave == zaa)
                piconset = pantzaa;
            end
            % New search
            [qrson, onsetLimit] = search.waveBoundary('onset', piconset, ...
                w(max(1,piconset-round(qrsOnsetWindow*(fs))):piconset,2), Kron, p.waveletSupport(:, 2));
            Q = [];
        end
    end

    if ~isempty(R) && ~isempty(firstwave) && ~isempty(lastwave) && ...
            firstwave == R && lastwave ~= R && qrs ~= R
        if ((qrs-onsetLimit)>firstwaverestriction*(fs))||(R-onsetLimit>=Rwaverestriction*(fs))   % 0.2 0.1


            %check qrs morphology
            if isempty(Rprima)==1
                firstwave = S;
                R=[];
            else   % SRprima -> QR complex
                R=Rprima;
                Q=S;
                S=[];
                Rprima=[];
                firstwave = Q;
            end
            if (firstwave == qrs)
                piconset=pa;
            elseif (firstwave == za)
                piconset=pantza;
            elseif (firstwave == zaa)
                piconset = pantzaa;
            end
            qrson = search.waveBoundary('onset', piconset, ...
                w(max(1,piconset-round(qrsOnsetWindow*(fs))):piconset,2), Ks, p.waveletSupport(:, 2));

        end
    end

    % Application of derivative criteria: offset of QRS

    [qrsoff, offsetLimit] = search.waveBoundary('offset', picoffset, ...
        w(picoffset:min(size(w,1),picoffset+round(qrsOffsetWindow*(fs))),2), Koffset, p.waveletSupport(:, 2));

    % Protection of offsets too far from qrs
    % If Rprima offset more than 120 ms after S wave, there is no Rprima wave.
    if ~isempty(Rprima) && ~isempty(lastwave) && lastwave == Rprima && Rprima ~= qrs
        if ((offsetLimit-qrs)>Rprimarestriction1*(fs))||(offsetLimit-Rprima>Rprimarestriction2*(fs))
            lastwave = S;
            if (lastwave == qrs)
                picoffset=pp;
            elseif (lastwave == zp)
                picoffset=ppostzp;
            elseif (lastwave == zpp)
                picoffset = ppostzpp;
            end
            [qrsoff, offsetLimit] = search.waveBoundary('offset', picoffset, ...
                w(picoffset:min(size(w,1),picoffset+round(qrsOffsetWindow*(fs))),2), Koffset, p.waveletSupport(:, 2));
            Rprima = [];
        end
    end
    if ~isempty(S) && ~isempty(lastwave) && ~isempty(firstwave) && ...
            lastwave == S && firstwave ~= S && S ~= qrs
        if ((offsetLimit-qrs)>Srestriction1*(fs))||(offsetLimit-S>Srestriction2*(fs))
            lastwave = R;
            if (lastwave == qrs)
                picoffset=pp;
            elseif (lastwave == zp)
                picoffset=ppostzp;
            elseif (lastwave == zpp)
                picoffset = ppostzpp;
            end
            qrsoff = search.waveBoundary('offset', picoffset, ...
                w(picoffset:min(size(w,1),picoffset+round(qrsOffsetWindow*(fs))),2), Kroff, p.waveletSupport(:, 2));
            S = [];
        end
    end

    if ~isempty(piconset)
        onsetPeaks(i) = piconset;
    end

    %  Filling the structs of positions
    if isempty(qrson), qrson = NaN;  end
    if isempty(qrsoff), qrsoff = NaN; end
    if isempty(R), R=NaN; end
    if isempty(S), S=NaN; end
    if isempty(Q), Q=NaN; end
    if isempty(Rprima), Rprima=NaN; end

    pos.QRSon(i)= qrson;
    pos.Q(i) = Q;
    pos.R(i) = R;
    pos.S(i) = S;
    pos.Rprima(i) = Rprima;
    pos.QRSoff(i) = qrsoff;

end

if ~isempty(beatRange)
    position.QRSon(beatRange(1):beatRange(2)) = pos.QRSon+recordSamples(1)-1;
    position.Q(beatRange(1):beatRange(2)) = pos.Q+recordSamples(1)-1;
    position.R(beatRange(1):beatRange(2)) = pos.R+recordSamples(1)-1;
    position.S(beatRange(1):beatRange(2)) = pos.S+recordSamples(1)-1;
    position.Rprima(beatRange(1):beatRange(2)) = pos.Rprima+recordSamples(1)-1;
    position.QRSoff(beatRange(1):beatRange(2)) = pos.QRSoff+recordSamples(1)-1;
end
end
