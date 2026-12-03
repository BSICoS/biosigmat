function [position, lastBeat, lastAnnotation] = delineateQrs(samples, times, ...
    position, w, interval, p, lastAnnotation, annotationType)
% DELINEATEQRS Locate QRS morphology and reconcile the excerpt overlap.
%
%   [POSITION, LASTBEAT, LASTANNOTATION] = DELINEATEQRS(SAMPLES, TIMES,
%   POSITION, W, INTERVAL, P, LASTANNOTATION, ANNOTATIONTYPE) locates the
%   component waves and limits for the supplied QRS times. LASTBEAT is the
%   last beat usable for the next excerpt. LASTANNOTATION is adjusted if a
%   new QRS onset overlaps the previous QRS or T.

[position, onsetPeaks] = qrs_delineation(samples, times, position, w, interval, p);
lastBeat = interval(2);
missingOnset = find(isnan(min(onsetPeaks, [], 1)), 1, 'last');
if ~isempty(missingOnset)
    lastBeat = lastBeat - missingOnset;
end
firstBeat = interval(1);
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


%% QRS_DELINEATION
function [position, qrspiconset] = qrs_delineation(samp, time, position, w, intervalo, p)
% QRS_DELINEATION Delineate the QRS complexes of one excerpt.
%
%   [POSITION, QRSPICONSET] = QRS_DELINEATION(SAMP, TIME, POSITION,
%   W, INTERVALO, P) labels the QRS deflections and their boundaries.
%
%   For each beat (Martinez et al. 2004, sec. II-D, step 2; R. Almeida, PhD thesis):
%     1. The main wave is defined by the modulus maxima pa (before) and pp
%        (after) of W(:,2) around the fiducial point qrs, within
%        +-QRS_window. If both have the same sign, the stronger opposite one
%        nearby is used (QRS_wtol_paa). Peaks of the same sign larger than
%        umbral*dermax just before/after (QRS_wtol_paa, QRS_wtol_ppp) extend
%        the main wave (dermax: max |W(:,2)| in +-QRS_window).
%     2. Waves before the main one: zero crossings of W(:,1) before pa
%        (za, QRS_wtol_za) and before the previous peak (zaa), kept only if
%        the peak of W(:,2) that defines them is significant (umbral1a,
%        umbral2a) and close enough (farza, farzaa).
%     3. Waves after the main one: idem after pp (zp, zpp; QRS_wtol_zp,
%        QRS_wtol_ppostzp, umbral1p, umbral2p, farzp, farzpp).
%     4. The waves are labelled Q, R, S, R' depending on the polarity of the
%        main wave and on which waves exist.
%     5. QRS onset/end: waveBoundary on W(:,2) from the first/last
%        wave peak, within QRSon_window / QRSoff_window, with threshold
%        factor Kq (Q wave) or Kron (R/S first), Ks (S last) or Kroff (R/R'
%        last). Waves too far from the onset/end are dropped and the
%        onset/end recomputed (firstwaverestriction, Qwaverestriction,
%        Rwaverestriction, Rprimarestriction1, Srestriction1,
%        Srestriction2).
%
%   Inputs: samp (record sample of each row of w), time (beats of this
%   excerpt, rows of w), position (legacy struct), w (wavelet transform of
%   the excerpt), intervalo ([first last] beat numbers), p (parameters,
%   p.freq = fs).
%   Outputs: the QRS limits and Q, R, S and R prime in record samples,
%   plus the scale-2 wavelet slope used to locate each QRS onset.
%
%   Logic identical to the legacy qrswavef. Known legacy behaviours kept:
%   Rprimarestriction2 is not used (Rprimarestriction1 is used instead);
%   in negative QRS, zp/zpp are zero crossings of W(:,2) instead of W(:,1).
fs = p.freq;

% ------------------------------------------------------------ parameters
QRS_window=p.QRS_window;
QRSon_window=p.QRSon_window;
QRSoff_window=p.QRSoff_window;

QRS_wtol_paa=p.QRS_wtol_paa;
QRS_wtol_za=p.QRS_wtol_za;
QRS_wtol_pantza=p.QRS_wtol_pantza;
QRS_wtol_pantza_crack=QRS_wtol_pantza;
QRS_wtol_zaa=QRS_wtol_pantza;
QRS_wtol_pantzaa=QRS_wtol_pantza;

