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
