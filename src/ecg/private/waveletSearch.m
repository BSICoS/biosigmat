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
% MODULUSMAXIMA Local maxima of |x| above a threshold (legacy modmax).
%
%   INDEXES = MODULUSMAXIMA(X, FIRSTSAMPLE, THRESHOLD, POLARITY) returns the
%   indexes k >= FIRSTSAMPLE (FIRSTSAMPLE >= 2) where |X(k)| is a local
%   maximum (|X(k)| >= |X(k-1)| and |X(k)| > |X(k+1)|) and |X(k)| >=
%   THRESHOLD. POLARITY = +1 / -1 keeps only positive / negative values of X;
%   POLARITY = 0 keeps both.

indexes = [];
if length(x)<=1
   return;
end

s = sign(x);
x = abs(x);

isModulusMaximum = (x(firstSample:length(x)-1)>=x((firstSample-1):length(x)-2))...
&(x(firstSample:length(x)-1)>x((firstSample+1):length(x))...
&x(firstSample:length(x)-1)>=threshold)...
& s(firstSample:length(x)-1)*polarity >=0;   % polarity 0: any sign

indexes = find(isModulusMaximum)+firstSample-1;
end


%% ADJACENTEXTREMUM
function sample = adjacentExtremum(direction, sig, reference)
% ADJACENTEXTREMUM Locate the nearest local extremum before or after a sample.
%
%   SAMPLE = ADJACENTEXTREMUM('before', SIG, REFERENCE) searches back from
%   the last sample of SIG. 'after' searches forward from the first. Both
%   return the first change of slope in recording coordinates, or empty
%   when there is no interior extremum. A zero slope also qualifies.

if strcmp(direction, 'before')
    sig = flipud(sig);
    step = -1;
else
    step = 1;
end
slope = diff(sig);
offset = find(slope(1:end-1) .* slope(2:end) <= 0, 1);
sample = reference + step * offset;
end


%% ZEROCROSSING
function index = zeroCrossing(x)
% ZEROCROSSING First zero crossing of a vector (legacy zerocros).
%
%   INDEX = ZEROCROSSING(X) returns the first k with X(k)*X(k+1) <= 0, or
%   k+1 if |X(k+1)| < |X(k)| (the sample closest to zero). Empty if X does
%   not cross zero.

m = x(2:end).*x(1:end-1);
index = find(m<=0, 1, 'first');
if abs(x(index))>abs(x(index+1))
  index = index+1;
end
end


%% WAVEBOUNDARY
function boundary = waveBoundary(side, peak, sig, factor)
% WAVEBOUNDARY Locate the onset or offset from an outer wavelet slope.
%
%   BOUNDARY = WAVEBOUNDARY('onset', PEAK, SIG, FACTOR) searches back from
%   the peak at the end of SIG. 'offset' searches forward from the peak
%   at its start. Return the first threshold or local-minimum boundary,
%   or the far end of the segment when neither criterion is met.

if isempty(peak) || isempty(sig)
    boundary = [];
    return;
end
if strcmp(side, 'onset')
    sig = flipud(sig);
    step = -1;
else
    step = 1;
end

tail = abs(sig(2:end));
thresholdOffset = find(tail < abs(sig(1)) / factor, 1);
% The minimum criterion uses the offset immediately before the minimum.
minimumOffset = find(tail(2:end-1) <= tail(1:end-2) & ...
    tail(2:end-1) <= tail(3:end), 1);
offset = min([numel(tail); thresholdOffset(:); minimumOffset(:)]);
boundary = peak + step * offset;
end