QRS_wtol_ppp=p.QRS_wtol_ppp;
QRS_wtol_zp=p.QRS_wtol_zp;
QRS_wtol_ppostzp=p.QRS_wtol_ppostzp;
QRS_wtol_ppostzp_crack=p.QRS_window;
QRS_wtol_zpp=QRS_wtol_zp;
QRS_wtol_ppostzpp=QRS_wtol_ppostzp;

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
% Structure for the present segment of the signal (sig) times referred to
% begining of the present segment.
pos = struct();

% After processing all the excerpt,pos is transferred to the struct position.
qrspiconset=[];
for i = 1:length(time),
    qrs = time(i);
    R=[];Q=[];S=[];Rprima=[];   za=[];zaa=[];zp=[]; zpp=[];
    dermax = max(abs(w(max(qrs-QRS_window*(fs),1):min(size(w,1),qrs+QRS_window*(fs)),2)));

    pa = adjacentExtremum('before', w(max(qrs-round(QRS_window*(fs)),1):qrs,2),qrs);
    % first peak before detected qrs position at scale 2
    pp = adjacentExtremum('after', w(qrs:min(size(w,1),qrs+round(QRS_window*(fs))),2),qrs);
    % first peak after detected qrs position at scale 2
    apa = w(pa,2);   % Amplitudes of pa and pp at scale 2
    app = w(pp,2);

    % If there is a crack at scale 1 but not at scale 2, it is possible that
    % pa and pp have the same sign.
    if (sign(apa)==sign(app)),   % In that case...
        paux =modulus_maxima(w(pp+1:min(pp+round(QRS_window*(fs)),size(w,1)),2),2,0,-sign(app));
        if paux, pp2 = pp + paux(1);
        else pp2= []; app2=0; end
        % If there is the next 100 ms some modulus maximum of the contrary sign of app

        paux=modulus_maxima(flipud(w(max(1,pa-round(QRS_wtol_paa*(fs))):pa-1,2)),2,0,-sign(apa));
        if paux, pa2 = pp - paux(1);
        else pa2=[]; end
        % If there is the next 70 ms some modulus maximum of the contrary sign of apa

        if isempty(pp2),
            if isempty(pa2),
                % Nothing
            else
                pa = pa2; apa = w(pa2,2);
            end
        else
            if isempty(pa2),
                pp = pp2; app = w(pp2,2);
            else
                if abs(w(pp2,2))> abs(w(pa2,2)),
                    pp = pp2;
                    app = w(pp2,2);
                else
                    pa = pa2;
                    apa = w(pa2,2);
                end
            end
        end

        % So, we take the peak with greater absolute value !!!!!!!!!!!!!!!!!!!!!!!!!!!!
        % Not coherent with the PFC!!!!!!!!!!!!!!!!!!
        % Think in which conditions the condition holds
    end

    % Next peaks before pa and after pp
    paa = modulus_maxima(flipud(w(max(1,pa-round(QRS_wtol_paa*(fs))):pa-1,2)),2,umbral*dermax,sign(w(pa,2)));
    ppp = modulus_maxima(w(pp+1:fix(min(pp+round(QRS_wtol_ppp*(fs)),size(w,1))),2),2,umbral*dermax,sign(w(pp,2)));

    % Protection against R-waves with cracks

    if ~isempty(paa),
        paa = pa - paa(end);
        pa = paa;
        apa = max(w(paa,2),apa);
    end

    if ~isempty(ppp),
        ppp = pp + ppp(end);
        pp = ppp;
        app = max(app,w(ppp,2));
    end

    % depending of the signs of apa and app we can know if the detected qrs position
    % corresponded to a positive or a negative wave.

    if (apa>0 & app<0),
        ind = zero_crossing(flipud(w(max(1,pa-round(QRS_wtol_za*(fs))):pa-1,1)));
        za = pa -ind;   % previous zero
        if ~isempty(za),
            paux= modulus_maxima(flipud(w(max(1,za-round(QRS_wtol_pantza*(fs))):za,2)),2,0,-1);
            if paux,  pantza = za - paux(1)+1;
            else  pantza = []; end
            apantza = w(pantza,2);
            % p ant za = peak anterior to za ;  % a p ant za = amplitude of the peak anterior to za

            %  Protection against waves with cracks
            %  If there is another peak of the same sign as pantza just before it, take it as the position of
            %  the peak, and as amplitude, the maximum of the two.
            %paux
            % parameter  changed form 0.08 to 0.05 ?!?!? when? Why
            paux =modulus_maxima(flipud(w(max(1,pantza-round(QRS_wtol_pantza_crack*(fs))):pantza-1,2)),2,umbral2a*dermax,sign(w(pantza,2)));
            if ~isempty(paux)
                paux = pantza -paux(end);
                pantza = paux;
                apantza = sign(w(paux,2))*max(abs(apantza), abs(w(paux,2)));
            end

            if (apantza>0)|(abs(apantza)<umbral1a*dermax)
                za = [];
            elseif (isempty(pantza))
                za =[];
            end

            if ~isempty(za),   % If we are interested in the zero crossing "za"
                % Search for the zero crossign before "za", called "zaa"

                ind = zero_crossing(flipud(w(max(1,pantza-round(QRS_wtol_zaa*(fs))):pantza-1,1)));
                zaa = pantza-ind;

                if ~isempty(zaa),
                    paux= modulus_maxima(flipud(w(max(1,zaa-round(QRS_wtol_pantzaa*(fs))):zaa,2)),2,0,+1);   % Search positive peak before "zaa"
                    if paux,  pantzaa = zaa - paux(1)+1;
                    else  pantzaa = []; end
                    apantzaa = w(pantzaa,2);   % Amplitude of the peak anterior to zaa: apantzaa
                    if (apantzaa<0)|(abs(apantzaa)<umbral2a*dermax),
                        zaa=[];
                    elseif(isempty(pantzaa))
                        zaa=[];
                    end
                end
            end
        end

        %%%%%%%%%%%%% now the same, but after pp (pico posterior) %%%%%%%%%%%%%%%%%%
        ind = zero_crossing(w(pp+1:min(size(w,1),pp+round(QRS_wtol_zp*(fs))),1));
        zp = pp + ind;
        if ~isempty(zp),
            paux= modulus_maxima(w(zp:min(size(w,1),zp+round(QRS_wtol_ppostzp*(fs))),2),2,0,+1);
            if paux,  ppostzp = zp + paux(1)-1;
            else  ppostzp = []; end
            appostzp = w(ppostzp,2);   % Amplitude of ppostzp at scale 2

            %  Protection against waves with cracks
            %  If there is another peak of the same sign as ppostzp just after it, take it as the position of
            %  the peak, and as amplitude, the maximum of the two.
            paux =modulus_maxima(w(ppostzp+1:min(size(w,1),ppostzp+round(QRS_wtol_ppostzp_crack*(fs))),2),2,umbral2p*dermax,sign(w(ppostzp,2)));
            if ~isempty(paux)
                paux = ppostzp + paux(end);
                ppostzp = paux;
                appostzp = sign(w(paux,2))* max(abs(appostzp), abs(w(paux,2)));
            end

            if (appostzp<0)|(abs(appostzp)<umbral1p*dermax),
                zp=[];   % forget it and zp
            elseif isempty(ppostzp),
                zp=[];
            end
            if ~isempty(zp),
                ind = zero_crossing(w(ppostzp+1:min(size(w,1),ppostzp+round(QRS_wtol_zpp*(fs))),1));
                zpp = ppostzp + ind;
                if ~isempty(zpp),   % and next peak after zero crossing
                    paux= modulus_maxima(w(zpp:min(size(w,1),zpp+round(QRS_wtol_ppostzpp*(fs))),2),2,0,-1);
                    if paux,  ppostzpp = zpp + paux(1)-1;
                    else  ppostzpp = []; end

                    appostzpp = w(ppostzpp,2);
                    if (appostzpp>0)|(abs(appostzpp)<umbral2p*dermax),
                        zpp=[];
                    elseif(isempty(ppostzpp))
                        zpp=[];
                    end
                end
            end
        end

        if (isempty(zaa))& (qrs-za)>round(farza*(fs)),
            za = [];   % If first zero in the wavelet before qrs is too far from QRS
        end   % forget it

        if ~isempty(zaa) & (za - zaa)>round( farzaa*(fs)),
            zaa=[];   % If zaa is too far from za, forget it
        end

        if isempty(zpp) & (zp-qrs)>round(farzp*(fs)),
            zp = [];   % If zp is too far from qrs, forget it
        end
        if ~isempty(zpp) & (zpp-zp)>round(farzpp*(fs))
            zpp = [];
        end

        % wave label asignation
        if isempty(za),
            R=qrs; S=zp; Rprima=zpp;   % RSR' or RS or R

        elseif isempty(zp),
            if ~isempty(zaa),
                R=zaa; S=za; Rprima = qrs;   % RSR'
            else
                Q=za; R=qrs;   % QR
            end
        else
            if (~isempty(zpp))&&(~isempty(zaa))
                if (abs(apantzaa)>abs(appostzpp)),   % Forget the smaller of the two extreme waves
                    zpp=[];
                else zaa=[];
                end
            end
            % Now there are no more than 4 possible waves
            if ~isempty(zpp)&&(isempty(zaa)),
                if abs(appostzpp)>abs(apantza),
                    R = qrs; S = zp; Rprima = zpp;   % RSR'
                else
                    Q = za; R = qrs; S=zp;   % QRS
                end
            elseif ~isempty(zaa)&& isempty(zpp),
                if abs(apantzaa)>abs(appostzp),   % ...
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

        ind = zero_crossing(flipud(w(max(1,pa-round(QRS_wtol_za*(fs))):pa-1,1)));
        za = pa -ind;   % previous zero. za: zero anterior
        if ~isempty(za),
            paux= modulus_maxima(flipud(w(max(1,za-round(QRS_wtol_pantza*(fs))):za,2)),2,0,+1);
            if paux,  pantza = za - paux(1)+1;
            else  pantza = []; end
            apantza = w(pantza,2);

            %  Protection against waves with cracks
            % 0.05 why, when it was changed?
            paux =modulus_maxima(flipud(w(max(1,pantza-round(QRS_wtol_pantza_crack*(fs))):pantza-1,2)),2,umbral2a*dermax,sign(w(pantza,2)));
            if ~isempty(paux)
                paux = pantza -paux(end);
                pantza = paux;
                apantza = sign(w(paux,2))*max(abs(apantza), abs(w(paux,2)));
            end

            if (apantza<0)|(abs(apantza)<umbral1a*dermax)
                za = [];
            elseif isempty(pantza),
                za = [];
            end
            if ~isempty(za),

                ind = zero_crossing(flipud(w(max(1,pantza-round(QRS_wtol_zaa*(fs))):pantza-1,1)));
                zaa = pantza-ind;
                if ~isempty(zaa),
                    paux= modulus_maxima(flipud(w(max(1,zaa-round(QRS_wtol_pantzaa*(fs))):zaa,2)),2,0,-1);
                    if paux,  pantzaa = zaa - paux(1)+1;
                    else  pantzaa = []; end
                    apantzaa = w(pantzaa,2);

                    if (apantzaa>0)|(abs(apantzaa)<umbral2a*dermax),
                        zaa=[];
                    elseif(isempty(pantzaa))
                        zaa=[];
                    end
                end
            end
        end

        ind = zero_crossing(w(pp+1:min(size(w,1),pp+round(QRS_wtol_zp*(fs))),2));
        if ~isempty(pp) && ~isempty(ind)
        zp = pp + ind;
        end

        if ~isempty(zp),
            paux= modulus_maxima(w(zp:min(size(w,1),zp+round(QRS_wtol_ppostzp*(fs))),2),2,0,-1);
            if paux,  ppostzp = zp + paux(1)-1;
            else  ppostzp = []; end
            appostzp = w(ppostzp,2);

            %  Protection against waves with cracks
            paux =modulus_maxima(w(ppostzp+1:min(size(w,1),ppostzp+round(QRS_wtol_ppostzp_crack*(fs))),2),2,umbral2p*dermax,sign(w(ppostzp,2)));   % note: this search is not limited to the current beat
            if ~isempty(paux)
                paux = ppostzp + paux(end);
                ppostzp = paux;
                appostzp = sign(w(paux,2))*max(abs(appostzp), abs(w(paux,2)));
            end

            if (appostzp>0) |(abs(appostzp)<umbral1p*dermax),
                zp=[];
            elseif isempty(ppostzp),
                zp = [];
            end
            if ~isempty(zp),
                ind = zero_crossing(w(ppostzp+1:min(size(w,1),ppostzp+round(QRS_wtol_zpp*(fs))),2));
                zpp = ppostzp + ind;
                if ~isempty(zpp),
                    paux= modulus_maxima(w(zpp:min(size(w,1),zpp+round(QRS_wtol_ppostzpp*(fs))),2),2,0,+1);
                    if paux,  ppostzpp = zpp + paux(1)-1;
                    else  ppostzpp = []; end

                    appostzpp = w(ppostzpp,2);
                    if (appostzpp<0) |(abs(appostzpp)<umbral2p*dermax),
                        zpp=[];
                    elseif(isempty(ppostzpp))
                        zpp=[];
                    end
                end
            end
        end

        if (isempty(zaa)) & (qrs-za)>farza*(fs),
            za = [];   % first wave too far from qrs: forget it
        end
        if ~isempty(zaa) & (za - zaa)> farzaa*(fs),
            zaa=[];
        end

        if isempty(zpp) & (zp-qrs)>farzp*(fs),
            zp = [];
        end
        if ~isempty(zpp) & (zpp-zp)>farzpp*(fs)
            zpp = [];
        end

        % wave label asignation

        if isempty(za),
            Q= qrs; R= zp; S=zpp;   % (Q)RS
            if (isempty(zp) && isempty(zpp)),   % no waves before nor after
                Q=[]; S=qrs; end   % QS complex
        elseif isempty(zp),
            Q=zaa; R=za; S=qrs;
        else
            if (~isempty(zpp)) && (~isempty(zaa))
                if (abs(apantzaa)>abs(appostzpp)),   % forget the smaller of the extreme waves
                    zpp=[];
                else zaa=[];
                end
            end
            % now there are not more than 4 possible waves
            if ~isempty(zpp),
                if abs(appostzpp)>abs(apantza),
                    Q = qrs; R = zp;S = zpp;   % (Q)RS
                else
                    R = za;   % R(S)R'
                    S = qrs;
                    Rprima = zp;
                end
            elseif ~isempty(zaa),
                if abs(apantzaa)>abs(appostzp),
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

    if ~isempty(Q),
        firstwave = Q;
    elseif ~isempty(R),
        firstwave =R; Konset=Kron;
    else
        firstwave = S;
        Konset = Kron;
    end

    % Identify the last wave in the complex
    if ~isempty(Rprima),
        lastwave = Rprima; Koffset = Kroff;
    elseif ~isempty(S),
        lastwave = S;
    else
        lastwave = R;
        Koffset=Kroff;
    end

    % The point of departure for detecting the onset and offset of QRS is a peak in the wavelet transform
    % Now we identify which peak must we use for onset and for offset of QRS

    if (firstwave == qrs),
        piconset=pa;
    elseif (firstwave == za),
        piconset=pantza;
    elseif (firstwave == zaa),
        piconset = pantzaa;
    else
        error('Imposible Condition')
    end

    if (lastwave == qrs),
        picoffset=pp;
    elseif (lastwave == zp),
        picoffset=ppostzp;
    elseif (lastwave == zpp),
        picoffset = ppostzpp;
    else
        error('Imposible Condition')
    end

    % Application of derivative criteria: onset of QRS

    % Search onset by means of a threshold in the wavelet related to the amplitude of the wavelet at the peak
     qrson = waveBoundary('onset', piconset, w(max(1,piconset-round(QRSon_window*(fs))):piconset,2), Konset);

    % Protection of onsets too far from qrs
    % If qrs onset more than 120 ms before R wave, there is no Q wave.
    if (firstwave==Q)&(Q~=qrs),
        if ((qrs-qrson)>=firstwaverestriction*(fs))||(Q-qrson>=Qwaverestriction*(fs)),
            firstwave = R;
            if (firstwave == qrs),
                piconset=pa;
            elseif (firstwave == za),
                piconset=pantza;
            elseif (firstwave == zaa),
                piconset = pantzaa;
            end
            % New search
            qrson = waveBoundary('onset', piconset, w(max(1,piconset-round(QRSon_window*(fs))):piconset,2), Kron);
            Q = [];
        end
    end

    if (firstwave==R)&(lastwave~=R)& (qrs~=R),
        if ((qrs-qrson)>firstwaverestriction*(fs))||(R-qrson>=Rwaverestriction*(fs)),   % 0.2 0.1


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
            if (firstwave == qrs),
                piconset=pa;
            elseif (firstwave == za),
                piconset=pantza;
            elseif (firstwave == zaa),
                piconset = pantzaa;
            end
            qrson = waveBoundary('onset', piconset, w(max(1,piconset-round(QRSon_window*(fs))):piconset,2), Ks);

        end
    end

    % Application of derivative criteria: offset of QRS

    qrsoff = waveBoundary('offset', picoffset, w(picoffset:min(size(w,1),picoffset+round(QRSoff_window*(fs))),2), Koffset);

    % Protection of offsets too far from qrs
    % If Rprima offset more than 120 ms after S wave, there is no Rprima wave.
    if (lastwave==Rprima)&(Rprima~=qrs),
        if ((qrsoff-qrs)>Rprimarestriction1*(fs))||(qrsoff-Rprima>Rprimarestriction2*(fs)),
            lastwave = S;
            if (lastwave == qrs),
                picoffset=pp;
            elseif (lastwave == zp),
                picoffset=ppostzp;
            elseif (lastwave == zpp),
                picoffset = ppostzpp;
            end
            qrsoff = waveBoundary('offset', picoffset, w(picoffset:min(size(w,1),picoffset+round(QRSoff_window*(fs))),2), Koffset);
            Rprima = [];
        end
    end
    if (lastwave==S)&(firstwave~=S)&(S~=qrs),
        if ((qrsoff-qrs)>Srestriction1*(fs))||(qrsoff-S>Srestriction2*(fs)),
            lastwave = R;
            if (lastwave == qrs),
                picoffset=pp;
            elseif (lastwave == zp),
                picoffset=ppostzp;
            elseif (lastwave == zpp),
                picoffset = ppostzpp;
            end
            qrsoff = waveBoundary('offset', picoffset, w(picoffset:min(size(w,1),picoffset+round(QRSoff_window*(fs))),2), Kroff);
            S = [];
        end
    end

    if isempty(piconset), piconset = NaN;  end;
    if isempty(picoffset), picoffset = NaN; end;

    qrspiconset=[qrspiconset piconset];

    %  Filling the structs of positions
    if isempty(qrson), qrson = NaN;  end;
    if isempty(qrsoff), qrsoff = NaN; end;
    if isempty(R), R=NaN; end;
    if isempty(S), S=NaN; end;
    if isempty(Q), Q=NaN; end;
    if isempty(Rprima), Rprima=NaN; end;

    pos.QRSon(i)= qrson;
    pos.Q(i) = Q;
    pos.R(i) = R;
    pos.S(i) = S;
    pos.Rprima(i) = Rprima;
    pos.QRSoff(i) = qrsoff;

end

if ~isempty(intervalo)
    position.QRSon(intervalo(1):intervalo(2)) = pos.QRSon+samp(1)-1;
    position.Q(intervalo(1):intervalo(2)) = pos.Q+samp(1)-1;
    position.R(intervalo(1):intervalo(2)) = pos.R+samp(1)-1;
    position.S(intervalo(1):intervalo(2)) = pos.S+samp(1)-1;
    position.Rprima(intervalo(1):intervalo(2)) = pos.Rprima+samp(1)-1;
    position.QRSoff(intervalo(1):intervalo(2)) = pos.QRSoff+samp(1)-1;
end
end
