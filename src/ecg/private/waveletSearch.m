function search = waveletSearch()
% WAVELETSEARCH Searches for fiducial points on a single wavelet scale.
%
%   SEARCH = WAVELETSEARCH() returns function handles for finding modulus
%   maxima, adjacent extrema, zero crossings, and wave boundaries.

search.modulusMaxima = @modulusMaxima;
search.adjacentExtremum = @adjacentExtremum;
search.zeroCrossing = @zeroCrossing;
search.waveBoundary = @waveBoundary;
end


%% MODULUSMAXIMA
function indexes = modulusMaxima(x, firstSample, threshold, polarity)
% MODULUSMAXIMA Local maxima of |x| at or above a threshold.
%
%   INDEXES = MODULUSMAXIMA(X, FIRSTSAMPLE, THRESHOLD, POLARITY) returns the
%   indexes k >= FIRSTSAMPLE (FIRSTSAMPLE >= 2) where |X(k)| is a local
%   maximum and |X(k)| >= THRESHOLD. Flat peaks use their center sample.
%   POLARITY = +1 / -1 keeps only positive / negative values of X;
%   POLARITY = 0 keeps both.

if numel(x) < 3
    indexes = [];
    return;
end

magnitude = abs(x);
isPeak = islocalmax(magnitude);
indexes = find(isPeak & magnitude >= threshold & sign(x) .* polarity >= 0);
indexes = indexes(indexes >= firstSample);
end


%% ADJACENTEXTREMUM
function sample = adjacentExtremum(direction, sig, reference)
% ADJACENTEXTREMUM Locate the nearest local extremum before or after a sample.
%
%   SAMPLE = ADJACENTEXTREMUM('before', SIG, REFERENCE) searches back from
%   the last sample of SIG. 'after' searches forward from the first. Both
%   return the nearest interior maximum or minimum in recording coordinates,
%   or empty if none exists. Flat extrema use their center in search order.

if strcmp(direction, 'before')
    sig = flipud(sig);
    step = -1;
else
    step = 1;
end

isExtremum = islocalmax(sig) | islocalmin(sig);
offset = find(isExtremum, 1) - 1;
sample = reference + step * offset;
end


%% ZEROCROSSING
function index = zeroCrossing(x)
% ZEROCROSSING Locate the first sample pair that touches or crosses zero.
%
%   INDEX = ZEROCROSSING(X) returns the sample closer to zero in that pair.
%   A tie selects the first sample in search order. Return empty when
%   no adjacent pair qualifies.

touchesOrCrossesZero = x(1:end-1) .* x(2:end) <= 0;
index = find(touchesOrCrossesZero, 1);
if ~isempty(index) && abs(x(index + 1)) < abs(x(index))
    index = index + 1;
end
end


%% WAVEBOUNDARY
function [boundary, searchLimit] = waveBoundary(side, peak, sig, factor, support)
% WAVEBOUNDARY Locate the onset or offset from an outer wavelet slope.
%
%   BOUNDARY = WAVEBOUNDARY(SIDE, PEAK, SIG, FACTOR, SUPPORT) searches
%   outward from PEAK for a threshold crossing or an interior minimum of
%   the wavelet magnitude. SUPPORT gives the first and last fully supported
%   samples on this scale in excerpt coordinates. If neither criterion is
%   met, use the far end of a fully supported window. Return NaN if the
%   search runs into filter padding or starts on an unsupported slope.
%   SEARCHLIMIT is the last sample reached on supported data. QRS morphology
%   can use that distance even when the boundary itself is still missing.

if isempty(peak) || isempty(sig)
    boundary = [];
    searchLimit = [];
    return;
end
if peak < support(1) || peak > support(2)
    boundary = NaN;
    searchLimit = NaN;
    return;
end

if strcmp(side, 'onset')
    sig = flipud(sig);
    step = -1;
    available = peak - support(1);
else
    step = 1;
    available = support(2) - peak;
end

% Offset one is the first sample beyond the slope peak.
windowLength = numel(sig) - 1;
magnitude = abs(sig(2:1 + min(available, windowLength)));
thresholdOffset = find(magnitude < abs(sig(1)) / factor, 1);
minimumOffset = find(islocalmin(magnitude), 1);
offset = min([thresholdOffset(:); minimumOffset(:)]);
if isempty(offset)
    searchLimit = peak + step * min(available, windowLength);
    boundary = searchLimit;
    if available < windowLength
        boundary = NaN;
    end
else
    boundary = peak + step * offset;
    searchLimit = boundary;
end
end
